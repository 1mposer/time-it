# Runbook — operating the time-it server

What to do, step by step, when you deploy, undo a deploy, or something in production stops working. The server runs on Railway as one always-on service with a Postgres database beside it. Code facts (routes, env var names, log lines) come from [`CLAUDE.md`](../CLAUDE.md); current status lives in [`STATUS.md`](STATUS.md).

Anything marked **(confirm against the hosting dashboard)** is a step whose exact button or menu this doc cannot know. Check it in Railway the first time and fix the wording here.

---

## 1. How a deploy happens

- Every push to `main` on GitHub triggers a new Railway deploy of the server. There is no manual deploy step.
- GitHub Actions runs `npm test` on Node 22 for every push and pull request (`.github/workflows/ci.yml`).
- The service's deploy settings live in `railway.json` at the repo root, and that file wins over the dashboard. It sets:
  - the start command `node app.js`;
  - **watch paths**: only a push that changes `src/`, `app.js`, `package.json`, `package-lock.json` or `railway.json` redeploys. A push that touches only docs or the iOS app does not;
  - a **health check** on `/health` with a 120-second limit. A new deploy that never answers it fails, and the previous deploy keeps serving;
  - **restart on failure**, up to 10 retries.
- The service runs **one replica**. That is set in the dashboard, not in `railway.json`, and must stay at one: two copies would send duplicate pushes.
- **"Wait for CI"** is a dashboard switch, not part of `railway.json`. When it is on, Railway waits for the GitHub test run to pass before deploying.
- The server's Node version is pinned to 22.x in `package.json` (`engines`), so Railway builds on the same major version CI tests.
- A deploy restarts the process. That empties the in-memory weather cache and resets the in-memory rate-limit counts. Both refill on their own.

## 2. Undo a bad deploy

Pick one. The first is quickest; the second keeps `main` honest.

**A. Redeploy the previous build in Railway.** Open the service → Deployments, find the last deploy that worked, and choose its redeploy option **(confirm against the hosting dashboard)**. This does not change `main`, so the next push redeploys the bad code. Follow up with B.

**B. Revert on `main` and push.**

