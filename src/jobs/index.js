// In-process job scheduler (ADR-0006): one hourly node-cron tick runs the digest pass
// then the detector pass, each with its own catch so one failing never skips
// the other; each tick creates a fresh cell budget the two passes share. A tick
// never starts while the previous one runs (noOverlap). Each pass logs its
// stats as one line; after a healthy tick the optional HEARTBEAT_URL is called.
// Single-replica only — more would duplicate pushes. Started by app.js after
// listen; startJobs returns stopAndDrain() for the shutdown handler.

const cron = require('node-cron');
const db = require('../db');
const { getCachedWeather } = require('../services/weatherCache');
const { evaluateAll } = require('../decision/evaluateAll');
const { sendPush } = require('../notifications/apns');
const { createDailyDigestJob } = require('./dailyDigest');
const { createPerfectWindowDetectorJob } = require('./perfectWindowDetector');
const { readLimit } = require('../middleware/rateLimit');

const DEFAULT_TICK_CELL_BUDGET = 500;
const HEARTBEAT_TIMEOUT_MS = 5000;
const JOB_PASS_TIMEOUT_MS = 45 * 60 * 1000;
const PASS_TIMED_OUT = Symbol('pass timed out');

// One tick's cell set and budget, shared by the digest and detector passes.
// Every weather cell (2 dp key) read in the tick is recorded, and reading it
// again — by any row, in either pass — is free. A row whose token APNs has
// accepted (`proven`) always reads its cell and never draws on the budget;
// never-proven rows may open at most JOB_TICK_CELL_BUDGET new cells per tick
// (0 allowed), after which claim() refuses them and the passes skip those rows.
function createTickBudget({
  cellLimit = readLimit('JOB_TICK_CELL_BUDGET', DEFAULT_TICK_CELL_BUDGET, process.env, { allowZero: true }),
} = {}) {
  const cells = new Set();
  let unprovenCells = 0;
  return {
    cellLimit,
    get fetched() { return cells.size; },
    get unprovenCells() { return unprovenCells; },
    claim(cell, { proven = false } = {}) {
      if (cells.has(cell)) return 'hit';
      if (!proven) {
        if (unprovenCells >= cellLimit) return 'refused';
        unprovenCells += 1;
      }
      cells.add(cell);
      return 'fetch';
    },
  };
}

// The jobs read weather through the shared cache as origin 'job': never
// counted against the outside provider budget and never served a stale
// forecast — they only ever work from fresh data.
function jobWeather(cache) {
  return (lat, lon) => cache(lat, lon, { origin: 'job' });
}

// One line per pass: the pass name, then its stats as JSON (counts and flags only).
function logPassStats(passName, stats) {
  console.log(`job pass: ${passName} ${JSON.stringify(stats)}`);
}

// A tick is healthy when both passes completed (no throw, no watchdog
// timeout — those leave no stats), neither hit the job budget or the row
// limit, and failed operations are under half of attempted operations across
// both passes. An operation is a weather read (fetched or cache hit) or a push
// send; a stale-token answer is a send, not a failure. No attempts = healthy.
function tickWasHealthy(passStatsList) {
  if (passStatsList.some((stats) => !stats || stats.budgetHit)) return false;
  let attemptedOperations = 0;
  let failedOperations = 0;
  for (const stats of passStatsList) {
    attemptedOperations += stats.fetched + stats.cacheHits + stats.sends;
    failedOperations += stats.failed;
  }
  if (attemptedOperations === 0) return true;
  return failedOperations * 2 < attemptedOperations;
}

// Runs one pass against the 45-minute watchdog. Returns the pass stats, or
// null when the pass threw or timed out. A timed-out pass is abandoned, not
// stopped: the tick returns so noOverlap lets the next tick start, and the
// digest's claim-before-send keeps a late finish from sending twice.
async function runPassWithWatchdog(passName, runPass) {
  let watchdogTimer;
  const watchdog = new Promise((resolve) => {
    watchdogTimer = setTimeout(() => resolve(PASS_TIMED_OUT), JOB_PASS_TIMEOUT_MS);
  });
  try {
    const outcome = await Promise.race([runPass(), watchdog]);
    if (outcome === PASS_TIMED_OUT) {
      console.error(`job pass timed out: ${passName} still running after ${JOB_PASS_TIMEOUT_MS / 60000} minutes`);
      return null;
    }
    return outcome;
  } catch (err) {
    console.error(`${passName} pass failed`, err);
    return null;
  } finally {
    clearTimeout(watchdogTimer);
  }
}

// The dead-man heartbeat: a GET to HEARTBEAT_URL after a healthy tick, so an
// outside uptime check alarms when the beats stop. Unset = no network call.
// It never rejects, and the URL is never logged (it may carry a check id).
async function sendHeartbeat(heartbeatUrl, fetchHeartbeat) {
  if (!heartbeatUrl) return;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), HEARTBEAT_TIMEOUT_MS);
  try {
    const response = await fetchHeartbeat(heartbeatUrl, { method: 'GET', signal: controller.signal });
    if (!response.ok) console.error(`job heartbeat: answered with status ${response.status}`);
  } catch (err) {
    console.error(`job heartbeat: not delivered (${err?.name ?? 'error'})`);
  } finally {
    clearTimeout(timer);
  }
}

function startJobs({
  schedule = cron.schedule,
  weatherCache = getCachedWeather,
  jobFactories = { createDailyDigestJob, createPerfectWindowDetectorJob },
  env = process.env,
  fetchHeartbeat = globalThis.fetch,
} = {}) {
  const deps = { db, getWeather: jobWeather(weatherCache), evaluateAll, sendPush };
  const digest = jobFactories.createDailyDigestJob(deps);
  const detector = jobFactories.createPerfectWindowDetectorJob(deps);
  // The tick currently running, if any — what a shutdown waits for.
  let runningTick = null;
  async function runTick() {
    const budget = createTickBudget();
    const digestStats = await runPassWithWatchdog('daily digest', () => digest.runDigestPass({ budget }));
    if (digestStats) logPassStats('daily digest', digestStats);
    const detectorStats = await runPassWithWatchdog('perfect-window detector', () => detector.runDetectorPass({ budget }));
    if (detectorStats) logPassStats('perfect-window detector', detectorStats);
    if (tickWasHealthy([digestStats, detectorStats])) {
      await sendHeartbeat(env.HEARTBEAT_URL, fetchHeartbeat);
    }
  }
  // noOverlap: a tick still running when the next hour arrives makes node-cron
  // skip that hour instead of starting a second tick beside it.
  const scheduledTask = schedule('0 * * * *', () => {
    runningTick = runTick().finally(() => { runningTick = null; });
    return runningTick;
  }, { noOverlap: true });

  // For a shutdown: no new tick starts, and the tick already running is
  // allowed to finish (a cut-off pass is only a missed send, never a
  // duplicate, but finishing it loses nothing). Resolves when the tick is
  // done; the caller bounds how long it will wait.
  async function stopAndDrain() {
    scheduledTask?.stop?.();
    if (!runningTick) return;
    await runningTick.catch(() => {});
  }

  return { stopAndDrain };
}

module.exports = { startJobs, jobWeather, createTickBudget };
