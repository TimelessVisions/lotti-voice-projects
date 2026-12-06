#!/usr/bin/env python3
"""Drive the prebuilt app with the upstream simulator timeout and one retry."""

import os
from pathlib import Path
import signal
import subprocess
import sys

destination = Path(os.environ["LOTTI_SCREENSHOT_DIR"])
destination.mkdir(parents=True, exist_ok=True)
device = os.environ["SMOKE_SIMULATOR"]
command = [
    "flutter", "drive", "--no-pub", "-d", device,
    "--use-application-binary=build/ios/iphonesimulator/Runner.app",
    "--driver=test_driver/manual_screenshots_driver.dart",
    "--target=integration_test/iphone_project_exchange_smoke_test.dart",
]
for attempt in (1, 2):
    log = destination / f"drive-{attempt}.log"
    with log.open("wb") as output:
        process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT,
                                   start_new_session=True)
        try:
            status = process.wait(timeout=900)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            status = 124
    print(log.read_text(errors="replace"), flush=True)
    if status == 0:
        break
    subprocess.run(["xcrun", "simctl", "io", device, "screenshot",
                    str(destination / f"failure-{attempt}.png")], check=False)
    if status != 124 or attempt == 2:
        sys.exit(status)
    print("::warning::Simulator drive timed out after 900 seconds. Retrying once.", flush=True)
