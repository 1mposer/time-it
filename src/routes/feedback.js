// Beta feedback route: POST /api/v1/feedback — free text plus build metadata
// into the suggestions table, read with SQL. No auth (accepted risk,
// ADR-0001); abuse is bounded by the length caps and a per-device rolling-24h
// ceiling. No FK to devices — feedback must not require push opt-in. 204 on
// success. `kind` (suggestion | liked) is optional on the wire and defaults
// to 'suggestion': builds 7/8 never send it and must keep working (making it
// required is a ROADMAP deferred row).

const express = require('express');
const defaultDb = require('../db');
const { isNonEmptyString } = require('./validateActivities');
const { errorBody, sendRouteError, sendValidationError } = require('./errorEnvelope');

const MAX_MESSAGE_CHARS = 1000;
const MAX_FIELD_CHARS = 64;
const MAX_PER_DEVICE_PER_DAY = 20;

const META_FIELDS = ['deviceId', 'appVersion', 'build', 'iosVersion'];
const KINDS = ['suggestion', 'liked'];
const DEFAULT_KIND = 'suggestion';

// Returns { path, message } errors; empty array = valid.
function validateFeedback(body) {
  if (body === null || typeof body !== 'object') {
    return [{ path: '', message: 'request body must be a JSON object' }];
  }

  const errors = [];

  if (!isNonEmptyString(body.message) || body.message.trim().length === 0) {
    errors.push({ path: 'message', message: 'message is required and must be a non-empty string' });
  } else if (body.message.length > MAX_MESSAGE_CHARS) {
    errors.push({ path: 'message', message: `message must be at most ${MAX_MESSAGE_CHARS} characters` });
  } else if (body.message.includes('\u0000')) {
    errors.push({ path: 'message', message: 'message must not contain NUL characters' });
  }

  for (const field of META_FIELDS) {
    const value = body[field];
    if (!isNonEmptyString(value)) {
      errors.push({ path: field, message: `${field} is required and must be a non-empty string` });
    } else if (value.length > MAX_FIELD_CHARS) {
      errors.push({ path: field, message: `${field} must be at most ${MAX_FIELD_CHARS} characters` });
    } else if (value.includes('\u0000')) {
      errors.push({ path: field, message: `${field} must not contain NUL characters` });
    }
  }

  if (body.kind !== undefined && !KINDS.includes(body.kind)) {
    errors.push({ path: 'kind', message: `kind must be one of: ${KINDS.join(', ')}` });
  }

  return errors;
}

function createFeedbackRouter({ db = defaultDb } = {}) {
  const router = express.Router();

  router.post('/feedback', async (req, res) => {
    const body = req.body || {};

    const errors = validateFeedback(body);
    if (errors.length > 0) return sendValidationError(res, errors);

    try {
      // The ceiling check rides in the insert itself: the row is written only
      // while the device's rolling-24h count is under the ceiling — one
      // statement, no separate read-then-write round trip.
      const { rowCount } = await db.query(
        `INSERT INTO suggestions (device_id, message, app_version, build, ios_version, kind)
         SELECT $1, $2, $3, $4, $5, $6
         WHERE (SELECT count(*) FROM suggestions
                WHERE device_id = $1 AND created_at > now() - interval '24 hours') < $7`,
        [body.deviceId, body.message.trim(), body.appVersion, body.build, body.iosVersion,
          body.kind ?? DEFAULT_KIND, MAX_PER_DEVICE_PER_DAY]
      );
      if (rowCount === 0) {
        return res.status(429).json(errorBody('Too many suggestions today — try again tomorrow'));
      }

      res.status(204).end();
    } catch (err) {
      sendRouteError(res, err);
    }
  });

  return router;
}

module.exports = createFeedbackRouter;
