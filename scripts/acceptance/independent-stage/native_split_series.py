"""Three disposable cohorts on one hosted Mac. The last pairs its original two windows twice."""
import hashlib
import json
import math
import subprocess
import uuid

from evaluate import original_windows_returned


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def read(path):
    return json.loads(path.read_bytes())


def positive_int(value):
    return type(value) is int and value > 0


def controller_comparison_succeeded(value):
    # Older Objective-C receipts boxed C comparison expressions as NSNumber integers.
    return value is True or (type(value) is int and value == 1)


def rectangle(value):
    return (isinstance(value, list) and len(value) == 4
            and all(type(n) in (int, float) and math.isfinite(n) for n in value)
            and value[2] > 0 and value[3] > 0)


def boundary(engine, config, sample, loan):
    reads = sample["reads"]
    require(controller_comparison_succeeded(sample["verified"]) and original_windows_returned(engine, config, reads),
            "three original home returns")
    require(0 < reads[0]["start"] <= reads[0]["end"] < reads[1]["start"] <= reads[1]["end"], "separate home reads")
    for row in reads:
        require(row["originalHomeCurrent"] is True and row["current"] == loan["id"] and row["currentCount"] == 1
                and row["currentType"] == 0 and uuid.UUID(row["currentUUID"]) == uuid.UUID(loan["uuid"]), "original current desktop")
        require(all(w["sameOriginalAX"] is True and w["axFullscreen"] is False and w["axMinimized"] is False
                    for w in row["windows"]), "original ordinary AX windows")
    return reads[0]["start"], reads[-1]["end"]


def verify_pair(folder, index, entry, engine, config, loan):
    require(entry["ordinal"] == index and entry["status"] == "OBSERVED" and entry["directory"] == f"pair-{index}",
            "individual pair did not finish")
    start, opened = boundary(engine, config, entry["opening"], loan)
    closing, end = boundary(engine, config, entry["closing"], loan)
    proof = entry["operation"]
    owner = config["fixtures"][0]
    numbers = [w["number"] for w in owner["windows"]]
    original = engine["originalSpaceInventory"]
    space = proof["halfSpace"]
    require(proof["observed"] is True and proof["nonce"] == config["nonce"] and proof["originalInventory"] == original
            and proof["home"] == loan["id"] and positive_int(space) and space not in original, "pair cohort or membership")
    require(all(controller_comparison_succeeded(proof[name]["returned"]) and len(proof[name]["readbacks"]) == 2
                and all(r["sameOriginalAX"] is True and r["originalHomeCurrent"] is True for r in proof[name]["readbacks"])
                for name in ("sourceBeforeTile", "siblingBeforeTile")), "fresh original receivers before tile")
    actions = {"tile": proof["tile"], "pair": proof["pair"]}
    visit = proof.get("visitRemainingNativeSpace", {})
    if "systemVisit" in visit:
        actions["visitOriginalSplitSibling"] = visit["systemVisit"]
    for op, original_action in actions.items():
        action = dict(original_action)
        child = action.pop("helperProcess")
        require(controller_comparison_succeeded(child["terminated"]) and child["exit"] == 0 and positive_int(child["pid"]),
                "system helper did not exit")
        stem = folder / entry["directory"] / f"native-split-{op}"
        request, result = read(stem.with_suffix(".request.json")), read(stem.with_suffix(".result.json"))
        require(result == action and action["operation"] == op and action["physicalGestureClaimed"] is False
                and action["qualificationGranted"] is False, "original system helper result")
        expected = dict(operation=op, nonce=config["nonce"], originalSpaces=original, home=loan["id"],
                        fixturePID=owner["pid"], fixtureBirth=owner["birth"], fixtureExecutable=owner["executable"], numbers=numbers)
        if op == "visitOriginalSplitSibling":
            expected.update(nativeSpace=space, originalInput=visit["inputBefore"])
            require(controller_comparison_succeeded(visit["arrived"]) and action["arrived"] is True
                    and action["issued"] is True and action["axError"] == 0
                    and action["route"] == "systemMissionControlOriginalFullscreenTileAXPress"
                    and action["verifiedInputAfter"] == expected["originalInput"] and len(expected["originalInput"]) == 5
                    and action["nonce"] == config["nonce"].lower() and action["fixturePID"] == owner["pid"]
                    and action["fixtureBirth"] == owner["birth"] and action["home"] == loan["id"]
                    and action["nativeSpace"] == space and action["numbers"] == numbers, "original fullscreen tile visit")
        require(request == expected, "original system helper request")
        if op == "tile":
            require(action["issued"] is True and action["axError"] == 0, "original split menu press")
        else:
            require(action.get("alreadyTogether") is True or (action.get("issued") is True and action.get("axError", 0) == 0),
                    "native pairing input")
    pair_reads = proof["pairReadbacks"]
    require(len(pair_reads) == 2 and opened < pair_reads[0]["uptime"] < pair_reads[1]["uptime"] < closing, "ordered pair reads")
    for row in pair_reads:
        require(row["same"] is True and row["verified"] is True and row["space"] == row["current"] == space
                and row["currentCount"] == 1 and row["numbers"] == numbers, "retained native pair")
        first, second = row["frames"]
        screen = row["screen"]
        require(all(rectangle(v) for v in (first, second, screen))
                and abs(first[0] + first[2] - second[0]) < 30 and abs(first[3] - second[3]) < 40
                and min(first[3], second[3]) > screen[3] * .8 and second[0] + second[2] - first[0] > screen[2] * .9,
                "actual left and right window frames")
    return start, end


