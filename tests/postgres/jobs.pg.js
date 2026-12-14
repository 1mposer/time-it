// The push jobs' SQL on a real PostgreSQL, through the real job factories, the
// real evaluateAll and the real src/db.js. Only the weather provider, APNs and
// the clock are fakes. Covers the pass selection statement, the digest's
// claim and restore of its daily marker (two passes racing included), the
// shared notification_state insert, and the detector's prune.

const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

const { db, resetDatabase } = require('./realDatabase');
const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { createPerfectWindowDetectorJob } = require('../../src/jobs/perfectWindowDetector');
const { evaluateAll } = require('../../src/decision/evaluateAll');
const { tagLocalDays } = require('../../src/weather/timeBoundary');

const DUBAI = 'Asia/Dubai';
const MS_PER_HOUR = 3600 * 1000;
const FORECAST_HOURS = 168;
const IN_BAND_TEMPERATURE = 25;
const OUT_OF_BAND_TEMPERATURE = 50;

// 07:00 in Dubai (UTC+4) on 2026-08-01: inside the digest's 6..11 band and
// outside the detector's quiet hours. The UTC date is also 2026-08-01.
const SEVEN_AM_DUBAI_MS = Date.parse('2026-08-01T03:00:00Z');
const TODAY_IN_DUBAI = '2026-08-01';
const TOMORROW_IN_DUBAI = '2026-08-02';
const now = () => SEVEN_AM_DUBAI_MS;

// A whole-day Activity: every hour at 25 °C rates the day Perfect.
const CYCLING_ACTIVITY = {
  id: 'cycling',
  label: 'Cycling',
  displayMetrics: ['temp'],
  thresholds: { temp: { min: 15, max: 35, required: true } },
};

// A provider-shaped forecast: 168 hours from the current hour, every hour at
// the same temperature, tagged with local days and hours as getWeather does.
function forecastAtTemperature(temperature) {
  const forecastStartMs = Math.floor(now() / MS_PER_HOUR) * MS_PER_HOUR;
  const forecastStart = new Date(forecastStartMs).toISOString().replace('.000Z', 'Z');
  const bareHours = Array.from({ length: FORECAST_HOURS }, () => ({ temp: temperature }));
  return { forecastStart, timezone: DUBAI, hours: tagLocalDays(bareHours, forecastStart, DUBAI) };
}

function makeRecordingPush({ failWith } = {}) {
  const sentPushes = [];
  async function sendPush(apnsToken, message) {
    sentPushes.push({ apnsToken, type: message.payload.type, payload: message.payload, body: message.body });
    if (failWith) await failWith();
  }
  return { sentPushes, sendPush };
}

function makeDigestJob({ temperature = IN_BAND_TEMPERATURE, getWeather, sendPush, rowLimit }) {
  return createDailyDigestJob({
    db,
    getWeather: getWeather ?? (async () => forecastAtTemperature(temperature)),
    evaluateAll,
    sendPush,
    now,
    ...(rowLimit === undefined ? {} : { rowLimit }),
  });
}

function makeDetectorJob({ temperature = IN_BAND_TEMPERATURE, getWeather, sendPush, rowLimit }) {
  return createPerfectWindowDetectorJob({
    db,
    getWeather: getWeather ?? (async () => forecastAtTemperature(temperature)),
    evaluateAll,
    sendPush,
    now,
    ...(rowLimit === undefined ? {} : { rowLimit }),
  });
}

// Test setup: one devices row written directly, so a test can store shapes
// the routes would refuse (a non-array activities value, say).
async function insertDeviceRow({
  deviceId,
  apnsToken = 'c'.repeat(64),
  homeLat = 25.16,
  homeLon = 55.21,
  activitiesJson = JSON.stringify([CYCLING_ACTIVITY]),
  lastDigestDate = null,
  updatedAt = '2026-07-01T00:00:00Z',
  tokenLastOkAt = null,
}) {
  await db.query(
    `INSERT INTO devices (device_id, apns_token, home_lat, home_lon, timezone, activities, last_digest_date, updated_at, token_last_ok_at)
     VALUES ($1, $2, $3, $4, $5, $6::jsonb, $7::date, $8::timestamptz, $9::timestamptz)`,
    [deviceId, apnsToken, homeLat, homeLon, DUBAI, activitiesJson, lastDigestDate, updatedAt, tokenLastOkAt],
  );
}

async function readMarker(deviceId) {
  const { rows } = await db.query(
    "SELECT to_char(last_digest_date, 'YYYY-MM-DD') AS marker FROM devices WHERE device_id = $1",
    [deviceId],
  );
  return rows[0].marker;
}

