// initDb against a fake pool: the pg Pool's query is replaced, so no
// connection is made. Schema statements are recorded; the token_last_ok_at
// boot backfill is matched exactly and then evaluated against in-memory rows,
// so a wrong statement cannot pass.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');

const { initDb } = require('../../src/db');
const { dateOnlyString } = require('../../src/weather/timeBoundary');

const squash = (text) => text.replace(/\s+/g, ' ').trim();

// Only digest markers dated before the cut-off prove a token: those were
// written after APNs accepted the push. The statement must be exactly this.
const BACKFILL_CUTOFF = '2026-12-02';
const BACKFILL_SQL = 'UPDATE devices d SET token_last_ok_at = d.updated_at WHERE d.token_last_ok_at IS NULL '
  + "AND d.apns_token IS NOT NULL AND d.last_digest_date < DATE '2026-12-02';";

function makeFakeStore({ devices = [] } = {}) {
  const statements = [];
  let columnAdded = false;
  async function query(text) {
    const sql = squash(text);
    statements.push(sql);
    if (/^ALTER TABLE devices ADD COLUMN IF NOT EXISTS token_last_ok_at TIMESTAMPTZ;?$/.test(sql)) {
      columnAdded = true;
      for (const row of devices) if (!('token_last_ok_at' in row)) row.token_last_ok_at = null;
      return { rows: [], rowCount: 0 };
    }
    if (sql.startsWith('UPDATE devices')) {
      assert.ok(columnAdded, 'the backfill runs after the column exists');
      assert.equal(sql, BACKFILL_SQL);
      let rowCount = 0;
      for (const row of devices) {
        // NULL < date is not true in SQL: a row with no marker never matches.
        const marker = dateOnlyString(row.last_digest_date);
        const markedBeforeCutoff = marker !== null && marker < BACKFILL_CUTOFF;
        if (row.token_last_ok_at == null && row.apns_token != null && markedBeforeCutoff) {
          row.token_last_ok_at = row.updated_at;
          rowCount += 1;
        }
      }
      return { rows: [], rowCount };
    }
    if (/^(CREATE TABLE IF NOT EXISTS|CREATE INDEX IF NOT EXISTS|ALTER TABLE \w+ (ALTER COLUMN|ADD COLUMN IF NOT EXISTS))/.test(sql)) {
      return { rows: [], rowCount: 0 };
    }
    throw new Error(`fake pool: unexpected statement: ${sql}`);
  }
  return { statements, query, devices };
}

function withFakePool(t, store) {
  t.mock.method(Pool.prototype, 'query', function fakeQuery(text, params) { return store.query(text, params); });
}

const T0 = new Date('2026-11-01T08:00:00Z');
const tokenedDevice = (deviceId, overrides = {}) => ({
  device_id: deviceId, apns_token: 'a'.repeat(64), last_digest_date: null, updated_at: T0, ...overrides,
});

test('initDb adds token_last_ok_at with an idempotent ALTER and runs cleanly twice', async (t) => {
  const store = makeFakeStore();
  withFakePool(t, store);
  await initDb();
  const first = [...store.statements];
  await initDb();
  assert.deepStrictEqual(store.statements.slice(first.length), first, 'the second run issues the same statements');
  assert.ok(first.includes('ALTER TABLE devices ADD COLUMN IF NOT EXISTS token_last_ok_at TIMESTAMPTZ;'));
  assert.ok(first.includes(BACKFILL_SQL));
});

test('the backfill proves a row whose digest marker is dated before the cut-off', async (t) => {
  // pg driver shape: DATE 2026-12-01 → a JS Date at local midnight.
  const devices = [tokenedDevice('marked-before', { last_digest_date: new Date(2026, 11, 1) })];
  withFakePool(t, makeFakeStore({ devices }));
  await initDb();
  assert.deepStrictEqual(devices[0].token_last_ok_at, T0);
});

test('a digest marker dated on or after the cut-off leaves token_last_ok_at NULL', async (t) => {
  const devices = [
    tokenedDevice('marked-on', { last_digest_date: new Date(2026, 11, 2) }),
    tokenedDevice('marked-after', { last_digest_date: new Date(2026, 11, 3) }),
  ];
  withFakePool(t, makeFakeStore({ devices }));
  await initDb();
  assert.deepStrictEqual(devices.map((d) => d.token_last_ok_at), [null, null]);
});

test('a row with only a notification_state row (no digest marker) stays NULL', async (t) => {
  // The detector inserts its dedup row before it pushes, so that row proves
  // nothing; the statement is matched exactly, so it cannot read the table.
  const devices = [tokenedDevice('alerted-only')];
  withFakePool(t, makeFakeStore({ devices }));
  await initDb();
  assert.equal(devices[0].token_last_ok_at, null);
});

test('the backfill leaves never-pushed, deactivated and already-set rows alone; running it twice changes nothing', async (t) => {
  const devices = [
    tokenedDevice('digested', { last_digest_date: new Date(2026, 9, 30) }),
    tokenedDevice('never-pushed'),
    tokenedDevice('deactivated', { apns_token: null, last_digest_date: new Date(2026, 9, 30) }),
    tokenedDevice('already', { last_digest_date: new Date(2026, 9, 30), token_last_ok_at: new Date('2026-11-10T00:00:00Z') }),
  ];
  withFakePool(t, makeFakeStore({ devices }));

  await initDb();
  const byId = Object.fromEntries(devices.map((d) => [d.device_id, d.token_last_ok_at]));
  assert.deepStrictEqual(byId, {
    digested: T0,
    'never-pushed': null,
    deactivated: null,
    already: new Date('2026-11-10T00:00:00Z'),
  });

  const snapshot = structuredClone(devices);
  await initDb();
  assert.deepStrictEqual(devices, snapshot);
});
