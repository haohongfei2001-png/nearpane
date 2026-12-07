#!/usr/bin/env python3
"""Compare observed idle states of one frozen unmodified Release PID on an ephemeral hosted Mac."""
import datetime
import hashlib
import json
import os
import plistlib
import platform
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PIN = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
MEMO = "com.holdsnow.nearpane.memo"
WORKSPACE = "nearpane-domain-workspace-"
MEMO_BUTTON = "nearpane-domain-" + MEMO
MAIN = "nearpane-main-window"
OPTS = ("warehouse", "buttons", "notebook", "notebook", "buttons", "warehouse")


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def save(file, record):
    tmp = file.with_suffix(".new")
    tmp.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n")
    tmp.replace(file)


def cpu_time(value):
    # BSD ps cumulative user+system CPU duration, [days-][hh:]mm:ss.hh.
    days, sep, clock = value.rpartition("-")
    parts = clock.split(":")
    secs = float(parts.pop())
    if parts:
        secs += int(parts.pop()) * 60
    if parts:
        secs += int(parts.pop()) * 3600
    if parts:
        raise ValueError(value)
    return secs + (int(days) * 86400 if sep else 0)


def classify(info, name):
    ids = set(info.get("ids", []))
    windows = [w for w in info.get("windows", []) if w["alpha"] > 0]
    has_panel = any(0 < w["layer"] < 24 and w["bounds"].get("Width", 0) >= 28 for w in windows)
    has_manager = any(w["layer"] == 0 and w["bounds"].get("Width", 0) > 500 for w in windows)
    workspace = {i for i in ids if i.startswith(WORKSPACE)}
    base = bool(info.get("ax") and not info.get("isHidden") and has_panel and "nearpane-domain-button-board" in ids)
    if name == "warehouse":
        return base and has_manager and MAIN in ids and "notebook-editor-document" in ids and not workspace
    if name == "buttons":
        return base and not has_manager and MAIN not in ids and not workspace
    return base and not has_manager and MAIN not in ids and workspace == {WORKSPACE + MEMO} and "quick-notes-editor" in ids


