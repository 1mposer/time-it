#!/usr/bin/env python3
"""Check docs/post-release/items/*.yaml and write docs/post-release/backlog.csv.

The item files are the one source of the product backlog. This tool checks every item against the
schema and against the column rules below, then writes backlog.csv. The owner's Google Sheet reads
that CSV file from GitHub by itself, so there is no copy to upload and no copy that can go stale.

The column rules (owner, 2026-12-23). Each rule keeps one fact in one column, so two columns can
never disagree:

1. "Done" is a Status value only. A Done item has `fixed_in`. No other item has it.
2. "Reviewed by owner" is yes when the item has `reviewed: yes`, has a version, or is Done.
   Only the owner's ruling sets a version, so such an item is reviewed by definition.
3. "Scheduled" means exactly: the item has a version and the work has not started.
4. "Needs decision" means exactly: the item holds an open question for the owner
   (`decision_needed`).
5. "Built" is none, part or all. A Done item is all. No other item is all.
6. "Reference" is one link per item: a repository path that exists, or a Figma frame as text.
7. A title has at most 8 words and at most 60 characters.

Run with `--check` to check only. The check also fails when backlog.csv does not match the items,
so a change to an item cannot be pushed without the new CSV file.

Standard library only (no PyYAML on the owner's Mac). Reads the flat YAML subset the schema
documents: `key: value` scalars, `key: |` block strings, `key:` followed by `  - item` lists, and
`[]` for an empty list.
"""
import csv, io, re, sys
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
ROOT = REPOSITORY_ROOT / "docs" / "post-release"
ITEMS = ROOT / "items"
OUT = ROOT / "backlog.csv"

AREAS = ["Server", "Dashboard", "Notifications", "Wizard", "Build", "Location",
         "Detail", "Opening", "Settings", "Docs"]
PRIORITIES = ["Critical", "High", "Medium", "Low"]
STATUSES = ["Needs decision", "Backlog", "Scheduled", "In progress", "Done"]

ENUMS = {
    "type": {"Bug", "Enhancement", "Polish", "Decision"},
    "priority": set(PRIORITIES),
    "status": set(STATUSES),
    "area": set(AREAS),
}
REQUIRED = ["id", "title", "type", "priority", "status", "area",
            "reported", "found_in", "source", "summary", "proposal", "acceptance"]

TITLE_MAX_CHARACTERS = 60
TITLE_MAX_WORDS = 8
# The values an item file may hold in `built` while the item is not Done. "all" belongs to Done.
BUILT_VALUES_BEFORE_DONE = {"none", "part"}
BUILT_VALUE_WHEN_DONE = "all"
# A reference that starts with this word names a Figma frame. The tool cannot check a Figma frame.
FIGMA_REFERENCE_PREFIX = "Figma"

# Fields that were removed from the item files. An item that still has one fails the check.
REMOVED_FIELDS = {"owner": "2026-12-23", "effort": "2026-12-23"}
# Fields that got a new name: old name, then the instruction shown to the editor.
RENAMED_FIELDS = {
    "triaged": "the field 'triaged' is now 'reviewed' (2026-12-23); write 'reviewed: yes', "
               "or delete the line when the owner has not reviewed the item",
}

# The CSV columns, in the order the owner reads them: what it is, where it stands, how urgent.
COLUMNS = [("id", "ID"), ("title", "Title"), ("status", "Status"), ("built", "Built"),
           ("priority", "Priority"), ("version", "Version"), ("reviewed", "Reviewed by owner"),
           ("type", "Type"), ("area", "Area"), ("reference", "Reference"), ("issue", "Issue"),
           ("reported", "Reported"), ("found_in", "Found in"), ("fixed_in", "Fixed in"),
           ("item_file", "Item file")]


def parse(text):
    """Read one item file (the flat YAML subset) into a dictionary."""
    data, lines, line_index = {}, text.splitlines(), 0
    while line_index < len(lines):
        line = lines[line_index]
        if not line.strip() or line.lstrip().startswith("#"):
            line_index += 1
            continue
        key_match = re.match(r"^([a-z_]+):\s*(.*)$", line)
        if not key_match:
            raise ValueError(f"unexpected line {line_index + 1}: {line!r}")
        key, rest_of_line = key_match.group(1), key_match.group(2).strip()
        if rest_of_line == "|":
            block_lines = []
            line_index += 1
            while line_index < len(lines) and (lines[line_index].startswith("  ")
                                               or not lines[line_index].strip()):
                block_lines.append(lines[line_index][2:])
                line_index += 1
            data[key] = "\n".join(block_lines).rstrip()
            continue
        if rest_of_line == "":
            list_entries = []
            line_index += 1
            while line_index < len(lines) and lines[line_index].startswith("  - "):
                list_entries.append(lines[line_index][4:].strip())
                line_index += 1
            data[key] = list_entries
            continue
        if rest_of_line == "null":
            data[key] = None
        elif rest_of_line == "[]":
            data[key] = []
        else:
            data[key] = rest_of_line.strip('"')
        line_index += 1
    return data


