const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const supertest = require('supertest');

const createDevicesRouter = require('../../src/routes/devices');
const { UpstreamError } = require('../../src/weather/UpstreamError');

// The upsert's INSERT column list and VALUES list, read from the statement
// itself, turned into the row it inserts. A value is a $n parameter or now();
// activities arrive as JSON text and are stored parsed, as JSONB comes back.
function rowFromInsert(text, params) {
  const sql = text.replace(/\s+/g, ' ');
  const insertMatch = sql.match(/INSERT INTO devices \(([^)]*)\) VALUES \((.*?)\) ON CONFLICT \(device_id\) DO UPDATE SET /);
  assert.ok(insertMatch, `fake db: unexpected upsert shape: ${sql}`);
  const columns = insertMatch[1].split(',').map((column) => column.trim());
  const values = insertMatch[2].split(',').map((value) => value.trim());
  assert.equal(columns.length, values.length, 'fake db: one value per inserted column');
  const insertedRow = {};
  columns.forEach((column, position) => {
    const value = values[position];
    const parameterMatch = value.match(/^\$(\d+)$/);
    if (parameterMatch) insertedRow[column] = params[Number(parameterMatch[1]) - 1];
    else if (value === 'now()') insertedRow[column] = new Date();
    else assert.fail(`fake db: unknown inserted value form: ${value}`);
  });
  if (typeof insertedRow.activities === 'string') insertedRow.activities = JSON.parse(insertedRow.activities);
  return insertedRow;
}

// Applies each `column = <value>` of the statement's DO UPDATE SET list to
// the existing row. Known value forms: EXCLUDED.<column>, now(), NULL; any
// other form fails the test, so the fake never guesses what the SQL means.
function applyUpsertSetList(text, existingRow, insertedRow) {
  const sql = text.replace(/\s+/g, ' ').trim();
  const setList = sql.slice(sql.indexOf('DO UPDATE SET ') + 'DO UPDATE SET '.length);
  for (const assignment of setList.split(',')) {
    const assignmentMatch = assignment.trim().match(/^(\w+) = (.+)$/);
    assert.ok(assignmentMatch, `fake db: unknown SET assignment: ${assignment}`);
    const [, column, value] = assignmentMatch;
    if (value === `EXCLUDED.${column}`) existingRow[column] = insertedRow[column];
    else if (value === 'now()') existingRow[column] = new Date();
    else if (value === 'NULL') existingRow[column] = null;
    else assert.fail(`fake db: unknown SET value form: ${assignment}`);
  }
}

