require('dotenv').config();
const app = require('./src/server');
const { initDb } = require('./src/db');
const { startJobs } = require('./src/jobs');

const PORT = process.env.PORT || 3000;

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
} = {}) {
  return initDatabase()
    .then(() => {
      expressApp.listen(port, '0.0.0.0', () => {
        log.log(`time-it listening on port ${port}`);
        startScheduledJobs();
        log.log('in-process jobs started (daily digest, hourly pass)');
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

module.exports = { installProcessHandlers, startServer };
