"""Check only a disposable capture mechanism. No Release or product timing is qualified."""
import json
import math
from pathlib import Path
import sys


def load(path):
    return [json.loads(line) for line in path.read_text().splitlines()] if path.is_file() else []


def numbers(row):
    ids = row.get("numbers")
    if (row.get("connection") == 1 and isinstance(ids, list) and ids and
            all(type(i) is int and i > 0 for i in ids) and len(ids) == len(set(ids))):
        return set(ids)
    return None


def proves_pair(row):
    left, right = row["display"], row["withoutPanel"]
    ticks = left["ticks"]
    if not (type(ticks) is int and ticks > 0 and ticks == right["ticks"] and row["tickSeconds"] > 0 and
            all(s["status"] == row["completeStatus"] and type(s["pts"]) in (int, float) and
                math.isfinite(s["pts"]) for s in (left, right))):
        return False
    lo = ticks * row["tickSeconds"] + row["offsetLow"]
    hi = ticks * row["tickSeconds"] + row["offsetHigh"]
    return (0 <= hi - lo < .001 and row["beforeChange"] <= lo and
            all(hi <= s["ended"] < lo + .15 for s in (left, right)) and
            left["markerPixels"] == (row["expectedPixels"] if row["marked"] else 0) and
            right["markerPixels"] == 0)


def summarize(out):
    before = load(out / "opening.jsonl")
    after = load(out / "closing.jsonl")
    rows = load(out / "pairs.jsonl")
    pairs = [row for row in rows if row["event"] == "pair"]
    match = []
    for row in pairs:
        displays = row.get("displaySamples", [row.get("display")])
        controls = row.get("exclusionSamples", [row.get("withoutPanel")])
        for left in displays:
            joined = [{**row, "display": left, "withoutPanel": right} for right in controls
                      if right["ticks"] == left["ticks"] and right["status"] == row["completeStatus"]]
            if len(joined) == 1 and proves_pair(joined[0]):
                match.append(joined[0])
                break
    original = numbers(before[0]) if len(before) == 1 else None
    terminal = numbers(after[0]) if len(after) == 1 else None
    inventories = [r for r in rows if r["event"] == "spaceInventory"]
    streaming = any(r.get("mode") == "streamWithCursor" for r in rows)
    sequence = (["beforePanel", "beforeShareableContent", "afterShareableContent"] +
                (["beforeExclusionStart", "afterExclusionStart", "afterDisplayStart"] if streaming else []) +
                [f"{side}Pair-{i}" for i in range(8) for side in ("before", "after")] + (["afterStreamsStopped"] if streaming else []) + ["panelClosed"])
    ordered = [r["turn"] for r in pairs] == list(range(8)) and all(r["marked"] is (r["turn"] % 2 == 1) for r in pairs)
    ticks = [r["display"]["ticks"] for r in match]
    return {"pairsRequested": 8, "pairsReturned": len(pairs), "completeSequence": ordered,
            "distinctChronologicalDisplayTicks": all(a < b for a, b in zip(ticks, ticks[1:])),
            "pairsWithProvedDisplayMetadataAndMarker":
            [{"turn": r["turn"], "marked": r["marked"], "ticks": r["display"]["ticks"]} for r in match],
            "bothMarkerStatesObserved": any(r["marked"] for r in match) and any(not r["marked"] for r in match),
            "spaceInventoryUnchangedThroughout": original is not None and
            [r["phase"] for r in inventories] == sequence and all(numbers(r) == original for r in inventories),
            "originalInventoryReturned": original is not None and original == terminal, "qualificationGranted": False}


if __name__ == "__main__":
    out = Path(sys.argv[1])
    summary = summarize(out)
    (out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary))
    sys.exit(0 if summary["completeSequence"] and summary["distinctChronologicalDisplayTicks"] and summary["bothMarkerStatesObserved"]
             and summary["originalInventoryReturned"] and summary["spaceInventoryUnchangedThroughout"] else 1)
