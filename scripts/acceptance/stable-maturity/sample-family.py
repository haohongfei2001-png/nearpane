#!/usr/bin/env python3
"""Sample an already-running Host without input, launches, settings, or signals.

Build FamilyCounters.swift once BEFORE the idle interval. Example:
  python3 sample-family.py --probe /tmp/family-counters --pid 123 \
    --executable /exact/Nearpane.app/Contents/MacOS/Nearpane --seconds 75 \
    --context /tmp/idle-context.json --output /tmp/new-family-receipt

Context is a human/GUI-runner observation: source SHA, code-signature receipt,
UI state, enabled modules, data size, and other concurrent work. It is copied
verbatim, not inferred by this read-only sampler. Endpoint CPU covers the
observed ancestry plus its kernel-reaped children; launchd/XPC/WindowServer or
live descendants reparented away from this ancestry are outside this scope.
"""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import time


def identity(row):
    return tuple(row[key] for key in ("pid", "parent", "uid", "birthSec", "birthUsec", "startMach"))


def read(probe, pid, executable):
    result = subprocess.run([str(probe), str(pid), str(executable)], capture_output=True, text=True, timeout=5)
    if result.returncode:
        raise RuntimeError(f"Kernel probe failed ({result.returncode}): {result.stderr.strip()}")
    snapshot = json.loads(result.stdout)
    snapshot["wallUTC"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    rows = snapshot["processes"]
    if not rows or rows[0]["pid"] != pid or len({identity(row) for row in rows}) != len(rows):
        raise RuntimeError("Incomplete process family")
    return snapshot


def seconds(snapshot, ticks):
    return ticks * snapshot["timebaseNumerator"] / snapshot["timebaseDenominator"] / 1e9


def totals(snapshot):
    root, *children = snapshot["processes"]
    return {
        "hostUserTicks": root["userTicks"], "hostSystemTicks": root["systemTicks"],
        "hostReapedChildUserTicks": root["reapedChildUserTicks"],
        "hostReapedChildSystemTicks": root["reapedChildSystemTicks"],
        "currentDescendantsOwnUserTicks": sum(row["userTicks"] for row in children),
        "currentDescendantsOwnSystemTicks": sum(row["systemTicks"] for row in children),
        "currentDescendantsReapedChildUserTicks": sum(row["reapedChildUserTicks"] for row in children),
        "currentDescendantsReapedChildSystemTicks": sum(row["reapedChildSystemTicks"] for row in children),
    }


def summary(samples):
    first, last = samples[0], samples[-1]
    initial, final = totals(first), totals(last)
    elapsed = seconds(last, last["endMach"] - first["endMach"])
    deltas = {key.replace("Ticks", "Seconds"): seconds(last, final[key] - initial[key]) for key in initial}
    # The current-child bucket can decrease when its CPU transfers into the
    # parent's reaped-child bucket. Only their SUM is the family CPU delta.
    family = sum(deltas.values())
    if elapsed <= 0 or family < 0:
        raise RuntimeError("Invalid CPU interval or ancestry total rolled back")
    host = deltas["hostUserSeconds"] + deltas["hostSystemSeconds"]
    def span(values):
        return {"min": min(values), "max": max(values)}
    observed = {identity(row): row for sample in samples for row in sample["processes"][1:]}
    return {
        "elapsedSeconds": elapsed, "sampleCount": len(samples),
        "cpuDelta": deltas, "hostCPUSeconds": host, "coveredDescendantCPUSeconds": family - host,
        "coveredFamilyCPUSeconds": family,
        "hostSingleCorePercent": host / elapsed * 100,
        "coveredFamilySingleCorePercent": family / elapsed * 100,
        "hostResidentBytes": span([s["processes"][0]["residentBytes"] for s in samples]),
        "hostPhysicalFootprintBytes": span([s["processes"][0]["footprintBytes"] for s in samples]),
        "sampledFamilyResidentBytes": span([sum(r["residentBytes"] for r in s["processes"] if r["exitMach"] == 0) for s in samples]),
        "sampledFamilyPhysicalFootprintBytes": span([sum(r["footprintBytes"] for r in s["processes"] if r["exitMach"] == 0) for s in samples]),
        "observedDistinctChildBirthsLowerBound": len(observed),
        "observedChildren": list(observed.values()),
        "maxSnapshotReadSpanSeconds": max(seconds(s, s["endMach"] - s["beginMach"]) for s in samples),
        "totalTreeRetries": sum(s["retries"] for s in samples),
        "scope": "Host + kernel-reaped descendants + currently attached descendant processes",
        "limitations": [
            "Process-tree reads are bracketed, not one atomic kernel family snapshot; read span is reported.",
            "External launchd/XPC services, WindowServer, and descendants reparented away are excluded.",
            "Child births are only a sampled lower bound. Reaped-child CPU includes births missed between samples.",
            "RSS and physical footprint are different kernel ledgers; family sums are not unique physical memory.",
            "Memory is sampled current usage; short-lived helper peaks are not recovered from child CPU rollup.",
            "Exited unreaped children contribute final CPU, but their cached memory counters are excluded.",
            "One observed UI/data/signature state is not a full module matrix or evidence of cross-version savings.",
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, required=True)
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--executable", type=Path, required=True)
    parser.add_argument("--seconds", type=float, default=75)
    parser.add_argument("--context", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if not 1 <= args.seconds <= 90 or args.pid <= 1 or not args.executable.is_absolute():
        parser.error("Use an absolute executable, PID > 1, and a 1–90 second interval")
    context = json.loads(args.context.read_text())
    if not isinstance(context, dict) or not context:
        parser.error("Supply the actual UI/source/signature observation as a nonempty JSON object")
    args.output.mkdir(parents=True, exist_ok=False)
    metadata = {"context": context, "pid": args.pid, "executable": str(args.executable),
                "requestedSeconds": args.seconds, "platform": platform.platform(),
                "probeSHA256": hashlib.sha256(args.probe.read_bytes()).hexdigest(),
                "samplerSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest()}
    (args.output / "context.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")
    samples = []
    try:
        with (args.output / "samples.jsonl").open("x") as stream:
            started = time.monotonic()
            while True:
                sample = read(args.probe, args.pid, args.executable)
                if samples:
                    if identity(sample["processes"][0]) != identity(samples[0]["processes"][0]):
                        raise RuntimeError("Host process identity changed; refusing PID reuse/relaunch")
                    if (sample["timebaseNumerator"], sample["timebaseDenominator"]) != (
                            samples[0]["timebaseNumerator"], samples[0]["timebaseDenominator"]):
                        raise RuntimeError("Timebase changed")
                    prior = {identity(row): row for row in samples[-1]["processes"]}
                    for row in sample["processes"]:
                        if identity(row) in prior and any(row[key] < prior[identity(row)][key] for key in
                                ("userTicks", "systemTicks", "reapedChildUserTicks", "reapedChildSystemTicks")):
                            raise RuntimeError("Individual cumulative CPU counter rolled back")
                samples.append(sample)
                stream.write(json.dumps(sample, ensure_ascii=False) + "\n")
                stream.flush()
                elapsed = time.monotonic() - started
                if elapsed >= args.seconds:
                    break
                time.sleep(min(max(0, len(samples) - elapsed), args.seconds - elapsed))
        result = summary(samples)
        (args.output / "summary.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
        print(json.dumps(result, ensure_ascii=False, indent=2))
    except Exception as error:
        (args.output / "incomplete.json").write_text(json.dumps({"error": str(error), "samples": len(samples)}) + "\n")
        raise


if __name__ == "__main__":
    main()
