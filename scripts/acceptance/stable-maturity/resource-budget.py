#!/usr/bin/env python3
"""Read-only Nearpane process budget. Run on macOS with Command Line Tools.

  python3 -B scripts/acceptance/stable-maturity/resource-budget.py --seconds 60
  # Only specify limits for a controlled scenario and comparable hardware.
  # For a long soak, use --seconds 259200 --interval 60.
  # --max-dot-mib 0 checks sampled embedded processes, not between-sample gaps.
  # Exit 0 = measured / requested budgets met, 1 = exceeded, 2 = incomplete.

No application launches or network requests. The existing XNU probes are
compiled in a temporary directory before measurement. Only aggregates reach
stdout. No arguments, executable paths, PIDs, or raw samples are logged.

CPU is percent of a single core for the host and its observed family, with
kernel-reaped CPU included. Memory is the sampled physical-footprint sum,
not unique RAM. Energy is a host-only kernel estimate, not battery drain.
Unrelated XPC services, descendants reparented away, WindowServer and
between-sample peaks are outside this scope. A hidden embedded Electron
process may remain alive. Its presence does not imply a visible panel.
"""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import plistlib
import re
import runpy
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
FAMILY = runpy.run_path(str(HERE / "sample-family.py"))
MIB = 1024 ** 2
BUDGETS = {
    "max_cpu": "familyCPUPercent",
    "max_footprint_mib": "familyPeakMiB",
    "max_growth_mib": "familyGrowthMiB",
    "max_dot_mib": "embeddedDotPeakMiB",
    "max_host_mw": "hostEstimatedMilliwatts",
}


def require(ok):
    if not ok:
        raise ValueError("incomplete measurement")


class Meter:
    """O(live process count) space, including during multi-day soaks."""
    def __init__(self):
        self.first = self.last = None
        self.count = self.peak = self.dot_peak = self.dot_seen = self.child_peak = 0
        self.unknown_child = False
        self.first_size = self.size = 0

    def add(self, sample):
        rows = sample["processes"]
        require(rows and rows[0]["exitMach"] == 0)
        if self.last is not None:
            identity = FAMILY["identity"]
            require(identity(rows[0]) == identity(self.first["processes"][0]))
            require(all(sample[k] == self.first[k] for k in
                        ("timebaseNumerator", "timebaseDenominator")))
            prior = {identity(r): r for r in self.last["processes"]}
            for row in rows:
                old = prior.get(identity(row))
                if old:
                    require(all(row[k] >= old[k] for k in
                                ("userTicks", "systemTicks", "reapedChildUserTicks",
                                 "reapedChildSystemTicks")))
            # Reject e.g. a changing ancestry that loses accumulated CPU.
            FAMILY["summary"]([self.last, sample])
        live = [r for r in rows if not r["exitMach"]]
        self.size = sum(r["footprintBytes"] for r in live)
        if self.first is None:
            self.first, self.first_size = sample, self.size
        self.child_peak = max(self.child_peak, len(live) - 1)
        self.peak = max(self.peak, self.size)
        dot = [r for r in live[1:] if "/Nearpane Dot.app/" in (r.get("executable") or "")]
        self.unknown_child |= any(not r.get("executable") for r in live[1:])
        self.dot_seen += int(bool(dot))
        self.dot_peak = max(self.dot_peak, sum(r["footprintBytes"] for r in dot))
        self.last = sample
        self.count += 1

    def report(self, energy_start, energy_end):
        require(self.count >= 2)
        totals = FAMILY["summary"]([self.first, self.last])
        host = self.first["processes"][0]
        for _, item in (energy_start, energy_end):
            require(item["pid"] == host["pid"] and
                    item["start"] == host["birthSec"] * 1000000 + host["birthUsec"])
        elapsed = energy_end[0] - energy_start[0]
        delta = energy_end[1]["energyNanojoules"] - energy_start[1]["energyNanojoules"]
        require(elapsed > 0 and delta >= 0)
        # Some machines return identically zero instead of a usable energy counter.
        return {
            "samples": self.count, "elapsedSeconds": totals["elapsedSeconds"],
            "hostCPUPercent": totals["hostSingleCorePercent"],
            "familyCPUPercent": totals["coveredFamilySingleCorePercent"],
            "familyPeakMiB": self.peak / MIB,
            "familyGrowthMiB": (self.size - self.first_size) / MIB,
            "familyEndMiB": self.size / MIB,
            "maxLiveChildren": self.child_peak,
            "embeddedDotSamples": self.dot_seen,
            "embeddedDotPeakMiB": None if self.unknown_child else self.dot_peak / MIB,
            "hostEstimatedMilliwatts": delta / elapsed / 1e6 if delta else None,
        }


