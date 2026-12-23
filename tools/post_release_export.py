#!/usr/bin/env python3
"""Validate docs/post-release/items/*.yaml and export docs/post-release/backlog.csv.

Also writes docs/post-release/backlog.xlsx. Its first two sheets are "High and critical" (first tab, a
copy for quick viewing: every High or Critical item that is not Done, Critical first, then by ID) and
"Backlog" (every item, by ID, including the copied ones). Next come the version sheets ("Version 1.0.2"
and so on, lowest version first), one for each planned release, with a green row outline for Done items and a
red one for not-started items. After them comes one sheet per area (Server,
Dashboard, Notifications and so on, in AREA_SHEET_ORDER), each a copy of that area's items: open items
first by priority, Done items last. Every sheet has a Claude-orange (#D97757) header with white bold
text, a frozen header row, auto-filter and clickable issue links. backlog.csv stays one list of all
items. Written with the standard library only: an .xlsx file is a zip of small XML parts. Standard library only (no PyYAML on the owner's Mac). Reads the flat YAML subset the
schema documents: `key: value` scalars, `key: |` block strings, `key:` followed by
`  - item` lists, and `[]` for an empty list. Run `--check` to validate without writing.
"""
import csv, re, sys, zipfile
from xml.sax.saxutils import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "docs" / "post-release"
ITEMS = ROOT / "items"
OUT = ROOT / "backlog.csv"
OUT_XLSX = ROOT / "backlog.xlsx"

# Every allowed area, in the order the per-area sheets appear in the workbook. The owner's first
# hand-made sheet (2026-12-03) used this tab order, so it is kept. The allowed values for an item's
# `area` field are taken from this list, so a new area cannot be valid without also getting a sheet.
AREA_SHEET_ORDER = ["Server", "Dashboard", "Notifications", "Wizard", "Build", "Location",
                    "Detail", "Opening", "Settings", "Docs"]
# Most urgent first: the order of rows inside a per-area sheet.
PRIORITY_ORDER = ["Critical", "High", "Medium", "Low"]

ENUMS = {
    "type": {"Bug", "Enhancement", "Polish", "Decision"},
    "priority": set(PRIORITY_ORDER),
    "status": {"Backlog", "Needs decision", "In progress", "Scheduled", "Done"},
    "area": set(AREA_SHEET_ORDER),
}
# Optional fields: allowed values, and the value used when the item omits the field.
OPTIONAL_ENUMS = {"triaged": ({"yes", "no"}, "no")}
TRIAGED_LABELS = {"yes": "done", "no": "not done"}
REQUIRED = ["id", "title", "type", "priority", "status", "area",
            "reported", "found_in", "source", "summary", "proposal", "acceptance"]
# Status, Priority and Triaged sit right after ID and Title: the columns the owner reads first.
COLUMNS = [("id", "ID"), ("title", "Title"), ("status", "Status"), ("priority", "Priority"),
           ("triaged", "Triaged"), ("type", "Type"), ("area", "Area"), ("version", "Version"),
           ("reported", "Reported"), ("found_in", "Found in"),
           ("fixed_in", "Fixed in"), ("issue", "Issue")]
# Excel column widths (in characters) and which columns wrap long text.
COLUMN_WIDTHS = {"id": 9, "title": 70, "status": 15, "priority": 10, "triaged": 11, "type": 13,
                 "area": 14, "version": 9, "reported": 12, "found_in": 11,
                 "fixed_in": 11, "issue": 48}
WRAPPED_COLUMNS = {"title", "issue"}
HIGH_SHEET_NAME = "High and critical"
BACKLOG_SHEET_NAME = "Backlog"
HEADER_FILL_COLOR = "D97757"  # Claude's orange
HEADER_TEXT_COLOR = "FFFFFF"
# Priority cell colours (owner, 2026-12-23): a fill colour and a text colour for each priority.
# Critical and High use white bold text. Medium and Low use dark text.
DARK_TEXT_COLOR = "1F1F1F"
PRIORITY_CELL_COLORS = {
    "Critical": {"fill": "C62828", "text": HEADER_TEXT_COLOR, "bold": True},
    "High": {"fill": "F57C00", "text": HEADER_TEXT_COLOR, "bold": True},
    "Medium": {"fill": "FFEB3B", "text": DARK_TEXT_COLOR, "bold": False},
    "Low": {"fill": "E0E0E0", "text": DARK_TEXT_COLOR, "bold": False},
}
# Cell style numbers 0..3 are fixed (see build_styles_xml). The four priority styles follow them.
FIRST_PRIORITY_STYLE_NUMBER = 4
PRIORITY_STYLE_NUMBERS = {priority: FIRST_PRIORITY_STYLE_NUMBER + position
                          for position, priority in enumerate(PRIORITY_ORDER)}
