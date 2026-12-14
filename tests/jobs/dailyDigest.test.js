const test = require('node:test');
const assert = require('node:assert/strict');

const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { StaleTokenError } = require('../../src/notifications/apns');
const { bucketDate, dateOnlyString } = require('../../src/weather/timeBoundary');
const { answerDevicesSelect, answerTokenOk, answerDigestMarker, answerNotificationInsert, answerTokenBlank, NOTIFICATION_INSERT_TEXT } = require('./fakeDevicesSelect');
const { RECORD_NOTIFICATION_SQL } = require('../../src/jobs/notificationState');
const { apnsResponseError, requestTimeoutError, withConsoleCaptured } = require('./fakeApnsErrors');

// ---------------------------------------------------------------------------
// Fakes. The db fake returns rows in the REAL pg driver shape — in particular
// last_digest_date as a JS Date at local midnight (pg does new Date(y, m-1, d)
// for DATE columns). A string-returning fake would mask the §7 type trap.
// ---------------------------------------------------------------------------

function makeJobDb(rows) {
  const deactivated = [];
  const markers = [];
  const state = new Set(); // notification_state keys 'device|activity|date'
  const statements = [];
  return {
    deactivated,
    markers,
    state,
    statements,
    query: async (text, params) => {
      statements.push({ text, params });
      const recorded = answerNotificationInsert(state, text, params);
      if (recorded) return recorded;
      // The pass SELECTs: each clause is checked, then evaluated — a job SQL
      // missing the token filter would throw, not see blank-token rows.
      const selected = answerDevicesSelect(rows, text, params);
      if (selected) return selected;
      const blanked = answerTokenBlank(rows, text, params); // token blanked, row kept (ADR-0010)
      if (blanked) {
        deactivated.push(params[0]);
        return blanked;
      }
      // `markers` lists the digest dates still claimed: a claim that updated a
      // row adds one, a restore that updated a row removes it.
      const marked = answerDigestMarker(rows, text, params);
      if (marked) {
        if (marked.rowCount === 1 && params.length === 2) markers.push({ deviceId: params[0], date: params[1] });
        if (marked.rowCount === 1 && params.length === 3) {
          const claimed = markers.findIndex((m) => m.deviceId === params[0] && m.date === params[1]);
          if (claimed !== -1) markers.splice(claimed, 1);
        }
        return marked;
      }
      const tokenOk = answerTokenOk(rows, text, params, Date.now);
      if (tokenOk) return tokenOk;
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
    last_digest_date: null,
    ...overrides,
  };
}

// forecastStart 02:00Z = 06:00 Asia/Dubai — index i sits at local hour 6 + i.
const FORECAST_START = '2026-08-01T02:00:00Z';
const DUBAI = 'Asia/Dubai';
const fakeWeather = (forecastStart = FORECAST_START, timezone = DUBAI) =>
  async () => ({ forecastStart, timezone, hours: [] });

// evaluateAll fake: returns canned results, echoing the engine's contract shape.
const cannedResults = (results) => () => results;

function makeSentLog() {
  const sent = [];
  return { sent, sendPush: async (token, message) => { sent.push({ token, message }); } };
}

function runPass({ rows, results, nowIso, forecastStart, timezone, sendPush }) {
  const db = makeJobDb(rows);
  const log = makeSentLog();
  const job = createDailyDigestJob({
    db,
    getWeather: fakeWeather(forecastStart, timezone),
    evaluateAll: typeof results === 'function' ? results : cannedResults(results),
    sendPush: sendPush || log.sendPush,
    now: () => Date.parse(nowIso),
  });
  return job.runDigestPass().then((stats) => ({ db, sent: log.sent, stats }));
}

const PERFECT_DAY0 = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  days: [{ dayIndex: 0, rating: 'perfect', startIndex: 1, endIndex: 4, duration: 3 }] }];

