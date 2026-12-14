const test = require('node:test');
const assert = require('node:assert/strict');

const { createPerfectWindowDetectorJob } = require('../../src/jobs/perfectWindowDetector');
const { StaleTokenError, createPushSender } = require('../../src/notifications/apns');
const { pushLabel } = require('../../src/jobs/labels');
const { answerDevicesSelect, answerTokenOk, answerNotificationInsert, answerTokenBlank, answerNotificationPrune } = require('./fakeDevicesSelect');
const { apnsResponseError, requestTimeoutError, withConsoleCaptured } = require('./fakeApnsErrors');

// ---------------------------------------------------------------------------
// Fakes. The db fake keeps a STATEFUL notification_state set (keys
// 'device|activity|date') so re-run tests exercise the real dedup semantics:
// INSERT ... ON CONFLICT DO NOTHING reports rowCount 0 on a hit, and the pass's
// prune deletes keys older than (today − 2 days) exactly as the SQL would
// (both statements' text is pinned in fakeDevicesSelect.js).
//
// The fake enforces the dedup and the prune cut-off itself, in JavaScript. So
// these tests prove the job's logic around those statements (insert first,
// push only on rowCount 1, the bucket date it passes), NOT how the INSERT and
// DELETE statements behave on a real PostgreSQL. That was checked once, by
// hand, against a real database before release; no test here proves it.
// ---------------------------------------------------------------------------

function makeDetectorDb(rows, seedKeys = []) {
  const state = new Set(seedKeys);
  const deactivatedDevices = [];
  return {
    state,
    deactivatedDevices,
    query: async (text, params) => {
      // The pass SELECTs, checked clause by clause and evaluated (see
      // fakeDevicesSelect.js), and the accepted-send bookkeeping.
      const answered = answerDevicesSelect(rows, text, params) ?? answerTokenOk(rows, text, params, Date.now);
      if (answered) return answered;
      const blanked = answerTokenBlank(rows, text, params); // token blanked, row kept (ADR-0010)
      if (blanked) {
        deactivatedDevices.push(params[0]);
        return blanked;
      }
      const recorded = answerNotificationInsert(state, text, params);
      if (recorded) return recorded;
      const pruned = answerNotificationPrune(state, text, params);
      if (pruned) return pruned;
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
}

function makeDevice(overrides = {}) {
  return {
    device_id: 'device-1',
    apns_token: 'a1b2c3',
    home_lat: 25.16,
    home_lon: 55.21,
    timezone: 'Asia/Dubai',
    activities: [{ id: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
      thresholds: { temp: { min: 15, max: 35, required: true } } }],
    ...overrides,
  };
}

// forecastStart 03:00Z = 07:00 Asia/Dubai — index i sits at local hour 7 + i.
const FORECAST_START = '2026-08-01T03:00:00Z';
const DUBAI = 'Asia/Dubai';
const fakeWeather = (forecastStart = FORECAST_START, timezone = DUBAI) =>
  async () => ({ forecastStart, timezone, hours: [] });

const cannedResults = (results) => () => results;

function makeSentLog() {
  const sent = [];
  return { sent, sendPush: async (token, message) => { sent.push({ token, message }); } };
}

// db and sent log are injectable so multi-run tests share state across passes.
function runPass({ rows, results, nowIso, forecastStart, timezone, db, sendPush, sent }) {
  const theDb = db || makeDetectorDb(rows);
  const log = makeSentLog();
  const job = createPerfectWindowDetectorJob({
    db: theDb,
    getWeather: fakeWeather(forecastStart, timezone),
    evaluateAll: typeof results === 'function' ? results : cannedResults(results),
    sendPush: sendPush || (sent ? async (t, m) => sent.push({ token: t, message: m }) : log.sendPush),
    now: () => Date.parse(nowIso),
  });
  return job.runDetectorPass().then((stats) => ({ db: theDb, sent: sent || log.sent, stats }));
}

const perfectDay = (dayIndex, startIndex, endIndex) =>
  ({ dayIndex, rating: 'perfect', startIndex, endIndex, duration: endIndex - startIndex });
const nullDay = (dayIndex) => ({ dayIndex, rating: null });

// Cycling result: Perfect today [1, 4) = 07:00–10:00 local.
const PERFECT_BUCKET0 = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  days: [perfectDay(0, 1, 4), nullDay(1), nullDay(2)] }];

// --- one alert per (device, activity, bucket) ---

