// Hourly push job (ADR-0006): alerts once when a new Perfect window appears in
// a device's next ~48h. Dedup: one alert per (device, activity, bucket date) —
// keyed on the bucket's calendar date via timeBoundary.bucketDate, never on
// window indices (they re-base with every fresh forecastStart) and never on
// hours[startIndex].localDay (a nocturnal morning-tail carries the MORNING's
// date). The dedup row is inserted before the push so a crash misses an
// alert, never duplicates one.
//
// Limits (shared with the digest, see jobs/index.js): only live rows are
// read (a token and at least one Activity), proven tokens first
// (token_last_ok_at), at most JOB_PASS_ROW_LIMIT rows; weather reads draw on
// the tick's cell budget (never-proven rows only); an accepted push sets
// token_last_ok_at; past a majority of stale answers (more than 5 sends) the
// pass stops blanking.
// When today and tomorrow are both new Perfect days for one Activity in a pass,
// they go out as one combined message (each day still has its own dedup row).
// An alert is only for news: the digest records the Perfect dates it named in
// notification_state (dailyDigest.js), so an already-named day never alerts.
// No alert is sent in the device's quiet hours (22:00–07:00 in its stored
// zone); a quiet device is skipped before any budget claim, weather read or
// insert, and nothing is queued for later.
// The pass returns its stats.

const { localHour, bucketDate } = require('../weather/timeBoundary');
const { StaleTokenError } = require('../notifications/apns');
const { hourLabel, rangeLabel, pushLabel } = require('./labels');
const { dropRetiredReadings } = require('../weather/metricCatalog');
const { readLimit } = require('../middleware/rateLimit');
const { RECORD_NOTIFICATION_SQL } = require('./notificationState');

const MS_PER_HOUR = 3600 * 1000;
const HORIZON_BUCKETS = 2; // alert on buckets 0–1 only
const RETENTION_DAYS = 2; // prune dedup rows older than today − 2
const QUIET_START_HOUR = 22; // no alert from 22:00 local ...
const QUIET_END_HOUR = 7; // ... until 07:00 local (a held alert is not queued)
const DEFAULT_PASS_ROW_LIMIT = 2000;
const STALE_BREAKER_MIN_SENDS = 5;
const COMBINED_BODY_SEPARATOR = ' · '; // joins today's and tomorrow's half of a combined alert

const SELECT_SQL = `SELECT device_id, apns_token, home_lat, home_lon, timezone, activities, token_last_ok_at
  FROM devices
  WHERE apns_token IS NOT NULL AND CASE WHEN jsonb_typeof(activities) = 'array' THEN jsonb_array_length(activities) ELSE 0 END > 0
  ORDER BY token_last_ok_at DESC NULLS LAST, updated_at DESC
  LIMIT $1`;
const DORMANT_COUNT_SQL = `SELECT count(*) AS dormant FROM devices
  WHERE apns_token IS NOT NULL AND CASE WHEN jsonb_typeof(activities) = 'array' THEN jsonb_array_length(activities) ELSE 0 END = 0`;

// Without a tick budget the pass fetches without a cap.
const UNCAPPED = { claim: () => 'fetch' };
// The weather cache's key: lat/lon at 2 dp.
const cellKey = (lat, lon) =>
  `${(Math.round(lat * 100) / 100).toFixed(2)},${(Math.round(lon * 100) / 100).toFixed(2)}`;

// Builds the push title/body for one day's alert. endIndex is exclusive — the end label reads the
// boundary hour, and a window has "ended" once that instant passes.
function composeAlert({ label, nocturnal, dayIndex, day, forecastStart, timezone, nowMs }) {
  const startMs = Date.parse(forecastStart) + day.startIndex * MS_PER_HOUR;
  const endMs = Date.parse(forecastStart) + day.endIndex * MS_PER_HOUR;
  let body;
  if (nowMs >= startMs) {
    body = `Now until ${hourLabel(localHour(endMs, timezone))}`;
  } else {
    const dayLabel = dayIndex === 0 ? (nocturnal ? 'Tonight' : 'Today') : (nocturnal ? 'Tomorrow night' : 'Tomorrow');
    body = `${dayLabel} ${rangeLabel(localHour(startMs, timezone), localHour(endMs, timezone))} (${day.duration}h)`;
  }
  return { title: `Perfect ${pushLabel(label)} window`, body };
}