// --- local-6am selection across zones ---
test('devices in different zones fire on different passes (Dubai vs Toronto)', async () => {
  const rows = [
    makeDevice({ device_id: 'dubai', timezone: 'Asia/Dubai' }),
    makeDevice({ device_id: 'toronto', timezone: 'America/Toronto' }),
  ];
  // 02:30Z: Dubai 06:30 (eligible), Toronto 22:30 previous day (not eligible).
  let { sent } = await runPass({ rows, results: PERFECT_DAY0, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, rows[0].apns_token);

  // 10:30Z: Dubai 14:30 (past noon — skip), Toronto 06:30 (eligible).
  const rows2 = [
    makeDevice({ device_id: 'dubai', timezone: 'Asia/Dubai', apns_token: 'dubai-token' }),
    makeDevice({ device_id: 'toronto', timezone: 'America/Toronto', apns_token: 'toronto-token' }),
  ];
  ({ sent } = await runPass({ rows: rows2, results: PERFECT_DAY0, nowIso: '2026-08-01T10:30:00Z' }));
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'toronto-token');
});

// --- catch-up band (6 <= h < 12, audit 2026-07-16) ---
test('a missed 6am tick is caught up once at 7–11 local; past noon is skipped', async () => {
  const rows = [makeDevice()];
  // 05:30Z = 09:30 Dubai — inside the catch-up band.
  let result = await runPass({ rows, results: PERFECT_DAY0, nowIso: '2026-08-01T05:30:00Z' });
  assert.equal(result.sent.length, 1, 'catch-up at 9:30 local delivers');
  assert.deepStrictEqual(result.db.markers, [{ deviceId: 'device-1', date: '2026-08-01' }]);

  // 08:30Z = 12:30 Dubai — past noon, a "morning" digest is worse than none.
  result = await runPass({ rows: [makeDevice()], results: PERFECT_DAY0, nowIso: '2026-08-01T08:30:00Z' });
  assert.equal(result.sent.length, 0);

  // 01:30Z = 05:30 Dubai — before the band.
  result = await runPass({ rows: [makeDevice()], results: PERFECT_DAY0, nowIso: '2026-08-01T01:30:00Z' });
  assert.equal(result.sent.length, 0);
});

