"""Join the original three AX presses to their workers, physical reads and native fullscreen takeover."""
import json
import math
import uuid

from selection_timing import number


def first_window_change_proof(product, engine, directory):
    """Join the optional external observation to the original first and second inputs."""
    result = {"status": "NOT_PROVEN"}
    try:
        choices = product["rapidSelection"]["choices"]
        first, second = choices[:2]
        home = engine["ordinaryHome"]
        stamps = {(r["pid"], r["birth"], r["number"]) for r in engine["enrolledWindows"]}
        receipts = []
        for path in directory.glob("r4-press-*.result.json"):
            row = json.loads(path.read_text())
            if row.get("inputUptime") == first["inputUptime"]:
                receipts.append((path.name, row))
        if len(stamps) != 3 or len(receipts) != 1:
            return result
        name, row = receipts[0]
        proof = row["firstWindowChange"]
        seen = proof["observedUptime"]
        if not (row["nonce"] == product["nonce"] and row["status"] == "ISSUED" and row["issued"] is True
                and row["axError"] == 0 and proof["status"] == "OBSERVED" and proof["waitedForProductSettlement"] is False
                and all(number(t) for t in (first["inputUptime"], seen, second["inputUptime"], proof["deadlineUptime"]))
                and first["inputUptime"] < seen < second["inputUptime"] and seen < proof["deadlineUptime"]):
            return result
        before, after = proof["before"], proof["after"]
        for rows in (before, after):
            if len(rows) != 3 or {(r["pid"], r["birth"], r["number"]) for r in rows} != stamps:
                return result
            for r in rows:
                f = r["frame"]
                if not (r["home"] == home and r["space"] > 0 and r["spaceContainsWindow"] is True
                        and r["homeContainsWindow"] is (r["space"] == home) and type(r["onScreen"]) is bool
                        and len(f) == 4 and all(type(v) in (int, float) and math.isfinite(v) for v in f) and min(f[2:]) > 0):
                    return result
        if not all(r["space"] == home and r["onScreen"] is True for r in before):
            return result
        initial = {r["number"]: r for r in before}
        changed = [r["number"] for r in after if
                   (r["space"] != home and r["onScreen"] is False) or
                   (r["space"] == home and r["onScreen"] is True and r["frame"] != initial[r["number"]]["frame"])]
        if changed and set(proof["changedWindows"]) == set(changed):
            result.update(status="OBSERVED", receipt=name, firstInput=first["inputUptime"], observed=seen,
                          nextInput=second["inputUptime"], changedWindows=changed)
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return result


