#!/usr/bin/env python3
"""Tests for the backlog column rules in tools/post_release_export.py.

Run from the repository root: python3 -m unittest discover -s tools -p 'test_*.py'

Each rule has a case that must fail, so a rule that stops checking is caught here.
"""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import post_release_export as backlog_tool

ITEM_PATH = Path("PR-999-example.yaml")


def valid_backlog_item(**changed_fields):
    """An item that passes every check: status Backlog, no version, nothing built."""
    item = {
        "id": "PR-999", "title": "Add a dust reading to the dashboard", "type": "Enhancement",
        "priority": "Medium", "status": "Backlog", "area": "Dashboard", "version": None,
        "reported": "2026-12-23", "found_in": "1.0 (13)", "fixed_in": None, "issue": None,
        "source": ["owner"], "summary": "People want it.", "proposal": "Add it.",
        "acceptance": "- it is there", "decision_needed": None, "built": "none",
        "reference": None,
    }
    item.update(changed_fields)
    return item


def errors_for(item, repository_root=backlog_tool.REPOSITORY_ROOT):
    return backlog_tool.validate(ITEM_PATH, item, repository_root)


class ValidItemTests(unittest.TestCase):
    def test_the_base_item_has_no_errors(self):
        self.assertEqual(errors_for(valid_backlog_item()), [])

    def test_a_done_item_with_fixed_in_and_no_built_line_has_no_errors(self):
        done_item = valid_backlog_item(status="Done", fixed_in="1.0 (13)")
        del done_item["built"]
        self.assertEqual(errors_for(done_item), [])

    def test_a_scheduled_item_with_a_version_has_no_errors(self):
        self.assertEqual(errors_for(valid_backlog_item(status="Scheduled", version="1.0.2")), [])

    def test_an_item_with_a_question_and_needs_decision_has_no_errors(self):
        item = valid_backlog_item(status="Needs decision", decision_needed="Which colour?")
        self.assertEqual(errors_for(item), [])


class RuleOneDoneAndFixedInTests(unittest.TestCase):
    def test_done_without_fixed_in_fails(self):
        errors = errors_for(valid_backlog_item(status="Done", built="all"))
        self.assertTrue(any("Done without fixed_in" in error for error in errors), errors)

    def test_fixed_in_on_an_item_that_is_not_done_fails(self):
        errors = errors_for(valid_backlog_item(fixed_in="1.0 (13)"))
        self.assertTrue(any("only a Done item has fixed_in" in error for error in errors), errors)


class RuleTwoReviewedTests(unittest.TestCase):
    def test_the_old_triaged_field_fails(self):
        errors = errors_for(valid_backlog_item(triaged="yes"))
        self.assertTrue(any("'triaged' is now 'reviewed'" in error for error in errors), errors)

    def test_reviewed_no_fails_because_the_file_never_says_no(self):
        errors = errors_for(valid_backlog_item(reviewed="no"))
        self.assertTrue(any("write 'reviewed: yes' or delete the line" in error
                            for error in errors), errors)

    def test_the_reviewed_cell_is_yes_for_a_version_a_done_item_or_the_owner_mark(self):
        self.assertEqual(backlog_tool.cell_text(valid_backlog_item(), "reviewed"), "no")
        self.assertEqual(backlog_tool.cell_text(valid_backlog_item(reviewed="yes"), "reviewed"),
                         "yes")
        self.assertEqual(backlog_tool.cell_text(
            valid_backlog_item(status="Scheduled", version="1.0.2"), "reviewed"), "yes")
        self.assertEqual(backlog_tool.cell_text(
            valid_backlog_item(status="Done", fixed_in="1.0 (13)"), "reviewed"), "yes")


class RuleThreeScheduledTests(unittest.TestCase):
    def test_a_version_with_status_backlog_fails(self):
        errors = errors_for(valid_backlog_item(version="1.0.2"))
        self.assertTrue(any("an item with a version is Scheduled" in error for error in errors),
                        errors)

    def test_scheduled_without_a_version_fails(self):
        errors = errors_for(valid_backlog_item(status="Scheduled"))
        self.assertTrue(any("Scheduled without a version" in error for error in errors), errors)


class RuleFourNeedsDecisionTests(unittest.TestCase):
    def test_needs_decision_without_a_question_fails(self):
        errors = errors_for(valid_backlog_item(status="Needs decision"))
        self.assertTrue(any("Needs decision without decision_needed" in error
                            for error in errors), errors)

    def test_a_question_on_a_backlog_item_fails(self):
        errors = errors_for(valid_backlog_item(decision_needed="Which colour?"))
        self.assertTrue(any("decision_needed holds a question" in error for error in errors),
                        errors)

    def test_a_question_on_a_done_item_fails(self):
        errors = errors_for(valid_backlog_item(status="Done", fixed_in="1.0 (13)", built="all",
                                               decision_needed="Which colour?"))
        self.assertTrue(any("decision_needed holds a question" in error for error in errors),
                        errors)