def is_blank(value):
    """True for a field that is absent, null, an empty string or an empty list."""
    return value in (None, "", [])


def find_field_errors(item_file_name, item):
    """The checks on one field at a time: required fields, allowed values and formats."""
    errors = [f"{item_file_name}: missing {field_name}"
              for field_name in REQUIRED if is_blank(item.get(field_name))]
    for field_name, allowed_values in ENUMS.items():
        if item.get(field_name) not in allowed_values:
            errors.append(f"{item_file_name}: {field_name}={item.get(field_name)!r} "
                          f"not in {sorted(allowed_values)}")
    for removed_field, removal_date in REMOVED_FIELDS.items():
        if removed_field in item:
            errors.append(f"{item_file_name}: the field {removed_field!r} was removed on "
                          f"{removal_date}; delete that line")
    for old_field_name, instruction in RENAMED_FIELDS.items():
        if old_field_name in item:
            errors.append(f"{item_file_name}: {instruction}")
    if "version" not in item:
        errors.append(f"{item_file_name}: missing version (write a release such as 1.0.2, or null)")
    elif item["version"] is not None and not re.match(r"^\d+\.\d+(\.\d+)?$", str(item["version"])):
        errors.append(f"{item_file_name}: version {item['version']!r} is not a release "
                      f"such as 1.0.2, or null")
    if not re.match(r"^PR-\d{3}$", str(item.get("id", ""))):
        errors.append(f"{item_file_name}: id {item.get('id')!r} is not PR-NNN")
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", str(item.get("reported", ""))):
        errors.append(f"{item_file_name}: reported {item.get('reported')!r} is not YYYY-MM-DD")
    issue = item.get("issue")
    if issue is not None and not re.match(r"^https://github\.com/[\w.-]+/[\w.-]+/issues/\d+$",
                                          str(issue)):
        errors.append(f"{item_file_name}: issue {issue!r} is not a full GitHub issue URL or null")
    return errors


def find_title_errors(item_file_name, item):
    """Rule 7: a title the owner can read in one glance."""
    title = str(item.get("title") or "")
    errors = []
    if len(title) > TITLE_MAX_CHARACTERS:
        errors.append(f"{item_file_name}: the title has {len(title)} characters; "
                      f"the limit is {TITLE_MAX_CHARACTERS}")
    if len(title.split()) > TITLE_MAX_WORDS:
        errors.append(f"{item_file_name}: the title has {len(title.split())} words; "
                      f"the limit is {TITLE_MAX_WORDS}")
    return errors


def find_reference_error(item_file_name, item, repository_root):
    """Rule 6: the one reference of an item is a path that exists, a Figma frame, or null."""
    if "reference" not in item:
        return [f"{item_file_name}: missing reference (write a repository path, "
                f"'{FIGMA_REFERENCE_PREFIX} ...' for a Figma frame, or null)"]
    reference = item["reference"]
    if reference is None:
        return []
    if not isinstance(reference, str) or not reference.strip():
        return [f"{item_file_name}: reference must be one line of text or null"]
    if reference.startswith(FIGMA_REFERENCE_PREFIX):
        return []
    reference_path = Path(reference)
    if reference_path.is_absolute() or ".." in reference_path.parts:
        return [f"{item_file_name}: reference {reference!r} must be a path inside the repository"]
    if not (repository_root / reference_path).exists():
        return [f"{item_file_name}: reference {reference!r} does not exist in the repository"]
    return []


