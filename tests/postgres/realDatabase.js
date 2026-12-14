// Shared setup for the PostgreSQL integration tests (tests/postgres/*.pg.js).
//
// These tests run the project's own SQL, through the real src/db.js, against
// a real PostgreSQL named by DATABASE_URL. They are not part of `npm test`:
// the file names end in `.pg.js`, which `node --test`'s default discovery
// does not match, and `npm run test:pg` runs them one file at a time (they
// share one database). Without DATABASE_URL they stop with a clear error
// rather than skip, so a CI job that lost its database cannot pass silently.

const pg = require('pg');

if (!process.env.DATABASE_URL) {
  throw new Error('tests/postgres needs DATABASE_URL pointing at a disposable PostgreSQL database (npm run test:pg)');
}

// These tests drop the project's tables. A database on this machine is taken
// to be disposable; any other host is refused, so a DATABASE_URL copied from
// the hosting dashboard can never have its tables dropped by a test run.
const HOSTS_ON_THIS_MACHINE = ['localhost', '127.0.0.1', '[::1]'];
const databaseHostName = new URL(process.env.DATABASE_URL).hostname;
if (!HOSTS_ON_THIS_MACHINE.includes(databaseHostName)) {
  throw new Error(`tests/postgres drops tables, so it only runs against a database on this machine (localhost, 127.0.0.1 or [::1]); DATABASE_URL names the host "${databaseHostName}"`);
}

// src/db.js keeps one pool open for the life of the process, which is what the
// server wants. A test process should exit as soon as its tests finish, so the
// pool is built with allowExitOnIdle: idle connections no longer hold the
// process open. Every other option is src/db.js's own. This must run before
// src/db.js is first required, because it reads `Pool` when it loads.
const ProductionPool = pg.Pool;
class PoolThatLetsTheTestProcessExit extends ProductionPool {
  constructor(poolOptions) {
    super({ ...poolOptions, allowExitOnIdle: true });
  }
}
pg.Pool = PoolThatLetsTheTestProcessExit;

const db = require('../../src/db');

const PROJECT_TABLES = ['notification_state', 'suggestions', 'devices'];

// Drops the project's tables and lets the real initDb() create them again, so
// every test file starts from the schema the server builds at boot.
async function resetDatabase() {
  await db.query(`DROP TABLE IF EXISTS ${PROJECT_TABLES.join(', ')} CASCADE`);
  await db.initDb();
}

async function dropProjectTables() {
  await db.query(`DROP TABLE IF EXISTS ${PROJECT_TABLES.join(', ')} CASCADE`);
}

// Row count of one table for one device id, matched exactly.
async function countRowsForDevice(tableName, deviceId) {
  const { rows } = await db.query(`SELECT count(*)::int AS row_count FROM ${tableName} WHERE device_id = $1`, [deviceId]);
  return rows[0].row_count;
}

module.exports = { db, resetDatabase, dropProjectTables, countRowsForDevice };