```bash
git switch main && git pull
git log --oneline -10                 # find the bad commit
git revert -m 1 <merge-commit-sha>    # a merge commit (a merged branch)
# or: git revert <commit-sha>         # a plain commit
git push                              # redeploys, if the revert touches a watched path (§1)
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
4. **The app.** Open the app on your phone. A forecast should load.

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
   - `daily digest pass failed` or `perfect-window detector pass failed`: a whole pass failed. The error text follows on the same line.
   - `daily digest: device … failed` or `perfect-window detector: device … failed`: one phone's turn failed; the reason follows.
   - `environment variable is not set`: the line names the missing variable. Pushes need `API_KEY` (weather), `APNS_KEY`, `APNS_KEY_ID` and `APNS_TEAM_ID` (and `APNS_TOPIC` only if the app's bundle ID is not the default). Look at the names only. Never paste a value anywhere.
   - `token rejected by APNs (stale) — token blanked, row kept`: Apple said that phone's push address is dead. The phone gets a new one the next time the app is opened with notifications on.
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
5. **Remember the design.** The digest is sent at most once a day, between 6 and 11 in the morning local time, and only when something qualifies. The alert fires only for a new Perfect window today or tomorrow. "Nothing qualified" is not an outage.

## 6. Restore the database from a backup

How to open a `psql` session: the database has no public address, so `psql` on your laptop cannot reach it directly. How to open a session for the SQL steps in this runbook is **to be confirmed with the owner**. Until then, do not run the changing steps (§8). Whatever the route, use a real `psql` session, not Railway's web query box, for anything that changes data. The web box may run each statement on its own, so a transaction would not protect you.

**Backups.** As of 2026-12-02 no backups are configured, and the owner is turning on daily backups. Until a first backup exists, only the "no backup" path below applies. The steps for restoring a backup stay marked until someone has done one.

**If backups are on** (check the Postgres service for a Backups tab):

1. Pick the backup to restore from the Postgres service's backups list **(confirm against the hosting dashboard)**.
2. Restore it. Note whether Railway restores into the same service or a new one **(confirm against the hosting dashboard)**.
3. If it is a new service, point the web service's `DATABASE_URL` at it, then redeploy the web service if Railway does not do so by itself **(confirm against the hosting dashboard)**.
4. On boot the server re-creates any missing tables and columns by itself (`initDb` is safe to re-run).
5. Do the checks in §3. Then run the §5 step 4 query to see the rows are back.

**If there is no backup:** create a fresh Postgres service, point `DATABASE_URL` at it, and redeploy. The server creates empty tables on boot. Phones re-register when each one next sends its settings (when the app is opened). Past suggestions are lost.

## 7. Rotate a key

Change one variable at a time, then do §3. Never commit a key to the repo. Keys live only in the service's variables.

- **Weather key (`API_KEY`).** Create a new key in the Meteosource dashboard. Paste it into the service's `API_KEY` variable and let the service redeploy **(confirm against the hosting dashboard)**. Then confirm the app loads a forecast. Then revoke the old key.
- **Apple push key (`APNS_KEY` + `APNS_KEY_ID`).** In the Apple Developer portal, create a new APNs key and download the `.p8` file. Paste the file's full text into `APNS_KEY` and its key ID into `APNS_KEY_ID`. Change both together, because a mismatched pair fails every push. `APNS_TEAM_ID` does not change. Wait for one push to arrive (or the next morning's digest), then revoke the old key.
- **Database password.** It is managed by Railway, and `DATABASE_URL` is filled in by Railway **(confirm against the hosting dashboard)**. If you reset it, check that the web service's `DATABASE_URL` picked up the new value before you redeploy.

## 8. Removal on request

The server never deletes a device's data by itself (ADR-0010, the never-erase rule). When someone asks for their data to be removed, you delete it by hand, following these steps.

**0. Before you start.** The person must first turn off notifications in the app, or delete the app. An app with notifications on re-sends its settings within a day and would create the record again.

**1. Find the install's ID.** The request should come with an in-app message (Settings → Send a suggestion), which carries the install's `device_id`. Find that message:

```sql
SELECT device_id, kind, created_at, left(message, 120) AS message_start
FROM suggestions
ORDER BY created_at DESC
LIMIT 30;
```

Copy the `device_id` **exactly** as shown, including its upper or lower case. The match is case-sensitive.

**2. Delete in one transaction.** Do this in one `psql` session in your terminal (see §6), never the web query box. Paste the ID into the `\set` line:

```sql
\set ON_ERROR_STOP on
\set target_device_id 'PASTE-THE-DEVICE-ID-HERE'

BEGIN;

DELETE FROM suggestions        WHERE device_id = :'target_device_id';
DELETE FROM notification_state WHERE device_id = :'target_device_id';
DELETE FROM devices            WHERE device_id = :'target_device_id';

-- Check before committing: all three numbers must be 0.
-- This check ignores upper/lower case, so a copy of the ID stored in a
-- different case still shows up here instead of slipping through.
SELECT
  (SELECT count(*) FROM suggestions        WHERE lower(device_id) = lower(:'target_device_id')) AS suggestions_left,
  (SELECT count(*) FROM notification_state WHERE lower(device_id) = lower(:'target_device_id')) AS alert_history_left,
  (SELECT count(*) FROM devices            WHERE lower(device_id) = lower(:'target_device_id')) AS device_rows_left;
```

**3. Commit or back out.** If all three numbers are `0`, type `COMMIT;`. If any number is not `0`, or anything looks wrong, type `ROLLBACK;` and nothing is changed; then look up the ID again in step 1. A `DELETE 0` on `devices` is normal when the person never turned on notifications.

**4. Backups.** Database backups made before the deletion still hold a copy until they expire. The privacy policy has to say so.

**5. Reply** to the person that their data has been removed.
