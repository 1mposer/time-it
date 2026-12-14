// Daily digest job (ADR-0006): hourly cron pass that sends each device at most
// one push per local day — during the 6..11 morning catch-up band (a band, not
// a single hour, so a redeploy across 6am can't drop a timezone's digest), and
// only when something qualifies. All local-day/hour math goes through
// src/weather/timeBoundary.js — never hand-rolled Intl calls.
//
// Claim before send: the day's marker is claimed with one conditional UPDATE
// before the push, and only the pass that gets the row back sends. An APNs
// error response puts the previous marker back (the band retries next hour);
// any other send error keeps the claim.
//
// Limits (shared with the detector, see jobs/index.js): only live rows are
// read (a token and at least one Activity), proven tokens first
// (token_last_ok_at), at most JOB_PASS_ROW_LIMIT rows; weather reads draw on
// the tick's cell budget (never-proven rows only); an accepted push sets
// token_last_ok_at; past a majority of stale answers (more than 5 sends) the
// pass stops blanking.
// After APNs accepts a digest, the Perfect dates it named are recorded in
// notification_state (the detector's dedup ledger), so no alert follows for
// them. The pass returns its stats.

const { localDay, localHour, bucketDate, dateOnlyString, weekdayLabel } = require('../weather/timeBoundary');
const { StaleTokenError } = require('../notifications/apns');
const { rangeLabel, pushLabel, boundedBody } = require('./labels');
const { dropRetiredReadings } = require('../weather/metricCatalog');
const { readLimit } = require('../middleware/rateLimit');
const { RECORD_NOTIFICATION_SQL } = require('./notificationState');

const MS_PER_HOUR = 3600 * 1000;
const DIGEST_START_HOUR = 6;
const DIGEST_END_HOUR = 12; // exclusive — past noon, skip
const DEFAULT_PASS_ROW_LIMIT = 2000;
const STALE_BREAKER_MIN_SENDS = 5;

const SELECT_SQL = `SELECT device_id, apns_token, home_lat, home_lon, timezone, activities, last_digest_date, token_last_ok_at
  FROM devices
  WHERE apns_token IS NOT NULL AND CASE WHEN jsonb_typeof(activities) = 'array' THEN jsonb_array_length(activities) ELSE 0 END > 0
  ORDER BY token_last_ok_at DESC NULLS LAST, updated_at DESC
  LIMIT $1`;
const DORMANT_COUNT_SQL = `SELECT count(*) AS dormant FROM devices
  WHERE apns_token IS NOT NULL AND CASE WHEN jsonb_typeof(activities) = 'array' THEN jsonb_array_length(activities) ELSE 0 END = 0`;

// Claims the device's marker for local today ($2, 'YYYY-MM-DD'); returns the
// row only when the marker was unset or earlier, so of two passes racing for
// the same device exactly one gets it back.
const CLAIM_DIGEST_SQL = `UPDATE devices SET last_digest_date = $2::date
  WHERE device_id = $1 AND (last_digest_date IS NULL OR last_digest_date < $2::date)
  RETURNING device_id`;
// Puts back the marker the claim replaced ($3, NULL or 'YYYY-MM-DD'), only
// while the row still holds this pass's claim ($2).
const RESTORE_DIGEST_SQL = `UPDATE devices SET last_digest_date = $3::date
  WHERE device_id = $1 AND last_digest_date = $2::date`;
const TOKEN_OK_SQL = 'UPDATE devices SET token_last_ok_at = now() WHERE device_id = $1 AND apns_token = $2';

// True when APNs answered the send with an error response: a stale token, or
// an error carrying APNs's HTTP status (apns2's ApnsError shape). A timeout or
// network error has no status — whether the push arrived is unknown.
function apnsRefused(err) {
  if (err instanceof StaleTokenError) return true;
  return Boolean(err) && typeof err.statusCode === 'number';
}

// Without a tick budget the pass fetches without a cap.
const UNCAPPED = { claim: () => 'fetch' };
// The weather cache's key: lat/lon at 2 dp.
const cellKey = (lat, lon) =>
  `${(Math.round(lat * 100) / 100).toFixed(2)},${(Math.round(lon * 100) / 100).toFixed(2)}`;

const capitalize = (rating) => rating.charAt(0).toUpperCase() + rating.slice(1);