def native_write_proof(product, enrolled, log):
    """Classify existing native traces after the run; never delay an AX press.

    A completed HIDE/SHOW proves that the old transaction already wrote. It
    does not prove a later PLACE reached a setter. Only a measured AX setter
    inside a still-running ordinary focus call establishes that narrower case.
    Missing events cannot prove zero writes (PLACE has no per-setter trace).
    """
    result = {"nativeWriteBeforeInput": "NOT_PROVEN", "ordinaryWriterInFlightAfterWrite": "NOT_PROVEN",
              "zeroWriteBeforeInput": "NOT_PROVEN", "evidence": [],
              "limitation": "Prior transaction writes do not establish partial PLACE; missing trace is not zero-write proof."}
    try:
        burst = product["rapidSelection"]
        originals, choices = burst["originalBindings"], burst["choices"]
        stamps = {(r["pid"], r["birth"], r["number"]) for r in enrolled}
        if (len(stamps) != 3 or len(originals) != 3 or not 1 <= len(choices) <= 3
                or len({r["group"] for r in originals}) != 3
                or {(r["pid"], r["birth"], r["window"]) for r in originals} != stamps):
            return result
        originals = {r["group"]: r for r in originals}
        pressed = {}
        for choice in choices:
            original = originals[choice["group"]]
            presses = [e for e in product["events"] if e.get("phase") == "R4AccessibilityButton"
                       and e.get("selection") == choice.get("job")]
            if (len(presses) == 1 and presses[0].get("route") == "externalAXPress"
                    and presses[0].get("inputUptime") == choice.get("inputUptime")
                    and presses[0].get("group") == choice["group"]
                    and presses[0].get("window") == original["window"]
                    and choice.get("epoch") == burst["epoch"] and number(choice.get("inputUptime"))):
                pressed[choice["job"]] = choice
        overlaps = []
        for new in pressed.values():
            old = pressed.get(new.get("precedingJob"))
            if old is None:
                continue
            times = [old.get("dequeued"), new["inputUptime"], new.get("accepted"), old.get("finished")]
            if all(number(t) for t in times) and times == sorted(times) and times[0] < times[1] < times[-1]:
                overlaps.append((old, new))
        entered = {}
        with log.open() as source:
            for line in source:
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(event, dict):
                    continue
                writes = []
                if event.get("event") == "spacesHostLifecycle" and event.get("operation") in (3, 4):
                    key = tuple(event.get(k) for k in ("operation", "intent", "epoch", "requestStartUptime"))
                    if event.get("phase") == "worker-request-enter":
                        entered[key] = event.get("uptime")
                        continue
                    if event.get("phase") != "worker-request-exit":
                        continue
                    start = entered.pop(key, None)
                    required = (2 | 128 if event["operation"] == 3 else 1) | 4 | 8 | 32
                    if (event.get("status") == 0
                            and event.get("terminalReceipt") is True and event.get("step") == "complete"
                            and event.get("cancelled") is False and type(event.get("flags")) is int
                            and event["flags"] & required == required and number(start)
                            and number(event.get("requestStartUptime")) and event["requestStartUptime"] <= start):
                        writes.append((event["requestStartUptime"], event.get("uptime"), None,
                                       {"source": "worker-request-exit", "operation": event["operation"],
                                        "intent": event["intent"], "workerEpoch": event["epoch"]}))
                elif (event.get("event") == "stageCurrentWindowFocus" and event.get("requiresRaise") is True
                      and (event.get("pid"), event.get("birth"), event.get("window")) in stamps
                      and number(event.get("began")) and number(event.get("uptime"))):
                    for setter in event.get("setters", []):
                        if (setter.get("executed") is True and setter.get("returned") is True and setter.get("axError") == 0
                                and number(setter.get("began")) and number(setter.get("uptime"))
                                and event["began"] <= setter["began"] <= setter["uptime"] <= event["uptime"]):
                            writes.append((event["began"], setter["uptime"], event["uptime"],
                                           {"source": "stageCurrentWindowFocus", "action": setter.get("action"),
                                            "pid": event["pid"], "birth": event["birth"], "window": event["window"],
                                            "writerEnded": event["uptime"], "writerCompleted": event.get("completed")}))
                for began, written, writer_end, facts in writes:
                    for old, new in overlaps:
                        if not (number(written) and old["dequeued"] <= began <= written < new["inputUptime"]):
                            continue
                        partial = writer_end is not None and new["inputUptime"] < writer_end <= old["finished"]
                        result["nativeWriteBeforeInput"] = "OBSERVED"
                        if partial:
                            result["ordinaryWriterInFlightAfterWrite"] = "OBSERVED"
                        # Retain at most one example of each kind per real overlap.
                        key = (old["job"], new["job"], facts["source"], partial)
                        if any(row["key"] == key for row in result["evidence"]):
                            continue
                        result["evidence"].append(dict(facts, key=key, oldJob=old["job"], nextJob=new["job"],
                            writeReturned=written, nextInput=new["inputUptime"], oldFinished=old["finished"],
                            ordinaryWriterInFlight=partial))
    except (OSError, ValueError, KeyError, TypeError):
        pass
    for row in result["evidence"]:
        row.pop("key")
    return result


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


