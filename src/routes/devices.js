// Device-snapshot routes for the push path (ADR-0006).
// PUT /api/v1/devices/:deviceId — full-snapshot upsert, last-write-wins. Home
// coords are rounded to 2 dp at write (ADR-0010 coarse-location ruling);
// last_digest_date survives re-upserts. Order: validate → per-IP new-row
// limit (a PUT that would create a row counts; DEVICE_NEW_ROWS_PER_HOUR,
// default 10, refused with 429 only under RATE_LIMIT_MODE=enforce) → timezone
// lookup through the shared cache (stale allowed, keyed on the client) →
// release the token from any other row (blank, never delete) → upsert → 204.
// DELETE /api/v1/devices/:deviceId — deactivate: blanks the APNs token but
// keeps the row (ADR-0010). Idempotent, never creates a row.
// DELETE /api/v1/devices/:deviceId/data — the install's own erase request
// (ADR-0010): deletes every row for that id in notification_state,
// suggestions and devices, in one statement. The id is matched as sent, in
// lowercase and in UPPERCASE. 400 for a non-UUID id, otherwise 204 (unknown id included); never
// calls the weather provider. A later PUT creates a fresh row.
// All return 204 on success. No auth — the deviceId is an unguessable
// client-minted UUID (accepted risk, ADR-0001).

const express = require('express');
const { getCachedWeather } = require('../services/weatherCache');
const defaultDb = require('../db');
const { validateActivities, isFiniteNumber } = require('./validateActivities');
const { sendRouteError, sendValidationError } = require('./errorEnvelope');
const { createRateLimiter, rateLimitMode, readLimit } = require('../middleware/rateLimit');

const HOUR_MS = 60 * 60 * 1000;
const DEFAULT_NEW_ROWS_PER_HOUR = 10;

// The device id is the client-minted install UUID, in either letter case.
const DEVICE_ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const APNS_TOKEN_RE = /^[0-9a-fA-F]{64,200}$/;
// Field caps for stored snapshots (this route only — /rating has none).
const MAX_ACTIVITY_ID_CHARS = 128;
const MAX_LABEL_CHARS = 500;

const isDeviceId = (value) => typeof value === 'string' && DEVICE_ID_RE.test(value);

// Erases one install's rows from all three tables. One statement, so it is
// atomic by construction: the data-modifying CTEs and the main DELETE commit
// or fail together, and the pool's single query needs no transaction helper.
// The PUT and feedback routes store the id exactly as the client sent it
// (builds 11 and 12 send uppercase), so each table is matched by exact
// equality against a short list of spellings — which lets the device_id
// indexes serve the lookup — rather than by lower(device_id).
const ERASE_INSTALL_SQL = `WITH erased_notification_state AS (
  DELETE FROM notification_state WHERE device_id = ANY($1::text[])
), erased_suggestions AS (
  DELETE FROM suggestions WHERE device_id = ANY($1::text[])
)
DELETE FROM devices WHERE device_id = ANY($1::text[])`;

// The spellings an install's rows can be stored under: the id exactly as
// sent, its lowercase form and its UPPERCASE form, without duplicates.
function deviceIdSpellings(deviceId) {
  return [...new Set([deviceId, deviceId.toLowerCase(), deviceId.toUpperCase()])];
}

// Pushes an error for every string (value or object key) under `value` that
// contains a NUL character — Postgres text and JSONB cannot store one. Walks
// with an explicit stack, so nesting depth never touches the call stack.
function collectNulErrors(root, rootPath, errors) {
  const stack = [[root, rootPath]];
  while (stack.length > 0) {
    const [value, path] = stack.pop();
    if (typeof value === 'string') {
      if (value.includes('\u0000')) errors.push({ path, message: `${path} must not contain NUL characters` });
    } else if (Array.isArray(value)) {
      for (let i = value.length - 1; i >= 0; i--) stack.push([value[i], `${path}[${i}]`]);
    } else if (value !== null && typeof value === 'object') {
      const entries = Object.entries(value);
      for (let i = entries.length - 1; i >= 0; i--) {
        const [key, item] = entries[i];
        if (key.includes('\u0000')) {
          errors.push({ path, message: `${path} must not contain NUL characters in its keys` });
        } else {
          stack.push([item, `${path}.${key}`]);
        }
      }
    }
  }
}

function collectFieldCapErrors(activities, errors) {
  activities.forEach((activity, i) => {
    if (activity === null || typeof activity !== 'object') return;
    if (typeof activity.id === 'string' && activity.id.length > MAX_ACTIVITY_ID_CHARS) {
      errors.push({ path: `activities[${i}].id`, message: `id must be at most ${MAX_ACTIVITY_ID_CHARS} characters` });
    }
    if (typeof activity.label === 'string' && activity.label.length > MAX_LABEL_CHARS) {
      errors.push({ path: `activities[${i}].label`, message: `label must be at most ${MAX_LABEL_CHARS} characters` });
    }
  });
}

