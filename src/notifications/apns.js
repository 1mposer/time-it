// APNs seam — apns2 is imported nowhere else. Exposes createPushSender (for
// tests), the production sendPush singleton, StaleTokenError (dead token —
// callers blank the row's token, keep the row; ADR-0010 never-erase), and
// buildApnsConfig (pure env → config). The real transport is built lazily on
// first send, so requiring this module never demands APNs env vars.

class StaleTokenError extends Error {
  constructor(message) {
    super(message);
    this.name = 'StaleTokenError';
  }
}

const PRODUCTION_HOST = 'api.push.apple.com';
const SANDBOX_HOST = 'api.sandbox.push.apple.com';

const apnsHost = (env) => (env.NODE_ENV === 'production' ? PRODUCTION_HOST : SANDBOX_HOST);

// Unregistered is stale on either host. BadDeviceToken is stale only on the
// production host: a production token sent to the sandbox host (or the
// reverse) answers BadDeviceToken, so on the sandbox host it is a plain error
// and nothing is blanked.
function isStale(reason, host) {
  if (reason === 'Unregistered') return true;
  return reason === 'BadDeviceToken' && host === PRODUCTION_HOST;
}

// Pure env → apns2 client options. APNS_KEY is .p8 PEM content (literal "\n"
// escapes are normalised); the push topic must equal the installed app's
// bundle identifier — com.timeit.app.dev (the un-suffixed com.timeit.app is
// owned by another Apple account and was never ours).
function buildApnsConfig(env) {
  for (const name of ['APNS_KEY', 'APNS_KEY_ID', 'APNS_TEAM_ID']) {
    if (!env[name]) throw new Error(`${name} environment variable is not set`);
  }
  return {
    team: env.APNS_TEAM_ID,
    keyId: env.APNS_KEY_ID,
    signingKey: env.APNS_KEY.replace(/\\n/g, '\n'),
    defaultTopic: env.APNS_TOPIC || 'com.timeit.app.dev',
    host: apnsHost(env),
  };
}

function createApns2Transport() {
  const { ApnsClient, Notification } = require('apns2');
  const config = buildApnsConfig(process.env);
  const client = new ApnsClient(config);
  return {
    host: config.host,
    send: (apnsToken, { title, body, payload }) =>
      client.send(new Notification(apnsToken, { alert: { title, body }, data: payload })),
  };
}

// APNs status codes that say "not taken, try again later": too many requests,
// internal error, service unavailable. A notification refused with one of
// these was not delivered, so sending it once more cannot duplicate it.
// An error with no APNs answer at all (a timeout) is NOT in this set: that
// send may have been delivered, so repeating it could duplicate the alert.
const RETRYABLE_STATUS_CODES = new Set([429, 500, 503]);
const DEFAULT_RETRY_DELAY_MS = 500;
const waitMilliseconds = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

// `host` defaults to the transport's own host; a transport without one is
// treated as non-production. A send APNs refused with a passing failure is
// retried once after `retryDelayMs`; the second answer (success, stale token
// or error) is the result.
function createPushSender({ transport, host, retryDelayMs = DEFAULT_RETRY_DELAY_MS, sleep = waitMilliseconds } = {}) {
  async function sendOnce(apnsToken, message) {
    try {
      await transport.send(apnsToken, message);
    } catch (err) {
      if (err && isStale(err.reason, host ?? transport.host)) {
        throw new StaleTokenError(`APNs token is stale (${err.reason})`);
      }
      throw err;
    }
  }
  async function sendPush(apnsToken, message) {
    if (!transport) transport = createApns2Transport();
    try {
      await sendOnce(apnsToken, message);
    } catch (firstError) {
      if (!RETRYABLE_STATUS_CODES.has(firstError?.statusCode)) throw firstError;
      await sleep(retryDelayMs);
      await sendOnce(apnsToken, message);
    }
  }
  return { sendPush };
}

// Production singleton — the jobs share one client.
const { sendPush } = createPushSender();

module.exports = { createPushSender, sendPush, StaleTokenError, buildApnsConfig };
