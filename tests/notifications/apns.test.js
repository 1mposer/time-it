const test = require('node:test');
const assert = require('node:assert/strict');

const { createPushSender, StaleTokenError, buildApnsConfig } = require('../../src/notifications/apns');
const { apnsResponseError, requestTimeoutError } = require('../jobs/fakeApnsErrors');

// --- seam contract with a stubbed transport ---
test('sendPush passes the token and message through the transport', async () => {
  const sent = [];
  const transport = { send: async (token, message) => { sent.push({ token, message }); } };
  const { sendPush } = createPushSender({ transport });
  const message = { title: 'Daily Report', body: 'Cycling: Perfect 7–10am', payload: { type: 'dailyDigest' } };
  await sendPush('a1b2c3', message);
  assert.deepStrictEqual(sent, [{ token: 'a1b2c3', message }]);
});

const failingWith = (reason) => ({ send: async () => { const e = new Error('gone'); e.reason = reason; throw e; } });

test('APNs Unregistered / BadDeviceToken → typed StaleTokenError (production host)', async () => {
  for (const reason of ['Unregistered', 'BadDeviceToken']) {
    const transport = failingWith(reason);
    const { sendPush } = createPushSender({ transport, host: 'api.push.apple.com' });
    await assert.rejects(() => sendPush('t', { title: 't', body: 'b' }), (err) => {
      assert.ok(err instanceof StaleTokenError);
      assert.equal(err.name, 'StaleTokenError');
      return true;
    });
  }
});

test('on the sandbox host, BadDeviceToken is a plain error (nothing is blanked); Unregistered stays stale', async () => {
  const original = new Error('bad token');
  original.reason = 'BadDeviceToken';
  for (const options of [{ host: 'api.sandbox.push.apple.com' }, {}]) {
    const { sendPush } = createPushSender({ transport: { send: async () => { throw original; } }, ...options });
    await assert.rejects(() => sendPush('t', { title: 't', body: 'b' }), (err) => {
      assert.equal(err, original, 'rethrown as-is');
      assert.equal(err instanceof StaleTokenError, false);
      return true;
    });
  }
  const { sendPush } = createPushSender({ transport: failingWith('Unregistered'), host: 'api.sandbox.push.apple.com' });
  await assert.rejects(() => sendPush('t', { title: 't', body: 'b' }), StaleTokenError);
});

test('the guard reads the host the real transport was built with', async () => {
  const transport = { ...failingWith('BadDeviceToken'), host: 'api.push.apple.com' };
  const { sendPush } = createPushSender({ transport });
  await assert.rejects(() => sendPush('t', { title: 't', body: 'b' }), StaleTokenError);
});

test('any other APNs failure is rethrown as-is, not swallowed into StaleTokenError', async () => {
  const original = new Error('rate limited');
  original.reason = 'TooManyRequests';
  const transport = { send: async () => { throw original; } };
  const { sendPush } = createPushSender({ transport });
  await assert.rejects(() => sendPush('t', { title: 't', body: 'b' }), (err) => err === original);
});

// --- one retry on a passing APNs failure ---
// APNs answers 429 / 500 / 503 when it did NOT take the notification, so a
// second try can never double-deliver. An error with no APNs answer (a timeout)
// may have been delivered, so it is never retried.
const MESSAGE = { title: 'Perfect Cycling window', body: 'Today 7–10am (3h)' };
const refusedBy = (statusCode, reason) => apnsResponseError(statusCode, reason, { token: 'tok', message: MESSAGE });

// A transport that answers each call from the list in order (an Error is thrown, anything else resolves).
function transportAnswering(answers) {
  const calls = [];
  return {
    calls,
    send: async (token, message) => {
      calls.push({ token, message });
      const answer = answers[calls.length - 1];
      if (answer instanceof Error) throw answer;
    },
  };
}

test('a 429, 500 or 503 answer is retried once with the same token and message, and a good second answer succeeds', async () => {
  for (const [statusCode, reason] of [[429, 'TooManyRequests'], [500, 'InternalServerError'], [503, 'ServiceUnavailable']]) {
    const transport = transportAnswering([refusedBy(statusCode, reason), 'ok']);
    const { sendPush } = createPushSender({ transport, sleep: async () => {} });
    await sendPush('tok', MESSAGE);
    assert.equal(transport.calls.length, 2, `status ${statusCode} retried`);
    assert.deepStrictEqual(transport.calls[1], { token: 'tok', message: MESSAGE });
  }
});

test('a failure that persists is retried once only, then the last error is rethrown', async () => {
  const lastError = refusedBy(503, 'ServiceUnavailable');
  const transport = transportAnswering([refusedBy(503, 'ServiceUnavailable'), lastError, 'never reached']);
  const { sendPush } = createPushSender({ transport, sleep: async () => {} });
  await assert.rejects(() => sendPush('tok', MESSAGE), (err) => err === lastError);
  assert.equal(transport.calls.length, 2);
});

