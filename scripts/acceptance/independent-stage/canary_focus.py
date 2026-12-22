"""Read the actual disposable launch ticket, original AX receiver, membership and cleanup receipts."""
import json


def rows(path):
    if not path.is_file():
        return []
    result = []
    for line in path.read_bytes().splitlines():
        try:
            item = json.loads(line)
            if isinstance(item, dict):
                result.append(item)
        except (ValueError, UnicodeDecodeError):
            continue
    return result


def complete_focus(event):
    samples = event.get("observations", [])
    return (event.get("event") == "fixtureFocusAXEndpoint" and len(samples) == 2 and all(
        all(o.get(k) is True for k in ("retainedObjectFocused", "originalIdentity", "ownerKey", "originalHomeVisible"))
        and o.get("systemFocus", {}).get("frontmostRead") == 0
        and o["systemFocus"].get("frontmostTrue") is True for o in samples))


def evaluate_canary(out, mode, engine, config, children, workspace):
    native = rows(out/"engine.stderr.log")
    trace = rows(out/"engine.log")
    tickets = [(i,e) for i,e in enumerate(trace) if e.get("event") == "engineReceipt" and e.get("operation") == 8]
    targets = engine.get("enrolledWindows") or []
    gap = [e for e in native if e.get("event") == "spacesLaunchFrontmostGap"]
    home_evidence = [e for e in native if e.get("event") == "spacesLaunchHome"]
    reads = [e for e in home_evidence if e.get("phase") == "sample"]
    marker = out/"FixtureA/canary-frontmost-delay.json"
    delay = json.loads(marker.read_bytes()) if marker.is_file() else None
    cleanup = (engine.get("cleanup") is True and len(targets) == 3 and len(children) == 2
               and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in children)
               and workspace and workspace.get("status") == "READY" and workspace.get("cleanup") is True)
    finals = engine.get("finalObservations") or []
    restored = (len(finals) == 2 and all(e.get("verified") is True and
                e.get("inventoryBefore") == e.get("inventoryAfter") == engine.get("originalSpaceInventory")
                and len(e.get("windows",[])) == 3 and {row["number"] for row in e["windows"]} == {t["number"] for t in targets}
                and all(row.get("verified") is True for row in e["windows"]) for e in finals))
    op = tickets[0][1] if len(tickets) == 1 else {}
    index = tickets[0][0] if len(tickets) == 1 else 0
    receiver = any(map(complete_focus,trace[:index])) and any(map(complete_focus,trace[index+1:]))
    original = (engine.get("status") == "CANARY_FRONTMOST_OBSERVED" and engine.get("nonce") == config["nonce"]
                and engine.get("engineCreated") is True and engine.get("windowWrites") == 0
                and engine.get("qualificationGranted") is False and op.get("ticket",0)>0 and op.get("phase") == "launch-canary"
                and op.get("status") == 0 and op.get("submit") == 0 and op.get("poll") == 0)
    recovery = False
    if len(gap) == 1 and targets:
        a,g = targets[0],gap[0]
        indices = [i for i,s in enumerate(reads) if s.get("frontmostGapWindow") == a["number"]]
        if len(indices) == 1:
            i = indices[0]
            home = engine["ordinaryHome"]
            pairs = list(zip(home_evidence[::2], home_evidence[1::2]))
            complete_memberships = (len(home_evidence) == 2*len(reads) and all(
                sample == reads[j] and membership.get("phase") == "membership"
                and membership.get("window") == sample.get("window") and sample.get("window", 0) > 0
                for j,(membership,sample) in enumerate(pairs)))
            recovery = (g.get("originalPID") == g.get("observedPID") == g.get("receiverPID") == a["pid"]
                and g.get("originalBirth") == g.get("observedBirth") == a["birth"]
                and g.get("originalWindow") == g.get("focusNumber") == a["number"] and g.get("axError") == -25204
                and all(g.get(k) == 0 for k in ("systemAppError","focusError","numberError"))
                and all(g.get(k) == 1 for k in ("ownerAtStart","retainedReceiverMatched","visibleOrdinary","ownerAtEnd"))
                and 0 < i and i+3 == len(reads) and reads[i].get("focusReadError") == -25204 and reads[i].get("focusSame") == 0
                and complete_memberships and reads[i].get("confirmedHome") == 0 and reads[i].get("previousHome") == home
                and all(p.get("memberships") == [home] and p.get("currentOrdinary") == [home]
                        and s.get("reverseContains") is True and s.get("deadlineReached") is False
                        and s.get("window") == reads[i]["window"] for p,s in pairs[i-1:i+3])
                and all(reads[j].get("confirmedHome") == home for j in (i-1, i+1, i+2))
                and reads[i+1].get("previousHome") == 0 and reads[i+2].get("previousHome") == home
                and all(s.get("focusSame") == 1 and s.get("focusReadError") == 0 for s in reads[i+1:i+3])
                and reads[i+1].get("twoMatchingHomes") is False and reads[i+2].get("twoMatchingHomes") is True)
    live_delay = bool(delay and targets and delay["nonce"] == config["nonce"] and all(
        delay[k] == targets[0][k] for k in ("pid","birth")) and delay["window"] == targets[0]["number"]
        and delay.get("originalReadTimedOut") is True and delay.get("actualFrontmostAtReturn") is True
        and type(delay.get("originalStillKey")) in (bool, int) and delay["originalStillKey"] == 1)
    reached = bool(original and receiver and restored and cleanup
                   and (mode == "normal" or (live_delay and recovery)))
    return {"status":"OBSERVED" if reached else "INCOMPLETE", "mode":mode, "launchTicket":op,
            "originalReceiverBeforeAndAfter":receiver, "originalThreeAndInventoryReturned":restored,
            "originalProcessesAndDesktopReturned":bool(cleanup), "frontmostGapReproduced":bool(gap),
            "verifiedRecovery":recovery, "fixtureDelay":delay, "gap":gap, "homeMemberships":[e for e in home_evidence if e.get("phase") == "membership"], "homeDiscovery":reads,
            "qualificationGranted":False, "R4ProductPath":"NOT_RUN"}


def replay(runtime, mode):
    def original(name):
        return json.loads((runtime/name).read_bytes())
    return evaluate_canary(runtime, mode, original("engine-result.json"), original("config.json"),
                           original("fixture-cleanup.json"), original("ci-workspace-cleanup-receipt.json"))


if __name__ == "__main__":
    import argparse
    from pathlib import Path

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runtime", type=Path)
    parser.add_argument("mode", choices=("normal","receiver-delay"))
    args = parser.parse_args()
    result = replay(args.runtime, args.mode)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result["status"] == "OBSERVED" else 1)