def audit_cohort(folder, requested, result):
    config = read(folder / "config.json")
    engine = read(folder / "engine-result.json")
    series = read(folder / "split-series.json")
    require(result["nativeSplitControl"] == "OBSERVED" and engine == result["engineReceipt"] and engine["cleanup"] is True
            and engine["status"] == "NATIVE_SPLIT_CONTROL_OBSERVED" and engine["engineCreated"] is False
            and type(engine["windowWrites"]) is int and engine["windowWrites"] == 0 and result["R4ProductPath"] == "NOT_RUN",
            "native control final result")
    require(config["nativeSplitSeriesPairs"] == series["requested"] == requested and len(series["pairs"]) == requested
            and series["observed"] is True and series == engine["nativeSplitControl"]
            and series["nonce"] == config["nonce"] == engine["nonce"], "separate series receipt")
    nonce = str(uuid.UUID(config["nonce"]))
    require(original_windows_returned(engine, config, engine["finalObservations"]), "final original windows or inventory")
    prepared, cleanup = result["ciWorkspacePreparation"], result["ciWorkspaceCleanup"]
    loan = prepared["created"]
    require(prepared["status"] == cleanup["status"] == "READY" and cleanup["cleanup"] is True
            and loan == cleanup["created"] and loan["type"] == 0 and loan["id"] == prepared["current"] == engine["ordinaryHome"]
            and positive_int(loan["id"]) and positive_int(prepared["originalCurrent"])
            and prepared["originalCurrent"] == cleanup["originalCurrent"] == cleanup["current"] != loan["id"]
            and prepared["process"]["exit"] == cleanup["process"]["exit"] == 0, "same CI desktop loan and its return")
    for name, record in (("prepare", prepared), ("cleanup", cleanup)):
        raw = read(folder / f"ci-workspace-{name}-receipt.json")
        require(raw == record and read(folder / f"ci-workspace-{name}.json") == raw["process"],
                "original workspace helper receipt")
    controller = read(folder / "engine.json")
    require(controller["status"] == "PASS" and controller["exit"] == 0, "original Controller termination")
    state = read(folder / "ci-workspace-state.json")
    require(state["phase"] == "cleaned" and state["pendingAdd"] is False and state["created"] == loan
            and state["original"]["current"] == state["latest"]["current"] == prepared["originalCurrent"]
            and state["original"]["records"] == state["latest"]["records"]
            and state["original"]["display"] == state["latest"]["display"], "original runner desktop catalogue")
    owners = {(f["pid"], f["birth"], f["directory"]) for f in config["fixtures"]}
    children = result["fixtureCleanup"]
    require(len(children) == len(owners) == 2 and set((c["pid"], c["birth"], c["directory"]) for c in children) == owners
            and all(c["exit"] == 0 and c["command"] == "ownedWindowQuit" for c in children)
            and read(folder / "fixture-cleanup.json") == children, "two original fixture processes reaped")
    previous_end = 0
    for index, entry in enumerate(series["pairs"], 1):
        start, previous = verify_pair(folder, index, entry, engine, config, loan)
        require(previous_end < start, "re-pair preceded the previous original return")
        previous_end = previous
    return dict(nonce=nonce, owners=sorted((pid, born) for pid, born, _ in owners),
                nativeWorkerCreated=False, loanUUID=str(uuid.UUID(loan["uuid"])), originalCurrent=prepared["originalCurrent"],
                pairs=requested, returned=True)