// Composes the single digest push, or null when nothing qualifies: today
// lines from each Activity's days[0] (endIndex is exclusive — the end label
// reads the boundary hour) plus one days-ahead Perfect line per Activity: its
// first Perfect over buckets 1+ ("Tomorrow: ..." for bucket 1). Nocturnal
// detection reads the snapshot's window — results never echo it. Labels and
// the body are bounded (labels.js).
// Returns { message, namedPerfectDates }: `message` is exactly what is pushed;
// `namedPerfectDates` lists the Perfect dates the lines name ({ activityId,
// bucketDate }) — today's when days[0] is Perfect (a Good today is not
// recorded) plus the one days-ahead date — for the pass to record after APNs
// accepts. It lists what was composed: if boundedBody later cuts lines from a
// very long digest, the cut lines are still recorded.
function composeDigest(results, snapshotActivities, forecastStart, timezone) {
  const windowById = new Map(snapshotActivities.map((a) => [a.id, a.window]));
  const startMs = Date.parse(forecastStart);
  const localHourAt = (index) => localHour(startMs + index * MS_PER_HOUR, timezone);

  const todayLines = [];
  const namedPerfectDates = [];
  for (const result of results) {
    const day0 = result.days[0];
    if (!day0 || day0.rating === null) continue;
    const window = windowById.get(result.activityId);
    const nocturnal = window && window.startHour > window.endHour;
    if (day0.rating === 'perfect') {
      namedPerfectDates.push({ activityId: result.activityId, bucketDate: bucketDate(forecastStart, timezone, 0) });
    }
    const range = rangeLabel(localHourAt(day0.startIndex), localHourAt(day0.endIndex));
    const label = pushLabel(result.label);
    todayLines.push(
      nocturnal
        ? `${label}: ${capitalize(day0.rating)} tonight ${range}`
        : `${label}: ${capitalize(day0.rating)} ${range}`
    );
  }

  const weekLines = [];
  for (const result of results) {
    const hit = result.days.slice(1).find((d) => d.rating === 'perfect');
    if (!hit) continue;
    const hitDate = bucketDate(forecastStart, timezone, hit.dayIndex);
    const dayName = hit.dayIndex === 1 ? 'Tomorrow' : weekdayLabel(hitDate);
    weekLines.push(`${dayName}: Perfect for ${pushLabel(result.label)}`);
    namedPerfectDates.push({ activityId: result.activityId, bucketDate: hitDate });
  }

  const lines = [...todayLines, ...weekLines];
  if (lines.length === 0) return null;
  return {
    message: { title: 'Daily Report', body: boundedBody(lines), payload: { type: 'dailyDigest' } },
    namedPerfectDates,
  };
}

