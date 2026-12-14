// The device routes on a real PostgreSQL, through the real route factory and
// the real src/db.js; only the weather lookup (the timezone resolution) is a
// fake. Covers the upsert keeping its bookkeeping columns, one tokened row per
// APNs token, the deactivating DELETE, and the one-statement erase across the
// three tables and the id spellings it matches.

const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const supertest = require('supertest');

const { db, resetDatabase, countRowsForDevice } = require('./realDatabase');
const createDevicesRouter = require('../../src/routes/devices');
const createFeedbackRouter = require('../../src/routes/feedback');

const FIRST_TOKEN = 'a'.repeat(64);
const SECOND_TOKEN = 'b'.repeat(64);
const CYCLING_ACTIVITY = {
  id: 'cycling',
  label: 'Cycling',
  displayMetrics: ['temp', 'windSpeed'],
  thresholds: { temp: { min: 15, max: 35, required: true }, windSpeed: { max: 20, required: false } },
  window: { startHour: 6, endHour: 10 },
};
const STARGAZING_ACTIVITY = {
  id: 'stargazing',
  label: 'Stargazing',
  displayMetrics: ['cloudCover'],
  thresholds: { cloudCover: { max: 20, required: true } },
  window: { startHour: 22, endHour: 2 },
};

// The weather fake answers only what the PUT reads: the location's zone.
const timezoneLookups = [];
async function fakeGetWeather(lat, lon) {
  timezoneLookups.push({ lat, lon });
  return { forecastStart: '2026-08-01T00:00:00Z', timezone: 'Asia/Dubai', hours: [] };
}

const app = express();
app.use(express.json());
app.use('/api/v1', createDevicesRouter({ getWeather: fakeGetWeather, rateLimitMode: 'observe', log: () => {} }));
app.use('/api/v1', createFeedbackRouter());

function putDevice(deviceId, { apnsToken, activities, home = { lat: 25.1627, lon: 55.2077 } }) {
  return supertest(app).put(`/api/v1/devices/${deviceId}`).send({ apnsToken, home, activities });
}

async function readDevice(deviceId) {
  const { rows } = await db.query('SELECT * FROM devices WHERE device_id = $1', [deviceId]);
  return rows[0];
}

beforeEach(async () => {
  await resetDatabase();
  timezoneLookups.length = 0;
});

test('PUT stores the snapshot with coordinates rounded to 2 dp and the activities as JSON', async () => {
  const deviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  const response = await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  assert.equal(response.status, 204);

  const storedDevice = await readDevice(deviceId);
  assert.equal(storedDevice.apns_token, FIRST_TOKEN);
  assert.equal(storedDevice.home_lat, 25.16);
  assert.equal(storedDevice.home_lon, 55.21);
  assert.equal(storedDevice.timezone, 'Asia/Dubai');
  assert.deepEqual(storedDevice.activities, [CYCLING_ACTIVITY]);
  assert.equal(storedDevice.last_digest_date, null);
  assert.equal(storedDevice.token_last_ok_at, null);
  assert.deepEqual(timezoneLookups, [{ lat: 25.16, lon: 55.21 }]);
});

test('a re-upsert replaces the snapshot and keeps last_digest_date and token_last_ok_at', async () => {
  const deviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  // What the push jobs would have written by now (test setup only).
  await db.query(
    `UPDATE devices SET last_digest_date = '2026-07-31', token_last_ok_at = '2026-07-31T05:00:00Z'
      WHERE device_id = $1`,
    [deviceId],
  );

  const response = await putDevice(deviceId, {
    apnsToken: SECOND_TOKEN, activities: [STARGAZING_ACTIVITY], home: { lat: 24.4539, lon: 54.3773 },
  });
  assert.equal(response.status, 204);

  const storedDevice = await readDevice(deviceId);
  assert.equal(storedDevice.apns_token, SECOND_TOKEN);
  assert.deepEqual(storedDevice.activities, [STARGAZING_ACTIVITY]);
  assert.equal(storedDevice.home_lat, 24.45);
  assert.equal(storedDevice.home_lon, 54.38);
  assert.equal(storedDevice.token_last_ok_at.toISOString(), '2026-07-31T05:00:00.000Z');
  const { rows: markerRows } = await db.query(
    "SELECT to_char(last_digest_date, 'YYYY-MM-DD') AS marker FROM devices WHERE device_id = $1",
    [deviceId],
  );
  assert.deepEqual(markerRows, [{ marker: '2026-07-31' }]);
  assert.equal((await db.query('SELECT count(*)::int AS device_count FROM devices')).rows[0].device_count, 1);
});

