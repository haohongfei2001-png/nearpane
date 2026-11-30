"""Join the original three AX presses to their workers, physical reads and native fullscreen takeover."""
import json
import uuid

from selection_timing import number


def overlap_proof(product, enrolled):
    result = {"confirmed": False, "overlapMS": []}
    burst = product.get("rapidSelection") or {}
    try:
        choices, originals = burst["choices"], burst["originalBindings"]
        if not (burst["complete"] is True and len(choices) == len(originals) == len(enrolled) == 3
                and product.get("actualR4Inputs") == 3):
            return result
        stamps = {(x["pid"], x["birth"], x["number"]) for x in enrolled}
        if {(x["pid"], x["birth"], x["window"]) for x in originals} != stamps or len(stamps) != 3:
            return result
        events = product["events"]
        presses = [e for e in events if e.get("phase") == "R4AccessibilityButton"]
        if len(presses) != 3 or len({uuid.UUID(c["request"]) for c in choices}) != 3:
            return result
        for index, (press, choice, original) in enumerate(zip(presses, choices, originals)):
            if not (press["step"] == f"rapidSelection/{index}" and press["route"] == "externalAXPress"
                    and press["window"] == original["window"] and press["group"] == choice["group"] == original["group"]
                    and press["selection"] == choice["job"] and press["inputUptime"] == choice["inputUptime"]
                    and choice["epoch"] == burst["epoch"] and choice["discardedFromQueue"] is False
                    and choice["feedbackFinished"] is True and choice["successful"] is (index == 2)):
                return result
            times = [choice[k] for k in ("inputUptime", "accepted", "dequeued", "activityEnded", "finished")]
            if not all(number(t) for t in times) or times != sorted(times):
                return result
            if index:
                old = choices[index - 1]
                if not (choice["precedingJob"] == old["job"] and old["dequeued"] <= choice["inputUptime"] <= choice["accepted"] < old["activityEnded"]
                        and old["finished"] <= choice["dequeued"] and old["pendingBeforeCompletion"] == choice["request"] == old["pendingAfterCompletion"]):
                    return result
                result["overlapMS"].append((old["activityEnded"] - choice["accepted"]) * 1000)
        final, original = choices[-1], originals[-1]
        final_event, = [e for e in events if e.get("phase") == "rapidSelectionFinalFocus"]
        reads = final_event["observations"]
        selected, = [e for e in events if e.get("phase") == "R4SelectionSettled" and e["selection"] == final["job"]]
        if not (selected["verifiedActive"] is True and selected["selectedMember"] == original["member"]
                and final["pendingBeforeCompletion"] == final["request"] and final["pendingAfterCompletion"] is None
                and final_event["window"] == original["window"] and len(reads) == 2
                and final["finished"] <= reads[0]["readStart"] < reads[0]["readEnd"] <= reads[1]["readStart"] < reads[1]["readEnd"]):
            return result
        for read in reads:
            polls = [e for e in events if e.get("phase") == "rapidSelectionFinalPhysicalPoll"
                     and e.get("readStart") == read["readStart"] and e.get("readEnd") == read["readEnd"]]
            if len(polls) != 1:
                return result
            focus = polls[0]["focus"]
            if not (polls[0]["verified"] is True and focus["verified"] is True and
                    focus["frontPIDBefore"] == original["pid"] == focus["frontPID"] and
                    focus["focusedWindow"] == original["window"]):
                return result
            rows = read["windows"]
            if len(rows) != 3 or {(r["pid"], r["number"]) for r in rows} != {(p,n) for p,_,n in stamps}:
                return result
            if not all(r["framePreserved"] is True and r["visibilityMatched"] is True and
                       r["onScreen"] is (r["number"] == original["window"]) and (r["home"] == r["space"]) == r["onScreen"] for r in rows):
                return result
        result.update(confirmed=True, finalReadEnd=reads[-1]["readEnd"])
    except (ValueError, KeyError, IndexError, TypeError):
        pass
    return result


def takeover_proof(product, engine, log, workers):
    result = {"confirmed": False, "overlap": overlap_proof(product, engine.get("enrolledWindows", []))}
    try:
        proof = product["rapidTakeover"]
        owner = str(uuid.UUID(proof["ownerGeneration"]))
        original = product["rapidSelection"]["originalBindings"][-1]
        times = [proof[k] for k in ("requested", "entryObserved", "returnRequested", "ended")]
        if not (result["overlap"]["confirmed"] and all(number(t) for t in times) and times == sorted(times)
                and result["overlap"]["finalReadEnd"] <= times[0] and proof["fullscreen"] > 0
                and proof["home"] == engine["ordinaryHome"] != proof["fullscreen"]
                and all(proof[k] is True for k in ("entryIssued", "entryAcknowledged", "yielded", "returnAcknowledged", "returnedFromFullscreen"))
                and all(proof[k] == original[k] for k in ("pid", "birth", "window"))):
            return result
        reads = proof["homeDuringFullscreen"]
        if len(reads) != 2 or not (times[1] <= reads[0]["readStart"] < reads[0]["readEnd"] <= reads[1]["readStart"] < reads[1]["readEnd"] <= times[2]):
            return result
        companions = {(e["pid"], e["number"]) for e in engine["enrolledWindows"] if e["number"] != original["window"]}
        for r in reads:
            rows = r["windows"]
            if len(rows) != 2 or {(w["pid"],w["number"]) for w in rows} != companions or not all(
                    w["onScreen"] is False and w["framePreserved"] is True and w["space"] == w["home"] == proof["home"] for w in rows):
                return result
        result["takeovers"] = []
        with log.open() as source:
            for line in source:
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if (isinstance(e, dict) and e.get("event") == "independentStageProduct" and e.get("phase") == "host-system-takeover"
                        and e.get("generation", "") == proof["ownerGeneration"] and e.get("terminationOwnsLane") is False
                        and number(e.get("uptime")) and times[0] <= e["uptime"] <= reads[-1]["readEnd"]):
                    result["takeovers"].append(e)
        result["confirmed"] = bool(result["takeovers"] and workers["confirmed"] and len(workers["ledgers"]) == 1 and any(
            r["path"].split("/")[-1] == "spaces-lifecycle-" + owner + ".json"
            and (r["hostPID"], r["hostBirth"]) == (product["hostPID"], product["hostBirth"]) for r in workers["matchingHostWorkers"]))
    except (OSError, ValueError, KeyError, IndexError, TypeError):
        pass
    return result
