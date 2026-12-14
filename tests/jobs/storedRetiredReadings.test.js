// A device snapshot stored by an older app build can still carry the retired
// dust reading. The hourly jobs evaluate stored snapshots without re-checking
// them, and the hours no longer carry `dustAlert`, so an unfiltered dust
// threshold would fail every hour. These tests run the REAL digest and
// detector jobs and the real evaluateAll over such snapshots (a fake db and
// clock, as in alertsForNews.test.js): the retired reading must be dropped
// before evaluation, and an Activity left with nothing to judge must be
// skipped (an empty threshold map would rate every hour Perfect).

const test = require('node:test');
const assert = require('node:assert/strict');

const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { createPerfectWindowDetectorJob } = require('../../src/jobs/perfectWindowDetector');
const { evaluateAll } = require('../../src/decision/evaluateAll');
const { tagLocalDays } = require('../../src/weather/timeBoundary');
const { dropRetiredReadings, RETIRED_METRICS } = require('../../src/weather/metricCatalog');
const {
  answerDevicesSelect, answerTokenOk, answerDigestMarker, answerNotificationInsert, answerTokenBlank, answerNotificationPrune,
} = require('./fakeDevicesSelect');

const DUBAI = 'Asia/Dubai';
const MS_PER_HOUR = 3600 * 1000;
const DUST_LIMIT = { type: 'flag', forbidTrue: true, required: true };
const TEMP_LIMIT = { min: 15, max: 35, required: true };

// Dubai is UTC+4: 06:00 local (digest band) and 15:00 local (detector, outside quiet hours and the digest band).
const dubaiLocal = (hour) => Date.parse('2026-08-01T00:00:00Z') + (hour - 4) * MS_PER_HOUR;
const DIGEST_TIME = dubaiLocal(6);
const DETECTOR_TIME = dubaiLocal(15);

const activityWith = ({ displayMetrics, thresholds }) => ({
  id: 'cycling', label: 'Cycling', displayMetrics, thresholds, window: { startHour: 20, endHour: 22 },
});

