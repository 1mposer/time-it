# Map: the release of version 1.0.2

Purpose: the one page that shows where the plan for version 1.0.2 stands. It lists the decisions made and points to the tickets that hold their detail. Open tickets are the files in [`issues/`](issues/) with `Status: open`.

## Destination

A locked scope and order for version 1.0.2: which backlog items go in, in what order, and what each one needs first (a Figma frame, a server change, or a ruling from the owner). No build briefs and no code. (Owner, 2026-12-23.)

## Notes

- **How this map works:** the wayfinder skill, with tickets as local files. A ticket is one question. To take one: set `Status: claimed` first, answer it, write the answer under `## Answer`, set `Status: resolved`, then add one line under "Decisions so far" here. A ticket is free to take when every ticket on its `Blocked by` line is resolved. One ticket per session; research tickets are the exception.
- **Kind of release:** a small maintenance release. (Owner, 2026-12-23.)
- **Release rule:** the small items set the date. A large item (WeatherKit, HealthKit, real dust data) goes in only if it is ready; one that is not ready moves to the next version. (Owner, 2026-12-23.) Exception, by the owner's later choice the same day: the release waits for Dust Alert (real dust data, PR-066).
- **Scope as the owner ruled it on 2026-12-23.** The backlog sheet shows these items with Version 1.0.2 (`docs/post-release/`). The titles of the backlog items were rewritten on 2026-12-23; the PR numbers below did not change.
  - App, ready to build with no open decision: the Daily Report wording leftovers (PR-080), finishing an interrupted "Delete my data" (PR-063), the message when notification settings could not be saved (PR-069).
  - App, waiting for a ticket here: the wizard metrics slider (PR-004), the notifications switch tap (PR-006), the opening frame-drop check (PR-011), the gradient wordmark in the opening animation (new, no backlog item yet). The report screen green on green (PR-072) and the wizard tiles green (PR-073) are Done: the owner said on 2026-12-26 that the green theme is removed and the wizard is redesigned.
  - Large, in only if ready: WeatherKit as a second weather source (PR-039). Large, and the release waits for it: real dust data, as the yes/no Dust Alert (PR-066). The HealthKit connection left 1.0.2 by the owner's ruling of 2026-12-23 (see Out of scope).
  - Store page: the privacy and support links to timeit.ae (PR-090), the animated gradient title (PR-089).
  - Hosting, the owner's own tasks with dates: database backups on the higher Railway plan, 2026-12-25 (PR-070); deploy settings out of `railway.json`, before 2027-01-01 (PR-068).
- **Figma:** the owner started a new working file on 2026-12-23 and the old file is now the archive. The rules for agents in the new file are the ticket "The Figma rules every agent follows"; the four tickets that need a Figma frame wait for it. An inventory of the Figma rules already written is on that ticket. The dust app part waits for the same ticket.
- **Standing rules for every session on this map:** fetch from GitHub first. Ask the owner for the priority of a new backlog item; never file a placeholder. A backlog change ends with the export (`python3 tools/post_release_export.py`), a commit and a push in the same step: the owner's Google Sheet reads `backlog.csv` from GitHub by itself, and no copy is uploaded (owner, 2026-12-23; rules in `docs/post-release/README.md`). Figma comes before code for anything people see. Questions to the owner: one at a time, in plain words, with numbered lists.
- **Skills to consult:** `grilling` and `domain-modeling` for grilling tickets; `prototype` for prototype tickets; `research` for research tickets. Domain words: `docs/CONTEXT.md`.

## Decisions so far

<!-- one line per resolved ticket: its name as a link, then the gist of the answer -->

- [HealthKit with no screen: Apple's rules](issues/01-healthkit-with-no-screen-apple-rules.md): no rule bans it outright, but three review guidelines and reported rejections point against it; the safest form is no HealthKit in the build until the version that shows steps.
- [A source for real dust data](issues/02-a-source-for-real-dust-data.md): Open-Meteo's air quality API (CAMS) fits best, the current provider Meteosource is the runner-up, WeatherKit has none; dust forecasts reach only about 4 to 5 days of the app's 7.
- [WeatherKit beside the current weather source](issues/03-weatherkit-beside-the-current-weather-source.md): the data fits except hourly moon and the time zone, 500,000 calls a month are included, and Apple's credit and caching rules reach the app's screens and the server's cache.
- [What the WeatherKit work in 1.0.2 is](issues/04-what-the-weatherkit-work-in-1-0-2-is.md): hidden groundwork on the server only, done when a working reader is in place and switched off; a check with the owner's Apple key is the first step of the build, and the work never holds the app release.
- [What the HealthKit connection does in 1.0.2](issues/05-what-the-healthkit-connection-does-in-1-0-2.md): nothing in the 1.0.2 build; the connection is built on its own branch after the owner approves the steps screen in Figma, and merges with that screen.
- [How real dust comes back in 1.0.2](issues/06-how-real-dust-comes-back-in-1-0-2.md): as the yes/no "Dust Alert" from Meteosource's ground-level reading, dusty above the UAE's official daily limit; no dust value on the last 2 to 3 days means no rating there; the server ships first, and version 1.0.2 waits for Dust Alert. The app part needs a Figma frame.

## Not yet specified

- **The Figma files are unreliable and need a complete update.** The owner, 2026-12-23, in his words: "the figma pages, both of them, are unreliable and that a plan should be set to update it completely. this could include a seperate /edit-loop session where the main outcome is that the time it website, app, and app store header/screenshots...etc are all in one self contained figma file." No plan is written here on purpose: the owner sets it with the session that takes this up. Related ticket: [The Figma rules every agent follows](issues/14-the-figma-rules-every-agent-follows.md).
- **What a failed phone check adds.** If the frame-drop count is above zero, or the notifications switch does ignore a tap, a fix joins the list. Its size is unknown until the checks are done.
- **How often Dust Alert triggers on the official limit.** The provider's numbers read low (11 to 45 in Dubai on 2026-12-23) and the limit is 150, to be confirmed. The owner chose the official limit with no data check. If Dust Alert never triggers, the cut-off returns to him.

## Out of scope

- **Items the owner ruled out of 1.0.2 on 2026-12-23:** the Xcode 27 and library update (PR-054), onboarding v2 and the dad test (PR-014), the gold rating (PR-088), Fahrenheit as a setting (PR-002), paging the device selection in the push jobs (PR-029), the plain-language rework (PR-033), real marine data (PR-046), the weather data credit (PR-061), keeping the last good forecast across restarts (PR-062), real PostgreSQL in the automatic tests (PR-064). The stale Figma file item (PR-083) was closed and removed by the owner on 2026-12-26. The Jev concerns layer (PR-036) is deprecated and its row is removed.
- **The HealthKit connection and steps on the dashboard (PR-091).** Not in the 1.0.2 build: Apple's reviewers reject HealthKit with no screen that uses it. Ruling: [What the HealthKit connection does in 1.0.2](issues/05-what-the-healthkit-connection-does-in-1-0-2.md).
- **Build briefs, the test plan, the build number and the App Review submission steps.** The owner chose a map that ends at scope and order.
- **Which build method the 1.0.2 work uses.** A separate ruling after this map closes.
