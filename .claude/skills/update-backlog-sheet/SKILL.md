---
name: update-backlog-sheet
description: Publishes a change in the time-it product backlog to the owner's Google Sheet with one script, without ever creating, uploading or editing a sheet. Use when a backlog item (docs/post-release/items/PR-NNN-*.yaml) is added or changed, when the owner asks to update, refresh or sync the product backlog or its Google Sheet, or when the sheet shows old or wrong rows.
---

# Update the backlog sheet

Purpose: one way, done by a script, to make the owner's Google Sheet show the current backlog.

## How it works

- The item files in `docs/post-release/items/` are the source of truth.
- `tools/post_release_export.py` writes `docs/post-release/backlog.csv` from them.
- The Google Sheet "Time it - Product Backlog" reads that CSV file from GitHub by itself. Its link is fixed (printed by the script).
- So an update is: edit item files, run the script, done.

## Never

- Never create a new sheet, upload a file to Drive, or copy the sheet.
- Never write a value into a sheet cell. Every tab is a formula over the `Data` tab.
- Never edit `backlog.csv` by hand. The script writes it.
- Never pick a priority or a version for an item yourself. Ask the owner.

## Steps

1. Edit or add the item files. Field rules: `docs/post-release/schema.yaml`. Column rules: `docs/post-release/README.md`.
2. Dry run. It tests the tool, checks every item, and writes the CSV file:

   ```
   python3 .claude/skills/update-backlog-sheet/scripts/update_backlog_sheet.py
   ```

3. If it prints `STOPPED`, fix the item file it names and run step 2 again. Do not change the tool to make an item pass.
4. Publish. This commits `docs/post-release` only, pushes, and waits until GitHub serves the new file:

   ```
   python3 .claude/skills/update-backlog-sheet/scripts/update_backlog_sheet.py --message "Backlog: <what changed, in plain words>"
   ```

   Follow the owner's commit rules for the message (no `Co-Authored-By` line).
5. Report to the owner in one or two lines: what changed, and that the sheet follows within about an hour.

The script stops, and changes nothing on GitHub, when: the branch is not `main`, `main` is behind GitHub, a test fails, an item breaks a rule, or a file outside the backlog is staged.

## A change that is more than the backlog

A status change often belongs with other files (the ROADMAP row, `docs/STATUS.md`). Then commit all of it yourself in one commit, after the dry run. Afterwards run the script with no `--message`: it reports whether GitHub serves the current backlog.

## When the sheet looks wrong

- Every tab shows `#REF!`: the owner must open the sheet in a desktop browser and click "Allow access" once. Tell him; you cannot do it.
- Old rows after more than an hour: run the script with no `--message`. If GitHub serves the current backlog, the fault is in the sheet: check that cell `Data!A1` still holds the `IMPORTDATA` formula with the address in the script.
- A CSV column was added, removed or moved: the view tabs read the `Data` tab by column position. Change their formulas in the same piece of work, and tell the owner.
