// Postgres layer over DATABASE_URL (ADR-0006). `query` is a lazy pool
// passthrough (no connection until the first query) and `initDb()` idempotently
// creates the tables: devices (one row per opted-in install; NULL apns_token =
// deactivated for push — a row is deleted only by its install's erase
// request, ADR-0010;
// token_last_ok_at = when APNs last accepted a push to the token, backfilled
// at boot for rows with a digest marker dated before 2026-12-02),
// notification_state (the detector's dedup ledger), and suggestions (beta
// feedback inbox — deliberately no FK to devices; `kind` suggestion | liked,
// added by a re-runnable ALTER that backfills existing rows as 'suggestion').

const { Pool } = require('pg');

// A connection attempt gives up after 5 s; an idle client is closed after 30 s.
// Postgres cancels a statement running past 30 s (statement_timeout), and the
// client stops waiting for any query after 35 s (query_timeout) — so a query
// always settles.
const CONNECTION_TIMEOUT_MS = 5000;
const IDLE_TIMEOUT_MS = 30000;
const STATEMENT_TIMEOUT_MS = 30000;
const QUERY_TIMEOUT_MS = 35000;

let pool;
function getPool() {
  if (!pool) {
    pool = new Pool({
      connectionString: process.env.DATABASE_URL,
      connectionTimeoutMillis: CONNECTION_TIMEOUT_MS,
      idleTimeoutMillis: IDLE_TIMEOUT_MS,
      statement_timeout: STATEMENT_TIMEOUT_MS,
      query_timeout: QUERY_TIMEOUT_MS,
    });
    // An idle client's error is emitted on the pool; without a listener Node
    // would throw it. Log it — the pool drops that client and opens a new one
    // on the next query.
    pool.on('error', (err) => {
      console.error(`database pool error: ${err.code ?? 'no code'} ${err.message}`);
    });
  }
  return pool;
}

function query(text, params) {
  return getPool().query(text, params);
}

async function initDb() {
  await query(`
    CREATE TABLE IF NOT EXISTS devices (
      device_id        TEXT PRIMARY KEY,
      apns_token       TEXT,
      home_lat         DOUBLE PRECISION NOT NULL,
      home_lon         DOUBLE PRECISION NOT NULL,
      timezone         TEXT NOT NULL,
      activities       JSONB NOT NULL,
      last_digest_date DATE,
      updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  `);
  // Re-runnable conversion of the pre-ADR-0010 live table (apns_token was NOT NULL).
  await query('ALTER TABLE devices ALTER COLUMN apns_token DROP NOT NULL;');
  await query(`
    CREATE TABLE IF NOT EXISTS notification_state (
      device_id   TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
      activity_id TEXT NOT NULL,
      bucket_date DATE NOT NULL,
      notified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      PRIMARY KEY (device_id, activity_id, bucket_date)
    );
  `);
  // When APNs last accepted a push to the row's token (set by the jobs).
  await query('ALTER TABLE devices ADD COLUMN IF NOT EXISTS token_last_ok_at TIMESTAMPTZ;');
  // Re-runnable backfill, only where NULL: a tokened row whose digest marker
  // is dated before 2026-12-02 is marked as accepted at its last update —
  // those markers were written only after APNs accepted the digest. Later
  // markers and the detector's dedup rows are not evidence of a delivered
  // push; such rows are proven only by a live accepted send.
  await query(`
    UPDATE devices d SET token_last_ok_at = d.updated_at
    WHERE d.token_last_ok_at IS NULL
      AND d.apns_token IS NOT NULL
      AND d.last_digest_date < DATE '2026-12-02';
  `);
  await query(`
    CREATE TABLE IF NOT EXISTS suggestions (
      id          BIGSERIAL PRIMARY KEY,
      device_id   TEXT NOT NULL,
      message     TEXT NOT NULL,
      app_version TEXT NOT NULL,
      build       TEXT NOT NULL,
      ios_version TEXT NOT NULL,
      created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  `);
  // Re-runnable: adds the feedback kind; every pre-existing row was a suggestion.
  await query(`
    ALTER TABLE suggestions ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'suggestion'
      CHECK (kind IN ('suggestion', 'liked'));
  `);
  await query(`
    CREATE INDEX IF NOT EXISTS suggestions_device_created_idx
      ON suggestions (device_id, created_at);
  `);
}

module.exports = { query, initDb };
