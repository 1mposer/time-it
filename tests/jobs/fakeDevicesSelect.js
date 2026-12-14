// Shared by the job test fakes: answers the two SELECTs a pass issues (and the
// accepted-send and digest-marker UPDATEs, further down), after
// checking each statement clause by clause, by evaluating what the real SQL
// expresses against in-memory rows — so a statement missing a clause throws
// instead of quietly getting pre-filtered rows.
//
// The evaluation is this file's own JavaScript, including the digest's claim
// and restore. So the job tests prove the statements' text, parameters and the
// job logic around them, NOT how those statements behave on a real PostgreSQL
// (two sessions racing for one claim above all). That was checked once, by
// hand, against a real database before release; no test here proves it.

const assert = require('node:assert/strict');
const { dateOnlyString } = require('../../src/weather/timeBoundary');

const squash = (text) => text.replace(/\s+/g, ' ').trim();

// jsonb_array_length raises on a non-array, and WHERE evaluation order is not
// guaranteed, so the length is only taken inside a CASE on jsonb_typeof.
const ACTIVITY_COUNT = String.raw`CASE WHEN jsonb_typeof\(activities\) = 'array' THEN jsonb_array_length\(activities\) ELSE 0 END`;
const ROW_SELECT_CLAUSES = [
  /^SELECT ([a-z_, ]+) FROM devices WHERE /,
  new RegExp(`WHERE apns_token IS NOT NULL AND ${ACTIVITY_COUNT} > 0 `),
  / ORDER BY token_last_ok_at DESC NULLS LAST, updated_at DESC LIMIT \$1$/,
];
const DORMANT_COUNT = new RegExp(
  `^SELECT count\\(\\*\\) AS dormant FROM devices WHERE apns_token IS NOT NULL AND ${ACTIVITY_COUNT} = 0$`
);

// What the guarded expression evaluates to for a row.
const activityCount = (row) => (Array.isArray(row.activities) ? row.activities.length : 0);

const time = (value) => (value == null ? null : new Date(value).getTime());

// Returns the pg-shaped result for a pass SELECT, or null when `text` is not one.
function answerDevicesSelect(rows, text, params = []) {
  const sql = squash(text);
  if (!sql.startsWith('SELECT')) return null;
  const tokened = rows.filter((r) => r.apns_token != null);
  if (sql.startsWith('SELECT count(*)')) {
    assert.match(sql, DORMANT_COUNT);
    // pg returns a bigint count as a string.
    return { rows: [{ dormant: String(tokened.filter((r) => activityCount(r) === 0).length) }] };
  }
  for (const clause of ROW_SELECT_CLAUSES) assert.match(sql, clause);
  const [limit] = params;
  assert.ok(Number.isInteger(limit) && limit > 0, `LIMIT parameter must be a positive integer, got ${limit}`);
  const live = tokened.filter((r) => activityCount(r) > 0);
  // ORDER BY token_last_ok_at DESC NULLS LAST, updated_at DESC (Array sort is
  // stable, so equal keys keep their insertion order).
  const ordered = [...live].sort((a, b) => {
    const ta = time(a.token_last_ok_at);
    const tb = time(b.token_last_ok_at);
    if (ta !== tb) {
      if (ta === null) return 1;
      if (tb === null) return -1;
      return tb - ta;
    }
    return (time(b.updated_at) ?? 0) - (time(a.updated_at) ?? 0);
  });
  // Only the selected columns come back, as pg returns them.
  const columns = sql.match(ROW_SELECT_CLAUSES[0])[1].split(',').map((c) => c.trim());
  return { rows: ordered.slice(0, limit).map((r) => Object.fromEntries(columns.map((c) => [c, r[c] ?? null]))) };
}

// The accepted-send bookkeeping each job issues; returns a result or null.
function answerTokenOk(rows, text, params, now) {
  const sql = squash(text);
  if (sql.startsWith('UPDATE devices SET token_last_ok_at')) {
    assert.match(sql, /^UPDATE devices SET token_last_ok_at = now\(\) WHERE device_id = \$1 AND apns_token = \$2$/);
    const row = rows.find((r) => r.device_id === params[0] && r.apns_token === params[1]);
    if (row) row.token_last_ok_at = new Date(now());
    return { rows: [], rowCount: row ? 1 : 0 };
  }
  return null;
}

// The digest's marker statements: the claim made before a send and the
// restore after APNs refused one. Each is matched exactly, its parameters are
// type-checked, and its WHERE clause is evaluated against the row — so the
// claim only succeeds where the real statement would update a row. A marker
// is stored as the pg driver returns a DATE: a JS Date at local midnight.
const DIGEST_CLAIM = /^UPDATE devices SET last_digest_date = \$2::date WHERE device_id = \$1 AND \(last_digest_date IS NULL OR last_digest_date < \$2::date\) RETURNING device_id$/;
const DIGEST_RESTORE = /^UPDATE devices SET last_digest_date = \$3::date WHERE device_id = \$1 AND last_digest_date = \$2::date$/;
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;

