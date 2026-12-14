// The shared build-11 bodies carry the retired dust reading on the morning
// run (the iOS suite reads those same files, so they stay as they are). The
// server no longer accepts that reading, so a test that wants the rest of the
// body judged takes it through this copy: the same body with `dustAlert`
// removed from every Activity's displayed readings and limits.
function withoutDustReading(requestBody) {
  const copy = structuredClone(requestBody);
  for (const activity of copy.activities) {
    activity.displayMetrics = activity.displayMetrics.filter((metric) => metric !== 'dustAlert');
    delete activity.thresholds.dustAlert;
  }
  return copy;
}

module.exports = { withoutDustReading };
