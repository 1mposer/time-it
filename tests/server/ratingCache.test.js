// /rating through the shared weather cache (#6c spec §6, amended 2026-07-20).
// The existing rating tests inject a bare fake getWeather (one provider call per
// request by construction) — this file composes the router with a real
// createWeatherCache around a spy provider, so a regression that drops the
// cache from the wiring (or breaks its TTL/key behavior at the route level)
// fails here rather than passing silently.

const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const supertest = require('supertest');

const createRatingRouter = require('../../src/routes/rating');
const { createWeatherCache } = require('../../src/services/weatherCache');
const { tagLocalDays } = require('../../src/weather/timeBoundary');

const FORECAST_START = '2026-06-19T20:00:00Z';
const TIMEZONE = 'Asia/Dubai';

function makeFixture() {
  const hours = Array.from({ length: 48 }, () => ({
    temp: 25, humidity: 40, windSpeed: 10, rainFall: 0,
    cloudCover: 10, visibility: 10, moon: [], uV: 3, dustAlert: false,
    darkness: 0, douglasScale: 0, swellHeight: 0, swellLength: 0,
    tide: 0, seaWarning: false,
  }));
  return { forecastStart: FORECAST_START, timezone: TIMEZONE, hours: tagLocalDays(hours, FORECAST_START, TIMEZONE) };
}

const BODY = {
  lat: 25.1627, lon: 55.2077,
  activities: [{ id: 'vb', label: 'Volleyball', displayMetrics: ['temp'],
    thresholds: { temp: { min: 15, max: 35, required: true } } }],
};

test('a repeat /rating request for a cached location within the TTL does not hit the provider twice', async () => {
  let providerCalls = 0;
  const fixture = makeFixture();
  const spyGetWeather = async () => { providerCalls++; return fixture; };
  const getWeather = createWeatherCache({ getWeather: spyGetWeather, now: () => 0 });

  const app = express();
  app.use(express.json());
  app.use('/api/v1', createRatingRouter({ getWeather }));

  const first = await supertest(app).post('/api/v1/rating').send(BODY);
  const second = await supertest(app).post('/api/v1/rating').send(BODY);

  assert.equal(first.status, 200);
  assert.equal(second.status, 200);
  assert.equal(providerCalls, 1, 'second request must be served from the shared cache');
  // Contract unchanged through the cache — same body either way.
  assert.deepStrictEqual(second.body, first.body);
});

// A provider-shaped payload for the production wiring test below: one hour,
// enough for the real adapter and parser to accept it.
const PROVIDER_PAYLOAD = {
  timezone: TIMEZONE,
  hourly: { data: [{ date: '2026-06-20T00:00:00', temperature: 25, humidity: 40, wind: { speed: 10 },
    precipitation: { total: 0 }, cloud_cover: { total: 10 }, visibility: 10, uv_index: 3 }] },
  daily: { data: [] },
};

test('the production app and the production jobs share one weather cache: one provider call for all three reads', async (t) => {
  // Only global fetch is faked: the production createApp() and startJobs()
  // run with their own defaults, so dropping the cache from either wiring (or
  // giving one of them a second cache) makes a second provider call.
  const originalFetch = global.fetch;
  const originalApiKey = process.env.API_KEY;
  t.after(() => {
    global.fetch = originalFetch;
    if (originalApiKey === undefined) delete process.env.API_KEY;
    else process.env.API_KEY = originalApiKey;
  });
  process.env.API_KEY = 'test-key';
  let providerCalls = 0;
  global.fetch = async () => {
    providerCalls += 1;
    return { ok: true, status: 200, json: async () => structuredClone(PROVIDER_PAYLOAD) };
  };

  const { createApp } = require('../../src/server');
  const { startJobs } = require('../../src/jobs');
  const productionApp = createApp({ log: () => {} });
  const first = await supertest(productionApp).post('/api/v1/rating').send(BODY);
  const second = await supertest(productionApp).post('/api/v1/rating').send(BODY);
  assert.equal(first.status, 200);
  assert.equal(second.status, 200);

  const jobDeps = [];
  startJobs({
    schedule: () => {},
    jobFactories: {
      createDailyDigestJob: (deps) => { jobDeps.push(deps); return {}; },
      createPerfectWindowDetectorJob: () => ({}),
    },
  });
  await jobDeps[0].getWeather(BODY.lat, BODY.lon);

  assert.equal(providerCalls, 1, 'the second /rating and the job read are served by the same cache');
});

test('the production device route shares the weather cache: two upserts in one cell and a /rating there make one provider call', async (t) => {
  // Only global fetch and the pg Pool's query are faked: createApp() runs the
  // devices router with its own default weather lookup and db module.
  const { Pool } = require('pg');
  const originalFetch = global.fetch;
  const originalApiKey = process.env.API_KEY;
  t.after(() => {
    global.fetch = originalFetch;
    if (originalApiKey === undefined) delete process.env.API_KEY;
    else process.env.API_KEY = originalApiKey;
  });
  process.env.API_KEY = 'test-key';
  let providerCalls = 0;
  global.fetch = async () => {
    providerCalls += 1;
    return { ok: true, status: 200, json: async () => structuredClone(PROVIDER_PAYLOAD) };
  };
  // pg-shaped answers: no existing row for the new-row check, rowCount on writes.
  t.mock.method(Pool.prototype, 'query', async (text) => (
    text.startsWith('SELECT') ? { rows: [], rowCount: 0 } : { rows: [], rowCount: 1 }
  ));

  const { createApp } = require('../../src/server');
  const productionApp = createApp({ log: () => {} });
  // A cell no other test in this file reads, so the cache starts empty for it.
  const home = { lat: 24.4539, lon: 54.3773 };
  const snapshot = { apnsToken: 'ab'.repeat(32), home, activities: [] };
  const firstDevice = await supertest(productionApp)
    .put('/api/v1/devices/9f3a0c1e-4b7d-4a2e-8f6c-1d2e3f4a5b6c').send(snapshot);
  const secondDevice = await supertest(productionApp)
    .put('/api/v1/devices/1b2c3d4e-5f60-4a71-8b92-a3b4c5d6e7f8').send({ ...snapshot, apnsToken: 'cd'.repeat(32) });
  assert.equal(firstDevice.status, 204);
  assert.equal(secondDevice.status, 204);
  assert.equal(providerCalls, 1, 'the second upsert in the same cell is served by the cache');

  const rating = await supertest(productionApp).post('/api/v1/rating').send({ ...BODY, lat: home.lat, lon: home.lon });
  assert.equal(rating.status, 200);
  assert.equal(providerCalls, 1, '/rating reads the same cache the device route filled');
});
