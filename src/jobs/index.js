// In-process job scheduler (ADR-0006): one hourly node-cron tick runs the digest pass
// then the detector pass, each with its own catch so one failing never skips
// the other; each tick creates a fresh cell budget the two passes share. A tick
// never starts while the previous one runs (noOverlap). Each pass logs its
// stats as one line; after a healthy tick the optional HEARTBEAT_URL is called.
// Single-replica only — more would duplicate pushes. Started by app.js after
// listen.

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

// A pass is healthy when it finished, did not hit the job budget or the row
// limit, and fewer than half of its selected rows failed (a pass with no rows
// is healthy).
function passWasHealthy(stats) {
  if (!stats) return false;
  if (stats.budgetHit) return false;
  return stats.failed * 2 < Math.max(stats.selected, 1);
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
  // noOverlap: a tick still running when the next hour arrives makes node-cron
  // skip that hour instead of starting a second tick beside it.
  schedule('0 * * * *', async () => {
    const budget = createTickBudget();
    const digestStats = await digest.runDigestPass({ budget })
      .catch((err) => { console.error('daily digest pass failed', err); return null; });
    if (digestStats) logPassStats('daily digest', digestStats);
    const detectorStats = await detector.runDetectorPass({ budget })
      .catch((err) => { console.error('perfect-window detector pass failed', err); return null; });
    if (detectorStats) logPassStats('perfect-window detector', detectorStats);
    if (passWasHealthy(digestStats) && passWasHealthy(detectorStats)) {
      await sendHeartbeat(env.HEARTBEAT_URL, fetchHeartbeat);
    }
  }, { noOverlap: true });
}

module.exports = { startJobs, jobWeather, createTickBudget };
