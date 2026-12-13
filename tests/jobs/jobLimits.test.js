// Cost and safety limits shared by both push jobs: the dormant skip, the
// proven-first row order with its row limit, the per-tick cell budget shared
// by the digest and detector passes, token_last_ok_at on an accepted send,
// the stale-token breaker, the push-copy bounds and the pass stats.

const test = require('node:test');
const assert = require('node:assert/strict');

const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { createPerfectWindowDetectorJob } = require('../../src/jobs/perfectWindowDetector');
const { startJobs, createTickBudget } = require('../../src/jobs');
const { StaleTokenError } = require('../../src/notifications/apns');
const { answerDevicesSelect, answerTokenOk, answerDigestMarker, answerNotificationInsert, answerTokenBlank, answerNotificationPrune } = require('./fakeDevicesSelect');

// 03:30Z = 07:30 Asia/Dubai: inside the digest band and outside the detector's quiet hours.
const NOW = Date.parse('2026-08-01T03:30:00Z');
const FORECAST_START = '2026-08-01T03:00:00Z';
const DUBAI = 'Asia/Dubai';

function makeDb(rows) {
  const statements = [];
  const blanked = [];
  const notificationState = new Set();
  return {
    rows,
    statements,
    blanked,
    query: async (text, params) => {
      statements.push({ text, params });
      const answered = answerDevicesSelect(rows, text, params) ?? answerDigestMarker(rows, text, params)
        ?? answerTokenOk(rows, text, params, () => NOW);
      if (answered) return answered;
      const blankedResult = answerTokenBlank(rows, text, params);
      if (blankedResult) {
        blanked.push(params[0]);
        return blankedResult;
      }
      const recorded = answerNotificationInsert(notificationState, text, params);
      if (recorded) return recorded;
      const pruned = answerNotificationPrune(notificationState, text, params);
      if (pruned) return pruned;
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
}

const ACTIVITY = { id: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  thresholds: { temp: { min: 15, max: 35, required: true } } };

function device(id, overrides = {}) {
  return {
    device_id: id,
    apns_token: `${id}-token`,
    home_lat: 25.16,
    home_lon: 55.21,
    timezone: DUBAI,
    activities: [ACTIVITY],
    last_digest_date: null,
    token_last_ok_at: null,
    updated_at: new Date('2026-07-01T00:00:00Z'),
    ...overrides,
  };
}

const perfectResults = (activities) => activities.map((a) => ({
  activityId: a.id, label: a.label, displayMetrics: a.displayMetrics,
  days: [{ dayIndex: 0, rating: 'perfect', startIndex: 1, endIndex: 4, duration: 3 }],
}));

function weatherSpy() {
  const calls = [];
  const getWeather = async (lat, lon) => {
    calls.push(`${lat},${lon}`);
    return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] };
  };
  return { calls, getWeather };
}

function makeJobs({ db, getWeather, sendPush = async () => {}, rowLimit }) {
  const deps = { db, getWeather, evaluateAll: (_h, activities) => perfectResults(activities), sendPush, now: () => NOW };
  if (rowLimit !== undefined) deps.rowLimit = rowLimit;
  return {
    digest: createDailyDigestJob(deps),
    detector: createPerfectWindowDetectorJob(deps),
  };
}

async function quietly(fn) {
  const lines = { error: [], warn: [] };
  const original = { error: console.error, warn: console.warn };
  console.error = (...a) => lines.error.push(a.join(' '));
  console.warn = (...a) => lines.warn.push(a.join(' '));
  try {
    return { result: await fn(), lines };
  } finally {
    console.error = original.error;
    console.warn = original.warn;
  }
}

// --- dormant skip ---
for (const pass of ['digest', 'detector']) {
  test(`${pass}: a dormant device costs no weather call and is counted in skippedDormant`, async () => {
    const db = makeDb([device('dormant', { activities: [], home_lat: 1, home_lon: 1 }), device('live')]);
    const { calls, getWeather } = weatherSpy();
    const jobs = makeJobs({ db, getWeather });
    const stats = pass === 'digest' ? await jobs.digest.runDigestPass() : await jobs.detector.runDetectorPass();
    assert.deepStrictEqual(calls, ['25.16,55.21'], 'only the live device fetched');
    assert.equal(stats.skippedDormant, 1);
    assert.equal(stats.selected, 1);
  });
}