async function readNotificationDates(deviceId) {
  const { rows } = await db.query(
    `SELECT activity_id, to_char(bucket_date, 'YYYY-MM-DD') AS bucket_date
       FROM notification_state WHERE device_id = $1 ORDER BY bucket_date`,
    [deviceId],
  );
  return rows;
}

beforeEach(async () => {
  await resetDatabase();
});

test('the pass selection skips dormant, non-array and token-less rows, orders proven rows first, and applies the limit', async () => {
  // Each row sits in its own weather cell, so the order of weather reads is
  // the order the selection returned the rows in.
  const deviceIdByLatitude = new Map();
  let nextLatitude = 10;
  const addRow = async (rowOptions) => {
    const homeLat = nextLatitude;
    nextLatitude += 1;
    deviceIdByLatitude.set(homeLat, rowOptions.deviceId);
    await insertDeviceRow({ ...rowOptions, homeLat });
  };
  await addRow({ deviceId: 'dormant-empty-list', activitiesJson: '[]' });
  await addRow({ deviceId: 'activities-is-an-object', activitiesJson: '{"id":"cycling"}' });
  await addRow({ deviceId: 'activities-is-a-string', activitiesJson: '"cycling"' });
  await addRow({ deviceId: 'no-token', apnsToken: null });
  await addRow({ deviceId: 'unproven-older-update', updatedAt: '2026-07-20T00:00:00Z' });
  await addRow({ deviceId: 'proven-earlier', tokenLastOkAt: '2026-07-30T00:00:00Z', updatedAt: '2026-07-31T00:00:00Z' });
  await addRow({ deviceId: 'unproven-newest-update', updatedAt: '2026-07-29T00:00:00Z' });
  await addRow({ deviceId: 'proven-latest', tokenLastOkAt: '2026-07-31T00:00:00Z', updatedAt: '2026-07-02T00:00:00Z' });

  const runSelection = async (rowLimit) => {
    const readOrder = [];
    const getWeather = async (lat) => {
      readOrder.push(deviceIdByLatitude.get(lat));
      return forecastAtTemperature(OUT_OF_BAND_TEMPERATURE);
    };
    const { sendPush, sentPushes } = makeRecordingPush();
    const stats = await makeDetectorJob({ getWeather, sendPush, rowLimit }).runDetectorPass();
    assert.equal(sentPushes.length, 0);
    return { readOrder, stats };
  };

  const limitedPass = await runSelection(3);
  assert.deepEqual(limitedPass.readOrder, ['proven-latest', 'proven-earlier', 'unproven-newest-update']);
  assert.equal(limitedPass.stats.selected, 3);
  assert.equal(limitedPass.stats.rowLimitHit, true);
  assert.equal(limitedPass.stats.skippedDormant, 3, 'the empty list and both non-array values count as dormant');

  const unlimitedPass = await runSelection(100);
  assert.deepEqual(unlimitedPass.readOrder, [
    'proven-latest', 'proven-earlier', 'unproven-newest-update', 'unproven-older-update',
  ]);
  assert.equal(unlimitedPass.stats.rowLimitHit, false);

  // The digest pass shares the statement shape; it selects the same rows.
  const digestReadOrder = [];
  const digestGetWeather = async (lat) => {
    digestReadOrder.push(deviceIdByLatitude.get(lat));
    return forecastAtTemperature(OUT_OF_BAND_TEMPERATURE);
  };
  const digestStats = await makeDigestJob({ getWeather: digestGetWeather, sendPush: makeRecordingPush().sendPush, rowLimit: 3 })
    .runDigestPass();
  assert.deepEqual(digestReadOrder, ['proven-latest', 'proven-earlier', 'unproven-newest-update']);
  assert.equal(digestStats.skippedDormant, 3);
});

test('the digest claims its marker, records the Perfect dates it named, and a second pass sends nothing', async () => {
  const deviceId = 'digest-device';
  await insertDeviceRow({ deviceId, lastDigestDate: '2026-07-31' });
  const { sendPush, sentPushes } = makeRecordingPush();

  const firstStats = await makeDigestJob({ sendPush }).runDigestPass();
  assert.equal(firstStats.pushed, 1);
  assert.equal(firstStats.recorded, 2, 'both rows were newly inserted (rowCount 1)');
  assert.equal(await readMarker(deviceId), TODAY_IN_DUBAI);
  assert.deepEqual(await readNotificationDates(deviceId), [
    { activity_id: 'cycling', bucket_date: TODAY_IN_DUBAI },
    { activity_id: 'cycling', bucket_date: TOMORROW_IN_DUBAI },
  ]);
  const { rows: tokenRows } = await db.query('SELECT token_last_ok_at FROM devices WHERE device_id = $1', [deviceId]);
  assert.notEqual(tokenRows[0].token_last_ok_at, null, 'an accepted push records token_last_ok_at');

  const secondStats = await makeDigestJob({ sendPush }).runDigestPass();
  assert.equal(secondStats.pushed, 0);
  assert.equal(sentPushes.length, 1);

  // The detector then finds both days already named: its inserts return
  // rowCount 0 and no alert goes out.
  const detectorPush = makeRecordingPush();
  const detectorStats = await makeDetectorJob({ sendPush: detectorPush.sendPush }).runDetectorPass();
  assert.equal(detectorStats.pushed, 0);
  assert.equal(detectorPush.sentPushes.length, 0);
  assert.equal((await readNotificationDates(deviceId)).length, 2);
});