// Stateful fake db: interprets exactly the queries the router issues, storing
// rows the way the pg driver would return them (activities parsed from JSONB,
// last_digest_date as a JS Date or null). Each query's kind (a name this fake
// gives the branch that answered it) is recorded in queryKinds.
//
// The fake applies each statement's rule itself, in JavaScript (the upsert's
// SET list, the token release, the erase's id match). So these tests prove the
// route's logic and the statements' text and parameters, NOT how those
// statements behave on a real PostgreSQL. That was checked once, by hand,
// against a real database before release; no test here proves it.
function makeFakeDb() {
  const rows = new Map(); // device_id -> row
  // The other two tables the erase route reaches, as arrays of rows.
  const suggestions = [];
  const notificationState = [];
  const queries = [];
  const queryKinds = [];
  const fakeDb = {
    rows,
    suggestions,
    notificationState,
    queries,
    queryKinds,
    failErase: false,
    query: async (text, params) => {
      queries.push({ text, params });
      if (text.trimStart().startsWith('WITH')) {
        queryKinds.push('erase');
        // The erase statement. Assert its exact text and parameter, then
        // apply the condition it expresses — device_id = ANY($1::text[]) —
        // to all three tables the way Postgres would: exact string
        // membership, case-sensitive. A wrong statement cannot pass.
        assert.equal(text.replace(/\s+/g, ' ').trim(), EXPECTED_ERASE_SQL);
        assert.equal(params.length, 1);
        const [deviceIdSpellings] = params;
        assert.ok(Array.isArray(deviceIdSpellings), 'the parameter is a text array');
        assert.equal(new Set(deviceIdSpellings).size, deviceIdSpellings.length, 'no duplicate spellings');
        if (fakeDb.failErase) throw new Error('fake db: connection lost');
        const matches = (row) => deviceIdSpellings.includes(row.device_id);
        // pg reports the main statement's count only: devices rows, not the CTEs'.
        let devicesRowCount = 0;
        for (const [deviceId, row] of [...rows]) {
          if (matches(row)) {
            rows.delete(deviceId);
            devicesRowCount += 1;
          }
        }
        for (const table of [suggestions, notificationState]) {
          for (let i = table.length - 1; i >= 0; i--) if (matches(table[i])) table.splice(i, 1);
        }
        return { rows: [], rowCount: devicesRowCount };
      }
      if (text.includes('INSERT INTO devices')) {
        queryKinds.push('upsert');
        const insertedRow = rowFromInsert(text, params);
        const existing = rows.get(insertedRow.device_id);
        if (!existing) {
          rows.set(insertedRow.device_id, {
            last_digest_date: null, token_last_ok_at: null, ...insertedRow,
          });
        } else {
          // ON CONFLICT: apply the statement's own DO UPDATE SET list to the
          // existing row; every column the list does not name keeps its value.
          applyUpsertSetList(text, existing, insertedRow);
        }
        return { rows: [], rowCount: 1 };
      }
      if (text.startsWith('SELECT')) {
        // The new-row check: does a row with this device_id exist?
        queryKinds.push('newRowCheck');
        // Pins the table and the WHERE only; the selected expression is free.
        assert.match(text, /^SELECT \S+ FROM devices WHERE device_id = \$1$/);
        return { rows: rows.has(params[0]) ? [{ '?column?': 1 }] : [] };
      }
      if (text.startsWith('UPDATE devices SET apns_token = NULL') && text.includes('WHERE apns_token = $1')) {
        // Token uniqueness: blank (never delete — ADR-0010) every OTHER row
        // holding this token.
        queryKinds.push('tokenRelease');
        assert.match(text, /WHERE apns_token = \$1 AND device_id <> \$2$/);
        const [token, deviceId] = params;
        let rowCount = 0;
        for (const row of rows.values()) {
          if (row.apns_token === token && row.device_id !== deviceId) {
            row.apns_token = null;
            row.updated_at = new Date();
            rowCount += 1;
          }
        }
        return { rows: [], rowCount };
      }
      if (text.startsWith('UPDATE devices SET apns_token = NULL')) {
        // Deactivate (ADR-0010): an UPDATE matches zero rows for an unknown
        // device_id — it must never create one.
        queryKinds.push('deactivate');
        const row = rows.get(params[0]);
        if (row) {
          row.apns_token = null;
          row.updated_at = new Date();
        }
        return { rows: [], rowCount: row ? 1 : 0 };
      }
      throw new Error(`fake db: unexpected query: ${text}`);
    },
  };
  return fakeDb;
}

// The erase statement, whitespace-normalised. Written out here (not imported
// from the route) so the test pins the text independently.
const EXPECTED_ERASE_SQL =
  'WITH erased_notification_state AS ( DELETE FROM notification_state WHERE device_id = ANY($1::text[]) ), '
  + 'erased_suggestions AS ( DELETE FROM suggestions WHERE device_id = ANY($1::text[]) ) '
  + 'DELETE FROM devices WHERE device_id = ANY($1::text[])';

const DUBAI_WEATHER = { forecastStart: '2026-08-01T02:00:00Z', timezone: 'Asia/Dubai', hours: [] };
const happyGetWeather = async () => DUBAI_WEATHER;

function makeApp({ getWeather = happyGetWeather, db = makeFakeDb(), ...limits } = {}) {
  const app = express();
  app.set('trust proxy', 1);
  app.use(express.json());
  app.use('/api/v1', createDevicesRouter({ getWeather, db, ...limits }));
  return { app, db };
}

const DEVICE_ID = '9f3a0c1e-4b7d-4a2e-8f6c-1d2e3f4a5b6c';
const ACTIVITIES = [
  { id: 'cycling', label: 'Cycling', displayMetrics: ['temp', 'windSpeed'],
    thresholds: { temp: { min: 15, max: 35, required: true }, windSpeed: { max: 15, required: false } } },
  { id: 'star', label: 'Stargazing', displayMetrics: ['temp', 'cloudCover'],
    thresholds: { cloudCover: { max: 20, required: true } },
    window: { startHour: 22, endHour: 2 } },
];
// Real APNs device tokens are 32 bytes — 64 hex characters (build 11 sends lowercase).
const TOKEN = 'a1b2c3d4'.repeat(8);
const TOKEN_2 = 'ffff0000'.repeat(8);
function validBody(activities = ACTIVITIES) {
  return { apnsToken: TOKEN, home: { lat: 25.1627, lon: 55.2077 }, activities };
}

const put = (app, body, id = DEVICE_ID) => supertest(app).put(`/api/v1/devices/${id}`).send(body);