function createPerfectWindowDetectorJob({
  db, getWeather, evaluateAll, sendPush, now = Date.now,
  rowLimit = readLimit('JOB_PASS_ROW_LIMIT', DEFAULT_PASS_ROW_LIMIT),
}) {
  // `budget` is the tick's cell budget, shared with the digest pass.
  async function runDetectorPass({ budget = UNCAPPED } = {}) {
    const startedMs = now();
    const stats = {
      selected: 0, skippedDormant: 0, fetched: 0, cacheHits: 0, provenCells: 0, budgetHit: false, rowLimitHit: false,
      pushed: 0, sends: 0, staleBlanked: 0, failed: 0, skippedQuiet: 0, ms: 0,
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

        // Quiet hours: skipped before the budget claim, the weather read and
        // any insert, so no dedup key is consumed.
        const deviceHour = localHour(now(), device.timezone);
        if (deviceHour >= QUIET_START_HOUR || deviceHour < QUIET_END_HOUR) {
          stats.skippedQuiet += 1;
          continue;
        }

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
        const windowById = new Map(evaluableActivities.map((a) => [a.id, a.window]));
        const startMsBase = Date.parse(forecastStart);
        const nowMs = now();

        let stopDevice = false;
        let accepted = false;
        for (const result of results) {
          if (stopDevice) break;
          const window = windowById.get(result.activityId);
          const nocturnal = Boolean(window && window.startHour > window.endHour);

          // Each new Perfect day of this Activity (buckets 0–1) gets its dedup
          // row now, before any push. Days whose row already exists (named
          // earlier by the digest or an earlier alert) or whose window has
          // ended are left out.
          const newPerfectDays = [];
          for (const day of result.days.slice(0, HORIZON_BUCKETS)) {
            if (day.rating !== 'perfect') continue;
            if (startMsBase + day.endIndex * MS_PER_HOUR <= nowMs) continue;

            const bucket = bucketDate(forecastStart, timezone, day.dayIndex);
            const inserted = await db.query(
              RECORD_NOTIFICATION_SQL,
              [device.device_id, result.activityId, bucket]
            );
            if (inserted.rowCount !== 1) continue;
            newPerfectDays.push({ day, bucket });
          }
          if (newPerfectDays.length === 0) continue;

          // One message per Activity: when today and tomorrow are both new
          // Perfect (a phone that has just turned notifications on) they go
          // out together, each half worded as its single alert would be.
          const alertHalves = newPerfectDays.map(({ day }) => composeAlert({
            label: result.label, nocturnal, dayIndex: day.dayIndex, day, forecastStart, timezone, nowMs,
          }));
          const isCombined = newPerfectDays.length > 1;
          const title = isCombined ? `Perfect ${pushLabel(result.label)} windows` : alertHalves[0].title;
          const body = alertHalves.map((half) => half.body).join(COMBINED_BODY_SEPARATOR);
          // The payload keeps the shape the app reads (type + activityId); a
          // combined alert carries the earliest day's bucketDate, the same
          // value its first half would have carried alone.
          const payload = { type: 'perfectWindow', activityId: result.activityId, bucketDate: newPerfectDays[0].bucket };

          sends += 1;
          try {
            await sendPush(device.apns_token, { title, body, payload });
          } catch (err) {
            if (err instanceof StaleTokenError) {
              stale += 1;
              stopDevice = true; // no more alerts to this token this pass
              if (!breakerOpen && sends > STALE_BREAKER_MIN_SENDS && stale * 2 > sends) {
                breakerOpen = true;
                console.error(`perfect-window detector: stale-token breaker open — ${stale} of ${sends} sends stale; no more tokens blanked this pass`);
              }
              if (breakerOpen) continue;
              // Never-erase (ADR-0010): blank the dead push address, keep the
              // row — its notification_state rows survive too.
              await db.query(
                'UPDATE devices SET apns_token = NULL, updated_at = now() WHERE device_id = $1',
                [device.device_id]
              );
              stats.staleBlanked += 1;
              console.warn(`perfect-window detector: device ${String(device.device_id).slice(0, 8)}… token rejected by APNs (stale) — token blanked, row kept`);
              continue;
            }
            // The send error carries the token and the copy: log only the
            // APNs reason and status (or, with no APNs answer, the error's
            // class name and code), and the first 8 characters of the
            // device id. No more alerts to this device this pass.
            console.error(`perfect-window detector: device ${String(device.device_id).slice(0, 8)}… push not accepted — `
              + (typeof err?.statusCode === 'number'
                ? `reason ${err.reason ?? 'none'}, status ${err.statusCode}`
                : `no APNs answer, error ${err?.name ?? 'unknown'}, code ${err?.code ?? 'none'}`));
            stats.failed += 1;
            stopDevice = true;
            continue;
          }
          stats.pushed += 1;
          accepted = true;
        }

        if (accepted) {
          // Bookkeeping only: a failure here never holds back other devices.
          await db.query(
            'UPDATE devices SET token_last_ok_at = now() WHERE device_id = $1 AND apns_token = $2',
            [device.device_id, device.apns_token]
          ).catch((err) => console.error(`perfect-window detector: device ${device.device_id} token_last_ok_at not recorded`, err));
        }
      } catch (err) {
        stats.failed += 1;
        console.error(`perfect-window detector: device ${device.device_id} failed`, err);
      }
    }

    const todayUtc = new Date(now()).toISOString().slice(0, 10);
    await db.query(
      `DELETE FROM notification_state WHERE bucket_date < $1::date - ${RETENTION_DAYS}`,
      [todayUtc]
    );

    if (stats.rowLimitHit || stats.budgetHit) {
      stats.budgetHit = true;
      console.error(`job budget reached: perfect-window detector pass — ${stats.selected} rows selected (row limit ${rowLimit}), `
        + `${stats.fetched} cells fetched this pass (${stats.provenCells} for proven rows), ${budgetSkipped} rows skipped by the tick cell budget`
        + (budget.cellLimit === undefined ? '' : ` of ${budget.cellLimit}`));
    }
    stats.sends = sends;
    stats.ms = now() - startedMs;
    return stats;
  }

  return { runDetectorPass };
}

module.exports = { createPerfectWindowDetectorJob };
