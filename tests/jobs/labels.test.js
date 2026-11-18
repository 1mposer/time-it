const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { hourLabel, rangeLabel, pushLabel, boundedBody } = require('../../src/jobs/labels');

// Cross-repo pinned table (ADR-0007): the same fixture pins the iOS RangeText
// mirror (RangeTextTests reads it via #filePath). A copy change edits the
// fixture once and both suites must follow.
const table = JSON.parse(fs.readFileSync(path.join(__dirname, '../fixtures/clock-labels.json'), 'utf8'));

test('hourLabel matches the shared clock-label table', () => {
  for (const [hour, label] of Object.entries(table.hourLabels)) {
    assert.equal(hourLabel(Number(hour)), label);
  }
});

test('rangeLabel matches the shared clock-label table', () => {
  for (const { startHour, endHour, label } of table.rangeLabels) {
    assert.equal(rangeLabel(startHour, endHour), label);
  }
});

// --- push-copy bounds ---
test('pushLabel keeps labels up to 40 characters and truncates longer ones with "…"', () => {
  assert.equal(pushLabel('Cycling'), 'Cycling');
  assert.equal(pushLabel('x'.repeat(40)), 'x'.repeat(40));
  assert.equal(pushLabel('x'.repeat(41)), `${'x'.repeat(39)}…`);
  assert.equal(Array.from(pushLabel('x'.repeat(300))).length, 40);
});

test('pushLabel counts characters by code point, never splitting an emoji', () => {
  assert.equal(pushLabel('🏃'.repeat(50)), `${'🏃'.repeat(39)}…`);
});

test('boundedBody joins lines, and past the limit ends with "+ N more" inside it', () => {
  assert.equal(boundedBody(['a', 'b'], 10), 'a\nb');
  const lines = ['1234', '5678', 'abcd', 'efgh'];
  assert.equal(boundedBody(lines, 19), '1234\n5678\nabcd\nefgh');
  assert.equal(boundedBody(lines, 18), '1234\n5678\n+ 2 more');
  assert.equal(boundedBody(lines, 16), '1234\n+ 3 more');
});
