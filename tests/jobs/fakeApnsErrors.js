// Send errors for the job tests, in the shapes the APNs seam passes through,
// plus a console capture that renders arguments the way Node prints them.

const util = require('node:util');

// Shaped like apns2's ApnsError: APNs answered with a status code and a
// reason, and the error also carries the notification it refused — the device
// token and the alert text.
function apnsResponseError(statusCode, reason, { token, message }) {
  const err = new Error(`APNS Error: ${statusCode} - ${reason}`);
  err.statusCode = statusCode;
  err.response = { reason, timestamp: 0 };
  Object.defineProperty(err, 'reason', { get() { return this.response.reason; } });
  err.notification = { deviceToken: token, options: { alert: { title: message.title, body: message.body } } };
  return err;
}

// A send that never got an answer from APNs: no status code, no reason —
// shaped like undici's timeout error (own class name and a `code`).
class HeadersTimeoutError extends Error {
  constructor() {
    super('Headers Timeout Error');
    this.name = 'HeadersTimeoutError';
    this.code = 'UND_ERR_HEADERS_TIMEOUT';
  }
}
function requestTimeoutError() {
  return new HeadersTimeoutError();
}

// Runs fn with console.error/warn/log captured. util.format prints an Error
// argument with its own properties, as the real console does — so a token
// carried on the error shows up in the captured line.
async function withConsoleCaptured(fn) {
  const lines = [];
  const original = { error: console.error, warn: console.warn, log: console.log };
  for (const level of ['error', 'warn', 'log']) console[level] = (...args) => lines.push(util.format(...args));
  try {
    return { result: await fn(), lines };
  } finally {
    Object.assign(console, original);
  }
}

module.exports = { apnsResponseError, requestTimeoutError, withConsoleCaptured };
