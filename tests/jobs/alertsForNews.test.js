// "Alerts only for news" (owner ruling 2026-12-09), end to end across both
// push jobs: the REAL digest job and the REAL detector job, with the real
// evaluateAll over synthetic hours, share ONE stateful fake db (one devices
// row, one notification_state set) and a fake clock. Ticks run in the order
// jobs/index.js runs them: digest pass, then detector pass, once an hour.
//
// The fake db applies each statement's rule in JavaScript (see
// fakeDevicesSelect.js), so these tests prove the jobs' logic around the
// statements, not how they behave on a real PostgreSQL.

const test = require('node:test');
const assert = require('node:assert/strict');

const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { createPerfectWindowDetectorJob } = require('../../src/jobs/perfectWindowDetector');
const { createTickBudget } = require('../../src/jobs');
const { evaluateAll } = require('../../src/decision/evaluateAll');
const { StaleTokenError } = require('../../src/notifications/apns');
const { tagLocalDays, localDay, localHour } = require('../../src/weather/timeBoundary');
const {
  answerDevicesSelect, answerTokenOk, answerDigestMarker, answerNotificationInsert, answerTokenBlank, answerNotificationPrune,
} = require('./fakeDevicesSelect');
const { apnsResponseError, requestTimeoutError } = require('./fakeApnsErrors');

const DUBAI = 'Asia/Dubai';
const MS_PER_HOUR = 3600 * 1000;
const FORECAST_HOURS = 168;
const DEVICE_ID = 'device-1234567890';

// Dubai is UTC+4 all year: local 05:00 on 2026-08-01 is 2026-08-01T01:00Z.
const dubaiLocal = (dateText, hour) => Date.parse(`${dateText}T00:00:00Z`) + (hour - 4) * MS_PER_HOUR;

const EVENING_ACTIVITY = {
  id: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
  thresholds: { temp: { min: 15, max: 35, required: true } },
  window: { startHour: 20, endHour: 22 }, // 8–10pm
};
const NIGHT_ACTIVITY = { ...EVENING_ACTIVITY, id: 'star', label: 'Stargazing', window: { startHour: 22, endHour: 2 } };

function makeDevice(activity) {
  return {
    device_id: DEVICE_ID, apns_token: 'tok-abc', home_lat: 25.16, home_lon: 55.21, timezone: DUBAI,
    activities: [activity], last_digest_date: null, token_last_ok_at: null, updated_at: new Date('2026-07-01T00:00:00Z'),
  };
}

// The fake clock, shared by the weather fake, the db fake and the jobs.
const clock = { nowMs: 0 };