class RuleFiveBuiltTests(unittest.TestCase):
    def test_built_all_on_an_item_that_is_not_done_fails(self):
        errors = errors_for(valid_backlog_item(built="all"))
        self.assertTrue(any("is 'none' or 'part'" in error for error in errors), errors)

    def test_a_missing_built_line_on_an_item_that_is_not_done_fails(self):
        item = valid_backlog_item()
        del item["built"]
        self.assertTrue(any("is 'none' or 'part'" in error for error in errors_for(item)))

    def test_built_part_on_a_done_item_fails(self):
        errors = errors_for(valid_backlog_item(status="Done", fixed_in="1.0 (13)", built="part"))
        self.assertTrue(any("a Done item is built 'all'" in error for error in errors), errors)

    def test_the_built_cell_of_a_done_item_is_all(self):
        done_item = valid_backlog_item(status="Done", fixed_in="1.0 (13)")
        del done_item["built"]
        self.assertEqual(backlog_tool.cell_text(done_item, "built"), "all")
        self.assertEqual(backlog_tool.cell_text(valid_backlog_item(built="part"), "built"), "part")


class RuleSixReferenceTests(unittest.TestCase):
    def test_a_path_that_exists_passes_and_a_path_that_does_not_exist_fails(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            repository_root = Path(temporary_directory)
            (repository_root / "docs").mkdir()
            (repository_root / "docs" / "spec.md").write_text("spec")
            self.assertEqual(
                errors_for(valid_backlog_item(reference="docs/spec.md"), repository_root), [])
            errors = errors_for(valid_backlog_item(reference="docs/gone.md"), repository_root)
            self.assertTrue(any("does not exist in the repository" in error for error in errors),
                            errors)

    def test_a_missing_reference_line_fails(self):
        item = valid_backlog_item()
        del item["reference"]
        self.assertTrue(any("missing reference" in error for error in errors_for(item)))

    def test_a_path_outside_the_repository_fails(self):
        for outside_reference in ("/etc/hosts", "../other/file.md"):
            errors = errors_for(valid_backlog_item(reference=outside_reference))
            self.assertTrue(any("must be a path inside the repository" in error
                                for error in errors), errors)

    def test_a_figma_frame_is_accepted_as_text(self):
        item = valid_backlog_item(reference="Figma (archive file): Dashboard / Loaded")
        self.assertEqual(errors_for(item), [])


class RuleSevenTitleTests(unittest.TestCase):
    def test_a_title_of_exactly_60_characters_and_8_words_passes(self):
        title_at_both_limits = "aaaaaaa bbbbbbb ccccccc ddddddd eeeeeee fffffff ggggggg hhhh"
        self.assertEqual((len(title_at_both_limits), len(title_at_both_limits.split())), (60, 8))
        self.assertEqual(errors_for(valid_backlog_item(title=title_at_both_limits)), [])

    def test_a_title_of_61_characters_fails(self):
        errors = errors_for(valid_backlog_item(title="a" * 61))
        self.assertTrue(any("the title has 61 characters" in error for error in errors), errors)

    def test_a_title_of_9_words_fails(self):
        errors = errors_for(valid_backlog_item(title="a b c d e f g h i"))
        self.assertTrue(any("the title has 9 words" in error for error in errors), errors)


class CsvTests(unittest.TestCase):
    def test_the_csv_has_one_header_row_and_the_derived_cells(self):
        scheduled_item = valid_backlog_item(status="Scheduled", version="1.0.2", built="part",
                                            reference="docs/spec.md")
        scheduled_item["item_file"] = "docs/post-release/items/PR-999-example.yaml"
        csv_lines = backlog_tool.build_csv_text([scheduled_item]).splitlines()
        self.assertEqual(csv_lines[0], "ID,Title,Status,Built,Priority,Version,Reviewed by owner,"
                                       "Type,Area,Reference,Issue,Reported,Found in,Fixed in,"
                                       "Item file")
        self.assertEqual(csv_lines[1], "PR-999,Add a dust reading to the dashboard,Scheduled,part,"
                                       "Medium,1.0.2,yes,Enhancement,Dashboard,docs/spec.md,,"
                                       "2026-12-23,1.0 (13),,"
                                       "docs/post-release/items/PR-999-example.yaml")
        self.assertEqual(len(csv_lines), 2)


if __name__ == "__main__":
    unittest.main()