test('a new Perfect in bucket 0 sends one push and writes one state row', async () => {
  const { db, sent } = await runPass({ rows: [makeDevice()], results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'a1b2c3');
  assert.equal(sent[0].message.title, 'Perfect Cycling window');
  assert.equal(sent[0].message.body, 'Today 8–11am (3h)');
  assert.deepStrictEqual(sent[0].message.payload,
    { type: 'perfectWindow', activityId: 'cycling', bucketDate: '2026-08-01' });
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-08-01']);
});

test('re-running the same forecast sends nothing more', async () => {
  const rows = [makeDevice()];
  const { db, sent } = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z' });
  const second = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T04:30:00Z', db });
  assert.equal(sent.length, 1);
  assert.equal(second.sent.length, 0, 'the dedup row suppresses the second pass');
});

test('a re-based forecastStart (the old startIndex bug) does not re-alert the same real-world window', async () => {
  const rows = [makeDevice()];
  const { db } = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z' });
  // One hour later the provider re-bases: forecastStart 03:00Z, and the SAME
  // 07:00–10:00 window is now [0, 3). Index-keyed dedup would re-alert here.
  const rebased = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [perfectDay(0, 0, 3), nullDay(1)] }];
  const second = await runPass({
    rows, results: rebased, nowIso: '2026-08-01T04:30:00Z',
    forecastStart: '2026-08-01T04:00:00Z', db,
  });
  assert.equal(second.sent.length, 0, 'bucket_date is stable across re-basing');
  assert.equal(db.state.size, 1);
});

// --- Perfect-only + the inherent upgrade path ---

test('a Good-only bucket never alerts; its later upgrade to Perfect does', async () => {
  const rows = [makeDevice()];
  const goodOnly = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [{ dayIndex: 0, rating: 'good', startIndex: 1, endIndex: 4, duration: 3 }, nullDay(1)] }];
  const first = await runPass({ rows, results: goodOnly, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(first.sent.length, 0);
  assert.equal(first.db.state.size, 0, 'Good consumes no dedup key');

  // Upgrade: the bucket's FIRST Perfect alerts inherently — no rating column.
  const second = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T04:30:00Z', db: first.db });
  assert.equal(second.sent.length, 1);
});

// --- horizon ---

test('buckets 0 and 1 both Perfect and new: one combined alert for both; bucket 2 is never named', async () => {
  const results = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [perfectDay(0, 1, 4), perfectDay(1, 25, 28), perfectDay(2, 49, 52)] }];
  const { db, sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(sent.length, 1, 'one message for the Activity, not one per day');
  assert.equal(sent[0].message.body, 'Today 8–11am (3h) · Tomorrow 8–11am (3h)');
  assert.deepStrictEqual([...db.state].sort(),
    ['device-1|cycling|2026-08-01', 'device-1|cycling|2026-08-02'], 'day 2+ belongs to the digest; each named day has its own row');
});

// --- one combined alert when today and tomorrow are both new Perfect (PR-079) ---

const TODAY_AND_TOMORROW = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  days: [perfectDay(0, 1, 4), perfectDay(1, 25, 28), nullDay(2)] }];