// --- proven-first order and the row limit ---
test('the row limit is applied in SQL order: proven tokens first, then the most recently updated', async () => {
  const rows = [
    device('old-unproven', { home_lat: 1, updated_at: new Date('2026-07-01T00:00:00Z') }),
    device('new-unproven', { home_lat: 2, updated_at: new Date('2026-07-20T00:00:00Z') }),
    device('proven-early', { home_lat: 3, token_last_ok_at: new Date('2026-07-02T00:00:00Z') }),
    device('proven-late', { home_lat: 4, token_last_ok_at: new Date('2026-07-30T00:00:00Z') }),
  ];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const jobs = makeJobs({ db, getWeather, rowLimit: 3 });
  const { result: stats, lines } = await quietly(() => jobs.detector.runDetectorPass());
  assert.deepStrictEqual(calls, ['4,55.21', '3,55.21', '2,55.21']);
  const select = db.statements.find((s) => /LIMIT \$1/.test(s.text));
  assert.deepStrictEqual(select.params, [3]);
  assert.equal(stats.selected, 3);
  assert.equal(stats.rowLimitHit, true);
  assert.equal(stats.budgetHit, true, 'either limit binding reports budgetHit');
  assert.equal(lines.error.filter((l) => l.includes('job budget reached')).length, 1);
});

test('the row limit defaults to 2,000 and reads JOB_PASS_ROW_LIMIT', async () => {
  const db = makeDb([device('a')]);
  await makeJobs({ db, getWeather: weatherSpy().getWeather }).detector.runDetectorPass();
  assert.deepStrictEqual(db.statements.find((s) => /LIMIT \$1/.test(s.text)).params, [2000]);

  process.env.JOB_PASS_ROW_LIMIT = '7';
  try {
    const db2 = makeDb([device('a')]);
    await makeJobs({ db: db2, getWeather: weatherSpy().getWeather }).digest.runDigestPass();
    assert.deepStrictEqual(db2.statements.find((s) => /LIMIT \$1/.test(s.text)).params, [7]);
  } finally {
    delete process.env.JOB_PASS_ROW_LIMIT;
  }
});

// --- the per-tick cell budget (never-proven rows only) ---
const PROVEN = new Date('2026-07-15T00:00:00Z');

test('with a budget of 1, the proven cell is read without drawing on it; the second never-proven cell is skipped', async () => {
  const rows = [
    device('unproven-a', { home_lat: 1, updated_at: new Date('2026-07-20T00:00:00Z') }),
    device('proven', { home_lat: 2, token_last_ok_at: PROVEN }),
    device('unproven-b', { home_lat: 3 }),
  ];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const budget = createTickBudget({ cellLimit: 1 });
  const { result: stats, lines } = await quietly(() => makeJobs({ db, getWeather }).detector.runDetectorPass({ budget }));
  assert.deepStrictEqual(calls, ['2,55.21', '1,55.21']);
  assert.equal(stats.fetched, 2);
  assert.equal(stats.provenCells, 1);
  assert.equal(stats.budgetHit, true);
  assert.equal(stats.rowLimitHit, false);
  const budgetLines = lines.error.filter((l) => l.includes('job budget reached'));
  assert.equal(budgetLines.length, 1);
  assert.match(budgetLines[0], /\b1 rows skipped\b/, 'the line carries the counts');
});

test('a cell already read in the tick is a free hit; rows sharing a cell all proceed', async () => {
  const rows = [device('a'), device('b'), device('c', { home_lat: 9 })];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const budget = createTickBudget({ cellLimit: 1 });
  const { result: stats } = await quietly(() => makeJobs({ db, getWeather }).detector.runDetectorPass({ budget }));
  assert.deepStrictEqual(calls, ['25.16,55.21', '25.16,55.21']);
  assert.equal(stats.fetched, 1);
  assert.equal(stats.cacheHits, 1);
  assert.equal(stats.budgetHit, true);
});