def main():
    if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Requires an isolated macOS GitHub-hosted desktop.")
    app = Path(os.environ["APP"]).resolve()
    out = Path(os.environ["OUT"]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if (out / "summary.json").exists():
        raise SystemExit("Choose a fresh evidence path")
    span = int(os.environ.get("IDLE_SECONDS", "75"))
    if span < 30:
        raise SystemExit("Use at least 30 seconds per measured idle period.")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if (info.get("NearpaneReleasePreset"), info.get("CFBundleVersion"), info.get("NearpaneSourceRevision")) != ("0.0.8", "128", PIN):
        raise SystemExit("Not the frozen 0.0.8(128) public preset")
    summary = {"source": PIN, "app": str(app), "version": "0.0.8", "build": 128, "machine": platform.machine(),
               "system": subprocess.check_output(["sw_vers"], text=True).strip(),
               "hostExecutableSHA256": hashlib.sha256((app / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest(),
               "method": "Steady native desktop, external kernel counters and BSD ps cumulative CPU. Each state has a 7s settle interval. No AX walk, input, screenshots or UI polling inside the timed span. Figures cover the host PID only. Wakeups are indirect indicators, not energy measurements.",
               "beganUTC": now(), "segments": [], "plannedSecondsPerSegment": span}
    summary_path = out / "summary.json"
    save(summary_path, summary)
    with tempfile.TemporaryDirectory() as temp:
        probe = Path(temp, "observe")
        src = Path(__file__).resolve().with_name("idle-native.m")
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-O1", "-framework", "AppKit", "-framework",
                        "ApplicationServices", str(src), "-o", str(probe)], check=True)

        def cmd(*args):
            return json.loads(subprocess.check_output([str(probe), args[0], str(app), *args[1:]], text=True, timeout=18))

        def open_manager():
            subprocess.run(["/usr/bin/open", "-a", str(app)], check=True, timeout=12)
            time.sleep(0.7)

        open_manager()
        initial = cmd("state")
        for _ in range(8):
            if initial.get("ax") and MAIN in initial.get("ids", []):
                break
            time.sleep(0.5)
            initial = cmd("state")
        original = initial.get("pid")
        summary["pid"] = original
        save(out / "initial.json", initial)
        if not original or not initial.get("ax"):
            summary.update(status="BLOCKED", reason="Candidate process or external AX unavailable")
            save(summary_path, summary)
            return

        def prepare(name):
            actions = []
            def act(op, *values):
                actions.append({"command": [op, *values], "reply": cmd(op, *values)})
                time.sleep(0.5)
            current = cmd("state")
            if current.get("pid") != original:
                return actions, current
            if name == "warehouse" and MAIN not in current.get("ids", []):
                open_manager()
                current = cmd("state")
            if name == "warehouse":
                act("press", "main-nav-library")
                act("press", "settings-nav-memoArchive")
            elif MAIN in current.get("ids", []):
                act("close")
            current = cmd("state")
            domain = next((s[len(WORKSPACE):] for s in current.get("ids", []) if s.startswith(WORKSPACE)), None)
            if (name != "notebook" and domain) or (name == "notebook" and domain != MEMO):
                domain_to_press = MEMO if name == "notebook" else domain
                act("press", "nearpane-domain-" + domain_to_press)
            return actions, cmd("state")

        def metrics():
            counter = cmd("counters")
            if counter.get("pid") != original:
                raise RuntimeError("Target PID changed or exited")
            ps = subprocess.check_output(["/bin/ps", "-p", str(original), "-o", "time="], text=True).strip()
            counter.update(cpuTimeRaw=ps, cpuSeconds=cpu_time(ps), cpuSampleMonotonic=time.monotonic())
            return counter

        for i, name in enumerate(OPTS, 1):
            window = {"index": i, "state": name}
            summary["segments"].append(window)
            try:
                actions, before = prepare(name)
                window.update(actions=actions, beforeState=before)
                if before.get("pid") != original or not classify(before, name):
                    raise RuntimeError("Requested state did not match AX plus WindowServer observations")
                time.sleep(7)
                # Last AX read precedes the first kernel sample. Desktop identity is checked after the final sample.
                before = cmd("state")
                window["beforeState"] = before
                if before.get("pid") != original or not classify(before, name):
                    raise RuntimeError("State changed during settling")
                # Let the final AX query finish rendering before measuring.
                time.sleep(1)
                window["startUTC"] = now()
                first = metrics()
                time.sleep(span / 2)
                midpoint = metrics()
                time.sleep(span / 2)
                last = metrics()
                window["endUTC"] = now()
                end = cmd("state")
                secs = last["cpuSampleMonotonic"] - first["cpuSampleMonotonic"]
                cpu = last["cpuSeconds"] - first["cpuSeconds"]
                window.update(samples=[first, midpoint, last], afterState=end, elapsedSeconds=secs,
                              cpuSeconds=cpu, oneCoreCPUPercent=100*cpu/secs)
                for k in ("interruptWakeups", "platformIdleWakeups", "contextSwitches", "diskReadBytes", "diskWriteBytes"):
                    if k in first and k in last:
                        window[k+"Delta"] = last[k] - first[k]
                if end.get("pid") != original or not classify(end, name) or before.get("front") != end.get("front"):
                    raise RuntimeError("PID, visible state or foreground identity changed during measurement")
                window["status"] = "MEASURED"
            except (RuntimeError, OSError, subprocess.SubprocessError, ValueError) as e:
                window.update(status="UNVERIFIED", reason=str(e))
            save(summary_path, summary)
            print(i, name, window["status"], window.get("oneCoreCPUPercent", window.get("reason")), flush=True)
    measured = [row for row in summary["segments"] if row["status"] == "MEASURED"]
    by_state = {}
    for name in sorted(set(OPTS)):
        matches = [s for s in measured if s["state"] == name]
        by_state[name] = {
            "validSegments": len(matches), "observedSeconds": sum(s["elapsedSeconds"] for s in matches),
            "medianOneCoreCPUPercent": statistics.median([s["oneCoreCPUPercent"] for s in matches]) if matches else None,
            "foregroundBundles": sorted({s["beforeState"].get("front","") for s in matches})}
    foregrounds = {s["beforeState"].get("front") for s in measured}
    summary["allMeasuredSegmentsShareForegroundBundle"] = len(foregrounds) == 1
    summary.update(status="MEASURED" if len(measured) == len(OPTS) else "PARTIAL",
                   byState=by_state, completeUTC=now())
    save(summary_path, summary)


if __name__ == "__main__":
    main()
