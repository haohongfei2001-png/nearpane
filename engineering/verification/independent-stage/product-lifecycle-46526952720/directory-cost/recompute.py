"""Partition the recorded 46526952720 directory calls without sampling another desktop."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
import statistics
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
PREFIX = "independent-runtime/runtime/"


def stats(values):
    if not values:
        return {"n": 0}
    ordered = sorted(values)
    return {"n": len(values), "medianMS": round(statistics.median(ordered), 3),
            "p95MS": round(ordered[math.ceil(len(ordered) * .95) - 1], 3), "sumMS": round(sum(values), 3)}


def index(events, **match):
    items = {}
    for e in events:
        if all(e.get(k) == v for k, v in match.items()):
            key = (e["readSession"], e["requestRevision"])
            assert key not in items
            items[key] = e
    return items


def analyze(events, samples):
    created = index(events, phase="desktop-read-task-created")
    started = index(events, phase="desktop-read-task-started")
    ended = index(events, phase="desktop-read-task-exit")
    native = index(events, event="desktopOverviewNativeTiming")
    assert created.keys() == started.keys() == ended.keys() == native.keys()
    # creator-return lacks readSession in this exact build. Only associate it when
    # the whole recording gives that revision exactly one producing session.
    counts = Counter(revision for session, revision in created)
    returns = {}
    for e in events:
        if e.get("phase") == "desktop-read-creator-return" and counts[e["requestRevision"]] == 1:
            assert e["requestRevision"] not in returns
            returns[e["requestRevision"]] = e
    warm = {r["step"]: (r["inputUptime"], r["metrics"]["transactionWorkFinished"]["endUptime"])
            for r in samples if r["step"] in {f"singletonCycle/{i}" for i in range(1, 10)}}
    assert len(warm) == 9
    rows = []
    for key,c in created.items():
        if c["creatorKind"] != "metadata-owner":
            continue
        e, n = ended[key], native[key]
        assert n["completed"] and not n["truncated"] and e["receivedReply"]
        start = c["readCallStartedUptime"]
        finish = e["taskStartedUptime"] + e["durationMS"] / 1000
        phases = n["phaseMS"]
        boundaries = [("hostBeforeTask", start), ("taskQueue", c["taskCreatedUptime"]),
                      ("hostBeforeReaderAwait", started[key]["taskStartedUptime"]),
                      ("toServiceNativeEntry", e["readerAwaitStartedUptime"]),
                      ("serviceNativeAndCoding", n["beganUptime"]),
                      ("fromServiceThroughHostDecodeAndResume", n["endedUptime"]),
                      ("hostAfterReaderThroughProducerCommit", e["readerReturnedUptime"]), ("end", finish)]
        wall = {label: (t2-t1)*1000 for (label,t1),(_,t2) in zip(boundaries, boundaries[1:])}
        assert min(wall.values()) >= 0 and abs(sum(phases.values()) - wall["serviceNativeAndCoding"]) < .001
        wall["totalThroughProducerCommit"] = (finish - start) * 1000
        components = {
            "twoWindowCensuses": phases["first-window-list"] + phases["second-window-list"],
            "twoSpaceBoundaries": phases["first-boundary"] + phases["last-boundary"],
            "twoAXRolePasses": phases["current-window-roles"] + phases["background-window-roles"]}
        matching = [step for step,(begin,end) in warm.items() if begin <= start <= finish <= end]
        assert len(matching) <= 1
        row = {"session": key[0], "revision": key[1], "warmStep": next(iter(matching), None),
               "producerCompleted": e["completed"], "wallMS": wall, "nativePhaseMS": phases,
               "nativeComponentsMS": components, "hostProjectionMS": e["groupProjectionMS"],
               "hostObserveDirectoryMS": e["observeDirectoryMS"]}
        if (r := returns.get(key[1])) is not None:
            row["creatorReturn"] = {k: r[k] for k in ("producerToCreatorMS", "publicationMS", "deferred", "published")}
        rows.append(row)

    def breakdown(group):
        phasekeys = sorted({k for r in group for k in r["nativePhaseMS"]})
        returned = [r["creatorReturn"] for r in group if "creatorReturn" in r]
        return {"requests": len(group), "completedProducers": sum(r["producerCompleted"] for r in group),
                "wall": {k: stats([r["wallMS"][k] for r in group]) for k in group[0]["wallMS"]},
                "nativePhases": {k: stats([r["nativePhaseMS"][k] for r in group if k in r["nativePhaseMS"]]) for k in phasekeys},
                "nativeComponents": {k: stats([r["nativeComponentsMS"][k] for r in group]) for k in group[0]["nativeComponentsMS"]},
                "projection": stats([r["hostProjectionMS"] for r in group]),
                "observeDirectory": stats([r["hostObserveDirectoryMS"] for r in group]),
                "creatorResumption": stats([v["producerToCreatorMS"] for v in returned]),
                "creatorPublication": stats([v["publicationMS"] for v in returned]),
                "creatorPublicationFlags": dict(Counter("published" if v["published"] else
                    ("deferred" if v["deferred"] else "unpublished") for v in returned))}
    return {"sourceRevision":"5e986c3e14778583751a96da838750764d5d1488","run":46526952720,
            "qualificationGranted": False,
            "matchedPersistentServiceTimingsByCreator": dict(Counter(c["creatorKind"] for c in created.values())),
            "allMetadataOwned": breakdown(rows), "nineWarmSingletons": breakdown([r for r in rows if r["warmStep"]]),
            "warmReadCounts": dict(Counter(r["warmStep"] for r in rows if r["warmStep"]))}, rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--requests", type=Path, help="write the per-request timings as JSON Lines")
    args = parser.parse_args()
    with ZipFile(HERE.parent / "raw-evidence.zip") as archive:
        events = []
        for line in archive.read(PREFIX + "product.stderr.log").splitlines():
            if line.startswith(b"{"):
                event = json.loads(line)
                if isinstance(event, dict):
                    events.append(event)
        samples = json.loads(archive.read(PREFIX + "product/selection-timing.json"))["samples"]
    report, rows = analyze(events, samples)
    if args.requests:
        args.requests.write_text("".join(json.dumps(row) + "\n" for row in rows))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
