// Source of truth (ADR-0005) for which weather metrics exist and which carry
// live data versus a coming-soon placeholder. Validation hard-rejects
// coming-soon metrics: a threshold on placeholder data would pass trivially
// (a silent false Perfect).

// Real adapter data.
const LIVE_METRICS = new Set([
  'temp',
  'humidity',
  'windSpeed',
  'rainFall',
  'cloudCover',
  'visibility',
  'uV',
  'moon',
]);

// parse.js placeholders (0/false) pending real data sources.
const COMING_SOON_METRICS = new Set([
  'darkness',
  'douglasScale',
  'swellHeight',
  'swellLength',
  'tide',
  'seaWarning',
]);

// What shape each known metric carries on the wire, so validation can reject a
// threshold whose kind cannot judge it: a numeric min/max against a label or a
// flag passes trivially (JS coerces `[] > 8` to false — a silent false Perfect).
//   numeric → { min?, max? }   flag → { type: 'flag', forbidTrue }   label → display-only
const METRIC_KINDS = Object.freeze({
  temp: 'numeric',
  humidity: 'numeric',
  windSpeed: 'numeric',
  rainFall: 'numeric',
  cloudCover: 'numeric',
  visibility: 'numeric',
  uV: 'numeric',
  moon: 'label',
  darkness: 'numeric',
  douglasScale: 'numeric',
  swellHeight: 'numeric',
  swellLength: 'numeric',
  tide: 'numeric',
  seaWarning: 'flag',
});

// Readings the product retired. An older app build may still have one stored
// in a device snapshot; the server no longer accepts it in a request and no
// hour carries it any more (see dropRetiredReadings).
const RETIRED_METRICS = new Set(['dustAlert']);

// Known = live or coming-soon; anything else is rejected.
function isKnown(metric) {
  return LIVE_METRICS.has(metric) || COMING_SOON_METRICS.has(metric);
}

// Available = backed by real data now; only these are evaluable.
function isAvailable(metric) {
  return LIVE_METRICS.has(metric);
}

// 'numeric' | 'flag' | 'label' for a known metric; undefined otherwise.
function kindOf(metric) {
  return METRIC_KINDS[metric];
}

// The Activities a push job may evaluate from a stored snapshot. The jobs do
// not re-validate stored snapshots, and a limit on a reading no hour carries
// would fail every hour (never Perfect, or no line at all). Mirrors the app's
// own launch-time step: each retired reading is removed from the Activity's
// shown readings and limits, and an Activity left with no limits or no shown
// readings is dropped from the result — an empty limit map would rate every
// hour Perfect. An Activity that never had a retired reading is left as is,
// and when none had one the very same array comes back. The stored row is not
// rewritten.
function dropRetiredReadings(activities) {
  const hasRetiredReading = (activity) =>
    activity.displayMetrics.some((metric) => RETIRED_METRICS.has(metric))
    || Object.keys(activity.thresholds).some((metric) => RETIRED_METRICS.has(metric));
  if (!activities.some(hasRetiredReading)) return activities;

  const evaluable = [];
  for (const activity of activities) {
    if (!hasRetiredReading(activity)) {
      evaluable.push(activity);
      continue;
    }
    const displayMetrics = activity.displayMetrics.filter((metric) => !RETIRED_METRICS.has(metric));
    const thresholds = Object.fromEntries(
      Object.entries(activity.thresholds).filter(([metric]) => !RETIRED_METRICS.has(metric)),
    );
    if (displayMetrics.length === 0 || Object.keys(thresholds).length === 0) continue;
    evaluable.push({ ...activity, displayMetrics, thresholds });
  }
  return evaluable;
}

module.exports = { RETIRED_METRICS, dropRetiredReadings, LIVE_METRICS, COMING_SOON_METRICS, METRIC_KINDS, isKnown, isAvailable, kindOf };