test('combined alert: title says windows, body joins each half with " · ", payload keeps its shape with today\'s bucketDate', async () => {
  const { sent, stats } = await runPass({ rows: [makeDevice()], results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(sent.length, 1);
  assert.deepStrictEqual(sent[0].message, {
    title: 'Perfect Cycling windows',
    body: 'Today 8–11am (3h) · Tomorrow 8–11am (3h)',
    payload: { type: 'perfectWindow', activityId: 'cycling', bucketDate: '2026-08-01' },
  });
  assert.equal(stats.pushed, 1);
  assert.equal(stats.sends, 1);
});

test('combined alert: both days\' rows are in the ledger before the push is sent', async () => {
  const rows = [makeDevice()];
  const db = makeDetectorDb(rows);
  let rowsWhenPushWasSent;
  await runPass({
    rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z', db,
    sendPush: async () => { rowsWhenPushWasSent ??= [...db.state].sort(); }, // the first push only
  });
  assert.deepStrictEqual(rowsWhenPushWasSent, ['device-1|cycling|2026-08-01', 'device-1|cycling|2026-08-02']);
});

test('combined alert: a later pass sends nothing more for either day', async () => {
  const rows = [makeDevice()];
  const first = await runPass({ rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z' });
  const second = await runPass({ rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T04:30:00Z', db: first.db });
  assert.equal(second.sent.length, 0);
});

test('only one of the two days is new: a single alert in the single-alert wording (today named earlier; tomorrow new)', async () => {
  const { sent } = await runPass({
    rows: [makeDevice()], results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z',
    db: makeDetectorDb([makeDevice()], ['device-1|cycling|2026-08-01']),
  });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.title, 'Perfect Cycling window');
  assert.equal(sent[0].message.body, 'Tomorrow 8–11am (3h)');
  assert.equal(sent[0].message.payload.bucketDate, '2026-08-02');
});

test('only one of the two days is new: today new, tomorrow already named → today\'s single alert', async () => {
  const { sent } = await runPass({
    rows: [makeDevice()], results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z',
    db: makeDetectorDb([makeDevice()], ['device-1|cycling|2026-08-02']),
  });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.title, 'Perfect Cycling window');
  assert.equal(sent[0].message.body, 'Today 8–11am (3h)');
});

test('today\'s window already ended: tomorrow\'s alert is the single wording, and no row is made for today', async () => {
  // Today's window [1, 4) = 08:00–11:00 Dubai ended; it is 12:30 Dubai.
  const { sent, db } = await runPass({ rows: [makeDevice()], results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T08:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.title, 'Perfect Cycling window');
  assert.equal(sent[0].message.body, 'Tomorrow 8–11am (3h)');
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-08-02']);
});

test('a day that turns Perfect on a later pass, after the other was alerted alone, is still its own single alert', async () => {
  const rows = [makeDevice()];
  const first = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z' });
  const second = await runPass({ rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T04:30:00Z', db: first.db });
  assert.equal(second.sent.length, 1);
  assert.equal(second.sent[0].message.title, 'Perfect Cycling window');
  assert.equal(second.sent[0].message.body, 'Tomorrow 8–11am (3h)');
});

test('combined alert, window already open today: "Now until …" is the first half', async () => {
  // 08:30 Dubai: today's window [1, 4) started at 08:00.
  const { sent } = await runPass({ rows: [makeDevice()], results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T04:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.body, 'Now until 11am · Tomorrow 8–11am (3h)');
});

test('combined alert for a nocturnal Activity: "Tonight … · Tomorrow night …"', async () => {
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [perfectDay(0, 16, 20), perfectDay(1, 40, 42)] }];
  const { sent } = await runPass({
    rows: [nocturnalDevice({ startHour: 22, endHour: 4 })], results, nowIso: '2026-08-01T03:30:00Z',
  });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.title, 'Perfect Stargazing windows');
  assert.equal(sent[0].message.body, 'Tonight 11pm–3am (4h) · Tomorrow night 11pm–1am (2h)');
  assert.equal(sent[0].message.payload.bucketDate, '2026-08-01');
});

test('combined alert: a long Activity label is cut by the same 40-character bound as a single alert', async () => {
  const longLabel = 'Early morning beach run with the whole group '.repeat(6);
  const results = [{ activityId: 'cycling', label: longLabel, displayMetrics: ['temp'], days: TODAY_AND_TOMORROW[0].days }];
  const { sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(sent[0].message.title, `Perfect ${pushLabel(longLabel)} windows`);
  assert.ok([...sent[0].message.title].length <= 'Perfect '.length + 40 + ' windows'.length);
});

test('two Activities each Perfect both days: one combined alert per Activity', async () => {
  const device = makeDevice({ activities: [
    { id: 'cycling', label: 'Cycling', displayMetrics: ['temp'], thresholds: { temp: { min: 15, max: 35, required: true } } },
    { id: 'running', label: 'Running', displayMetrics: ['temp'], thresholds: { temp: { min: 15, max: 35, required: true } } },
  ] });
  const results = ['cycling', 'running'].map((activityId) => ({
    activityId, label: activityId === 'cycling' ? 'Cycling' : 'Running', displayMetrics: ['temp'], days: TODAY_AND_TOMORROW[0].days,
  }));
  const { sent, db } = await runPass({ rows: [device], results, nowIso: '2026-08-01T03:30:00Z' });
  assert.deepStrictEqual(sent.map((s) => s.message.title), ['Perfect Cycling windows', 'Perfect Running windows']);
  assert.equal(db.state.size, 4);
});

test('a combined push APNs refuses counts one failure; both days stay recorded, so nothing is re-sent next pass', async () => {
  const rows = [makeDevice()];
  const { result: first } = await withConsoleCaptured(() => runPass({
    rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T03:30:00Z',
    sendPush: async (pushToken, message) => { throw apnsResponseError(400, 'BadTopic', { token: pushToken, message }); },
  }));
  assert.equal(first.stats.failed, 1);
  assert.equal(first.stats.sends, 1);
  assert.equal(first.db.state.size, 2);
  const second = await runPass({ rows, results: TODAY_AND_TOMORROW, nowIso: '2026-08-01T04:30:00Z', db: first.db });
  assert.equal(second.sent.length, 0);
});

// --- ended vs ongoing (endIndex is EXCLUSIVE — [startIndex, endIndex)) ---

test('an already-ended window neither alerts nor consumes a dedup key', async () => {
  // 13:30 local — the 08:00–11:00 window's end instant (11:00) has passed.
  const { db, sent } = await runPass({ rows: [makeDevice()], results: PERFECT_BUCKET0, nowIso: '2026-08-01T09:30:00Z' });
  assert.equal(sent.length, 0);
  assert.equal(db.state.size, 0, 'skip happens BEFORE the insert');
});

test('an ongoing window alerts with "now until" copy', async () => {
  // 08:30 local — inside [08:00, 11:00).
  const { sent } = await runPass({ rows: [makeDevice()], results: PERFECT_BUCKET0, nowIso: '2026-08-01T04:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.body, 'Now until 11am');
});

test('a window ending exactly now is ended, not ongoing (exclusive bound)', async () => {
  // 11:00 local exactly: end instant == now → ended.
  const { sent } = await runPass({ rows: [makeDevice()], results: PERFECT_BUCKET0, nowIso: '2026-08-01T07:00:00Z' });
  assert.equal(sent.length, 0);
});

// --- nocturnal: evening-keyed bucket_date + "Tonight" copy ---

const nocturnalDevice = (window) => makeDevice({
  activities: [{ id: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    thresholds: { temp: { min: 5, required: true } }, window }],
});

test('nocturnal bucket 0 keys on the EVENING\'s date and reads "Tonight"', async () => {
  // startIndex 15 → 22:00 local Aug 1; endIndex 19 → 02:00 local Aug 2.
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [perfectDay(0, 15, 19), nullDay(1)] }];
  const { db, sent } = await runPass({
    rows: [nocturnalDevice({ startHour: 22, endHour: 2 })], results, nowIso: '2026-08-01T03:30:00Z',
  });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.body, 'Tonight 10pm–2am (4h)');
  assert.deepStrictEqual([...db.state], ['device-1|star|2026-08-01'],
    'the wrapped window\'s early-morning tail belongs to its evening');
});

test('morning-tail nocturnal window (entirely after midnight) still keys on the evening\'s date', async () => {
  // Window 22→4; Perfect 01:00–03:00 local Aug 2 = indices [18, 20), dayIndex 0.
  // hours[18].localDay would be 2026-08-02 — deriving bucket_date from it is the
  // audited trap; dayIndex-based derivation must yield the evening's 2026-08-01.
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [perfectDay(0, 18, 20), nullDay(1)] }];
  const { db, sent } = await runPass({
    rows: [nocturnalDevice({ startHour: 22, endHour: 4 })], results, nowIso: '2026-08-01T03:30:00Z',
  });
  assert.equal(sent.length, 1);
  assert.deepStrictEqual([...db.state], ['device-1|star|2026-08-01']);
});

test('jitter shifting a night\'s window across midnight neither re-alerts nor consumes the next night\'s key', async () => {
  const rows = [nocturnalDevice({ startHour: 22, endHour: 4 })];
  // First run: Perfect 23:00–01:00 = [16, 18), dayIndex 0 → alerts, key 2026-08-01.
  const first = await runPass({
    rows,
    results: [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      days: [perfectDay(0, 16, 18), nullDay(1)] }],
    nowIso: '2026-08-01T03:30:00Z',
  });
  assert.equal(first.sent.length, 1);

  // Jitter: the same night's window shifts to 00:00–02:00 = [17, 19) — now
  // entirely past midnight, but still dayIndex 0. Must NOT re-alert.
  const second = await runPass({
    rows,
    results: [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      days: [perfectDay(0, 17, 19), nullDay(1)] }],
    nowIso: '2026-08-01T04:30:00Z', db: first.db,
  });
  assert.equal(second.sent.length, 0, 'same night, same key — jitter cannot re-alert');

  // The NEXT night (dayIndex 1, evening Aug 2) has its own key and still alerts.
  const third = await runPass({
    rows,
    results: [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      days: [perfectDay(0, 17, 19), perfectDay(1, 40, 42)] }],
    nowIso: '2026-08-01T05:30:00Z', db: first.db,
  });
  assert.equal(third.sent.length, 1, 'the misfiled-key failure mode: next night must not be suppressed');
  assert.equal(third.sent[0].message.payload.bucketDate, '2026-08-02');
  assert.equal(third.sent[0].message.body, 'Tomorrow night 11pm–1am (2h)');
});

