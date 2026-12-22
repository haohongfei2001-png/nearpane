#!/usr/bin/env python3
"""Replay P0 operation counts and phase timings from run 46390436701's ABBA artifact.

Read-only analysis; optional --output writes only derived JSON. Counts establish
removed work; elapsed differences still include scheduling and background load.
"""
import argparse
import collections
import gzip
import hashlib
import json
from pathlib import Path
import statistics

def distribution(values):
    if not values:
        return {"samples": 0, "median": None, "min": None, "max": None}
    return {"samples": len(values), "median": statistics.median(values), "min": min(values), "max": max(values)}

def raw_bytes(path):
    """The committed packet losslessly compresses original large receipts."""
    if path.is_file():
        return path.read_bytes()
    return gzip.decompress(path.with_name(path.name + ".gz").read_bytes())

def analyze(base):
    comparison_path = base / "comparison.json"
    comparison = json.loads(raw_bytes(comparison_path))
    assert comparison["comparison"]["status"] == "COMPARABLE"
    assert comparison["order"] == "ABBA"
    source_files = {}
    def source(path):
        data = raw_bytes(path)
        source_files[str(path.relative_to(base))] = {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        return data
    source(comparison_path)
    per_selection = []
    for run in comparison["runs"]:
        assert run["cleanup"]["confirmed"] is True and run["actualR4Inputs"] == 10
        directory = base / run["directory"]
        rows = []
        for line in source(directory / "product.stderr.log").splitlines():
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if isinstance(row, dict):
                rows.append(row)
        product = json.loads(source(directory / "product/product-result.json"))
        assert product["selectionTimingSchema"] == 1
        timing = run["selectionTiming"]
        for sample in timing["samples"]:
            step = sample["step"]
            if not step.startswith("singletonCycle/"):
                continue
            token = sample["selection"]
            starts = [row for row in rows if row.get("phase") == "navigation-dequeue" and row.get("job") == token]
            ends = [row for row in rows if row.get("phase") in ("navigation-job-finished", "navigation-user-activity-end")
                    and row.get("job") == token]
            assert len(starts) == 1 and len(ends) == 2
            begin, end = starts[0]["uptime"], max(row["uptime"] for row in ends)
            relevant = [row for row in rows if begin <= row.get("uptime", row.get("endedUptime", -1)) <= end]
            witnesses = [row for row in relevant if row.get("phase") == "witness-read-completed"]
            directories = [row for row in relevant if row.get("phase") == "desktop-read-task-exit"]
            workers = [row for row in relevant if row.get("phase") == "worker-request-exit"]
            physical = [row for row in relevant if row.get("event") == "stageHostObservationCompleted"]
            confirmed = run["measurement"]["samples"][step]["confirmedUptime"]
            verification = [row for row in relevant if row.get("event") == "stageSelectionVerificationBatch"]
            native_directory_ms = sum(row.get("nativeDurationMS", 0) for row in directories)
            value = {
                "run": run["directory"], "label": run["label"], "step": step,
                "jobMS": (end - begin) * 1000,
                "witnessCount": len(witnesses),
                "directoryCount": len(directories),
                "sharedOpeningCount": sum(row.get("sharedOpeningDirectory") is True for row in witnesses),
                "physicalReceiverReadCount": len(physical),
                "witnessMS": sum(row["durationMS"] for row in witnesses),
                "openingDirectoryMS": sum(row["openingDirectoryMS"] for row in witnesses),
                "closingDirectoryMS": sum(row["closingDirectoryMS"] for row in witnesses),
                "directoryNativeMS_NESTED": native_directory_ms,
                "meanDirectoryNativeMS_NESTED": native_directory_ms / len(directories) if directories else 0,
                "workerCount": len(workers),
                "workerMS": sum(row["durationMS"] for row in workers),
                "externalConfirmedToJobEndMS": (end - confirmed) * 1000,
                "tailWitnessCount": sum(row["uptime"] > confirmed for row in witnesses),
                "tailWitnessMS": sum(max(0, min(end, row["uptime"]) - max(confirmed, row["uptime"] - row["durationMS"] / 1000)) * 1000
                                     for row in witnesses),
                "afterFinalVerificationBatchMS": (end - verification[-1]["uptime"]) * 1000 if verification else None,
                "finalHealthMS": sum(row["durationMS"] for row in workers if row.get("operation") == 6
                                     and witnesses and row["uptime"] > witnesses[-1]["uptime"]),
                "acceptedModelMS": sample["acceptedModel"]["durationMS"],
            }
            for key, metric in sample["metrics"].items():
                value[key + "MS"] = metric["durationMS"]
            value["workerOperations"] = dict(collections.Counter(str(row["operation"]) for row in workers))
            per_selection.append(value)
    assert len(per_selection) == 40
    warm = {}
    for label in "AB":
        selections = [row for row in per_selection if row["label"] == label and row["step"] != "singletonCycle/0"]
        assert len(selections) == 18
        keys = sorted(key for row in selections for key, value in row.items() if type(value) in (float, int) or value is None)
        warm[label] = {key: distribution([row[key] for row in selections if row[key] is not None]) for key in set(keys)}
        warm[label]["perRunCounts"] = {run: {
            "selections": sum(row["run"] == run for row in selections),
            "witness": sum(row["witnessCount"] for row in selections if row["run"] == run),
            "directories": sum(row["directoryCount"] for row in selections if row["run"] == run),
            "sharedOpenings": sum(row["sharedOpeningCount"] for row in selections if row["run"] == run),
        } for run in sorted(set(row["run"] for row in selections))}
        warm[label]["workerOperations"] = dict(sum((collections.Counter(row["workerOperations"]) for row in selections), collections.Counter()))
        totals = {key: sum(row[key] for row in selections) for key in
                  ("witnessCount", "directoryCount", "sharedOpeningCount", "physicalReceiverReadCount",
                   "directoryNativeMS_NESTED", "workerCount", "workerMS")}
        totals["directoryNativeMeanPerReadMS"] = totals["directoryNativeMS_NESTED"] / totals["directoryCount"]
        totals["directoriesBeyondWitnessBrackets"] = totals["directoryCount"] - 2 * totals["witnessCount"] + totals["sharedOpeningCount"]
        warm[label]["totals"] = totals
    return {
        "schema": 1, "run": 46390436701,
        "sourceURL": "https://github.com/haohongfei2001-png/nearpane/actions/runs/46390436701",
        "baseline": comparison["bundles"]["A"]["revision"],
        "candidate": comparison["bundles"]["B"]["revision"],
        "comparisonStatus": comparison["comparison"]["status"], "qualificationGranted": False,
        "host": comparison["host"], "warm": warm, "sourceFiles": source_files,
        "limits": [
            "Warm excludes singletonCycle/0 in each run: 18 samples per revision.",
            "Phase times are per-selection sums; NESTED overlaps parent phases and must not be added.",
            "Lower operation counts demonstrate actual removed work; elapsed deltas also contain scheduling/background load and bundled integration changes.",
            "acceptedModel is an input-acceptance lower bound, not presented sidebar feedback.",
            "Physical observation ends are upper bounds, not first displayed frames.",
            "External-confirm-to-job-end is aligned per input; it is not the difference of unrelated medians.",
            "afterFinalVerificationBatchMS only includes jobs with that existing marker; samples reports its denominator.",
            "The baseline is 0c4 plus common acceptance/telemetry fixes. The candidate is exactly f6a0493e, not later commits."
        ]
    }

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = analyze(args.artifact)
    encoded = json.dumps(result, indent=2, sort_keys=True) + "\n"
    if args.output:
        args.output.write_text(encoded)
    print(json.dumps(result, sort_keys=True))

