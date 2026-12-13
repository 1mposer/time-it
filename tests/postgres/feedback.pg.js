// POST /api/v1/feedback on a real PostgreSQL, through the production app
// (createApp) and the real src/db.js: the per-device ceiling of 20 suggestions
// per rolling 24 hours is enforced by the route's single conditional INSERT.

const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const supertest = require('supertest');

const { db, resetDatabase, countRowsForDevice } = require('./realDatabase');
const { createApp } = require('../../src/server');

const CEILING_PER_DEVICE_PER_DAY = 20;
const FIRST_DEVICE_ID = '9f3a0c1e-4b7d-4a2e-8f6c-1d2e3f4a5b6c';
const SECOND_DEVICE_ID = '1b2c3d4e-5f60-4a71-8b92-a3b4c5d6e7f8';

// The production app with its limiters in their default observe mode and
// their log lines dropped.
const app = createApp({ env: {}, log: () => {} });

function suggestionBody(deviceId, messageNumber) {
  return {
    deviceId,
    message: `  suggestion number ${messageNumber}  `,
    appVersion: '1.0.1',
    build: '14',
    iosVersion: '18.5',
  };
}

function postFeedback(body) {
  return supertest(app).post('/api/v1/feedback').send(body);
}

async function postSequentially(deviceId, numberOfPosts) {
  const statusCodes = [];
  for (let messageNumber = 1; messageNumber <= numberOfPosts; messageNumber += 1) {
    const response = await postFeedback(suggestionBody(deviceId, messageNumber));
    statusCodes.push(response.status);
  }
  return statusCodes;
}

beforeEach(async () => {
  await resetDatabase();
});

test('a suggestion is stored trimmed, with its build metadata and the default kind', async () => {
  const response = await postFeedback(suggestionBody(FIRST_DEVICE_ID, 1));
  assert.equal(response.status, 204);

  const { rows } = await db.query('SELECT device_id, message, app_version, build, ios_version, kind FROM suggestions');
  assert.deepEqual(rows, [{
    device_id: FIRST_DEVICE_ID,
    message: 'suggestion number 1',
    app_version: '1.0.1',
    build: '14',
    ios_version: '18.5',
    kind: 'suggestion',
  }]);
});

test('the 21st suggestion from one device in 24 hours is refused with 429, and another device still posts', async () => {
  const statusCodes = await postSequentially(FIRST_DEVICE_ID, CEILING_PER_DEVICE_PER_DAY);
  assert.deepEqual(statusCodes, Array(CEILING_PER_DEVICE_PER_DAY).fill(204));

  const refusedResponse = await postFeedback({ ...suggestionBody(FIRST_DEVICE_ID, 21), kind: 'liked' });
  assert.equal(refusedResponse.status, 429);
  assert.deepEqual(refusedResponse.body, { errors: [{ message: 'Too many suggestions today — try again tomorrow' }] });
  assert.equal(await countRowsForDevice('suggestions', FIRST_DEVICE_ID), CEILING_PER_DEVICE_PER_DAY);

  const otherDeviceResponse = await postFeedback(suggestionBody(SECOND_DEVICE_ID, 1));
  assert.equal(otherDeviceResponse.status, 204);
});

test('the window is rolling: suggestions older than 24 hours no longer count', async () => {
  await postSequentially(FIRST_DEVICE_ID, CEILING_PER_DEVICE_PER_DAY);
  assert.equal((await postFeedback(suggestionBody(FIRST_DEVICE_ID, 21))).status, 429);

  // Age five of the stored rows past the 24-hour window (test setup only).
  await db.query(
    `UPDATE suggestions SET created_at = now() - interval '24 hours 1 minute'
      WHERE id IN (SELECT id FROM suggestions WHERE device_id = $1 ORDER BY id LIMIT 5)`,
    [FIRST_DEVICE_ID],
  );

  const afterAgingStatusCodes = [];
  for (let messageNumber = 22; messageNumber <= 27; messageNumber += 1) {
    afterAgingStatusCodes.push((await postFeedback(suggestionBody(FIRST_DEVICE_ID, messageNumber))).status);
  }
  assert.deepEqual(afterAgingStatusCodes, [204, 204, 204, 204, 204, 429]);
});

test('20 parallel posts from a device already at 19 store exactly one more suggestion', async () => {
  await postSequentially(FIRST_DEVICE_ID, CEILING_PER_DEVICE_PER_DAY - 1);

  const parallelResponses = await Promise.all(
    Array.from({ length: 20 }, (_, offset) => postFeedback(suggestionBody(FIRST_DEVICE_ID, 100 + offset))),
  );
  const parallelStatusCodes = parallelResponses.map((response) => response.status);

  const storedCount = await countRowsForDevice('suggestions', FIRST_DEVICE_ID);
  assert.equal(storedCount, CEILING_PER_DEVICE_PER_DAY, `stored ${storedCount}; statuses ${parallelStatusCodes.join(',')}`);
  assert.equal(parallelStatusCodes.filter((statusCode) => statusCode === 204).length, 1);
  assert.equal(parallelStatusCodes.filter((statusCode) => statusCode === 429).length, 19);
});

// Marked todo: it runs and reports its result on every run without failing
// the job, pending an owner decision.
test('20 parallel posts at 19 store exactly one more, even when each insert is slow', {
  todo: 'pending an owner decision',
}, async () => {
  // Parallel posts above usually finish one after another, because each
  // insert takes well under a millisecond. Here a test-only trigger holds
  // every inserted row for 300 ms, so the statements truly overlap — as they
  // could on a busy database. The route's own statement is unchanged.
  await postSequentially(FIRST_DEVICE_ID, CEILING_PER_DEVICE_PER_DAY - 1);
  await db.query(`
    CREATE FUNCTION test_slow_suggestion_insert() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      PERFORM pg_sleep(0.3);
      RETURN NEW;
    END $$`);
  await db.query(`
    CREATE TRIGGER test_slow_suggestion_insert BEFORE INSERT ON suggestions
      FOR EACH ROW EXECUTE FUNCTION test_slow_suggestion_insert()`);

  try {
    const parallelResponses = await Promise.all(
      Array.from({ length: 20 }, (_, offset) => postFeedback(suggestionBody(FIRST_DEVICE_ID, 200 + offset))),
    );
    const parallelStatusCodes = parallelResponses.map((response) => response.status);
    const storedCount = await countRowsForDevice('suggestions', FIRST_DEVICE_ID);
    assert.equal(storedCount, CEILING_PER_DEVICE_PER_DAY, `stored ${storedCount}; statuses ${parallelStatusCodes.join(',')}`);
  } finally {
    await db.query('DROP TRIGGER test_slow_suggestion_insert ON suggestions');
    await db.query('DROP FUNCTION test_slow_suggestion_insert()');
  }
});
