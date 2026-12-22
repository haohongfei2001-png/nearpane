"""Replay two archived engineering runs. All times use the Host's monotonic clock."""
import gzip
import json
import zipfile
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parent.parent


def one(events, **fields):
    [match] = [item for item in events if all(item.get(key) == value for key, value in fields.items())]
    return match


def decompose(sample, events):
    start, job = sample["inputUptime"], sample["selection"]
    metrics = sample["metrics"]
    end = metrics["transactionWorkFinished"]["jobFinishedUptime"]
    assert metrics["transactionWorkFinished"]["successful"]
    rows = [row for row in events if start <= row.get("uptime", 0) <= end]
    assert one(rows, phase="navigation-selection-accepted")["job"] == job
    assert one(rows, phase="navigation-job-finished", job=job)["uptime"] == end
    witnesses = [row for row in rows if row.get("phase") == "witness-read-completed"]
    worker = [row for row in rows if row.get("phase") == "worker-request-exit"]
    focus = one(rows, event="stageCurrentWindowFocus", phase="confirmed", completed=True)
    post, following = [row for row in witnesses if row["uptime"] > focus["uptime"]][:2]
    assert following["sequence"] == post["sequence"] + 1
    assert post["focusPID"] == following["focusPID"] == focus["pid"]
    assert post["focusWindow"] == following["focusWindow"] == focus["window"]
    assert not post["sharedOpeningDirectory"] and not following["sharedOpeningDirectory"]
    second_start = following["uptime"] - following["durationMS"] / 1000
    # The second full read began under a separate reservation. No window action,
    # intervening navigation or unrelated producer is in this recorded interval.
    between = [row for row in rows if post["uptime"] < row["uptime"] < second_start]
    assert [row["phase"] for row in between] == [
        "metadata-scope-ended", "metadata-scope-reserved", "metadata-scope-drained"]
    assert all(row["purpose"] == "witness" for row in between)
    assert between[0]["scope"] != between[1]["scope"] == between[2]["scope"]
    assert not between[1]["pendingProducer"] and not between[1]["pendingPublisher"]
    receiver_count = 0
    spans = []
    for w in witnesses:
        a, b = w["uptime"] - w["durationMS"] / 1000, w["uptime"]
        receivers = [row for row in rows if a <= row["uptime"] <= b and row["event"] == "stageHostObservationCompleted"]
        assert all(row["completed"] for row in receivers)
        assert len(receivers) == len({(row["pid"], row["birth"], row["window"]) for row in receivers}) == 3
        receiver_count += len(receivers)
        spans.append((a, b))
    for request in worker:
        assert request["status"] == 0
        spans.append((request["requestStartUptime"], request["uptime"]))
    spans.append((focus["began"], focus["uptime"]))
    spans.sort()
    assert start <= spans[0][0] and spans[-1][1] <= end
    assert all(left[1] <= right[0] for left, right in zip(spans, spans[1:]))
    mutations = [r for r in worker if r["operation"] in (3, 4)]
    first_write = mutations[0]["requestStartUptime"] if mutations else None
    preceding = [w for w in witnesses if first_write is not None and w["uptime"] <= first_write]
    result = {
        "witnesses": len(witnesses), "receivers": receiver_count,
        "directories": sum(2 - int(w["sharedOpeningDirectory"]) for w in witnesses),
        "witnessMS": sum(w["durationMS"] for w in witnesses),
        "workerRequestMS": sum((r["uptime"] - r["requestStartUptime"]) * 1000 for r in worker),
        "focusPrimitiveMS": (focus["uptime"] - focus["began"]) * 1000,
        "otherElapsedMS": ((end - start) - sum(b - a for a, b in spans)) * 1000,
        "firstSpaceWriteSubmittedMS": (first_write - start) * 1000 if first_write else None,
        "witnessesBeforeFirstSpaceWrite": len(preceding) if first_write else None,
        "witnessMSBeforeFirstSpaceWrite": sum(w["durationMS"] for w in preceding) if first_write else None,
        "postFocusOpeningMS": following["openingDirectoryMS"],
        "postFocusGapMS": (second_start - post["uptime"]) * 1000,
        "jobFinishedMS": (end - start) * 1000,
        "retainedWorkFinishedMS": (metrics["transactionWorkFinished"]["retainedWorkFinishedUptime"] - start) * 1000,
    }
    for name in ("openingDirectoryMS", "physicalWindowsMS", "bindingMS", "closingDirectoryMS"):
        result[name] = sum(w[name] for w in witnesses)
    for op, name in ((2, "readback"), (3, "hide"), (4, "show"), (6, "health")):
        result[f"{name}RequestMS"] = sum((r["uptime"] - r["requestStartUptime"]) * 1000 for r in worker if r["operation"] == op)
    for name in ("feedbackPresented", "inputQueueWait", "firstWindowChangeObserved", "targetGroupUsableObserved", "completePhysicalConfirmation"):
        result[name + "MS"] = metrics[name]["durationMS"]
    return result


def summarize(timing, log, steps):
    events = [json.loads(line) for line in log.splitlines() if line.startswith(b"{")]
    rows = [decompose(one(timing["samples"], step=step), events) for step in steps]
    medians = {}
    for key in rows[0]:
        values = [row[key] for row in rows if row[key] is not None]
        medians[key] = round(median(values), 3) if values else None
    return {"steps": steps, "medians": medians}


def main():
    with zipfile.ZipFile(ROOT / "product-lifecycle-46526952720/raw-evidence.zip") as archive:
        prefix = "independent-runtime/runtime/"
        full_timing = json.loads(archive.read(prefix + "product/selection-timing.json"))
        full_log = archive.read(prefix + "product.stderr.log")
    mixed = ROOT / "mixed-selection-46506178237"
    mixed_timing = json.loads(gzip.decompress((mixed / "product-selection-timing.json.gz").read_bytes()))
    mixed_log = gzip.decompress((mixed / "product.stderr.log.gz").read_bytes())
    report = {"5e986c3e": {"warmSingleton": summarize(full_timing, full_log, [f"singletonCycle/{i}" for i in range(1, 10)])},
              "13c6672e": {group: summarize(mixed_timing, mixed_log, [f"mixedSelection/{i}/{group}" for i in range(3)])
                           for group in ("singleton", "pair", "otherMember", "firstMember")}}
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
