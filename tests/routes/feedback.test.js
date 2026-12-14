const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const supertest = require('supertest');

const createFeedbackRouter = require('../../src/routes/feedback');

// Stateful fake db: interprets exactly the queries the router issues. The
// insert is the conditional INSERT … SELECT … WHERE (24 h count) < limit: the
// fake applies the check and the write in one step and reports rowCount 0
// when the ceiling holds the row back. The count is per device ($1) over the
// rows stored in the last 24 hours, as the statement says. A standalone count
// query (a read-then-write ceiling) is still interpreted, with a yield before
// it answers, so a check split from its insert shows its race; it answers the
// count as a string, as pg returns a bigint.
//
// The fake enforces the ceiling itself, in JavaScript. So these tests prove
// the route's logic (one statement, the parameters it sends, rowCount 0 →
// 429), NOT how the INSERT … SELECT … WHERE statement behaves on a real
// PostgreSQL. That was checked once, by hand, against a real database before
// release; no test here proves it.
const DAY_MS = 24 * 60 * 60 * 1000;
const DEVICE_ID = '9f3a0c1e-4b7d-4a2e-8f6c-1d2e3f4a5b6c';
function makeFakeDb({ recentCount = 0 } = {}) {
  const inserted = [];
  const queries = [];
  // Every stored suggestion's device and time; seeded rows belong to DEVICE_ID.
  const storedRows = Array.from({ length: recentCount }, () => ({ device_id: DEVICE_ID, created_at: Date.now() }));
  const countInLastDay = (deviceId) =>
    storedRows.filter((row) => row.device_id === deviceId && row.created_at > Date.now() - DAY_MS).length;
  return {
    inserted,
    queries,
    query: async (text, params) => {
      queries.push({ text, params });
      if (text.includes('INSERT INTO suggestions')) {
        const [deviceId, message, appVersion, build, iosVersion, kind, limit] = params;
        if (text.includes('WHERE') && !(countInLastDay(deviceId) < limit)) return { rows: [], rowCount: 0 };
        inserted.push({ device_id: deviceId, message, app_version: appVersion, build, ios_version: iosVersion, kind });
        storedRows.push({ device_id: deviceId, created_at: Date.now() });
        return { rows: [], rowCount: 1 };
      }
      if (text.includes('SELECT count(*)')) {
        const seen = countInLastDay(params[0]);
        await new Promise(setImmediate);
        return { rows: [{ count: String(seen) }], rowCount: 1 };
      }
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
}

function makeApp(db = makeFakeDb()) {
  const app = express();
  app.use(express.json());
  app.use('/api/v1', createFeedbackRouter({ db }));
  return { app, db };
}

function validBody(overrides = {}) {
  return {
    deviceId: DEVICE_ID,
    message: 'The dashboard cards could show wind direction too.',
    appVersion: '1.0',
    build: '7',
    iosVersion: '17.5',
    kind: 'suggestion',
    ...overrides,
  };
}

const post = (app, body) => supertest(app).post('/api/v1/feedback').send(body);

// --- happy path ---
test('POST stores the suggestion: 204 no body, full row shape, message trimmed', async () => {
  const { app, db } = makeApp();
  const res = await post(app, validBody({ message: '  Add wind direction.  ' }));
  assert.equal(res.status, 204);
  assert.deepStrictEqual(res.body, {});
  assert.deepStrictEqual(db.inserted, [{
    device_id: DEVICE_ID,
    message: 'Add wind direction.',
    app_version: '1.0',
    build: '7',
    ios_version: '17.5',
    kind: 'suggestion',
  }]);
});

// --- kind: suggestion | liked (optional on the wire; absent = suggestion) ---
test('kind "liked" is stored as liked', async () => {
  const { app, db } = makeApp();
  const res = await post(app, validBody({ kind: 'liked' }));
  assert.equal(res.status, 204);
  assert.equal(db.inserted[0].kind, 'liked');
});

test('kind "suggestion" is stored as suggestion', async () => {
  const { app, db } = makeApp();
  const res = await post(app, validBody({ kind: 'suggestion' }));
  assert.equal(res.status, 204);
  assert.equal(db.inserted[0].kind, 'suggestion');
});

test('a missing kind → 400 at path kind, nothing inserted', async () => {
  const { app, db } = makeApp();
  const body = validBody();
  delete body.kind;
  const res = await post(app, body);
  assert.equal(res.status, 400);
  assert.deepStrictEqual(res.body.errors, [
    { path: 'kind', message: 'kind must be one of: suggestion, liked' },
  ]);
  assert.equal(db.inserted.length, 0);
});

test('an unknown, empty or non-string kind → 400 at path kind, nothing inserted', async () => {
  const { app, db } = makeApp();
  for (const bad of ['bug', '', 'Liked', 42, null, ['liked']]) {
    const res = await post(app, validBody({ kind: bad }));
    assert.equal(res.status, 400, `kind=${JSON.stringify(bad)}`);
    assert.deepStrictEqual(res.body.errors, [
      { path: 'kind', message: 'kind must be one of: suggestion, liked' },
    ]);
  }
  assert.equal(db.inserted.length, 0);
});

test('a bad kind is collected atomically with the other field errors', async () => {
  const { app } = makeApp();
  const res = await post(app, { message: '', kind: 'bug' });
  assert.equal(res.status, 400);
  const paths = res.body.errors.map((e) => e.path);
  for (const p of ['deviceId', 'message', 'appVersion', 'build', 'iosVersion', 'kind']) {
    assert.ok(paths.includes(p), `collected ${p}`);
  }
});

// --- validation 400s (uniform { errors[] } envelope, atomic collect) ---
test('each required field missing/empty/non-string → 400 with that field as path', async () => {
  const { app } = makeApp();
  for (const field of ['deviceId', 'message', 'appVersion', 'build', 'iosVersion']) {
    for (const bad of [undefined, '', 42]) {
      const body = validBody();
      if (bad === undefined) delete body[field]; else body[field] = bad;
      const res = await post(app, body);
      assert.equal(res.status, 400, `${field}=${JSON.stringify(bad)}`);
      assert.ok(res.body.errors.some((e) => e.path === field), `${field} path present`);
    }
  }
});

test('whitespace-only message → 400 (a blank suggestion is not a suggestion)', async () => {
  const { app, db } = makeApp();
  const res = await post(app, validBody({ message: '   \n  ' }));
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path === 'message'));
  assert.equal(db.inserted.length, 0);
});

