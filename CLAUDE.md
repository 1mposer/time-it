# time-it — codebase guide

Domain language is defined in [`docs/CONTEXT.md`](docs/CONTEXT.md). Read it before touching any logic. The terms **Pursuit**, **Activity**, **Threshold**, **Rating**, **Range**, **Window**, **Index**, **Forecast start**, **Lite/Pro**, and **Display metrics** have precise meanings there.

Then, **before assuming any contract**, read [`docs/STATUS.md`](docs/STATUS.md) for the current project status — which terms/contracts describe code-as-it-exists vs locked-but-unbuilt design, and what is currently blocked. Order: **CLAUDE.md → CONTEXT.md (learn the terms) → STATUS.md (current status)**.

Before **writing** to any doc, check the truth rule in [STATUS §1](docs/STATUS.md) ([ADR-0009](docs/adr/0009-tiered-doc-truth.md)): a **volatile fact** (status, dates, plan names — anything the project's progress can falsify) has exactly one home — link, don't restate; a **contract fact** (timeless rules, like the ones in this file) may be mirrored, with the owner file as reference of record — and changing one means sweeping its mirrors in the same change. Design *values* are never homed in a doc — Figma holds design truth, code holds shipped truth.

Vendor/provider API specifics — request params, response schema, known field behavior, rate limits/refresh cadence — live in `docs/API_documentation/<provider>/` (one directory per adapter: a trimmed `README.md` for agent lookup + the raw vendor export). Not part of the read order above, but check there **before** asking a question about a specific weather provider's behavior — it exists precisely so that question doesn't need re-deriving. Currently: [`docs/API_documentation/meteosource/README.md`](docs/API_documentation/meteosource/README.md).

---

## What the system does

Accepts a `POST` with a `lat`/`lon` and a list of **caller-supplied Activities** (each with a **Threshold** profile and an optional time-of-day **Window**), fetches a 7-day rolling weather **Forecast** (hourly, up to 168 entries) for that location, evaluates the forecast against every Activity, and returns a per-local-calendar-day **Rating** (the best **Window** found within each day) for each. The engine holds **no** activity list — activities are authored client-side and sent in the request body ([ADR-0002](docs/adr/0002-activity-agnostic-engine.md), [ADR-0005](docs/adr/0005-custom-activity-request-schema.md)). Output is consumed by an iOS app (Issue #5) and by the server-side **push path** ([ADR-0006](docs/adr/0006-device-keyed-push-evaluation.md)): opted-in devices upsert an anonymous **Device snapshot** (`PUT /api/v1/devices/:deviceId`), and an in-process hourly cron evaluates each snapshot with the same engine to send the daily **Digest** (Issue #6c) and the event-driven **Perfect-window alert** (Issue #6d — bucket-keyed dedup via `notification_state`). Per-item build status lives in [`docs/issues/ROADMAP.md`](docs/issues/ROADMAP.md).

---

## Architecture — HTTP server + three deep modules

Callers import only the public surface of each module. Internal files (`fetch.js`, `parse.js`, `decision_engine.js`, individual activity files) are implementation details.

```
app.js                          →  entry point. Run directly: process crash handlers → initDb() → app.listen(PORT, '0.0.0.0') → startJobs(); exits non-zero if initDb fails or on an uncaught exception. Exports installProcessHandlers / startServer; requiring it starts nothing
railway.json                    →  hosting config as code: start `node app.js`, health check /health (120 s), restart on failure (10 retries), watch paths = server files only (replica count stays in the dashboard). Ops steps: docs/RUNBOOK.md
src/server.js                   →  Express app (exported, no .listen) + createApp({ env, now, log }). trust proxy, per-client limits, express.json(), health route, mounts routers
src/middleware/rateLimit.js     →  createRateLimiter / createProxySelfCheck / clientKeyFor   fixed-window per-client limits (observe | enforce)
src/routes/rating.js            →  createRatingRouter({ getWeather })  →  POST /api/v1/rating
src/routes/devices.js           →  createDevicesRouter({ getWeather, db })  →  PUT/DELETE /api/v1/devices/:deviceId, DELETE /api/v1/devices/:deviceId/data
src/routes/feedback.js          →  createFeedbackRouter({ db })  →  POST /api/v1/feedback (beta suggestion inbox)
src/routes/validateRatingRequest.js →  validateRatingRequest(body)  returns structured error[] (ADR-0005 §6)
src/routes/validateActivities.js    →  validateActivities(activities, pathPrefix)  shared per-activity rules (rating + devices)
src/routes/errorEnvelope.js         →  errorBody / sendRouteError    shared { errors } envelope + 502/500 mapping

src/weather/index.js         →  getWeather(lat, lon)             returns { forecastStart, timezone, hours }
src/weather/metricCatalog.js →  LIVE/COMING_SOON metric sets + kinds   isKnown / isAvailable / kindOf (validation source of truth)
src/weather/UpstreamError.js →  UpstreamError                     typed provider-failure error
src/decision/evaluateAll.js  →  evaluateAll(hours, activities)    returns Activity result[] (per-activity days[])

src/services/weatherCache.js →  getCachedWeather(lat, lon, opts?) shared 60-min in-memory cache over getWeather (provider budget, stale serving)
src/db.js                    →  query / initDb                    lazy pg pool + idempotent devices/notification_state/suggestions schema
src/notifications/apns.js    →  sendPush / StaleTokenError        APNs seam (apns2 imported nowhere else)
src/jobs/index.js            →  startJobs() / createTickBudget()  in-process node-cron, hourly digest + detector passes sharing one cell budget per tick (single replica)
src/jobs/dailyDigest.js      →  createDailyDigestJob({ db, getWeather, evaluateAll, sendPush, now })
src/jobs/perfectWindowDetector.js →  createPerfectWindowDetectorJob({ db, getWeather, evaluateAll, sendPush, now })
src/jobs/labels.js           →  hourLabel / rangeLabel            clock-label copy shared by both push jobs
```

There is **no** `src/activities/` module — activities are caller-supplied in the request body (deleted in Phase 2 per [ADR-0002](docs/adr/0002-activity-agnostic-engine.md); the client authors them in its own wizard — its interim Template catalog was removed 2026-09-01).

The full data flow is two steps (the route validates the body first, then):

```js
const { forecastStart, timezone, hours } = await getWeather(lat, lon);
const results = evaluateAll(hours, activities); // activities come from the POST body
```

In production `getWeather` is the **shared 60-min weather cache** (`getCachedWeather` in `src/services/weatherCache.js`, keyed on lat/lon at 2 dp) — the same instance serves `/rating`, the device upsert's timezone resolution, and the push jobs (#6c spec §6, amended 2026-07-20). The response contract is unchanged; only the provider fetch is memoized. `/rating` calls it with `{ allowStale: true, clientKey: req.ip }`, so a refused or failed provider call can be answered with the cell's last good forecast (unchanged — no marker key on the wire); the push jobs call it as `origin: 'job'` (see `weatherCache.js` below).

`forecastStart` is an ISO 8601 UTC timestamp with a `Z` suffix (e.g. `"2026-06-10T14:00:00Z"`). `timezone` is the **forecast location's** IANA zone (e.g. `"Asia/Dubai"`). The iOS app combines `forecastStart` + `timezone` + each hourly **Index** to render local clock times and day labels in the *location's* zone — so they match the server's day bucketing (see [ADR-0004](docs/adr/0004-day-bucketed-rating-wire-shape.md)). The `Z` suffix is required so Swift's default `ISO8601DateFormatter` can decode `forecastStart` without custom formatting.

Internally, `getWeather` tags each hour with a `localDay` key (the location's calendar day) and a `localHour` key (0–23 in the location's zone) via the **time-boundary module** so `evaluateAll` can bucket results by day and filter/stitch time-of-day **Windows**; both `localDay` and `localHour` are internal and stripped before the wire.

---

## API response contract

The HTTP API has six routes: the two below, the push-path device routes (`PUT`/`DELETE /api/v1/devices/:deviceId` and the erase route `DELETE /api/v1/devices/:deviceId/data` — see [Push path](#push-path--device-registration-daily-digest-perfect-window-detector-issues-6c6d)), and the beta suggestion inbox (`POST /api/v1/feedback` — see [Beta feedback](#beta-feedback--post-apiv1feedback)). Treat the shapes below as the contract — the iOS client (Issue #5a) decodes against them.

### `GET /health`

```json
{ "status": "ok", "timestamp": "2026-06-10T14:00:00.000Z" }
```

Always returns `200`. Used by Railway liveness check.

### `POST /api/v1/rating`

The engine is activity-agnostic ([ADR-0002](docs/adr/0002-activity-agnostic-engine.md)): the caller **sends** the Activities to evaluate in a JSON body. `lat`/`lon` move out of the query string into the body; there is **no** `timezone` in the request (the location's zone is resolved server-side from `lat`/`lon`). See [ADR-0005](docs/adr/0005-custom-activity-request-schema.md).

**Request body:**

```json
{
  "lat": 25.1627,
  "lon": 55.2077,
  "activities": [
    {
      "id": "9f3a0c1e-…",
      "label": "Stargazing",
      "displayMetrics": ["temp", "cloudCover", "humidity"],
      "thresholds": {
        "temp":       { "min": 10, "max": 30, "required": true },
        "cloudCover": { "max": 20, "required": true }
      },
      "window": { "startHour": 22, "endHour": 2 }
    }
  ]
}
```

**Request field types:**
- `lat`/`lon`: `number` — required, in `-90..90` / `-180..180`.
- `activities`: `Activity[]` — required, non-empty, hard ceiling **~50** (a DoS guard, **not** a tier/quantity gate — tier limits are client-enforced).
- `id`: `string` — client-authored, **unique within the request**, echoed verbatim into the response `activityId`.
- `label`: `string` — required, non-empty, echoed.
- `displayMetrics`: `string[]` — required, non-empty render **superset** (ordered); echoed.
- `thresholds`: keyed map — the **evaluated subset**; `thresholds.keys ⊆ displayMetrics` (the gap is "show-but-don't-judge"). Numeric `{ min?, max?, required }` (≥1 bound); flag `{ type:"flag", forbidTrue:true, required }`. The threshold's shape must match the metric's **kind** in the catalog (numeric / flag / label) — a min/max on `moon` or a flag, or a flag on a numeric metric, is a `400` (it could only pass trivially; `moon` is display-only). `required` is mandatory; `requireTrue` is rejected (Issue #8).
- `window` (optional): `{ startHour, endHour }` integers `0..23` in **location-local** hours, half-open `[startHour, endHour)`. Absent = whole day; `startHour < endHour` = same-day; `startHour > endHour` = **midnight-wrap (nocturnal → night-stitch)**; `startHour === endHour` is rejected. `window` is **input-only** — it is *not* echoed in the response.

Validation is **atomic** (one bad activity rejects the whole request, `400`) and **structured** (see error table). An **unknown or coming-soon metric** in either `displayMetrics` or `thresholds` is a hard `400` (the false-Perfect backstop — a threshold on placeholder data would pass trivially).

**Success — `200`:** (`activityId`/`label`/`displayMetrics` echo the request; the example IDs below are illustrative caller-supplied values)

```json
{
  "forecastStart": "2026-06-10T14:00:00Z",
  "timezone": "Asia/Dubai",
  "activities": [
    {
      "activityId": "boat-fishing-pro",
      "label": "Boat Fishing Pro",
      "displayMetrics": ["temp"],
      "days": [
        { "dayIndex": 0, "rating": "perfect", "startIndex": 3, "endIndex": 9, "duration": 6, "score": 88 },
        { "dayIndex": 1, "rating": null, "score": 1 },
        { "dayIndex": 2, "rating": "good", "startIndex": 52, "endIndex": 55, "duration": 3, "score": 61 }
      ]
    },
    {
      "activityId": "stargazing-lite",
      "label": "Stargazing Lite",
      "displayMetrics": ["temp", "cloudCover"],
      "days": [
        { "dayIndex": 0, "rating": null, "score": 1 },
        { "dayIndex": 1, "rating": null, "score": 1 },
        { "dayIndex": 2, "rating": null, "score": 1 }
      ]
    }
  ],
  "hours": [
    {
      "index": 0,
      "temp": 32,
      "humidity": 55,
      "windSpeed": 12,
      "rainFall": 0,
      "cloudCover": 25,
      "visibility": 10,
      "moon": ["new moon"],
      "uV": 6,
      "dustAlert": false,
      "darkness": 0,
      "douglasScale": 0,
      "swellHeight": 0,
      "swellLength": 0,
      "tide": 0,
      "seaWarning": false
    }
  ]
}
```

**Top-level field types:**
- `forecastStart`: `string` — ISO 8601 UTC with `Z` suffix; the instant of `hours[0]`.
- `timezone`: `string` — the forecast location's IANA zone (e.g. `"Asia/Dubai"`). The client renders clock times and day labels in **this** zone, not the device's.
- `activities`: `Activity[]` — one entry per request Activity, **echoed in request order**.
- `hours`: hourly forecast array — provider-determined length, **up to 168** (do not assume any fixed count).

**`activities[]` field types:**
- `activityId`, `label`: `string` — echoed from the request `id`/`label`.
- `displayMetrics`: `string[]` — echoed from the request.
- `days`: `Day[]` — dense and contiguous (`days[i].dayIndex === i`), **per-activity length** — read each activity's own `days.length`; never assume `7`. A **diurnal** activity buckets by local calendar day (length **7 or 8**); a **nocturnal** activity (wrapped `window`) buckets by **night** (one shorter — the tail day has no evening), so two activities in the same response can legitimately have different `days.length` (ADR-0004 amendment). The singular top-level `rating`/window is **gone** (ADR-0004). The card reads `days[0]`; the timeline reads all of `days[]`.

**`days[]` field types:**
- `dayIndex`: `number` — 0-based ordinal of the local calendar day (`0` = today, `1` = tomorrow…). For a nocturnal activity it is the **evening's** day ordinal (`0` = tonight); the wrapped window's early-morning tail is attributed to its evening, not the next day.
- `rating`: `"perfect" | "good" | null` — `null` means no qualifying **Window** that day. **Client hardening (2026-08-29):** the iOS decoder maps this to a typed `Rating` verdict; an unrecognized string decodes to a safe `.unknown` case rendered like a `null` day (never favorable on a verdict that build doesn't know), so a future tier can never fail the decode or paint Perfect.
- `startIndex`, `endIndex`, `duration`: `number` when `rating` is non-null; **absent from the object** when `rating` is `null`. `startIndex`/`endIndex` are **global indices into `hours[]`** (not day-relative).
- `score`: `number | null` — integer `1..100`, the **day score** ([ADR-0011](docs/adr/0011-day-score.md)): a depth-in-band confidence number (the card v2 ring's numeral), the mean over **all** of that bucket's window hours — not just the rated window's hours, so a day with a short Perfect window inside a mostly-poor day scores low. **Always the last key, present on every day object**, including a `rating`-`null` one — score and rating are computed independently and the score **never feeds** the rating, the digest, or the detector (the ADR's independence rule).
  - `null` **iff** the bucket holds zero window hours. This needs a **`window`**: a windowed activity whose day-0 Window is already past the forecast start, or whose provider-truncated tail day stops before its Window opens. A window-less (diurnal) activity can never produce one — its buckets are built *from* hours, so every bucket it has is non-empty.
  - `1` is the **floor**, not a synonym for "all Bad" — it means *at the bottom of the scale*. A `rating`-`null` day carries a real gradient: a required miss scores `0` for **that metric only** and the hour still averages over the thresholded metrics ([ADR-0011](docs/adr/0011-day-score.md) amendment), so a Bad day with other metrics in band reads above `1`. The only days that read `1` are those whose mean rounds to `0` — e.g. a single-metric activity whose required threshold fails every hour, or a **rated — even Perfect — day whose hours all sit at zero depth**, e.g. every hour exactly on a band bound, which passes inclusively yet scores `0`. The mean is clamped up so the ring always has a drawable numeral; the tier colour, not the numeral, carries the verdict.
  - **Client rule:** an absent or unrecognized `score` decodes as `null` (the 2026-07-12 hardening posture) and renders the ring empty.

**`hours[]` field types (provider-determined count, ≤168):**
- `index`: `number` — `0..N-1`, position in the array. (The UTC `hour` field is **dropped** — the client derives clock times from `forecastStart` + `timezone` + `index`.)
- `temp`, `humidity`, `visibility`: `number`.
- `uV`: `number | null` — a missing `uv_index` at **night** is `0` (Meteosource returns `null` after dark; nighttime UV genuinely is 0). A missing `uv_index` during **full daylight** (an hour wholly between that day's `astro.sun.rise`/`set`) is **unknown → `null`**, and so is any missing reading on a day with no sun data — the provider stops sending UV past ~day 5, and a `0` there passed every `max` threshold (a false Perfect, build-9 addendum). `null` fails a threshold like the nullable trio below.
- `windSpeed`, `rainFall`, `cloudCover`: `number | null` — `null` when the upstream provider omitted the field. iOS decoders **must** model these as optional. **Client hardening (2026-07-12):** the iOS decoder now models **every** metric as optional and tolerates a `null`/missing value on any of them (renders "—"), so a single unexpected provider null can never fail the whole decode — defence-in-depth beyond this contract.
- `moon`: `string[]` — the hour's moon-phase label (from Meteosource's **daily** astro, spread across that day's hours; one of `new moon` / `first quarter` / `full moon` / `last quarter` — the provider quantises to quarters). Empty only when the provider's daily section did not cover that hour's day. **Display-only** — it cannot be thresholded (`400`).
- `dustAlert`, `seaWarning`: `boolean`
- `darkness`, `douglasScale`, `swellHeight`, `swellLength`, `tide`: `number` — currently hardcoded placeholders (see [Pending / placeholder data](#pending--placeholder-data) below)

**Error responses.** Every error body is a **uniform structured array** `{ "errors": [ { "path"?, "message" } ] }` so the iOS decoder parses one shape across all codes (ADR-0005 §6); only the validation `400` carries `path` — the malformed-JSON `400`, `413`, `429`, `502`, and `500` are single-element arrays with no `path` (ADR-0004).

| Status | When | Body |
|---|---|---|
| `400` | Body-validation failure (missing/out-of-range `lat`/`lon`, empty/oversized `activities`, missing `label`/`id`, duplicate `id`, empty `displayMetrics`, `thresholds.keys ⊄ displayMetrics`, unknown/coming-soon metric, threshold kind ≠ metric kind (min/max on a label or flag, flag on a numeric), `min > max`, bound-less numeric, missing `required`, `requireTrue`, bad `window` hours, `startHour === endHour`) | `{ "errors": [ { "path": "activities[2].thresholds.temp", "message": "min greater than max" } ] }` |
| `400` | Malformed JSON body (`express.json()` parse failure — body is not valid JSON) | `{ "errors": [ { "message": "Malformed JSON in request body" } ] }` |
| `413` | Request body exceeds the `express.json()` size limit | `{ "errors": [ { "message": "Request body too large" } ] }` |
| `429` | Per-client request limit, **only when `RATE_LIMIT_MODE=enforce`** (default `observe` never answers 429): any `/api/v1/*` route over 120/min or 1,000/h per client address (IPv6 keyed on its /64), `/api/v1/feedback` over 30/h, `DELETE /api/v1/devices/:deviceId/data` over 10/h (`RATE_LIMIT_ERASE_PER_HOUR`); a `PUT /api/v1/devices/:deviceId` that would create a new row, over 10 new rows/h per client address (`DEVICE_NEW_ROWS_PER_HOUR`). Carries `Retry-After` (seconds) | `{ "errors": [ { "message": "Too many requests — try again shortly" } ] }` |
| `502` | Weather provider failed (timeout, network error, non-OK status, unparseable or malformed payload, no `timezone`, empty data), or the cache refused a new provider call (outside budget, concurrency cap, per-client miss limit, a failure in the last 60 s) **and** no servable last good forecast exists | `{ "errors": [ { "message": "Weather data unavailable" } ] }` |
| `500` | Any other unexpected error | `{ "errors": [ { "message": "Internal server error" } ] }` |

Validation is **atomic** — all failures are collected, so a `400` may list multiple errors. Clients should distinguish `502` (transient — retry, or fall back to a different provider in future) from `500` (server defect — surface differently).

---

## Push path — device registration, daily digest, Perfect-window detector (Issues #6c/#6d)

Server-side per-device state exists **only** here ([ADR-0006](docs/adr/0006-device-keyed-push-evaluation.md)) — the `/rating` path stays stateless. Postgres holds one `devices` row per opted-in install (`device_id` = client-minted Keychain UUID, `apns_token` — **nullable**: `NULL` = deactivated for push, `home_lat`/`home_lon` — **rounded to 2 dp at write** ([ADR-0010](docs/adr/0010-data-retention-privacy-posture.md) Coarse-location ruling), server-resolved IANA `timezone`, `activities` JSONB, `last_digest_date`, `updated_at`, `token_last_ok_at` — when APNs last accepted a push to the row's token) plus the detector's `notification_state` dedup ledger (`(device_id, activity_id, bucket_date)` PK; its `ON DELETE CASCADE` is harmless — the erase statement deletes those rows itself). **Never-erase rule ([ADR-0010](docs/adr/0010-data-retention-privacy-posture.md)):** a `devices` or `suggestions` row is deleted only by its own install's erase call (`DELETE /api/v1/devices/:deviceId/data`; `notification_state` is also pruned by the detector) — short of that, a `devices` row, once created, is kept and only the push address (`apns_token`) lifecycles; opt-out and stale tokens blank it, a re-opt-in upsert restores a token into the same row. Outside the server, the owner may delete an install's rows by hand on a matched email request ([runbook](docs/RUNBOOK.md#8-removal-on-request)). `initDb()` is an idempotent `CREATE TABLE IF NOT EXISTS`/`ALTER` set plus one re-runnable backfill (no migration framework — it also creates the feedback route's `suggestions` table, see [Beta feedback](#beta-feedback--post-apiv1feedback)). Jobs are in-process `node-cron` on the always-on **single-replica** web service (2+ replicas duplicate pushes).

### `PUT /api/v1/devices/:deviceId`

Full-snapshot upsert — client-authoritative, last-write-wins, re-sent on any change (activity edit, home change, token refresh). Body `{ "apnsToken": "<hex>", "home": { "lat", "lon" }, "activities": [...] }`. The `activities` are validated with the **same shared rules as the rating body** (`validateActivities`) with one deliberate divergence: an **empty `[]` is valid** — a dormant snapshot (deleting the last Activity must not strand the stale one). This route adds **field caps of its own** (not shared with `/rating`, which keeps no label cap): the path `deviceId` must be a UUID (either letter case — build 11 sends uppercase), `apnsToken` **64–200 hex** characters, each activity `id` ≤ **128** and `label` ≤ **500** characters, and **no NUL character** in any string of the snapshot (values or keys) — each a `400` at that field's `path`. Order: validate → **per-IP new-row limit** (a PUT whose `deviceId` has no row yet counts against `DEVICE_NEW_ROWS_PER_HOUR`, default 10 per client address per hour; over it, `429` under `RATE_LIMIT_MODE=enforce`, a log line under `observe`; re-upserts of an existing row are never counted, and the count is taken at the check, so a later `502` still used the slot) → timezone lookup → **token uniqueness** (any *other* row holding the same `apnsToken` has its token blanked — never deleted, ADR-0010 — so one token belongs to one row) → upsert. Home coordinates are **rounded to 2 dp (~1.1 km) at write** — validation runs on the raw values, but storage and the timezone lookup both see the rounded ones ([ADR-0010](docs/adr/0010-data-retention-privacy-posture.md) granularity ruling: the stored location is honestly Coarse; ratings are unaffected since the weather cache already keys at 2 dp). The location's IANA zone is resolved server-side through the shared weather cache (one, usually cached, provider call — also proving the location is servable), called as `getWeather(lat, lon, { allowStale: true, clientKey: req.ip })`. Success → `204` (no body); `last_digest_date` and `token_last_ok_at` are **preserved** across upserts. Errors use the uniform `{ errors }` envelope: `400` validation, `429` new-row limit (enforce mode only), `502` provider failure, `500` otherwise. No auth — the deviceId is an unguessable UUID (accepted risk, ADR-0001).

### `DELETE /api/v1/devices/:deviceId`

Opt-out = **deactivate**, never erase ([ADR-0010](docs/adr/0010-data-retention-privacy-posture.md)): blanks `apns_token` and keeps the row — activities/home/history survive, and a re-opt-in `PUT` restores a token into the same row. Wire contract unchanged: `204` even when the row doesn't exist (idempotent), and an unknown `deviceId` never creates a row; a non-UUID `deviceId` answers `204` without a query.

### `DELETE /api/v1/devices/:deviceId/data`

Erase — the in-app "Delete my data" ([ADR-0010](docs/adr/0010-data-retention-privacy-posture.md)): deletes every row for that device id in `notification_state`, `suggestions` and `devices`, in **one statement** (two data-modifying CTEs plus the main `DELETE` — atomic by construction, so no transaction helper is needed over the pool). The PUT and feedback routes store the id exactly as sent (builds 11 and 12 send uppercase), so every table is matched by exact equality, `device_id = ANY($1::text[])`, against the de-duplicated list [the id as sent, its lowercase form, its UPPERCASE form] — the `device_id` indexes serve it, and it erases rows written in uppercase, in lowercase, or in the exact mixed case the caller repeats. Rows keyed on any other id are never touched. Success → `204` (no body), including an unknown id (idempotent). A non-UUID `deviceId` (the PUT's rule) → `400` `{ "errors": [ { "path": "deviceId", "message": "deviceId must be a UUID" } ] }`; a database failure → `500`; never `502` (no provider call). A later `PUT` creates a fresh row and counts against the new-row limit. Per-client limit `erase-hour` (`RATE_LIMIT_ERASE_PER_HOUR`, default 10), on top of the `/api/v1` limits, following `RATE_LIMIT_MODE`. No auth — device identity only (accepted risk, ADR-0001).

### Daily digest job (`src/jobs/dailyDigest.js`)

Hourly cron pass (`0 * * * *`, started after `listen`). Selects only **live** rows — a token and at least one Activity — under the shared [job limits](#job-limits-both-passes) (a deactivated or dormant row is never evaluated, saving its weather call too). Per device: fires when the device-local hour is in the **6..11 catch-up band** (not `=== 6` — a redeploy across the 6am tick must not drop a timezone band's digest; past noon, skip) and `last_digest_date` < device-local today — **at most one push per device per day**, sent **only when something qualifies**. Content: today/tonight line per Activity from `days[0]` (`"Cycling: Perfect 7–10am"`; a nocturnal Activity reads `"… tonight 10pm–2am"` — detected from the *snapshot's* `window`, which results never echo), plus week-ahead **Perfect** highlights over buckets `2..days.length−1` (per-activity length — never a hardcoded `2–6`; bucket 1 belongs to the #6d detector). **Claim before send:** once a digest is composed, the pass claims the day's marker with `UPDATE devices SET last_digest_date = $2::date WHERE device_id = $1 AND (last_digest_date IS NULL OR last_digest_date < $2::date) RETURNING device_id` (`$2` = device-local today) and pushes only when the row comes back — of two passes racing for one device, exactly one sends; a failed claim sends nothing. When APNs **answers** with an error (a `StaleTokenError`, or an error carrying APNs's HTTP `statusCode`), the previous marker is put back (`UPDATE devices SET last_digest_date = $3::date WHERE device_id = $1 AND last_digest_date = $2::date` — only while the row still holds this claim), so a later hour in the band retries; a send error with no APNs answer (timeout, network) keeps the claim. An accepted push then sets `token_last_ok_at` (`WHERE device_id = $1 AND apns_token = $2`, its own catch). A `StaleTokenError` from the APNs seam blanks the row's token and keeps the row (never-erase rule, ADR-0010), with a `console.warn` so the event is never silent. Any other send error is logged as one line with the APNs `reason` and status (or, with no APNs answer, the error's class name and `code`) and the first 8 characters of the device id — never the error itself (it carries the token and the copy). All local-day/hour/date math goes through `timeBoundary.js` — including the pg `DATE`-as-JS-`Date` marker, normalised to `'YYYY-MM-DD'` via `dateOnlyString` before comparison (the §7 type trap — `dateObject < 'string'` is always false in JS), and the week-ahead `weekdayLabel`.

### Perfect-window detector job (`src/jobs/perfectWindowDetector.js`, Issue #6d)

The event twin of the digest, on the same hourly tick: push the moment a **new Perfect** window appears in buckets **0–1** (~48h; far-out days are volatile, there is no retraction push — they surface via the digest's week-ahead line). **Perfect-only** — Good belongs to the digest; a good→perfect upgrade alerts inherently as that bucket's first Perfect. Dedup: **at most one alert per `(device_id, activity_id, bucket_date)`** where `bucket_date` comes from `timeBoundary.bucketDate(forecastStart, timezone, dayIndex)` — **never** from window indices (they re-base against every fresh `forecastStart`; the pre-rebuild `startIndex` dedup re-alerted hourly) and **never** from `hours[startIndex].localDay` (a nocturnal morning-tail window carries the *morning's* date, which would both re-alert on cross-midnight jitter and suppress the real next-night alert). The insert (`ON CONFLICT DO NOTHING`) happens **before** the push and the push is sent only when the row was actually inserted — a crash between the two makes a missed alert, never a duplicate. An already-**ended** window (`forecastStart + endIndex` hours ≤ now — `endIndex` is exclusive) is skipped before the insert; an **ongoing** one alerts as `"Now until 6pm"`. Copy otherwise: title `Perfect Cycling window`, body `"Today 7–10am (3h)"` / `"Tomorrow …"` (nocturnal, from the snapshot's `window`: `"Tonight …"` / `"Tomorrow night …"`); payload `{ type: 'perfectWindow', activityId, bucketDate }`. `StaleTokenError` blanks the row's token and keeps the row — its `notification_state` rows survive too (nothing is deleted, nothing cascades; never-erase rule, ADR-0010), logged via `console.warn`. Any other send error stops that device's alerts for the pass, counts as `failed`, and is logged as one line with the APNs `reason` and status (or, with no APNs answer, the error's class name and `code`) and the first 8 characters of the device id — never the error itself. A device with at least one accepted alert gets `token_last_ok_at = now()` (`WHERE device_id = $1 AND apns_token = $2`, its own catch). Like the digest, the pass selects only live rows under the shared [job limits](#job-limits-both-passes). Each pass ends by pruning `notification_state` rows with `bucket_date < today − 2 days`, so the table stays O(devices × activities × 2).

### Job limits (both passes)

- **Selection:** `WHERE apns_token IS NOT NULL AND CASE WHEN jsonb_typeof(activities) = 'array' THEN jsonb_array_length(activities) ELSE 0 END > 0 ORDER BY token_last_ok_at DESC NULLS LAST, updated_at DESC LIMIT $1` — dormant `[]` rows, and any row whose `activities` is not a JSON array, are skipped before any fetch (counted by a separate `count(*)` with the same guarded expression `= 0`; the `CASE` keeps a malformed row from failing the whole statement), rows whose token APNs has accepted come first, at most `JOB_PASS_ROW_LIMIT` rows (default 2,000).
- **`token_last_ok_at`:** set on every accepted push; `initDb()` backfills it (`= updated_at`, only where `NULL`) for tokened rows whose `last_digest_date` is before the fixed date `DATE '2026-12-02'` — markers from before then were written only after APNs accepted the digest. A `notification_state` row is not evidence (the detector inserts it before pushing); any other row is proven only by a live accepted send.
- **Tick cell budget:** `jobs/index.js` creates one `createTickBudget()` per tick and passes it to both passes (`runDigestPass({ budget })`, `runDetectorPass({ budget })`). Every 2 dp cell read in the tick is recorded, and a cell already read — by any row, in either pass — is free for every later row. A **proven** row (`token_last_ok_at` set) always reads its cell and never draws on the budget; only the row limit bounds proven rows. **Never-proven** rows may open at most `JOB_TICK_CELL_BUDGET` (default 500; `0` allowed) new cells per tick across both passes; a never-proven row needing a new cell past that is skipped. The count is of cells read, not of provider misses (the jobs cannot see whether the cache already held a cell).
- When the row limit or the cell budget binds, the pass logs one `job budget reached` error with its counts.
- **Stale-token breaker:** once a pass has made more than 5 sends and more than half came back stale, it stops blanking tokens for the rest of the pass and logs one `stale-token breaker` error (the device's remaining sends still stop).
- **Push-copy bounds** (`labels.js`): an Activity label in a push is cut to 40 characters (code points) ending `…`; the digest body is at most 1,500 characters, ending `+ N more` when lines are dropped.
- **Pass stats:** each pass returns `{ selected, skippedDormant, fetched, cacheHits, provenCells, budgetHit, rowLimitHit, pushed, sends, staleBlanked, failed, ms }` (`provenCells` = distinct cells this pass read for proven rows; `sends` = push sends attempted, stale answers included; `budgetHit` is true when either limit bound). `jobs/index.js` logs each pass's stats as one line, `job pass: <pass name> <stats JSON>`.
- **No overlapping ticks:** the schedule runs with node-cron's `noOverlap: true` — a tick still running when the next hour arrives makes that hour skip.
- **Pass watchdog:** each pass races a 45-minute limit. On expiry the tick logs `job pass timed out: <pass name> …`, counts that pass as not completed (no stats line, no heartbeat) and moves on, so the tick returns and the next one can start; the abandoned pass is not stopped, and the digest's claim-before-send keeps a late finish from sending a second digest.
- **Heartbeat (optional):** when `HEARTBEAT_URL` is set, the tick GETs it (5 s timeout) after a healthy tick: both passes completed (no throw, no watchdog timeout), neither hit a limit (`budgetHit` false), and failed operations are under 50 % of attempted operations across both passes — an operation is a weather read (`fetched` + `cacheHits`) or a push send (`sends`); a stale-token answer is not a failure; zero attempts counts as healthy. A dead-man signal for an outside uptime check. Unset = no network call. A heartbeat failure is logged (without the URL) and never fails the tick.

---

## Beta feedback — `POST /api/v1/feedback`

The in-app suggestion inbox for test builds: the client POSTs free text plus build metadata and the row lands in the `suggestions` table, read with SQL (Railway data browser / `psql`) — no admin UI. No auth (same accepted-risk posture as the device routes, ADR-0001) and **no FK to `devices`** — feedback must not require push opt-in. `deviceId` is the same client-minted Keychain install UUID the push path uses; `build` is the iOS `CFBundleVersion`, stored so every suggestion reads in the context of the exact build that produced it.

**Request body** (five required non-empty strings plus an optional `kind`):

```json
{
  "deviceId": "9f3a0c1e-…",
  "message": "Add wind direction to the dashboard cards.",
  "appVersion": "1.0",
  "build": "7",
  "iosVersion": "17.5",
  "kind": "suggestion"
}
```

- `message`: max **1000** chars, trimmed before storage (whitespace-only is rejected). The other four strings: max **64** chars each. No string may contain a NUL character (`400` at that field).
- `kind`: `"suggestion" | "liked"` — which in-app sheet the text came from (the ⓘ menu's "Send a suggestion" / "What have you liked?"), stored in the `suggestions.kind` column so the rows can be filtered and parsed later. **Optional on the wire, absent → `"suggestion"`** — builds 7/8 never send it and must keep working; any other value (incl. `null`, a non-string, a wrong case) is a `400` at `path: "kind"` (`kind must be one of: suggestion, liked`). Making it required is a [ROADMAP](docs/issues/ROADMAP.md) deferred row. The 20/24h ceiling below is **shared across both kinds**.
- **Success → `204`** (no body).
- Errors use the uniform `{ errors }` envelope: `400` validation (atomic + structured, per-field `path`), **`429`** when a device exceeds **20 suggestions per rolling 24h** (the abuse ceiling — single-element array, no `path`; message `Too many suggestions today — try again tomorrow`), `500` otherwise. Separately, the server-wide per-client request limiter (see the error table) can answer `429` with its own message, `Too many requests — try again shortly`, when it runs in `enforce` mode. There is **no `502`** — the route never touches the weather provider.

---

## Module internals

### `src/routes/`
- `rating.js` — exports `createRatingRouter({ getWeather })` factory. Mounts `POST /api/v1/rating` on a fresh Express router. **Validates the JSON body via `validateRatingRequest` BEFORE calling `getWeather`** (a malformed request spends no provider call); on any error returns `400` with the structured `{ errors }` array. Otherwise calls injected `getWeather(lat, lon, { allowStale: true, clientKey: req.ip })` (the cache options — a plain fake ignores them) and the real `evaluateAll(hours, activities)` (imported directly — the engine is pure and never varies, so it is not an injection seam), then shapes the wire JSON: strips the internal `localDay`/`localHour` from each hour, prepends `index`, and assembles `{ forecastStart, timezone, activities, hours }`. Error mapping via the shared `errorEnvelope.js` (all bodies are the uniform `{ errors }` envelope): `400` (validation), `502` (`err instanceof UpstreamError` — provider failure), `500` (any other thrown error). The `getWeather` default resolves to the real module — but the **production wiring in `server.js` injects `getCachedWeather`** (the shared 60-min cache) instead of the raw `getWeather`; tests pass fakes via the factory arg.
- `devices.js` — exports `createDevicesRouter({ getWeather, db, newRowsPerHour, rateLimitMode, now, log })` factory (defaults: the shared weather cache, `src/db.js`, `DEVICE_NEW_ROWS_PER_HOUR` / `RATE_LIMIT_MODE` from env; the new-row limit is a `createRateLimiter` instance called only for PUTs whose row does not exist yet). `PUT /api/v1/devices/:deviceId` (route-only field caps and NUL rejection, full-snapshot upsert, empty-`[]` valid, token uniqueness, home coords rounded to 2 dp at write — ADR-0010, timezone resolved server-side, `last_digest_date` preserved) idempotent `DELETE` (**deactivate** — blanks the token, keeps the row; ADR-0010 never-erase rule), and `DELETE /api/v1/devices/:deviceId/data` (**erase** — one statement deletes the id's rows in all three tables, matched by `device_id = ANY($1::text[])` over the id as sent, lowercase and UPPERCASE; 400 for a non-UUID id). See the [Push path](#push-path--device-registration-daily-digest-perfect-window-detector-issues-6c6d) section for the contract.
- `feedback.js` — exports `createFeedbackRouter({ db })` factory (default: `src/db.js`). `POST /api/v1/feedback` — validates atomically (message ≤1000 chars, trimmed non-empty; `deviceId`/`appVersion`/`build`/`iosVersion` ≤64 chars, all required; no NUL character in any of them; optional `kind` ∈ `suggestion`/`liked`) **before any db query**, enforces the per-device 20-per-rolling-24h ceiling inside the insert itself — one conditional `INSERT … SELECT … WHERE (count) < 20`, `rowCount` 0 → `429` (shared across kinds) — and otherwise inserts into `suggestions` (absent `kind` stored as `suggestion`) → `204`. db-only — no weather dependency, so no `502` path; errors via the shared `errorEnvelope.js`.
- `validateRatingRequest.js` — exports `validateRatingRequest(body)` → array of `{ path, message }` (empty = valid). Atomic (collects every failure across the whole body, never first-wins) and structured per [ADR-0005 §6](docs/adr/0005-custom-activity-request-schema.md). Owns the rating-only rules (lat/lon range, **non-empty** activities); the per-activity rules live in the shared `validateActivities.js`. The route maps a non-empty result to a single `400`.
- `validateActivities.js` — exports `validateActivities(activities, pathPrefix = 'activities')`, the per-activity ADR-0005 rule block shared by the rating and devices routes (extracted for #6c — same messages, same relative paths; the rating route's output is byte-identical to pre-extraction). Owns the per-request duplicate-`id` set and the ~50 abuse ceiling; the non-empty rule stays with each caller (an empty device snapshot is valid, an empty rating request is not). Imports the metric catalog to hard-reject unknown/coming-soon metrics in either `displayMetrics` or `thresholds` (the false-Perfect backstop).
- `errorEnvelope.js` — exports `errorBody(message, path?)` and `sendRouteError(res, err)` (the shared `UpstreamError → 502` / other → `500` catch mapping) so the `{ errors }` envelope never forks across routers. (The malformed-JSON `400`/`413` middleware in `server.js` is the other shared piece — any mounted router inherits it.)

### `src/server.js` + `src/middleware/`
- `server.js` — `createApp({ env = process.env, now, log })` builds the app; the module's default export is the production app (`createApp()`), with `createApp` attached for tests. `app.set('trust proxy', 1)` (one platform-edge hop: `req.ip` is the address the edge appended; a client-supplied leading `X-Forwarded-For` entry is ignored), `app.disable('x-powered-by')`, **no CORS** (the API has no browser client). On `/api/v1` only — `GET /health` is never limited — and **before** `express.json()`: the proxy self-check, then the per-client limiters `api-minute` (`RATE_LIMIT_PER_MINUTE`, default 120) and `api-hour` (`RATE_LIMIT_PER_HOUR`, default 1,000), plus `feedback-hour` on `/api/v1/feedback` (`RATE_LIMIT_FEEDBACK_PER_HOUR`, default 30) and `erase-hour` on `DELETE /api/v1/devices/:deviceId/data` only (`RATE_LIMIT_ERASE_PER_HOUR`, default 10).
- `middleware/rateLimit.js` — `createRateLimiter({ name, limit, windowMs, mode, now, log })`: fixed window, in memory (single replica; a restart resets counts). `RATE_LIMIT_MODE` = **`observe` by default** (logs the first over-limit request per window, never refuses); `enforce` answers `429` + `Retry-After` with the uniform envelope. Each window rollover logs its **count of distinct client keys** and over-limit requests. `createProxySelfCheck({ samples = 50 })` logs, for the first 50 API requests after boot, the `X-Forwarded-For` entry count and whether `req.ip` is private/loopback/link-local/CGNAT (a private `req.ip` = wrong hop count). **No log line carries an address.** Also exports `clientKeyFor` (IPv4 as-is, IPv4-mapped unwrapped, IPv6 → its /64; shared with the weather cache), `isPrivateAddress`, `rateLimitMode`, `readLimit` (positive integer from env — or `0` where the caller allows it — else the default).

### `src/weather/`
- `index.js` — public. Guards `process.env.API_KEY` (throws plain `Error` if missing), then fetch → parse → tags each hour with its `localDay` **and `localHour`** (via the time-boundary module) → returns `{ forecastStart, timezone, hours }`. Sends `timezone: 'auto'` in the upstream request — the only Meteosource mode that exposes the location IANA zone — and does not accept a timezone arg. Owns the Meteosource adapter selection and all API params.
- `metricCatalog.js` — the server-side source of truth for which metrics exist and which carry **live** data vs a **coming-soon** placeholder (`LIVE_METRICS`, `COMING_SOON_METRICS`, `isKnown`, `isAvailable`) **and each metric's kind** (`METRIC_KINDS`, `kindOf` → `numeric` / `flag` / `label`). `validateActivities` imports it to hard-reject a threshold/display on a non-live metric and a threshold whose shape cannot judge its metric (both false-Perfect guards — #27 found `[] > 8` passing every hour on the label-typed `moon`). Kept separate so the deferred `GET /api/v1/metrics` catalog route (future ADR — 0006 is the push ADR) can read the same source.
- `fetch.js` — calls the Meteosource `standard` REST endpoint (`/api/v1/standard/point`, the 7-day tier of the account's current plan — the path segment must match the subscription; `/free/` caps at 24h). Aborts the request after **`PROVIDER_TIMEOUT_MS` = 8000** (the timer covers the body read too). A timeout, network error, non-OK response or unparseable body all surface as `UpstreamError` so the route layer can map them to `502`.
- `parse.js` — normalises raw response to the unified hourly schema, capped at the `FORECAST_HOURS` ceiling (168) — fewer passes through; never fabricates hours. Throws `UpstreamError` if the provider returns no hourly data. `moon` is joined per hour from the adapter's per-day phase map (`moonPhaseByDay` × `localDate`) — each hour gets its own array; a day the map does not cover yields `[]`, never a carried-over phase. Returns `{ forecastStart, timezone, hours }`.
- `timeBoundary.js` — the locale/time sibling of the adapter. `tagLocalDays(hours, forecastStart, timezone)` tags each hour with an internal `localDay` key (the forecast location's calendar day) **and an internal `localHour` key** (0–23 in that zone) computed from the UTC instant via `Intl` with an explicit `timeZone`; both are internal and never reach the wire (`localHour` drives the time-of-day window filter and the night-stitch). Also exports `localDay`, `localHour`, `zonedWallTimeToUtcIso` (converts the provider's local wall-time returned under `timezone=auto` to a UTC-`Z` instant), `bucketDate(forecastStart, timezone, dayIndex)` — the calendar date a bucket's `dayIndex` refers to (date-of-day-0 + dayIndex), shared by the #6c digest's weekday labels and #6d's `bucket_date` dedup key — plus `dateOnlyString` (normalises a date-ish value, incl. the pg `DATE`-as-JS-`Date` driver shape, to `'YYYY-MM-DD'`) and `weekdayLabel` (short weekday of a `'YYYY-MM-DD'` string). The digest job's selection/marker logic runs entirely on these — do not hand-roll `Intl` calls or date-part reads outside this module.
- `adapters/meteosource.js` — extracts provider-specific fields. Returns `null` (via `?? null`) for absent `wind.speed`, `precipitation.total`, and `cloud_cover.total` rather than letting `undefined` propagate. A missing `uv_index` reads `0` at night (a true reading — the 2026-07-12 decode-bug fix) but `null` during full daylight or on a day without sun data (`sunByDay` from `daily.data[].astro.sun`, joined per local day in `parse.js`) — see the `uV` wire line. Extracts the top-level `timezone` — a payload with no zone, or one `Intl` does not know, throws `UpstreamError` (never a silent host-zone fallback); a payload with no hourly section reads as empty, which `parse.js` reports as `UpstreamError`. Converts the provider's local wall-time `forecastStart` to UTC-`Z` via that zone (`timezone=auto` returns local timestamps, so a blind `Z`-append would be wrong). Swap this file to change weather provider without touching parse logic. Moon phase is read from `daily.data[].astro.moon.phase` keyed on `daily.data[].day` (there is **no** top-level `astro` section — reading one was the #27 bug that shipped `moon: []` on every hour). Vendor API reference (endpoints, params, schema, refresh cadence) lives beside — not inside — the code: [`docs/API_documentation/meteosource/README.md`](docs/API_documentation/meteosource/README.md).
- `UpstreamError.js` — typed `Error` subclass (`name: 'UpstreamError'`) used to mark any provider-side failure (network, non-OK status, malformed payload, empty data). Route layer uses `instanceof` to map it to `502`.

### `src/decision/`
- `evaluateAll.js` — `evaluateAll(hours, activities)` over the **caller-supplied** activities. Bucketing happens **per activity** (inside the loop, not once outside) because the strategy depends on the activity's optional `window` (`bucketsForActivity`): no window → one bucket per `localDay`; same-day window (`startHour < endHour`) → calendar-day buckets filtered to `localHour ∈ [startHour, endHour)`; wrapped window (`startHour > endHour`) → **night-stitch** (`bucketNightWindow`) that pairs each evening with the next morning, drops the pre-horizon orphan morning, and indexes by the evening's day. Every bucket carries its global offset, so `evaluate()`'s slice-relative window is offset back to **global `hours[]` indices**. Result field order: `activityId`, `label`, `displayMetrics`, `days[]`; each day is `{ dayIndex, rating, (startIndex, endIndex, duration), score }` — `score` is assigned **last** in `toDay`, from the *same* bucket slice the rating used (window-filtered, night-stitched), so the wire key order holds on both the rated and the `rating`-`null` shape. **Seam:** `hours` must be pre-tagged with `localDay`/`localHour` (the route passes tagged hours); a guard in `evaluateAll` rejects untagged hours with a thrown error (they would otherwise collapse to one bucket silently).
- `decision_engine.js` — core logic: `evaluateHour`, `findLongestWindow`, `evaluate`. Reused **unchanged** — `evaluateAll` calls `evaluate()` over each bucket's hour-slice. `checkThreshold` treats `null`/`undefined` values as failing the threshold (absent data fails rather than silently passing via NaN coercion) and both bounds are **inclusive** (`value < min` / `value > max` fail, so a value *on* a bound passes). `findLongestWindow` uses strict `>` for tie-breaking, so on equal durations the earlier window wins. Do not import this directly from outside the module. It also exports `checkThreshold` **for `score.js` only** (same module) so the two cannot drift on the bound comparison.
- `score.js` — the [ADR-0011](docs/adr/0011-day-score.md) day score: `metricScore` (depth-in-band `0..100` — two-sided band linear `0` at either edge → `100` at the centre, one-sided **binary** `100` inside / `0` outside, flag `forbidTrue`, absent data `0`), `hourScore` (mean over the **thresholded** metrics only — display-only metrics never contribute; a failing `required` threshold scores `0` for that metric only and the hour still averages — the hour-turns-Bad snap belongs to the rating alone, ADR-0011 amendment), `dayScore` (mean over the bucket's window hours → round to nearest, **half-up** → clamp `1..100`; `null` on a zero-hour bucket). "Inside the band" is `checkThreshold` itself, never a re-derived comparison. Three NaN guards, because a `NaN` score serializes as `null` and would silently claim an empty bucket: an empty `thresholds` map scores `100` (nothing to judge — `evaluateHour` rates that hour Perfect, so the score must agree rather than divide by zero), a zero-width band (`min === max`) falls back to the one-sided binary rule (no centre to measure depth from), and a non-finite mean lands on the floor `1` (`checkThreshold` *passes* `NaN` — `NaN < min` and `NaN > max` are both false — so a `NaN` value reaches the mean; unreachable through the wire, but B2 says garbage data fails like absent data). The hour scores are deliberately **not** pre-rounded, so their fractional parts carry into the day mean. Nothing here is read by `evaluateHour`/`findLongestWindow` or by the push jobs — the **independence rule** (the false-Perfect firewall) is that the score is a derived display number beside the verdict, never a second verdict.

### `src/services/`
- `weatherCache.js` — the shared in-memory weather cache (#6c spec §6). `createWeatherCache({ getWeather, now, outsideBudgetPerHour, outsideConcurrency, missesPerClientPerHour, maxEntries, clientLimitMode, log })` factory for tests (limits default from env) + the production singleton `getCachedWeather(lat, lon, { origin = 'outside', allowStale = false, clientKey } = {})`. Key = lat/lon rounded to 2 dp (~1.1 km — nearby devices share entries), and the provider is called with the **same rounded** coordinates. **60-min TTL** (owner-confirmed Meteosource upstream cadence — [`docs/API_documentation/meteosource/README.md`](docs/API_documentation/meteosource/README.md)). Caches the **promise** so concurrent callers share one in-flight fetch. One instance for every consumer (`/rating`, device upsert, jobs) — do not build a second cache. Rules, all run lazily off `now` (no timers):
  - **Negative cache:** a provider failure blocks new calls for that cell for **60 s** (`NEGATIVE_TTL_MS`); callers inside it get the same error.
  - **`origin: 'outside'`** (the default, so a caller that passes nothing is limited) — each provider *miss* counts against a global hourly budget (`PROVIDER_OUTSIDE_BUDGET_PER_HOUR`, default 60) and a concurrency cap (`PROVIDER_OUTSIDE_CONCURRENCY`, default 8); with a `clientKey` (an address — IPv4, or IPv6 keyed on its /64) also against a per-client hourly miss limit (`PROVIDER_MISSES_PER_CLIENT_PER_HOUR`, default 20) that follows `RATE_LIMIT_MODE` (observe only logs). No `clientKey` = no per-client count. A cache hit or a join on an in-flight fetch is never counted.
  - **`origin: 'job'`** — never counted, never refused, **never served stale** (`allowStale` is ignored).
  - **Stale serving:** on a refusal or a failure, an outside caller with `allowStale` gets the cell's last good forecast, **unchanged**, if it is at most **6 h** old (`STALE_MAX_MS`) **and** its `forecastStart` falls on the location's current local day (`timeBoundary.localDay`); otherwise the call rejects — `UpstreamError` for a refusal, the original error for a failure.
  - **Size:** at most `WEATHER_CACHE_MAX_ENTRIES` cells (default 1,000); on each new cell, idle entries whose last good forecast is past the 6 h ceiling (or that never had one) are swept — a cell inside its 60 s negative window is kept — then the oldest idle entry is evicted; a removed entry's last good forecast goes with it. `PROVIDER_OUTSIDE_BUDGET_PER_HOUR=0` is accepted (all outside misses refused).

### `src/db.js`
- Lazy `pg` pool over `DATABASE_URL` (requiring the module never opens a connection — only the first query does; `connectionTimeoutMillis` 5000, `idleTimeoutMillis` 30000, `statement_timeout` 30000 (server-side), `query_timeout` 35000 (client-side), so every query settles; a pool `error` listener logs an idle client's error instead of letting it throw), `query` passthrough, idempotent `initDb()` creating the `devices` (`apns_token` nullable — `NULL` = deactivated; a re-runnable `ALTER … DROP NOT NULL` converts the pre-ADR-0010 live table on boot), `notification_state` (its `ON DELETE CASCADE` is harmless — device rows are deleted only by the erase route, whose statement deletes these rows itself, ADR-0010), and `suggestions` (beta feedback inbox — deliberately **no** FK to devices; its `kind` column — `suggestion`/`liked`, `NOT NULL DEFAULT 'suggestion'` with a CHECK — is added by a re-runnable `ADD COLUMN IF NOT EXISTS` that backfills existing rows as `suggestion`) tables plus the feedback rate-limit index. After `notification_state` exists it adds `devices.token_last_ok_at` (`ADD COLUMN IF NOT EXISTS … TIMESTAMPTZ`) and runs its re-runnable backfill (see [Job limits](#job-limits-both-passes)). All server-side state; `/rating` and `GET /health` never touch it.

### `src/notifications/`
- `apns.js` — the APNs seam; `apns2` is imported nowhere else (provider-specifics stop at the boundary). `createPushSender({ transport, host? })` for tests + the production `sendPush(apnsToken, { title, body, payload })`; the real transport is built lazily from env on first send (`buildApnsConfig`: `APNS_KEY` = `.p8` PEM **content**, `\n`-escape tolerant; `APNS_KEY_ID`; `APNS_TEAM_ID`; topic from optional `APNS_TOPIC`, defaulting to **`com.timeit.app.dev`** — the topic must equal the installed app's bundle ID, and the un-suffixed `com.timeit.app` belongs to another Apple account (the `.dev` rename shipped 2026-08-19 — record: [archived ship-loop roadmap item 4](docs/issues/completed/roadmap-2026-08-ship-loop.md)); sandbox host unless `NODE_ENV === 'production'`). APNs `Unregistered` (either host) and `BadDeviceToken` (**production host only** — `host` defaults to the transport's own; on the sandbox host it is rethrown as a plain error and nothing is blanked) → typed `StaleTokenError` so callers blank the row's token (never-erase rule, ADR-0010 — the row itself is kept).

### `src/jobs/`
- `index.js` — `startJobs({ schedule?, weatherCache?, jobFactories?, env?, fetchHeartbeat? })`: `node-cron` `0 * * * *` with `{ noOverlap: true }` wiring both push jobs to the production dependencies (shared cache, real db, APNs singleton). Both jobs read weather through `jobWeather(cache)`, which always calls the cache as `{ origin: 'job' }` — uncounted by the outside budget, fresh-only. One tick runs the digest pass then the detector pass sequentially, each with its own catch (a digest wipeout never skips the detector) — sharing the 60-min weather cache means both passes cost one provider call per location. Each tick creates a fresh `createTickBudget()` (exported; `JOB_TICK_CELL_BUDGET`) passed to both passes, logs one stats line per pass and, after a healthy tick, calls the optional `HEARTBEAT_URL` (see [Job limits](#job-limits-both-passes)). Called by `app.js` **after** `listen`, on the single always-on replica.
- `dailyDigest.js` — `createDailyDigestJob({ db, getWeather, evaluateAll, sendPush, now, rowLimit })` → `runDigestPass({ budget })` → pass stats. Selection, dedup, composition, and stale-token handling as described in the [Push path](#push-path--device-registration-daily-digest-perfect-window-detector-issues-6c6d) section; per-device try/catch so one failure never stops a pass.
- `perfectWindowDetector.js` — `createPerfectWindowDetectorJob({ db, getWeather, evaluateAll, sendPush, now, rowLimit })` → `runDetectorPass({ budget })` → pass stats. Bucket-keyed dedup (insert-first `ON CONFLICT DO NOTHING`, push only on actual insert), buckets 0–1, ended-window skip **before** the insert, end-of-pass pruning — see the Push path section for the full contract. `bucket_date` derivation goes through `timeBoundary.bucketDate` only.
- `labels.js` — `hourLabel`/`rangeLabel`, the clock-label copy shared by both jobs (the server-side twin of the iOS `RangeText` — ADR-0007 mirror, pinned by the shared table `tests/fixtures/clock-labels.json` on both sides). Known cosmetic limitation: half-hour zones (e.g. Asia/Kolkata +05:30) render the `ha`-style labels :30 off (the iOS mirror shares it). Also the server-only push-copy bounds: `pushLabel` (≤ 40 code points, `…`) and `boundedBody` (≤ 1,500 characters, `+ N more`).

---

## Activity object shape (request body)

Activities are **caller-supplied** ([ADR-0005](docs/adr/0005-custom-activity-request-schema.md)) — the engine holds no list. Each activity in the request `activities[]` must have:

```js
{
  id:             "client-stable-string", // unique within the request; echoed as activityId
  label:          "Human Label",
  displayMetrics: ["temp", "windSpeed"],  // ordered render superset; thresholds.keys ⊆ this
  thresholds: {
    temp:      { min: 15, max: 35, required: true  },
    windSpeed: {          max: 15, required: false },
    dustAlert: { type: "flag", forbidTrue: true, required: true },
  },
  window: { startHour: 22, endHour: 2 },  // OPTIONAL local-hour window; wrap = nocturnal
}
```

Threshold rules:
- Numeric fields: `min`, `max`, `required` — omit whichever bound is unconstrained (but at least one bound is mandatory).
- Boolean fields: `type: "flag"`, `forbidTrue: true` — fails the hour when the field is `true`.
- `required: true` → failing makes the hour **Bad**. `required: false` → failing makes it **Good** instead of **Perfect**. `required` is mandatory on every threshold.
- Only **live** metrics may be thresholded or displayed; a coming-soon/unknown metric is a hard `400` (see metric catalog).

The shape is enforced at the route boundary by `validateRatingRequest`; the engine assumes a valid body.

---

## Pending / placeholder data

Several hourly fields are hardcoded in `parse.js` pending real data sources. These are the **coming-soon** metrics in `metricCatalog.js`: because a threshold against placeholder data would pass trivially (a silent false **Perfect**), `validateRatingRequest` **hard-rejects** any request that thresholds *or* displays one of them (`400`). They still appear in the `hours[]` wire shape as placeholders for the timeline. Each becomes live (and request-usable) when its adapter lands:

| Field | Value | Blocked on |
|---|---|---|
| `douglasScale` | `0` | Issue #7 (Meteosource marine tier) |
| `swellHeight` | `0` | Issue #7 |
| `swellLength` | `0` | Issue #7 |
| `seaWarning` | `false` | UAE maritime authority API — no source identified |
| `darkness` | `0` | Astronomy data source — not Meteosource |
| `tide` | `0` | Separate tidal API — deferred |

---

## Tests

```
npm test
```

- `tests/decision/decision_engine.test.js` — unit tests for core **Window** logic. Covers midnight crossover, single-hour windows, no qualifying hours, Perfect-preferred-over-Good, last-element runs. Also covers the B2 null-guard (`null`/`undefined` values fail thresholds) and the strict-`>` tie-break (earlier window wins).
- `tests/decision/evaluateAll.test.js` — multi-activity evaluation over **caller-supplied** activities; verifies one result per activity in request order, per-activity `days[]` shape, dense contiguous `dayIndex`, the null-day convention, that per-day window indices are **global** (a qualifying window on day ≥1 catches a missing per-day offset), and the time-of-day window paths: same-day `[startHour,endHour)` filtering (in- vs out-of-window failures), the wrapped **night-stitch** (hand-verified global indices across midnight), per-activity `days.length` (diurnal vs nocturnal in one call), and the dropped orphan morning. Every day assertion carries its hand-computed `score`; plus the ADR-0011 block — `score` present and in range on every day of four activities, `score` last in key order on both day shapes, an optional breach degrading smoothly where the rating snaps to Good, a **nocturnal** bucket scoring its stitched hours (different values either side of midnight, so both wrong slices — the whole calendar day and the evening pair alone — read different numbers), two **mixed-hours** days (diurnal and nocturnal) pinning that the mean is over the **whole bucket** and not the rated window, with fractional hour scores chosen so pre-rounding them lands on a different integer (three distinct candidate answers per test, hand-derived in the comments), the **null rule** on the one reachable zero-hour bucket (a same-day window already past a partial day-0 — contrasted with the clamped `1`), and the **independence rule** (a near-edge score that must not move the verdict).
- `tests/decision/score.test.js` — the ADR-0011 formula, driven case-by-case off the **shared worked-example table** `tests/fixtures/day-score-examples.json` (the `clock-labels.json` mold, ADR-0007 — the iOS score mirror that once transcribed it was deleted 2026-10-01, ADR-0007 mirror #4, so the server suite alone reads it; every `expected` there is hand-derived with its arithmetic in a `derivation` field, never generated from this code). Covers the per-metric depth cases (two-sided centre/inside/**edge**/outside, one-sided both directions incl. the inclusive bound, flag, null value, zero-width band), the hour cases (required-miss and null-on-required scoring that metric `0` while the hour still averages — plus an explicit pin that a required miss beside a passing optional metric scores the mean, not `0` — optional miss, display-only exclusion, three-metric mean, empty `thresholds`), the day cases (mean → **half-up** round → clamp, all-zero → `1`, empty window → `null`), and the fixture's own shape (every case named, with an `expected` and a `derivation`). Plus the **NaN firewall** — a `NaN` score would serialize as `null` and silently break the null rule, so three specific inputs are pinned to land on `null`-or-integer-`1..100` instead: an empty `thresholds` map, a zero-width band (`min === max`, both inside and outside), and a literal `NaN` metric value (which `checkThreshold` *passes* — `NaN < min` and `NaN > max` are both false — and which therefore reaches the mean and hits `dayScore`'s non-finite guard, scoring the floor like absent data does under B2). The guard's placement in `dayScore` rather than `hourScore` is pinned too.
- `tests/weather/metricCatalog.test.js` — pins the live vs coming-soon metric sets, disjointness, `isKnown`/`isAvailable`, and that every known metric has exactly one kind (`kindOf`).
- `tests/routes/validateRatingRequest.test.js` — the full ADR-0005 §6 rejection set (lat/lon range, activities array + abuse ceiling, id/label, displayMetrics, subset invariant, unknown/coming-soon metrics in both lists, threshold-kind mismatches (min/max on `moon`/a flag, flag on a numeric — #27), numeric `min>max`/bound-less, missing `required`, `requireTrue`, window hour bounds + `startHour===endHour`) plus the atomic-collect/structured-shape contract and valid happy cases (wrapped window, flag, show-but-don't-judge), and a 2,000-character label accepted (no `/rating` label cap). Unchanged by the #6c `validateActivities` extraction — it doubles as the refactor's tripwire.
- `tests/routes/devices.test.js` — DI-fake tests for the device routes (stateful fake db in the pg row shape): upsert happy path (204, row shape, server-resolved timezone), **empty-`[]` upsert → 204** (dormant snapshot), last-write-wins with `last_digest_date` preserved, the 2 dp home-rounding pin (stored values AND the timezone lookup see the rounded coords; marker preserved across it), validation 400s incl. the shared-rule paths/messages, validation-before-provider, `502` on provider failure, DELETE-as-deactivate (token blanked + row/activities/marker kept, idempotent, unknown id creates no row, non-UUID id → 204 with no query) and re-opt-in restoring a token into the same row. The route's own caps: UUID `deviceId` in either case, 64–200 hex token, `id` ≤ 128 / `label` ≤ 500 with at-cap acceptance, NUL anywhere in the snapshot (values, nested values, keys) → 400 at its path, including inside a 20,000-deep nested array (the scan uses no recursion). `token_last_ok_at` survives a re-upsert with a changed token (the upsert never names it). Token uniqueness (a second deviceId claiming a token leaves one tokened row, the other row kept; the statement and its params are checked). The per-IP new-row limit (11th new id from one address refused with 429 before any provider call, a re-upsert and another address not counted, hourly reset, a `502` still uses the slot, observe accepts and logs without an address) and the PUT order (new-row check → cached lookup with `{ allowStale: true, clientKey }` → token release → upsert). The erase route, with the fake db holding all three tables: it asserts the erase statement's text and its spellings array (as sent / lowercase / UPPERCASE, de-duplicated) and applies the `ANY` list as exact, case-sensitive membership, so a wrong statement fails; the id's rows go from all three tables while another id's rows stay (in any case); an uppercase-stored row is erased by a lowercase request and the reverse, and a mixed-case id erases its own exact rows; unknown id → 204 unchanged; non-UUID → 400 envelope with no query; a db failure → 500 with every row kept; no weather call; the deactivating `DELETE` still issues its exact statement and keeps the other tables; a PUT after an erase is a fresh row that counts against the new-row limit.
- `tests/routes/feedback.test.js` — DI-fake tests for the feedback route (stateful fake db): happy path (204 no body, full row shape incl. `kind`, message trimmed), `kind` (`liked`/`suggestion` stored; **absent → `suggestion`**, the build-7/8 compatibility pin; unknown/non-string/`null` → 400 at `path: kind`, collected atomically with the other fields), per-field validation 400s incl. length caps with exact-boundary acceptance, whitespace-only message rejection, atomic collection, validation-before-db, the 20-per-rolling-24h ceiling (429 envelope + a real 20-accepted-then-21st-rejected sequence + the ceiling shared across kinds + 20 parallel posts at count 19 store exactly one row + the check and the insert are one statement — the fake applies the conditional insert in one step), a NUL in any string field → 400 at that field before any query, db failure → 500 envelope.
- `tests/services/weatherCache.test.js` — TTL expiry with a fake clock, 2-dp key sharing/splitting, concurrent in-flight dedupe, a failure is never cached as a value (retried after the negative-cache window).
- `tests/services/weatherCacheLimits.test.js` — fake provider + fake clock: callers 0.004° apart share one call and the provider gets the rounded coords; the 60 s negative cache (no second call, jobs included; a non-provider error keeps its type); the outside budget (61st miss refused while a job fetches a new cell, hourly reset, a refusal served stale); the concurrency cap (9th refused, jobs and joins uncapped, slots released); the per-client miss limit (21st from one address refused under enforce, another address not, one IPv6 /64 = one bucket, observe only logs — no address in any line); the no-options call (works, never throws synchronously, counts as outside; key-less callers skip the per-client count, the global budget still applies); stale at 5 h 59 m but not 6 h 01 m, not across the location's local midnight, returned unchanged; a job never gets stale (direct, inside the negative window, or joined to an outside caller's failing fetch); the entry cap and the 6 h sweep.
- `tests/middleware/rateLimit.test.js` — `clientKeyFor` (IPv4, mapped IPv4, IPv6 /64 however written, no address → `null`), `isPrivateAddress` ranges, `rateLimitMode` (observe unless `enforce`), `readLimit` fallbacks.
- `tests/server/edge.test.js` — `createApp` with an injected clock/logger: no `X-Powered-By`, no `Access-Control-Allow-Origin` (incl. preflight), default observe, observe never 429s but logs, enforce 429 envelope + `Retry-After` on the 121st request in a minute, per-client keys from the last `X-Forwarded-For` hop (a spoofed leading entry ignored), env-tunable hourly limit, feedback 30/h, erase 10/h by default (env-tunable, observe logs, the deactivating `DELETE` and other routes not counted), `/health` never limited, the self-check line counts entries without any address and stops after 50, window summaries count distinct keys.
- `tests/server/providerPayload.test.js` — through the real route and weather module (only `fetch` faked): a non-JSON body, a payload with no `timezone`, and one with no hourly section all answer `502`, never `500`.
- `tests/server/build11Wire.test.js` — the request bodies the shipped iOS client builds (`tests/fixtures/build11-wire/`, derived from the app's encoders: uppercase UUID ids, free-text label, same-day + wrapped windows, flag + numeric thresholds, full-precision coords, 64-char lowercase hex token, the dormant `[]` snapshot, feedback with and without `kind`) through the real routers behind the default limiter, a real cache over a fake provider and a fake db → `200` / `204`; plus an erase by the uppercase device id (one statement, spellings `[as sent, lowercase]`, no provider call). Every server change keeps it green.
- `tests/jobs/jobsWiring.test.js` — both jobs get a weather function that calls the cache with exactly `{ origin: 'job' }` (whatever it is passed); through a real cache a job read fetches with a zero outside budget and rejects rather than taking stale data; a source pin on the singleton default.
- `tests/server/ratingCache.test.js` — `/rating` composed with a real cache around a spy provider: two identical POSTs = one provider call, identical bodies; plus a structural pin that `server.js` wires `getCachedWeather` in.
- `tests/db/initDb.test.js` — `initDb` over a mocked `pg` Pool `query`: the `token_last_ok_at` `ADD COLUMN IF NOT EXISTS`, a second run issuing the same statements; the backfill statement matched exactly, then evaluated — a digest marker before the `2026-12-02` cut-off proven, a marker on or after it left `NULL`, a row with only a `notification_state` row left `NULL`, never-pushed and token-less rows left `NULL`, a set value untouched, a second run changes nothing.
- `tests/notifications/apns.test.js` — seam contract with a stubbed transport (`Unregistered`/`BadDeviceToken` → `StaleTokenError` on the production host; on the sandbox host — or a transport with no host — `BadDeviceToken` rethrown as-is while `Unregistered` stays stale; the transport's own host is read; other errors rethrown) and the pure env→config mapping (topic, host by `NODE_ENV`, `\n` normalisation, missing-var throws).
- `tests/jobs/dailyDigest.test.js` — fake clock/db/weather/apns: cross-zone 6am selection (Dubai vs Toronto fire on different passes), catch-up band (7–11 delivers once; past noon skips), sent-today suppression **with the fake db returning a real `Date` object** (the pg driver shape — pins the §7 type trap), per-device error isolation, dormant-`[]` snapshot never evaluated (filtered in SQL), no-qualifying → no push + marker untouched, copy composition (diurnal `7–10am`, nocturnal `tonight 10pm–2am` from the snapshot's window, Good, combined sections, 8-bucket tail-day Perfect appears, 6-bucket nocturnal never over-indexes, bucket 1 never surfaces), `StaleTokenError` → token blanked + row kept + marker left unset + warning logged, deactivated (token-less) rows never selected (no weather call, no push). Claim before send: two concurrent passes that both read the unmarked row send one digest; a failing marker write sends nothing; an APNs error response restores the previous marker and the next hour in the band delivers (and records `token_last_ok_at`), while a send with no APNs answer keeps the claim; a non-stale APNs error's log line carries the reason, the status and a device-id prefix but never the token, the copy or the full device id, and a send with no APNs answer logs the error's class name and `code` (errors shaped like `apns2`'s `ApnsError` and undici's timeout error, from `tests/jobs/fakeApnsErrors.js`).
- `tests/jobs/labels.test.js` — pins `hourLabel`/`rangeLabel` against the **shared clock-label table** (`tests/fixtures/clock-labels.json`) — the same fixture the iOS `RangeTextTests` reads, so the ADR-0007 label mirror is bound by one file, not two coincidentally-agreeing tables. Plus the push-copy bounds: `pushLabel` at/over 40 by code point (an emoji never split), `boundedBody` keeping `+ N more` inside the limit.
- `tests/jobs/fakeDevicesSelect.js` (helper, not a test file) — the job fakes' answer to the pass SELECTs, the `token_last_ok_at` UPDATEs and the digest's claim and restore UPDATEs: each statement checked clause by clause (the marker statements matched exactly, their parameters type-checked), then evaluated (filter, `NULLS LAST` order, `LIMIT`; the claim's `IS NULL OR <` condition), so a statement missing a clause throws.
- `tests/jobs/fakeApnsErrors.js` (helper) — send errors shaped like `apns2`'s `ApnsError` (status, reason, the refused notification) and like a timeout, plus a console capture through `util.format`.
- `tests/jobs/jobsTick.test.js` — the hourly tick: scheduled with `{ noOverlap: true }`; one stats line per pass; no heartbeat when `HEARTBEAT_URL` is unset, when a pass threw, hit the budget, or half the attempted operations failed (incl. 100 rows selected, 10 sends, 10 failed); a heartbeat just under half, when every send came back stale, and with zero attempts; one GET with an abort signal when healthy (a zero-row pass included); a real digest pass stuck in a send that never settles trips the 45-minute watchdog (fake timers — not a millisecond before), logs `job pass timed out`, sends no heartbeat, and the next tick runs and beats; a heartbeat that never answers aborted at exactly 5 s (fake timers) without failing the tick; non-OK or rejecting heartbeats logged without the URL.
- `tests/db/pool.test.js` — over a captured `pg` Pool (its `query` replaced): an `error` emitted on the pool is logged and does not throw; the 5 s connection and 30 s idle timeouts; the 30 s `statement_timeout` and 35 s `query_timeout`.
- `tests/jobs/jobLimits.test.js` — both passes: a dormant device costs no weather call and is counted; the row limit applied in SQL order (proven first, then latest `updated_at`; `LIMIT` param; one `job budget reached` line) and its 2,000 / env default; budget 1 with 3 cells reads the proven cell without drawing on it and skips the second never-proven cell; a repeated cell is a free hit; the budget shared across the digest and detector passes of one tick; with the budget exhausted by never-proven digest-band rows, proven rows in the detector pass are still read; a never-proven row in a cell a proven row already read costs nothing; budget 0 (`JOB_TICK_CELL_BUDGET=0` accepted) still reads proven rows and no fresh never-proven cells; a row whose `activities` is not a JSON array is skipped and the pass continues (the fake models the `CASE` guard and projects only the selected columns); `startJobs` handing each tick one fresh budget for both passes (`JOB_TICK_CELL_BUDGET`, default 500); an accepted push sets `token_last_ok_at`, a stale one does not; 6 of 10 stale sends → 5 blanked, then the breaker (one alarm), and a minority of stale sends all blanked; a 300-character label → a bounded detector title and a ≤ 1,500-character digest ending `+ N more`; the stats shape.
- `tests/jobs/perfectWindowDetector.test.js` — fake clock/apns + a **stateful** fake db (the `notification_state` set survives across passes, so re-run tests exercise real dedup semantics). Covers: first Perfect → one push + one state row; same-forecast re-run → nothing; the **re-based `forecastStart` regression** (the old `startIndex`-dedup bug — same real-world window, shifted indices, no re-alert); Good-only → nothing + no key consumed, later upgrade → push; buckets 0+1 both alert, bucket 2 never; ended window skipped before the insert (exact-boundary `endIndex` exclusivity pinned); ongoing → `"Now until 10am"`; a non-stale APNs error's log line carries the reason, the status and a device-id prefix but never the token, the copy or the full device id, and a send with no APNs answer logs the error's class name and `code`; nocturnal evening-keyed `bucket_date` + `"Tonight"` copy; the **morning-tail trap** (a Perfect window entirely after midnight keys on the evening's date; cross-midnight jitter neither re-alerts nor consumes the next night's key); two activities → independent rows; insert-conflict race → no duplicate push; pruning (strict `<` today − 2); `StaleTokenError` → device deactivated mid-pass (token blanked, row + its `notification_state` rows kept, warning logged, remaining alerts stopped); deactivated (token-less) rows never selected (no weather call, no key consumed); per-device isolation; dormant-`[]` snapshot never evaluated (filtered in SQL).
- `tests/weather/timeBoundary.test.js` — unit tests for the time-boundary module. Tags hours with `localDay` **and `localHour`** against the ADR-0003 worked example (164 hours from `2026-06-19T12:00:00Z`, `Asia/Dubai` → 8 buckets of 8/24×6/12); the UTC-instant landmine guard (host timezone must not shift buckets); `zonedWallTimeToUtcIso` (local wall-time → UTC-`Z`, no millis, idempotent on already-zoned input); `bucketDate` (date-of-day-0 + dayIndex, month/year rollover); and `dateOnlyString`/`weekdayLabel` (the §7 pg-`DATE` trap pin + weekday labels).
- `tests/weather/adapter.test.js` — unit tests for the Meteosource adapter. Per-field coverage: `windSpeed`/`rainFall`/`cloudCover` returning `null` when the upstream payload omits the source field; the `timezone` extractor (and its `UpstreamError` on a missing, empty, non-string or unknown zone); `extractHours` tolerating a missing hourly section; `forecastStart` converting the provider's local wall-time to UTC-`Z` via the zone (idempotent on already-UTC-`Z`); `moonPhaseByDay` reading the daily astro section (live shape, snake_case → label, missing days skipped, the old top-level `astro` shape yields nothing) and `localDate` as its join key.
- `tests/weather/parse.test.js` — unit tests for `parseWeather`. Covers the 168-hour ceiling slice (and pass-through of a smaller provider count), `timezone` passthrough, the `UpstreamError` on empty hourly data, per-hour `moon` array isolation, the per-day moon spread (day rollover, uncovered day → `[]`), placeholder defaults, and a contract pin on the per-hour key order (no `hour`).
- `tests/weather/fetch.test.js` — unit tests for `fetchWeather`. Wraps network failures, non-OK responses and an unparseable body as `UpstreamError`; a stalled provider rejects with `UpstreamError` exactly at the 8 s timeout (fake timers).
- `tests/weather/getWeather.test.js` — unit tests for the public `getWeather`. Includes the `API_KEY` guard, confirmation that it sends `timezone=auto` and targets the `standard` endpoint, that it surfaces `timezone` plus an internal `localDay` per hour, and the #27 tripwire: from a live-shaped payload every hour carries a non-empty `moon` (a LIVE metric must actually be populated).
- `tests/server/health.test.js` — 1 test: `GET /health` returns `200` with `status: ok`.
- `tests/server/railwayConfig.test.js` — `railway.json` parses; every watch pattern names a path that exists; the start command equals `package.json`'s `start` script and runs `package.json`'s `main`; the health-check path answers `200` from the real app.
- `tests/server/appEntry.test.js` — the `app.js` entry point with a fake process and injected exit: both crash handlers registered; an uncaught exception logs and requests exit `1`; an unhandled rejection logs and does not exit; a failed `initDb` still exits `1` without listening; and (in a child process, no `.env`, a closed database port) requiring `app.js` opens no listener and adds no handlers to the real process.
- `tests/server/rating.test.js` — integration tests for the `POST` route. Uses the `createRatingRouter({ getWeather })` factory to inject a fake provider (the real engine runs) — no live API calls and no `require.cache` patching. Covers body-validation 400s (structured `errors[]`, atomic rejection, **validation-before-getWeather**), the day-bucketed response shape (top-level `timezone` + per-hour `index` with `localDay`/`localHour` stripped and `hour` dropped + per-activity `days[]` echoing the request), the null-day wire convention, a partial-day-0 fixture (variable-length buckets + non-24 global offset), a **nocturnal night-stitch** fixture (per-activity `days.length` at the wire), the uniform `{ errors }` envelope on `UpstreamError → 502` and generic `Error → 500`, the ignored stray `timezone` body field, and the cache options the route passes (`{ allowStale: true, clientKey: req.ip }`). Includes a golden snapshot test pinning the full response shape, request-order activity array, per-object key order, and global window indices against the documented contract — with `score` last on a rated day **and** on a `rating`-`null` day (both day shapes in the one golden test).

---

## Running the server

```
npm run dev        # nodemon — auto-restarts on file save (development)
npm start          # node app.js (production)
```

`GET /health` — liveness check (used by Railway; deliberately DB-independent).
`POST /api/v1/rating` — body `{ lat, lon, activities[] }`; returns the 7-day forecast + per-day ratings for the supplied activities.
`PUT`/`DELETE /api/v1/devices/:deviceId` — push-path snapshot registration/opt-out (see the Push path section).
`DELETE /api/v1/devices/:deviceId/data` — erase every row for that install (see the Push path section).
`POST /api/v1/feedback` — beta suggestion inbox (see the Beta feedback section). Example:

```
curl -X POST localhost:3000/api/v1/rating -H 'Content-Type: application/json' \
  -d '{"lat":25.1627,"lon":55.2077,"activities":[{"id":"vb","label":"Volleyball","displayMetrics":["temp"],"thresholds":{"temp":{"min":15,"max":35,"required":true}}}]}'
```

Requires `.env` with `API_KEY=<meteosource key>`, **`DATABASE_URL=<postgres>`** (since #6c, `app.js` runs `initDb()` before `listen` and exits non-zero if it fails — local dev needs a reachable Postgres), and optionally `PORT=3000`. Traffic limits are env-tunable, all optional with built-in defaults: `RATE_LIMIT_MODE` (`observe` | `enforce`), `RATE_LIMIT_PER_MINUTE`, `RATE_LIMIT_PER_HOUR`, `RATE_LIMIT_FEEDBACK_PER_HOUR`, `RATE_LIMIT_ERASE_PER_HOUR`, `PROVIDER_OUTSIDE_BUDGET_PER_HOUR`, `PROVIDER_OUTSIDE_CONCURRENCY`, `PROVIDER_MISSES_PER_CLIENT_PER_HOUR`, `WEATHER_CACHE_MAX_ENTRIES`, `DEVICE_NEW_ROWS_PER_HOUR`, `JOB_PASS_ROW_LIMIT`, `JOB_TICK_CELL_BUDGET`. Optional `HEARTBEAT_URL`: the job tick's dead-man heartbeat (unset = no call). The APNs vars (`APNS_KEY` PEM content, `APNS_KEY_ID`, `APNS_TEAM_ID`, optional `APNS_TOPIC`) are needed only when a push is actually sent — the seam builds its client lazily on first send. See `.env.example`.

## CLI (development only)

`cli.js` at the root hits the live Meteosource API and prints a single-activity evaluation as JSON:

```
node cli.js | python3 -m json.tool
```

Requires `.env` with `API_KEY=<meteosource key>`.

---

## Agent workflow rules (owner-adopted from the 2026-10-01 session retro)

- **Stale owner gates:** a `SessionStart` hook (`.claude/hooks/owner-gates.sh`) prints every doc line still waiting on an owner action. Read it, compare its dates to today, and surface anything stale to the owner unprompted — approvals sitting silently for days/weeks are the project's proven bottleneck.
- **Owner decisions ship as one artifact page:** a screenshot per frame/surface, a one-line ask each, priority order. Never ask the owner to rule via node-ids or doc pointers. **The page is interactive and paginated (owner, 2026-11-13 / 2026-11-15):** one question per view with Next/Back (never a scroll through several questions), the owner clicks an option per decision, can add a note to each decision (and a general note when none is picked), and the page ends with a copy-and-paste reply box assembling every choice and note — fixed height, scrolls inside, never grows over the footer. Plain words on every page.
- **Figma inventory is live-only:** any claim about what the Figma file currently contains comes from a live enumerate (pages + row headers), never from `docs/design/FIGMA.md` — that doc carries addresses and gate state, not inventory. Diff what you find against it and record drifts in the same pass. Corollary: never restate countable or positional canvas facts (frame counts, x-positions) in docs — link the page.
- **Build number is a step, not a hope:** any commit intended for the next TestFlight build bumps `CURRENT_PROJECT_VERSION` in the same commit; after any owner upload, ask what build number App Store Connect assigned and sync `project.pbxproj` the same session.
- **A status/gate change is never a one-file edit:** the ROADMAP row, the STATUS snapshot, and (for design gates) the FIGMA.md gate state land in the same commit, unprompted.
- **Doc-only batches auto-commit:** changes under `docs/` are committed and pushed without asking — one batch per owner ruling (durable owner authorization, 2026-10-01).
- **Check MCP auth before spawning:** before dispatching any agent that needs an MCP surface (Figma etc.), confirm the server is connected in this session; if not, ask the owner to run `/mcp` first — a blind spawn burns the whole agent run.
- **Owner communication:** lead with the action list — who does what, today — in few words; detail only on request. Call a mock surface a **"screen"**, never a "phone" (owner, 2026-11-01). The owner's multi-agent design edit pipeline is the global skill `edit-loop` (`~/.claude/skills/edit-loop`): Sonnet proposers → Opus judge → orchestrator review → owner approval.
- **The orchestrator never runs the hands-on checks itself (owner rule, 2026-10-30):** Figma enumerates, screenshots, access probes, and test-suite runs are delegated — Opus implements, a Sonnet verifier re-enumerates/screenshots/runs suites and reports node IDs + evidence, the orchestrator judges the reports and builds the owner page. Spawn the verifier; do not call `use_figma` or `xcodebuild` from the orchestrating session. Delegation ladder (owner, 2026-10-30): small bounded tasks → Sonnet (including small Figma fixes with exact node IDs); diligence-heavy judgement → the orchestrator; decisions needing advice → a brief Opus consult.

---

## Current status & build order

This file describes the code **as it exists** and carries no per-issue status. Per-item status, the ship order, and deferrals live in [`docs/issues/ROADMAP.md`](docs/issues/ROADMAP.md) (the single home); the now/next/blocked snapshot lives in [`docs/STATUS.md`](docs/STATUS.md).
