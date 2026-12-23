# Runbook — operating the time-it server

What to do, step by step, when you deploy, undo a deploy, or something in production stops working. The server runs on Railway as one always-on service in a US region, with a Postgres 18 database beside it. The database has no public address. Code facts (routes, env var names, log lines) come from [`CLAUDE.md`](../CLAUDE.md); current status lives in [`STATUS.md`](STATUS.md). Every service variable the server reads is listed, with its default where it has one, in [`.env.example`](../.env.example).

Anything marked **(confirm against the hosting dashboard)** is a step whose exact button or menu this doc cannot know. Check it in Railway the first time and fix the wording here.

---

## 1. How a deploy happens

- A push to `main` on GitHub triggers a new Railway deploy of the server, once the tests pass (see "Wait for CI" below) and only if the push changes a watched path. There is no manual deploy step.
- GitHub Actions runs three server jobs on Node 22 for every push to `main` and every pull request (`.github/workflows/ci.yml`): `npm test` (fakes only), a **boot smoke** that starts `node app.js` twice against a throwaway PostgreSQL 18 and does a feedback-then-erase round trip through HTTP, and `npm run test:pg` (the server's SQL against that PostgreSQL). None of them uses a real key.
- A separate iOS workflow (`.github/workflows/ios.yml`) builds the app and runs its unit tests on a GitHub macOS runner with Xcode 27.2, only when a push or pull request changes `ios/`. The UI tests run only when started by hand (GitHub → Actions → iOS → Run workflow).
- A third workflow (`.github/workflows/backlog.yml`) checks the product backlog (`python3 tools/post_release_export.py --check` and the tool's own tests) when a push or pull request changes `docs/post-release/` or the tool, and once a day. It is one of the GitHub checks "Wait for CI" waits for, so a push that changes both the backlog and a watched server path deploys only when the backlog check also passes.
- The service's deploy settings live in `railway.json` at the repo root, and that file wins over the dashboard. It sets:
  - the start command `node app.js`;
  - **watch paths**: only a push that changes `src/`, `app.js`, `package.json`, `package-lock.json` or `railway.json` redeploys. A push that touches only docs or the iOS app does not;
  - a **health check** on `/health` with a 120-second limit. A new deploy that never answers it fails, and the previous deploy keeps serving;
  - **restart on failure**, up to 10 retries.
- The service runs **one replica**. That is set in the dashboard, not in `railway.json`, and must stay at one: two copies would send duplicate pushes.
- **"Wait for CI"** is a dashboard switch, not part of `railway.json`. It is **on** (as of 2026-12-02): Railway deploys a push only after the GitHub checks on that commit pass, and a push whose checks fail never deploys. That covers the three server jobs above, and the iOS job too when the same push also changes `ios/` **(confirm against the hosting dashboard)**.
- The server's Node version is pinned to 22.x in `package.json` (`engines`), so Railway builds on the same major version CI tests.
- A stop signal (a deploy or restart) lets a job tick that is already running finish, for up to `SHUTDOWN_DRAIN_SECONDS` (default 30). Railway only waits as long as the service's draining time (`RAILWAY_DEPLOYMENT_DRAINING_SECONDS`, 0 by default), so that variable must be set to at least the same number of seconds in the dashboard for the wait to take effect; unset, the process is stopped at once, as before.
- A deploy restarts the process. That empties the in-memory weather cache and resets the in-memory rate-limit counts. Both refill on their own.

## 2. Undo a bad deploy

Do A first, then B. A is the fastest undo: B has to wait for the GitHub tests to pass before Railway deploys it ("Wait for CI", §1).

**A. Roll back in Railway.** Open the service → Deployments, find the last deploy that worked, and choose its rollback (or redeploy) option **(confirm against the hosting dashboard)**. This does not change `main`, so the next push that changes a watched path deploys the bad code again. Follow up with B.

**B. Revert on `main` and push.**

```bash
git switch main && git pull
git log --oneline -10                 # find the bad commit
git revert -m 1 <merge-commit-sha>    # a merge commit (a merged branch)
# or: git revert <commit-sha>         # a plain commit
git push                              # redeploys once the tests pass, if the revert touches a watched path (§1)
```

Then do the checks in §3.

## 3. What to check after a deploy

1. **Health.** `curl https://<service address>/health` should answer `200` with `{"status":"ok", ...}`. The service address is the one in the iOS app's `APIConfig.swift` Release setting. `/health` never touches the database, so it only tells you the process is up.
2. **The first log lines.** Open the service → Deployments → the new deploy → logs **(confirm against the hosting dashboard)**. A good boot prints, in order:
   - `time-it listening on port …`
   - `in-process jobs started (daily digest, hourly pass)`
   - then, as phones connect, up to 50 `proxy self-check …` lines.
3. **Bad signs in the log:**
   - `database init failed` — the server could not reach Postgres and exited. Railway restarts it, up to 10 times (the restart policy in `railway.json`). If it keeps repeating, check that the Postgres service is running and that `DATABASE_URL` is set on the web service.
   - `uncaught exception, exiting` — a code error crashed the process. Railway restarts it under the same policy. If it repeats after the deploy, undo the deploy (§2).
   - `unhandled promise rejection` — a code error that did not crash the process. Note it and fix it in code. It does not need an undo unless the app misbehaves.
   - `database pool error: …` — the database dropped an idle connection. The server opens a new one on the next query. One line is harmless; many in a row mean Postgres is struggling.
4. **The app.** Open the app on your phone. A forecast should load.
5. **The first hourly pass.** The push jobs run at the top of every hour. After the next full hour, the log should show one line for each pass, in this order:
   - `job pass: daily digest {…}`
   - `job pass: perfect-window detector {…}`

   Each line ends with the pass's counts (rows selected, weather reads, pushes sent, failures, time taken). If neither line appears within a few minutes of the hour, see §5.

## 4. Weather is failing

What you see: the app shows its "can't load" state, or `/api/v1/rating` answers `502` (`Weather data unavailable`).

1. **Is it the provider?** Open the Meteosource dashboard. Check that the account is active and look at today's usage against your plan's limit. The plan and its limit are recorded in the [Meteosource API notes](API_documentation/meteosource/README.md), not here.
2. **Is it our own budget?** Search the log for `weather cache:`. If you see
   - `outside provider budget of …/h reached` or `outside concurrency cap of … reached`, the server's own safety limits stopped new provider calls. They reset each hour. If real use keeps hitting them, raise `PROVIDER_OUTSIDE_BUDGET_PER_HOUR` or `PROVIDER_OUTSIDE_CONCURRENCY` in the service variables, but stay inside the plan's limit.
   - `a client went over the per-client limit …`, one address made many uncached requests. This only refuses requests when `RATE_LIMIT_MODE` is `enforce`.
3. **Is it the key?** When a push job cannot get weather for a phone, it logs `daily digest: device … failed` (or `perfect-window detector: device … failed`) followed by the reason, such as `Weather provider responded with status …`. A `401` or `403` means the key is wrong or the plan changed. Rotate it (§7).
4. **What users see meanwhile.** For up to 6 hours, and only while it is still the same local day at that location, the app is served the last good forecast for its area. After that it gets the `502` until the provider answers again. The scheduled pushes never use old data, so they simply skip a pass.

## 5. Pushes stopped

What you see: no morning digest, or no Perfect-window alert when one should have fired.

1. **Is the process up?** Do §3 steps 1 and 2.
2. **Did the hourly passes run?** Search the log for
   - `job pass: daily digest {…}` and `job pass: perfect-window detector {…}`: one line per pass every hour. If they are there, the passes ran; their counts say how many phones were looked at, how many pushes went out and how many failed.
   - `daily digest pass failed` or `perfect-window detector pass failed`: a whole pass failed. The error text follows on the same line.
   - `job pass timed out: daily digest still running after 45 minutes` (or the same for `perfect-window detector`): a pass hit its 45-minute limit and was given up on, so the next hour can start. A digest that finishes late never sends twice.
   - `job budget reached: …`: a pass hit its row limit (`JOB_PASS_ROW_LIMIT`, default 2,000 rows) or the hourly weather budget for phones that have never had a push delivered (`JOB_TICK_CELL_BUDGET`, default 500 new areas). Phones past the limit are skipped for that hour; phones with a recently delivered push go first. If the line keeps showing, raise the variable in the service's variables.
   - `daily digest: device … failed` or `perfect-window detector: device … failed`: one phone's turn failed; the reason follows.
   - `daily digest: device … push not accepted — …` (or the same for `perfect-window detector`): Apple did not take that push. The line gives Apple's reason and status, or says there was no answer from Apple.
   - `environment variable is not set`: the line names the missing variable. Pushes need `API_KEY` (weather), `APNS_KEY`, `APNS_KEY_ID` and `APNS_TEAM_ID` (and `APNS_TOPIC` only if the app's bundle ID is not the default). Look at the names only. Never paste a value anywhere.
   - `token rejected by APNs (stale) — token blanked, row kept`: Apple said that phone's push address is dead. The phone gets a new one the next time the app is opened with notifications on.
   - `stale-token breaker open — …`: more than half of a pass's pushes came back as dead addresses. The pass stops blanking addresses for the rest of that pass, because that many at once more likely means a wrong key or setting (§7, and step 3 below) than many dead phones.
   - `job heartbeat: answered with status …` or `job heartbeat: not delivered (…)`: only if the optional `HEARTBEAT_URL` variable is set. After a healthy hour the server calls that address, so an outside uptime check can warn you when the calls stop. These lines mean that call failed; the passes themselves may still have run.
3. **Is `NODE_ENV` set to `production`?** Without it the server sends to Apple's test servers, which a store build does not listen to.
4. **Is your own phone still registered?** In a `psql` session (§6):

   ```sql
   SELECT device_id, apns_token IS NOT NULL AS has_push_address,
          last_digest_date, updated_at
   FROM devices
   ORDER BY updated_at DESC
   LIMIT 10;
   ```

   A row with `has_push_address = false` is switched off for pushes. Turning notifications off and on in the app restores it.
5. **Remember the design.** The digest is sent at most once a day, between 6 and 11 in the morning local time, and only when something qualifies. Before sending, the server marks that phone's digest as sent for the day. If Apple refuses the push, the mark is taken back and a later hour retries; if Apple never answers, the mark stays, so that day's digest is missed rather than sent twice. The alert fires only for a new Perfect window today or tomorrow that the digest has not already named (the digest records the Perfect days it names), and never between 10pm and 7am local time. "Nothing qualified" is not an outage.
6. **Is the database slow?** A database query gives up after 35 seconds, and a new connection after 5 seconds. A pass whose queries time out logs the failures above and tries again next hour.

## 6. Restore the database from a backup

How to open a `psql` session: the database has no public address, so `psql` on your laptop cannot reach it directly. How to open a session for the SQL steps in this runbook is **to be confirmed with the owner**. Until then, do not run the changing steps (§8). Whatever the route, use a real `psql` session, not Railway's web query box, for anything that changes data. The web box may run each statement on its own, so a transaction would not protect you.

**Backups.** None exist today: the hosting plan in use cannot create backups (found 2026-12-03 — the dashboard offers them only on a higher plan), so only the "no backup" path below applies. If backups are turned on later, the steps for restoring one stay marked until someone has done one.

**If a backup exists:**

1. Pick the backup to restore from the Postgres service's backups list **(confirm against the hosting dashboard)**.
2. Restore it. Note whether Railway restores into the same service or a new one **(confirm against the hosting dashboard)**.
3. If it is a new service, point the web service's `DATABASE_URL` at it, then redeploy the web service if Railway does not do so by itself **(confirm against the hosting dashboard)**.
4. On boot the server re-creates any missing tables and columns by itself (`initDb` is safe to re-run).
5. Do the checks in §3. Then run the §5 step 4 query to see the rows are back.

**If there is no backup:** create a fresh Postgres service, point `DATABASE_URL` at it, and redeploy. The server creates empty tables on boot. Phones re-register when each one next sends its settings (when the app is opened). Past suggestions are lost, and so is the record of alerts already sent, so a phone may get one repeated alert. 1.0 ships on this path by the owner's ruling ([ship phase §1](issues/completed/ship-phase.md) ruling 56).

## 7. Rotate a key

Change one variable at a time, then do §3. Never commit a key to the repo. Keys live only in the service's variables.

- **Weather key (`API_KEY`).** Create a new key in the Meteosource dashboard. Paste it into the service's `API_KEY` variable and let the service redeploy **(confirm against the hosting dashboard)**. Then confirm the app loads a forecast. Then revoke the old key.
- **Apple push key (`APNS_KEY` + `APNS_KEY_ID`).** In the Apple Developer portal, create a new APNs key and download the `.p8` file. Paste the file's full text into `APNS_KEY` and its key ID into `APNS_KEY_ID`. Change both together, because a mismatched pair fails every push. `APNS_TEAM_ID` does not change. Wait for one push to arrive (or the next morning's digest), then revoke the old key.
- **Database password.** It is managed by Railway, and `DATABASE_URL` is filled in by Railway **(confirm against the hosting dashboard)**. If you reset it, check that the web service's `DATABASE_URL` picked up the new value before you redeploy.

## 8. Removal on request

The normal way to remove data is in the app: Settings → **Delete my data**. That calls `DELETE /api/v1/devices/:deviceId/data`, which deletes the install's rows from all three tables at once (ADR-0010). Nothing for you to do.

This section is the fallback, for a removal request that arrives by email instead. The server does not act on an email, so you delete the rows by hand, following these steps.

**0. Before you start.** The person must first turn off notifications in the app, or delete the app. An app with notifications on re-sends its settings within a day and would create the record again.

**1. Find the install's ID.** The request should come with an in-app message (Settings → Feedback → Send a suggestion), which carries the install's `device_id`. Find that message:

```sql
SELECT device_id, kind, created_at, left(message, 120) AS message_start
FROM suggestions
ORDER BY created_at DESC
LIMIT 30;
```

Copy the `device_id` as shown. The steps below match it the same way the app's delete does: as written, in all lowercase and in all uppercase.

**2. Delete in one transaction.** Do this in one `psql` session in your terminal (see §6), never the web query box. Paste the ID into the `\set` line:

```sql
\set ON_ERROR_STOP on
\set target_device_id 'PASTE-THE-DEVICE-ID-HERE'

BEGIN;

DELETE FROM suggestions        WHERE device_id IN (:'target_device_id', lower(:'target_device_id'), upper(:'target_device_id'));
DELETE FROM notification_state WHERE device_id IN (:'target_device_id', lower(:'target_device_id'), upper(:'target_device_id'));
DELETE FROM devices            WHERE device_id IN (:'target_device_id', lower(:'target_device_id'), upper(:'target_device_id'));

-- Check before committing: all three numbers must be 0.
-- This check ignores upper/lower case completely, so a copy of the ID
-- stored in a mixed case still shows up here instead of slipping through.
SELECT
  (SELECT count(*) FROM suggestions        WHERE lower(device_id) = lower(:'target_device_id')) AS suggestions_left,
  (SELECT count(*) FROM notification_state WHERE lower(device_id) = lower(:'target_device_id')) AS alert_history_left,
  (SELECT count(*) FROM devices            WHERE lower(device_id) = lower(:'target_device_id')) AS device_rows_left;
```

**3. Commit or back out.** If all three numbers are `0`, type `COMMIT;`. If any number is not `0`, or anything looks wrong, type `ROLLBACK;` and nothing is changed; then look up the ID again in step 1. A `DELETE 0` on `devices` is normal when the person never turned on notifications.

**4. Backups.** None are kept today, so nothing outlives the deletion. If backups are turned on later, copies made before a deletion hold the data until they expire, and the privacy policy has to say so.

**5. Reply** to the person that their data has been removed.