// --- upsert happy path ---
test('PUT upserts the snapshot: 204, row shape, server-resolved timezone stored', async () => {
  const { app, db } = makeApp();
  const res = await put(app, validBody());
  assert.equal(res.status, 204);
  const row = db.rows.get(DEVICE_ID);
  assert.ok(row, 'row exists');
  assert.equal(row.apns_token, TOKEN);
  // Stored at 2 dp, not the request's 25.1627/55.2077 (ADR-0010 Coarse ruling).
  assert.equal(row.home_lat, 25.16);
  assert.equal(row.home_lon, 55.21);
  assert.equal(row.timezone, 'Asia/Dubai', 'IANA zone resolved server-side at upsert');
  assert.deepStrictEqual(row.activities, ACTIVITIES);
  assert.equal(row.last_digest_date, null);
});

test('an EMPTY activities[] upsert is valid — 204, dormant snapshot (spec §4 divergence)', async () => {
  const { app, db } = makeApp();
  const res = await put(app, validBody([]));
  assert.equal(res.status, 204);
  assert.deepStrictEqual(db.rows.get(DEVICE_ID).activities, []);
});

test('a re-upsert replaces the snapshot (last-write-wins) and PRESERVES last_digest_date', async () => {
  const { app, db } = makeApp();
  await put(app, validBody());
  // Simulate the digest job having marked today between the two upserts.
  db.rows.get(DEVICE_ID).last_digest_date = new Date(2026, 7, 1); // 2026-08-01, driver shape
  const res = await put(app, validBody([ACTIVITIES[0]]));
  assert.equal(res.status, 204);
  const row = db.rows.get(DEVICE_ID);
  assert.deepStrictEqual(row.activities, [ACTIVITIES[0]], 'snapshot replaced wholesale');
  assert.deepStrictEqual(row.last_digest_date, new Date(2026, 7, 1), 'digest marker survives re-upserts');
});

// --- validation 400s (uniform { errors[] } envelope) ---
test('missing/non-hex apnsToken → 400 with path apnsToken', async () => {
  const { app } = makeApp();
  for (const bad of [undefined, '', 'not-hex!', 42]) {
    const body = validBody();
    if (bad === undefined) delete body.apnsToken; else body.apnsToken = bad;
    const res = await put(app, body);
    assert.equal(res.status, 400);
    assert.ok(res.body.errors.some((e) => e.path === 'apnsToken'));
  }
});

test('out-of-range home coords → 400 with home.lat / home.lon paths', async () => {
  const { app } = makeApp();
  const body = validBody();
  for (const home of [{ lat: 999, lon: -999 }, { lat: -91, lon: 181 }, { lat: 91, lon: -181 }]) {
    body.home = home;
    const res = await put(app, body);
    assert.equal(res.status, 400);
    assert.ok(res.body.errors.some((e) => e.path === 'home.lat'), JSON.stringify(home));
    assert.ok(res.body.errors.some((e) => e.path === 'home.lon'), JSON.stringify(home));
  }
});

test('missing home → 400; non-array activities → 400', async () => {
  const { app } = makeApp();
  const noHome = validBody(); delete noHome.home;
  let res = await put(app, noHome);
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path === 'home'));

  const badActivities = validBody(); badActivities.activities = 'nope';
  res = await put(app, badActivities);
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path === 'activities'));
});

test('snapshot activities are validated with the SHARED rating rules (same paths/messages)', async () => {
  const { app, db } = makeApp();
  const res = await put(app, validBody([
    { id: 'bad', label: 'Bad', displayMetrics: ['temp'], thresholds: { temp: { required: true } } }, // bound-less
    { id: 'bad2', label: 'Bad2', displayMetrics: ['darkness'], thresholds: {} },                     // coming-soon
    { id: 'bad', label: 'Dup', displayMetrics: ['temp'], thresholds: {} },                            // duplicate id
  ]));
  assert.equal(res.status, 400);
  const paths = res.body.errors.map((e) => e.path);
  assert.ok(paths.includes('activities[0].thresholds.temp'));
  assert.ok(paths.includes('activities[1].displayMetrics'));
  assert.ok(paths.includes('activities[2].id'));
  assert.ok(res.body.errors.some((e) => e.message === 'a numeric threshold needs at least one of min/max'));
  assert.ok(res.body.errors.some((e) => e.message === 'coming-soon metric not yet available: darkness'));
  assert.equal(db.rows.size, 0, 'atomic: nothing stored on validation failure');
});

test('validation runs BEFORE the weather call — a bad body spends no provider call', async () => {
  let called = false;
  const spy = async () => { called = true; return DUBAI_WEATHER; };
  const { app } = makeApp({ getWeather: spy });
  await put(app, { apnsToken: '', home: {}, activities: 'x' });
  assert.equal(called, false);
});

