// Tests for railway.json, the hosting platform's config-as-code file: it must
// parse, every watch pattern must point at something that exists in the repo
// (a typo would silently stop server changes from deploying), the start
// command must run the same entry point as `npm start`, and the health-check
// path must be a route the real app answers with 200.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const supertest = require('supertest');

const repositoryRoot = path.resolve(__dirname, '..', '..');
const railwayConfigPath = path.join(repositoryRoot, 'railway.json');

function readRailwayConfig() {
  return JSON.parse(fs.readFileSync(railwayConfigPath, 'utf8'));
}

function readPackageJson() {
  return JSON.parse(fs.readFileSync(path.join(repositoryRoot, 'package.json'), 'utf8'));
}

test('railway.json is valid JSON with build and deploy sections', () => {
  const railwayConfig = readRailwayConfig();
  assert.equal(typeof railwayConfig.build, 'object');
  assert.equal(typeof railwayConfig.deploy, 'object');
});

test('every watch pattern names a path that exists in the repo', () => {
  const watchPatterns = readRailwayConfig().build.watchPatterns;
  assert.ok(Array.isArray(watchPatterns) && watchPatterns.length > 0, 'watch patterns are set');

  for (const watchPattern of watchPatterns) {
    // Patterns are gitignore-style. Strip a trailing "/**" (a whole directory)
    // and a leading "/" (anchored at the repo root) to get the concrete path.
    const concretePath = watchPattern.replace(/\/\*\*$/, '').replace(/^\//, '');
    assert.ok(!concretePath.includes('*'), `pattern ${watchPattern} has a wildcard this test cannot check`);
    assert.ok(
      fs.existsSync(path.join(repositoryRoot, concretePath)),
      `watch pattern ${watchPattern} points at ${concretePath}, which does not exist`,
    );
  }
});

// Exact pins: a key added here changes how the platform runs the server. In
// particular no replica count lives in this file — the server must run as a
// single replica (the in-process push jobs would send every push twice on
// two), and that stays a dashboard setting.
test('railway.json carries exactly the reviewed keys, and no replica count', () => {
  const railwayConfig = readRailwayConfig();
  assert.deepStrictEqual(Object.keys(railwayConfig).sort(), ['$schema', 'build', 'deploy']);
  assert.deepStrictEqual(Object.keys(railwayConfig.build).sort(), ['builder', 'watchPatterns']);
  assert.deepStrictEqual(Object.keys(railwayConfig.deploy).sort(), [
    'healthcheckPath', 'healthcheckTimeout', 'restartPolicyMaxRetries', 'restartPolicyType', 'startCommand',
  ]);
  assert.equal('numReplicas' in railwayConfig.deploy, false);
});

test('the watch patterns are exactly the server sources and its config', () => {
  // Dropping one (src/** above all) would stop those changes from deploying.
  assert.deepStrictEqual(readRailwayConfig().build.watchPatterns,
    ['src/**', 'app.js', 'package.json', 'package-lock.json', 'railway.json']);
});

test('package.json pins the Node major the server is built and tested on', () => {
  assert.equal(readPackageJson().engines.node, '22.x');
});

test('the start command runs the same entry point as the npm start script', () => {
  const startCommand = readRailwayConfig().deploy.startCommand;
  const packageJson = readPackageJson();
  assert.equal(startCommand, packageJson.scripts.start);
  assert.equal(startCommand, `node ${packageJson.main}`);
  assert.ok(fs.existsSync(path.join(repositoryRoot, packageJson.main)));
});

test('the health-check path is a route the app answers with 200', async () => {
  const healthcheckPath = readRailwayConfig().deploy.healthcheckPath;
  const app = require('../../src/server');
  const healthResponse = await supertest(app).get(healthcheckPath);
  assert.equal(healthResponse.status, 200);
});