// Returns { path, message } errors; empty array = valid. Same shared ADR-0005
// rules as the rating body, with one divergence: an empty activities[] is
// valid here (a dormant snapshot). On top of those, this route caps the
// stored fields: deviceId a UUID, apnsToken 64–200 hex, activity id ≤ 128
// and label ≤ 500 characters, and no NUL character in any string.
function validateDeviceUpsert(deviceId, body) {
  const errors = [];

  if (body === null || typeof body !== 'object') {
    return [{ path: '', message: 'request body must be a JSON object' }];
  }

  if (!isDeviceId(deviceId)) {
    errors.push({ path: 'deviceId', message: 'deviceId must be a UUID' });
  }

  if (typeof body.apnsToken !== 'string' || !APNS_TOKEN_RE.test(body.apnsToken)) {
    errors.push({ path: 'apnsToken', message: 'apnsToken is required and must be 64–200 hex characters' });
  }

  const home = body.home;
  if (home === null || typeof home !== 'object') {
    errors.push({ path: 'home', message: 'home is required and must be an object with lat/lon' });
  } else {
    if (!isFiniteNumber(home.lat) || home.lat < -90 || home.lat > 90) {
      errors.push({ path: 'home.lat', message: 'home.lat is required and must be a number in -90..90' });
    }
    if (!isFiniteNumber(home.lon) || home.lon < -180 || home.lon > 180) {
      errors.push({ path: 'home.lon', message: 'home.lon is required and must be a number in -180..180' });
    }
  }

  if (!Array.isArray(body.activities)) {
    errors.push({ path: 'activities', message: 'activities is required and must be an array' });
  } else {
    errors.push(...validateActivities(body.activities));
    collectFieldCapErrors(body.activities, errors);
    collectNulErrors(body.activities, 'activities', errors);
  }

  return errors;
}

function createDevicesRouter({
  getWeather = getCachedWeather,
  db = defaultDb,
  newRowsPerHour = readLimit('DEVICE_NEW_ROWS_PER_HOUR', DEFAULT_NEW_ROWS_PER_HOUR),
  rateLimitMode: mode = rateLimitMode(),
  now = Date.now,
  log = console.log,
} = {}) {
  const router = express.Router();

  // Counts only PUTs that would create a row; answers 429 itself in enforce
  // mode, otherwise logs and lets the PUT through.
  const newRowLimiter = createRateLimiter({
    name: 'device-new-rows-hour', limit: newRowsPerHour, windowMs: HOUR_MS, mode, now, log,
  });
  const admitNewRow = (req, res) => {
    let admitted = false;
    newRowLimiter(req, res, () => { admitted = true; });
    return admitted;
  };

  router.put('/devices/:deviceId', async (req, res) => {
    const { deviceId } = req.params;
    const body = req.body || {};

    const errors = validateDeviceUpsert(deviceId, body);
    if (errors.length > 0) return sendValidationError(res, errors);

    try {
      const existing = await db.query('SELECT 1 FROM devices WHERE device_id = $1', [deviceId]);
      if (existing.rows.length === 0 && !admitNewRow(req, res)) return;

      const homeLat = Math.round(body.home.lat * 100) / 100;
      const homeLon = Math.round(body.home.lon * 100) / 100;

      const { timezone } = await getWeather(homeLat, homeLon, { allowStale: true, clientKey: req.ip });

      // One tokened row per APNs token: any other row holding it is blanked
      // (never deleted — ADR-0010).
      await db.query(
        'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE apns_token = $1 AND device_id <> $2',
        [body.apnsToken, deviceId]
      );

      await db.query(
        `INSERT INTO devices (device_id, apns_token, home_lat, home_lon, timezone, activities, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, now())
         ON CONFLICT (device_id) DO UPDATE SET
           apns_token = EXCLUDED.apns_token,
           home_lat   = EXCLUDED.home_lat,
           home_lon   = EXCLUDED.home_lon,
           timezone   = EXCLUDED.timezone,
           activities = EXCLUDED.activities,
           updated_at = now()`,
        [deviceId, body.apnsToken, homeLat, homeLon, timezone, JSON.stringify(body.activities)]
      );

      res.status(204).end();
    } catch (err) {
      sendRouteError(res, err);
    }
  });

  router.delete('/devices/:deviceId', async (req, res) => {
    // A non-UUID id can match no row: answer the idempotent 204 untouched.
    if (!isDeviceId(req.params.deviceId)) return res.status(204).end();
    try {
      await db.query(
        'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE device_id = $1',
        [req.params.deviceId]
      );
      res.status(204).end();
    } catch (err) {
      sendRouteError(res, err);
    }
  });

  router.delete('/devices/:deviceId/data', async (req, res) => {
    const { deviceId } = req.params;
    if (!isDeviceId(deviceId)) {
      return res.status(400).json({ errors: [{ path: 'deviceId', message: 'deviceId must be a UUID' }] });
    }
    try {
      await db.query(ERASE_INSTALL_SQL, [deviceIdSpellings(deviceId)]);
      res.status(204).end();
    } catch (err) {
      sendRouteError(res, err);
    }
  });

  return router;
}

module.exports = createDevicesRouter;