# Version sheets (owner, 2026-12-23): the row outline shows how far each item of a release has come.
# Done items get a green outline and not-started items get a red one. In progress items get none.
VERSION_SHEET_NAME_PREFIX = "Version "
OUTLINE_COLOR_DONE = "2E7D32"
OUTLINE_COLOR_NOT_STARTED = "D32F2F"
NOT_STARTED_STATUSES = {"Backlog", "Needs decision", "Scheduled"}
# The outline colour names, in the order of their border numbers in the styles part (1 and 2).
OUTLINE_COLORS = {"done": OUTLINE_COLOR_DONE, "not_started": OUTLINE_COLOR_NOT_STARTED}
# Cell styles that can get an outline: wrapped (2), top-aligned (3) and the four priority styles.
FIRST_OUTLINED_STYLE_NUMBER = FIRST_PRIORITY_STYLE_NUMBER + len(PRIORITY_ORDER)
OUTLINABLE_STYLE_NUMBERS = [2, 3] + list(PRIORITY_STYLE_NUMBERS.values())
# Fields that were removed from the item files. An item that still has one fails the check.
REMOVED_FIELDS = ("owner", "effort")
REMOVAL_DATE = "2026-12-23"


def parse(text):
    data, lines, i = {}, text.splitlines(), 0
    while i < len(lines):
        line = lines[i]
        if not line.strip() or line.lstrip().startswith("#"):
            i += 1; continue
        m = re.match(r"^([a-z_]+):\s*(.*)$", line)
        if not m:
            raise ValueError(f"unexpected line {i+1}: {line!r}")
        key, rest = m.group(1), m.group(2).strip()
        if rest == "|":
            block = []
            i += 1
            while i < len(lines) and (lines[i].startswith("  ") or not lines[i].strip()):
                block.append(lines[i][2:]); i += 1
            data[key] = "\n".join(block).rstrip()
            continue
        if rest == "":
            items = []
            i += 1
            while i < len(lines) and lines[i].startswith("  - "):
                items.append(lines[i][4:].strip()); i += 1
            data[key] = items
            continue
        data[key] = None if rest == "null" else ([] if rest == "[]" else rest.strip('"'))
        i += 1
    return data


def validate(path, data):
    errors = [f"{path.name}: missing {k}" for k in REQUIRED if k not in data or data[k] in (None, "", [])]
    for k, allowed in ENUMS.items():
        if data.get(k) not in allowed:
            errors.append(f"{path.name}: {k}={data.get(k)!r} not in {sorted(allowed)}")
    for key, (allowed, _default) in OPTIONAL_ENUMS.items():
        if key in data and data[key] not in allowed:
            errors.append(f"{path.name}: {key}={data[key]!r} not in {sorted(allowed)}")
    for removed_field in REMOVED_FIELDS:
        if removed_field in data:
            errors.append(f"{path.name}: the field {removed_field!r} was removed on {REMOVAL_DATE}; "
                          f"delete that line from {path.name}")
    if "version" not in data:
        errors.append(f"{path.name}: missing version (write a release such as 1.0.2, or null)")
    elif data["version"] is not None and not re.match(r"^\d+\.\d+(\.\d+)?$", str(data["version"])):
        errors.append(f"{path.name}: version {data['version']!r} is not a release such as 1.0.2, or null")
    if not re.match(r"^PR-\d{3}$", str(data.get("id", ""))):
        errors.append(f"{path.name}: id {data.get('id')!r} is not PR-NNN")
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", str(data.get("reported", ""))):
        errors.append(f"{path.name}: reported {data.get('reported')!r} is not YYYY-MM-DD")
    issue = data.get("issue")
    if issue is not None and not re.match(r"^https://github\.com/[\w.-]+/[\w.-]+/issues/\d+$", str(issue)):
        errors.append(f"{path.name}: issue {issue!r} is not a full GitHub issue URL or null")
    if data.get("status") == "Needs decision" and not data.get("decision_needed"):
        errors.append(f"{path.name}: Needs decision without decision_needed")
    return errors


def cell_text(item, key):
    """The text shown in the spreadsheet cell for one item field."""
    if key == "triaged":
        return TRIAGED_LABELS[item.get("triaged") or "no"]
    value = item.get(key)
    return value if value is not None else ""


