// Shared by the job test fakes: answers the two SELECTs a pass issues, after
// checking each statement clause by clause, by evaluating what the real SQL
// expresses against in-memory rows — so a statement missing a clause throws
// instead of quietly getting pre-filtered rows.

const assert = require('node:assert/strict');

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
  if (/^UPDATE devices SET last_digest_date = \$2::date, token_last_ok_at = now\(\) WHERE device_id = \$1$/.test(sql)) {
    const row = rows.find((r) => r.device_id === params[0]);
    if (row) { row.last_digest_date = params[1]; row.token_last_ok_at = new Date(now()); }
    return { rows: [], rowCount: row ? 1 : 0 };
  }
  if (sql.startsWith('UPDATE devices SET token_last_ok_at')) {
    assert.match(sql, /^UPDATE devices SET token_last_ok_at = now\(\) WHERE device_id = \$1 AND apns_token = \$2$/);
    const row = rows.find((r) => r.device_id === params[0] && r.apns_token === params[1]);
    if (row) row.token_last_ok_at = new Date(now());
    return { rows: [], rowCount: row ? 1 : 0 };
  }
  return null;
}

module.exports = { answerDevicesSelect, answerTokenOk };
