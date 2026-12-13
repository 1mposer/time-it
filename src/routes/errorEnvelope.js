// Uniform error envelope (ADR-0005 §6) shared by every router: every error
// response is { errors: [{ path?, message }] } so clients parse one shape
// across codes.

const { UpstreamError } = require('../weather/UpstreamError');

function errorBody(message, path) {
  const err = path === undefined ? { message } : { path, message };
  return { errors: [err] };
}

// Shared catch mapping: provider failure → 502 (transient), anything else →
// 500 (server defect).
function sendRouteError(res, err) {
  if (err instanceof UpstreamError) {
    return res.status(502).json(errorBody('Weather data unavailable'));
  }
  console.error(err);
  return res.status(500).json(errorBody('Internal server error'));
}

// A validation 400 lists at most this many errors; validation itself still
// collects every failure and rejects the whole request (ADR-0005 §6) — only
// the response is cut, so a body with hundreds of faults cannot produce an
// equally large reply.
const MAX_VALIDATION_ERRORS_IN_RESPONSE = 20;

// Shared validation-400 sender for the rating, devices and feedback routes.
// Past the cap, one final path-less element reports how many were left out.
function sendValidationError(res, validationErrors) {
  const shownErrors = validationErrors.slice(0, MAX_VALIDATION_ERRORS_IN_RESPONSE);
  const notShownCount = validationErrors.length - shownErrors.length;
  if (notShownCount > 0) {
    shownErrors.push({ message: `${notShownCount} more errors not shown` });
  }
  return res.status(400).json({ errors: shownErrors });
}

module.exports = { errorBody, sendRouteError, sendValidationError, MAX_VALIDATION_ERRORS_IN_RESPONSE };
