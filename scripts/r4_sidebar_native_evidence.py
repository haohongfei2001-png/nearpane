"""Replay the original signed Host, worker and WindowManager observations across an off/on/off cycle."""
from pathlib import Path
import re

from r4_sidebar_evidence import bound_sample, cards, dimensions, indexed, member_identity, require, uuid
from r4_lifecycle_gate import check_readback, verify_worker_archive


def native_state(row, mode, windows, panel=None):
    require(row["stageManagerEnabled"] is mode and row["retainedPanelAX"] is True and len(row["regions"]) == 1, "native setting or Spaces panel unavailable")
    actual, = row["regions"]
    require(type(actual) is int and actual > 0 and actual in {p["window"] for p in row["panels"]}
            and (panel is None or panel == actual), "the original visible Spaces panel changed")
    require({member_identity(m) for m in row["members"]} == set(windows) and len(row["members"]) == 3,
            "retained three-window enrollment changed")
    if mode:
        require(row["nativeNotices"] == [actual] and row["cards"] == [], "actual system-ownership notice or sidebar exclusion missing")
        strip = row["nativeThumbnail"]
        require(isinstance(strip, dict) and strip["managerExecutable"] ==
                "/System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager"
                and strip["managerPID"] > 1 and strip["managerBirth"] > 0
                and re.fullmatch(r"[0-9a-f]{40}", strip["managerCDHash"]) and strip["twin"] > 0
                and strip["role"] == "AXButton" and strip["strip"] == "sm.strip" and strip["cgAndAXHit"] is True
                and row["start"] <= strip["uptime"] <= row["end"], "native WindowManager AX and CG hit unavailable")
        x, y = dimensions(strip["point"], 2)
        left, top, width, height = dimensions(strip["buttonFrame"], 4)
        ids = strip["members"]
        require(width > 0 and height > 0 and left <= x < left + width and top <= y < top + height
                and ids and len(ids) == len(set(ids)) and set(ids) <= {k[2] for k in windows},
                "native strip did not hit a complete enrolled group at the measured point")
    else:
        live = cards(row, "current-desktop-window:")
        require(not row["nativeNotices"] and row["nativeThumbnail"] is None and set(live) == {f"{p}:{n}" for p,_,n in windows}
                and all(c["panel"] == actual for c in live.values()) and all(m["atHome"] is True and m["visible"] is True
                and m["minimized"] is False and m["frameMatches"] is True for m in row["members"]),
                "all three original visible cards and documents must be present in ordinary mode")
    return actual


def selected_group(row, ledger, owner, window_set, home):
    members = row["members"]
    require(row["status"] == "SAMPLE" and row["origin"] == "sidebar" and row["onlyEnrolledOrdinaryVisible"] is True
            and row["focusStable"] is True and row["desktop"]["current"] == home and row["metrics"]["eligible"] is True
            and row["metrics"]["stageManager"] is False and row["metrics"]["overview"] == 0 and
            len(members) == 3 and {member_identity(m) for m in members} == window_set, "original physical selection unconfirmed")
    held = {member_identity(m) for m in members if not m["atHome"]}
    focused = [m for m in members if m["focused"] is True]
    require(len(held) == 2 and len(focused) == 1 and focused[0]["atHome"] is True and all(
            m["minimized"] is False and m["frameMatches"] is True and m["visible"] is m["atHome"]
            and m["atHome"] is (m["space"] == home) for m in members), "real selected focus and two held originals required")
    require(ledger["owner"] == owner and owner["backend"] == "spaces" and ledger["version"] == 1
            and not ledger.get("pending") and not ledger.get("releases") and len(ledger["owned"]) == 2 and
            {member_identity(w["hidden"]["window"]) for w in ledger["owned"] if w["owner"] == owner} == held,
            "original active worker did not own the selected cohort")


