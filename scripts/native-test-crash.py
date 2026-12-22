#!/usr/bin/env python3
"""Keep only the crashing CI test process's symbolized stack, never a raw .ips."""

import json
from pathlib import Path
import subprocess
import sys
import time


def crash_stack(host, pid, started):
    reports = Path.home() / "Library/Logs/DiagnosticReports"
    deadline = time.monotonic() + 6
    while time.monotonic() < deadline:
        for path in reports.glob("nearpane-native*.ips"):
            try:
                if path.stat().st_mtime < started:
                    continue
                with path.open() as source:
                    # macOS writes one line of metadata followed by the report.
                    source.readline()
                    report = json.load(source)
                # ReportCrash can anonymize the current user's home.
                executable = Path(report.get("procPath", ""))
                if executable.parts[:3] == ("/", "Users", "USER"):
                    executable = Path.home().joinpath(*executable.parts[3:])
                if report.get("pid") != pid or executable.resolve() != host:
                    continue
                thread = report["threads"][report["faultingThread"]]
                images = report["usedImages"]
                print("Native test host crash:", report["exception"].get("type"), report["exception"].get("signal"))
                for index, frame in enumerate(thread["frames"][:40]):
                    image = images[frame["imageIndex"]]
                    print(index, image.get("name", "?"), frame.get("symbol", "?"),
                          "+", frame.get("symbolLocation", frame.get("imageOffset")))
                return
            except (OSError, ValueError, KeyError, IndexError, TypeError):
                # ReportCrash may still be writing the file.
                continue
        time.sleep(0.3)
    print("No matching native test host crash report was available.")


if __name__ == "__main__":
    host = Path(sys.argv[1]).resolve()
    started = time.time()
    process = subprocess.Popen(sys.argv[1:])
    result = process.wait()
    if result < 0:
        print("Native test host terminated by signal", -result, flush=True)
        crash_stack(host, process.pid, started)
        sys.exit(128 - result)
    sys.exit(result)
