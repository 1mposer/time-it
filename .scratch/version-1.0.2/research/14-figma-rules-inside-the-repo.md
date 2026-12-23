# Figma rules written inside this repo

Purpose: this file lists every rule about working in Figma that is written in this repo, with its place, so the session that writes the rules for the new file knows what exists, what repeats, what conflicts and what is out of date.

Read on 2026-12-23. `F` below means `docs/design/FIGMA.md` (282 lines, about 90 KB). "Old file" = "Main - Time it" (key in F:5). "New file" = the working file started 2026-12-23. Wording is quoted only where it matters.

## Rules found

### 1. What comes first, and the approval gate

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Every UI change is made in Figma and approved by the owner before it reaches code. "The design file may run ahead of the app; the app must never run ahead of the design file." Pure logic is not gated. | docs/adr/0008-figma-first-ui-gate.md:5-7 | 2026-08-11, owner | yes |
| "Nothing user-visible is mirrored to code until the owner approves the frames." Scratch work lives on "mess around"; polished results graduate to the Screens pages. | F:78 | owner, ADR-0008 | partly: the page names are old |
| Figma first for anything that adds an element or changes layout. Copy-only hints may ship without a frame if the owner rules so. | docs/issues/current/implement-spec-fresh-eyes-ux.md:22; spec-request-fresh-eyes-ux.md:55 | none | yes (the exception is a spec rule) |
| A pushed UI item "needs a Figma frame first (ADR-0008)". Items repeat it: PR-017, PR-066. | docs/post-release/items/PR-017-*.yaml:17; PR-066-*.yaml:25 | none | yes |
| Frames are approved before code, then "Figma frames do not graduate until the code is owner-accepted on the simulator". | F:199, F:212, F:228 | owner, 2026-11 | unclear: two different graduation orders (see conflicts) |
| Standing rule: "Figma comes before code for anything people see." | .scratch/version-1.0.2/map.md (Notes, standing rules) | owner, 2026-12-23 | yes |
| Owner rule: a new look starts code only "when I see all the screens in figma and approve". | F:274; PR-081 line 24 | owner, 2026-12-18 | yes (one-time case) |
| Code-first exception: a same-day prune pass was done "code-first" by owner instruction. | F:128 | owner, 2026-09-01 | n/a (one-off) |
| Two-home rule: design values (tokens, palette, type, spacing, geometry, frame contents) are never written in a doc. Figma is design truth. Code is shipped truth. Docs hold only addresses and gate state. | docs/adr/0009-tiered-doc-truth.md:10; F:3; F:70; docs/STATUS.md:22; ios/guidelines/Guidelines.md:3,10; ios/README.md:5 | 2026-08-12 | yes |

### 2. Pages, layout, and where a new frame goes

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Old page map: foundation pages (Color, Typography, Spacing), component sheets, "Screens - Light", "Screens - Dark", "Mess around" scratch page, archive divider page. | F:36-51 | live check 2026-09-30 | no: names and ids of the old file |
| Screens pages are in titled rows with named row headers (the row names are listed). | F:51, F:127, F:240-248 | agent pass, 2026-09-01 and 2026-12-14 | no: old file |
| New frames are drawn on "Mess around" first. Graduate to Screens pages on the owner's tick, then spec, then build. | F:78, F:175 (ruling 9) | owner, 2026-10-06 | unclear: needs a scratch page in the new file |
| Replaced frames are moved to an archive section, not deleted (same node ids). | F:238 | 2026-12-14 | unclear |
| Save a named file version before replacing pages. | F:238 | 2026-12-14, agent | yes (practice, one case) |
| A new flow gets its own new page. Built "fresh". "Sections 7 and 8 pages and the existing Screens pages are never edited (as-built history)". | F:116; docs/issues/ROADMAP.md:15 (item 12); docs/research/onboarding-tester-evidence-2026-08.md:28 | owner, 2026-08-22 | unclear: tied to onboarding v2 |
| Scratch rows carry a dated header such as "... (scratch, pending owner)". Lane nodes use a prefix (`B/...`, `A/...`). | F:179, F:205, F:216 | agents, 2026-10 / 2026-11 | partly |
| A build-reference page holds clones of approved screens. The code is built from it. | F:278 | 2026-12-18 | unclear |
| New frames are 393x852. "Screens grid: y=200, x steps of 460". New page-level nodes land at (0,0): place them. | F:74, F:21 | none | partly |
| Prototype hygiene: one named flow start per page. | F:143 | Fable review, 2026-10-01 | yes |
| One reference board per flow: only owner-approved pins, owner prunes rejected ones. | F:115 | 2026-08-24 | no: onboarding only |