// --- provider failure ---
test('UpstreamError resolving the timezone → 502 with the uniform envelope; nothing stored', async () => {
  const failing = async () => { throw new UpstreamError('provider down'); };
  const { app, db } = makeApp({ getWeather: failing });
  const res = await put(app, validBody());
  assert.equal(res.status, 502);
  assert.deepStrictEqual(res.body, { errors: [{ message: 'Weather data unavailable' }] });
  assert.equal(db.rows.size, 0);
});

// --- coordinate rounding at write (ADR-0010 granularity ruling) ---
test('PUT rounds home coords to 2 dp at write — for storage AND the timezone lookup; marker preserved', async () => {
  const weatherCalls = [];
  const spy = async (lat, lon) => { weatherCalls.push({ lat, lon }); return DUBAI_WEATHER; };
  const { app, db } = makeApp({ getWeather: spy });
  await put(app, validBody());
  db.rows.get(DEVICE_ID).last_digest_date = new Date(2026, 7, 1); // driver shape

  const body = validBody();
  body.home = { lat: 25.16273, lon: 55.20771 }; // full precision, as the client sends
  const res = await put(app, body);
  assert.equal(res.status, 204);
  const row = db.rows.get(DEVICE_ID);
  assert.equal(row.home_lat, 25.16, 'stored Coarse: 25.16273 → 25.16');
  assert.equal(row.home_lon, 55.21, 'stored Coarse: 55.20771 → 55.21');
  assert.deepStrictEqual(weatherCalls.at(-1), { lat: 25.16, lon: 55.21 },
    'the timezone resolution sees the SAME rounded values the row stores');
  assert.deepStrictEqual(row.last_digest_date, new Date(2026, 7, 1),
    'the rounding change does not disturb marker preservation');
});

// --- DELETE = deactivate (ADR-0010 never-erase rule) ---
test('DELETE blanks the token and KEEPS the row — activities/home/timezone/marker intact; idempotent', async () => {
  const { app, db } = makeApp();
  await put(app, validBody());
  db.rows.get(DEVICE_ID).last_digest_date = new Date(2026, 7, 1);

  let res = await supertest(app).delete(`/api/v1/devices/${DEVICE_ID}`);
  assert.equal(res.status, 204);
  const row = db.rows.get(DEVICE_ID);
  assert.ok(row, 'the row is never erased');
  assert.equal(row.apns_token, null, 'only the push address lifecycles');
  assert.deepStrictEqual(row.activities, ACTIVITIES, 'authored data survives opt-out');
  assert.equal(row.home_lat, 25.16);
  assert.equal(row.home_lon, 55.21);
  assert.equal(row.timezone, 'Asia/Dubai');
  assert.deepStrictEqual(row.last_digest_date, new Date(2026, 7, 1));

  res = await supertest(app).delete(`/api/v1/devices/${DEVICE_ID}`);
  assert.equal(res.status, 204, 'deactivating an already-deactivated row is still 204');
});

test('DELETE for an unknown deviceId is 204 and must NOT create a row', async () => {
  const { app, db } = makeApp();
  const res = await supertest(app).delete(`/api/v1/devices/${DEVICE_ID}`);
  assert.equal(res.status, 204);
  assert.equal(db.rows.size, 0, 'an UPDATE matching zero rows creates nothing');
});

test('a re-opt-in PUT after DELETE restores a token into the SAME row', async () => {
  const { app, db } = makeApp();
  await put(app, validBody());
  db.rows.get(DEVICE_ID).last_digest_date = new Date(2026, 7, 1);
  await supertest(app).delete(`/api/v1/devices/${DEVICE_ID}`);
  assert.equal(db.rows.get(DEVICE_ID).apns_token, null);

  const body = validBody();
  body.apnsToken = TOKEN_2;
  const res = await put(app, body);
  assert.equal(res.status, 204);
  assert.equal(db.rows.size, 1, 'same row — no second row on re-opt-in');
  const row = db.rows.get(DEVICE_ID);
  assert.equal(row.apns_token, TOKEN_2, 'fresh token lands in the kept row');
  assert.deepStrictEqual(row.last_digest_date, new Date(2026, 7, 1),
    'history survives the whole opt-out/re-opt-in round trip');
});