test('the detector alerts once per activity and pass, with one ledger row per day: the insert returns rowCount 1, then 0', async () => {
  const deviceId = 'detector-device';
  await insertDeviceRow({ deviceId });
  const { sendPush, sentPushes } = makeRecordingPush();

  // Today and tomorrow are both new Perfect: one combined message, carrying
  // today's date, with a ledger row for each of the two days.
  const firstStats = await makeDetectorJob({ sendPush }).runDetectorPass();
  assert.equal(firstStats.pushed, 1);
  assert.equal(sentPushes.length, 1);
  assert.equal(sentPushes[0].payload.bucketDate, TODAY_IN_DUBAI);
  assert.match(sentPushes[0].body, / · Tomorrow /);
  assert.deepEqual(await readNotificationDates(deviceId), [
    { activity_id: 'cycling', bucket_date: TODAY_IN_DUBAI },
    { activity_id: 'cycling', bucket_date: TOMORROW_IN_DUBAI },
  ]);

  const secondStats = await makeDetectorJob({ sendPush }).runDetectorPass();
  assert.equal(secondStats.pushed, 0);
  assert.equal(sentPushes.length, 1);
  assert.equal((await readNotificationDates(deviceId)).length, 2);
});

test('a stored snapshot with the retired dust limit still alerts on its temperature limit (the jobs drop the dust reading)', async () => {
  const deviceId = 'stored-dust-device';
  const withDust = {
    ...CYCLING_ACTIVITY,
    displayMetrics: ['temp', 'dustAlert'],
    thresholds: { ...CYCLING_ACTIVITY.thresholds, dustAlert: { type: 'flag', forbidTrue: true, required: true } },
  };
  await insertDeviceRow({ deviceId, activitiesJson: JSON.stringify([withDust]) });
  const { sendPush, sentPushes } = makeRecordingPush();

  const stats = await makeDetectorJob({ sendPush }).runDetectorPass();
  assert.equal(stats.pushed, 1);
  assert.equal(sentPushes.length, 1);
  const { rows } = await db.query('SELECT activities FROM devices WHERE device_id = $1', [deviceId]);
  assert.deepEqual(rows[0].activities, [withDust], 'the stored row is not rewritten');
});

test('the detector prunes ledger rows dated before today minus two days', async () => {
  // A dormant device: never selected, so the pass only prunes.
  const deviceId = 'ledger-device';
  await insertDeviceRow({ deviceId, activitiesJson: '[]' });
  await db.query(
    `INSERT INTO notification_state (device_id, activity_id, bucket_date) VALUES
       ($1, 'cycling', '2026-07-28'), ($1, 'cycling', '2026-07-29'),
       ($1, 'cycling', '2026-07-30'), ($1, 'cycling', '2026-07-31'), ($1, 'cycling', '2026-08-01')`,
    [deviceId],
  );

  await makeDetectorJob({ sendPush: makeRecordingPush().sendPush }).runDetectorPass();

  assert.deepEqual((await readNotificationDates(deviceId)).map((row) => row.bucket_date), [
    '2026-07-30', '2026-07-31', '2026-08-01',
  ]);
});

// An error shaped like apns2's ApnsError: APNs answered and refused the push.
function apnsRefusal() {
  const refusalError = new Error('APNs refused the notification');
  refusalError.statusCode = 500;
  refusalError.reason = 'InternalServerError';
  return refusalError;
}

// An error with no APNs answer: whether the push arrived is unknown.
function requestTimeout() {
  const timeoutError = new Error('request timed out');
  timeoutError.name = 'TimeoutError';
  timeoutError.code = 'ETIMEDOUT';
  return timeoutError;
}