test('over-length message (>1000 chars) and over-length metadata (>64) → 400', async () => {
  const { app } = makeApp();
  let res = await post(app, validBody({ message: 'x'.repeat(1001) }));
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path === 'message' && e.message.includes('1000')));

  res = await post(app, validBody({ build: 'b'.repeat(65) }));
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path === 'build' && e.message.includes('64')));

  // Boundary: exactly at the caps is valid.
  res = await post(app, validBody({ message: 'x'.repeat(1000), build: 'b'.repeat(64) }));
  assert.equal(res.status, 204);
});

test('validation is atomic — every failure collected in one 400', async () => {
  const { app } = makeApp();
  const res = await post(app, { message: '', build: 7 });
  assert.equal(res.status, 400);
  const paths = res.body.errors.map((e) => e.path);
  for (const p of ['deviceId', 'message', 'appVersion', 'build', 'iosVersion']) {
    assert.ok(paths.includes(p), `collected ${p}`);
  }
});

test('validation runs BEFORE any db query — a bad body costs nothing', async () => {
  const { app, db } = makeApp();
  await post(app, { message: '' });
  assert.equal(db.queries.length, 0);
});

// --- per-device daily ceiling ---
test('at the 20/day ceiling → 429 with the uniform envelope, nothing inserted', async () => {
  const { app, db } = makeApp(makeFakeDb({ recentCount: 20 }));
  const res = await post(app, validBody());
  assert.equal(res.status, 429);
  assert.deepStrictEqual(res.body, {
    errors: [{ message: 'Too many suggestions today — try again tomorrow' }],
  });
  assert.equal(db.inserted.length, 0);
});

test('the ceiling is a real sequence: 20 accepted, the 21st rejected', async () => {
  const { app, db } = makeApp();
  for (let i = 0; i < 20; i++) {
    const res = await post(app, validBody({ message: `suggestion ${i}` }));
    assert.equal(res.status, 204, `suggestion ${i} accepted`);
  }
  const res = await post(app, validBody({ message: 'one too many' }));
  assert.equal(res.status, 429);
  assert.equal(db.inserted.length, 20);
});

test('the ceiling is shared across kinds: 10 suggestions + 10 likes, the 21st (either kind) rejected', async () => {
  const { app, db } = makeApp();
  for (let i = 0; i < 20; i++) {
    const kind = i % 2 === 0 ? 'suggestion' : 'liked';
    const res = await post(app, validBody({ message: `note ${i}`, kind }));
    assert.equal(res.status, 204, `note ${i} accepted`);
  }
  const res = await post(app, validBody({ message: 'one too many', kind: 'liked' }));
  assert.equal(res.status, 429);
  assert.equal(db.inserted.length, 20);
});

test('20 parallel inserts at count 19 store exactly one more row', async () => {
  const { app, db } = makeApp(makeFakeDb({ recentCount: 19 }));
  const results = await Promise.all(
    Array.from({ length: 20 }, (_, i) => post(app, validBody({ message: `parallel ${i}` }))),
  );
  assert.equal(db.inserted.length, 1);
  assert.equal(results.filter((r) => r.status === 204).length, 1);
  assert.equal(results.filter((r) => r.status === 429).length, 19);
});

test('the ceiling check and the insert are one statement', async () => {
  const { app, db } = makeApp();
  await post(app, validBody());
  assert.equal(db.queries.length, 1);
});

test('the ceiling is per device: a second device still posts while the first is at 20', async () => {
  const { app, db } = makeApp(makeFakeDb({ recentCount: 20 }));
  const blocked = await post(app, validBody());
  assert.equal(blocked.status, 429);
  const otherDeviceId = '1b2c3d4e-5f60-4a71-8b92-a3b4c5d6e7f8';
  const otherDevice = await post(app, validBody({ deviceId: otherDeviceId }));
  assert.equal(otherDevice.status, 204);
  assert.deepStrictEqual(db.inserted.map((row) => row.device_id), [otherDeviceId]);
  assert.equal(db.queries[1].params[0], otherDeviceId, 'the count is keyed on the posting device');
});

// --- failure mapping ---
test('db failure → 500 with the uniform envelope', async () => {
  const failingDb = { query: async () => { throw new Error('connection refused'); } };
  const { app } = makeApp(failingDb);
  const res = await post(app, validBody());
  assert.equal(res.status, 500);
  assert.deepStrictEqual(res.body, { errors: [{ message: 'Internal server error' }] });
});

test('a NUL character in any feedback string → 400 at that field, nothing stored', async () => {
  const { app, db } = makeApp();
  for (const field of ['message', 'deviceId', 'appVersion', 'build', 'iosVersion']) {
    const res = await post(app, validBody({ [field]: 'ab\u0000c' }));
    assert.equal(res.status, 400, field);
    assert.ok(res.body.errors.some((e) => e.path === field && /NUL/.test(e.message)), field);
  }
  assert.equal(db.inserted.length, 0);
  assert.equal(db.queries.length, 0, 'validation runs before any query');
});
