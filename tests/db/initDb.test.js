// initDb against a fake pool: the pg Pool's query is replaced, so no
// connection is made. Schema statements are recorded; the token_last_ok_at
// boot backfill is evaluated against in-memory rows after its statement has
// been checked clause by clause, so a wrong statement cannot pass.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');

const { initDb } = require('../../src/db');

const squash = (text) => text.replace(/\s+/g, ' ').trim();

const BACKFILL_CLAUSES = [
  /^UPDATE devices d SET token_last_ok_at = d\.updated_at WHERE /,
  /d\.token_last_ok_at IS NULL/,
  /d\.apns_token IS NOT NULL/,
  /\(d\.last_digest_date IS NOT NULL OR EXISTS \(SELECT 1 FROM notification_state n WHERE n\.device_id = d\.device_id\)\)/,
];

function makeFakeStore({ devices = [], notificationState = [] } = {}) {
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
      for (const clause of BACKFILL_CLAUSES) assert.match(sql, clause);
      let rowCount = 0;
      for (const row of devices) {
        const pushed = row.last_digest_date != null
          || notificationState.some((n) => n.device_id === row.device_id);
        if (row.token_last_ok_at == null && row.apns_token != null && pushed) {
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

test('initDb adds token_last_ok_at with an idempotent ALTER and runs cleanly twice', async (t) => {
  const store = makeFakeStore();
  withFakePool(t, store);
  await initDb();
  const first = [...store.statements];
  await initDb();
  assert.deepStrictEqual(store.statements.slice(first.length), first, 'the second run issues the same statements');
  assert.ok(first.includes('ALTER TABLE devices ADD COLUMN IF NOT EXISTS token_last_ok_at TIMESTAMPTZ;'));
  const backfillAt = first.findIndex((s) => s.startsWith('UPDATE devices'));
  const stateTableAt = first.findIndex((s) => s.startsWith('CREATE TABLE IF NOT EXISTS notification_state'));
  assert.ok(backfillAt > stateTableAt, 'the backfill reads notification_state, so it runs after that table exists');
});

test('the boot backfill proves pushed rows only; running it twice changes nothing', async (t) => {
  const devices = [
    { device_id: 'digested', apns_token: 'a'.repeat(64), last_digest_date: new Date(2026, 9, 30), updated_at: T0 },
    { device_id: 'alerted', apns_token: 'b'.repeat(64), last_digest_date: null, updated_at: T0 },
    { device_id: 'never-pushed', apns_token: 'c'.repeat(64), last_digest_date: null, updated_at: T0 },
    { device_id: 'deactivated', apns_token: null, last_digest_date: new Date(2026, 9, 30), updated_at: T0 },
    { device_id: 'already', apns_token: 'd'.repeat(64), last_digest_date: new Date(2026, 9, 30), updated_at: T0,
      token_last_ok_at: new Date('2026-11-10T00:00:00Z') },
  ];
  const store = makeFakeStore({ devices, notificationState: [{ device_id: 'alerted' }] });
  withFakePool(t, store);

  await initDb();
  const byId = Object.fromEntries(devices.map((d) => [d.device_id, d.token_last_ok_at]));
  assert.deepStrictEqual(byId, {
    digested: T0,
    alerted: T0,
    'never-pushed': null,
    deactivated: null,
    already: new Date('2026-11-10T00:00:00Z'),
  });

  const snapshot = structuredClone(devices);
  await initDb();
  assert.deepStrictEqual(devices, snapshot);
});
