#!/usr/bin/env python3
"""Replay repository-owned native UI scenarios on an ephemeral Mac. Accepts a linked DEBUG .app.

Run from the 0.0.8 checkout, serially with all other GUI scenarios. Outcomes and per-input
timings come from native receipts. The wall clock of the wrapper is not product interaction time.
"""
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

SOURCE = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
SCENARIOS = [
    ("workbench", "unified-workbench/run.py", "unified-workbench-evidence", 330),
    ("settings", "stable-settings/run.py", "stable-settings-evidence", 260),
    ("notes", "quick-notes/run.py", "quick-notes-evidence", 700),
]


def write(path, value):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    temp.replace(path)


def observe_hosts(leader):
    listing = subprocess.run(["/bin/ps", "-axo", "pid=,ppid=,rss=,%cpu=,comm="],
                             text=True, capture_output=True, check=True)
    rows = {}
    for line in listing.stdout.splitlines():
        cols = line.strip().split(None, 4)
        if len(cols) == 5:
            pid, ppid, rss, cpu, cmd = cols
            rows[int(pid)] = (int(ppid), int(rss), float(cpu), cmd)
    found = []
    for pid, (_, rss, cpu, cmd) in rows.items():
        if not cmd.endswith("/NearpaneHost") and cmd != "NearpaneHost":
            continue
        parent = rows[pid][0]
        seen = set()
        while parent in rows and parent not in seen:
            if parent == leader:
                found.append({"pid": pid, "rssKiB": rss, "psCPUPercent": cpu})
                break
            seen.add(parent)
            parent = rows[parent][0]
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--rounds", type=int, default=1)
    opts = parser.parse_args()
    if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Use an ephemeral GitHub-hosted macOS runner.")
    repo, app, out = Path.cwd().resolve(), opts.app.resolve(), opts.out.resolve()
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    if sha != SOURCE or info.get("NearpaneStageEngineSourceRevision") != sha:
        raise SystemExit("Checkout or native input differs from the frozen source.")
    if info.get("NearpaneReleasePreset") or opts.rounds < 1:
        raise SystemExit("Provide the original linked DEBUG input and at least one round.")
    out.mkdir(parents=True, exist_ok=True)
    if (out / "summary.json").exists():
        raise SystemExit("Choose a new evidence directory.")
    summary = {"source": sha, "candidateExecutableSHA256": hashlib.sha256(
        (app / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest(),
        "scope": "Re-signed native DEBUG UI with fixture data. Per-row method and fallback identify actual interaction. Separate PID intervals do not establish long-lived-process leak or physical input.",
        "scenarios": []}
    start = time.monotonic()
    for index in range(opts.rounds):
        # Rotation varies predecessor state while each actual profile stays isolated.
        order = SCENARIOS[index % len(SCENARIOS):] + SCENARIOS[:index % len(SCENARIOS)]
        for name, script, generated, timeout in order:
            target = out / f"{index + 1:03}-{name}"
            target.mkdir()
            native = repo / "build" / generated
            previous = native.with_name(generated + "-prior-" + str(uuid.uuid4()))
            if native.exists():
                native.rename(previous)
            timings = []
            samples = []
            ranges = {}
            runstart = time.monotonic()
            row = {"name": name, "round": index + 1, "evidence": target.name}
            try:
                with (target / "driver.log").open("w") as log:
                    child = subprocess.Popen([sys.executable, "-B", str(repo / "scripts/acceptance" / script), str(app)],
                        stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
                    while child.poll() is None:
                        elapsed = time.monotonic() - runstart
                        if elapsed > timeout:
                            import signal
                            os.killpg(child.pid, signal.SIGKILL)
                            child.wait()
                            row["timedOut"] = True
                            break
                        for item in observe_hosts(child.pid):
                            item["driverElapsedSeconds"] = round(elapsed, 3)
                            samples.append(item)
                            bounds = ranges.setdefault(item["pid"], [elapsed, elapsed])
                            bounds[1] = elapsed
                        time.sleep(0.75)
                    row["driverExit"] = child.returncode
            finally:
                if native.is_dir():
                    shutil.move(str(native), str(target / "raw"))
                if previous.is_dir():
                    previous.rename(native)
            row["wallSeconds"] = round(time.monotonic() - runstart, 3)
            row["hostPIDs"] = sorted(ranges)
            row["observedHostProcessSpansSeconds"] = {str(k): round(b[1] - b[0], 3) for k, b in ranges.items()}
            write(target / "resource-samples.json", samples)
            raw = target / "raw"
            path = raw / "runner-receipt.json"
            row["nativeRunnerStatus"] = json.loads(path.read_text()).get("status") if path.exists() else "NO_RECEIPT"
            for path in raw.rglob("*receipt.json"):
                for check in json.loads(path.read_text()).get("checks", []):
                    if isinstance(check, dict) and ("resultLatencyMilliseconds" in check or "actionDurationMilliseconds" in check):
                        timings.append({"sourceFile": str(path.relative_to(target)), "nativeAction": check})
            write(target / "native-action-timings.json", timings)
            row["nativeActionTimingCount"] = len(timings)
            # Preserve every source receipt. After the first successful sample of each kind,
            # avoid stockpiling identical views for repeated passing baseline replays.
            if row["nativeRunnerStatus"] == "PASS" and any(
                        s["name"] == name and s["nativeRunnerStatus"] == "PASS" for s in summary["scenarios"]):
                pngs = list(raw.rglob("*.png"))
                for png in pngs:
                    png.unlink()
                row["repeatPassingPNGsOmitted"] = len(pngs)
            summary["scenarios"].append(row)
            summary["elapsedWallSeconds"] = round(time.monotonic() - start, 3)
            write(out / "summary.json", summary)
            print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
