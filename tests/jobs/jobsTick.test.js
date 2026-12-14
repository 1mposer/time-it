// The hourly tick in jobs/index.js: the schedule never lets a tick start
// while the previous one is still running, each pass's stats are logged as
// one line, and the optional dead-man heartbeat (HEARTBEAT_URL) is called
// only after a healthy tick. No real network: fetch is injected.

const test = require('node:test');
const assert = require('node:assert/strict');

const { startJobs } = require('../../src/jobs');
const { createDailyDigestJob } = require('../../src/jobs/dailyDigest');
const { StaleTokenError } = require('../../src/notifications/apns');
const { withConsoleCaptured } = require('./fakeApnsErrors');
const { answerDevicesSelect, answerTokenOk, answerDigestMarker, answerTokenBlank } = require('./fakeDevicesSelect');

const HEARTBEAT_URL = 'https://heartbeat.example.test/ping/secret-check-id';

function healthyStats(overrides = {}) {
  return {
    selected: 10, skippedDormant: 0, fetched: 3, cacheHits: 7, provenCells: 3, budgetHit: false, rowLimitHit: false,
    pushed: 2, sends: 2, staleBlanked: 0, failed: 0, ms: 12, ...overrides,
  };
}

// A pass that found no rows: no weather reads, no sends.
function zeroStats() {
  return healthyStats({ selected: 0, fetched: 0, cacheHits: 0, provenCells: 0, pushed: 0, sends: 0 });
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
  assert.equal(scheduled.options.noOverlap, true);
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
  // Each healthy pass attempts 12 operations (10 weather reads + 2 sends): 12
  // failures out of 24 is half, not under it.
  ['half the attempted operations failed', async () => healthyStats(), async () => healthyStats({ failed: 12 })],
  // 100 rows selected but only 10 read weather and sent, and all 10 failed:
  // 10 failures out of 20 operations.
  ['100 rows were selected, 10 sends made and 10 failed',
    async () => healthyStats({ selected: 100, fetched: 10, cacheHits: 0, provenCells: 0, sends: 10, pushed: 0, failed: 10 }),
    async () => zeroStats()],
];
for (const [name, digestPass, detectorPass] of UNHEALTHY_TICKS) {
  test(`no heartbeat when ${name}`, async () => {
    let detectorPassRuns = 0;
    const countedDetectorPass = (...args) => { detectorPassRuns += 1; return detectorPass(...args); };
    const { scheduled, heartbeatCalls } = startWithFakePasses({
      digestPass, detectorPass: countedDetectorPass, env: { HEARTBEAT_URL },
    });
    await withConsoleCaptured(() => scheduled.tick());
    assert.equal(heartbeatCalls.length, 0);
    // Each pass has its own catch: whatever the digest pass did, the detector
    // pass still runs once in the same tick.
    assert.equal(detectorPassRuns, 1, 'the detector pass ran once');
  });
}

const HEALTHY_TICKS = [
  // 4 failures out of 10 weather reads.
  ['just under half the attempted operations failed',
    async () => healthyStats({ fetched: 10, cacheHits: 0, sends: 0, pushed: 0, failed: 4 }), async () => zeroStats()],
  // 4 weather reads and 10 sends are 14 operations; 5 failures are under half
  // of those, though not under half of the reads alone.
  ['failures are under half of reads plus sends',
    async () => healthyStats({ fetched: 2, cacheHits: 2, sends: 10, pushed: 5, failed: 5 }), async () => zeroStats()],
  ['neither pass attempted anything', async () => zeroStats(), async () => zeroStats()],
];
for (const [name, digestPass, detectorPass] of HEALTHY_TICKS) {
  test(`a heartbeat when ${name}`, async () => {
    const { scheduled, heartbeatCalls } = startWithFakePasses({ digestPass, detectorPass, env: { HEARTBEAT_URL } });
    await withConsoleCaptured(() => scheduled.tick());
    assert.equal(heartbeatCalls.length, 1);
  });
}

