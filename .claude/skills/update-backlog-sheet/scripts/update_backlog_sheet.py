#!/usr/bin/env python3
"""Publish the product backlog so the owner's Google Sheet shows it.

The Google Sheet is never created, uploaded or edited by this script or by an
agent. The sheet reads docs/post-release/backlog.csv from GitHub by itself.
So "update the sheet" means: write the CSV file again from the item files,
commit it with the items, push, and wait until GitHub serves the new file.

Without --message the script only checks and writes the CSV file (a dry run).
With --message it also commits docs/post-release, pushes, and waits for GitHub.

Run from anywhere:
    python3 .claude/skills/update-backlog-sheet/scripts/update_backlog_sheet.py
    python3 .claude/skills/update-backlog-sheet/scripts/update_backlog_sheet.py --message "Backlog: ..."

Standard library only.
"""
import argparse
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[4]
BACKLOG_DIRECTORY = "docs/post-release"
BACKLOG_CSV_PATH = REPOSITORY_ROOT / BACKLOG_DIRECTORY / "backlog.csv"
EXPORT_TOOL = "tools/post_release_export.py"

# The one sheet. Its id never changes, because nothing ever makes a new file.
SHEET_LINK = "https://docs.google.com/spreadsheets/d/1Yb7urOy-9Ipx87PnzCTX2OwdfTHew1igvSz2oBwMsNY/edit"
# The address the sheet's Data tab reads. If this changes, change cell Data!A1 too.
PUBLISHED_CSV_ADDRESS = "https://raw.githubusercontent.com/1mposer/time-it/main/docs/post-release/backlog.csv"

# GitHub serves a raw file from a cache for up to about 5 minutes after a push.
PUBLISH_WAIT_SECONDS = 420
PUBLISH_POLL_SECONDS = 20


def run_command(command_arguments, failure_explanation):
    """Run one command in the repository root. Stop the script when it fails."""
    completed_process = subprocess.run(
        command_arguments, cwd=REPOSITORY_ROOT, capture_output=True, text=True)
    command_output = (completed_process.stdout + completed_process.stderr).strip()
    if completed_process.returncode != 0:
        print(f"STOPPED: {failure_explanation}")
        print(command_output)
        sys.exit(1)
    return command_output


def stop_when_local_branch_is_not_current():
    run_command(["git", "fetch", "--quiet"], "git fetch failed.")
    current_branch_name = run_command(
        ["git", "rev-parse", "--abbrev-ref", "HEAD"], "could not read the branch name.")
    if current_branch_name != "main":
        print(f"STOPPED: the branch is '{current_branch_name}'. The sheet reads the main branch.")
        sys.exit(1)
    commits_behind_remote = run_command(
        ["git", "rev-list", "--count", "HEAD..origin/main"], "could not compare with origin/main.")
    if commits_behind_remote != "0":
        print(f"STOPPED: main is {commits_behind_remote} commit(s) behind GitHub. Pull first.")
        sys.exit(1)


def check_and_write_backlog_csv():
    run_command(
        [sys.executable, "-m", "unittest", "discover", "-s", "tools", "-p", "test_*.py"],
        "the export tool's own tests fail. Do not publish.")
    print(run_command(
        [sys.executable, EXPORT_TOOL],
        "an item breaks the schema or a column rule. Fix the item file, then run again."))
    print(run_command(
        [sys.executable, EXPORT_TOOL, "--check"],
        "the CSV file does not match the items after the export."))


def list_changed_backlog_files():
    status_output = run_command(
        ["git", "status", "--porcelain", "--", BACKLOG_DIRECTORY], "git status failed.")
    return [status_line for status_line in status_output.splitlines() if status_line.strip()]


def stop_when_other_files_are_staged():
    """The commit must hold the backlog only, so a server change never rides along."""
    staged_file_paths = run_command(
        ["git", "diff", "--cached", "--name-only"], "could not read the staged files.").splitlines()
    staged_paths_outside_backlog = [
        staged_file_path for staged_file_path in staged_file_paths
        if not staged_file_path.startswith(BACKLOG_DIRECTORY + "/")]
    if staged_paths_outside_backlog:
        print("STOPPED: files outside the backlog are staged. Unstage or commit them first:")
        for staged_file_path in staged_paths_outside_backlog:
            print(f"  {staged_file_path}")
        sys.exit(1)


def commit_and_push_backlog(commit_message):
    stop_when_other_files_are_staged()
    run_command(["git", "add", "--", BACKLOG_DIRECTORY], "git add failed.")
    run_command(["git", "commit", "--quiet", "-m", commit_message], "git commit failed.")
    run_command(["git", "push", "--quiet"], "git push failed. The commit exists locally only.")
    print(run_command(["git", "log", "--oneline", "-1"], "git log failed."))


def read_published_csv_text():
    # A changing query value asks GitHub's cache for a fresh copy.
    address_with_cache_breaker = f"{PUBLISHED_CSV_ADDRESS}?check={int(time.time())}"
    try:
        with urllib.request.urlopen(address_with_cache_breaker, timeout=20) as response:
            return response.read().decode("utf-8")
    except OSError:
        return None


def wait_until_github_serves_the_new_csv():
    local_csv_text = BACKLOG_CSV_PATH.read_text(encoding="utf-8")
    seconds_waited = 0
    while seconds_waited <= PUBLISH_WAIT_SECONDS:
        if read_published_csv_text() == local_csv_text:
            print(f"GitHub serves the new backlog ({seconds_waited} s after the push).")
            return True
        time.sleep(PUBLISH_POLL_SECONDS)
        seconds_waited += PUBLISH_POLL_SECONDS
    print(f"NOT CONFIRMED: after {PUBLISH_WAIT_SECONDS} s GitHub still serves the old backlog.")
    print(f"Check by hand: {PUBLISHED_CSV_ADDRESS}")
    return False


def main():
    argument_parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    argument_parser.add_argument(
        "--message",
        help="Commit message. Given: commit docs/post-release, push, wait for GitHub. "
             "Not given: check and write the CSV file only.")
    parsed_arguments = argument_parser.parse_args()

    stop_when_local_branch_is_not_current()
    check_and_write_backlog_csv()

    changed_backlog_files = list_changed_backlog_files()
    if not changed_backlog_files:
        print("Nothing to publish: the backlog on this machine has no uncommitted change.")
        github_is_current = read_published_csv_text() == BACKLOG_CSV_PATH.read_text(encoding="utf-8")
        print("GitHub serves this backlog." if github_is_current
              else "GitHub does not serve this backlog yet (unpushed commit, or its cache is old).")
        print(f"Sheet: {SHEET_LINK}")
        return 0 if github_is_current else 1

    print("Changed backlog files:")
    for status_line in changed_backlog_files:
        print(f"  {status_line}")

    if not parsed_arguments.message:
        print("Dry run: nothing committed. Run again with --message to publish.")
        return 0

    commit_and_push_backlog(parsed_arguments.message)
    github_serves_new_csv = wait_until_github_serves_the_new_csv()
    print("The sheet reads it within about an hour. No action in the sheet is needed.")
    print(f"Sheet: {SHEET_LINK}")
    return 0 if github_serves_new_csv else 1


if __name__ == "__main__":
    sys.exit(main())