def selection_input(hid, selected, *, controlled=None):
    before, after = hid["before"], hid["after"]
    require(len(before)==len(after)==5 and all(type(n) is int and n>=0 for n in before+after),
            "missing original hardware counts")
    if controlled is None:
        require(hid.get("source","physicalLeftButton")=="physicalLeftButton" and after==[before[0]+1,*before[1:]],
                "one physical left-button press required")
        return
    intent, action, opening, worker, nonce, challenge = controlled
    require(hid.get("source")=="controlledAXPress" and before==after==action["beforeHID"] and
            action["event"]=="ownershipCardAXPress" and action["source"]=="controlledAXPress" and
            action["issued"] is True and type(action["ax"]) is int and action["ax"]==0 and action["centerAXHit"] is True,
            "controlled original AXPress or quiet HID counters unavailable")
    require(all(intent[key]==action[key]==worker[key] for key in ("hostPID","hostBirth","hostCDHash","hostExecutable"))
            and uuid(intent["nonce"])==uuid(action["nonce"])==nonce and uuid(intent["challenge"])==uuid(action["challenge"])==challenge
            and re.fullmatch("[0-9a-f]{64}",intent["driverSHA256"]) and
            opening["end"] <= action["start"] <= action["actionUptime"] <= action["end"] <= selected["start"],
            "controlled action changed signed Host, challenge, or observation order")
    identifier = action["identifier"]
    rows = [r for r in opening["cards"] if r["identifier"]==identifier]
    focused = [f"current-desktop-window:{m['pid']}:{m['number']}" for m in selected["members"] if m["focused"]]
    require(focused==[identifier] and len(rows)==1 and intent["identifier"]==identifier and
            rows[0]["panel"]==intent["panel"]==action["panel"]>0 and rows[0]["frame"]==intent["frame"]==action["frame"],
            "the activated window did not belong to the same original card")
    x,y,w,h=dimensions(action["frame"],4)
    require(w>0 and h>0 and action["center"]==[x+w/2,y+h/2], "different original card hit")


def returned_windows(opening, closing, baseline, nonce, worker):
    topology = baseline.get("originalManagedDesktopTopology")
    require(baseline.get("nonce") == nonce and baseline.get("status") == "FOREIGN_BASELINE_OBSERVED"
            and baseline.get("engineCreated") is False and baseline.get("cleanup") is True
            and isinstance(topology, list) and topology, "original native ownership baseline unavailable")
    expected = {member_identity(row): (tuple(row["frame"]), baseline["ordinaryHome"], True)
                for row in baseline["enrolledWindows"]}
    require(len(expected) == len(baseline["enrolledWindows"]) == 3, "original baseline enrollment changed")
    _, first = check_readback(opening, nonce, worker, "home", managed_topology=topology)
    _, last = check_readback(closing, nonce, worker, "home", managed_topology=topology)
    require(first == last == expected, "original windows or managed desktops did not return")
    return first