function runJob(jobName, storedActivities, nowMs) {
  const rows = [{
    device_id: 'device-1234567890', apns_token: 'tok-abc', home_lat: 25.16, home_lon: 55.21, timezone: DUBAI,
    activities: storedActivities, last_digest_date: null, token_last_ok_at: null, updated_at: new Date('2026-07-01T00:00:00Z'),
  }];
  const ledger = new Set();
  const db = {
    query: async (text, params) => {
      const answered = answerDevicesSelect(rows, text, params)
        ?? answerDigestMarker(rows, text, params)
        ?? answerTokenOk(rows, text, params, () => nowMs)
        ?? answerNotificationInsert(ledger, text, params)
        ?? answerTokenBlank(rows, text, params)
        ?? answerNotificationPrune(ledger, text, params);
      if (answered) return answered;
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
  const pushes = [];
  const evaluateAllInputs = [];
  let weatherReads = 0;
  const getWeather = async () => {
    weatherReads += 1;
    const forecastStart = new Date(Math.floor(nowMs / MS_PER_HOUR) * MS_PER_HOUR).toISOString().replace('.000Z', 'Z');
    // Hours carry no dustAlert, as the live server's hours do now. Every hour is in band.
    const bareHours = Array.from({ length: 168 }, () => ({ temp: 25 }));
    return { forecastStart, timezone: DUBAI, hours: tagLocalDays(bareHours, forecastStart, DUBAI) };
  };
  const deps = {
    db, getWeather, sendPush: async (token, message) => { pushes.push(message); }, now: () => nowMs,
    evaluateAll: (hours, activities) => { evaluateAllInputs.push(activities); return evaluateAll(hours, activities); },
  };
  const run = jobName === 'digest'
    ? () => createDailyDigestJob(deps).runDigestPass()
    : () => createPerfectWindowDetectorJob(deps).runDetectorPass();
  return run().then((stats) => ({ stats, pushes, ledger, evaluateAllInputs, weatherReads, rows }));
}

const JOBS = [
  { jobName: 'digest', nowMs: DIGEST_TIME, perfectMarker: /Cycling: Perfect 8–10pm/ },
  { jobName: 'alert', nowMs: DETECTOR_TIME, perfectMarker: /^Today 8–10pm/ },
];

for (const { jobName, nowMs, perfectMarker } of JOBS) {
  const jobKind = jobName === 'digest' ? 'digest' : 'detector';
  const runIt = (stored) => runJob(jobKind, stored, nowMs);

  test(`${jobName}: a required dust threshold beside a passing temperature threshold is dropped, so the Activity is still Perfect`, async () => {
    const { pushes } = await runIt([activityWith({
      displayMetrics: ['temp', 'dustAlert'], thresholds: { temp: TEMP_LIMIT, dustAlert: DUST_LIMIT },
    })]);
    assert.equal(pushes.length, 1, 'without the fix the dust limit fails every hour and nothing is sent');
    assert.match(pushes[0].body, perfectMarker);
  });

  test(`${jobName}: an optional dust threshold is dropped too, so the day is Perfect, not Good`, async () => {
    const { pushes } = await runIt([activityWith({
      displayMetrics: ['temp', 'dustAlert'], thresholds: { temp: TEMP_LIMIT, dustAlert: { ...DUST_LIMIT, required: false } },
    })]);
    assert.equal(pushes.length, 1);
    assert.match(pushes[0].body, perfectMarker, 'a failed optional limit would only reach Good, which never alerts');
  });

  test(`${jobName}: an Activity whose only limit is dust is skipped: no push, no ledger row, no weather read, no failure`, async () => {
    const { pushes, ledger, weatherReads, stats, evaluateAllInputs } = await runIt([activityWith({
      displayMetrics: ['temp', 'dustAlert'], thresholds: { dustAlert: DUST_LIMIT },
    })]);
    assert.equal(pushes.length, 0, 'an empty limit map would rate every hour Perfect');
    assert.equal(ledger.size, 0);
    assert.equal(weatherReads, 0, 'a device with nothing to evaluate costs no weather read');
    assert.equal(evaluateAllInputs.length, 0);
    assert.equal(stats.failed, 0);
  });

  test(`${jobName}: dust in the shown readings only is dropped from what is evaluated and the Activity still works`, async () => {
    const { pushes, evaluateAllInputs } = await runIt([activityWith({
      displayMetrics: ['temp', 'dustAlert'], thresholds: { temp: TEMP_LIMIT },
    })]);
    assert.equal(pushes.length, 1);
    assert.deepStrictEqual(evaluateAllInputs[0][0].displayMetrics, ['temp']);
  });

  test(`${jobName}: a snapshot without dust reaches the engine as the very same list`, async () => {
    const stored = [activityWith({ displayMetrics: ['temp'], thresholds: { temp: TEMP_LIMIT } })];
    const { evaluateAllInputs } = await runIt(stored);
    assert.equal(evaluateAllInputs.length, 1);
    assert.deepStrictEqual(evaluateAllInputs[0], stored);
  });

  test(`${jobName}: the stored row is not rewritten`, async () => {
    const stored = [activityWith({ displayMetrics: ['temp', 'dustAlert'], thresholds: { temp: TEMP_LIMIT, dustAlert: DUST_LIMIT } })];
    const before = JSON.stringify(stored);
    const { rows } = await runIt(stored);
    assert.equal(JSON.stringify(rows[0].activities), before);
  });

  test(`${jobName}: one skipped Activity does not stop the device's other Activity`, async () => {
    const dustOnly = { ...activityWith({ displayMetrics: ['dustAlert'], thresholds: { dustAlert: DUST_LIMIT } }), id: 'dust-only' };
    const fine = { ...activityWith({ displayMetrics: ['temp'], thresholds: { temp: TEMP_LIMIT } }), id: 'fine', label: 'Running' };
    const { pushes, ledger } = await runIt([dustOnly, fine]);
    assert.equal(pushes.length, 1);
    assert.ok(ledger.size > 0 && [...ledger].every((key) => key.split('|')[1] === 'fine'), 'only the evaluable Activity is recorded');
  });
}

// ---- the shared function itself ----

test('dust is the retired reading', () => {
  assert.deepStrictEqual([...RETIRED_METRICS], ['dustAlert']);
});

test('dropRetiredReadings returns the very same array when no Activity carries a retired reading', () => {
  const stored = [activityWith({ displayMetrics: ['temp'], thresholds: { temp: TEMP_LIMIT } })];
  assert.equal(dropRetiredReadings(stored), stored);
});

test('dropRetiredReadings removes the reading from shown readings and limits, leaves the rest, and does not touch its input', () => {
  const stored = [activityWith({ displayMetrics: ['temp', 'dustAlert'], thresholds: { temp: TEMP_LIMIT, dustAlert: DUST_LIMIT } })];
  const before = JSON.stringify(stored);
  const kept = dropRetiredReadings(stored);
  assert.deepStrictEqual(kept[0].displayMetrics, ['temp']);
  assert.deepStrictEqual(kept[0].thresholds, { temp: TEMP_LIMIT });
  assert.equal(kept[0].window.startHour, 20);
  assert.equal(JSON.stringify(stored), before);
});

test('dropRetiredReadings skips an Activity left with no limits or no shown readings, but not one that never had a retired reading', () => {
  const noLimits = activityWith({ displayMetrics: ['temp', 'dustAlert'], thresholds: { dustAlert: DUST_LIMIT } });
  const noReadings = activityWith({ displayMetrics: ['dustAlert'], thresholds: { dustAlert: DUST_LIMIT } });
  const neverHadDust = activityWith({ displayMetrics: ['temp'], thresholds: {} });
  assert.deepStrictEqual(dropRetiredReadings([noLimits, noReadings, neverHadDust]), [neverHadDust]);
});