### 3. Names of frames and layers

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Frame names follow the "Area / Screen" style, for example "Dashboard / Loaded", "Activity Detail v3 / Nocturnal (10pm)". Seen as practice, not stated as a rule. | F:141, F:128 | agents | unclear: practice only |
| Lane nodes are named with a lane prefix (`B/...`, `A/...`). | F:205, F:216 | agents | no |
| "Call a mock surface a 'screen', never a 'phone'." | CLAUDE.md:466; F:191 | owner, 2026-11-01 | yes |
| "Each stale layout must have an orange outline" is NOT written in this repo (only in the owner's global file). | none | - | see "Topics with no rule" |

### 4. Status marks (stale, deprecated, approved, gates)

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Gate state is recorded in F (sections end with "Gate state (ADR-0008): ..."). A gate change updates ROADMAP row, STATUS snapshot and F in one commit. | CLAUDE.md:463; docs/issues/current/build-10-lanes.md:36; handoff-depth-pass.md:61 | owner, 2026-10 | partly: F will change |
| Deprecated or replaced frames move to an archive; none are deleted without owner leave. Delete only "owner-authorised". | F:142, F:156, F:181, F:238 | owner, 2026-10 | unclear |
| No mark such as a coloured outline or name prefix is defined in this repo. | none | - | gap |
| PR-083 acceptance: "no page holds a superseded round or an outdated screen beside a current one". | docs/post-release/items/PR-083-*.yaml (acceptance) | owner, 2026-12-14 | yes, but the owner ruled PR-083 out of 1.0.2 (map.md, Out of scope) |

### 5. Variables, styles, tokens, components (old file)

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Bind only the `Semantic` collection. `Primitives` are referenced through Semantic. `Layout` holds spacing and radius. | F:55, F:59-60 | owner, 2026-07 | no: new file has no variables (issue 14, comments) |
| `Theme colors` is a frozen mirror of `Theme.swift`: do not modify, do not bind. `App Colors` is legacy: never bind. | F:61-62, F:81 | owner | no |
| "Redundancy rule (owner's standing instruction): before creating any token, component, or style, check the foundations". | F:64 | owner | yes in idea, no in names |
| A new effect style needs an owner ruling. Reuse the three existing effect styles. | F:58 | owner | no: old styles |
| Text styles are `TimeIt/*` (SF Pro only); the card title style is `TimeIt/Title 17`. | F:57, F:70, ios/guidelines/Guidelines.md:30 | owner, 2026-10-31 | no: new file has no styles |
| Standing rule: "every final decision must be reflected on the Foundation page's token pages in Figma". | F:187 (ruling 10a) | owner, 2026-10-31 | unclear: Lane A ruling (F:222) says the token write is "held for the owner's word" |
| Dark `gradient/*` tokens are raw values, not aliases. | F:56 | owner, 2026-10-31 | no |
| Header gradient is a temperature encoding for the header only, never buttons or accents. Elevation: exactly two levels. | F:68, F:70, F:172 | owner, 2026-07 / 2026-10 | yes (design rule) |
| Week dots: "the one way to show days" on every surface. Lives in component `517:73`. Seven dots from today. | F:152-154; ios/guidelines/Guidelines.md:68 | owner, 2026-10-02 | rule yes, component no |
| Icons are SF Symbol glyphs as SF Pro text nodes. Generic controls come from the Apple iOS 18 kit: "do not rebuild them". On Linux use the listed codepoints; "never guess a PUA value". | F:25-34 | agents, 2026 | partly: kit key may be per file |
| "variable library with light and dark modes" is a backlog build job, not started. | docs/post-release/items/PR-087-*.yaml | owner, 2026-12-18 | yes: names the gap |
| Pages state SF Pro Rounded; every audited row's default is pruned. | F:218 | owner, 2026-11-11 | unclear |

### 6. Spacing, type, light and dark

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Spacing: a parent level gets about 1.4 times the spacing of its child level, on 8-point steps, or 4-point steps when closer. | F:79 | owner, 2026-12-18 | yes |
| `space/*` = 4, 8, 10, 14, 16 and radii in `Layout`. | F:59 | owner | no (collection missing) |
| Depth rulebook "quiet": card radius 16, no hairline, one shared float shadow, separation by space (12 between modules, 24 before a group). | F:172 | owner, 2026-10-06 | unclear: design values live here against ADR-0009 |
| HIG tap target 44 pt. | F:97, F:107, F:171 | owner DOD, 2026-08 | yes |
| Dynamic Type on touched surfaces: text styles, intrinsic heights. | F:174 | owner, 2026-10-06 | yes |
| Dark is made as a separate frame: a clone with `explicitVariableModes` Semantic to Dark at the frame root. | F:45, F:142 | agents | no: no modes in new file |
| Light and Dark frames sit on separate pages (Screens - Light, Screens - Dark) and each light frame has a dark twin. | F:45, F:197 | agents, 2026-11-04 | no: new file puts both on one page |
| All floating controls are Liquid Glass; the sheet is the system sheet. | F:210, F:218 | owner, 2026-11-11 | design rule |

### 7. What an agent may never change

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| `Theme colors` and the as-built page stay untouched. | F:61, F:81 | owner | no |
| §7 and §8 pages and the existing Screens pages are never edited (onboarding pass). | F:116 | owner, 2026-08-22 | no |
| Do not delete or change anything the owner has not authorised: runs record "no denied op", "owner-authorized delete". | F:156, F:181, F:183 | owner | yes as habit |
| Do not hand-write the fileKey: "Copy the key from line 5 of this file". It is case-sensitive. | F:13 | 2026-10-06 | no: new key |
| The `fileKey` of the new file is not in the repo yet ("the link is in FIGMA.md once that file is updated"). | issue 14 (Question) | 2026-12-23 | gap |

### 8. Who may call Figma tools

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| "The orchestrator never runs the hands-on checks itself": Figma enumerates, screenshots, access probes are delegated. Opus implements, Sonnet verifier re-enumerates, orchestrator judges. Do not call `use_figma` from the orchestrating session. | CLAUDE.md:467 | owner, 2026-10-30 | yes |
| Delegation ladder: small bounded tasks to Sonnet (also small Figma fixes with exact node ids); judgement to the orchestrator; advice to a brief Opus consult. | CLAUDE.md:467 | owner, 2026-10-30 | yes |
| Exception: orchestrator may act if the owner says "do it yourself" (2026-11-05, code tunes). | docs/issues/current/handoff-depth-pass.md:63 | owner | yes |
| Check MCP auth before spawning an agent that needs Figma; if not connected, ask the owner to run `/mcp`. | CLAUDE.md:465 | owner | yes |
| Load the `figma-use` skill before any `use_figma` call; at most 10 ops per call; return node ids. | F:80; handoff-depth-pass.md:68 | none | yes |
| Expensive Figma surfaces are "single-shot": one session, one written deliverable, never re-driven for a second look. | docs/issues/current/build-10-lanes.md:104 | build 10 | unclear |
| Multi-agent design edit pipeline is the `edit-loop` skill: Sonnet proposers, Opus judge, orchestrator review, owner approval. | CLAUDE.md:466; F:191 | owner, 2026-11-01 | yes (skill is outside the repo) |
| Tool quirks: `get_metadata` is broken for the old file; one page switch per `use_figma` call; `createAutoLayout()` frames get a default white fill; `setBoundVariableForPaint` and `clone()` drop paint opacity; load fonts before text edits. | F:15-24 | agents, 2026-09 / 10 | partly: `get_metadata` fault is file-specific, the others are tool facts |

### 9. How work is proved, and how the owner approves

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| Verifier reports node ids plus evidence (live enumerate and screenshots). | CLAUDE.md:467; F:140 | owner, 2026-10-30 | yes |
| Figma inventory comes only from a live enumerate (pages and row headers). Diff what you find against the docs; record drifts in the same pass. Never write counts or positions of canvas items in docs. | CLAUDE.md:461; F:15 | owner, 2026-10-01 retro | yes |
| Owner decisions go out as one artifact page: a screenshot per frame, a one-line ask each, paginated, one question per view, a note box, a reply box. | CLAUDE.md:459-460 (section "Agent workflow rules") | owner, 2026-11-13 / 15 | yes |
| Owner approvals are recorded with date and words in F ("Gate state ... approved"). | F:93, F:138, F:147, F:212, F:222, F:228, F:232, F:234, F:276 | owner | yes as habit |
| A picture check shows a screen only when it should match an approved frame (not in repo). | none | - | see "Topics with no rule" |
| Use native SF Symbols for icons: owner approved a screen "if these are native iOS sf symbols". | F:234 | owner, 2026-12-14 | yes |

### 10. How docs record Figma state

| Rule | Where | Date / author | Fits the new file? |
|---|---|---|---|
| F "carries addresses and gate state, not inventory". Volatile facts have one home; link, do not restate. | CLAUDE.md:7, 461; docs/adr/0009-tiered-doc-truth.md; F:15; docs/STATUS.md:21-22 | ADR-0009, 2026-08 | yes |
| After a Figma pass, F "states what the file holds" (PR-083 acceptance). | PR-083 (acceptance) | owner, 2026-12-14 | conflicts with the live-only rule |
| Doc-only batches auto-commit and push, one batch per owner ruling. | CLAUDE.md:464 | owner, 2026-10-01 | yes |

### 11. Code-to-Figma link (Swift)

94 comment lines in `ios/TimeIt/**/*.swift` mention Figma. Rules in them, in short:
- `Theme.swift:43-47, 302`: Figma holds design truth. Code is the "shipped-truth home" for colour tokens, `space/*` and radii (ADR-0009).
- `ScaledType.swift:3-16`: text scales FROM its Figma size. At default Dynamic Type the size equals the Figma size. Figma holds the sizes. The code holds how they scale.
- `Theme.swift:549-561, 713`: shadow and blur values are converted. SwiftUI radius is "about half a Figma blur".
- `TierGradient.swift:15`: colours live in Figma and Theme. One code home: `Theme.sliceStops(for:)`.
- Many files cite Figma node ids or frame names as source of numbers (for example `WeekDots.swift:16`, `ScoreRingView.swift:3`, `OpeningSequence.swift:9`). These ids are for the old file.
- Fit: the link rule "Figma size to code size" is reusable. All cited ids and frame names point to the old file.

## Same rule in more than one place

| Rule | Places | Same wording? |
|---|---|---|
| Frames precede code | ADR-0008:5; F:78; CLAUDE.md map "Figma comes before code" (.scratch map.md); docs/STATUS.md:40; docs/issues/ROADMAP.md:75; ios/README.md:8; implement-spec-fresh-eyes-ux.md:22; spec-request-fresh-eyes-ux.md:55; implement-spec-push-client.md:6; implement-spec-beta-feedback.md:3; PR-017, PR-066 | Different. ADR is strict. The two fresh-eyes specs allow a copy-only exception. |
| No design values in docs | ADR-0009:10; F:3, F:70; STATUS.md:22; Guidelines.md:3,10; ios/README.md:5; Theme.swift:43-47 | Same idea, different wording. |
| Live enumerate only | CLAUDE.md:461; F:15; handoff-depth-pass.md:61 | Near-copy. |
| Orchestrator does not run Figma checks | CLAUDE.md:467; handoff-depth-pass.md:63 | Second adds the "do it yourself" exception. |
| Status or gate change touches ROADMAP + STATUS + F together | CLAUDE.md:463; build-10-lanes.md:36; handoff-depth-pass.md:61 | Near-copy. |
| Never "phone", say "screen" | CLAUDE.md:466; F:191 | Same ("mirrored in CLAUDE.md"). |
| Week dots are the one way to show days | F:152-154; ios/guidelines/Guidelines.md:68 | Different length; the Guidelines version adds forecast order. |
| Spacing 1.4x rule | F:79 only in the repo (also in the owner's memory, not in the repo) | One place. |
| Use `figma-use` skill; `get_metadata` broken | F:16, F:80; handoff-depth-pass.md:68 | Same. |
| Meaning of "drawn frame" vs "logical screen" | ios/GLOSSARY.md:92-103; F:2 | One home, but it cites the wrong F section (§2 holds no frame inventory). |
| Orchestrator, MCP auth check | CLAUDE.md:465 only | One place. |
| Dark twin or dark clone method | F:45, F:142, F:197 | Repeated inside F. |
| Owner decisions on one interactive page | CLAUDE.md:460 only in the repo | One place. |

## Rules that conflict

1. **Where inventory lives.** CLAUDE.md:461 and F:15 say F holds "addresses and gate state, never inventory". But F:36-51 lists a page map, and F:128-266 lists hundreds of frame node ids and row headers. ios/GLOSSARY.md:98 points to "FIGMA.md §2" for a frame inventory. PR-083 asks that F "states what the file holds after the pass".
2. **Who may delete.** F:142 and F:156 delete frames "owner-authorized". F:238 moves old frames to an archive "not deleted". F:181 says "delete the duplicate" style. No single rule says when to delete or archive.
3. **Gate order.** ADR-0008:5 ("approved before code, no provisional rendering") conflicts with F:128 ("code-first", owner instruction), F:195 (coding started before graduation), and build-10-lanes.md:91 (a "mini edits" lane: code, simulator, owner rules). Each is an owner exception, but no rule lists the allowed exceptions.
4. **Graduation.** F:78 and F:175: scratch on "mess around", graduate to Screens on the owner's tick. F:199, F:212, F:228: nothing graduates until the owner accepts the build on the simulator. F:238 and F:278: approved sets are cloned to Screens pages or a build-reference page before code.
5. **ADR-0008 points to the wrong section.** ADR-0008:9 says "§6 gate, §7 backlog". F §7 is a finished pass record, not a backlog.
6. **Spacing rule vs token scale.** F:79: 8-point steps, or 4-point when closer. F:59: `space/*` = 4, 8, 10, 14, 16. F:146, F:169: a "10pt rhythm" and "padding 16" are used. 10 and 14 are not 8 or 4 steps.
7. **Token authority vs prune.** F:61-62 say "Theme colors" and "App Colors" are never modified or bound. F:218 (Lane A) says "token prune" and `text/on-gradient` becomes `text/on-fill`. F:55 still lists `text/on-gradient`. F:222 says the token writes are "held".
8. **Token reflection rule.** F:187: every final decision must be reflected on the Foundation page token pages. F:222: the ruled values are "not yet written", held for the owner. The two never reconcile.
9. **Light and dark layout.** F:45, F:197 and F:240: separate pages, dark = variable mode on the frame root. Issue 14 (second read): the new file has light and dark as separate frames with no mode set, told apart by a label.
10. **Orchestrator and Figma.** CLAUDE.md:467 forbids `use_figma` from the orchestrator. handoff-depth-pass.md:63 allows it on the owner's word. Not a true conflict (the exception is written), but the exception is only in a handoff note.
11. **"No Window" look.** F:170 (never red), F:181 (rejected), F:187 (grey), F:197 (light red). These are design rulings that supersede each other inside one section; a reader must read to the end.

## Out of date

F is written for the old file ("Main - Time it", now the archive). Rough size, by line count of F (282 lines):

| Part of F | Lines | What it is |
|---|---|---|
| §1 Access and tool gotchas (F:11-34) | 24 | Mixed. About 14 lines are tool facts that may still hold (auto layout fill, opacity quirks, fonts, SF Symbols). The fileKey, `get_metadata` fault and the library key are old-file only. |
| §2 Page map (F:36-51) | 16 | Old page names and node ids. Out of date. |
| §3 Token truth (F:53-64) | 12 | Old collections, variable ids, style names. Out of date (new file has none). One rule (redundancy) is reusable. |
| §4-§6 (F:66-81) | 16 | Design rules and workflow rules. The §6 rules (gate, spacing, `figma-use`) are the most reusable part. |
| §7-§8 (F:83-109) | 27 | Pass records for old frames. History only. |
| §9 Onboarding (F:111-121) | 11 | Old pass record. Holds a "Vocabulary rule": the words "range" and "threshold" never appear on those screens (F:117). |
| §10-§12 (F:123-199) | 77 | Pass records and rulings, with a lot of node ids. History, plus design rulings that now live in code. |
| §13-§15 (F:201-228) | 28 | Lane records and gate states. History. |
| §16-§17 (F:230-282) | 53 | 2026-12-14 and 2026-12-18 passes. Two tables of old node ids (F:240-266, about 27 lines). Gate states. History. |

Totals (rough): about 25 lines are rules or tool facts that may carry over (§1 part, §4-§6). About 255 lines are addresses, node ids, gate state and pass history. F contains about 477 backticked node ids. Some design rulings in §11-§15 are rules for the app, not for working in Figma; they are also in code.

Other out-of-date items:
- ios/GLOSSARY.md:3, 98: "wizard redesign (July 2026 Figma work)" and the "9 drawn frames" count. The wizard is now five steps. The count is a countable fact that CLAUDE.md:461 says not to restate.
- ios/README.md:8: names the old file and key as "the UI source of truth".
- docs/adr/0004-day-bucketed-rating-wire-shape.md:59: cites the "wizard mind-map page", which F:49 says was deleted.
- ios/guidelines/Guidelines.md:154: "Light mode only at launch"; the app has dark mode now.
- docs/STATUS.md:31-32, 40: status lines tied to the old Figma sections.
- docs/issues/current/handoff-depth-pass.md:44, 55, 68: names old-file graduation steps.
- PR-083 and PR-087: written for the old file. The map lists PR-083 as out of 1.0.2.
- Swift comments: node ids and frame names of the old file (see section 11).

## Topics with no rule

From the topic list:
- Names of frames and layers: no stated rule. Only practice (see section 3). Issue 14 found four naming patterns in the new file.
- Status marks: no stale mark and no deprecated mark are defined in the repo. The orange `Meta / Stale outline` style and the red "deprecated" outline are not written anywhere here. Verified: grep for "stale outline", "orange outline", "red outline", "DEPRECATED" finds only issue 14.
- "Edit in place for a small change" and "one current set per page": not written in the repo.
- "No half-built screen for approval": not written in the repo.
- Naming or structure of pages in the new file: none (old page map only).
- Where the variables, styles and components of the new file live: no rule (issue 14 says this is the first thing to settle).
- Light and dark in the new file: no rule.
- Approval record format: only a habit in F (date plus owner words).
- Delete versus archive: no single rule.
- Who writes the file key and link of the new file: no rule; the link is not in the repo.
- Branches or file versions: one practice (named version, F:238), no rule.
- Access and permissions: one test-style note about edit access (F:13); nothing for the new file.

## Not checked

- Did not read: docs/issues/completed/, docs/audit/ (skipped as told). No current file was found that points to a Figma rule living only there, except that F:93 and F:160 link archived roadmap items as records, not rules.
- Did not read every word of F's long pass records (§7, §10-§16). I read each line to its first 600 characters, and the tails of lines 55-56, 128, 172, 181, 187, 191, 195-199, 218, 232-236. I did not read the tails of some lines (for example 87-89, 95-99, 105-109, 116, 121, 129, 136-158, 179-189). They hold node ids and pass history. A rule could hide in them.
- Did not read docs/personalization_grill.md, docs/research/mobbin-fade-references-2026-10-30.md, docs/issues/deferred/* beyond the grep lines, nor design-lead-report and the other PR items (PR-001, 018, 019, 076, 081, 082, 084, 091) beyond their Figma lines.
- `.claude/` in the repo: no Figma rule and no Figma skill. Skills named in notes (`edit-loop`, `figma-use`) live outside the repo and were not read.
- Swift: only the grep lines were read, not whole files.
- Line numbers are from the files as of 2026-12-23; the CLAUDE.md line numbers (459-467) are approximate by ±1.
- The owner's global file and memory hold more Figma rules (orange stale outline, red deprecated outline, edit in place, 1.4x rule). These are outside the repo and not inventoried here.