def column_letter(zero_based_index):
    return chr(ord("A") + zero_based_index)  # fewer than 26 columns


def is_high_or_critical_and_open(item):
    return item["priority"] in ("High", "Critical") and item["status"] != "Done"


def split_into_sheets(items):
    """Return (high_and_critical_items, all_items_in_id_order).

    The first sheet is a copy for quick viewing: High/Critical items that are not Done,
    Critical first, then by ID. The Backlog sheet holds every item, including those copies.
    """
    high_and_critical = sorted(
        (item for item in items if is_high_or_critical_and_open(item)),
        key=lambda item: (item["priority"] != "Critical", item["id"]))
    all_items = sorted(items, key=lambda item: item["id"])
    return high_and_critical, all_items


def split_into_area_sheets(items):
    """Return [(area_name, items_of_that_area), ...] in AREA_SHEET_ORDER, one entry per area with items.

    Each per-area sheet is a copy for reading one part of the product at a time. Open items come
    first, most urgent priority first and then by ID. Done items sit at the bottom so finished work
    does not push open work down the sheet.
    """
    def row_order_within_area(item):
        return (item["status"] == "Done", PRIORITY_ORDER.index(item["priority"]), item["id"])

    area_sheets = []
    for area_name in AREA_SHEET_ORDER:
        items_of_this_area = sorted(
            (item for item in items if item["area"] == area_name), key=row_order_within_area)
        if items_of_this_area:  # an area with no items gets no sheet
            area_sheets.append((area_name, items_of_this_area))
    return area_sheets


def version_sort_key(version):
    """Compare the number parts as numbers, so 1.0.10 comes after 1.0.2."""
    return tuple(int(part) for part in str(version).split("."))


def split_into_version_sheets(items):
    """Return [(sheet_name, items_of_that_version), ...], lowest version first.

    One sheet for each distinct non-null `version`. Row order is the same as in the area sheets:
    open items first by priority, Done items last.
    """
    distinct_versions = sorted({item["version"] for item in items if item.get("version")},
                               key=version_sort_key)
    version_sheets = []
    for version in distinct_versions:
        items_of_this_version = sorted(
            (item for item in items if item.get("version") == version),
            key=lambda item: (item["status"] == "Done", PRIORITY_ORDER.index(item["priority"]), item["id"]))
        version_sheets.append((f"{VERSION_SHEET_NAME_PREFIX}{version}", items_of_this_version))
    return version_sheets


def outline_name_for_status(status):
    """'done', 'not_started' or None (no outline, for In progress)."""
    if status == "Done":
        return "done"
    if status in NOT_STARTED_STATUSES:
        return "not_started"
    return None


def outlined_style_number(base_style_number, outline_name):
    """The cell style number of a base style plus the green or red outline."""
    position = (OUTLINABLE_STYLE_NUMBERS.index(base_style_number) * len(OUTLINE_COLORS)
                + list(OUTLINE_COLORS).index(outline_name))
    return FIRST_OUTLINED_STYLE_NUMBER + position


def string_cell(reference, text, style):
    # Inline strings (t="inlineStr") avoid needing a shared-strings part.
    return (f'<c r="{reference}" t="inlineStr" s="{style}"><is><t xml:space="preserve">'
            f'{escape(text)}</t></is></c>')