// --- field caps and NUL rejection (devices route only) ---
test('the device id must be a UUID — any letter case (build 11 sends uppercase)', async () => {
  const { app, db } = makeApp();
  const upper = 'E621E1F8-C36C-495A-93FC-0C247A3E6E5F';
  assert.equal((await put(app, validBody(), upper)).status, 204);
  assert.ok(db.rows.has(upper), 'the id is stored exactly as sent');
  for (const bad of ['x'.repeat(5000), 'not-a-uuid', `${DEVICE_ID}0`, DEVICE_ID.replace(/-/g, '')]) {
    const res = await put(app, validBody(), bad);
    assert.equal(res.status, 400, bad.slice(0, 40));
    assert.deepStrictEqual(res.body.errors.map((e) => e.path), ['deviceId']);
  }
});

test('apnsToken must be 64–200 hex characters', async () => {
  const { app } = makeApp();
  for (const bad of ['ab', 'a'.repeat(63), 'a'.repeat(201)]) {
    const body = validBody();
    body.apnsToken = bad;
    const res = await put(app, body);
    assert.equal(res.status, 400, `length ${bad.length}`);
    assert.deepStrictEqual(res.body.errors.map((e) => e.path), ['apnsToken']);
  }
  for (const good of ['a'.repeat(64), 'A1'.repeat(100)]) {
    const body = validBody();
    body.apnsToken = good;
    assert.equal((await put(app, body)).status, 204, `length ${good.length}`);
  }
});

test('activity id is capped at 128 characters and label at 500', async () => {
  const { app, db } = makeApp();
  const long = [{ ...ACTIVITIES[0], id: 'i'.repeat(129), label: 'l'.repeat(501) }];
  const res = await put(app, validBody(long));
  assert.equal(res.status, 400);
  assert.deepStrictEqual(res.body.errors.map((e) => e.path).sort(), ['activities[0].id', 'activities[0].label']);
  assert.equal(db.rows.size, 0);

  const atCap = [{ ...ACTIVITIES[0], id: 'i'.repeat(128), label: 'l'.repeat(500) }];
  assert.equal((await put(app, validBody(atCap))).status, 204);
});

test('a NUL character anywhere in the snapshot → 400 at that field, nothing stored', async () => {
  const { app, db } = makeApp();
  const cases = [
    [{ ...ACTIVITIES[0], label: 'Cyc\u0000ling' }, 'activities[0].label'],
    [{ ...ACTIVITIES[0], id: 'cyc\u0000' }, 'activities[0].id'],
    [{ ...ACTIVITIES[0], displayMetrics: ['temp', 'wind\u0000Speed'] }, 'activities[0].displayMetrics[1]'],
    [{ ...ACTIVITIES[0], extra: { note: 'a\u0000b' } }, 'activities[0].extra.note'],
    [{ ...ACTIVITIES[0], extra: { ['k\u0000']: 1 } }, 'activities[0].extra'],
  ];
  for (const [activity, path] of cases) {
    const res = await put(app, validBody([activity]));
    assert.equal(res.status, 400, path);
    assert.ok(res.body.errors.some((e) => e.path === path && /NUL/.test(e.message)), path);
  }
  assert.equal(db.rows.size, 0);
});

test('a non-UUID device id on DELETE is 204 and touches nothing', async () => {
  const { app, db } = makeApp();
  const res = await supertest(app).delete('/api/v1/devices/not%00a-uuid');
  assert.equal(res.status, 204);
  assert.equal(db.queries.length, 0);
});