// Stale-token answers are sends, not failures: the real digest pass, every
// send answered stale, feeds its own stats to the tick, which still beats.
test('a heartbeat when every send of the real digest pass came back stale', async () => {
  const rows = ['device-1', 'device-2', 'device-3'].map((deviceId, rowNumber) => ({
    device_id: deviceId, apns_token: `${rowNumber}`.repeat(64), home_lat: 25.16, home_lon: 55.21, timezone: 'Asia/Dubai',
    activities: [{ id: 'cycling', label: 'Cycling', displayMetrics: ['temp'], thresholds: { temp: { min: 15, required: true } } }],
    last_digest_date: null, token_last_ok_at: null, updated_at: new Date('2026-07-01T00:00:00Z'),
  }));
  const blankedDeviceIds = [];
  const db = {
    query: async (text, params) => {
      const answered = answerDevicesSelect(rows, text, params)
        ?? answerDigestMarker(rows, text, params)
        ?? answerTokenOk(rows, text, params, Date.now);
      if (answered) return answered;
      const blankedResult = answerTokenBlank(rows, text, params);
      if (blankedResult) {
        blankedDeviceIds.push(params[0]);
        return blankedResult;
      }
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
  let digestStats;
  const realDigestOverFakes = () => {
    const digest = createDailyDigestJob({
      db,
      getWeather: async () => ({ forecastStart: '2026-08-01T02:00:00Z', timezone: 'Asia/Dubai', hours: [] }),
      evaluateAll: () => [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
        days: [{ dayIndex: 0, rating: 'perfect', startIndex: 1, endIndex: 4, duration: 3 }] }],
      sendPush: async () => { throw new StaleTokenError('gone'); },
      now: () => Date.parse('2026-08-01T02:30:00Z'),
    });
    return { runDigestPass: async (options) => { digestStats = await digest.runDigestPass(options); return digestStats; } };
  };
  const scheduled = [];
  const heartbeatCalls = [];
  startJobs({
    schedule: (expression, tick, options) => scheduled.push({ tick, options }),
    weatherCache: async () => ({}),
    jobFactories: {
      createDailyDigestJob: realDigestOverFakes,
      createPerfectWindowDetectorJob: () => ({ runDetectorPass: async () => zeroStats() }),
    },
    env: { HEARTBEAT_URL },
    fetchHeartbeat: async (url) => { heartbeatCalls.push(url); return { ok: true, status: 200 }; },
  });
  await withConsoleCaptured(() => scheduled[0].tick());
  assert.deepStrictEqual(blankedDeviceIds, ['device-1', 'device-2', 'device-3'], 'every send was answered stale');
  assert.equal(digestStats.sends, 3);
  assert.equal(digestStats.failed, 0);
  assert.equal(heartbeatCalls.length, 1);
});

// --- the 45-minute per-pass watchdog ---
test('a send that never settles trips the 45-minute watchdog: logged, no heartbeat, and the next tick still runs', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const rows = [{
    device_id: 'device-1', apns_token: 'ef'.repeat(32), home_lat: 25.16, home_lon: 55.21, timezone: 'Asia/Dubai',
    activities: [{ id: 'cycling', label: 'Cycling', displayMetrics: ['temp'], thresholds: { temp: { min: 15, required: true } } }],
    last_digest_date: null, token_last_ok_at: null, updated_at: new Date('2026-07-01T00:00:00Z'),
  }];
  const db = {
    query: async (text, params) => answerDevicesSelect(rows, text, params)
      ?? answerDigestMarker(rows, text, params)
      ?? answerTokenOk(rows, text, params, Date.now)
      ?? (() => { throw new Error(`fake db: unexpected query: ${text}`); })(),
  };
  let sendNeverSettles = true;
  let detectorPassRuns = 0;
  const sendsStarted = [];
  const realDigestOverFakes = () => createDailyDigestJob({
    db,
    getWeather: async () => ({ forecastStart: '2026-08-01T02:00:00Z', timezone: 'Asia/Dubai', hours: [] }),
    evaluateAll: () => [{ activityId: 'cycling', label: 'Cycling', displayMetrics: ['temp'],
      days: [{ dayIndex: 0, rating: 'perfect', startIndex: 1, endIndex: 4, duration: 3 }] }],
    sendPush: (token) => {
      sendsStarted.push(token);
      return sendNeverSettles ? new Promise(() => {}) : Promise.resolve();
    },
    now: () => Date.parse('2026-08-01T02:30:00Z'),
  });
  const scheduled = [];
  const heartbeatCalls = [];
  startJobs({
    schedule: (expression, tick, options) => scheduled.push({ tick, options }),
    weatherCache: async () => ({}),
    jobFactories: {
      createDailyDigestJob: realDigestOverFakes,
      createPerfectWindowDetectorJob: () => ({
        runDetectorPass: async () => { detectorPassRuns += 1; return zeroStats(); },
      }),
    },
    env: { HEARTBEAT_URL },
    fetchHeartbeat: async (url) => { heartbeatCalls.push(url); return { ok: true, status: 200 }; },
  });
  const settle = () => new Promise((resolve) => setImmediate(resolve));

  const { lines } = await withConsoleCaptured(async () => {
    let tickFinished = false;
    // The tick promise is never awaited unbounded: a missing watchdog must
    // fail the assertion below, not hang the test run.
    scheduled[0].tick().then(() => { tickFinished = true; });
    for (let turn = 0; turn < 20; turn += 1) await settle();
    assert.equal(sendsStarted.length, 1, 'the pass is stuck inside the send');
    t.mock.timers.tick(45 * 60 * 1000 - 1);
    for (let turn = 0; turn < 5; turn += 1) await settle();
    assert.equal(tickFinished, false, 'not before 45 minutes');
    t.mock.timers.tick(1);
    for (let turn = 0; turn < 20; turn += 1) await settle();
    assert.equal(tickFinished, true, 'the watchdog ends the tick at 45 minutes');
  });
  assert.equal(detectorPassRuns, 1, 'the detector pass still runs after the digest pass timed out');
  assert.ok(lines.some((line) => line.includes('job pass timed out') && line.includes('daily digest')));
  assert.equal(heartbeatCalls.length, 0, 'a timed-out pass is not a healthy tick');

  // The next tick runs to the end and, healthy again, beats.
  rows[0].last_digest_date = null;
  sendNeverSettles = false;
  await withConsoleCaptured(() => scheduled[0].tick());
  assert.equal(sendsStarted.length, 2, 'the next tick ran the digest pass again');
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
  const settle = () => new Promise((resolve) => setImmediate(resolve));
  const { result: tickDone, lines } = await withConsoleCaptured(async () => {
    let tickFinished = false;
    // Never awaited unbounded: a missing abort timer must fail the assertion
    // below, not hang the test run.
    scheduled.tick().then(() => { tickFinished = true; });
    // Let both passes and the fetch start before moving the clock.
    for (let turn = 0; turn < 10; turn += 1) await Promise.resolve();
    elapsedMs = 4999;
    t.mock.timers.tick(4999);
    assert.equal(abortedAfterMs, null, 'not aborted before 5 s');
    elapsedMs = 5000;
    t.mock.timers.tick(1);
    for (let turn = 0; turn < 20; turn += 1) await settle();
    return tickFinished;
  });
  assert.equal(tickDone, true, 'the tick resolved once the heartbeat was aborted');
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

// ---------- shutdown drain ----------
// startJobs hands back stopAndDrain(): stop scheduling new ticks, then wait for
// the tick that is running (if any) to finish. app.js bounds the wait.

function startWithScheduledTask({ digestPass, detectorPass }) {
  const scheduledTask = { stopCallCount: 0, stop() { this.stopCallCount += 1; } };
  let tick;
  const jobs = startJobs({
    schedule: (expression, scheduledTick) => { tick = scheduledTick; return scheduledTask; },
    weatherCache: async () => ({}),
    jobFactories: {
      createDailyDigestJob: () => ({ runDigestPass: digestPass }),
      createPerfectWindowDetectorJob: () => ({ runDetectorPass: detectorPass }),
    },
    env: {},
    fetchHeartbeat: async () => ({ ok: true, status: 200 }),
  });
  return { jobs, tick, scheduledTask };
}

test('stopAndDrain stops the schedule and resolves at once when no tick is running', async () => {
  const { jobs, scheduledTask } = startWithScheduledTask({ digestPass: async () => zeroStats(), detectorPass: async () => zeroStats() });
  await jobs.stopAndDrain();
  assert.equal(scheduledTask.stopCallCount, 1);
});

test('stopAndDrain waits for the running tick: the digest pass in flight and the detector pass after it both finish', async () => {
  let releaseDigestPass;
  let detectorPassRan = false;
  const { jobs, tick, scheduledTask } = startWithScheduledTask({
    digestPass: () => new Promise((resolve) => { releaseDigestPass = () => resolve(zeroStats()); }),
    detectorPass: async () => { detectorPassRan = true; return zeroStats(); },
  });

  const { result: tickAndDrainDone } = await withConsoleCaptured(async () => {
    const runningTick = tick();
    await new Promise((resolve) => setImmediate(resolve)); // the digest pass is now in flight
    let drainResolved = false;
    const draining = jobs.stopAndDrain().then(() => { drainResolved = true; });
    await new Promise((resolve) => setImmediate(resolve));
    assert.equal(scheduledTask.stopCallCount, 1, 'no new tick is scheduled once stopping');
    assert.equal(drainResolved, false, 'the drain does not resolve while the pass is still running');
    releaseDigestPass();
    await draining;
    await runningTick;
    return { drainResolved, detectorPassRan };
  });
  assert.deepStrictEqual(tickAndDrainDone, { drainResolved: true, detectorPassRan: true });
});

test('stopAndDrain also resolves when the running tick itself rejects', async () => {
  // A pass that throws is caught inside the tick, so the tick promise itself
  // rejects only for a fault outside the passes. Here the digest pass, once
  // released, returns stats that cannot be written as a log line (a circular
  // object), which throws in the tick's own code. The drain is requested while
  // the pass is still in flight, so it is waiting on the tick when it rejects.
  const unloggableStats = zeroStats();
  unloggableStats.self = unloggableStats;
  let releaseDigestPass;
  const { jobs, tick } = startWithScheduledTask({
    digestPass: () => new Promise((resolve) => { releaseDigestPass = () => resolve(unloggableStats); }),
    detectorPass: async () => zeroStats(),
  });
  await withConsoleCaptured(async () => {
    let tickRejected = false;
    const runningTick = tick().catch(() => { tickRejected = true; });
    await new Promise((resolve) => setImmediate(resolve)); // the digest pass is in flight
    let drainResolved = false;
    jobs.stopAndDrain().then(() => { drainResolved = true; }, () => {});
    releaseDigestPass();
    // Bounded wait: a drain that never resolves fails the assertion below.
    for (let attempt = 0; attempt < 50 && !drainResolved; attempt += 1) {
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    await runningTick;
    assert.equal(tickRejected, true, 'the tick promise really rejected');
    assert.equal(drainResolved, true, 'the drain resolves even though the tick failed');
  });
});