def verify_native_ownership(packet, root, paths, package, verify_installed_worker):
    worker, nonce = packet["worker"], uuid(packet["nonce"])
    read = lambda name: indexed(root, paths, packet[name])
    off, on, again = [bound_sample(read(key), worker, nonce) for key in ("off", "on", "offAgain")]
    original = {member_identity(r) for r in off["members"]}
    require(worker["workerExecutable"].startswith("/private/tmp/nearpane-r4-product."+nonce+"/profile/Nearpane/"),
            "the external interactive measurement requires its original signed cohort")
    cfg, ready, released, product = [read(k) for k in ("config", "ready", "released", "product")]
    challenge = Path(packet["config"]).parent.name.removeprefix("host.")
    folder = Path(packet["config"]).parent
    require(Path(packet["config"]).name == "config.json" and folder.name == "host."+uuid(challenge) and
            Path(packet["ready"]) == folder/"physical-gesture-session.json" and Path(packet["released"]) == folder/"physical-gesture-released.json"
            and Path(packet["product"]) == folder/"product-result.json", "observation directories differ from the original Host")
    grant = indexed(root, paths, str(folder/"r4-cohort-request.json"))
    require(uuid(grant["nonce"]) == nonce and uuid(grant["challenge"]) == challenge and
            (grant["hostPID"], grant["hostBirth"]) == (worker["hostPID"],worker["hostBirth"]), "different signed original enrollment")
    require(cfg["productScenario"] == "physicalGestures" and cfg["purpose"] == "product" and uuid(cfg["nonce"]) == nonce
            and all(uuid(r["nonce"]) == nonce and uuid(r["challenge"]) == challenge and
                    (r["hostPID"], r["hostBirth"]) == (worker["hostPID"], worker["hostBirth"]) for r in (ready, released))
            and ready["status"] == "READY" and ready["programmaticR4Inputs"] == 0 and
            ready["home"] == off["home"] and len(ready["windows"]) == 3 and set(ready["windows"]) == {k[2] for k in original}
            and released["status"] == "RETURNED" and released["stageReleased"] is True and released["holdsDispatch"] is False
            and uuid(product["nonce"]) == nonce and product["productScenario"] == cfg["productScenario"] and product["cleanup"] is True
            and (product["hostPID"], product["hostBirth"]) == (worker["hostPID"], worker["hostBirth"]),
            "original frozen Host session, release or cleanup unavailable")
    opening, closing = read("homeBefore"), read("homeAfter")
    baseline = indexed(root, paths, str(folder/"before-delivery/engine-result.json"))
    opening_windows = returned_windows(opening, closing, baseline, nonce, worker)
    require(original == set(opening_windows) and baseline["ordinaryHome"] == ready["home"] == grant["home"],
            "original windows or desktop enrollment changed")
    record = verify_worker_archive(worker, paths, root, package, verify_installed_worker,
                                   nonce=nonce, phase="product", windows=opening_windows)
    selected, ledger, hid = read("selected"), read("activeWAL"), read("selectionHID")
    selected_group(selected, ledger, record["owner"], original, off["home"])
    controlled = None
    if hid.get("source") == "controlledAXPress":
        for key,file in (("cardIntent","native-card-intent.json"),("cardAction","native-card-action.json"),("cardOpening","native-card-opening.json")):
            require(Path(packet[key])==folder/file, "card action belongs to a different phase")
        require(Path(packet["modeHID"])==folder/"native-mode-hid.json","different system-mode hardware observation")
        modes=read("modeHID")
        for key,row,next_start in (("off",off,on["start"]),("on",on,again["start"]),("offAgain",again,closing["observations"][0]["uptime"])):
            sample=modes[key]
            require(sample["sample"]==Path(packet[key]).name and sample["hid"]==hid["before"] and
                    row["end"]<=sample["uptime"]<=next_start,"hardware takeover or unrelated system-mode observation")
        card_opening = bound_sample(read("cardOpening"),worker,nonce)
        controlled = read("cardIntent"),read("cardAction"),card_opening,worker,nonce,uuid(challenge)
    else:
        require(not {"cardIntent","cardAction","cardOpening","modeHID"}.intersection(packet),"mixed physical and controlled card evidence")
    selection_input(hid,selected,controlled=controlled)
    require(selected["end"] < opening["observations"][0]["uptime"] and opening["observations"][1]["uptime"] < off["start"]
            and off["end"] < on["start"] and on["end"] < again["start"] and again["end"] < closing["observations"][0]["uptime"]
            and off["home"] == on["home"] == again["home"] and off["display"] == on["display"] == again["display"],
            "original desktop or observation order changed")
    custody = read("custody")
    plan = indexed(root,paths,str(folder.parent/"operator-opening.json"))
    observer = indexed(root,paths,str(folder/"native-observer-identity.json"))
    require(uuid(plan["subject"]["boot"]) == uuid(observer["boot"]) == uuid(record["bootID"])
            and all(re.fullmatch(r"[0-9a-f]{64}", row["observerSHA256"]) for row in (plan["subject"],observer))
            and cfg["nonce"] == custody["nonce"] == nonce and custody["sourceRevision"] == package["sourceRevision"]
            and custody["hostCDHash"] == worker["hostCDHash"] and custody["hostExit"] == 0 and custody["physicalReturn"] is True
            and len(custody["fixtureExit"]) == 2 and {f["role"] for f in custody["fixtureExit"]} == {"A","B"} and
            all(f["exit"] == 0 and f["command"] == "ownedWindowQuit" for f in custody["fixtureExit"]),
            "missing original observer boot, fixture ownership or normal return")
    pair = {str(r["id"]) for r in plan["cohort"]["pair"]}
    returns = custody["returnedDesktops"]
    require(len(pair) == len(returns) == 2 and returns[1]["uptime"] > returns[0]["uptime"] > closing["observations"][1]["uptime"]
            and all(r["status"] == "OBSERVED" and r["desktop"] == plan["opening"] and r["stageManagerPreference"] == 0
                    and set(r["occupancy"]) == pair and all(c["empty"] is True and c["ordinaryCount"] == c["unresolved"] == 0
                    and c["otherVerifiedSystem"] is True for c in r["occupancy"].values()) for r in returns),
            "original off setting and both empty operator desks did not return")
    panel = native_state(off, False, original)
    native_state(on, True, original, panel)
    native_state(again, False, original, panel)