test('a refused digest puts the previous marker back (an earlier date, or none)', async () => {
  await insertDeviceRow({ deviceId: 'marker-was-yesterday', lastDigestDate: '2026-07-31', homeLat: 25.16 });
  await insertDeviceRow({ deviceId: 'marker-was-unset', lastDigestDate: null, homeLat: 24.45 });
  const { sendPush, sentPushes } = makeRecordingPush({ failWith: async () => { throw apnsRefusal(); } });

  const stats = await makeDigestJob({ sendPush }).runDigestPass();
  assert.equal(sentPushes.length, 2);
  assert.equal(stats.failed, 2);
  assert.equal(await readMarker('marker-was-yesterday'), '2026-07-31');
  assert.equal(await readMarker('marker-was-unset'), null);
  assert.deepEqual(await readNotificationDates('marker-was-yesterday'), [], 'a refused digest records nothing');
});

test('a digest with no APNs answer keeps its claim', async () => {
  await insertDeviceRow({ deviceId: 'timed-out-device', lastDigestDate: '2026-07-31' });
  const { sendPush } = makeRecordingPush({ failWith: async () => { throw requestTimeout(); } });

  await makeDigestJob({ sendPush }).runDigestPass();
  assert.equal(await readMarker('timed-out-device'), TODAY_IN_DUBAI);
});

test('the restore changes nothing once the row no longer holds this pass\'s claim', async () => {
  const deviceId = 'claim-moved-on';
  await insertDeviceRow({ deviceId, lastDigestDate: '2026-07-31' });
  // While the send is in flight, the marker moves on (as a later day's claim
  // would); then APNs refuses.
  const { sendPush } = makeRecordingPush({
    failWith: async () => {
      await db.query("UPDATE devices SET last_digest_date = '2026-08-02' WHERE device_id = $1", [deviceId]);
      throw apnsRefusal();
    },
  });

  await makeDigestJob({ sendPush }).runDigestPass();
  assert.equal(await readMarker(deviceId), '2026-08-02');
});

async function raceTwoDigestPasses(numberOfRounds) {
  const deviceId = 'raced-device';
  await insertDeviceRow({ deviceId, lastDigestDate: '2026-07-31' });

  for (let roundNumber = 1; roundNumber <= numberOfRounds; roundNumber += 1) {
    await db.query("UPDATE devices SET last_digest_date = '2026-07-31' WHERE device_id = $1", [deviceId]);
    await db.query('DELETE FROM notification_state WHERE device_id = $1', [deviceId]);

    // Both passes have read the unmarked row before either reaches its claim:
    // each one's weather read waits until the other has arrived too (bounded,
    // so a pass that never arrives fails the round instead of hanging it).
    let passesWaiting = 0;
    let releaseBothPasses;
    const bothPassesArrived = new Promise((resolve) => { releaseBothPasses = resolve; });
    const getWeather = async () => {
      passesWaiting += 1;
      if (passesWaiting === 2) releaseBothPasses();
      const arrivedInTime = await Promise.race([
        bothPassesArrived.then(() => true),
        new Promise((resolve) => setTimeout(() => resolve(false), 5000)),
      ]);
      assert.ok(arrivedInTime, 'both passes reached the weather read');
      return forecastAtTemperature(IN_BAND_TEMPERATURE);
    };
    const { sendPush, sentPushes } = makeRecordingPush();
    const firstPass = makeDigestJob({ getWeather, sendPush });
    const secondPass = makeDigestJob({ getWeather, sendPush });

    const [firstStats, secondStats] = await Promise.all([firstPass.runDigestPass(), secondPass.runDigestPass()]);

    assert.equal(passesWaiting, 2, `round ${roundNumber}: both passes read the row`);
    assert.equal(sentPushes.length, 1, `round ${roundNumber}: exactly one digest sent`);
    assert.equal(firstStats.pushed + secondStats.pushed, 1);
    assert.equal(firstStats.failed + secondStats.failed, 0);
    assert.equal(await readMarker(deviceId), TODAY_IN_DUBAI);
  }
}

test('two digest passes racing for one device: exactly one claims the marker and sends', async () => {
  await raceTwoDigestPasses(10);
});

test('two racing digest passes still send one digest when each update is slow', async () => {
  // A test-only trigger holds every devices update for 300 ms, so the second
  // claim certainly arrives while the first is still in progress.
  await db.query(`
    CREATE FUNCTION test_slow_device_update() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      PERFORM pg_sleep(0.3);
      RETURN NEW;
    END $$`);
  await db.query(`
    CREATE TRIGGER test_slow_device_update BEFORE UPDATE ON devices
      FOR EACH ROW EXECUTE FUNCTION test_slow_device_update()`);
  try {
    await raceTwoDigestPasses(3);
  } finally {
    await db.query('DROP TRIGGER test_slow_device_update ON devices');
    await db.query('DROP FUNCTION test_slow_device_update()');
  }
});