// --- independence + races ---

test('two activities on one device get independent state rows and pushes', async () => {
  const device = makeDevice({
    activities: [
      { id: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
        thresholds: { temp: { min: 15, max: 35, required: true } } },
      { id: 'run', label: 'Running', displayMetrics: ['temp'],
        thresholds: { temp: { min: 10, max: 30, required: true } } },
    ],
  });
  const results = [
    { activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'], days: [perfectDay(0, 1, 4)] },
    { activityId: 'run', label: 'Running', displayMetrics: ['temp'], days: [perfectDay(0, 2, 5)] },
  ];
  const { db, sent } = await runPass({ rows: [device], results, nowIso: '2026-08-01T03:30:00Z' });
  assert.equal(sent.length, 2);
  assert.deepStrictEqual([...db.state].sort(),
    ['device-1|cycling|2026-08-01', 'device-1|run|2026-08-01']);
});

test('an insert conflict (concurrent-pass race) sends no duplicate push', async () => {
  const db = makeDetectorDb([makeDevice()], ['device-1|cycling|2026-08-01']);
  const { sent } = await runPass({ results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z', db });
  assert.equal(sent.length, 0, 'insert-first: only an actual insert may push');
});

// --- pruning ---

test('each pass prunes state rows older than today − 2 days', async () => {
  const db = makeDetectorDb([makeDevice()], [
    'device-1|cycling|2026-07-29', // < cutoff → pruned
    'device-1|cycling|2026-07-30', // == cutoff → kept (strict <)
  ]);
  await runPass({ results: [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [nullDay(0), nullDay(1)] }], nowIso: '2026-08-01T03:30:00Z', db });
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-07-30']);
});

// --- stale token + isolation (ADR-0010 never-erase: deactivate, keep state) ---

test('StaleTokenError blanks the token, KEEPS the row and its state rows, logs, and stops its remaining alerts', async () => {
  const rows = [
    makeDevice({ device_id: 'stale', apns_token: 'dead' }),
    makeDevice({ device_id: 'alive', apns_token: 'live' }),
  ];
  const db = makeDetectorDb(rows);
  const sent = [];
  const results = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [perfectDay(0, 1, 4), perfectDay(1, 25, 28)] }];
  const job = createPerfectWindowDetectorJob({
    db,
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(results),
    sendPush: async (token, message) => {
      if (token === 'dead') throw new StaleTokenError('gone');
      sent.push({ token, message });
    },
    now: () => Date.parse('2026-08-01T03:30:00Z'),
  });
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(' '));
  let stats;
  try {
    stats = await job.runDetectorPass();
  } finally {
    console.warn = originalWarn;
  }
  assert.deepStrictEqual(db.deactivatedDevices, ['stale'], 'dead push addresses must not accumulate');
  // A stale answer is a send that blanked a token, not a failure: counting it
  // as failed would make a wave of stale tokens look like an unhealthy tick.
  assert.equal(stats.failed, 0, 'a stale-token answer is not a failed send');
  assert.equal(stats.staleBlanked, 1);
  const staleRow = rows.find((r) => r.device_id === 'stale');
  assert.equal(staleRow.apns_token, null, 'only the token is blanked');
  assert.ok(
    warnings.some((w) => w.includes('stale') && w.includes('token blanked, row kept')),
    'the deactivation is never silent (2026-08-19 debugging-session rule)'
  );
  // Nothing was deleted, so nothing cascades: both keys the stale device
  // consumed before its push failed SURVIVE the deactivation.
  assert.deepStrictEqual([...db.state].sort(), [
    'alive|cycling|2026-08-01',
    'alive|cycling|2026-08-02',
    'stale|cycling|2026-08-01',
    'stale|cycling|2026-08-02',
  ]);
  // Both days went out as one combined message per device; the stale device's
  // single send was refused, so only the healthy device's message was sent.
  assert.equal(sent.length, 1, 'the healthy device still gets its combined alert');
  assert.equal(sent[0].message.body, 'Today 8–11am (3h) · Tomorrow 8–11am (3h)');
  assert.ok(sent.every((s) => s.token === 'live'), 'nothing is sent to the blanked token');
});