test('an empty activities list is stored as a dormant snapshot', async () => {
  const deviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  const response = await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [] });
  assert.equal(response.status, 204);
  assert.deepEqual((await readDevice(deviceId)).activities, []);
});

test('a second device claiming a token blanks it on the first row and keeps that row', async () => {
  const firstDeviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  const secondDeviceId = '5e6f7a8b-9c0d-4e1f-8a2b-3c4d5e6f7a8b';
  await putDevice(firstDeviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  await db.query("UPDATE devices SET last_digest_date = '2026-07-31' WHERE device_id = $1", [firstDeviceId]);

  const response = await putDevice(secondDeviceId, { apnsToken: FIRST_TOKEN, activities: [STARGAZING_ACTIVITY] });
  assert.equal(response.status, 204);

  const firstDevice = await readDevice(firstDeviceId);
  assert.equal(firstDevice.apns_token, null, 'the first row gives up the token');
  assert.deepEqual(firstDevice.activities, [CYCLING_ACTIVITY], 'the first row itself is kept');
  assert.notEqual(firstDevice.last_digest_date, null);
  assert.equal((await readDevice(secondDeviceId)).apns_token, FIRST_TOKEN);

  const { rows } = await db.query('SELECT device_id FROM devices WHERE apns_token = $1', [FIRST_TOKEN]);
  assert.deepEqual(rows, [{ device_id: secondDeviceId }]);

  // The same device re-sending its own token keeps it.
  await putDevice(secondDeviceId, { apnsToken: FIRST_TOKEN, activities: [STARGAZING_ACTIVITY] });
  assert.equal((await readDevice(secondDeviceId)).apns_token, FIRST_TOKEN);
});

test('DELETE deactivates: the token is blanked, the row stays, and a later PUT restores a token into it', async () => {
  const deviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  await db.query("UPDATE devices SET last_digest_date = '2026-07-31' WHERE device_id = $1", [deviceId]);

  assert.equal((await supertest(app).delete(`/api/v1/devices/${deviceId}`)).status, 204);
  const deactivatedDevice = await readDevice(deviceId);
  assert.equal(deactivatedDevice.apns_token, null);
  assert.deepEqual(deactivatedDevice.activities, [CYCLING_ACTIVITY]);

  const unknownDeviceId = '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d';
  assert.equal((await supertest(app).delete(`/api/v1/devices/${unknownDeviceId}`)).status, 204);
  assert.equal(await readDevice(unknownDeviceId), undefined, 'an unknown id creates no row');

  await putDevice(deviceId, { apnsToken: SECOND_TOKEN, activities: [CYCLING_ACTIVITY] });
  const restoredDevice = await readDevice(deviceId);
  assert.equal(restoredDevice.apns_token, SECOND_TOKEN);
  assert.notEqual(restoredDevice.last_digest_date, null, 'the marker survived the opt-out');
});

// Puts one install's rows into all three tables under `storedDeviceId`,
// through the routes (devices, suggestions) and the jobs' ledger statement's
// table (notification_state, test setup).
async function seedInstallRows(storedDeviceId, apnsToken) {
  assert.equal((await putDevice(storedDeviceId, { apnsToken, activities: [CYCLING_ACTIVITY] })).status, 204);
  const feedbackResponse = await supertest(app).post('/api/v1/feedback').send({
    deviceId: storedDeviceId, message: 'hello', appVersion: '1.0.1', build: '14', iosVersion: '18.5', kind: 'suggestion',
  });
  assert.equal(feedbackResponse.status, 204);
  await db.query(
    `INSERT INTO notification_state (device_id, activity_id, bucket_date)
     VALUES ($1, 'cycling', '2026-08-01'), ($1, 'cycling', '2026-08-02')`,
    [storedDeviceId],
  );
}

async function rowCountsFor(deviceId) {
  return {
    devices: await countRowsForDevice('devices', deviceId),
    suggestions: await countRowsForDevice('suggestions', deviceId),
    notificationState: await countRowsForDevice('notification_state', deviceId),
  };
}

const NO_ROWS = { devices: 0, suggestions: 0, notificationState: 0 };
const SEEDED_ROWS = { devices: 1, suggestions: 1, notificationState: 2 };

test('erase removes rows stored in UPPERCASE when asked in lowercase, and leaves another install alone', async () => {
  const uppercaseDeviceId = '0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D';
  const otherDeviceId = '5E6F7A8B-9C0D-4E1F-8A2B-3C4D5E6F7A8B';
  await seedInstallRows(uppercaseDeviceId, FIRST_TOKEN);
  await seedInstallRows(otherDeviceId, SECOND_TOKEN);

  const response = await supertest(app).delete(`/api/v1/devices/${uppercaseDeviceId.toLowerCase()}/data`);
  assert.equal(response.status, 204);

  assert.deepEqual(await rowCountsFor(uppercaseDeviceId), NO_ROWS);
  assert.deepEqual(await rowCountsFor(otherDeviceId), SEEDED_ROWS);
});

test('erase removes rows stored in lowercase when asked in UPPERCASE', async () => {
  const lowercaseDeviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  await seedInstallRows(lowercaseDeviceId, FIRST_TOKEN);

  const response = await supertest(app).delete(`/api/v1/devices/${lowercaseDeviceId.toUpperCase()}/data`);
  assert.equal(response.status, 204);
  assert.deepEqual(await rowCountsFor(lowercaseDeviceId), NO_ROWS);
});

test('erase removes rows stored in mixed case when the same spelling is sent, and only those', async () => {
  const mixedCaseDeviceId = '0a1B2c3D-4e5F-4a6B-8c7D-9e0F1a2B3c4D';
  const sameIdUppercase = mixedCaseDeviceId.toUpperCase();
  await seedInstallRows(mixedCaseDeviceId, FIRST_TOKEN);
  await seedInstallRows(sameIdUppercase, SECOND_TOKEN);

  // A lowercase request matches the UPPERCASE rows, not the mixed-case ones.
  assert.equal((await supertest(app).delete(`/api/v1/devices/${mixedCaseDeviceId.toLowerCase()}/data`)).status, 204);
  assert.deepEqual(await rowCountsFor(sameIdUppercase), NO_ROWS);
  assert.deepEqual(await rowCountsFor(mixedCaseDeviceId), SEEDED_ROWS);

  assert.equal((await supertest(app).delete(`/api/v1/devices/${mixedCaseDeviceId}/data`)).status, 204);
  assert.deepEqual(await rowCountsFor(mixedCaseDeviceId), NO_ROWS);
});

test('erase of an unknown id answers 204 and changes nothing; a PUT after an erase makes a fresh row', async () => {
  const deviceId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
  await seedInstallRows(deviceId, FIRST_TOKEN);

  const unknownResponse = await supertest(app).delete('/api/v1/devices/9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d/data');
  assert.equal(unknownResponse.status, 204);
  assert.deepEqual(await rowCountsFor(deviceId), SEEDED_ROWS);

  await db.query("UPDATE devices SET last_digest_date = '2026-07-31' WHERE device_id = $1", [deviceId]);
  assert.equal((await supertest(app).delete(`/api/v1/devices/${deviceId}/data`)).status, 204);
  await putDevice(deviceId, { apnsToken: FIRST_TOKEN, activities: [CYCLING_ACTIVITY] });
  const freshDevice = await readDevice(deviceId);
  assert.equal(freshDevice.last_digest_date, null, 'nothing of the erased row came back');
});
