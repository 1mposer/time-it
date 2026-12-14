require('dotenv').config();
const app = require('./src/server');
const { initDb } = require('./src/db');
const { startJobs } = require('./src/jobs');

const { readLimit } = require('./src/middleware/rateLimit');

const PORT = process.env.PORT || 3000;
// How long a shutdown waits for the running job tick and open requests before
// exiting anyway. The platform must give the process at least this long after
// the stop signal (Railway: RAILWAY_DEPLOYMENT_DRAINING_SECONDS, docs/RUNBOOK.md).
const DEFAULT_SHUTDOWN_DRAIN_SECONDS = 30;

// Process-level safety nets, installed before anything else runs.
// - An uncaught exception leaves the process in an unknown state, so it is
//   logged and the process exits non-zero; the hosting platform's restart
//   policy then starts a fresh one.
// - An unhandled promise rejection is logged and the process keeps running
//   (registering this handler replaces Node's default crash-on-rejection).
// Everything is injectable so a test can drive the handlers with a fake
// process object and a fake exit.
function installProcessHandlers({
  processObject = process,
  log = console,
  exit = (exitCode) => process.exit(exitCode),
} = {}) {
  processObject.on('uncaughtException', (uncaughtError) => {
    log.error('uncaught exception, exiting', uncaughtError);
    exit(1);
  });
  processObject.on('unhandledRejection', (rejectionReason) => {
    log.error('unhandled promise rejection', rejectionReason);
  });
}

// On SIGTERM/SIGINT (a deploy or restart): stop taking requests, stop the
// hourly schedule, let a job tick that is already running finish, then exit 0.
// The wait is bounded: past `shutdownDrainMs` the process exits anyway — a
// cut-off pass is a missed send, never a duplicate (claim-before-send in the
// digest, insert-before-push in the detector).
function installShutdownHandlers({
  processObject = process,
  server,
  jobs,
  shutdownDrainMs,
  exit = (exitCode) => process.exit(exitCode),
  log = console,
}) {
  let shutdownStarted = false;
  const shutDown = async (signalName) => {
    if (shutdownStarted) return;
    shutdownStarted = true;
    log.log(`shutdown: ${signalName} received, letting a running job tick finish (up to ${shutdownDrainMs / 1000} s)`);
    const serverClosed = new Promise((resolve) => {
      if (!server) return resolve();
      server.close(() => resolve());
    });
    const jobsDrained = Promise.resolve(jobs?.stopAndDrain?.()).catch((drainError) => {
      log.error('shutdown: job drain failed', drainError);
    });
    let drainTimer;
    const drainTimedOut = new Promise((resolve) => {
      drainTimer = setTimeout(() => resolve('timed out'), shutdownDrainMs);
    });
    const outcome = await Promise.race([Promise.all([serverClosed, jobsDrained]), drainTimedOut]);
    clearTimeout(drainTimer);
    if (outcome === 'timed out') {
      log.error(`shutdown: a job tick or request was still running after ${shutdownDrainMs / 1000} s, exiting anyway`);
    } else {
      log.log('shutdown: drained, exiting');
    }
    exit(0);
  };
  processObject.on('SIGTERM', () => shutDown('SIGTERM'));
  processObject.on('SIGINT', () => shutDown('SIGINT'));
}

// initDb is idempotent (CREATE TABLE IF NOT EXISTS); a failure exits non-zero
// so Railway restarts the service instead of running push-less. GET /health
// stays DB-independent — liveness never depends on Postgres. Jobs start only
// after listen, on the single always-on replica (ADR-0006).
function startServer({
  app: expressApp = app,
  initDb: initDatabase = initDb,
  startJobs: startScheduledJobs = startJobs,
  port = PORT,
  exit = (exitCode) => process.exit(exitCode),
  log = console,
  processObject = process,
  shutdownDrainMs = readLimit('SHUTDOWN_DRAIN_SECONDS', DEFAULT_SHUTDOWN_DRAIN_SECONDS, process.env, { allowZero: true }) * 1000,
} = {}) {
  return initDatabase()
    .then(() => {
      const server = expressApp.listen(port, '0.0.0.0', () => {
        log.log(`time-it listening on port ${port}`);
        const jobs = startScheduledJobs();
        log.log('in-process jobs started (daily digest, hourly pass)');
        installShutdownHandlers({ processObject, server, jobs, shutdownDrainMs, exit, log });
      });
    })
    .catch((databaseInitError) => {
      log.error('database init failed', databaseInitError);
      exit(1);
    });
}

// Boot only when run directly (`node app.js`, `npm start`, nodemon). Requiring
// this file — as the tests do — opens no listener, no database connection and
// installs no handlers on the real process.
if (require.main === module) {
  installProcessHandlers();
  startServer();
}

module.exports = { installProcessHandlers, installShutdownHandlers, startServer };
