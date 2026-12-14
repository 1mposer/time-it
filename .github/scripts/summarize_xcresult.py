"""Print the test counts of an .xcresult bundle, and each failed test with its failure messages.

Used by the iOS workflow after xcodebuild runs with -quiet, which leaves the
counts and the failure reasons out of the log. Exits 0 for passing and failing
runs alike (the xcodebuild step decides that), but exits 1 when the bundle
reports zero tests, so a run that executed nothing cannot look green.
"""

import json
import subprocess
import sys


def run_xcresulttool(subcommand, result_bundle_path):
    completed = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", subcommand, "--path", result_bundle_path, "--compact"],
        check=True, capture_output=True, text=True,
    )
    return json.loads(completed.stdout)


def failed_test_cases(test_nodes):
    """Yield (test case name, [failure messages]) for every failed test case in the tree."""
    for test_node in test_nodes:
        child_nodes = test_node.get("children", [])
        if test_node.get("nodeType") == "Test Case" and test_node.get("result") == "Failed":
            failure_messages = [
                child_node.get("name", "")
                for child_node in child_nodes
                if child_node.get("nodeType") == "Failure Message"
            ]
            yield test_node.get("name", "unnamed test"), failure_messages
        yield from failed_test_cases(child_nodes)


def main():
    result_bundle_path = sys.argv[1]
    summary = run_xcresulttool("summary", result_bundle_path)
    counted_keys = ("result", "totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
    print({counted_key: summary.get(counted_key) for counted_key in counted_keys})

    if summary.get("failedTests"):
        test_tree = run_xcresulttool("tests", result_bundle_path)
        for test_case_name, failure_messages in failed_test_cases(test_tree.get("testNodes", [])):
            print(f"FAILED {test_case_name}")
            for failure_message in failure_messages:
                print(f"    {failure_message}")

    if summary.get("totalTestCount") == 0:
        sys.exit("the result bundle reports zero tests: nothing was run")


if __name__ == "__main__":
    main()
