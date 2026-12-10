# Ship phase — the 1.0 ship gate (ROADMAP item 23) (ARCHIVED)

> 📦 **Archived 2026-12-10 — historical record; do not work from this.** The phase is closed: the gate passed and Apple approved version 1.0 (build 13) on 2026-12-04, and the owner reported on 2026-12-10 that he had released it on the App Store. Status home: [ROADMAP item 23](../ROADMAP.md). What carries on lives elsewhere: the first update (ruling 59's two visual changes) is [ROADMAP item 25](../ROADMAP.md); everything deferred past 1.0 is on the [post-release sheet](../../post-release/README.md); the one unticked box in §4 is carried by [PR-061](../../post-release/items/PR-061-weather-data-credit-final-format.yaml). The rulings in §1 stay the record of what the owner decided; the ones that set how this phase was run (ruling 26's standing yes to pushing, for one) ended with it.

> Living work order, created 2026-11-18. **Status home: [ROADMAP item 23](../ROADMAP.md).** This file holds the phase checklist, the owner's rulings and the Release Captain's ledger — nothing else. Fold-in: when App Review approves 1.0, fold the outcome into ROADMAP item 23 and move this file to `completed/`.
>
> **Outcome (2026-12-10): the gate passed, Apple approved the app, and the owner released it.** Version 1.0 (build 13) was submitted to App Review on 2026-12-04 and approved the same day; release was manual, and the owner reported on 2026-12-10 that he had released it on the App Store.
>
> **This repository is public.** Raw audit and review findings stay out of it until their fixes are deployed. They live in a local ledger folder on the owner's Linux machine (`~/time-it-ship-ledger/`), and this file refers to them by ID only. The same rule covers commit messages, branch names, PR text and new GitHub issues.

## How a cold session resumes

1. Read order as [`CLAUDE.md`](../../../CLAUDE.md) sets it, then [ROADMAP](../ROADMAP.md), then this file.
2. Find the first unticked box in §3. That phase's working files are in `~/time-it-ship-ledger/` (its `README.md` is the index).
3. Method: the `imposers_ship_gate` skill, as amended by §2 and §3 here. Agent workflow rules: `CLAUDE.md`.

## 1. Owner rulings

**2026-11-17 (handoff session)**

- The phase is an audit, not a design pass: security failure modes, an adversarial review, a deploy realignment (ready to host users; fallbacks for server and provider), App Store readiness.
- The adversarial review is **blind**: separate sessions that get the code only — no docs, no project memory.
- The final decider is the **Release Captain** (§2), so the owner is never the bottleneck.
- Bundle ID stays `com.timeit.app.dev`.
- When the weather provider fails, the server serves the last good forecast. No second provider in 1.0.
- **Straight to App Store review** — no external TestFlight stop. Overrides the 2026-08-22 hold ([ROADMAP item 9](../ROADMAP.md)).
- 1.0 ships **free**; payments come in 1.1.
- Bulk GitHub issue closes need one batch approval; label changes are fine.

**2026-11-18 (decision page — eleven rulings)**

