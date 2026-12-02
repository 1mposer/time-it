// The hourly tick in jobs/index.js: the schedule never lets a tick start
// while the previous one is still running, each pass's stats are logged as
// one line, and the optional dead-man heartbeat (HEARTBEAT_URL) is called
// only after a healthy tick. No real network: fetch is injected.

const test = require('node:test');
const assert = require('node:assert/strict');

const { startJobs } = require('../../src/jobs');
const { withConsoleCaptured } = require('./fakeApnsErrors');

const HEARTBEAT_URL = 'https://heartbeat.example.test/ping/secret-check-id';

function healthyStats(overrides = {}) {
  return {
    selected: 10, skippedDormant: 0, fetched: 3, cacheHits: 7, provenCells: 3, budgetHit: false, rowLimitHit: false,
    pushed: 2, staleBlanked: 0, failed: 0, ms: 12, ...overrides,
  };
}

// Starts the jobs with fake passes; returns the scheduled tick and the
// heartbeat calls made.
function startWithFakePasses({ digestPass, detectorPass, env = {}, fetchHeartbeat }) {
  const scheduled = [];
  const heartbeatCalls = [];
  startJobs({
    schedule: (expression, tick, options) => scheduled.push({ expression, tick, options }),
    weatherCache: async () => ({}),
    jobFactories: {
      createDailyDigestJob: () => ({ runDigestPass: digestPass }),
      createPerfectWindowDetectorJob: () => ({ runDetectorPass: detectorPass }),
    },
    env,
    fetchHeartbeat: fetchHeartbeat ?? (async (url, init) => { heartbeatCalls.push({ url, init }); return { ok: true, status: 200 }; }),
  });
  assert.equal(scheduled.length, 1);
  return { scheduled: scheduled[0], heartbeatCalls };
}

test('the hourly tick is scheduled with noOverlap: true', () => {
  const { scheduled } = startWithFakePasses({ digestPass: async () => healthyStats(), detectorPass: async () => healthyStats() });
  assert.equal(scheduled.expression, '0 * * * *');
  assert.deepStrictEqual(scheduled.options, { noOverlap: true });
});

test('each pass logs its stats as one line', async () => {
  const digestStats = healthyStats({ pushed: 4 });
  const detectorStats = healthyStats({ pushed: 1, failed: 1 });
  const { scheduled } = startWithFakePasses({ digestPass: async () => digestStats, detectorPass: async () => detectorStats });
  const { lines } = await withConsoleCaptured(() => scheduled.tick());
  const digestLines = lines.filter((line) => line.startsWith('job pass: daily digest '));
  const detectorLines = lines.filter((line) => line.startsWith('job pass: perfect-window detector '));
  assert.equal(digestLines.length, 1);
  assert.equal(detectorLines.length, 1);
  assert.deepStrictEqual(JSON.parse(digestLines[0].slice('job pass: daily digest '.length)), digestStats);
  assert.deepStrictEqual(JSON.parse(detectorLines[0].slice('job pass: perfect-window detector '.length)), detectorStats);
});

test('HEARTBEAT_URL unset: no heartbeat call at all', async () => {
  const { scheduled, heartbeatCalls } = startWithFakePasses({
    digestPass: async () => healthyStats(), detectorPass: async () => healthyStats(), env: {},
  });
  await withConsoleCaptured(() => scheduled.tick());
  assert.equal(heartbeatCalls.length, 0);
});

test('HEARTBEAT_URL set and both passes healthy: one GET to the URL with an abort signal', async () => {
  const { scheduled, heartbeatCalls } = startWithFakePasses({
    digestPass: async () => healthyStats(),
    detectorPass: async () => healthyStats({ selected: 0, fetched: 0, cacheHits: 0, provenCells: 0, pushed: 0 }),
    env: { HEARTBEAT_URL },
  });
  await withConsoleCaptured(() => scheduled.tick());
  assert.equal(heartbeatCalls.length, 1, 'a pass with no rows still counts as healthy');
  assert.equal(heartbeatCalls[0].url, HEARTBEAT_URL);
  assert.equal(heartbeatCalls[0].init.method, 'GET');
  assert.ok(heartbeatCalls[0].init.signal instanceof AbortSignal);
});

const UNHEALTHY_TICKS = [
  ['the digest pass threw', async () => { throw new Error('db down'); }, async () => healthyStats()],
  ['the detector pass threw', async () => healthyStats(), async () => { throw new Error('db down'); }],
  ['a pass hit the job budget', async () => healthyStats({ budgetHit: true }), async () => healthyStats()],
  ['half the selected rows failed', async () => healthyStats(), async () => healthyStats({ selected: 10, failed: 5 })],
];
for (const [name, digestPass, detectorPass] of UNHEALTHY_TICKS) {
  test(`no heartbeat when ${name}`, async () => {
    const { scheduled, heartbeatCalls } = startWithFakePasses({ digestPass, detectorPass, env: { HEARTBEAT_URL } });
    await withConsoleCaptured(() => scheduled.tick());
    assert.equal(heartbeatCalls.length, 0);
  });
}

test('just under half the rows failing still beats', async () => {
  const { scheduled, heartbeatCalls } = startWithFakePasses({
    digestPass: async () => healthyStats({ selected: 10, failed: 4 }),
    detectorPass: async () => healthyStats(),
    env: { HEARTBEAT_URL },
  });
  await withConsoleCaptured(() => scheduled.tick());
  assert.equal(heartbeatCalls.length, 1);
});

test('a heartbeat that never answers is aborted at 5 s; the tick resolves and the URL is never logged', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let abortedAfterMs = null;
  let elapsedMs = 0;
  const fetchHeartbeat = (url, { signal }) => new Promise((resolve, reject) => {
    signal.addEventListener('abort', () => { abortedAfterMs = elapsedMs; reject(signal.reason); });
  });
  const { scheduled } = startWithFakePasses({
    digestPass: async () => healthyStats(), detectorPass: async () => healthyStats(),
    env: { HEARTBEAT_URL }, fetchHeartbeat,
  });
  const { result: tickDone, lines } = await withConsoleCaptured(async () => {
    const tickPromise = scheduled.tick();
    // Let both passes and the fetch start before moving the clock.
    for (let turn = 0; turn < 10; turn += 1) await Promise.resolve();
    elapsedMs = 4999;
    t.mock.timers.tick(4999);
    assert.equal(abortedAfterMs, null, 'not aborted before 5 s');
    elapsedMs = 5000;
    t.mock.timers.tick(1);
    await tickPromise;
    return true;
  });
  assert.equal(tickDone, true);
  assert.equal(abortedAfterMs, 5000);
  assert.ok(lines.some((line) => line.startsWith('job heartbeat:')), 'the failed heartbeat is logged');
  assert.ok(!lines.join('\n').includes('secret-check-id'), 'the heartbeat URL is never logged');
});

test('a heartbeat answering non-OK or rejecting never rejects the tick', async () => {
  for (const fetchHeartbeat of [
    async () => ({ ok: false, status: 503 }),
    async () => { throw new TypeError('fetch failed'); },
  ]) {
    const { scheduled } = startWithFakePasses({
      digestPass: async () => healthyStats(), detectorPass: async () => healthyStats(),
      env: { HEARTBEAT_URL }, fetchHeartbeat,
    });
    const { lines } = await withConsoleCaptured(() => scheduled.tick());
    assert.ok(lines.some((line) => line.startsWith('job heartbeat:')));
    assert.ok(!lines.join('\n').includes('secret-check-id'));
  }
});