test('the budget is shared by the digest and detector passes of one tick', async () => {
  const rows = [device('a', { home_lat: 1 }), device('b', { home_lat: 2 })];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const jobs = makeJobs({ db, getWeather });
  const budget = createTickBudget({ cellLimit: 2 });
  const digestStats = await jobs.digest.runDigestPass({ budget });
  assert.equal(digestStats.fetched, 2);
  rows.push(device('c', { home_lat: 3 }));
  const { result: detectorStats } = await quietly(() => jobs.detector.runDetectorPass({ budget }));
  assert.deepStrictEqual(calls, ['1,55.21', '2,55.21', '1,55.21', '2,55.21'],
    'the detector re-reads the digest\'s cells for free and cannot fetch a third never-proven cell');
  assert.equal(detectorStats.fetched, 0);
  assert.equal(detectorStats.cacheHits, 2);
  assert.equal(detectorStats.budgetHit, true);
});

test('with the budget exhausted by never-proven digest-band rows, proven rows in the detector pass are still read', async () => {
  const rows = [device('a', { home_lat: 1 }), device('b', { home_lat: 2 })];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const jobs = makeJobs({ db, getWeather });
  const budget = createTickBudget({ cellLimit: 1 });
  await quietly(() => jobs.digest.runDigestPass({ budget }));
  assert.deepStrictEqual(calls, ['1,55.21'], 'the digest spent the whole budget');
  rows.push(device('p', { home_lat: 5, token_last_ok_at: PROVEN }));
  const { result: stats } = await quietly(() => jobs.detector.runDetectorPass({ budget }));
  // a's digest push was accepted, so a is now proven too (and more recently).
  assert.deepStrictEqual(calls.slice(1), ['1,55.21', '5,55.21'], 'both proven rows read; b stays skipped');
  assert.equal(stats.provenCells, 1);
  assert.equal(stats.budgetHit, true);
});

test('a never-proven row in a cell a proven row already read this tick costs nothing', async () => {
  const rows = [
    device('p', { home_lat: 5, token_last_ok_at: PROVEN }),
    device('u-same-cell', { home_lat: 5, updated_at: new Date('2026-07-20T00:00:00Z') }),
    device('v-new-cell', { home_lat: 7 }),
  ];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const budget = createTickBudget({ cellLimit: 1 });
  const { result: stats } = await quietly(() => makeJobs({ db, getWeather }).detector.runDetectorPass({ budget }));
  assert.deepStrictEqual(calls, ['5,55.21', '5,55.21', '7,55.21'], 'the one budget cell is still free for v');
  assert.equal(stats.cacheHits, 1);
  assert.equal(stats.provenCells, 1);
  assert.equal(stats.budgetHit, false);
});

test('with the budget set to 0, proven rows are still read and never-proven rows in fresh cells are not', async () => {
  process.env.JOB_TICK_CELL_BUDGET = '0';
  let budget;
  try {
    budget = createTickBudget();
  } finally {
    delete process.env.JOB_TICK_CELL_BUDGET;
  }
  assert.equal(budget.cellLimit, 0, 'JOB_TICK_CELL_BUDGET=0 is accepted');
  const rows = [device('p', { home_lat: 5, token_last_ok_at: PROVEN }), device('u', { home_lat: 7 })];
  const db = makeDb(rows);
  const { calls, getWeather } = weatherSpy();
  const jobs = makeJobs({ db, getWeather });
  const { result: digestStats } = await quietly(() => jobs.digest.runDigestPass({ budget }));
  const { result: detectorStats } = await quietly(() => jobs.detector.runDetectorPass({ budget }));
  assert.deepStrictEqual(calls, ['5,55.21', '5,55.21']);
  assert.equal(digestStats.provenCells, 1);
  assert.equal(detectorStats.cacheHits, 1, 'the proven cell is free in the second pass');
  assert.equal(detectorStats.budgetHit, true);
});