test('a deactivated (token-less) row is never selected: no weather call, no push, no key consumed', async () => {
  let weatherCalls = 0;
  const db = makeDetectorDb([makeDevice({ device_id: 'dormant', apns_token: null })]);
  const { sent, sendPush } = makeSentLog();
  const job = createPerfectWindowDetectorJob({
    db,
    getWeather: async () => { weatherCalls++; return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] }; },
    evaluateAll: cannedResults(PERFECT_BUCKET0),
    sendPush,
    now: () => Date.parse('2026-08-01T03:30:00Z'),
  });
  await job.runDetectorPass();
  assert.equal(weatherCalls, 0, 'dormant-for-push rows are filtered in SQL — the weather call is saved too');
  assert.equal(sent.length, 0);
  assert.equal(db.state.size, 0);
});

test('one device failing never stops the pass', async () => {
  const rows = [
    makeDevice({ device_id: 'broken', home_lat: 0, home_lon: 0 }),
    makeDevice({ device_id: 'healthy', apns_token: 'healthy-token' }),
  ];
  const db = makeDetectorDb(rows);
  const { sent, sendPush } = makeSentLog();
  const job = createPerfectWindowDetectorJob({
    db,
    getWeather: async (lat) => {
      if (lat === 0) throw new Error('provider exploded');
      return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] };
    },
    evaluateAll: cannedResults(PERFECT_BUCKET0),
    sendPush,
    now: () => Date.parse('2026-08-01T03:30:00Z'),
  });
  const stats = await job.runDetectorPass();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'healthy-token');
  assert.equal(stats.failed, 1, 'the broken device is counted as one failure');
});