function createDailyDigestJob({
  db, getWeather, evaluateAll, sendPush, now = Date.now,
  rowLimit = readLimit('JOB_PASS_ROW_LIMIT', DEFAULT_PASS_ROW_LIMIT),
}) {
  // `budget` is the tick's cell budget, shared with the detector pass.
  async function runDigestPass({ budget = UNCAPPED } = {}) {
    const startedMs = now();
    const stats = {
      selected: 0, skippedDormant: 0, fetched: 0, cacheHits: 0, provenCells: 0, budgetHit: false, rowLimitHit: false,
      pushed: 0, sends: 0, staleBlanked: 0, failed: 0, recorded: 0, ms: 0,
    };
    let budgetSkipped = 0;

    const dormant = await db.query(DORMANT_COUNT_SQL);
    stats.skippedDormant = Number(dormant.rows[0]?.dormant) || 0;
    const { rows } = await db.query(SELECT_SQL, [rowLimit]);
    stats.selected = rows.length;
    stats.rowLimitHit = rows.length >= rowLimit;

    const seenCells = new Set();
    let sends = 0;
    let stale = 0;
    let breakerOpen = false;

    for (const device of rows) {
      try {
        // Drop retired readings from the stored Activities first; a device
        // left with nothing to evaluate costs no weather read.
        const evaluableActivities = dropRetiredReadings(device.activities);
        if (evaluableActivities.length === 0) continue;

        const nowMs = now();
        const hour = localHour(nowMs, device.timezone);
        if (hour < DIGEST_START_HOUR || hour >= DIGEST_END_HOUR) continue;

        const today = localDay(nowMs, device.timezone);
        const sent = dateOnlyString(device.last_digest_date);
        if (sent !== null && sent >= today) continue;

        // A cell already read in this tick is a cache hit and costs nothing; a
        // proven row (token_last_ok_at set) never draws on the cell budget.
        const cell = cellKey(device.home_lat, device.home_lon);
        const proven = device.token_last_ok_at != null;
        const claim = seenCells.has(cell) ? 'hit' : budget.claim(cell, { proven });
        if (claim === 'refused') {
          stats.budgetHit = true;
          budgetSkipped += 1;
          continue;
        }
        seenCells.add(cell);
        if (claim === 'hit') {
          stats.cacheHits += 1;
        } else {
          stats.fetched += 1;
          if (proven) stats.provenCells += 1;
        }

        const { forecastStart, timezone, hours } = await getWeather(device.home_lat, device.home_lon);
        const results = evaluateAll(hours, evaluableActivities);
        const composed = composeDigest(results, evaluableActivities, forecastStart, timezone);
        if (!composed) continue;
        const { message, namedPerfectDates } = composed;

        // Claim today's marker before sending; no row back means another pass
        // has already claimed it, so this one sends nothing.
        const claimed = await db.query(CLAIM_DIGEST_SQL, [device.device_id, today]);
        if (claimed.rows.length === 0) continue;
        const previousMarker = sent;

        sends += 1;
        try {
          await sendPush(device.apns_token, message);
        } catch (err) {
          // APNs answered and did not accept the push: nothing was delivered,
          // so the previous marker comes back and a later hour in the band
          // retries. Without an answer (timeout, network) the claim stays.
          if (apnsRefused(err)) {
            await db.query(RESTORE_DIGEST_SQL, [device.device_id, today, previousMarker]);
          }
          if (err instanceof StaleTokenError) {
            stale += 1;
            if (!breakerOpen && sends > STALE_BREAKER_MIN_SENDS && stale * 2 > sends) {
              breakerOpen = true;
              console.error(`daily digest: stale-token breaker open — ${stale} of ${sends} sends stale; no more tokens blanked this pass`);
            }
            if (breakerOpen) continue;
            // Never-erase (ADR-0010): blank the dead push address, keep the row.
            await db.query(
              'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE device_id = $1',
              [device.device_id]
            );
            stats.staleBlanked += 1;
            console.warn(`daily digest: device ${String(device.device_id).slice(0, 8)}… token rejected by APNs (stale) — token blanked, row kept`);
            continue;
          }
          // The send error carries the token and the copy: log only the APNs
          // reason and status (or, with no APNs answer, the error's class name
          // and code), and the first 8 characters of the device id.
          stats.failed += 1;
          console.error(`daily digest: device ${String(device.device_id).slice(0, 8)}… push not accepted — `
            + (typeof err?.statusCode === 'number'
              ? `reason ${err.reason ?? 'none'}, status ${err.statusCode}`
              : `no APNs answer, error ${err?.name ?? 'unknown'}, code ${err?.code ?? 'none'}`));
          continue;
        }
        stats.pushed += 1;

        // Record the Perfect dates this digest named, only now that APNs
        // accepted it, so the detector never alerts for them. Bookkeeping: a
        // failed write is logged and costs at most one extra alert later.
        for (const { activityId, bucketDate: namedDate } of namedPerfectDates) {
          try {
            const recordedRow = await db.query(RECORD_NOTIFICATION_SQL, [device.device_id, activityId, namedDate]);
            if (recordedRow.rowCount === 1) stats.recorded += 1;
          } catch (err) {
            console.error(`daily digest: device ${String(device.device_id).slice(0, 8)}… named Perfect date not recorded — error ${err?.name ?? 'unknown'}`);
          }
        }

        // Bookkeeping only: the marker is already claimed.
        await db.query(TOKEN_OK_SQL, [device.device_id, device.apns_token])
          .catch((err) => console.error(`daily digest: device ${device.device_id} token_last_ok_at not recorded`, err));
      } catch (err) {
        stats.failed += 1;
        console.error(`daily digest: device ${device.device_id} failed`, err);
      }
    }

    if (stats.rowLimitHit || stats.budgetHit) {
      stats.budgetHit = true;
      console.error(`job budget reached: daily digest pass — ${stats.selected} rows selected (row limit ${rowLimit}), `
        + `${stats.fetched} cells fetched this pass (${stats.provenCells} for proven rows), ${budgetSkipped} rows skipped by the tick cell budget`
        + (budget.cellLimit === undefined ? '' : ` of ${budget.cellLimit}`));
    }
    stats.sends = sends;
    stats.ms = now() - startedMs;
    return stats;
  }

  return { runDigestPass };
}

module.exports = { createDailyDigestJob, composeDigest };
