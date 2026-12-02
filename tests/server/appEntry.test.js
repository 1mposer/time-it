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