function pgDate(dateString) {
  const [year, month, day] = dateString.split('-').map(Number);
  return new Date(year, month - 1, day);
}

// Returns a result for a digest marker statement, or null when `text` is not one.
function answerDigestMarker(rows, text, params) {
  const sql = squash(text);
  if (!sql.startsWith('UPDATE devices SET last_digest_date')) return null;
  if (DIGEST_CLAIM.test(sql)) {
    assert.equal(params.length, 2);
    const [deviceId, today] = params;
    assert.equal(typeof deviceId, 'string');
    assert.match(today, DATE_ONLY);
    const row = rows.find((r) => r.device_id === deviceId);
    const marker = row ? dateOnlyString(row.last_digest_date) : null;
    const claimable = row && (marker === null || marker < today);
    if (!claimable) return { rows: [], rowCount: 0 };
    row.last_digest_date = pgDate(today);
    return { rows: [{ device_id: deviceId }], rowCount: 1 };
  }
  assert.match(sql, DIGEST_RESTORE);
  assert.equal(params.length, 3);
  const [deviceId, claimedDate, previousDate] = params;
  assert.equal(typeof deviceId, 'string');
  assert.match(claimedDate, DATE_ONLY);
  assert.ok(previousDate === null || DATE_ONLY.test(previousDate),
    `the previous marker must be null or a date string, got ${previousDate}`);
  const row = rows.find((r) => r.device_id === deviceId);
  // Only the pass's own claim is undone.
  if (!row || dateOnlyString(row.last_digest_date) !== claimedDate) return { rows: [], rowCount: 0 };
  row.last_digest_date = previousDate === null ? null : pgDate(previousDate);
  return { rows: [], rowCount: 1 };
}

// The one notification_state INSERT both jobs run. The text is pinned here
// character for character — it is the only form already running on the live
// database — and independently of the source constant, so a drifted statement
// fails. `state` is a Set of 'device|activity|date' keys; rowCount is 1 only
// for a newly inserted row (ON CONFLICT DO NOTHING). Returns null when `text`
// is not this statement.
const NOTIFICATION_INSERT_TEXT =
  'INSERT INTO notification_state (device_id, activity_id, bucket_date) VALUES ($1, $2, $3::date) ON CONFLICT DO NOTHING';

function answerNotificationInsert(state, text, params) {
  if (!text.startsWith('INSERT INTO notification_state')) return null;
  assert.equal(text, NOTIFICATION_INSERT_TEXT);
  assert.equal(params.length, 3);
  // The pg driver sends a JS string as text; the statement casts it to DATE.
  if (typeof params[2] !== 'string' || !DATE_ONLY.test(params[2])) {
    throw new Error(`fake db: bucket date must be a 'YYYY-MM-DD' string, got ${String(params[2])}`);
  }
  const key = params.join('|');
  if (state.has(key)) return { rowCount: 0, rows: [] };
  state.add(key);
  return { rowCount: 1, rows: [] };
}

// The stale-token deactivation both jobs run (ADR-0010: blank the push address,
// keep the row). The text is pinned — including its WHERE — because this fake
// blanks only the row named in the parameter: a statement that lost its WHERE
// would blank every device on a real database and still pass here.
const BLANK_TOKEN_TEXT = 'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE device_id = $1';

// Returns a result for the deactivation, or null when `text` is not one.
function answerTokenBlank(rows, text, params) {
  const sql = squash(text);
  if (!sql.startsWith('UPDATE devices SET apns_token')) return null;
  assert.equal(sql, BLANK_TOKEN_TEXT);
  assert.equal(params.length, 1);
  const row = rows.find((r) => r.device_id === params[0]);
  if (row) row.apns_token = null;
  return { rows: [], rowCount: row ? 1 : 0 };
}

// The detector's end-of-pass prune. The cut-off the fake applies (today − 2
// days, strictly earlier) is this file's own arithmetic, so the text is pinned:
// a changed retention or comparison in the statement must fail here.
const PRUNE_NOTIFICATION_TEXT = 'DELETE FROM notification_state WHERE bucket_date < $1::date - 2';

// `state` is the Set of 'device|activity|date' keys. Returns null when `text`
// is not the prune.
function answerNotificationPrune(state, text, params) {
  if (!text.startsWith('DELETE FROM notification_state')) return null;
  assert.equal(squash(text), PRUNE_NOTIFICATION_TEXT);
  assert.equal(params.length, 1);
  assert.match(params[0], DATE_ONLY);
  const cutoff = new Date(Date.parse(`${params[0]}T00:00:00Z`) - 2 * 86400000).toISOString().slice(0, 10);
  let rowCount = 0;
  for (const key of [...state]) {
    if (key.split('|')[2] < cutoff) {
      state.delete(key);
      rowCount += 1;
    }
  }
  return { rows: [], rowCount };
}

module.exports = {
  answerDevicesSelect, answerTokenOk, answerDigestMarker, answerNotificationInsert, answerTokenBlank, answerNotificationPrune,
  NOTIFICATION_INSERT_TEXT,
};