def fresh_cohort(config, prepared, completed):
    nonce = str(uuid.UUID(config["nonce"]))
    owners = {(f["pid"], f["birth"]) for f in config["fixtures"]}
    loan = str(uuid.UUID(prepared["created"]["uuid"]))
    require(len(owners) == 2 and all(positive_int(pid) and positive_int(birth) for pid, birth in owners),
            "two current original fixture processes required")
    for prior in completed:
        require(prior["nonce"] != nonce and owners.isdisjoint(map(tuple, prior["owners"])) and prior["loanUUID"] != loan,
                "cohorts reused a fixture process, nonce or workspace loan")
        require(prior["originalCurrent"] == prepared["originalCurrent"], "runner desktop changed between cohorts")


def run_series(out, archive, revision, build, cohort, save):
    out.mkdir()
    rounds = [dict(ordinal=i, pairs=n, directory=f"cohort-{i}", status="NOT_RUN") for i, n in enumerate((1, 1, 2), 1)]
    result = dict(schema=1, revision=revision, productScenario="nativeSplitSeries", nativeSplitSeries="INCOMPLETE",
                  R4ProductPath="NOT_RUN", engine="NOT_RUN", qualificationGranted=False, rounds=rounds)
    save(out / "summary.json", result)
    completed = []
    try:
        with (out / "kit-build.log").open("x") as stdout, (out / "kit-build.stderr.log").open("x") as stderr:
            apps = build(archive, out / "kit", stdout=stdout, stderr=stderr)
        kit = read(out / "kit/build.json")
        require(kit["sourceRevision"] == revision and kit["sourceState"] == "clean" and kit["apps"] == apps
                and kit["archiveSHA256"] == hashlib.sha256(archive.read_bytes()).hexdigest(), "shared original control kit")
        for row in rounds:
            directory = out / row["directory"]
            row["status"] = "IN_PROGRESS"
            save(out / "summary.json", result)
            report = cohort(directory, row["pairs"], apps, completed)
            row["cohortResult"] = report.get("nativeSplitControl", "INCOMPLETE")
            row["cohortReason"] = (report.get("engineReceipt") or {}).get("reason", report.get("reason"))
            proof = audit_cohort(directory, row["pairs"], report)
            fresh_cohort(read(directory / "config.json"), report["ciWorkspacePreparation"], completed)
            completed.append(proof)
            row.update(status="OBSERVED", proof=proof)
            save(out / "summary.json", result)
        result["nativeSplitSeries"] = "OBSERVED"
    except (OSError, ValueError, KeyError, TypeError, IndexError, RuntimeError, subprocess.SubprocessError) as error:
        result["reason"] = f"{type(error).__name__}: {error}"
        for row in rounds:
            if row["status"] == "IN_PROGRESS":
                row["status"] = "INCOMPLETE"
    save(out / "summary.json", result)
    return result