def find_column_rule_errors(item_file_name, item):
    """Rules 1 to 5: the checks that compare two fields, so two columns cannot disagree."""
    errors = []
    status = item.get("status")
    is_done = status == "Done"
    has_version = not is_blank(item.get("version"))
    has_fixed_in = not is_blank(item.get("fixed_in"))
    has_open_owner_question = not is_blank(item.get("decision_needed"))

    # Rule 1: Done and fixed_in go together.
    if is_done and not has_fixed_in:
        errors.append(f"{item_file_name}: Done without fixed_in (name the release that holds it)")
    if has_fixed_in and not is_done:
        errors.append(f"{item_file_name}: fixed_in is set but the status is {status!r}; "
                      f"only a Done item has fixed_in")

    # Rule 2: the file may only say that the owner reviewed the item. It never says "no":
    # an item with no `reviewed` line is not reviewed, unless its version or Done status says so.
    if "reviewed" in item and item["reviewed"] != "yes":
        errors.append(f"{item_file_name}: reviewed={item['reviewed']!r}; write 'reviewed: yes' "
                      f"or delete the line")

    # Rule 3: Scheduled means a version and no work started.
    if has_version and status == "Backlog":
        errors.append(f"{item_file_name}: the item has version {item['version']} but the status "
                      f"is Backlog; an item with a version is Scheduled until work starts")
    if not has_version and status == "Scheduled":
        errors.append(f"{item_file_name}: Scheduled without a version; an item with no version "
                      f"is Backlog")

    # Rule 4: Needs decision means an open question for the owner.
    if status == "Needs decision" and not has_open_owner_question:
        errors.append(f"{item_file_name}: Needs decision without decision_needed")
    if has_open_owner_question and status != "Needs decision":
        errors.append(f"{item_file_name}: decision_needed holds a question but the status is "
                      f"{status!r}; set the status to Needs decision, or write "
                      f"'decision_needed: null' when the question is answered")

    # Rule 5: only a Done item is built "all". The tool shows "all" for a Done item by itself.
    built = item.get("built")
    if is_done:
        if built not in (None, BUILT_VALUE_WHEN_DONE):
            errors.append(f"{item_file_name}: a Done item is built 'all'; delete the built line")
    elif built not in BUILT_VALUES_BEFORE_DONE:
        errors.append(f"{item_file_name}: built={built!r}; an item that is not Done is "
                      f"'none' or 'part'")
    return errors


def validate(path, item, repository_root=REPOSITORY_ROOT):
    """Every error of one item, as a list of lines. An empty list means the item is valid."""
    return (find_field_errors(path.name, item)
            + find_title_errors(path.name, item)
            + find_reference_error(path.name, item, repository_root)
            + find_column_rule_errors(path.name, item))


def cell_text(item, column_key):
    """The text shown in the spreadsheet cell for one column of one item."""
    if column_key == "reviewed":
        is_reviewed = (item.get("reviewed") == "yes" or not is_blank(item.get("version"))
                       or item.get("status") == "Done")
        return "yes" if is_reviewed else "no"
    if column_key == "built":
        return BUILT_VALUE_WHEN_DONE if item.get("status") == "Done" else item.get("built") or ""
    value = item.get(column_key)
    return value if value is not None else ""


def load_items(items_directory=ITEMS, repository_root=REPOSITORY_ROOT):
    """Read and check every item file. Returns (items in ID order, list of error lines)."""
    items, errors, seen_ids = [], [], set()
    for item_path in sorted(items_directory.glob("*.yaml")):
        item = parse(item_path.read_text())
        errors += validate(item_path, item, repository_root)
        if item.get("id") in seen_ids:
            errors.append(f"{item_path.name}: duplicate id {item['id']}")
        seen_ids.add(item.get("id"))
        item["item_file"] = item_path.relative_to(repository_root).as_posix()
        items.append(item)
    return items, errors


def build_csv_text(items):
    """The full text of backlog.csv for the given items."""
    csv_buffer = io.StringIO()
    csv_writer = csv.writer(csv_buffer, lineterminator="\n")
    csv_writer.writerow([column_title for _column_key, column_title in COLUMNS])
    for item in items:
        csv_writer.writerow([cell_text(item, column_key) for column_key, _column_title in COLUMNS])
    return csv_buffer.getvalue()


def main(arguments):
    check_only = "--check" in arguments
    items, errors = load_items()
    if errors:
        print("\n".join(errors))
        return 1
    print(f"{len(items)} items valid")
    csv_text = build_csv_text(items)
    csv_path_for_messages = OUT.relative_to(REPOSITORY_ROOT)
    if check_only:
        csv_text_on_disk = OUT.read_text() if OUT.exists() else ""
        if csv_text_on_disk != csv_text:
            print(f"{csv_path_for_messages} does not match the items; "
                  f"run python3 tools/post_release_export.py and commit the file")
            return 1
        print(f"{csv_path_for_messages} matches the items")
        return 0
    OUT.write_text(csv_text)
    print(f"wrote {csv_path_for_messages}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
