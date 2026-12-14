// Keeps the fixtures the iOS test suite reads honest: each one is produced by,
// or accepted by, the real server code, so a server change that moves the
// wire cannot leave the iOS tests checking a stale shape.
//
// 1. tests/fixtures/server-route-response/response.json — the iOS decoder,
//    week-dot and hour-quality tests read it. It is regenerated here through
//    the real /rating route, weather module and engine, with only the
//    provider faked (global fetch answers provider-payload.json), and must
//    match the committed file byte for byte. After a deliberate wire change:
//      REGENERATE_SERVER_ROUTE_RESPONSE=1 node --test tests/server/sharedClientFixtures.test.js
//    then commit the new file (and update the iOS tests that read it).
//
// 2. tests/fixtures/build11-wire/*.encoded.json — the exact bytes the iOS
//    encoders produce for a canonical draft of each Activity shape (the iOS
//    test compares its encoder output with these files). Here they go through
//    the real routers, and their content must equal the hand-written build-11
//    fixtures beside them, coordinates rounded to 2 dp as the client sends them.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const express = require('express');
const supertest = require('supertest');

const createRatingRouter = require('../../src/routes/rating');
const createDevicesRouter = require('../../src/routes/devices');
const { getWeather } = require('../../src/weather');
const { withoutDustReading } = require('../fixtures/build11-wire/withoutDustReading');

const FIXTURES = path.join(__dirname, '..', 'fixtures');
const ROUTE_RESPONSE_DIR = path.join(FIXTURES, 'server-route-response');
const WIRE_DIR = path.join(FIXTURES, 'build11-wire');

const readJson = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));

const originalFetch = global.fetch;
const originalApiKey = process.env.API_KEY;
function restoreProvider() {
  global.fetch = originalFetch;
  if (originalApiKey === undefined) delete process.env.API_KEY;
  else process.env.API_KEY = originalApiKey;
}

/** Only the provider is fake: global fetch answers the committed payload. */
function fakeProviderAnswering(payload) {
  process.env.API_KEY = 'test-key';
  global.fetch = async () => ({ ok: true, status: 200, json: async () => structuredClone(payload) });
}

test('the shared /rating response fixture is what the real route answers today', async (t) => {
  t.after(restoreProvider);
  fakeProviderAnswering(readJson(path.join(ROUTE_RESPONSE_DIR, 'provider-payload.json')));
  const app = express();
  app.use(express.json());
  app.use('/api/v1', createRatingRouter({ getWeather }));

  const res = await supertest(app)
    .post('/api/v1/rating')
    .send(readJson(path.join(ROUTE_RESPONSE_DIR, 'request.json')));
  assert.equal(res.status, 200);

  const responseFile = path.join(ROUTE_RESPONSE_DIR, 'response.json');
  // Express serialises the body compactly; the fixture is those exact bytes.
  if (process.env.REGENERATE_SERVER_ROUTE_RESPONSE === '1') {
    fs.writeFileSync(responseFile, res.text);
  }
  assert.equal(res.text, fs.readFileSync(responseFile, 'utf8'),
    'the committed response.json no longer matches the route — regenerate it (see the header)');
});

test('the shared /rating response fixture carries what the live wire carries', () => {
  const response = readJson(path.join(ROUTE_RESPONSE_DIR, 'response.json'));
  for (const activity of response.activities) {
    for (const day of activity.days) {
      assert.equal(Object.keys(day).at(-1), 'score', 'score is the last key on every day');
    }
  }
  assert.ok(response.hours.every((hour) => hour.moon.length === 1), 'every hour carries its moon phase');
});

/** The client's coordinates: two decimals, as WireCoordinate rounds them. */
const roundedTo2dp = (value) => Number(value.toFixed(2));

function makeWireApp() {
  const forecast = { forecastStart: '2026-06-19T20:00:00Z', timezone: 'Asia/Dubai', hours: [] };
  const hours = Array.from({ length: 48 }, () => ({
    temp: 25, humidity: 40, windSpeed: 10, rainFall: 0, cloudCover: 10, visibility: 10,
    moon: ['full moon'], uV: 3, darkness: 0, douglasScale: 0,
    swellHeight: 0, swellLength: 0, tide: 0, seaWarning: false,
  }));
  const { tagLocalDays } = require('../../src/weather/timeBoundary');
  forecast.hours = tagLocalDays(hours, forecast.forecastStart, forecast.timezone);
  const fakeWeather = async () => forecast;
  const db = { query: async () => ({ rows: [], rowCount: 1 }) };
  const app = express();
  app.use(express.json());
  app.use('/api/v1', createRatingRouter({ getWeather: fakeWeather }));
  app.use('/api/v1', createDevicesRouter({ getWeather: fakeWeather, db }));
  return app;
}

test('the iOS-encoded rating body is the build-11 rating body, rounded, and the route takes it', async () => {
  const encoded = readJson(path.join(WIRE_DIR, 'rating.encoded.json'));
  const handWritten = readJson(path.join(WIRE_DIR, 'rating.json'));

  assert.deepStrictEqual(encoded, {
    ...handWritten, lat: roundedTo2dp(handWritten.lat), lon: roundedTo2dp(handWritten.lon),
  });
  // The morning run's retired dust reading is refused; the rest of the body is accepted.
  const refused = await supertest(makeWireApp()).post('/api/v1/rating').send(encoded);
  assert.equal(refused.status, 400);
  const res = await supertest(makeWireApp()).post('/api/v1/rating').send(withoutDustReading(encoded));
  assert.equal(res.status, 200);
});

for (const [encodedName, handWrittenName] of [
  ['device-snapshot.encoded.json', 'device-snapshot.json'],
  ['device-snapshot-dormant.encoded.json', 'device-snapshot-dormant.json'],
]) {
  test(`the iOS-encoded ${encodedName} is the build-11 snapshot body, rounded, and the route takes it`, async () => {
    const encoded = readJson(path.join(WIRE_DIR, encodedName));
    const handWritten = readJson(path.join(WIRE_DIR, handWrittenName));

    assert.deepStrictEqual(encoded, {
      ...handWritten.body,
      home: { lat: roundedTo2dp(handWritten.body.home.lat), lon: roundedTo2dp(handWritten.body.home.lon) },
    });
    // Only the morning run's retired dust reading is refused; a body without it is accepted.
    const hasDust = JSON.stringify(encoded).includes('dustAlert');
    const refused = await supertest(makeWireApp()).put(`/api/v1/devices/${handWritten.deviceId}`).send(encoded);
    assert.equal(refused.status, hasDust ? 400 : 204);
    const res = await supertest(makeWireApp()).put(`/api/v1/devices/${handWritten.deviceId}`).send(withoutDustReading(encoded));
    assert.equal(res.status, 204);
  });
}
