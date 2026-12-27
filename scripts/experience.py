"""Read-only analysis of version_delta.experience. See PERFORMANCE_EXPERIENCE_CENTER.md."""
import json
import math
import re
from statistics import median

# Milliseconds from the same input event. Only comparable warm, local paths
# have an absolute p95 limit. Launch is measured separately, including outliers.
TIMINGS = {
    "switch": {"feedback": 50, "ready": 100, "settled": 200},
    "input": {"glyph": 50},
    "load": {"feedback": 50, "usableContent": 200},
    "launch": {"ready": None},
}
MOTION = {"scroll", "drag", "transition"}
REQUIRED = set(TIMINGS) | MOTION | {"idle"}


def number(x):
    return type(x) in (int, float) and 0 <= x < 2**53


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def timings(kind, samples, full):
    fields = TIMINGS[kind]
    minimum = 3 if kind == "launch" else 20
    require(isinstance(samples, list) and samples, "expected timing samples")
    require(not full or len(samples) >= minimum, f"need at least {minimum} samples per side")
    for row in samples:
        require(isinstance(row, list) and len(row) == len(fields)
                and all(number(x) and x > 0 for x in row) and row == sorted(row),
                "expected ordered positive ms for " + ", ".join(fields))
    result = {"n": len(samples)}
    for field, column in zip(fields, zip(*samples)):
        values = sorted(column)
        result[field] = {"median": median(values), "max": values[-1]}
        if len(values) >= 20:
            result[field]["p95"] = values[math.ceil(0.95 * len(values)) - 1]
    return result


def motion(data, full):
    # Accumulate actual hitch durations, never infer hitches from sampled frame gaps.
    require(isinstance(data, dict), "expected motion capture")
    active, hitches = data.get("activeMs"), data.get("hitchesMs")
    require(number(active) and active > 0 and isinstance(hitches, list)
            and all(number(x) and x > 0 for x in hitches) and sum(hitches) <= active,
            "invalid activeMs or hitchesMs")
    require(not full or active >= 5000, "need 5000 ms of active motion per side")
    return {"activeMs": active, "count": len(hitches), "worstMs": max(hitches, default=0),
            "msPerSecond": sum(hitches) / active * 1000}


def idle(data, full):
    # Direct output of stable-maturity/resource-budget.py. No energy reading
    # is different from zero watts. Do not condition a result on that counter.
    require(isinstance(data, dict) and data.get("status") in ("MEASURED", "PASS")
            and data.get("exceeded") == [] and data.get("unavailable") == [],
            "missing, failed or incomplete resource measurement")
    keys = ("elapsedSeconds", "familyCPUPercent", "familyPeakMiB", "familyEndMiB")
    require(all(number(data.get(k)) for k in keys)
            and 0 < data["familyEndMiB"] <= data["familyPeakMiB"]
            and type(data.get("samples")) is int and data["samples"] >= 2
            and data["elapsedSeconds"] >= (59.4 if full else 1), "invalid idle sample or duration")
    require(all(isinstance(data.get(k), str) and re.fullmatch(pattern, data[k]) for k, pattern in
                (("onDiskVersion", r"[0-9]+\.[0-9]+\.[0-9]+"), ("onDiskBuild", r"[0-9]+"))),
            "missing version or build in resource measurement")
    return {k: data[k] for k in keys}