for (const pass of ['digest', 'detector']) {
  test(`${pass}: a row whose activities is not a JSON array is skipped and the pass continues`, async () => {
    const db = makeDb([
      device('malformed', { home_lat: 1, activities: { not: 'an array' } }),
      device('good', { home_lat: 2 }),
    ]);
    const { calls, getWeather } = weatherSpy();
    const sent = [];
    const jobs = makeJobs({ db, getWeather, sendPush: async (t) => sent.push(t) });
    const stats = pass === 'digest' ? await jobs.digest.runDigestPass() : await jobs.detector.runDetectorPass();
    assert.deepStrictEqual(calls, ['2,55.21']);
    assert.deepStrictEqual(sent, ['good-token']);
    assert.equal(stats.failed, 0);
  });
}

test('each tick gets a fresh budget, passed to both passes; the cell budget reads JOB_TICK_CELL_BUDGET', async () => {
  const seen = [];
  const scheduled = [];
  process.env.JOB_TICK_CELL_BUDGET = '42';
  try {
    startJobs({
      schedule: (_expr, fn) => scheduled.push(fn),
      weatherCache: async () => ({}),
      jobFactories: {
        createDailyDigestJob: () => ({ runDigestPass: async ({ budget }) => seen.push(['digest', budget]) }),
        createPerfectWindowDetectorJob: () => ({ runDetectorPass: async ({ budget }) => seen.push(['detector', budget]) }),
      },
    });
    await scheduled[0]();
    await scheduled[0]();
  } finally {
    delete process.env.JOB_TICK_CELL_BUDGET;
  }
  assert.deepStrictEqual(seen.map(([pass]) => pass), ['digest', 'detector', 'digest', 'detector']);
  assert.equal(seen[0][1], seen[1][1], 'one budget per tick, shared by both passes');
  assert.notEqual(seen[1][1], seen[2][1], 'the next tick starts a new budget');
  assert.equal(seen[0][1].cellLimit, 42);
  assert.equal(createTickBudget().cellLimit, 500, 'default');
});

// --- token_last_ok_at on an accepted send ---
for (const pass of ['digest', 'detector']) {
  test(`${pass}: an accepted push sets token_last_ok_at; a stale one does not`, async () => {
    const rows = [device('ok'), device('dead')];
    const db = makeDb(rows);
    const sendPush = async (token) => { if (token === 'dead-token') throw new StaleTokenError('gone'); };
    const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush });
    const { result: stats } = await quietly(() => (pass === 'digest' ? jobs.digest.runDigestPass() : jobs.detector.runDetectorPass()));
    assert.deepStrictEqual(rows[0].token_last_ok_at, new Date(NOW));
    assert.equal(rows[1].token_last_ok_at, null);
    assert.equal(stats.pushed, 1);
    assert.equal(stats.staleBlanked, 1);
    // A stale answer is a send, not a failure (the tick's health rule).
    assert.equal(stats.sends, 2);
    assert.equal(stats.failed, 0);
  });
}

// --- stale breaker ---
for (const pass of ['digest', 'detector']) {
  test(`${pass}: 6 of 10 sends stale → blanking stops when the breaker trips, with one alarm`, async () => {
    const rows = Array.from({ length: 10 }, (_, i) => device(`d${i}`));
    const db = makeDb(rows);
    // The first six devices' tokens are rejected.
    const sendPush = async (token) => { if (Number(token.slice(1, 2)) < 6) throw new StaleTokenError('gone'); };
    const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush });
    const { result: stats, lines } = await quietly(() => (pass === 'digest' ? jobs.digest.runDigestPass() : jobs.detector.runDetectorPass()));
    assert.deepStrictEqual(db.blanked, ['d0', 'd1', 'd2', 'd3', 'd4'],
      'the sixth stale send (6 of 6 sends) trips the breaker; nothing after it is blanked');
    assert.equal(rows[5].apns_token, 'd5-token');
    assert.equal(stats.staleBlanked, 5);
    assert.equal(stats.pushed, 4);
    // Every stale answer, blanked or not, is a send and never a failure.
    assert.equal(stats.sends, 10);
    assert.equal(stats.failed, 0);
    assert.equal(lines.error.filter((l) => l.includes('stale-token breaker')).length, 1);
  });
}

