"""Offline analysis only. Reads the retained receipts and never opens a product process."""
import hashlib
import json
import math
import statistics
import sys
from pathlib import Path
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "scripts/acceptance/independent-stage"))
from selection_timing import NAVIGATION_PHASES, summarize, valid_poll

LANES = {
    "full": ("automatic-r4-split-47108391074", "47108391074/full/independent-runtime/"),
    "mixed": ("mixed-timing-46873660495", ""),
    "rapid": ("rapid-takeover-46857299480", ""),
}
METRICS = ("feedbackPresented", "firstWindowChangeObserved", "targetGroupUsableObserved",
           "visibleFocusFirstConfirmed", "visibleFocusTwiceConfirmed", "completePhysicalConfirmation",
           "transactionTaskFinished", "retainedActivityFinished", "inputQueueWait")


def distribution(values):
    observed = sorted(value for value in values if value is not None)
    if not observed:
        return [0, None, None, None]
    return [len(observed), round(statistics.median(observed), 3),
            round(observed[math.ceil(.95 * len(observed)) - 1], 3), round(observed[-1], 3)]


def focus_clocks(events, press):
    token, step, start = press["selection"], press["step"], press["inputUptime"]
    window = press["window"]
    polls = [e for e in events if e["phase"] == "R4PhysicalPoll" and
             (e["selection"], e["step"]) == (token, step)]
    first = second = previous_end = None
    for event in polls:
        read = event["observation"]
        focus = read["focus"]
        pid = focus["expectedPID"]
        targets = [w for w in read["windows"] if (w.get("pid"), w.get("number")) == (pid, window)]
        valid = (valid_poll(read, start) and read["received"] <= event["uptime"] and focus.get("required") is True
                 and focus.get("verified") is True and focus.get("focusedWindow") == focus.get("expectedWindow") == window
                 and focus.get("frontPIDBefore") == focus.get("frontPID") == pid and focus.get("frontUnchanged") is True
                 and focus.get("focusedElementTypeConfirmed") is True
                 and all(focus.get(k) == 0 for k in ("focusedWindowRead", "focusedTimeoutSetError", "rootTimeoutSetError"))
                 and len(targets) == 1 and "failure" not in targets[0] and targets[0].get("onScreen") is True
                 and targets[0].get("homeRequired") is True and targets[0].get("space") == targets[0].get("home"))
        if not valid:
            previous_end = None
            continue
        # Callback timestamp includes the foreground recheck following the separate native AX read.
        clock = (event["uptime"] - start) * 1000
        if first is None:
            first = clock
        if second is None and previous_end is not None and previous_end < read["readStart"]:
            second = clock
        previous_end = event["uptime"]
    return first, second


def groups(lane, step):
    if lane == "full":
        if step == "singletonCycle/0":
            return ["coldFirstSingleton"]
        if step.startswith("singletonCycle/"):
            return ["warmSingleton"]
        if step == "restoreCombinedGroup":
            return ["restorePair"]
        if step == "exactMemberWithinCombinedGroup":
            return ["chooseMemberOfPair"]
        return ["otherSingletonsAfterSetup"]
    if lane == "mixed":
        if not step.startswith("mixedSelection/"):
            return []
        role = step.split("/")[-1]
        return [role if role in ("singleton", "pair") else "memberOfPair"]
    return ["burst", step]


def analyze(lane, dirname, prefix):
    directory = HERE.parent / dirname
    with ZipFile(directory / "raw-evidence.zip") as z:
        originals = {}
        def raw(member):
            name = prefix + member
            value = z.read(name)
            originals[name] = hashlib.sha256(value).hexdigest()
            return value
        product = json.loads(raw("runtime/product/product-result.json"))
        events = product["events"]
        trace = []
        for line in raw("runtime/product.stderr.log").splitlines():
            if b'navigation-' not in line:
                continue
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if record.get("phase") in NAVIGATION_PHASES:
                trace.append(record)
        timing = summarize(product, trace)
        if lane == "full":
            indexed = json.loads((directory / "selection-timing.json").read_bytes())
            assert originals == indexed["inputFiles"]
            expected = {r["selection"]: r["durationMS"] for r in indexed["byInput"]}
            source = indexed["source"]
        else:
            archived = json.loads(raw("runtime/product/selection-timing.json"))
            expected = {r["selection"]: {k: m["durationMS"] for k, m in r["metrics"].items()} for r in archived["samples"]}
            source = json.loads(raw("summary.json"))["revision"]
        assert len(expected) == len(timing["samples"])
        for sample in timing["samples"]:
            for k, metric in sample["metrics"].items():
                a, b = metric["durationMS"], expected[sample["selection"]][k]
                assert (a is None and b is None) or (a is not None and b is not None and abs(a - b) < .00051)
    rows, buckets = [], {}
    for sample in timing["samples"]:
        step = sample["step"]
        selected = groups(lane, step)
        if not selected:
            continue
        press, = [e for e in events if e["phase"] == "R4AccessibilityButton"
                  and e["selection"] == sample["selection"] and e["step"] == step]
        assert press["route"] == "externalAXPress" and press["inputUptime"] == sample["inputUptime"]
        metrics = {k: v.get("durationMS") for k, v in sample["metrics"].items()}
        metrics["visibleFocusFirstConfirmed"], metrics["visibleFocusTwiceConfirmed"] = focus_clocks(events, press)
        for bucket in (["all", *selected] if lane == "full" else selected):
            buckets.setdefault(bucket, []).append(metrics)
        row = {"step": step, "request": sample["selection"], "inputUptime": press["inputUptime"],
               "window": press["window"], "ms": {k: round(metrics[k], 6) if metrics[k] is not None else None for k in METRICS}}
        rows.append(row)
    report = {"source": source, "inputSHA256": originals, "inputs": rows,
              "groups": {name: {"inputs": len(samples), **{k:distribution([s[k] for s in samples]) for k in METRICS}}
                         for name, samples in buckets.items()}}
    shutdown = product["stageWindowShutdown"]
    home = product["shutdownReturnReadback"]
    report["runCleanup"] = {"hostShutdown": shutdown, "productCleanup": product["cleanup"],
                            "originalHomeConfirmed": home["confirmed"], "physicalReturnReadEnds":
                            [observation["readEnd"] for observation in home["observations"]]}
    if lane == "rapid":
        report["rapidChoices"] = product["rapidSelection"]["choices"]
    return report


if __name__ == "__main__":
    data = {"metricSummaryOrder": ["observed", "medianMS", "nearestRankP95MS", "maxMS"],
            "lanes": {k: analyze(k, *v) for k, v in LANES.items()}}
    print(json.dumps(data, indent=2, allow_nan=False))