def evaluate(row, full, app):
    kind = row["kind"]
    hz = row.get("hz")
    require(number(hz) and hz >= 1, "expected actual refresh rate in hz")
    require(isinstance(row.get("source"), str) and row["source"].strip().lower() not in
            ("", "pass", "ok", "todo", "n/a"), "missing measurement source")
    period = 1000 / hz
    result, failures, alerts = {}, [], []
    for side in ("candidate", "baseline"):
        if side == "baseline" and not full and side not in row:
            continue
        data = row.get(side)
        try:
            if kind in TIMINGS:
                result[side] = timings(kind, data, full)
            elif kind in MOTION:
                result[side] = motion(data, full)
            else:
                result[side] = idle(data, full)
                if side == "candidate" and app:
                    require(data.get("onDiskVersion") == app["version"] and
                            data.get("onDiskBuild") == str(app.get("build")), "wrong candidate build")
        except ValueError as error:
            raise ValueError(f"{side}: {error}") from error

    current, prior = result["candidate"], result.get("baseline")
    if kind in TIMINGS:
        for field, limit in TIMINGS[kind].items():
            sample = current[field]
            if limit and sample.get("p95", 0) > limit:
                failures.append(f"{field} p95 > {limit} ms")
            if limit and sample["max"] >= 2 * limit:
                alerts.append(f"{field} isolated delay")
            if kind == "launch" and sample["max"] > 2 * sample["median"]:
                alerts.append("launch outlier")
            if prior:
                metric = "p95" if limit and "p95" in sample and "p95" in prior[field] else "median"
                before = prior[field][metric]
                if sample[metric] > max(1.2 * before, before + period):
                    alerts.append(f"{field} {metric} regression")
    elif kind in MOTION:
        if current["msPerSecond"] >= 5:
            if current["activeMs"] < 5000:
                alerts.append("short motion capture, repeat over at least 5000 active ms")
            else:
                failures.append("hitch time >= 5 ms/s")
        if current["worstMs"] >= 100:
            failures.append("single hitch >= 100 ms")
        elif current["worstMs"] >= 3 * period:
            alerts.append("long hitch")
        if prior and current["msPerSecond"] >= prior["msPerSecond"] + 1:
            alerts.append("hitch regression")
    elif prior:
        require(any(row["candidate"][k] != row["baseline"][k] for k in ("onDiskVersion", "onDiskBuild")),
                "idle baseline must be a distinct build")
        require(all(row["candidate"].get(k) and row["candidate"][k] == row["baseline"].get(k)
                    for k in ("macOS", "arch")), "different or missing resource environments")
        require(abs(current["elapsedSeconds"] / prior["elapsedSeconds"] - 1) <= 0.1,
                "different idle durations")
        for key, delta in (("familyCPUPercent", 0.5), ("familyPeakMiB", 32), ("familyEndMiB", 32)):
            if current[key] > max(prior[key] + delta, prior[key] * 1.2):
                alerts.append(key + " regression")

    result.update(kind=kind, hz=hz, failures=failures, alerts=alerts,
                  status="FAIL" if failures else "REVIEW" if alerts else "MEASURED")
    return result


def review_retest(row, result, app):
    # Keep the original samples and baseline. A retry cannot change the task,
    # refresh rate or comparison, and must meet the complete sampling budget.
    retry = row["retest"]
    require(isinstance(retry, dict) and set(retry) == {"source", "candidate"},
            "retest requires only a separate source and candidate samples")
    require(isinstance(retry["source"], str) and retry["source"].strip() != row["source"].strip(),
            "retest must reference a distinct capture")
    measured = evaluate({**row, **retry}, True, app)
    if row["kind"] == "idle":
        require(all(retry["candidate"][key] == row["candidate"][key]
                    for key in ("onDiskVersion", "onDiskBuild")), "different retest build")
    result["retest"] = measured
    result["failures"].extend("retest: " + issue for issue in measured["failures"])
    result["alerts"].extend("retest: " + issue for issue in measured["alerts"])
    note = row.get("investigation")
    explained = isinstance(note, str) and note.strip().lower() not in ("", "pass", "ok", "todo", "n/a")
    if result["failures"]:
        result["status"] = "FAIL"
    elif measured["alerts"] or (result["alerts"] and not explained):
        result["status"] = "REVIEW"
    else:
        result["status"] = "MEASURED"


def analyze(rows, *, full=False, app=None):
    require(isinstance(rows, list) and rows, "version_delta.experience: expected non-empty list")
    results = []
    for index, row in enumerate(rows):
        kind = row.get("kind") if isinstance(row, dict) else None
        require(isinstance(kind, str) and kind in REQUIRED, f"experience[{index}]: invalid kind")
        try:
            result = evaluate(row, full, app)
            if "retest" in row:
                review_retest(row, result, app)
            results.append(result)
        except ValueError as error:
            raise ValueError(f"experience[{index}] {kind}: {error}") from error
    if full:
        missing = REQUIRED - {r["kind"] for r in results}
        require(not missing, "version_delta.experience missing: " + ", ".join(sorted(missing)))
    return results


def check(results):
    problems = [f"{i} {r['kind']}: " + ", ".join(r["failures"] + r["alerts"])
                for i, r in enumerate(results) if r["status"] != "MEASURED"]
    require(not problems, "version_delta.experience: " + " / ".join(problems))


def inspect_file(path, full):
    data = json.loads(path.read_bytes())
    if isinstance(data, dict):
        cases = data.get("productCases")
        require(isinstance(cases, dict) and isinstance(cases.get("version_delta"), dict),
                "expected productCases.version_delta")
        data = cases["version_delta"].get("experience")
    results = analyze(data, full=full)
    print(json.dumps({"scope": "full metrics" if full else "diagnostic only",
                      "results": results}, indent=2, allow_nan=False))
    check(results)
    return 0