test('a dormant (empty) snapshot is never evaluated and sends nothing', async () => {
  let evaluated = false;
  const { sent } = await runPass({
    rows: [makeDevice({ activities: [] })],
    results: () => { evaluated = true; return []; },
    nowIso: '2026-08-01T03:30:00Z',
  });
  assert.equal(evaluated, false, 'dormant rows are filtered in SQL, before any weather call');
  assert.equal(sent.length, 0);
});

// --- log redaction: a non-stale APNs error logs its reason and status only ---
test('a non-stale APNs error is logged with reason, status and a device id prefix — never the token or the copy', async () => {
  const deviceId = '9F3A0C1E-4B2D-4E8A-9C61-0D2B7A5E3F10';
  const token = 'cd'.repeat(32);
  const { lines, result: { stats } } = await withConsoleCaptured(() => runPass({
    rows: [makeDevice({ device_id: deviceId, apns_token: token })],
    results: PERFECT_BUCKET0,
    nowIso: '2026-08-01T03:30:00Z',
    sendPush: async (pushToken, message) => { throw apnsResponseError(403, 'TopicDisallowed', { token: pushToken, message }); },
  }));
  assert.equal(stats.failed, 1, 'a refused send is counted as a failure');
  const logged = lines.join('\n');
  assert.ok(!logged.includes(token), 'no device token in the logs');
  assert.ok(!logged.includes('Today 8–11am (3h)'), 'no notification copy in the logs');
  assert.ok(!logged.includes(deviceId), 'only a prefix of the device id');
  const apnsLine = lines.find((line) => line.includes('TopicDisallowed'));
  assert.ok(apnsLine, 'the APNs reason is logged');
  assert.match(apnsLine, /403/);
  assert.match(apnsLine, /9F3A0C1E/);
});

test('a send with no APNs answer is logged with the error class name and code — never the token or the copy', async () => {
  const token = 'cd'.repeat(32);
  const { lines, result: { stats } } = await withConsoleCaptured(() => runPass({
    rows: [makeDevice({ apns_token: token })],
    results: PERFECT_BUCKET0,
    nowIso: '2026-08-01T03:30:00Z',
    sendPush: async () => { throw requestTimeoutError(); },
  }));
  assert.equal(stats.failed, 1, 'a send with no answer is counted as a failure');
  const sendLine = lines.find((line) => line.includes('push not accepted'));
  assert.ok(sendLine, 'the failed send is logged');
  assert.match(sendLine, /HeadersTimeoutError/);
  assert.match(sendLine, /UND_ERR_HEADERS_TIMEOUT/);
  const logged = lines.join('\n');
  assert.ok(!logged.includes(token), 'no device token in the logs');
  assert.ok(!logged.includes('Today 8–11am (3h)'), 'no notification copy in the logs');
});

