// initDb() on a real PostgreSQL: it builds the schema from nothing, a second
// and third run change nothing, it converts the older table shapes it was
// written to convert, and its token_last_ok_at backfill marks exactly the rows
// with a digest marker dated before 2026-12-02.

const { test, before } = require('node:test');
const assert = require('node:assert/strict');

const { db, dropProjectTables } = require('./realDatabase');

async function columnsOf(tableName) {
  const { rows } = await db.query(
    `SELECT column_name, is_nullable, data_type, column_default
       FROM information_schema.columns
      WHERE table_schema = current_schema() AND table_name = $1
      ORDER BY ordinal_position`,
    [tableName],
  );
  return rows;
}

async function schemaSnapshot() {
  const { rows: indexRows } = await db.query(
    `SELECT indexname, indexdef FROM pg_indexes
      WHERE schemaname = current_schema()
        AND tablename IN ('devices', 'notification_state', 'suggestions')
      ORDER BY indexname`,
  );
  const { rows: constraintRows } = await db.query(
    `SELECT conrelid::regclass::text AS table_name, pg_get_constraintdef(oid) AS definition
       FROM pg_constraint
      WHERE conrelid::regclass::text IN ('devices', 'notification_state', 'suggestions')
      ORDER BY 1, 2`,
  );
  return {
    devices: await columnsOf('devices'),
    notificationState: await columnsOf('notification_state'),
    suggestions: await columnsOf('suggestions'),
    indexes: indexRows,
    constraints: constraintRows,
  };
}

before(async () => {
  await dropProjectTables();
});

test('initDb builds the schema from an empty database, and later runs leave it unchanged', async () => {
  await db.initDb();
  const schemaAfterFirstRun = await schemaSnapshot();

  const deviceColumnNames = schemaAfterFirstRun.devices.map((column) => column.column_name);
  assert.deepEqual(deviceColumnNames, [
    'device_id', 'apns_token', 'home_lat', 'home_lon', 'timezone', 'activities', 'last_digest_date', 'updated_at',
    'token_last_ok_at',
  ]);
  const apnsTokenColumn = schemaAfterFirstRun.devices.find((column) => column.column_name === 'apns_token');
  assert.equal(apnsTokenColumn.is_nullable, 'YES', 'a NULL token means deactivated, so the column must allow it');

  const suggestionKindColumn = schemaAfterFirstRun.suggestions.find((column) => column.column_name === 'kind');
  assert.equal(suggestionKindColumn.is_nullable, 'NO');
  assert.match(suggestionKindColumn.column_default, /'suggestion'/);

  assert.ok(
    schemaAfterFirstRun.indexes.some((index) => index.indexname === 'suggestions_device_created_idx'),
    'the feedback ceiling index exists',
  );
  assert.ok(
    schemaAfterFirstRun.constraints.some((constraint) => constraint.table_name === 'notification_state'
      && /REFERENCES devices\(device_id\) ON DELETE CASCADE/.test(constraint.definition)),
    'notification_state references devices',
  );

  await db.initDb();
  await db.initDb();
  assert.deepEqual(await schemaSnapshot(), schemaAfterFirstRun);
});

test('initDb keeps existing rows when it runs again', async () => {
  await db.initDb();
  await db.query(
    `INSERT INTO devices (device_id, apns_token, home_lat, home_lon, timezone, activities)
     VALUES ('kept-device', 'aa', 25.16, 55.21, 'Asia/Dubai', '[]'::jsonb)`,
  );
  await db.query(
    `INSERT INTO suggestions (device_id, message, app_version, build, ios_version, kind)
     VALUES ('kept-device', 'hello', '1.0', '12', '18.0', 'liked')`,
  );

  await db.initDb();

  const { rows: deviceRows } = await db.query("SELECT apns_token FROM devices WHERE device_id = 'kept-device'");
  assert.deepEqual(deviceRows, [{ apns_token: 'aa' }]);
  const { rows: suggestionRows } = await db.query("SELECT message, kind FROM suggestions WHERE device_id = 'kept-device'");
  assert.deepEqual(suggestionRows, [{ message: 'hello', kind: 'liked' }]);
});

