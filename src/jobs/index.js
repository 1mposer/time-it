// In-process job scheduler (ADR-0006): one hourly node-cron tick runs the digest pass
// then the detector pass, each with its own catch so one failing never skips
// the other; each tick creates a fresh cell budget the two passes share.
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

function startJobs({
  schedule = cron.schedule,
  weatherCache = getCachedWeather,
  jobFactories = { createDailyDigestJob, createPerfectWindowDetectorJob },
} = {}) {
  const deps = { db, getWeather: jobWeather(weatherCache), evaluateAll, sendPush };
  const digest = jobFactories.createDailyDigestJob(deps);
  const detector = jobFactories.createPerfectWindowDetectorJob(deps);
  schedule('0 * * * *', async () => {
    const budget = createTickBudget();
    await digest.runDigestPass({ budget }).catch((err) => console.error('daily digest pass failed', err));
    await detector.runDetectorPass({ budget }).catch((err) => console.error('perfect-window detector pass failed', err));
  });
}

module.exports = { startJobs, jobWeather, createTickBudget };