test('a non-stale send error counts one failure and stops that device\'s remaining alerts this pass', async () => {
  // Two Activities, each Perfect today: the first send is refused (not stale),
  // so the second Activity gets no alert this pass.
  const device = makeDevice({ activities: [
    { id: 'cycling', label: 'Cycling', displayMetrics: ['temp'], thresholds: { temp: { min: 15, max: 35, required: true } } },
    { id: 'running', label: 'Running', displayMetrics: ['temp'], thresholds: { temp: { min: 15, max: 35, required: true } } },
  ] });
  const twoActivitiesPerfectToday = ['cycling', 'running'].map((activityId) => ({
    activityId, label: activityId, displayMetrics: ['temp'], days: [perfectDay(0, 1, 4), nullDay(1)] }));
  const sendAttempts = [];
  const { result: { stats } } = await withConsoleCaptured(() => runPass({
    rows: [device],
    results: twoActivitiesPerfectToday,
    nowIso: '2026-08-01T03:30:00Z',
    sendPush: async (pushToken, message) => {
      sendAttempts.push(message.body);
      throw apnsResponseError(400, 'BadTopic', { token: pushToken, message });
    },
  }));
  assert.equal(sendAttempts.length, 1, 'after a refusal the device gets no second alert this pass');
  assert.equal(stats.failed, 1);
  assert.equal(stats.pushed, 0);
});

test('a refused push does not prove the token (token_last_ok_at stays unset)', async () => {
  const refusedRow = makeDevice();
  await withConsoleCaptured(() => runPass({
    rows: [refusedRow],
    results: PERFECT_BUCKET0,
    nowIso: '2026-08-01T03:30:00Z',
    sendPush: async (pushToken, message) => { throw apnsResponseError(400, 'BadTopic', { token: pushToken, message }); },
  }));
  assert.equal(refusedRow.token_last_ok_at ?? null, null);
});

// The stop applies to the whole device, not just the activity whose send failed.
for (const [failureName, makeFailure] of [
  ['a refused send', (pushToken, message) => apnsResponseError(400, 'BadTopic', { token: pushToken, message })],
  ['a stale token', () => new StaleTokenError('gone')],
]) {
  test(`${failureName} on one activity stops the device's alerts for its other activities this pass`, async () => {
    const device = makeDevice({
      activities: [
        { id: 'cycling', label: 'Cycling', displayMetrics: ['temp'], thresholds: { temp: { min: 15, max: 35, required: true } } },
        { id: 'run', label: 'Running', displayMetrics: ['temp'], thresholds: { temp: { min: 10, max: 30, required: true } } },
      ],
    });
    const results = [
      { activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'], days: [perfectDay(0, 1, 4)] },
      { activityId: 'run', label: 'Running', displayMetrics: ['temp'], days: [perfectDay(0, 2, 5)] },
    ];
    const sendAttempts = [];
    await withConsoleCaptured(() => runPass({
      rows: [device], results, nowIso: '2026-08-01T03:30:00Z',
      sendPush: async (pushToken, message) => { sendAttempts.push(message.payload.activityId); throw makeFailure(pushToken, message); },
    }));
    assert.deepStrictEqual(sendAttempts, ['cycling']);
  });
}

// --- quiet hours: no alert from 22:00 until 07:00 in the device's stored zone ---

const TOMORROW_PERFECT = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  days: [nullDay(0), perfectDay(1, 25, 28)] }];

// Local Dubai hour h on 2026-08-01 = (h − 4):00Z.
for (const { localHourLabel, nowIso, alerts } of [
  { localHourLabel: '21:00', nowIso: '2026-08-01T17:00:00Z', alerts: true },
  { localHourLabel: '22:00', nowIso: '2026-08-01T18:00:00Z', alerts: false },
  { localHourLabel: '06:00', nowIso: '2026-08-01T02:00:00Z', alerts: false },
  { localHourLabel: '07:00', nowIso: '2026-08-01T03:00:00Z', alerts: true },
]) {
  test(`quiet-hours boundary at ${localHourLabel} local: ${alerts ? 'alerts' : 'does not alert'}`, async () => {
    const { db, sent, stats } = await runPass({ rows: [makeDevice()], results: TOMORROW_PERFECT, nowIso });
    assert.equal(sent.length, alerts ? 1 : 0);
    assert.equal(db.state.size, alerts ? 1 : 0);
    assert.equal(stats.skippedQuiet, alerts ? 0 : 1);
  });
}

test('a quiet device makes no weather call, draws nothing from the cell budget and consumes no key', async () => {
  const claims = [];
  const budget = { claim: (cell, options) => { claims.push({ cell, options }); return 'fetch'; } };
  let weatherCalls = 0;
  const db = makeDetectorDb([makeDevice()]);
  const job = createPerfectWindowDetectorJob({
    db,
    getWeather: async () => { weatherCalls += 1; return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] }; },
    evaluateAll: cannedResults(TOMORROW_PERFECT),
    sendPush: async () => { throw new Error('a quiet device must get no push'); },
    now: () => Date.parse('2026-08-01T19:00:00Z'), // 23:00 Dubai
  });
  const stats = await job.runDetectorPass({ budget });
  assert.equal(weatherCalls, 0);
  assert.deepStrictEqual(claims, []);
  assert.equal(db.state.size, 0);
  assert.equal(stats.skippedQuiet, 1);
  assert.equal(stats.fetched + stats.cacheHits, 0);
});

