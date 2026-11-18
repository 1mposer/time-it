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

// One tick's provider budget, shared by the digest and detector passes: at
// most JOB_TICK_CELL_BUDGET distinct weather cells (2 dp keys) are read per
// tick. A cell counts the first time either pass reads it; reading it again
// in the same tick is free. Once the budget is spent, claim() refuses new
// cells and the passes skip those rows.
function createTickBudget({ cellLimit = readLimit('JOB_TICK_CELL_BUDGET', DEFAULT_TICK_CELL_BUDGET) } = {}) {
  const cells = new Set();
  return {
    cellLimit,
    get fetched() { return cells.size; },
    claim(cell) {
      if (cells.has(cell)) return 'hit';
      if (cells.size >= cellLimit) return 'refused';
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
