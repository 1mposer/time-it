// The lazy pg pool: an idle-client error is emitted on the pool itself, and an
// EventEmitter 'error' with no listener throws. The pool must log it instead,
// and carry its connection and idle timeouts. No connection is made: the pg
// Pool's query is replaced so the pool instance can be captured.
//
// The timeout tests are deliberate config pins: they check the option values
// handed to the pool, not that pg applies them. The four key names
// (connectionTimeoutMillis, idleTimeoutMillis, statement_timeout,
// query_timeout) were checked by reading the pg 8.22 and pg-pool 3.14 sources,
// where each is a real option.

const test = require('node:test');
const assert = require('node:assert/strict');
const util = require('node:util');
const { Pool } = require('pg');

const db = require('../../src/db');

async function capturePool() {
  const originalQuery = Pool.prototype.query;
  let capturedPool = null;
  Pool.prototype.query = async function captureThisPool() {
    capturedPool = this;
    return { rows: [], rowCount: 0 };
  };
  try {
    await db.query('SELECT 1');
  } finally {
    Pool.prototype.query = originalQuery;
  }
  return capturedPool;
}

test('an error emitted on the pool is logged and does not throw', async () => {
  const pool = await capturePool();
  assert.ok(pool, 'the pool was created by the first query');

  const loggedLines = [];
  const originalError = console.error;
  console.error = (...args) => loggedLines.push(util.format(...args));
  try {
    const idleClientError = Object.assign(new Error('terminating connection due to administrator command'), { code: '57P01' });
    assert.doesNotThrow(() => pool.emit('error', idleClientError));
  } finally {
    console.error = originalError;
  }
  assert.equal(loggedLines.length, 1);
  assert.match(loggedLines[0], /database pool error/);
  assert.match(loggedLines[0], /57P01/);
});

test('the pool sets a 5 s connection timeout and a 30 s idle timeout', async () => {
  const pool = await capturePool();
  assert.equal(pool.options.connectionTimeoutMillis, 5000);
  assert.equal(pool.options.idleTimeoutMillis, 30000);
});

test('the pool sets a 30 s server statement timeout and a 35 s client query timeout', async () => {
  const pool = await capturePool();
  assert.equal(pool.options.statement_timeout, 30000);
  assert.equal(pool.options.query_timeout, 35000);
});