def build_sheet_xml(rows, outline_rows_by_status=False):
    """Return (sheet_xml, relationship_xml_list) for one sheet: orange header, frozen, filter, links.

    With outline_rows_by_status (version sheets only) every cell of a row gets the outline of its status.
    """
    last_column = column_letter(len(COLUMNS) - 1)
    issue_column_letter = column_letter([key for key, _ in COLUMNS].index("issue"))
    header_cells = "".join(string_cell(f"{column_letter(i)}1", label, 1)
                           for i, (_, label) in enumerate(COLUMNS))
    sheet_rows = [f'<row r="1">{header_cells}</row>']
    hyperlinks, relationships = [], []
    for row_number, item in enumerate(rows, start=2):
        cells = []
        for i, (key, _) in enumerate(COLUMNS):
            style = 2 if key in WRAPPED_COLUMNS else 3  # 2 = wrapped, 3 = top-aligned
            if key == "priority":
                style = PRIORITY_STYLE_NUMBERS[item["priority"]]
            outline_name = outline_name_for_status(item["status"]) if outline_rows_by_status else None
            if outline_name:
                style = outlined_style_number(style, outline_name)
            cells.append(string_cell(f"{column_letter(i)}{row_number}", str(cell_text(item, key)), style))
        sheet_rows.append(f'<row r="{row_number}">{"".join(cells)}</row>')
        if item.get("issue"):
            relationship_id = f"rId{len(relationships) + 1}"
            relationships.append(
                f'<Relationship Id="{relationship_id}" Type="http://schemas.openxmlformats.org/'
                f'officeDocument/2006/relationships/hyperlink" Target="{escape(item["issue"])}" '
                f'TargetMode="External"/>')
            hyperlinks.append(f'<hyperlink ref="{issue_column_letter}{row_number}" r:id="{relationship_id}"/>')
    column_definitions = "".join(
        f'<col min="{i + 1}" max="{i + 1}" width="{COLUMN_WIDTHS[key]}" customWidth="1"/>'
        for i, (key, _) in enumerate(COLUMNS))
    hyperlinks_xml = f'<hyperlinks>{"".join(hyperlinks)}</hyperlinks>' if hyperlinks else ""
    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" '
        'activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
        f'<cols>{column_definitions}</cols>'
        f'<sheetData>{"".join(sheet_rows)}</sheetData>'
        f'<autoFilter ref="A1:{last_column}{len(rows) + 1}"/>'
        f'{hyperlinks_xml}'
        '</worksheet>')
    return sheet_xml, relationships


def build_styles_xml():
    # Cell styles: 0 default, 1 header (white bold on Claude orange), 2 wrapped text, 3 top-aligned,
    # then 4..7 the Priority cells in PRIORITY_ORDER (fill and text colours from PRIORITY_CELL_COLORS).
    # Fonts: 0 default, 1 white bold (header, Critical, High), 2 dark text (Medium, Low).
    # Fills: 0 none, 1 gray125, 2 header, then one per priority in PRIORITY_ORDER.
    priority_fills = "".join(
        f'<fill><patternFill patternType="solid"><fgColor rgb="FF{colors["fill"]}"/>'
        '<bgColor indexed="64"/></patternFill></fill>'
        for colors in PRIORITY_CELL_COLORS.values())
    priority_styles = "".join(
        f'<xf numFmtId="0" fontId="{1 if colors["bold"] else 2}" fillId="{3 + position}" borderId="0" '
        'xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="top"/></xf>'
        for position, colors in enumerate(PRIORITY_CELL_COLORS.values()))
    base_cell_formats = [
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>',
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" '
        'applyAlignment="1"><alignment vertical="top"/></xf>',
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1">'
        '<alignment vertical="top" wrapText="1"/></xf>',
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1">'
        '<alignment vertical="top"/></xf>',
    ] + re.findall(r"<xf .*?</xf>", priority_styles)
    # The outlined copies: the same format with a border (border 1 = green, border 2 = red).
    outlined_cell_formats = [
        base_cell_formats[base_style_number].replace(
            'borderId="0"', f'borderId="{border_number}" applyBorder="1"')
        for base_style_number in OUTLINABLE_STYLE_NUMBERS
        for border_number in range(1, len(OUTLINE_COLORS) + 1)]
    outline_borders = "".join(
        f'<border><left style="medium"><color rgb="FF{color}"/></left>'
        f'<right style="medium"><color rgb="FF{color}"/></right>'
        f'<top style="medium"><color rgb="FF{color}"/></top>'
        f'<bottom style="medium"><color rgb="FF{color}"/></bottom><diagonal/></border>'
        for color in OUTLINE_COLORS.values())
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font>'
        f'<font><b/><sz val="11"/><color rgb="FF{HEADER_TEXT_COLOR}"/><name val="Calibri"/></font>'
        f'<font><sz val="11"/><color rgb="FF{DARK_TEXT_COLOR}"/><name val="Calibri"/></font></fonts>'
        f'<fills count="{3 + len(PRIORITY_CELL_COLORS)}"><fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        f'<fill><patternFill patternType="solid"><fgColor rgb="FF{HEADER_FILL_COLOR}"/>'
        f'<bgColor indexed="64"/></patternFill></fill>{priority_fills}</fills>'
        f'<borders count="{1 + len(OUTLINE_COLORS)}"><border><left/><right/><top/><bottom/><diagonal/></border>'
        f'{outline_borders}</borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        f'<cellXfs count="{len(base_cell_formats) + len(outlined_cell_formats)}">'
        f'{"".join(base_cell_formats)}{"".join(outlined_cell_formats)}</cellXfs></styleSheet>')


