// Clock-label copy shared by both push jobs — the server-side twin of the iOS
// RangeText (ADR-0007 mirror; TimeDeriver.rangeLabel routes through it). A copy
// change here lands there in the same wave — both suites pin the shared table
// in tests/fixtures/clock-labels.json. Known limitation: half-hour zones
// (e.g. +05:30) render these labels :30 off. The push-copy bounds below are
// server-only.

function hourLabel(h) {
  if (h === 0) return '12am';
  if (h === 12) return '12pm';
  return h < 12 ? `${h}am` : `${h - 12}pm`;
}

// "7–10am" when both ends share a meridiem, "10pm–2am" when crossing.
function rangeLabel(startH, endH) {
  const start = hourLabel(startH);
  const end = hourLabel(endH);
  return start.slice(-2) === end.slice(-2) ? `${start.slice(0, -2)}–${end}` : `${start}–${end}`;
}

// Push-copy bounds: an activity label in a push is at most 40 characters
// (code points, so an emoji is never split), ending "…" when cut; a digest
// body is at most 1,500 characters, ending "+ N more" when lines are dropped.
const MAX_PUSH_LABEL_CHARS = 40;
const MAX_DIGEST_BODY_CHARS = 1500;

function pushLabel(label, max = MAX_PUSH_LABEL_CHARS) {
  const chars = Array.from(String(label));
  return chars.length <= max ? chars.join('') : `${chars.slice(0, max - 1).join('')}…`;
}

function boundedBody(lines, max = MAX_DIGEST_BODY_CHARS) {
  const all = lines.join('\n');
  if (all.length <= max) return all;
  for (let kept = lines.length - 1; kept >= 0; kept--) {
    const body = [...lines.slice(0, kept), `+ ${lines.length - kept} more`].join('\n');
    if (body.length <= max) return body;
  }
  return `+ ${lines.length} more`;
}

module.exports = { hourLabel, rangeLabel, pushLabel, boundedBody, MAX_PUSH_LABEL_CHARS, MAX_DIGEST_BODY_CHARS };