// --- sent-today suppression with the REAL driver Date shape (§7 type trap) ---
test('a device already sent today (Date-object marker) is suppressed; yesterday is not', async () => {
  // pg driver shape: DATE 2026-08-01 -> new Date(2026, 7, 1) at LOCAL midnight.
  const sentToday = makeDevice({ last_digest_date: new Date(2026, 7, 1) });
  let result = await runPass({ rows: [sentToday], results: PERFECT_DAY0, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(result.sent.length, 0, 'marker == local today → one push per device per day');

  const sentYesterday = makeDevice({ last_digest_date: new Date(2026, 6, 31) });
  result = await runPass({ rows: [sentYesterday], results: PERFECT_DAY0, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(result.sent.length, 1, 'marker < local today → sends');
  assert.deepStrictEqual(result.db.markers, [{ deviceId: 'device-1', date: '2026-08-01' }]);
});

// --- per-device error isolation ---
test('one device failing never stops the pass', async () => {
  const rows = [
    makeDevice({ device_id: 'broken', home_lat: 0, home_lon: 0 }),
    makeDevice({ device_id: 'healthy', apns_token: 'healthy-token' }),
  ];
  const db = makeJobDb(rows);
  const { sent, sendPush } = makeSentLog();
  const job = createDailyDigestJob({
    db,
    getWeather: async (lat) => {
      if (lat === 0) throw new Error('provider exploded');
      return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] };
    },
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush,
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  await job.runDigestPass();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'healthy-token');
});

// --- no qualifying windows → no push, marker NOT set ---
test('nothing qualifying (all-null days) sends nothing and leaves the marker unset', async () => {
  const results = [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
    days: [{ dayIndex: 0, rating: null }, { dayIndex: 1, rating: null }, { dayIndex: 2, rating: null }] }];
  const { db, sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent.length, 0);
  assert.equal(db.markers.length, 0, 'a later pass in the band may still deliver if the forecast improves');
});

test('a dormant (empty) snapshot is never evaluated and sends nothing', async () => {
  let evaluated = false;
  const { sent } = await runPass({
    rows: [makeDevice({ activities: [] })],
    results: () => { evaluated = true; return []; },
    nowIso: '2026-08-01T02:30:00Z',
  });
  assert.equal(evaluated, false, 'dormant rows are filtered in SQL, before any weather call');
  assert.equal(sent.length, 0);
});

// --- copy composition ---
test('diurnal today line: "Cycling: Perfect 7–10am" (global indices → location-local clock)', async () => {
  // forecastStart 06:00 local; window [startIndex 1, endIndex 4) = 07:00–10:00.
  const { sent } = await runPass({ rows: [makeDevice()], results: PERFECT_DAY0, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message.title, 'Daily Report');
  assert.equal(sent[0].message.body, 'Cycling: Perfect 7–10am');
  assert.deepStrictEqual(sent[0].message.payload, { type: 'dailyDigest' });
});

test('nocturnal bucket 0 reads "tonight" with a cross-midnight range (window from the SNAPSHOT, not the results)', async () => {
  const device = makeDevice({
    activities: [{ id: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      thresholds: { temp: { min: 5, required: true } }, window: { startHour: 22, endHour: 2 } }],
  });
  // results echo NO window field (input-only) — nocturnal detection must read the snapshot.
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [{ dayIndex: 0, rating: 'perfect', startIndex: 16, endIndex: 20, duration: 4 }] }];
  // startIndex 16 → 22:00 local; endIndex 20 → 02:00 next day.
  const { sent } = await runPass({ rows: [device], results, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Stargazing: Perfect tonight 10pm–2am');
});

test('good rating composes as Good; a "no window today" activity is omitted from the today section', async () => {
  const results = [
    { activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
      days: [{ dayIndex: 0, rating: 'good', startIndex: 1, endIndex: 4, duration: 3 }] },
    { activityId: 'run', label: 'Running', displayMetrics: ['temp'],
      days: [{ dayIndex: 0, rating: null }] },
  ];
  const { sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Cycling: Good 7–10am');
});

test('days-ahead: earliest Perfect from bucket 1 on — an 8-bucket tail-day Perfect appears (a hardcoded 2–6 would hide it)', async () => {
  const day = (dayIndex, rating) => rating
    ? { dayIndex, rating, startIndex: dayIndex * 24, endIndex: dayIndex * 24 + 3, duration: 3 }
    : { dayIndex, rating: null };
  const results = [
    { activityId: 'fishing', label: 'Fishing', displayMetrics: ['temp'],
      days: [day(0, null), day(1, null), day(2, null), day(3, null), day(4, null), day(5, null), day(6, null), day(7, 'perfect')] },
  ];
  const { sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T02:30:00Z' });
  // day 0 = 2026-08-01 (Sat); bucket 7 = 2026-08-08 (Sat).
  assert.equal(bucketDate(FORECAST_START, DUBAI, 7), '2026-08-08');
  assert.equal(sent[0].message.body, 'Sat: Perfect for Fishing');
});

// --- the digest names tomorrow (bucket 1) ---

const daysFrom = (ratingsByDay) => ratingsByDay.map((rating, dayIndex) => rating
  ? { dayIndex, rating, startIndex: dayIndex * 24 + 1, endIndex: dayIndex * 24 + 4, duration: 3 }
  : { dayIndex, rating: null });
const cyclingWith = (ratingsByDay) => [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  days: daysFrom(ratingsByDay) }];

test('a Perfect tomorrow reads "Tomorrow: Perfect for Cycling"', async () => {
  const { sent } = await runPass({ rows: [makeDevice()], results: cyclingWith([null, 'perfect', null]), nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Tomorrow: Perfect for Cycling');
});

test('bucket 2 keeps the weekday form', async () => {
  const { sent } = await runPass({ rows: [makeDevice()], results: cyclingWith([null, null, 'perfect']), nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Mon: Perfect for Cycling'); // day 0 = Sat 2026-08-01
});

test('only the first Perfect day is named: tomorrow and Thursday both Perfect → only the Tomorrow line', async () => {
  const { sent } = await runPass({ rows: [makeDevice()], results: cyclingWith([null, 'perfect', null, null, null, null, 'perfect']), nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Tomorrow: Perfect for Cycling');
});

test('tomorrow Good and a later day Perfect → the weekday line, no Tomorrow line', async () => {
  const { sent } = await runPass({ rows: [makeDevice()], results: cyclingWith([null, 'good', null, null, null, null, 'perfect']), nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Fri: Perfect for Cycling'); // bucket 6 = Fri 2026-08-07
});

// --- the digest records the Perfect dates it named, after APNs accepts ---

test('recorded dates are exactly the named Perfect ones: Perfect today + the days-ahead hit', async () => {
  const { db, stats } = await runPass({ rows: [makeDevice()], results: cyclingWith(['perfect', null, 'good', 'perfect']), nowIso: '2026-08-01T02:30:00Z' });
  assert.deepStrictEqual([...db.state].sort(), ['device-1|cycling|2026-08-01', 'device-1|cycling|2026-08-04']);
  assert.equal(stats.recorded, 2);
});

test('recorded counts only the rows actually inserted: a date the detector already holds is not counted', async () => {
  const rows = [makeDevice()];
  const db = makeJobDb(rows);
  db.state.add('device-1|cycling|2026-08-01'); // an earlier alert already named today
  const log = makeSentLog();
  const job = createDailyDigestJob({
    db, getWeather: fakeWeather(), evaluateAll: cannedResults(cyclingWith(['perfect', 'perfect'])),
    sendPush: log.sendPush, now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const stats = await job.runDigestPass();
  assert.deepStrictEqual([...db.state].sort(), ['device-1|cycling|2026-08-01', 'device-1|cycling|2026-08-02']);
  assert.equal(stats.recorded, 1);
});

test('a Good today line is not recorded; Perfect tomorrow is', async () => {
  const { db, sent } = await runPass({ rows: [makeDevice()], results: cyclingWith(['good', 'perfect']), nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent[0].message.body, 'Cycling: Good 7–10am\nTomorrow: Perfect for Cycling');
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-08-02']);
});

test('a nocturnal Activity records the evening date of its Perfect tonight', async () => {
  const device = makeDevice({
    activities: [{ id: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      thresholds: { temp: { min: 5, required: true } }, window: { startHour: 22, endHour: 2 } }],
  });
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [{ dayIndex: 0, rating: 'perfect', startIndex: 16, endIndex: 20, duration: 4 }] }];
  const { db } = await runPass({ rows: [device], results, nowIso: '2026-08-01T02:30:00Z' });
  assert.deepStrictEqual([...db.state], ['device-1|star|2026-08-01']);
});

test('the record statement is the detector\'s, character for character, and the push carries exactly { title, body, payload }', async () => {
  const { db, sent } = await runPass({ rows: [makeDevice()], results: cyclingWith(['perfect']), nowIso: '2026-08-01T02:30:00Z' });
  const inserts = db.statements.filter((s) => s.text.startsWith('INSERT INTO notification_state'));
  assert.equal(inserts.length, 1);
  assert.equal(inserts[0].text, NOTIFICATION_INSERT_TEXT);
  assert.equal(inserts[0].text, RECORD_NOTIFICATION_SQL);
  assert.deepStrictEqual(Object.keys(sent[0].message).sort(), ['body', 'payload', 'title']);
});

test('a failing record write is logged with an 8-character device id and changes neither pushed nor failed', async () => {
  const rows = [makeDevice({ device_id: 'abcdef12-3456-7890' })];
  const db = makeJobDb(rows);
  const realQuery = db.query;
  db.query = async (text, params) => {
    if (text.startsWith('INSERT INTO notification_state')) throw Object.assign(new Error('boom token a1b2c3'), { name: 'DbError' });
    return realQuery(text, params);
  };
  const log = makeSentLog();
  const job = createDailyDigestJob({
    db, getWeather: fakeWeather(), evaluateAll: cannedResults(cyclingWith(['perfect'])),
    sendPush: log.sendPush, now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const { lines, result: stats } = await withConsoleCaptured(() => job.runDigestPass());
  const logged = lines.join('\n');
  assert.equal(log.sent.length, 1, 'the digest stands');
  assert.equal(stats.pushed, 1);
  assert.equal(stats.failed, 0);
  assert.equal(stats.recorded, 0);
  assert.match(logged, /daily digest: device abcdef12… named Perfect date not recorded/);
  assert.ok(!logged.includes('a1b2c3'), 'no token in the log');
  assert.ok(!logged.includes('abcdef12-3456'), 'only the first 8 characters of the device id');
});

test('a refused, stale or unanswered digest records nothing', async () => {
  for (const failure of [
    apnsResponseError(500, 'InternalServerError', { token: 'a1b2c3', message: { title: 't', body: 'b' } }),
    new StaleTokenError('gone'),
    requestTimeoutError(),
  ]) {
    const { db, stats } = await runPass({
      rows: [makeDevice()], results: cyclingWith(['perfect', 'perfect']), nowIso: '2026-08-01T02:30:00Z',
      sendPush: async () => { throw failure; },
    });
    assert.equal(db.state.size, 0);
    assert.equal(stats.recorded, 0);
  }
});

test('a 6-bucket nocturnal horizon is never over-indexed and its tail Perfect surfaces', async () => {
  const device = makeDevice({
    activities: [{ id: 'star', label: 'Stargazing', displayMetrics: ['temp'],
      thresholds: { temp: { min: 5, required: true } }, window: { startHour: 22, endHour: 2 } }],
  });
  const results = [{ activityId: 'star', label: 'Stargazing', displayMetrics: ['temp'],
    days: [
      { dayIndex: 0, rating: null }, { dayIndex: 1, rating: null }, { dayIndex: 2, rating: null },
      { dayIndex: 3, rating: null }, { dayIndex: 4, rating: null },
      { dayIndex: 5, rating: 'perfect', startIndex: 136, endIndex: 140, duration: 4 },
    ] }];
  const { sent } = await runPass({ rows: [device], results, nowIso: '2026-08-01T02:30:00Z' });
  // day 0 = Sat 2026-08-01 → bucket 5 = Thu 2026-08-06.
  assert.equal(sent[0].message.body, 'Thu: Perfect for Stargazing');
});

test('today and week-ahead sections combine into one push, one line each', async () => {
  const results = [
    { activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
      days: [{ dayIndex: 0, rating: 'perfect', startIndex: 1, endIndex: 4, duration: 3 },
             { dayIndex: 1, rating: null },
             { dayIndex: 2, rating: 'perfect', startIndex: 50, endIndex: 55, duration: 5 }] },
  ];
  const { sent } = await runPass({ rows: [makeDevice()], results, nowIso: '2026-08-01T02:30:00Z' });
  assert.equal(sent.length, 1, 'ONE push per device');
  assert.equal(sent[0].message.body, 'Cycling: Perfect 7–10am\nMon: Perfect for Cycling');
});

// --- stale token (ADR-0010 never-erase: token blanked, row kept, logged) ---
test('StaleTokenError blanks the token, KEEPS the row, logs a warning, and does not set the marker', async () => {
  const rows = [
    makeDevice({ device_id: 'stale', apns_token: 'dead' }),
    makeDevice({ device_id: 'alive', apns_token: 'live' }),
  ];
  const db = makeJobDb(rows);
  const sent = [];
  const job = createDailyDigestJob({
    db,
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async (token, message) => {
      if (token === 'dead') throw new StaleTokenError('gone');
      sent.push({ token, message });
    },
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(' '));
  let stats;
  try {
    stats = await job.runDigestPass();
  } finally {
    console.warn = originalWarn;
  }
  assert.deepStrictEqual(db.deactivated, ['stale'], 'dead push addresses must not accumulate');
  // A stale answer is a send that blanked a token, not a failure: counting it
  // as failed would make a wave of stale tokens look like an unhealthy tick.
  assert.equal(stats.failed, 0, 'a stale-token answer is not a failed send');
  assert.equal(stats.staleBlanked, 1);
  const staleRow = rows.find((r) => r.device_id === 'stale');
  assert.equal(staleRow.apns_token, null, 'only the token is blanked');
  assert.deepStrictEqual(staleRow.activities, makeDevice().activities, 'authored data survives');
  assert.ok(
    warnings.some((w) => w.includes('stale') && w.includes('token blanked, row kept')),
    'the deactivation is never silent (2026-08-19 debugging-session rule)'
  );
  assert.deepStrictEqual(db.markers.map((m) => m.deviceId), ['alive'], 'no marker for the deactivated row');
  assert.equal(staleRow.last_digest_date, null, 'the deactivated row ends with its marker unset');
  assert.equal(sent.length, 1);
});

test('a deactivated (token-less) row is never selected: no weather call, no push', async () => {
  let weatherCalls = 0;
  const db = makeJobDb([
    makeDevice({ device_id: 'dormant', apns_token: null }),
    makeDevice({ device_id: 'active', apns_token: 'live' }),
  ]);
  const { sent, sendPush } = makeSentLog();
  const job = createDailyDigestJob({
    db,
    getWeather: async () => { weatherCalls++; return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] }; },
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush,
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  await job.runDigestPass();
  assert.equal(weatherCalls, 1, 'the dormant row is filtered in SQL — its weather call is saved too');
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'live');
});

// ---------------------------------------------------------------------------
// Claim before send: the marker for local today is claimed with one
// conditional UPDATE … RETURNING before the push, and the push goes out only
// when the claim returned the row. APNs refusing the push (an error response)
// restores the previous marker so a later hour in the band retries; an error
// with no APNs response keeps the claim.
// ---------------------------------------------------------------------------

// The fake applies the claim atomically in single-threaded JavaScript: this
// proves the job sends only after a claim that updated a row, not how the
// claim behaves under two real PostgreSQL sessions.
test('two concurrent passes over the same rows send one digest', async () => {
  const rows = [makeDevice()];
  const db = makeJobDb(rows);
  const { sent, sendPush } = makeSentLog();
  // Both passes read the unmarked row before either one claims it.
  let weatherCallsWaiting = 0;
  let releaseBothPasses;
  const bothPassesHaveRead = new Promise((resolve) => { releaseBothPasses = resolve; });
  // Bounded wait: if the second pass never reads, the first goes on after 2 s
  // and the weatherCallsWaiting assertion below fails, instead of a hang.
  let waitBoundTimer;
  const waitBound = new Promise((resolve) => { waitBoundTimer = setTimeout(resolve, 2000); });
  const getWeather = async () => {
    weatherCallsWaiting += 1;
    if (weatherCallsWaiting === 2) releaseBothPasses();
    await Promise.race([bothPassesHaveRead, waitBound]);
    return { forecastStart: FORECAST_START, timezone: DUBAI, hours: [] };
  };
  const makeJob = () => createDailyDigestJob({
    db, getWeather, evaluateAll: cannedResults(PERFECT_DAY0), sendPush,
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const [firstStats, secondStats] = await Promise.all([makeJob().runDigestPass(), makeJob().runDigestPass()]);
  clearTimeout(waitBoundTimer);
  assert.equal(weatherCallsWaiting, 2, 'both passes evaluated the device');
  assert.equal(sent.length, 1, 'at most one digest per device per local day');
  assert.equal(firstStats.pushed + secondStats.pushed, 1);
  assert.equal(firstStats.failed + secondStats.failed, 0, 'losing the claim is not a failure');
  assert.deepStrictEqual(db.markers, [{ deviceId: 'device-1', date: '2026-08-01' }]);
});

test('a marker-write failure sends nothing', async () => {
  const rows = [makeDevice()];
  const workingDb = makeJobDb(rows);
  const db = {
    query: async (text, params) => {
      if (text.startsWith('UPDATE devices SET last_digest_date')) throw new Error('connection terminated');
      return workingDb.query(text, params);
    },
  };
  const { sent, sendPush } = makeSentLog();
  const job = createDailyDigestJob({
    db, getWeather: fakeWeather(), evaluateAll: cannedResults(PERFECT_DAY0), sendPush,
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const { result: stats } = await withConsoleCaptured(() => job.runDigestPass());
  assert.equal(sent.length, 0, 'no push without a claimed marker');
  assert.equal(stats.failed, 1);
  assert.equal(stats.pushed, 0);
});

test('an APNs error response restores the previous marker and is retried next hour within the band', async () => {
  const rows = [makeDevice({ last_digest_date: new Date(2026, 6, 31) })];
  const db = makeJobDb(rows);
  let nowIso = '2026-08-01T02:30:00Z'; // 06:30 Dubai
  let apnsAnswersWithError = true;
  const sent = [];
  const job = createDailyDigestJob({
    db, getWeather: fakeWeather(), evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async (token, message) => {
      if (apnsAnswersWithError) throw apnsResponseError(500, 'InternalServerError', { token, message });
      sent.push({ token, message });
    },
    now: () => Date.parse(nowIso),
  });

  const { result: refusedStats } = await withConsoleCaptured(() => job.runDigestPass());
  assert.equal(refusedStats.failed, 1);
  assert.equal(dateOnlyString(rows[0].last_digest_date), '2026-07-31', 'the previous marker is back');
  assert.deepStrictEqual(db.markers, []);
  assert.equal(rows[0].token_last_ok_at ?? null, null, 'a refused push does not prove the token');

  nowIso = '2026-08-01T03:30:00Z'; // 07:30 Dubai, still inside the band
  apnsAnswersWithError = false;
  const retryStats = await job.runDigestPass();
  assert.equal(retryStats.pushed, 1);
  assert.equal(sent.length, 1, 'the next hour in the band delivers');
  assert.equal(dateOnlyString(rows[0].last_digest_date), '2026-08-01');
  assert.ok(rows[0].token_last_ok_at instanceof Date, 'an accepted push records token_last_ok_at');
});

test('a send with no APNs response (timeout) keeps the claim: the next hour sends nothing', async () => {
  const rows = [makeDevice()];
  const db = makeJobDb(rows);
  let nowIso = '2026-08-01T02:30:00Z';
  let sendTimesOut = true;
  const sent = [];
  const job = createDailyDigestJob({
    db, getWeather: fakeWeather(), evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async (token, message) => {
      if (sendTimesOut) throw requestTimeoutError();
      sent.push({ token, message });
    },
    now: () => Date.parse(nowIso),
  });

  const { result: timedOutStats } = await withConsoleCaptured(() => job.runDigestPass());
  assert.equal(timedOutStats.failed, 1);
  assert.equal(dateOnlyString(rows[0].last_digest_date), '2026-08-01', 'delivery is unknown — the claim stays');

  nowIso = '2026-08-01T03:30:00Z';
  sendTimesOut = false;
  await job.runDigestPass();
  assert.equal(sent.length, 0, 'a possible miss, never a second digest');
});

// --- log redaction: a non-stale APNs error logs its reason and status only ---
test('a non-stale APNs error is logged with reason, status and a device id prefix — never the token or the copy', async () => {
  const deviceId = '9F3A0C1E-4B2D-4E8A-9C61-0D2B7A5E3F10';
  const token = 'ab'.repeat(32);
  const job = createDailyDigestJob({
    db: makeJobDb([makeDevice({ device_id: deviceId, apns_token: token })]),
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async (pushToken, message) => { throw apnsResponseError(400, 'BadTopic', { token: pushToken, message }); },
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const { result: stats, lines } = await withConsoleCaptured(() => job.runDigestPass());
  assert.equal(stats.failed, 1, 'the device still counts as failed');
  const logged = lines.join('\n');
  assert.ok(!logged.includes(token), 'no device token in the logs');
  assert.ok(!logged.includes('Cycling: Perfect 7–10am'), 'no notification copy in the logs');
  assert.ok(!logged.includes(deviceId), 'only a prefix of the device id');
  const apnsLine = lines.find((line) => line.includes('BadTopic'));
  assert.ok(apnsLine, 'the APNs reason is logged');
  assert.match(apnsLine, /400/);
  assert.match(apnsLine, /9F3A0C1E/);
});

test('a send with no APNs answer is logged with the error class name and code — never the token or the copy', async () => {
  const token = 'ab'.repeat(32);
  const job = createDailyDigestJob({
    db: makeJobDb([makeDevice({ apns_token: token })]),
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async () => { throw requestTimeoutError(); },
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const { lines } = await withConsoleCaptured(() => job.runDigestPass());
  const sendLine = lines.find((line) => line.includes('push not accepted'));
  assert.ok(sendLine, 'the failed send is logged');
  assert.match(sendLine, /HeadersTimeoutError/);
  assert.match(sendLine, /UND_ERR_HEADERS_TIMEOUT/);
  const logged = lines.join('\n');
  assert.ok(!logged.includes(token), 'no device token in the logs');
  assert.ok(!logged.includes('Cycling: Perfect 7–10am'), 'no notification copy in the logs');
});

test('a Perfect day the digest did not name stays unrecorded (only today and the first days-ahead hit are)', async () => {
  // Tomorrow (bucket 1) and bucket 5 are both Perfect; only tomorrow is named.
  const { db, sent } = await runPass({
    rows: [makeDevice()], results: cyclingWith([null, 'perfect', null, null, null, 'perfect']), nowIso: '2026-08-01T02:30:00Z',
  });
  assert.equal(sent[0].message.body, 'Tomorrow: Perfect for Cycling');
  assert.deepStrictEqual([...db.state], ['device-1|cycling|2026-08-02']);
  assert.ok(!db.state.has('device-1|cycling|2026-08-06'), 'the unnamed later Perfect day has no row');
});

test('the stale-token warning names only the first 8 characters of the install id', async () => {
  const fullInstallId = '9f3a0c1e-5b7d-4e2a-8c61-aa11bb22cc33';
  const rows = [makeDevice({ device_id: fullInstallId, apns_token: 'dead' })];
  const job = createDailyDigestJob({
    db: makeJobDb(rows),
    getWeather: fakeWeather(),
    evaluateAll: cannedResults(PERFECT_DAY0),
    sendPush: async () => { throw new StaleTokenError('gone'); },
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(' '));
  try {
    await job.runDigestPass();
  } finally {
    console.warn = originalWarn;
  }
  const staleWarnings = warnings.filter((w) => w.includes('token blanked, row kept'));
  assert.equal(staleWarnings.length, 1);
  assert.ok(staleWarnings[0].includes('device 9f3a0c1e…'), `expected the 8-character prefix, got: ${staleWarnings[0]}`);
  assert.ok(!staleWarnings[0].includes(fullInstallId), 'the full install id must not be logged');
  assert.ok(!staleWarnings[0].includes('9f3a0c1e-5b7d'), 'nothing beyond the first 8 characters');
});
