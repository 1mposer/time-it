// Tests for the entry point app.js: the process-level crash handlers, the
// database-init exit, and that requiring the module has no side effects
// (no listener, no database, no handlers on the real process).
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');

const appEntryPath = path.resolve(__dirname, '..', '..', 'app.js');

function createRecordingLog() {
  const loggedErrorLines = [];
  return {
    loggedErrorLines,
    error: (...parts) => loggedErrorLines.push(parts),
    log: () => {},
  };
}

test('installProcessHandlers registers one uncaughtException and one unhandledRejection handler', () => {
  const { installProcessHandlers } = require(appEntryPath);
  const fakeProcess = new EventEmitter();

  installProcessHandlers({ processObject: fakeProcess, log: createRecordingLog(), exit: () => {} });

  assert.equal(fakeProcess.listenerCount('uncaughtException'), 1);
  assert.equal(fakeProcess.listenerCount('unhandledRejection'), 1);
});

test('an uncaught exception is logged and requests a non-zero exit', () => {
  const { installProcessHandlers } = require(appEntryPath);
  const fakeProcess = new EventEmitter();
  const recordingLog = createRecordingLog();
  const requestedExitCodes = [];

  installProcessHandlers({
    processObject: fakeProcess,
    log: recordingLog,
    exit: (exitCode) => requestedExitCodes.push(exitCode),
  });
  const thrownError = new Error('boom from a timer');
  fakeProcess.emit('uncaughtException', thrownError);

  assert.equal(recordingLog.loggedErrorLines.length, 1);
  assert.ok(recordingLog.loggedErrorLines[0].includes(thrownError), 'the error itself is logged');
  assert.deepEqual(requestedExitCodes, [1]);
});

test('an unhandled rejection is logged and does not request an exit', () => {
  const { installProcessHandlers } = require(appEntryPath);
  const fakeProcess = new EventEmitter();
  const recordingLog = createRecordingLog();
  const requestedExitCodes = [];

  installProcessHandlers({
    processObject: fakeProcess,
    log: recordingLog,
    exit: (exitCode) => requestedExitCodes.push(exitCode),
  });
  const rejectionReason = new Error('a promise nobody awaited');
  fakeProcess.emit('unhandledRejection', rejectionReason);

  assert.equal(recordingLog.loggedErrorLines.length, 1);
  assert.ok(recordingLog.loggedErrorLines[0].includes(rejectionReason), 'the reason itself is logged');
  assert.deepEqual(requestedExitCodes, []);
});

test('startServer still exits non-zero when the database init fails, and never listens', async () => {
  const { startServer } = require(appEntryPath);
  const recordingLog = createRecordingLog();
  const requestedExitCodes = [];
  let listenWasCalled = false;
  const fakeApp = { listen: () => { listenWasCalled = true; } };

  await startServer({
    app: fakeApp,
    initDb: () => Promise.reject(new Error('database unreachable')),
    startJobs: () => {},
    port: 0,
    exit: (exitCode) => requestedExitCodes.push(exitCode),
    log: recordingLog,
  });

  assert.deepEqual(requestedExitCodes, [1]);
  assert.equal(listenWasCalled, false);
  assert.equal(recordingLog.loggedErrorLines.length, 1);
});

// ---------- shutdown ----------

function createFakeServer() {
  return { closeCallCount: 0, close(callback) { this.closeCallCount += 1; this.closeCallback = callback; } };
}

function createRecordingFullLog() {
  const lines = [];
  return { lines, log: (...parts) => lines.push(parts.join(' ')), error: (...parts) => lines.push(parts.join(' ')) };
}

test('startServer registers SIGTERM and SIGINT handlers once it is listening, and only then', async () => {
  const { startServer } = require(appEntryPath);
  const fakeProcess = new EventEmitter();
  const fakeServer = createFakeServer();
  let listenCallback;
  const fakeApp = { listen: (port, host, callback) => { listenCallback = callback; return fakeServer; } };

  await startServer({
    app: fakeApp, initDb: () => Promise.resolve(), startJobs: () => ({ stopAndDrain: async () => {} }),
    port: 0, exit: () => {}, log: createRecordingFullLog(), processObject: fakeProcess,
  });
  assert.equal(fakeProcess.listenerCount('SIGTERM'), 0, 'nothing registered before listen');
  listenCallback();
  assert.equal(fakeProcess.listenerCount('SIGTERM'), 1);
  assert.equal(fakeProcess.listenerCount('SIGINT'), 1);
});