def write_xlsx(path, items):
    """Write the workbook: 'High and critical' (copy) first, 'Backlog' (all items), then one sheet per area."""
    high_and_critical, rest = split_into_sheets(items)
    sheets = [(HIGH_SHEET_NAME, high_and_critical), (BACKLOG_SHEET_NAME, rest)]
    version_sheets = split_into_version_sheets(items)
    sheets += version_sheets
    sheets += split_into_area_sheets(items)
    version_sheet_names = {name for name, _ in version_sheets}
    last_column = column_letter(len(COLUMNS) - 1)
    package_namespace = "http://schemas.openxmlformats.org/package/2006/relationships"
    office_namespace = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    sheet_type = "application/vnd.openxmlformats-officedocument.spreadsheetml"
    xml_header = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'

    sheet_entries = "".join(
        f'<sheet name="{name}" sheetId="{n}" r:id="rId{n}"/>' for n, (name, _) in enumerate(sheets, 1))
    filter_names = "".join(
        f'<definedName name="_xlnm._FilterDatabase" localSheetId="{n}" hidden="1">'
        f"'{name}'!$A$1:${last_column}${len(rows) + 1}</definedName>"
        for n, (name, rows) in enumerate(sheets))
    workbook_xml = (
        f'{xml_header}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'xmlns:r="{office_namespace}"><bookViews><workbookView activeTab="0"/></bookViews>'
        f'<sheets>{sheet_entries}</sheets><definedNames>{filter_names}</definedNames></workbook>')
    sheet_overrides = "".join(
        f'<Override PartName="/xl/worksheets/sheet{n}.xml" ContentType="{sheet_type}.worksheet+xml"/>'
        for n in range(1, len(sheets) + 1))
    sheet_relationship_entries = "".join(
        f'<Relationship Id="rId{n}" Type="{office_namespace}/worksheet" Target="worksheets/sheet{n}.xml"/>'
        for n in range(1, len(sheets) + 1))
    styles_relationship_id = f"rId{len(sheets) + 1}"
    parts = {
        "[Content_Types].xml": (
            f'{xml_header}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            '<Default Extension="xml" ContentType="application/xml"/>'
            f'<Override PartName="/xl/workbook.xml" ContentType="{sheet_type}.sheet.main+xml"/>'
            f'{sheet_overrides}'
            f'<Override PartName="/xl/styles.xml" ContentType="{sheet_type}.styles+xml"/>'
            '</Types>'),
        "_rels/.rels": (
            f'{xml_header}<Relationships xmlns="{package_namespace}">'
            f'<Relationship Id="rId1" Type="{office_namespace}/officeDocument" Target="xl/workbook.xml"/>'
            '</Relationships>'),
        "xl/workbook.xml": workbook_xml,
        "xl/_rels/workbook.xml.rels": (
            f'{xml_header}<Relationships xmlns="{package_namespace}">'
            f'{sheet_relationship_entries}'
            f'<Relationship Id="{styles_relationship_id}" Type="{office_namespace}/styles" Target="styles.xml"/>'
            '</Relationships>'),
        "xl/styles.xml": build_styles_xml(),
    }
    for n, (sheet_name, rows) in enumerate(sheets, 1):
        sheet_xml, relationships = build_sheet_xml(
            rows, outline_rows_by_status=sheet_name in version_sheet_names)
        parts[f"xl/worksheets/sheet{n}.xml"] = sheet_xml
        parts[f"xl/worksheets/_rels/sheet{n}.xml.rels"] = (
            f'{xml_header}<Relationships xmlns="{package_namespace}">{"".join(relationships)}</Relationships>')
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as workbook_zip:
        for part_name, part_xml in parts.items():
            workbook_zip.writestr(part_name, part_xml)


def main():
    check_only = "--check" in sys.argv
    rows, errors, seen = [], [], set()
    for path in sorted(ITEMS.glob("*.yaml")):
        data = parse(path.read_text())
        errors += validate(path, data)
        if data.get("id") in seen:
            errors.append(f"{path.name}: duplicate id {data['id']}")
        seen.add(data.get("id"))
        rows.append(data)
    if errors:
        print("\n".join(errors)); sys.exit(1)
    print(f"{len(rows)} items valid")
    if check_only:
        return
    with OUT.open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow([c for _, c in COLUMNS])
        for r in rows:
            w.writerow([cell_text(r, k) for k, _ in COLUMNS])
    print(f"wrote {OUT.relative_to(ROOT.parents[1])}")
    write_xlsx(OUT_XLSX, rows)
    print(f"wrote {OUT_XLSX.relative_to(ROOT.parents[1])}")


if __name__ == "__main__":
    main()