def judge(report, args):
    exceeded, unavailable = [], []
    for key, column in BUDGETS.items():
        limit = getattr(args, key)
        if limit is None:
            continue
        value = report[column]
        if value is None:
            unavailable.append(column)
        elif value > limit:
            exceeded.append(column)
    gated = any(getattr(args, k) is not None for k in BUDGETS)
    report.update(exceeded=exceeded, unavailable=unavailable,
                  status="INCOMPLETE" if unavailable else "FAIL" if exceeded
                  else "PASS" if gated else "MEASURED")
    return 2 if unavailable else int(bool(exceeded))


def energy(probe, pid, exe):
    result = subprocess.check_output([probe, str(pid), exe], stderr=subprocess.DEVNULL, timeout=5)
    return time.monotonic(), json.loads(result)


def measure(args):
    exe = args.executable.resolve(strict=True)
    require(exe.name in ("NearpaneHost", "Nearpane"))
    info = plistlib.loads((exe.parent.parent / "Info.plist").read_bytes())
    version, build = info["CFBundleShortVersionString"], str(info["CFBundleVersion"])
    require(re.fullmatch(r"\d+\.\d+\.\d+", version) and build.isdigit())
    pid = args.pid
    if pid is None:
        matches = subprocess.check_output(["/usr/bin/pgrep", "-U", str(os.getuid()),
                                           "-x", exe.name], timeout=5, stderr=subprocess.DEVNULL)
        pid = int(matches.strip())  # ambiguous matches require --pid
    require(pid > 1)
    with tempfile.TemporaryDirectory(prefix="nearpane-budget-") as tmp:
        tree = Path(tmp) / "tree"
        power = Path(tmp) / "power"
        for src, out in ((HERE / "FamilyCounters.swift", tree),
                         (HERE.parent / "ordinary-windows/ResourceCounters.swift", power)):
            subprocess.run(["/usr/bin/xcrun", "swiftc", "-O", src, "-o", out],
                           check=True, capture_output=True, timeout=90)
        meter = Meter()
        start_energy = energy(power, pid, exe)
        meter.add(FAMILY["read"](tree, pid, exe))
        until = time.monotonic() + args.seconds
        while True:
            now = time.monotonic()
            wait = min(args.interval, until - now)
            if wait > 0:
                time.sleep(wait)
            meter.add(FAMILY["read"](tree, pid, exe))
            if time.monotonic() >= until:
                break
        report = meter.report(start_energy, energy(power, pid, exe))
        require(report["elapsedSeconds"] >= args.seconds * 0.99)
        report.update(onDiskVersion=version, onDiskBuild=build,
                      macOS=platform.mac_ver()[0], arch=platform.machine())
        return report


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--pid", type=int)
    parser.add_argument("--executable", type=Path,
                        default=Path("/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"))
    parser.add_argument("--seconds", type=float, default=60)
    parser.add_argument("--interval", type=float, default=5)
    for key in BUDGETS:
        parser.add_argument("--" + key.replace("_", "-"), type=float)
    args = parser.parse_args()
    if not (1 <= args.interval <= 3600 and args.interval <= args.seconds <= 604800):
        parser.error("require 1 <= interval <= 3600 and interval <= seconds <= 604800")
    for key in BUDGETS:
        value = getattr(args, key)
        if value is not None and (not math.isfinite(value) or value < 0):
            parser.error("expected finite, nonnegative budget")
    try:
        report = measure(args)
        code = judge(report, args)
        print(json.dumps(report, sort_keys=True, allow_nan=False))
        return code
    except (OSError, ValueError, RuntimeError, KeyError, subprocess.SubprocessError,
            plistlib.InvalidFileException, TypeError, ArithmeticError):
        print('{"status":"INCOMPLETE","reason":"check build, instance, kernel counters and tools"}')
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