1. Start now. Build 11 is complete on `main`.
2. 1.0 ships with today's first run; onboarding v2 and the dad test ([items 13–14](../ROADMAP.md)) follow 1.0 — a deliberate trade. Every deferred item goes into one spreadsheet, each row linked to its GitHub issue, for the owner's post-launch review (§5).
3. Issue #19 (first-launch "No location"): reproduce and fix, **or** the owner passes a clean fresh install on the phone, allow and deny. The Captain may not accept it unreproduced.
4. [ADR-0008](../../adr/0008-figma-first-ui-gate.md) is waived for three release changes only: the two feedback entries moving into Settings, a Privacy Policy row in Settings, and whatever the #19 fix changes on the empty first screen. Plain rows in the existing style; the owner reviews them on the phone.
5. The devices-route registration limit is built in 1.0 (was a [Deferred](../ROADMAP.md) row).
6. The open push live-acceptance boxes ([ROADMAP item 8](../ROADMAP.md)): the Captain decides, from a short test plan run during the audits. Listed in the sheet (§5).
7. A stale forecast may be shown for up to **6 hours**; an alert is never sent from it. Read as: neither push job evaluates stale data (the digest's 6–11 band absorbs the wait) — the Captain may refine this for the digest.
8. This file, one ROADMAP row and one STATUS line — no root `roadmap_ship.md`.
9. Everything is orchestrated from the Linux machine; iOS builds and tests run on the owner's Mac over SSH. Signing, archive and upload stay with the owner.
10. Build 11 is not uploaded yet.
11. The privacy and support pages are hosted on the owner's Time it website, live before release.

**2026-11-24 (round-two questions page — fourteen rulings; the owner had the 19 questions triaged against the docs first, which answered four outright and narrowed five — record: scratch triage, cited per question on https://claude.ai/artifact/FPAnnneJ26gEbxpEY7iRQA)**

12. Meteosource: keep the **Standard** plan; the server's limits already fit under it (public pricing page, read 2026-11-24: 20,000 calls/day entry tier, 700/min — recorded in [`docs/API_documentation/meteosource/README.md`](../../API_documentation/meteosource/README.md)). **Owner product intent, for the Captain:** the server always holds a forecast; a user refresh never reaches the provider while the cache is fresh (the refresh animation plays either way); users should never see a "weather unavailable" screen. The Captain reconciles this with ruling 7's 6-hour stale ceiling and the 60-minute cache cadence before any lane acts on it.
13. Meteosource terms: the owner picked "allowed, no credit needed" — **held open:** the provider's public FAQ (read 2026-11-24) says commercial use needs visible credit to Meteosource in a prominent part of the app. Re-asked; see §4.
14. Railway settings read-back: **still open** — the owner asked for the question in plain words. Re-asked; see §4.
15. Data removal: **by email to the owner**, who removes the device record by hand. The policy says so and gives the contact address. No new code in 1.0 (ADR-0010's deferral stands; its promote condition is met by the launch, resolved this way).
16. Policy wording for the provider call: **"a service provider fetches the forecast for us."** [ADR-0010](../../adr/0010-data-retention-privacy-posture.md)'s "shared with third parties: never" line is amended to match (same commit).
17. No extra line under the notifications switch; the policy covers what opting in sends.
18. The policy and support page name the owner personally, with a contact email and the United Arab Emirates (details kept in the owner's untracked notes, never in this repo).
19. The app talks to an address on the owner's own domain **if it is live before the final build**; otherwise Railway's address stays for 1.0. The domain is still to be named by the owner.
20. App Store Connect availability: **iPhone only** — no Apple-silicon Mac, no Vision Pro.
21. The "Activity limit reached" alert and button read **"You can have up to 10 Activities."** (copy only; no layout change).
22. Store subtitle: **"Find your best hours outdoors."**
23. Store opening paragraph: first sentence kept ("Every outdoor activity wants different weather."); the owner wants the rest reworded around "Tell Time it and it rates the next 7 days…" — final wording settled by ruling 32 (2026-12-02).
24. Store categories: **Weather** (primary) + **Health & Fitness** (secondary). Apple allows exactly two, so Lifestyle is dropped.
25. The deferred-items batch: **create all 38 issues** (§5). Label **`ship gate`** on the rows this ship gate produced; the owner's rule: that label takes precedence over any other label or priority when reviewing issues.

**2026-12-02 (round-three page https://claude.ai/artifact/WKwYyYp61Vfxz7BS5MQp53, plus the App Store Connect session's page for 35–37)**

26. Pushing: a standing yes for this ship phase — each piece of work is pushed once its independent check passes, and the owner is told after. (The orchestrator's own limits stay: one merge commit per lane, never across the top of the hour.)
27. New database statements are proven on a throwaway local PostgreSQL the owner starts (never on production) before they merge.
28. Meteosource credit (closes ruling 13): **approved** — one more plain Settings row, reading "Weather data by Meteosource" for 1.0 (a fourth frames-first exception). The owner emails the provider; the final form of the credit is a deferred-sheet row ([PR-061](../../post-release/items/PR-061-weather-data-credit-final-format.yaml)).
29. **Data removal — reverses ruling 15:** 1.0 gets a Settings row that deletes the user's data immediately, after the confirmation "Are you sure you want to delete all your data?" — "it should be easy to delete your data." A real erase on the server and on the phone (a fifth frames-first exception; the Captain fixed the design). [ADR-0010](../../adr/0010-data-retention-privacy-posture.md)'s never-erase rule is amended in the lane that builds it. The by-hand removal stays as the fallback for requests that arrive by email.
30. "Never see weather unavailable" (ruling 12): 1.0 keeps ruling 7's 6-hour limit; keeping the last forecast across server restarts is a deferred-sheet row ([PR-062](../../post-release/items/PR-062-keep-last-good-forecast-across-restarts.yaml)).
31. Privacy and support pages (changes ruling 11): built and hosted on **GitHub Pages** for 1.0, in a repository separate from this one (ruling 18 keeps the owner's details out of this repo). Nothing is published before the owner supplies the name and email and approves the text. The app keeps Railway's address for 1.0 (ruling 19's condition not met).
32. Store opening paragraph (closes ruling 23): "Every outdoor activity wants different weather. Tell Time it what yours needs and it rates the next 7 days, hour by hour, so you know when to go."
33. The deferred-items sheet is also delivered as an Excel file with Status, Priority and Triaged columns (§5).
34. Still owed by the owner: the Railway settings read-back (ruling 14) and the read-only check of the stored device records (§7, S-3). **Both done 2026-12-02** (the read-back through the Railway command line; the check by the owner, ruling 44).
35. App Privacy (the app's privacy file and the store form agree; every type "App Functionality", not linked, no tracking — the "not linked" part is reversed by ruling 43): Activity profiles are declared as Other User Content; Product Interaction is removed; Other Diagnostic Data is added for the app/build/iOS version sent with a suggestion; the notification address is covered by Device ID; Coarse Location unchanged.
36. Store forms: not a trader in the EU for 1.0; every country Apple offers except China mainland; manual release after approval; third-party content with rights held (the credit row); age rating 4+; accessibility labels skipped for 1.0. The field-by-field sheet is kept outside the repo by the App Store Connect session.
37. The "Activity limit reached" wording (ruling 21) is built; the alert's second line is still the owner's to word.
38. Store categories (2026-12-02, via the store-text page): the secondary category stays Health & Fitness, and Apple's "regulated medical device" question is answered **No**.
39. Promotional text: "Set the weather you need for cycling, running, stargazing or anything else. Time it reads the 7-day forecast and shows your best hours."
40. Keywords: `outdoor,cycling,running,stargazing,hiking,forecast,hourly,wind,UV,rain,planner,fishing,golf,picnic`
41. Store description: approved — ruling 32's opening paragraph plus the drafted body, with "an alert when a Perfect window opens" (matching the app's own Settings wording). The exact text is entered in App Store Connect.
42. Availability: also "automatically available in future App Store countries or regions"; China mainland stays excluded.
43. App Privacy label (2026-12-02, round four; reverses the "not linked" part of ruling 35): all four declared data types are **linked**, because every stored item is keyed on the install's ID; "used for tracking" stays No. The app's privacy file and the store form change together; [ADR-0010](../../adr/0010-data-retention-privacy-posture.md) amended.
44. The owner ran the read-only check of the stored device records against production: every record is inside the new input rules (S-3 met).
45. Railway: daily database backups are on, kept 7 days; "Wait for CI" is on. **Correction 2026-12-03:** the backups part did not take effect — the hosting plan in use cannot create backups, and none exist. Whether to change plan or ship 1.0 without backups is with the owner; "Wait for CI" is on as ruled.
46. The privacy policy and support page texts are approved as written.
47. The two pages are hosted from a separate public GitHub repository (never this one — ruling 18), published once the owner has supplied the name, country and contact email to show.
48. "Delete my data": the built behaviour is approved, with one addition — after a successful delete the app shows a message that gives a sense of conclusion (wording to be proposed to the owner).
49. The Activity-limit alert's second line (closes ruling 37): "Delete one to add another."
50. Public pages (2026-12-03, round five): the owner supplied the name, country and contact email to show — kept out of this repository (ruling 18) — and the effective date, 4 December 2026.
51. The message after a successful "Delete my data" is approved as written: title "Your data has been deleted", text "It's been removed from this phone and from Time it's server.", button "OK" (closes ruling 48's open wording).
52. Availability (amends ruling 42): China mainland is unticked again; if Apple re-adds it while "automatically available in future App Store countries or regions" is ticked, that box is unticked instead and China mainland stays out.
53. "Dust Alert" is not in 1.0: the forecast data carries no dust value, so the reading could never be true. The app no longer offers it and removes it once from existing Activities; the store description's metric sentence becomes "Choose from temperature, humidity, wind speed, rainfall, cloud cover, visibility and UV index, and show the moon phase alongside."
54. Real dust data is looked into after launch: the weather provider is asked for a dust or sand value in the credit email, and the item is on the post-release sheet (PR-066).
55. The post-release sheet gets a first tab showing a copy of every open High or Critical item, so those are in front of the owner; the second tab keeps the full list.
56. Backups (settles ruling 45's correction): 1.0 ships without database backups, as a recorded risk. A lost database rebuilds itself as each app is next opened and re-sends its settings; the feedback inbox and the record of alerts already sent would be lost. Upgrading the hosting plan and turning backups on is the Critical item on the post-release sheet (PR-070).
57. The privacy policy and support pages are published from their own public repository: <https://1mposer.github.io/time-it-site/privacy.html> and <https://1mposer.github.io/time-it-site/support.html> (effective 4 December 2026; they say nothing about backups, because none are kept).
58. Store screenshots (2026-12-03): three light screens, in this order — the main screen, the Activity report, and the wizard's "Pick what to watch" step. The Explore, hours, lock-screen and Settings shots are left out; no dark screens in the first release. The notes for Apple's reviewer are approved as written. Two colour notes from the same review are on the post-release sheet (PR-072, PR-073).
59. Two visual changes are ordered (2026-12-04) and settled the same evening from a before-and-after page: in light appearance the Activity report's boxes take the main screen's white card surface, and its highlighted hours row sits on a slightly lighter band (the screen's background already matched the main screen's and stays as it is); and the main screen's add button reads "Add Activity", with the capital A the app uses everywhere. Build 13 is submitted as it was tested; the changes follow as the first update, built and tested on their own. The owner waived the ship phase's review steps for these changes; the update still has to pass its test suites. The Settings screen's layout is noted for after launch (PR-076). The owner confirmed the lighter hours row from a before-and-after page on 2026-12-09.
60. Alerts are for news (2026-12-09, from a page laying out one morning's four notifications): the daily digest is the routine message and also names tomorrow; a Perfect-window alert is sent only for a day the digest has not already named as Perfect; and no alert is sent between 10pm and 7am. It is a server-only change with no app update, built and tested on its own and switched on once its checks pass ([ROADMAP item 24](../ROADMAP.md); PR-077, PR-020). The digest's own hour is not changed by this ruling.

## 2. The Release Captain

One Opus agent (skill `ship-gate`), final authority below the owner's line.

- **Blocks the ship for:** something App Review will reject; a security exposure or a way to burn paid provider quota; a crash or data-loss path; a broken deploy or recovery path; a first run a reviewer cannot get through.
- **Rules without the owner:** accepted risks, deferrals to post-release, severity disputes, which issues are in the release.
- **May not:** accept #19 unreproduced (ruling 3).
- **Escalates to the owner:** money, legal and privacy-policy wording (including any mismatch between the privacy manifest, the App Privacy answers and what the app actually sends), brand, irreversible actions (bulk closes, the final submit).
- Every ruling and its reason goes into §6. The owner vetoes after the fact.

## 3. Phases

Each phase ends with a durable write (this file, the local ledger, or a merge) before the session sleeps.

- [x] **P0 — plan audit and owner rulings** (2026-11-17/18).
- [x] **P1 — Wave 0:** this file, ROADMAP item 23, the STATUS pointer, the sweep of the overridden hold (2026-11-18).
- [x] **P2 — Waves 1 and 2, in parallel** (2026-11-18 — all nine lanes reported; 88 findings in the local ledger). Read-only. Lanes do not talk to each other.

  | Lane | Agent | Ledger file |
  |---|---|---|
  | Server security | Sonnet | `wave1/server-security.md` |
  | iOS security and privacy | Sonnet | `wave1/ios-security.md` |
  | Deploy and resilience | Sonnet | `wave1/deploy-resilience.md` |
  | App Store readiness (seeded from issue #29) | Sonnet | `wave1/store-readiness.md` |
  | #19 reproduction, on the Mac | Sonnet | `wave1/issue19-repro.md` |
  | Push acceptance test plan (item 8) | Sonnet | `wave1/push-acceptance-plan.md` |
  | Store copy and shot lists (drafts) | Sonnet | `wave1/store-drafts.md` |
  | Blind review — server | Opus, separate session, code-only export | `wave2/blind-server.md` |
  | Blind review — iOS | Opus, separate session, code-only export | `wave2/blind-ios.md` |

- [x] **P3 — done 2026-11-18** (judge: 88 findings → 54; Captain's rulings in §6, ship criteria in §7; the deferred-items sheet built — 59 rows; the owner's rulings page is out, veto window open). Wave 3 judge (Opus): merge, dedupe, rank → **Wave 4:** the orchestrator sorts each finding into real / documented-and-accepted / needs-ruling against the ADRs, then the Captain rules and writes the fix list and §6. The deferred-items sheet (§5) is built here. Owner veto page.
- [x] **P4 — Wave 5 fix lanes** — *done: every lane merged and live by 2026-12-03 (criterion S-1). The record of each lane:* **live:** THROTTLE T1 (since 2026-11-18); THROTTLE T2a (device caps, new-row limit, job limits — deployed 2026-12-02 after the owner's stored-records check, ruling 44); DEPLOY D2 (digest claim before send, pool timeouts, job tick guards — deployed 2026-12-02; the first hourly pass logged its two summary lines); the server half of ruling 29's data erase (deployed 2026-12-02; the hourly passes logged their summary lines two hours running). **Merged:** FIRSTRUN (build 12). **Deployed 2026-12-02, last and on its own:** DEPLOY D1 (process handlers, Node 22, the Railway settings file, and the operating guide [`docs/RUNBOOK.md`](../../RUNBOOK.md)) — built on Node 22, started with `node app.js`, hourly pass healthy. **Merged 2026-12-03:** the last app lane — the message after a confirmed delete (rulings 48, 51), the Activity-limit alert reachable by a tap at the limit with its second line (ruling 49), and "Dust Alert" no longer offered, removed once from stored Activities, with an Activity left without a limit parked until its range is set (ruling 53); 814 unit / 75 UI green on the Mac, upgrade from the previous build checked, Release build compiles, still build 12. **Merged 2026-12-03:** the app's Privacy Policy row opens the published address (ruling 57); 819 unit / 75 UI green on the Mac, Release build compiles, still build 12. No app lane is left to build. **Merged 2026-12-02:** RELEASE (release-only iOS changes incl. rulings 20 and 21; 761 unit / 68 UI green on the Mac, upgrade from build 11 checked). **Merged 2026-12-02:** the follow-up app lane (credit row, "Delete my data", the privacy file; 786 unit / 72 UI green on the Mac, still build 12) — the in-app delete works end to end only once the server half is live; the policy address follows when the pages are published. A small follow-up merged the same day: "Nothing was deleted" is shown only when that is certain, otherwise "Time it couldn't confirm the deletion…" (788 unit green). The Captain's amendments from this round are in the local ledger — (TDD, worktrees; Opus implements, Sonnet verifies; iOS through the Mac). Provisional lanes, replaced by the Captain's fix list: **THROTTLE** (server traffic limits — the [item 20](../ROADMAP.md) lane, promoted), **DEPLOY** (deploy config as code, recovery runbook), **FIRSTRUN** (#19), **RELEASE** (release-only iOS changes, build bump).
- [x] **P4b — test-suite audit (owner instruction 2026-11-18), after every fix lane has merged its tests and before the verdict.** Server (`tests/**`) and iOS (`TimeItTests`, `TimeItUITests`). Flag any test or group that is tautological (asserts what it just set up), too structure-sensitive (breaks on a refactor that changes no behaviour), uses mocks that do not match the real API or data shapes, or cannot fail (a broken implementation would still pass). For each: file, test name, which problem, the fix — then apply the fixes. A corrected test that then fails on the real code is a product finding and goes to the Captain, not into a quiet patch. — **done 2026-12-02:** five readers flagged 61 tests or groups (36 in the app suites, 25 on the server); the fixes are merged after independent checks that re-created each flagged gap and saw the corrected test fail by assertion; no corrected test failed on the real code. Server 438, app 794 unit / 75 UI.
- [x] **P5 — Wave 6:** the Captain's ship / no-ship verdict (advisor consulted first) — *2026-12-03:* build 12 may be archived and uploaded to internal TestFlight for the owner's phone checks; "Add for Review" is allowed only after those checks pass on that build (a forecast loads, the three first-launch cases, "Delete my data" with a failure and a success, the notification checks, the build's push entitlement reading production) and the store fields are complete. A failed phone check means a fix and a new build number. *Amended 2026-12-03:* build 12 was uploaded that day from an out-of-date working copy and is not the release build; the verdict applies to build 13, which carries the current code.
- [x] **P6 — Wave 7, owner's hands** (§4) — *done 2026-12-04:* the owner submitted version 1.0 with build 13 to App Review. App Store Connect shows "Waiting for Review", build 13 attached, nothing missing, release set to manual.
- [x] **P7 — Apple's answer, then the release** — *done: the owner reported on 2026-12-10 that he had released version 1.0 on the App Store (his report; no session read the status from App Store Connect). This file was folded into ROADMAP item 23 and moved to `completed/` the same day.* *Apple's answer is in: approved. App Store Connect's status history lists Waiting for Review, In Review and Pending Developer Release, all on Friday 2026-12-04; the owner saw it on his phone on 2026-12-09 (the App Store Connect session did not read it; its browser was signed out).* On approval the owner presses the release button himself (release is manual), and this file folds into ROADMAP item 23 and moves to `completed/`. If Apple rejects the build or asks a question, its wording is brought back here and the Captain rules what changes. The first update (ruling 59's two visual changes) is built separately and goes to Apple after 1.0 is out.

## 4. Owner's hands

Only the owner can do these; each is a box on the final checklist.

- [ ] Meteosource: email the provider to confirm the Settings credit row meets their terms (ruling 28). The plan limit is recorded (ruling 12). This is a courtesy confirmation and does not hold the release (the Captain's verdict, 2026-12-03). *Not confirmed as sent when this file was archived (2026-12-10); the provider's confirmation is an acceptance line of [PR-061](../../post-release/items/PR-061-weather-data-credit-final-format.yaml), which carries it from here.*
- [x] Railway: the service's settings, backups and `NODE_ENV` — read back 2026-12-02 through the Railway command line; "Wait for CI" turned on by the owner the same day (ruling 45); backups found on 2026-12-03 not to exist (see ruling 45's correction).
- [x] The read-only check of the stored device records against production (S-3) — done by the owner 2026-12-02 (ruling 44).
- [x] Privacy and support pages: supply the name and email to print, approve the drafted text, and say yes to creating the public pages repository (ruling 31) — done and published 2026-12-03 (rulings 46, 47, 50, 57).
- [x] The phone checks: #19 fresh install (ruling 3), the push live checks the Captain keeps (ruling 6), and "Delete my data" end to end (ruling 29) — done 2026-12-03 and 2026-12-04 on build 13 (criteria S-6 and S-7).
- [x] Screen recordings for App Review, from the shot list — one recording, attached to the reviewer notes on 2026-12-04: the location prompt, creating an Activity, the notification prompt, and a notification arriving.
- [x] App Store Connect: metadata, screenshots, App Privacy answers, age rating — entered and read back; App Privacy published; three light screenshots (ruling 58).
- [x] Archive, upload, and sync the assigned build number; submit — build 13 uploaded 2026-12-03 (S-14), submitted 2026-12-04.

Still open from build 11, outside this phase: answer 12 from the current screenshot; the Instruments lane ([PR-011](../../post-release/items/PR-011-opening-hold-instruments.yaml)); the Figma Color/Typography token writes ([ROADMAP item 19](../ROADMAP.md)).

## 5. The deferred-items sheet (ruling 2)

**Built 2026-11-18:** [`docs/post-release/backlog.csv`](../../post-release/backlog.csv), and since 2026-12-02 the same sheet as [`backlog.xlsx`](../../post-release/backlog.xlsx) with Status, Priority and Triaged columns (ruling 33); both are regenerated by the exporter, which is the home of the row count. **Batch approved 2026-11-24 (ruling 25):** the 38 unlinked rows (all but PR-003/008/009/010/015, which are done or in 1.0) get issues labelled `triage:parked`, the 16 ship-gate rows (PR-017–032) also `ship gate`.

One spreadsheet of everything deferred past 1.0, for the owner's post-launch review: the existing [post-release backlog](../../post-release/README.md), extended to cover the ship phase's own deferrals, the [ROADMAP Deferred table](../ROADMAP.md) and the open GitHub issues classed post-release. Every row carries its GitHub issue link. Rows whose item has no issue yet get one, created in **one batch after the Captain's list is final and shown to the owner first** (each new issue carries a `triage:` label or a ROADMAP row, per the ROADMAP issue rule). Rows for items that already have a ROADMAP row link to it and do not restate its status.

## 6. The Captain's ledger

Ruled 2026-11-18 by the Release Captain on the judge's 54 merged findings (88 raw findings from nine lanes). **Counts:** fix in 1.0 — 31 · after 1.0 — 10 · documented choice confirmed — 4 · sent to the owner — 7 · refuted — 2. Finding IDs (`J-nn`) resolve in the local ledger (`wave3/judged-list.md`, `wave4/captain-rulings.md`); reasons here name a class, never a mechanism. The owner vetoes after the fact — a veto is recorded in the last column.

| # | Finding | Ruling | Lane | Reason | Owner veto |
|---|---|---|---|---|---|
| R-01 | J-01 | FIX-1.0 | THROTTLE | closes a paid-quota exposure | |
| R-02 | J-02 | FIX-1.0 | THROTTLE | closes a paid-quota exposure | |
| R-03 | J-03 | FIX-1.0 | RELEASE | store-rejection risk; owner-ordered | |
| R-04 | J-04 | FIX-1.0 | RELEASE | store-rejection risk | |
| R-05 | J-05 | FIX-1.0 | THROTTLE | service-availability hardening | |
| R-06 | J-06 | FIX-1.0 | THROTTLE | stability and storage hardening | |
| R-07 | J-07 | FIX-1.0 | DEPLOY | crash-path hardening | |
| R-08 | J-08 | FIX-1.0 | DEPLOY | notification reliability | |
| R-09 | J-09 | FIX-1.0 | THROTTLE | notification reliability | |
| R-10 | J-10 | ACCEPT | — | documented choice confirmed | |
| R-11 | J-11 | FIX-1.0 | THROTTLE | owner-ruled resilience item | |
| R-12 | J-12 | FIX-1.0 | THROTTLE | stability hardening | |
| R-13 | J-13 | FIX-1.0 | THROTTLE | provider-cost control | |
| R-14 | J-14 | FIX-1.0 | DEPLOY | operational visibility | |
| R-15 | J-15 | FIX-1.0 | THROTTLE + RELEASE | privacy-declaration accuracy | |
| R-16 | J-16 | ESCALATE-OWNER | — | privacy wording is the owner's | |
| R-17 | J-17 | FIX-1.0 | RELEASE | first-run reliability | |
| R-18 | J-18 | FIX-1.0 | RELEASE | data-loss prevention | |
| R-19 | J-19 | FIX-1.0 | FIRSTRUN | first-run reliability | |
| R-20 | J-20 | FIX-1.0 | RELEASE | copy fix | |
| R-21 | J-21 | DEFER-POST | — | design change, after 1.0 | |
| R-22 | J-22 | DEFER-POST | — | design change, after 1.0 | |
| R-23 | J-23 | FIX-1.0 | RELEASE | first-run reliability | |
| R-24 | J-24 | DEFER-POST | — | design change, after 1.0 | |
| R-25 | J-25 | FIX-1.0 | THROTTLE | abuse hardening | |
| R-26 | J-26 | ESCALATE-OWNER | — | irreversible choice is the owner's | |
| R-27 | J-27 | FIX-1.0 | DEPLOY | recovery-path hardening | |
| R-28 | J-28 | ESCALATE-OWNER | — | recovery choice with a cost is the owner's | |
| R-29 | J-29 | FIX-1.0 | DEPLOY | deploy reproducibility | |
| R-30 | J-30 | ESCALATE-OWNER | — | legal question is the owner's | |
| R-31 | J-31 | ACCEPT | — | documented choice confirmed | |
| R-32 | J-32 | ACCEPT | — | documented; checked at archive | |
| R-33 | J-33 | ACCEPT | — | documented choice confirmed | |
| R-34 | J-34 | FIX-1.0 | THROTTLE | input hardening | |
| R-35 | J-35 | FIX-1.0 | DEPLOY | log hygiene | |
| R-36 | J-36 | FIX-1.0 | THROTTLE | edge hardening | |
| R-37 | J-37 | FIX-1.0 | THROTTLE | error-mapping fix | |
| R-38 | J-38 | FIX-1.0 | THROTTLE | notification reliability | |
| R-39 | J-39 | DEFER-POST | — | product question for after 1.0 | |
| R-40 | J-40 | DEFER-POST | — | hardening after 1.0 | |
| R-41 | J-41 | DEFER-POST | — | cleanup after 1.0 | |
| R-42 | J-42 | FIX-1.0 | RELEASE | store-review hygiene | |
| R-43 | J-43 | FIX-1.0 | RELEASE | documentation accuracy | |
| R-44 | J-44 | ESCALATE-OWNER | — | legal answer is the owner's | |
| R-45 | J-45 | ESCALATE-OWNER | — | copy choice is the owner's | |
| R-46 | J-46 | ESCALATE-OWNER | — | store setting is the owner's | |
| R-47 | J-47 | FIX-1.0 | DEPLOY | deploy hygiene | |
| R-48 | J-48 | DEFER-POST | — | tooling after 1.0 | |
| R-49 | J-49 | DEFER-POST | — | polish after 1.0, checked during release | |
| R-50 | J-50 | DEFER-POST | — | accessibility polish after 1.0 | |
| R-51 | J-51 | DEFER-POST | — | edge case after 1.0 | |
| R-52 | J-52 | CLOSE | — | refuted | |
| R-53 | J-53 | CLOSE | — | refuted | |
| R-54 | J-54 | FIX-1.0 | FIRSTRUN | first-run reliability; owner phone check required | |
| R-55 | A-26 | FIX-1.0 | — | in-app "Delete my data" and its server half are in 1.0, owner-ordered (§1 rulings 29, 48, 51) | |
| R-56 | A-59 | FIX-1.0 | — | "Dust Alert" is removed from 1.0 in the app only; the server is unchanged (§1 rulings 53, 54) | |
| R-57 | A-66 | ACCEPT | — | 1.0 ships without database backups, a recorded risk; the plan upgrade is PR-070 (§1 ruling 56) | |

**Amendments (Captain, 2026-11-18).** A-1: R-01's bundle is split — the cost-capping part (**T2a**) stays in 1.0; a secondary address-verification step (T2b) moves after 1.0 with its residual accepted (sheet row PR-028). A-2: ship criterion S-4 is reduced to the one live check that remains. A-3: the coverage lane's upgrade check runs with RELEASE's final verification. A-4: the build number is bumped by the first iOS fix, not the last.

**Fix lanes and order.** Server, strictly serial: **THROTTLE T1 → THROTTLE T2a → DEPLOY D2**; **DEPLOY D1** in parallel, merged only after the owner reads the Railway settings back. iOS, one verifier on the Mac at a time: **baseline suites + LIFECYCLE (a coverage lane the Captain ordered) → FIRSTRUN → RELEASE → final suite run**. Server fixes go live when they merge, so every server item is tested against what build 11 actually sends.

## 7. Ship criteria (the Captain's, public summary)

A ship verdict in P5 needs every box. The checkable detail of each is in the local ledger (`wave4/captain-rulings.md`, "Ship criteria").

- [x] **S-1** Every fix lane merged (now including the data-erase server lane and the follow-up app lane); server and iOS suites green on the release commits; each fix ruling mapped to a merged commit. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-2** Production redeployed from the final server commit; the owner's phone loads a forecast. — *met 2026-12-03:* build 13, installed from TestFlight on the owner's phone, loaded forecasts from production (the server's request log shows them, all answered 200).
- [x] **S-3** The stored device records pass the new input rules before THROTTLE T2 merges (the owner's read-only check against production).
- [x] **S-4** The switch-gated limits are turned on only after their live checks pass (otherwise they stay in observe mode and the Captain rules the residual). — *met 2026-12-04:* the live check passed on 2026-12-03 (requests arriving over two networks were counted as separate clients, each seen at a public address behind one proxy hop). The owner then set `RATE_LIMIT_MODE=enforce` on 2026-12-04; the restarted server's log shows the limits enforcing, with the app's requests answered normally and none refused.
- [x] **S-5** The provider budgets fit the owner's Meteosource plan, and its terms allow a public app. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-6** #19 on a real phone, on the build to be submitted (internal TestFlight), from a deleted app each time: allow; deny; allow → force-quit → relaunch with no Activity. **Fixed criterion (owner ruling 3).** Added 2026-12-02: "Delete my data" end to end on that build — the record is gone on the server, the app is back at its first screen, and opting in again creates a new record. — *met:* the three fresh-install runs passed on build 13 on the owner's phone (2026-12-03, the owner's own ticks). "Delete my data" was answered by the server, and the owner's read-only check found no row left for that install in any of the three tables (2026-12-04). After an erase, opting in again created a record under a new install code (seen in the server's request log, 2026-12-04).
- [x] **S-7** The push live checks the Captain kept (digest, toggle-off, one-alert-then-silence, dormant Activity) pass on that build after the server merges. — *met 2026-12-04, on build 13:* the morning summary was sent once and the server recorded it for that day; alerts were sent once and the hourly runs after them sent none again. Both were shown on a second phone running build 13 from TestFlight, and the no-repeat half again on the owner's phone that evening, across a server restart. Switching Notifications off removed the push address and kept the record. The stored-Activities check found one Activity, none without display metrics or limits; the matching card count on the phone was not confirmed by eye.
- [x] **S-8** The owner's hands (§4) are done. — *met 2026-12-04:* App Privacy published; trader status, copyright and review contact entered; three screenshots, the reviewer notes and one screen recording attached; build 13 selected and submitted. The Meteosource email (§4) is a courtesy confirmation and does not hold the release (the Captain's verdict).
- [x] **S-9** The archived build's push entitlement reads production (owner, at archive). — *met 2026-12-03:* App Store Connect lists build 13's push entitlement as production, and the uploaded file shows the same.
- [x] **S-10** No blocking owner question open. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-11** The LIFECYCLE lane has reported and its findings are ruled. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-12** The deferred-items sheet (§5) holds every deferral, each with an issue or a ROADMAP row. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-13** This ledger carries every ruling and no owner veto is open. — *met 2026-12-03 (the Captain's verdict).*
- [x] **S-14** After upload, the App Store Connect build number is synced into the project. — *met 2026-12-03:* App Store Connect shows build 13, the number in the project. (Build 12, uploaded earlier that day from an out-of-date working copy, is not used.)
- [x] **S-15** (added 2026-12-02) Every new or changed database statement in the unmerged server lanes ran as expected on a real PostgreSQL, including a two-session concurrency check — done 2026-12-02 on a throwaway local database.