// --- token uniqueness (one tokened row per APNs token) ---
const uuid = (n) => `00000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;

test('a second deviceId claiming the same token leaves exactly one tokened row; the other row is kept', async () => {
  const { app, db } = makeApp();
  const other = uuid(1);
  assert.equal((await put(app, validBody(), other)).status, 204);
  assert.equal((await put(app, validBody(), DEVICE_ID)).status, 204);

  const tokened = [...db.rows.values()].filter((r) => r.apns_token === TOKEN);
  assert.deepStrictEqual(tokened.map((r) => r.device_id), [DEVICE_ID]);
  assert.equal(db.rows.size, 2, 'the earlier row is blanked, never deleted (ADR-0010)');
  assert.equal(db.rows.get(other).apns_token, null);
  assert.deepStrictEqual(db.rows.get(other).activities, ACTIVITIES);

  const release = db.queries.filter((q) => q.text.includes('WHERE apns_token = $1'));
  assert.deepStrictEqual(release.at(-1).params, [TOKEN, DEVICE_ID]);
});

test('re-upserting a device with its own token keeps that token', async () => {
  const { app, db } = makeApp();
  await put(app, validBody());
  await put(app, validBody());
  assert.equal(db.rows.get(DEVICE_ID).apns_token, TOKEN);
});

// --- per-IP new-row limit ---
const putFrom = (app, ip, id, body = validBody()) =>
  supertest(app).put(`/api/v1/devices/${id}`).set('X-Forwarded-For', ip).send(body);

test('enforce: the 11th new deviceId from one IP in an hour is refused with 429 before any provider call', async () => {
  let providerCalls = 0;
  const getWeather = async () => { providerCalls += 1; return DUBAI_WEATHER; };
  const { app, db } = makeApp({ getWeather, newRowsPerHour: 10, rateLimitMode: 'enforce', now: () => 0, log: () => {} });
  for (let i = 0; i < 10; i++) {
    assert.equal((await putFrom(app, '203.0.113.7', uuid(i), validBody([]))).status, 204, `row ${i}`);
  }
  const res = await putFrom(app, '203.0.113.7', uuid(10), validBody([]));
  assert.equal(res.status, 429);
  assert.equal(res.body.errors.length, 1);
  assert.equal(typeof res.body.errors[0].message, 'string');
  assert.equal(providerCalls, 10, 'the refused PUT made no provider call');
  assert.equal(db.rows.has(uuid(10)), false);

  assert.equal((await putFrom(app, '203.0.113.7', uuid(3), validBody([]))).status, 204,
    'a re-upsert of an existing row from that IP is not counted');
  assert.equal((await putFrom(app, '198.51.100.9', uuid(11), validBody([]))).status, 204,
    'another IP has its own count');
});

test('enforce: the new-row count resets with the next hour', async () => {
  let clock = 0;
  const { app } = makeApp({ newRowsPerHour: 1, rateLimitMode: 'enforce', now: () => clock, log: () => {} });
  assert.equal((await putFrom(app, '203.0.113.7', uuid(1))).status, 204);
  assert.equal((await putFrom(app, '203.0.113.7', uuid(2))).status, 429);
  clock += 60 * 60 * 1000;
  assert.equal((await putFrom(app, '203.0.113.7', uuid(2))).status, 204);
});

test('a new-row PUT that fails at the provider still used its slot (counted at the check)', async () => {
  let fail = true;
  const getWeather = async () => { if (fail) throw new UpstreamError('down'); return DUBAI_WEATHER; };
  const { app } = makeApp({ getWeather, newRowsPerHour: 1, rateLimitMode: 'enforce', now: () => 0, log: () => {} });
  assert.equal((await putFrom(app, '203.0.113.7', uuid(1))).status, 502);
  fail = false;
  assert.equal((await putFrom(app, '203.0.113.7', uuid(1))).status, 429);
});

test('observe (the default mode): an over-limit new row is accepted and logged', async () => {
  const lines = [];
  const { app, db } = makeApp({ newRowsPerHour: 1, rateLimitMode: 'observe', now: () => 0, log: (l) => lines.push(l) });
  assert.equal((await putFrom(app, '203.0.113.7', uuid(1))).status, 204);
  assert.equal((await putFrom(app, '203.0.113.7', uuid(2))).status, 204);
  assert.ok(db.rows.has(uuid(2)));
  assert.equal(lines.length, 1);
  assert.doesNotMatch(lines[0], /203\.0\.113\.7/, 'never logs an address');
});

// --- PUT order and the timezone lookup ---
test('PUT order: validate → new-row check → cached timezone lookup (stale allowed, client keyed) → token release → upsert', async () => {
  const events = [];
  const db = makeFakeDb();
  const inner = db.query;
  // Each db call is named by the fake branch that answered it.
  db.query = async (text, params) => {
    const result = await inner(text, params);
    events.push(db.queryKinds.at(-1));
    return result;
  };
  const lookups = [];
  const getWeather = async (lat, lon, options) => { events.push('weather'); lookups.push([lat, lon, options]); return DUBAI_WEATHER; };
  const { app } = makeApp({ getWeather, db });
  const res = await putFrom(app, '203.0.113.7', DEVICE_ID);
  assert.equal(res.status, 204);
  assert.deepStrictEqual(events, ['newRowCheck', 'weather', 'tokenRelease', 'upsert']);
  assert.deepStrictEqual(lookups, [[25.16, 55.21, { allowStale: true, clientKey: '203.0.113.7' }]]);
});

test('a deeply nested snapshot is answered (no stack overflow in the NUL scan)', async () => {
  const { app } = makeApp();
  const depth = 20000;
  const nested = `${'['.repeat(depth)}"a\\u0000"${']'.repeat(depth)}`;
  const activity = JSON.stringify({ ...ACTIVITIES[0], extra: 'X' }).replace('"X"', nested);
  const raw = `{"apnsToken":"${TOKEN}","home":{"lat":25.16,"lon":55.21},"activities":[${activity}]}`;
  const res = await supertest(app).put(`/api/v1/devices/${DEVICE_ID}`).set('Content-Type', 'application/json').send(raw);
  assert.equal(res.status, 400);
  assert.ok(res.body.errors.some((e) => e.path.startsWith('activities[0].extra[0]') && /NUL/.test(e.message)));
});

test('token_last_ok_at survives a re-upsert, including one with a changed token', async () => {
  const { app, db } = makeApp();
  await put(app, validBody());
  const proven = new Date('2026-11-01T08:00:00Z');
  db.rows.get(DEVICE_ID).token_last_ok_at = proven;
  const body = validBody();
  body.apnsToken = TOKEN_2;
  assert.equal((await put(app, body)).status, 204);
  assert.deepStrictEqual(db.rows.get(DEVICE_ID).token_last_ok_at, proven);
  assert.equal(db.rows.get(DEVICE_ID).apns_token, TOKEN_2, 'the token itself is replaced');
});

// --- DELETE /devices/:deviceId/data = erase every row for the install ---
const erase = (app, id = DEVICE_ID) => supertest(app).delete(`/api/v1/devices/${id}/data`);
const OTHER_ID = uuid(99);

// Seeds one device row plus a suggestion and a notification_state row for it.
async function seedInstall(app, db, id) {
  assert.equal((await put(app, validBody([]), id)).status, 204);
  db.suggestions.push({ device_id: id, message: 'hello', kind: 'suggestion' });
  db.notificationState.push({ device_id: id, activity_id: 'cycling', bucket_date: '2026-08-01' });
}

test('erase removes the id\'s rows from all three tables and leaves another id\'s rows untouched', async () => {
  const { app, db } = makeApp();
  await seedInstall(app, db, DEVICE_ID);
  // The other install holds a different token, so the token release leaves it alone.
  const otherBody = validBody([]);
  otherBody.apnsToken = TOKEN_2;
  assert.equal((await put(app, otherBody, OTHER_ID)).status, 204);
  db.suggestions.push({ device_id: OTHER_ID, message: 'other', kind: 'liked' });
  db.notificationState.push({ device_id: OTHER_ID, activity_id: 'star', bucket_date: '2026-08-02' });

  const res = await erase(app);
  assert.equal(res.status, 204);
  assert.equal(res.text, '');
  assert.deepStrictEqual([...db.rows.keys()], [OTHER_ID]);
  assert.equal(db.rows.get(OTHER_ID).apns_token, TOKEN_2);
  assert.deepStrictEqual(db.suggestions.map((r) => r.device_id), [OTHER_ID]);
  assert.deepStrictEqual(db.notificationState.map((r) => r.device_id), [OTHER_ID]);
});

test('erase is one statement; its parameter is [as sent, lowercase, UPPERCASE], de-duplicated', async () => {
  const mixed = 'e621E1F8-c36c-495A-93fc-0C247A3E6E5F';
  const lower = mixed.toLowerCase();
  const upper = mixed.toUpperCase();
  const cases = [
    [mixed, [mixed, lower, upper]],
    [upper, [upper, lower]],
    [lower, [lower, upper]],
  ];
  for (const [sent, expectedSpellings] of cases) {
    const { app, db } = makeApp();
    assert.equal((await erase(app, sent)).status, 204);
    assert.equal(db.queries.length, 1, 'one statement — atomic by construction');
    assert.equal(db.queries[0].text.replace(/\s+/g, ' ').trim(), EXPECTED_ERASE_SQL);
    assert.deepStrictEqual(db.queries[0].params, [expectedSpellings], sent);
  }
});

test('erase by the uppercase id removes rows stored lowercase, and a mixed-case id its own exact rows', async () => {
  const { app, db } = makeApp();
  await seedInstall(app, db, DEVICE_ID); // stored lowercase
  assert.equal((await erase(app, DEVICE_ID.toUpperCase())).status, 204);
  assert.equal(db.rows.size, 0);
  assert.equal(db.suggestions.length, 0);
  assert.equal(db.notificationState.length, 0);

  const mixed = 'e621E1F8-c36c-495A-93fc-0C247A3E6E5F';
  await seedInstall(app, db, mixed);
  assert.equal((await erase(app, mixed)).status, 204);
  assert.equal(db.rows.size, 0);
  assert.equal(db.suggestions.length, 0);
});

test('erase leaves a row stored under a different UUID in any letter case', async () => {
  const { app, db } = makeApp();
  const otherUpper = 'AAAAAAAA-C36C-495A-93FC-0C247A3E6E5F';
  await seedInstall(app, db, otherUpper);
  assert.equal((await erase(app, 'E621E1F8-C36C-495A-93FC-0C247A3E6E5F')).status, 204);
  assert.equal((await erase(app, 'e621e1f8-c36c-495a-93fc-0c247a3e6e5f')).status, 204);
  assert.deepStrictEqual([...db.rows.keys()], [otherUpper]);
  assert.equal(db.suggestions.length, 1);
  assert.equal(db.notificationState.length, 1);
});

test('erase by an id differing only in letter case removes the rows the PUT and feedback wrote', async () => {
  const { app, db } = makeApp();
  const upper = 'E621E1F8-C36C-495A-93FC-0C247A3E6E5F'; // build 11 sends uppercase
  await seedInstall(app, db, upper);
  assert.ok(db.rows.has(upper), 'the PUT stored the uppercase id as sent');

  assert.equal((await erase(app, upper.toLowerCase())).status, 204);
  assert.equal(db.rows.size, 0);
  assert.equal(db.suggestions.length, 0);
  assert.equal(db.notificationState.length, 0);
});

test('erase of an unknown id is 204 and changes nothing', async () => {
  const { app, db } = makeApp();
  await seedInstall(app, db, OTHER_ID);
  const res = await erase(app, DEVICE_ID);
  assert.equal(res.status, 204);
  assert.equal(db.rows.size, 1);
  assert.equal(db.suggestions.length, 1);
  assert.equal(db.notificationState.length, 1);
});

test('erase of a non-UUID id is 400 with the uniform envelope and reaches no database', async () => {
  const { app, db } = makeApp();
  for (const bad of ['not-a-uuid', `${DEVICE_ID}0`, DEVICE_ID.replace(/-/g, ''), 'x'.repeat(5000)]) {
    const res = await erase(app, bad);
    assert.equal(res.status, 400, bad.slice(0, 40));
    assert.deepStrictEqual(res.body, { errors: [{ path: 'deviceId', message: 'deviceId must be a UUID' }] });
  }
  assert.equal(db.queries.length, 0);
});

test('a database failure on erase answers 500 and leaves every row', async () => {
  const { app, db } = makeApp();
  await seedInstall(app, db, DEVICE_ID);
  db.failErase = true;
  const res = await erase(app);
  assert.equal(res.status, 500);
  assert.deepStrictEqual(res.body, { errors: [{ message: 'Internal server error' }] });
  assert.ok(db.rows.has(DEVICE_ID));
  assert.equal(db.suggestions.length, 1);
  assert.equal(db.notificationState.length, 1);
});

test('erase never calls the weather function (no 502 path)', async () => {
  let weatherCalls = 0;
  const failing = async () => { weatherCalls += 1; throw new UpstreamError('provider down'); };
  const { app, db } = makeApp({ getWeather: failing });
  db.rows.set(DEVICE_ID, { device_id: DEVICE_ID, apns_token: TOKEN });
  const res = await erase(app);
  assert.equal(res.status, 204);
  assert.equal(weatherCalls, 0);
});

test('the deactivating DELETE is unchanged: same statement, only the token blanked, other tables kept', async () => {
  const { app, db } = makeApp();
  await seedInstall(app, db, DEVICE_ID);
  const before = db.queries.length;
  assert.equal((await supertest(app).delete(`/api/v1/devices/${DEVICE_ID}`)).status, 204);
  assert.deepStrictEqual(db.queries.slice(before), [{
    text: 'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE device_id = $1',
    params: [DEVICE_ID],
  }]);
  assert.ok(db.rows.has(DEVICE_ID));
  assert.equal(db.rows.get(DEVICE_ID).apns_token, null);
  assert.equal(db.suggestions.length, 1);
  assert.equal(db.notificationState.length, 1);
});

test('a PUT after an erase creates a fresh row and counts against the new-row limit', async () => {
  const { app, db } = makeApp({ newRowsPerHour: 1, rateLimitMode: 'enforce', now: () => 0, log: () => {} });
  assert.equal((await putFrom(app, '203.0.113.7', DEVICE_ID)).status, 204);
  db.rows.get(DEVICE_ID).last_digest_date = new Date(2026, 7, 1);
  assert.equal((await erase(app)).status, 204);
  assert.equal((await putFrom(app, '203.0.113.7', DEVICE_ID)).status, 429,
    'the re-created row is a new row, over the limit of 1');
  assert.equal(db.rows.has(DEVICE_ID), false);

  assert.equal((await putFrom(app, '198.51.100.9', DEVICE_ID)).status, 204);
  const row = db.rows.get(DEVICE_ID);
  assert.equal(row.last_digest_date, null, 'a fresh row — no history carried over');
  assert.equal(row.token_last_ok_at, null);
});
