// A provider-shaped Meteosource payload (tests/fixtures/meteosource-point-sample.json,
// built from the response schema in docs/API_documentation/meteosource/) through
// the real adapter and parser. Every hourly metric value in the sample is a
// distinct number, and the sample also carries the neighbouring fields the
// adapter must not read (feels_like, gusts, cloud_cover.low, ...). So reading
// the wrong field, or swapping two metrics in parse.js or the adapter, fails
// here. The expected values are read by hand from the sample file.

const test = require('node:test');
const assert = require('node:assert/strict');

const { parseWeather } = require('../../src/weather/parse');
const { meteosourceAdapter } = require('../../src/weather/adapters/meteosource');
const providerSample = require('../fixtures/meteosource-point-sample.json');

// The placeholder fields parse.js fills while their data sources are pending.
const PLACEHOLDERS = { darkness: 0, douglasScale: 0, swellHeight: 0, swellLength: 0, tide: 0, seaWarning: false };

test('every hourly metric is parsed from its own provider field, value by value', () => {
  const { forecastStart, timezone, hours } = parseWeather(structuredClone(providerSample), meteosourceAdapter);

  assert.equal(timezone, 'Asia/Dubai');
  // 10:00 local wall time in Dubai (+04:00) is 06:00 UTC.
  assert.equal(forecastStart, '2026-06-10T06:00:00Z');
  assert.equal(hours.length, 3);

  assert.deepStrictEqual(hours[0], {
    temp: 31.4,          // hourly.data[0].temperature (not feels_like 35.9)
    humidity: 47,        // .humidity
    windSpeed: 4.7,      // .wind.speed (not gusts 8.3)
    rainFall: 0.4,       // .precipitation.total
    cloudCover: 23,      // .cloud_cover.total (not low/middle/high 2/6/19)
    visibility: 9.2,     // .visibility
    moon: ['last quarter'], // daily.data[0].astro.moon.phase for 2026-06-10
    uV: 7,               // .uv_index
    dustAlert: false,
    ...PLACEHOLDERS,
  });

  assert.deepStrictEqual(hours[1], {
    temp: 28.8,
    humidity: 63,
    windSpeed: 2.6,
    rainFall: 0,
    cloudCover: 8,
    visibility: 12.5,
    moon: ['last quarter'],
    uV: 0,               // uv_index null at 22:00, after the 19:06 sunset: night UV is 0
    dustAlert: false,
    ...PLACEHOLDERS,
  });

  assert.deepStrictEqual(hours[2], {
    temp: 33.7,
    humidity: 39,
    windSpeed: null,     // wind section absent
    rainFall: null,      // precipitation section absent
    cloudCover: null,    // cloud_cover section absent
    visibility: 14.8,
    moon: ['new moon'],  // daily.data[1] for 2026-06-11
    uV: null,            // uv_index absent at noon, in full daylight: unknown, not 0
    dustAlert: false,
    ...PLACEHOLDERS,
  });
});
