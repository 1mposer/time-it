const test = require('node:test');
const assert = require('node:assert/strict');
const {
  LIVE_METRICS,
  COMING_SOON_METRICS,
  METRIC_KINDS,
  isKnown,
  isAvailable,
  kindOf,
} = require('../../src/weather/metricCatalog');

// The catalog is the server-side source of truth ADR-0005's coming-soon hard-400
// reads. Live = real adapter data; coming-soon = parse.js placeholders that would
// trivially pass a threshold (the silent false-Perfect hazard).
test('live metrics are exactly the real-data fields parse.js emits', () => {
  assert.deepStrictEqual(
    [...LIVE_METRICS].sort(),
    ['cloudCover', 'humidity', 'moon', 'rainFall', 'temp', 'uV', 'visibility', 'windSpeed'].sort(),
  );
});

test('the catalog and parse.js agree: every parsed hour key is catalogued, and every coming-soon key is a 0/false placeholder', () => {
  const { parseWeather } = require('../../src/weather/parse');
  const { meteosourceAdapter } = require('../../src/weather/adapters/meteosource');
  const providerSample = require('../fixtures/meteosource-point-sample.json');
  const { hours } = parseWeather(structuredClone(providerSample), meteosourceAdapter);
  const parsedKeys = Object.keys(hours[0]);
  const cataloguedKeys = [...LIVE_METRICS, ...COMING_SOON_METRICS];
  assert.deepStrictEqual([...parsedKeys].sort(), [...cataloguedKeys].sort(),
    'a metric parse.js emits but the catalog lacks (or the reverse) fails here');
  for (const hour of hours) {
    for (const placeholderKey of COMING_SOON_METRICS) {
      assert.ok(hour[placeholderKey] === 0 || hour[placeholderKey] === false,
        `${placeholderKey} is a placeholder, got ${hour[placeholderKey]}`);
    }
  }
});

test('coming-soon metrics are exactly the parse.js placeholder fields', () => {
  assert.deepStrictEqual(
    [...COMING_SOON_METRICS].sort(),
    ['darkness', 'douglasScale', 'seaWarning', 'swellHeight', 'swellLength', 'tide'].sort(),
  );
});

test('live and coming-soon are disjoint', () => {
  for (const m of LIVE_METRICS) assert.equal(COMING_SOON_METRICS.has(m), false, `${m} in both sets`);
});

test('isKnown: true for live and coming-soon, false for garbage', () => {
  assert.equal(isKnown('temp'), true);
  assert.equal(isKnown('seaWarning'), true); // coming-soon is still a known key
  assert.equal(isKnown('notAMetric'), false);
});

test('isAvailable: true only for live metrics', () => {
  assert.equal(isAvailable('temp'), true);
  assert.equal(isAvailable('seaWarning'), false); // known but not live
  assert.equal(isAvailable('notAMetric'), false);
});

// Every known metric has exactly one kind (validation reads it to reject a
// threshold whose shape cannot judge the metric — #27's false-Perfect hazard).
test('every known metric has a kind, and kinds are only numeric/flag/label', () => {
  const known = [...LIVE_METRICS, ...COMING_SOON_METRICS].sort();
  assert.deepStrictEqual(Object.keys(METRIC_KINDS).sort(), known);
  for (const kind of Object.values(METRIC_KINDS)) {
    assert.ok(['numeric', 'flag', 'label'].includes(kind), `unexpected kind ${kind}`);
  }
});

test('kindOf: moon is a label, seaWarning a flag, temp numeric, garbage undefined', () => {
  assert.equal(kindOf('moon'), 'label');
  assert.equal(kindOf('seaWarning'), 'flag');
  assert.equal(kindOf('temp'), 'numeric');
  assert.equal(kindOf('notAMetric'), undefined);
});

// The dust reading was retired (the forecast data has no dust value): it is no
// longer a known metric, and the server does not emit it on an hour.
test('dustAlert is not a known metric, has no kind, and no parsed hour carries it', () => {
  const { parseWeather } = require('../../src/weather/parse');
  const { meteosourceAdapter } = require('../../src/weather/adapters/meteosource');
  const providerSample = require('../fixtures/meteosource-point-sample.json');
  assert.equal(isKnown('dustAlert'), false);
  assert.equal(isAvailable('dustAlert'), false);
  assert.equal(kindOf('dustAlert'), undefined);
  assert.equal(meteosourceAdapter.dustAlert, undefined);
  const { hours } = parseWeather(structuredClone(providerSample), meteosourceAdapter);
  for (const hour of hours) assert.equal('dustAlert' in hour, false);
});