test('initDb converts the older table shapes: token column made nullable, kind added as suggestion', async () => {
  await dropProjectTables();
  // The tables as they stood before the deactivate-not-delete change and
  // before the feedback kind and token_last_ok_at columns existed.
  await db.query(`
    CREATE TABLE devices (
      device_id        TEXT PRIMARY KEY,
      apns_token       TEXT NOT NULL,
      home_lat         DOUBLE PRECISION NOT NULL,
      home_lon         DOUBLE PRECISION NOT NULL,
      timezone         TEXT NOT NULL,
      activities       JSONB NOT NULL,
      last_digest_date DATE,
      updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
    )`);
  await db.query(`
    CREATE TABLE suggestions (
      id          BIGSERIAL PRIMARY KEY,
      device_id   TEXT NOT NULL,
      message     TEXT NOT NULL,
      app_version TEXT NOT NULL,
      build       TEXT NOT NULL,
      ios_version TEXT NOT NULL,
      created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
    )`);
  await db.query(
    `INSERT INTO suggestions (device_id, message, app_version, build, ios_version)
     VALUES ('older-device', 'from build 7', '1.0', '7', '17.5')`,
  );

  await db.initDb();
  await db.initDb();

  const apnsTokenColumn = (await columnsOf('devices')).find((column) => column.column_name === 'apns_token');
  assert.equal(apnsTokenColumn.is_nullable, 'YES');
  const { rows: suggestionRows } = await db.query("SELECT kind FROM suggestions WHERE device_id = 'older-device'");
  assert.deepEqual(suggestionRows, [{ kind: 'suggestion' }]);
  await assert.rejects(
    db.query(
      `INSERT INTO suggestions (device_id, message, app_version, build, ios_version, kind)
       VALUES ('older-device', 'x', '1.0', '7', '17.5', 'other')`,
    ),
    /check constraint/i,
    'a kind outside suggestion | liked is refused by the database',
  );
});

test('the token_last_ok_at backfill marks only tokened rows with a digest marker before 2026-12-02', async () => {
  await dropProjectTables();
  await db.initDb();

  const updatedAtText = '2026-11-20T08:00:00Z';
  const alreadySetText = '2026-11-25T09:30:00Z';
  const insertDevice = (deviceId, apnsToken, lastDigestDate, tokenLastOkAt) => db.query(
    `INSERT INTO devices (device_id, apns_token, home_lat, home_lon, timezone, activities, last_digest_date, updated_at, token_last_ok_at)
     VALUES ($1, $2, 25.16, 55.21, 'Asia/Dubai', '[]'::jsonb, $3::date, $4::timestamptz, $5::timestamptz)`,
    [deviceId, apnsToken, lastDigestDate, updatedAtText, tokenLastOkAt],
  );
  await insertDevice('marker-day-before-cutoff', 'aa', '2026-12-01', null);
  await insertDevice('marker-on-cutoff', 'bb', '2026-12-02', null);
  await insertDevice('marker-after-cutoff', 'cc', '2026-12-03', null);
  await insertDevice('never-pushed', 'dd', null, null);
  await insertDevice('no-token', null, '2026-11-01', null);
  await insertDevice('already-set', 'ee', '2026-11-01', alreadySetText);

  await db.initDb();

  const readTokenLastOk = async () => {
    const { rows } = await db.query('SELECT device_id, token_last_ok_at FROM devices ORDER BY device_id');
    return Object.fromEntries(rows.map((row) => [
      row.device_id, row.token_last_ok_at === null ? null : row.token_last_ok_at.toISOString(),
    ]));
  };
  const afterFirstRun = await readTokenLastOk();
  assert.deepEqual(afterFirstRun, {
    'already-set': new Date(alreadySetText).toISOString(),
    'marker-after-cutoff': null,
    'marker-day-before-cutoff': new Date(updatedAtText).toISOString(),
    'marker-on-cutoff': null,
    'never-pushed': null,
    'no-token': null,
  });

  await db.initDb();
  assert.deepEqual(await readTokenLastOk(), afterFirstRun, 'a second run changes nothing');
});