async function startListeningServer({ jobs, shutdownDrainMs = 5000 }) {
  const { startServer } = require(appEntryPath);
  const fakeProcess = new EventEmitter();
  const fakeServer = createFakeServer();
  const requestedExitCodes = [];
  const recordingLog = createRecordingFullLog();
  await startServer({
    app: { listen: (port, host, callback) => { setImmediate(callback); return fakeServer; } },
    initDb: () => Promise.resolve(), startJobs: () => jobs, port: 0,
    exit: (exitCode) => requestedExitCodes.push(exitCode), log: recordingLog,
    processObject: fakeProcess, shutdownDrainMs,
  });
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
  return { fakeProcess, fakeServer, requestedExitCodes, recordingLog };
}

test('SIGTERM stops accepting requests, lets the running job tick finish, and only then exits 0', async () => {
  let releaseTick;
  let stopAndDrainCallCount = 0;
  const jobs = {
    stopAndDrain: () => { stopAndDrainCallCount += 1; return new Promise((resolve) => { releaseTick = resolve; }); },
  };
  const { fakeProcess, fakeServer, requestedExitCodes } = await startListeningServer({ jobs });

  fakeProcess.emit('SIGTERM');
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(fakeServer.closeCallCount, 1, 'the listener is closed');
  assert.equal(stopAndDrainCallCount, 1, 'the jobs are told to stop and drain');
  assert.deepEqual(requestedExitCodes, [], 'no exit while the job tick is still running');

  fakeServer.closeCallback();
  releaseTick();
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.deepEqual(requestedExitCodes, [0]);
});

test('a job tick that outlasts the drain bound is cut off: exit 0 after the bound, with an error line', async () => {
  const jobs = { stopAndDrain: () => new Promise(() => {}) };
  const { fakeProcess, requestedExitCodes, recordingLog } = await startListeningServer({ jobs, shutdownDrainMs: 30 });

  fakeProcess.emit('SIGTERM');
  await new Promise((resolve) => setTimeout(resolve, 15));
  assert.deepEqual(requestedExitCodes, [], 'still waiting inside the bound');
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.deepEqual(requestedExitCodes, [0]);
  assert.ok(recordingLog.lines.some((line) => /shutdown: .*still running/.test(line)), 'the cut-off is logged');
});

test('a second signal during shutdown does not start a second shutdown', async () => {
  let stopAndDrainCallCount = 0;
  const jobs = { stopAndDrain: () => { stopAndDrainCallCount += 1; return Promise.resolve(); } };
  const { fakeProcess, fakeServer, requestedExitCodes } = await startListeningServer({ jobs });

  fakeProcess.emit('SIGTERM');
  fakeProcess.emit('SIGINT');
  fakeServer.closeCallback?.();
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(stopAndDrainCallCount, 1);
  assert.equal(fakeServer.closeCallCount, 1);
  assert.deepEqual(requestedExitCodes, [0]);
});

test('requiring app.js opens no listener, touches no database and installs no process handlers', () => {
  // Runs in a child process so a regression (the module booting on require)
  // cannot touch this test runner. The child gets an empty working directory
  // (no .env is loaded) and a database address on a closed local port, so even
  // a regression never reaches a real database.
  const emptyWorkingDirectory = fs.mkdtempSync(path.join(os.tmpdir(), 'time-it-app-entry-'));
  const childScript = `
    const net = require('node:net');
    let listenCallCount = 0;
    const originalListen = net.Server.prototype.listen;
    net.Server.prototype.listen = function (...listenArguments) {
      listenCallCount += 1;
      return originalListen.apply(this, listenArguments);
    };
    const exceptionListenersBefore = process.listenerCount('uncaughtException');
    const rejectionListenersBefore = process.listenerCount('unhandledRejection');
    require(${JSON.stringify(appEntryPath)});
    setTimeout(() => {
      console.log(JSON.stringify({
        listenCallCount,
        addedExceptionListeners: process.listenerCount('uncaughtException') - exceptionListenersBefore,
        addedRejectionListeners: process.listenerCount('unhandledRejection') - rejectionListenersBefore,
      }));
    }, 300);
  `;

  const childResult = spawnSync(process.execPath, ['-e', childScript], {
    cwd: emptyWorkingDirectory,
    env: { PATH: process.env.PATH, DATABASE_URL: 'postgres://127.0.0.1:1/none', PORT: '0' },
    encoding: 'utf8',
    timeout: 10000,
  });
  fs.rmSync(emptyWorkingDirectory, { recursive: true, force: true });

  // A clean exit on its own (status 0, no timeout signal) also proves nothing
  // was left holding the event loop open.
  assert.equal(childResult.signal, null, `child did not exit on its own: ${childResult.stderr}`);
  assert.equal(childResult.status, 0, `child failed: ${childResult.stderr}`);
  const lastOutputLine = childResult.stdout.trim().split('\n').pop();
  const childReport = JSON.parse(lastOutputLine);
  assert.deepEqual(childReport, {
    listenCallCount: 0,
    addedExceptionListeners: 0,
    addedRejectionListeners: 0,
  });
});