// "More than half" — exactly half stale is not a majority, so nothing stops.
for (const pass of ['digest', 'detector']) {
  test(`${pass}: exactly half of 6 sends stale does not trip the breaker`, async () => {
    const rows = Array.from({ length: 6 }, (_, i) => device(`d${i}`));
    const db = makeDb(rows);
    const sendPush = async (token) => { if (Number(token.slice(1, 2)) % 2 === 1) throw new StaleTokenError('gone'); };
    const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush });
    const { result: stats, lines } = await quietly(() => (pass === 'digest' ? jobs.digest.runDigestPass() : jobs.detector.runDetectorPass()));
    assert.deepStrictEqual(db.blanked, ['d1', 'd3', 'd5'], 'the sixth send is stale and still blanked');
    assert.equal(stats.staleBlanked, 3);
    assert.equal(lines.error.filter((l) => l.includes('stale-token breaker')).length, 0);
  });
}

test('a few stale tokens among many accepted sends are all blanked', async () => {
  const rows = Array.from({ length: 10 }, (_, i) => device(`d${i}`));
  const db = makeDb(rows);
  const sendPush = async (token) => { if (['d1-token', 'd5-token', 'd8-token'].includes(token)) throw new StaleTokenError('gone'); };
  const { result: stats } = await quietly(() => makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush }).digest.runDigestPass());
  assert.deepStrictEqual(db.blanked, ['d1', 'd5', 'd8']);
  assert.equal(stats.staleBlanked, 3);
});

// --- push-copy bounds ---
test('a 300-character label yields a detector title within the 40-character label cap', async () => {
  const long = { ...ACTIVITY, label: 'L'.repeat(300) };
  const db = makeDb([device('a', { activities: [long] })]);
  const sent = [];
  const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush: async (_t, m) => sent.push(m) });
  await jobs.detector.runDetectorPass();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].title, `Perfect ${'L'.repeat(39)}… window`);
});

test('long labels across many activities keep the digest body within 1,500 characters, ending "+ N more"', async () => {
  const activities = Array.from({ length: 50 }, (_, i) => ({ ...ACTIVITY, id: `a${i}`, label: `${i} ${'L'.repeat(300)}` }));
  const db = makeDb([device('a', { activities })]);
  const sent = [];
  const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather, sendPush: async (_t, m) => sent.push(m) });
  await jobs.digest.runDigestPass();
  assert.equal(sent.length, 1);
  const { body } = sent[0];
  assert.ok(body.length <= 1500, `body is ${body.length} characters`);
  const lines = body.split('\n');
  const more = lines.at(-1).match(/^\+ (\d+) more$/);
  assert.ok(more, `last line: ${lines.at(-1)}`);
  assert.equal(lines.length - 1 + Number(more[1]), 50, 'shown + hidden = every line');
  assert.equal(lines[0], `0 ${'L'.repeat(37)}…: Perfect 8–11am`);
});

// --- pass stats ---
for (const pass of ['digest', 'detector']) {
  test(`${pass}: the pass returns its stats`, async () => {
    const db = makeDb([device('a'), device('b'), device('dormant', { activities: [] })]);
    const jobs = makeJobs({ db, getWeather: weatherSpy().getWeather });
    const stats = pass === 'digest' ? await jobs.digest.runDigestPass() : await jobs.detector.runDetectorPass();
    // Each field the tick's health check reads, and each count the stats log
    // line reports, is checked by value. A new stat key is allowed: the logged
    // line is its only other reader.
    const expectedValues = {
      selected: 2, skippedDormant: 1, fetched: 1, cacheHits: 1, provenCells: 0, budgetHit: false, rowLimitHit: false,
      pushed: 2, sends: 2, staleBlanked: 0, failed: 0,
    };
    for (const [statName, expectedValue] of Object.entries(expectedValues)) {
      assert.equal(stats[statName], expectedValue, statName);
    }
    assert.equal(typeof stats.ms, 'number');
  });
}
