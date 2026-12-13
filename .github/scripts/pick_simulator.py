"""Print the UDID of an available iPhone simulator on the newest installed iOS runtime.

Used by the iOS workflow so the job does not hard-code a device name that a
runner image update could remove. Prefers a plain "iPhone <number>" model
(not Pro, Plus, Max, Air or SE) when one exists on that runtime.
"""

import json
import re
import subprocess
import sys

IOS_RUNTIME_PREFIX = "com.apple.CoreSimulator.SimRuntime.iOS-"
# A general iOS runtime ends in its version only ("iOS-27-2"). Runtimes built
# for one device model carry a suffix ("iOS-27-2-iPhone19-4") and are skipped.
GENERAL_IOS_RUNTIME_PATTERN = re.compile(re.escape(IOS_RUNTIME_PREFIX) + r"\d+(-\d+)*")


def runtime_version_key(runtime_identifier):
    version_text = runtime_identifier[len(IOS_RUNTIME_PREFIX):]
    return tuple(int(version_part) for version_part in version_text.split("-"))


def main():
    simctl_output = subprocess.run(
        ["xcrun", "simctl", "list", "devices", "available", "--json"],
        check=True, capture_output=True, text=True,
    ).stdout
    devices_by_runtime = json.loads(simctl_output)["devices"]

    ios_runtimes_with_iphones = {
        runtime_identifier: [device for device in devices if device["name"].startswith("iPhone")]
        for runtime_identifier, devices in devices_by_runtime.items()
        if GENERAL_IOS_RUNTIME_PATTERN.fullmatch(runtime_identifier)
    }
    ios_runtimes_with_iphones = {
        runtime_identifier: iphones for runtime_identifier, iphones in ios_runtimes_with_iphones.items() if iphones
    }
    if not ios_runtimes_with_iphones:
        sys.exit("no available iPhone simulator on any iOS runtime")

    newest_runtime = max(ios_runtimes_with_iphones, key=runtime_version_key)
    iphones_on_newest_runtime = ios_runtimes_with_iphones[newest_runtime]
    plain_model_iphones = [
        device for device in iphones_on_newest_runtime if re.fullmatch(r"iPhone \d+", device["name"])
    ]
    chosen_iphone = (plain_model_iphones or iphones_on_newest_runtime)[0]

    print(f"chose {chosen_iphone['name']} on {newest_runtime}", file=sys.stderr)
    print(chosen_iphone["udid"])


if __name__ == "__main__":
    main()