test('quiet hours follow the row\'s stored zone: 23:00 Dubai is quiet, the same instant in London (20:00) is not', async () => {
  const rows = [makeDevice({ device_id: 'dubai' }), makeDevice({ device_id: 'london', timezone: 'Europe/London', apns_token: 'london-token' })];
  const { stats, sent } = await runPass({
    rows, results: TOMORROW_PERFECT, nowIso: '2026-08-01T19:00:00Z', timezone: 'Europe/London',
  });
  assert.equal(stats.skippedQuiet, 1);
  assert.deepStrictEqual(sent.map((s) => s.token), ['london-token']);
});

test('a held alert is not queued: quiet pass sends nothing, and the 07:00 pass alerts once for the still-unnamed day', async () => {
  const rows = [makeDevice()];
  const quiet = await runPass({ rows, results: TOMORROW_PERFECT, nowIso: '2026-08-01T19:00:00Z' });
  assert.equal(quiet.sent.length, 0);
  const morning = await runPass({ rows, results: TOMORROW_PERFECT, nowIso: '2026-08-02T03:00:00Z', db: quiet.db });
  assert.equal(morning.sent.length, 1);
});

test('the stale-token warning names only the first 8 characters of the install id', async () => {
  const fullInstallId = '9f3a0c1e-5b7d-4e2a-8c61-aa11bb22cc33';
  const rows = [makeDevice({ device_id: fullInstallId, apns_token: 'dead' })];
  const results = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [perfectDay(0, 1, 4), perfectDay(1, 25, 28)] }];
  const job = createPerfectWindowDetectorJob({
    db: makeDetectorDb(rows),
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(results),
    sendPush: async () => { throw new StaleTokenError('gone'); },
    now: () => Date.parse('2026-08-01T03:30:00Z'),
  });
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(' '));
  try {
    await job.runDetectorPass();
  } finally {
    console.warn = originalWarn;
  }
  const staleWarnings = warnings.filter((w) => w.includes('token blanked, row kept'));
  assert.equal(staleWarnings.length, 1);
  assert.ok(staleWarnings[0].includes('device 9f3a0c1e…'), `expected the 8-character prefix, got: ${staleWarnings[0]}`);
  assert.ok(!staleWarnings[0].includes(fullInstallId), 'the full install id must not be logged');
  assert.ok(!staleWarnings[0].includes('9f3a0c1e-5b7d'), 'nothing beyond the first 8 characters');
});

// --- one retry on a passing APNs failure (PR-032), through the real seam ---

test('a 503 on the first try is retried inside the same send: one alert, one dedup row, no failure counted', async () => {
  const transportCalls = [];
  const transport = {
    send: async (token, message) => {
      transportCalls.push({ token, message });
      if (transportCalls.length === 1) throw apnsResponseError(503, 'ServiceUnavailable', { token, message });
    },
  };
  const { sendPush } = createPushSender({ transport, sleep: async () => {} });
  const { db, stats } = await runPass({ rows: [makeDevice()], results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z', sendPush });
  assert.equal(transportCalls.length, 2, 'APNs was tried twice');
  assert.deepStrictEqual(transportCalls[1], transportCalls[0], 'the same alert, not a second one');
  assert.equal(stats.pushed, 1);
  assert.equal(stats.sends, 1);
  assert.equal(stats.failed, 0);
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-08-01']);
});

test('a 503 that persists fails the device for the pass after exactly two tries, and the next pass does not re-alert', async () => {
  const transportCalls = [];
  const transport = {
    send: async (token, message) => {
      transportCalls.push(token);
      throw apnsResponseError(503, 'ServiceUnavailable', { token, message });
    },
  };
  const { sendPush } = createPushSender({ transport, sleep: async () => {} });
  const rows = [makeDevice()];
  const { db, stats } = await withConsoleCaptured(() =>
    runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T03:30:00Z', sendPush })).then(({ result }) => result);
  assert.equal(transportCalls.length, 2);
  assert.equal(stats.failed, 1);
  assert.equal(stats.pushed, 0);
  const second = await runPass({ rows, results: PERFECT_BUCKET0, nowIso: '2026-08-01T04:30:00Z', db, sendPush });
  assert.equal(second.stats.sends, 0, 'the dedup row was written before the push, so no second alert follows');
});