test('the retry waits retryDelayMs first, and a first-try success never waits', async () => {
  const events = [];
  const transport = {
    send: async () => {
      events.push('send');
      if (events.filter((event) => event === 'send').length === 1) throw refusedBy(503, 'ServiceUnavailable');
    },
  };
  const { sendPush } = createPushSender({ transport, retryDelayMs: 750, sleep: async (ms) => { events.push(`sleep ${ms}`); } });
  await sendPush('tok', MESSAGE);
  assert.deepStrictEqual(events, ['send', 'sleep 750', 'send']);

  const quietEvents = [];
  const { sendPush: sendOnce } = createPushSender({
    transport: { send: async () => { quietEvents.push('send'); } },
    sleep: async (ms) => { quietEvents.push(`sleep ${ms}`); },
  });
  await sendOnce('tok', MESSAGE);
  assert.deepStrictEqual(quietEvents, ['send']);
});

test('a send with no APNs answer (a timeout) is never retried: it may already have been delivered', async () => {
  const timeout = requestTimeoutError();
  const transport = transportAnswering([timeout, 'ok']);
  const { sendPush } = createPushSender({ transport, sleep: async () => {} });
  await assert.rejects(() => sendPush('tok', MESSAGE), (err) => err === timeout);
  assert.equal(transport.calls.length, 1);
});

test('an answer that is not a passing failure (400 BadTopic, 410 Unregistered) is not retried', async () => {
  const badTopic = refusedBy(400, 'BadTopic');
  const badTopicTransport = transportAnswering([badTopic, 'ok']);
  await assert.rejects(() => createPushSender({ transport: badTopicTransport, sleep: async () => {} }).sendPush('tok', MESSAGE), (err) => err === badTopic);
  assert.equal(badTopicTransport.calls.length, 1);

  const unregisteredTransport = transportAnswering([refusedBy(410, 'Unregistered'), 'ok']);
  await assert.rejects(() => createPushSender({ transport: unregisteredTransport, sleep: async () => {} }).sendPush('tok', MESSAGE), StaleTokenError);
  assert.equal(unregisteredTransport.calls.length, 1);
});

test('a retry that is answered Unregistered becomes a StaleTokenError', async () => {
  const transport = transportAnswering([refusedBy(503, 'ServiceUnavailable'), refusedBy(410, 'Unregistered')]);
  const { sendPush } = createPushSender({ transport, host: 'api.push.apple.com', sleep: async () => {} });
  await assert.rejects(() => sendPush('tok', MESSAGE), StaleTokenError);
  assert.equal(transport.calls.length, 2);
});

// --- config from env ---
test('buildApnsConfig maps env to the apns2 options with the default topic', () => {
  const config = buildApnsConfig({
    APNS_KEY: '-----BEGIN PRIVATE KEY-----\\nabc\\n-----END PRIVATE KEY-----',
    APNS_KEY_ID: 'KEYID12345',
    APNS_TEAM_ID: 'TEAM123456',
  });
  assert.equal(config.team, 'TEAM123456');
  assert.equal(config.keyId, 'KEYID12345');
  assert.equal(config.defaultTopic, 'com.timeit.app.dev');
  assert.equal(config.signingKey, '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----',
    'literal \\n escapes from a pasted env var are normalised to newlines');
});

test('APNS_TOPIC overrides the default topic', () => {
  const config = buildApnsConfig({
    APNS_KEY: 'k',
    APNS_KEY_ID: 'i',
    APNS_TEAM_ID: 't',
    APNS_TOPIC: 'com.example.other',
  });
  assert.equal(config.defaultTopic, 'com.example.other');
});

test('host is sandbox by default and production only when NODE_ENV=production', () => {
  const base = { APNS_KEY: 'k', APNS_KEY_ID: 'i', APNS_TEAM_ID: 't' };
  assert.equal(buildApnsConfig(base).host, 'api.sandbox.push.apple.com');
  assert.equal(buildApnsConfig({ ...base, NODE_ENV: 'development' }).host, 'api.sandbox.push.apple.com');
  assert.equal(buildApnsConfig({ ...base, NODE_ENV: 'production' }).host, 'api.push.apple.com');
});

test('a missing APNs env var throws with the variable named', () => {
  const base = { APNS_KEY: 'k', APNS_KEY_ID: 'i', APNS_TEAM_ID: 't' };
  for (const name of ['APNS_KEY', 'APNS_KEY_ID', 'APNS_TEAM_ID']) {
    const env = { ...base };
    delete env[name];
    assert.throws(() => buildApnsConfig(env), new RegExp(name));
  }
});