def native_fullscreen_control(observation, original, enrolled):
    """A fixture's system fullscreen transition. Preserve each API's cardinality."""
    result = {"confirmed": False, "fullscreenReads": [], "rawCatalogReturned": False}
    try:
        target = enrolled[2]
        pid, birth, window = (target[k] for k in ("pid", "birth", "number"))
        home = observation["home"]
        if not (len(enrolled) == 3 and home in original and observation["originalInventory"] == original
                and (pid, birth, window) == tuple(observation[k] for k in ("pid", "birth", "window"))
                and observation["entryRequests"] == observation["exitRequests"] == 1
                and observation["entryAcknowledged"] is True and observation["exitAcknowledged"] is True
                and observation["windowsReturned"] is True):
            return result
        before, after = observation["before"], observation["afterExit"]

        def at_home(sample):
            return (sample["current"] == home and sample["currentType"] == 0 and sample["ownerFullscreen"] is False
                    and sample["currentCount"] == 1 and sample["cgPID"] == pid and sample["cgBirth"] == birth
                    and sample["cgVisible"] == 1 and sample["windowForward"] == [home]
                    and sample["currentReverse"].count(window) == 1)

        if not (at_home(before) and at_home(after) and sorted(before["global"]) == sorted(before["closingGlobal"]) == original):
            return result
        result["rawCatalogReturned"] = sorted(after["global"]) == sorted(after["closingGlobal"]) == original
        previous = None
        two = False
        last_end = before["end"]
        for s in observation["entrySamples"]:
            current, forward, reverse, catalog = (s[k] for k in ("current", "windowForward", "currentReverse", "global"))
            if not (number(s["start"]) and last_end <= s["start"] <= s["end"] <= after["start"]):
                return result
            last_end = s["end"]
            if not (current and current != home and s["currentType"] == 4 and s["currentCount"] == 1
                    and s["ownerFullscreen"] is True and s["cgPID"] == pid and s["cgBirth"] == birth and s["cgVisible"] == 1
                    and isinstance(catalog, list) and current in catalog and isinstance(forward, list) and current in forward
                    and isinstance(reverse, list) and reverse.count(window) == 1):
                previous = None
                continue
            result["fullscreenReads"].append({"current": current, "globalOccurrences": catalog.count(current),
                "windowForward": forward, "strictSingleForward": forward == [current], "start": s["start"], "end": s["end"]})
            # Unknown forward memberships remain evidence only. No cardinality
            # exception is carried into any product readback or write.
            if forward not in ([current], [current, current]):
                previous = None
                continue
            two |= previous == current
            previous = current
        result["confirmed"] = two and result["rawCatalogReturned"] and observation["observed"] is True
    except (IndexError, KeyError, TypeError, ValueError, AttributeError):
        pass
    return result


def cursor_inspection_request(engine, original_worker, reports):
    """Only a paired, exact inventory difference gives the reader two window IDs to inspect."""
    try:
        numbers = sorted(w["number"] for w in engine["enrolledWindows"])
        original = engine["originalSpaceInventory"]
        if len(reports) != 2 or len(numbers) != 3 or not original or engine["ordinaryHome"] not in original:
            return None
        candidate = None
        previous_end = None
        for index, report in enumerate(reports):
            if report["nonce"] != engine["nonce"] or report["mode"] != "home" or report["status"] != "UNKNOWN":
                return None
            observed, = report["observations"]
            if (observed["originalInventoryRestored"] is not False or observed["verified"] is not False
                    or sorted(w["number"] for w in observed["windows"] if w["verified"] is True) != numbers):
                return None
            if index == 0:
                released = observed["worker"]
                if (released["originalIdentityGone"] is not True or released["verified"] is not True
                        or (released["pid"], released["birth"]) != (original_worker["pid"], original_worker["birth"])):
                    return None
            elif previous_end is None or observed["uptime"] <= previous_end:
                return None
            previous_end = observed["uptime"]
            diagnostic = report["unmatchedInventoryDiagnostic"]
            delta, = diagnostic["extraDetails"]
            sid = delta["space"]
            if (delta["typeRead"] != 1 or delta["type"] != 3 or sid in original or delta["enrolledOccupants"] != []
                    or diagnostic["opening"] != diagnostic["closing"] or diagnostic["opening"] != observed["observedSpaceInventory"]
                    or sorted(original + [sid]) != sorted(diagnostic["opening"])):
                return None
            left, right = delta["owners"]
            ids = sorted([left["number"], right["number"]])
            if (left["pid"] != right["pid"] or ids[0] == ids[1] or any(n in numbers for n in ids)
                    or sorted(delta["openingOccupants"]) != ids or sorted(delta["closingOccupants"]) != ids
                    or any(r["descriptionCount"] != 1 or r["appleAnchorResult"] != 0 or r["signingInfoResult"] != 0
                           or r["signingID"] != "com.apple.WindowServer" for r in (left, right))):
                return None
            proposal = dict(nonce=engine["nonce"], home=engine["ordinaryHome"], original=original, extra=sid, windows=ids, pid=left["pid"])
            if candidate and candidate != proposal:
                return None
            candidate = proposal
        return candidate
    except (AttributeError, IndexError, KeyError, TypeError, ValueError):
        return None