// One shared stateful db for both jobs.
function makeSharedDb(rows) {
  const state = new Set();
  return {
    state,
    query: async (text, params) => {
      const answered = answerDevicesSelect(rows, text, params)
        ?? answerDigestMarker(rows, text, params)
        ?? answerTokenOk(rows, text, params, () => clock.nowMs)
        ?? answerNotificationInsert(state, text, params)
        ?? answerTokenBlank(rows, text, params)
        ?? answerNotificationPrune(state, text, params);
      if (answered) return answered;
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
}

// A fake weather provider that re-bases its forecast on every call, as the
// real one does: 168 hours starting at the current hour. `isPerfectDay(date,
// nowMs)` decides, per local date and moment, whether that day's hours are in
// the Activity's band (temp 25) or out of it (temp 50).
function makeWeather(isPerfectDay) {
  const calls = [];
  const getWeather = async () => {
    const forecastStartMs = Math.floor(clock.nowMs / MS_PER_HOUR) * MS_PER_HOUR;
    const forecastStart = new Date(forecastStartMs).toISOString().replace('.000Z', 'Z');
    const bareHours = Array.from({ length: FORECAST_HOURS }, (_, index) => {
      const date = localDay(forecastStartMs + index * MS_PER_HOUR, DUBAI);
      return { temp: isPerfectDay(date, clock.nowMs) ? 25 : 50 };
    });
    calls.push(clock.nowMs);
    return { forecastStart, timezone: DUBAI, hours: tagLocalDays(bareHours, forecastStart, DUBAI) };
  };
  return { getWeather, calls };
}

// 'YYYY-MM-DD HH:00' in Dubai.
function stamp(ms) {
  return `${localDay(ms, DUBAI)} ${String(localHour(ms, DUBAI)).padStart(2, '0')}:00`;
}

// Builds the world; runTicks runs the hourly ticks from `fromMs` to `toMs`
// inclusive. `sendPushBehaviour` may throw to simulate an APNs answer; every
// push attempt is logged with the local moment it was attempted.
function makeWorld({ activity, isPerfectDay, sendPushBehaviour }) {
  const rows = [makeDevice(activity)];
  const db = makeSharedDb(rows);
  const digestWeather = makeWeather(isPerfectDay);
  const detectorWeather = makeWeather(isPerfectDay);
  const pushes = [];
  const sendPush = async (token, message) => {
    pushes.push({ when: stamp(clock.nowMs), type: message.payload.type, body: message.body, payload: message.payload });
    if (sendPushBehaviour) await sendPushBehaviour(token, message);
  };
  const jobDeps = { db, evaluateAll, sendPush, now: () => clock.nowMs };
  const digest = createDailyDigestJob({ ...jobDeps, getWeather: digestWeather.getWeather });
  const detector = createPerfectWindowDetectorJob({ ...jobDeps, getWeather: detectorWeather.getWeather });
  const ticks = [];

  async function runTicks(fromMs, toMs) {
    for (let tickMs = fromMs; tickMs <= toMs; tickMs += MS_PER_HOUR) {
      clock.nowMs = tickMs;
      const budget = createTickBudget();
      const digestStats = await digest.runDigestPass({ budget });
      const detectorStats = await detector.runDetectorPass({ budget });
      ticks.push({ when: stamp(tickMs), digestStats, detectorStats, detectorWeatherCalls: detectorWeather.calls.length });
    }
  }
  return { db, rows, pushes, ticks, runTicks };
}

const tickAt = (world, when) => world.ticks.find((t) => t.when === when);
const ofType = (world, type) => world.pushes.filter((p) => p.type === type);

// 1 --------------------------------------------------------------------
test('steady Perfect 8–10pm for three days: one digest each morning and no alert at all', async () => {
  const world = makeWorld({ activity: EVENING_ACTIVITY, isPerfectDay: () => true });
  await world.runTicks(dubaiLocal('2026-08-01', 5), dubaiLocal('2026-08-03', 23));

  const digests = ofType(world, 'dailyDigest');
  assert.deepStrictEqual(digests.map((d) => d.when), ['2026-08-01 06:00', '2026-08-02 06:00', '2026-08-03 06:00']);
  assert.equal(digests[0].body, 'Cycling: Perfect 8–10pm\nTomorrow: Perfect for Cycling');
  assert.deepStrictEqual(ofType(world, 'perfectWindow'), [], 'zero alerts');

  // The ticks the old code alerted on, by name.
  for (const midnight of ['2026-08-02 00:00', '2026-08-03 00:00']) {
    assert.equal(tickAt(world, midnight).detectorStats.skippedQuiet, 1, `${midnight} is quiet`);
    assert.equal(tickAt(world, midnight).detectorStats.pushed, 0);
  }
  for (const sevenAm of ['2026-08-01 07:00', '2026-08-02 07:00', '2026-08-03 07:00']) {
    const { detectorStats } = tickAt(world, sevenAm);
    assert.equal(detectorStats.skippedQuiet, 0, `${sevenAm} is not quiet`);
    assert.equal(detectorStats.pushed, 0, `${sevenAm}: the digest already named the day`);
  }
});

// 2 --------------------------------------------------------------------
test('a day that turns Perfect at 3pm after the digest: exactly one alert, never repeated', async () => {
  const flipMs = dubaiLocal('2026-08-01', 15);
  // Aug 2 is not Perfect until the 15:00 tick on Aug 1; every other day always is.
  const isPerfectDay = (date, nowMs) => date !== '2026-08-02' || nowMs >= flipMs;
  const world = makeWorld({ activity: EVENING_ACTIVITY, isPerfectDay });
  await world.runTicks(dubaiLocal('2026-08-01', 5), dubaiLocal('2026-08-03', 8));

  const alerts = ofType(world, 'perfectWindow');
  assert.equal(alerts.length, 1);
  assert.equal(alerts[0].when, '2026-08-01 15:00');
  assert.equal(alerts[0].body, 'Tomorrow 8–10pm (2h)');
  assert.deepStrictEqual(alerts[0].payload, { type: 'perfectWindow', activityId: 'cycling', bucketDate: '2026-08-02' });
  // The Aug 2 digest names that day as today, and nothing alerts after it.
  assert.ok(ofType(world, 'dailyDigest').some((d) => d.when === '2026-08-02 06:00'));
});

// 3 --------------------------------------------------------------------
test('the same flip at 11pm: no alert, nothing written, no detector weather read; the 6am digest names it and 7am sends nothing', async () => {
  const flipMs = dubaiLocal('2026-08-01', 23);
  const isPerfectDay = (date, nowMs) => date === '2026-08-01' || (date === '2026-08-02' && nowMs >= flipMs);
  const world = makeWorld({ activity: EVENING_ACTIVITY, isPerfectDay });
  await world.runTicks(dubaiLocal('2026-08-01', 5), dubaiLocal('2026-08-01', 23));

  // Right after the 23:00 tick: quiet, nothing recorded for Aug 2, no weather read.
  const flipTick = tickAt(world, '2026-08-01 23:00');
  assert.equal(flipTick.detectorStats.skippedQuiet, 1);
  assert.equal(flipTick.detectorStats.pushed, 0);
  assert.equal(flipTick.detectorStats.fetched + flipTick.detectorStats.cacheHits, 0, 'no budget claim');
  assert.equal(flipTick.detectorWeatherCalls, tickAt(world, '2026-08-01 22:00').detectorWeatherCalls,
    'no weather read by the detector at 23:00');
  assert.ok(!world.db.state.has(`${DEVICE_ID}|cycling|2026-08-02`), 'no key consumed');
  assert.deepStrictEqual(ofType(world, 'perfectWindow'), []);

  await world.runTicks(dubaiLocal('2026-08-02', 0), dubaiLocal('2026-08-02', 7));
  const morningDigest = ofType(world, 'dailyDigest').find((d) => d.when === '2026-08-02 06:00');
  assert.equal(morningDigest.body, 'Cycling: Perfect 8–10pm');
  assert.ok(world.db.state.has(`${DEVICE_ID}|cycling|2026-08-02`), 'the digest recorded the named day');
  assert.equal(tickAt(world, '2026-08-02 07:00').detectorStats.pushed, 0);
  assert.deepStrictEqual(ofType(world, 'perfectWindow'), []);
});

// 4 --------------------------------------------------------------------
const DIGEST_FAILURES = {
  'refused by APNs': () => apnsResponseError(500, 'InternalServerError', { token: 'tok-abc', message: { title: 't', body: 'b' } }),
  'unanswered (timeout)': () => requestTimeoutError(),
};
for (const [failureName, makeError] of Object.entries(DIGEST_FAILURES)) {
  test(`a digest ${failureName} records nothing, so the 07:00 detector pass alerts`, async () => {
    const world = makeWorld({
      activity: EVENING_ACTIVITY,
      isPerfectDay: () => true,
      sendPushBehaviour: async (_token, message) => { if (message.payload.type === 'dailyDigest') throw makeError(); },
    });
    await world.runTicks(dubaiLocal('2026-08-01', 6), dubaiLocal('2026-08-01', 6));
    assert.equal(world.db.state.size, 0, 'nothing recorded for an unaccepted digest');
    assert.equal(tickAt(world, '2026-08-01 06:00').digestStats.recorded, 0);
    if (failureName === 'refused by APNs') {
      assert.equal(world.rows[0].last_digest_date, null, 'the refused digest restores its marker as before');
    }

    await world.runTicks(dubaiLocal('2026-08-01', 7), dubaiLocal('2026-08-01', 7));
    const alerts = ofType(world, 'perfectWindow');
    // Today and tomorrow were never named, so both alert — together, as one
    // combined message carrying today's bucketDate, with a ledger row per day.
    assert.equal(alerts.length, 1);
    assert.equal(alerts[0].payload.bucketDate, '2026-08-01');
    assert.match(alerts[0].body, /^Today .* · Tomorrow /);
    assert.equal(world.db.state.size, 2);
  });
}

test('a digest answered stale records nothing (and the blanked token ends every later push)', async () => {
  const world = makeWorld({
    activity: EVENING_ACTIVITY,
    isPerfectDay: () => true,
    sendPushBehaviour: async () => { throw new StaleTokenError('Unregistered'); },
  });
  await world.runTicks(dubaiLocal('2026-08-01', 6), dubaiLocal('2026-08-01', 7));
  assert.equal(world.db.state.size, 0);
  assert.equal(world.rows[0].apns_token, null);
  assert.deepStrictEqual(ofType(world, 'perfectWindow'), [], 'a token-less row is never selected by the detector');
});

// 5 --------------------------------------------------------------------
test('a nocturnal Activity (22 → 2), steady Perfect: both jobs key the same evening date, so zero alerts', async () => {
  const world = makeWorld({ activity: NIGHT_ACTIVITY, isPerfectDay: () => true });
  await world.runTicks(dubaiLocal('2026-08-01', 5), dubaiLocal('2026-08-02', 23));
  const digests = ofType(world, 'dailyDigest');
  assert.deepStrictEqual(digests.map((d) => d.when), ['2026-08-01 06:00', '2026-08-02 06:00']);
  assert.equal(digests[0].body, 'Stargazing: Perfect tonight 10pm–2am\nTomorrow: Perfect for Stargazing');
  assert.deepStrictEqual(ofType(world, 'perfectWindow'), []);
});
