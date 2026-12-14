const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const supertest = require('supertest');

const createRatingRouter = require('../../src/routes/rating');
const createDevicesRouter = require('../../src/routes/devices');
const createFeedbackRouter = require('../../src/routes/feedback');
const { MAX_VALIDATION_ERRORS_IN_RESPONSE } = require('../../src/routes/errorEnvelope');

// A validation 400 returns at most 20 errors; past that, one final element with
// no path says how many were left out. Each activity below has an empty label
// and nothing else wrong, so N activities produce exactly N validation errors.
function activitiesWithEmptyLabels(count) {
  return Array.from({ length: count }, (_, position) => ({
    id: `activity-${position}`,
    label: '',
    displayMetrics: ['temp'],
    thresholds: { temp: { min: 1, required: true } },
  }));
}

function labelError(position) {
  return { path: `activities[${position}].label`, message: 'label is required and must be a non-empty string' };
}

function makeRatingApp() {
  const app = express();
  app.use(express.json());
  const getWeatherMustNotRun = async () => assert.fail('validation failure must not reach the provider');
  app.use('/api/v1', createRatingRouter({ getWeather: getWeatherMustNotRun }));
  return app;
}

function makeDevicesApp() {
  const app = express();
  app.use(express.json());
  const getWeatherMustNotRun = async () => assert.fail('validation failure must not reach the provider');
  const dbMustNotRun = { query: async () => assert.fail('validation failure must not reach the database') };
  app.use('/api/v1', createDevicesRouter({ getWeather: getWeatherMustNotRun, db: dbMustNotRun }));
  return app;
}

const DEVICE_ID = '9f3a0c1e-4b7d-4a2e-8f6c-1d2e3f4a5b6c';
const postRating = (activityCount) =>
  supertest(makeRatingApp()).post('/api/v1/rating').send({ lat: 25.1, lon: 55.2, activities: activitiesWithEmptyLabels(activityCount) });
const putDevice = (activityCount) =>
  supertest(makeDevicesApp()).put(`/api/v1/devices/${DEVICE_ID}`).send({
    apnsToken: 'a1b2c3d4'.repeat(8),
    home: { lat: 25.1627, lon: 55.2077 },
    activities: activitiesWithEmptyLabels(activityCount),
  });

test('the cap constant is 20', () => {
  assert.equal(MAX_VALIDATION_ERRORS_IN_RESPONSE, 20);
});

test('rating: 19 and 20 found errors are returned unchanged, with no extra element', async () => {
  for (const foundCount of [19, 20]) {
    const response = await postRating(foundCount);
    assert.equal(response.status, 400);
    const expectedErrors = Array.from({ length: foundCount }, (_, position) => labelError(position));
    assert.deepStrictEqual(response.body, { errors: expectedErrors });
  }
});

test('rating: 21 found errors return the first 20 plus "1 more errors not shown"', async () => {
  const response = await postRating(21);
  assert.equal(response.status, 400);
  const expectedErrors = [
    ...Array.from({ length: 20 }, (_, position) => labelError(position)),
    { message: '1 more errors not shown' },
  ];
  assert.deepStrictEqual(response.body, { errors: expectedErrors });
  assert.ok(!('path' in response.body.errors[20]), 'the final element carries no path');
});

test('rating: 25 found errors return the first 20 plus "5 more errors not shown"', async () => {
  const response = await postRating(25);
  assert.equal(response.status, 400);
  const expectedErrors = [
    ...Array.from({ length: 20 }, (_, position) => labelError(position)),
    { message: '5 more errors not shown' },
  ];
  assert.deepStrictEqual(response.body, { errors: expectedErrors });
});

test('devices: 21 found errors return the first 20 plus "1 more errors not shown"', async () => {
  const response = await putDevice(21);
  assert.equal(response.status, 400);
  const expectedErrors = [
    ...Array.from({ length: 20 }, (_, position) => labelError(position)),
    { message: '1 more errors not shown' },
  ];
  assert.deepStrictEqual(response.body, { errors: expectedErrors });
});

test('devices: 20 found errors are returned unchanged', async () => {
  const response = await putDevice(20);
  assert.equal(response.status, 400);
  assert.deepStrictEqual(response.body, { errors: Array.from({ length: 20 }, (_, position) => labelError(position)) });
});

test('feedback: a few validation errors (below the cap) come back unchanged through the shared sender', async () => {
  const app = express();
  app.use(express.json());
  app.use('/api/v1', createFeedbackRouter({ db: { query: async () => assert.fail('validation failure must not reach the database') } }));
  const response = await supertest(app).post('/api/v1/feedback').send({ deviceId: DEVICE_ID, message: '   ' });
  assert.equal(response.status, 400);
  assert.ok(response.body.errors.length >= 2 && response.body.errors.length <= 20);
  assert.ok(response.body.errors.every((error) => typeof error.path === 'string' && typeof error.message === 'string'));
  assert.ok(!response.body.errors.some((error) => /more errors not shown/.test(error.message)));
});
