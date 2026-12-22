#!/usr/bin/env python3
"""Keep platform, candidate engine, product UI and exact-target claims separate."""
import math
ENGINE_CHECKS = frozenset(("launchCanary", "initialVisibleBindings", "initialYellowButton", "foreignRoundTrip", "sameAppIndependent", "crossAppGroup",
                           "repeatedSwitch", "yellowButton", "focusRestore", "cleanup"))
LIFECYCLE_CHECKS = ("newWindowLifecycle", "windowCloseLifecycle", "applicationExitLifecycle", "coldHiddenPreview")
SYSTEM_CHECKS = ("yellowButtonRouting", "missionControl", "appExpose", "nativeFullScreen",
                 "nativeDesktopSwitch", "nativeDesktopReveal", "desktopGestures", "fullScreenSplitView",
                 "groupMergeSplit", "hostCrashRecovery") + LIFECYCLE_CHECKS


def full_run_passed(runtime):
    """Only unattended full runs require the crash + same-profile continuation.
    Physical gestures remain a separate observation, never inferred here.
    """
    product = runtime.get("productReceipt") or {}
    crash = product.get("hostCrashReceipt") or {}
    restart = crash.get("restartReceipt") or {}
    lifecycle = product.get("lifecycleReceipt") or {}
    return (runtime.get("R4ProductPath") == "PASS"
            and all(runtime.get(key) == "PASS" for key in SYSTEM_CHECKS if key != "desktopGestures")
            and product.get("sameProfileRestart") == "PASS"
            and crash.get("status") == "PASS" and crash.get("cleanup") is True
            and restart.get("status") == "PASS" and restart.get("cleanup") is True
            and lifecycle.get("status") == "PRODUCT_LIFECYCLE_PASS"
            and lifecycle.get("actualR4Inputs", 0) > 0 and lifecycle.get("cleanup") is True)


def attach_lifecycle(product, lifecycle, process):
    """Preserve the earlier R4/crash verdict and each independent later failure."""
    result = dict(product, lifecycleReceipt=lifecycle, lifecycleProcess=process)
    terminal = (type(process.get("exit")) is int and process["exit"] in (0, 1)
                and lifecycle.get("purpose") in ("lifecycle", "restartLifecycle") and lifecycle.get("cleanup") is True
                and lifecycle.get("foreignWindowReadback") is True and lifecycle.get("actualR4Inputs", 0) > 0)
    if lifecycle.get("purpose") == "restartLifecycle":
        selected = lifecycle.get("sameProfileSelection") or {}
        terminal = (terminal and product.get("sameProfileRestart") == "PASS" and product.get("nonce") == lifecycle.get("nonce")
                    and selected.get("status") == "PASS" and selected.get("hostPID") == lifecycle.get("hostPID")
                    and selected.get("hostBirth") == lifecycle.get("hostBirth") and selected.get("inputs", 0) > 0)
    for key in LIFECYCLE_CHECKS:
        value = lifecycle.get(key, "UNKNOWN")
        if value not in ("PASS", "FAIL", "BLOCKED", "NOT_RUN", "UNKNOWN"):
            value = "UNKNOWN"
        if value == "PASS" and (not terminal or (key == "newWindowLifecycle" and
                (lifecycle.get("lifecycleAutomaticArrival") != "PASS" or lifecycle.get("lifecycleNewCardSwitch") != "PASS"))):
            value = "UNKNOWN"
        result[key] = value
    return result


def full_singleton_series(product, config):
    """Verify the requested full R4 sequence against the original enrolled windows."""
    try:
        cycles = config["iterations"]
        if type(cycles) is not int or not 1 <= cycles <= 50:
            return False
        fixtures = config["fixtures"]
        if [len(f["windows"]) for f in fixtures] != [2, 1]:
            return False
        numbers = [w["number"] for f in fixtures for w in f["windows"]]
        if len(set(numbers)) != 3 or any(type(n) is not int or n <= 0 for n in numbers):
            return False
        expected = [(f"singletonCycle/{i}", numbers[index])
                    for i, index in enumerate([0] + [1, 2, 0] * cycles)]
        observed = [(e["step"], e["window"]) for e in product["events"]
                    if e.get("phase") == "R4SwitchConfirmed" and e["step"].startswith("singletonCycle/")]
        return type(product["actualR4Inputs"]) is int and product["actualR4Inputs"] >= len(expected) and observed == expected
    except (KeyError, TypeError, AttributeError):
        return False


def lifecycle_baseline_verified(engine, config):
    """Bind two read-only snapshots to the original three documents and exact Space inventory."""
    try:
        if (config["engineScenario"] != engine["engineScenario"] or engine["engineScenario"] != "productLifecycleBaseline"
                or engine["status"] != "FOREIGN_BASELINE_OBSERVED" or engine["nonce"] != config["nonce"]
                or engine["engineCreated"] is not False or engine["cleanup"] is not True or engine["qualificationGranted"] is not False
                or engine["foreignProcesses"] is not True or engine["R4ProductPath"] != "NOT_RUN"
                or any(type(engine[k]) is not int or engine[k] != 0 for k in ("windowWrites","setupAXWrites","fixtureFocusCommands"))):
            return False
        return original_windows_returned(engine, config, engine["baselineFinalObservations"])
    except (KeyError,TypeError,ValueError,IndexError):
        return False


def original_windows_returned(engine, config, samples):
    """Compare both home reads with the PID, birth, window, original frame and directory of each admitted fixture."""
    try:
        inventory, home = engine["originalSpaceInventory"], engine["ordinaryHome"]
        if (not isinstance(inventory,list) or home not in inventory or len(set(inventory)) != len(inventory)
                or any(type(i) is not int or i <= 0 for i in inventory)):
            return False
        owners = config["fixtures"]
        if len(owners) != 2 or [len(f["windows"]) for f in owners] != [2,1] or owners[0]["pid"] == owners[1]["pid"]:
            return False
        expected = {(f["pid"],f["birth"],f["executable"],f["directory"],idx,w["number"]) for f in owners
                    for idx,w in enumerate(f["windows"]) if w["index"] == idx}
        enrolled = engine["enrolledWindows"]
        identities = {(w["pid"],w["birth"],w["executable"],w["directory"],w["index"],w["number"]) for w in enrolled}
        if (len(enrolled) != 3 or len(expected) != 3 or identities != expected
                or any(any(type(v) is not int or v <= 0 for v in (pid,born,window)) or not exe or not folder
                       for pid,born,exe,folder,idx,window in identities)):
            return False
        frames = {(r["pid"],r["birth"],r["number"]):r["frame"] for r in enrolled}
        if (len({key[2] for key in frames}) != 3 or any(len(f)!=4 or f[2]<=0 or f[3]<=0 or
                not all(type(v) in (int,float) and math.isfinite(v) for v in f) for f in frames.values())):
            return False
        if len(samples) != 2:
            return False
        for sample in samples:
            rows = sample["windows"]
            if (sample["verified"] is not True or sample["originalInventoryRestored"] is not True or
                    sample["inventoryBefore"] != inventory or sample["inventoryAfter"] != inventory or
                    len(rows) != 3 or {(r["pid"],r["birth"],r["number"]) for r in rows} != frames.keys()):
                return False
            for r in rows:
                expected_frame = frames[(r["pid"],r["birth"],r["number"])]
                if (any(r[k] is not True for k in ("verified","identityMatches","foreignProcess","geometryPreserved","spaceContainsWindow"))
                        or r["windowSpaceCount"] != 1 or r["onScreen"] != 1 or r["expectedOnScreen"] is not True
                        or r["expectedSpace"] != home or r["windowSpace"] != home or r["expectedFrame"] != expected_frame
                        or len(r["observedFrame"]) != 4 or any(not math.isfinite(value) or abs(value-original)>1
                                for value,original in zip(r["observedFrame"],expected_frame))):
                    return False
        return True
    except (KeyError,TypeError,ValueError,IndexError):
        return False


def original_menu_tracked(tile, source):
    """The helper opened the two verified original ancestors before it pressed Left."""
    try:
        trace = tile["menuTracking"]
        actions = trace["actions"]
        before, opened = trace["before"], trace["confirmedOpen"]
        if ((tile["menuOwnerPID"], tile["menuOwnerBirth"], tile["menuSource"]) !=
                (source["pid"], source["birth"], source["number"])
                or trace["observer"]["started"] is not True or trace["observer"]["overflow"] is not False
                or [row["level"] for row in actions] != [0, 1, 2]
                or [row["level"] for row in before] != [0, 1] or [row["level"] for row in opened] != [0, 1]
                or any(row["action"] != "AXPress" or row["error"] != 0 for row in actions)
                or any(row["presentation"] != "closed" for row in before)
                or any(row["presentation"] != "open" or row["exactChildHit"] is not True for row in opened)):
            return False
        times = [before[0]["uptime"], actions[0]["began"], actions[0]["ended"], opened[0]["uptime"],
                 before[1]["uptime"], actions[1]["began"], actions[1]["ended"], opened[1]["uptime"],
                 actions[2]["began"], actions[2]["ended"]]
        return (all(type(t) in (int, float) and math.isfinite(t) and t > 0 for t in times)
                and times == sorted(times) and times[-2:] == [tile["leftPressBegan"], tile["leftPressEnded"]])
    except (KeyError, TypeError, IndexError):
        return False


def independent_picker_cancelled(split, source, sibling, fixture_nonce, home):
    # The unchanged product scenario expects a pair and deliberately reports
    # BLOCKED for this input. Its original cancellation and physical return
    # receipts, not that expected refusal, establish the separate cancel result.
    pair, cancel = split["pair"], split["pickerCancellation"]
    native = split["nativeFullScreenSpace"]
    original = split["tile"]["originalTile"]
    if (split["status"] != "BLOCKED" or split["exitRoute"] != "originalChooser"
            or split["sameNativeSpaceAndSplitGeometry"] is not False or split["splitObservations"] != []
            or split["exitRequests"] != [] or split["residualRequired"] is not False
            or type(native) is not int or native <= 0 or native == home
            or original["nonce"].lower() != fixture_nonce.lower() or original["home"] != home
            or original["fixturePID"] != source["pid"] or original["fixtureBirth"] != source["birth"]
            or original["numbers"] != [source["number"], sibling["number"]]
            or any(r["cancelFixtureNonce"].lower() != fixture_nonce.lower() or r["nativeSpace"] != native
                   or r["source"] != source["number"] for r in (pair, cancel))
            or pair["operation"] != "pair" or pair["status"] != "BLOCKED" or pair["issued"] is not False
            or pair["reason"] != "independentFixtureRequestedCancel"
            or cancel["operation"] != "cancelPicker" or cancel["status"] != "ISSUED" or cancel["issued"] is not True
            or cancel.get("axError", 0) != 0 or split["sourceAfterPickerCancel"]["returned"] is not True
            or len(split["sourceAfterPickerCancel"]["readbacks"]) != 2):
        return False
    if cancel.get("input") == "escapeToVerifiedOriginalPicker":
        return bool(cancel["pickerEvidence"] and cancel["recheckEvidence"])
    if cancel.get("route") not in ("originalNativeDividerAXCancel", "escapeToOriginalNativeDividerPicker"):
        return False
    first, second = cancel["dividerReads"]
    return (0 < first["sampleUptime"] < second["sampleUptime"]
            and all(r["divider"] == cancel["divider"] and r["pid"] == source["pid"] and r["birth"] == source["birth"]
                    and r["source"] == source["number"] and r["sibling"] == sibling["number"]
                    and r["nonce"].lower() == fixture_nonce.lower() for r in (first, second)))


def split_inventory_samples(receipt, nonce):
    """Retain both complete typed selector-15 observations without hiding changes."""
    if (not isinstance(receipt, dict) or receipt.get("status") != "OBSERVED"
            or receipt.get("nonce") != nonce or not nonce or receipt.get("selector") != 15
            or not isinstance(receipt.get("process"), dict) or receipt["process"].get("status") != "PASS"
            or receipt["process"].get("exit") != 0
            or any(not isinstance(receipt.get(k), str) or not receipt[k] for k in ("runID", "attempt", "boot"))):
        return None
    try:
        first, second = receipt["samples"]
        observations = []
        previous = 0
        for row in (first, second):
            started, ended = row["started"], row["ended"]
            if (not all(type(t) in (int, float) and math.isfinite(t) for t in (started, ended))
                    or not previous < started <= ended):
                return None
            previous = ended
            ids, kinds = row["numbers"], row["types"]
            if (not isinstance(ids, list) or not isinstance(kinds, list) or len(ids) != len(kinds)
                    or not 0 < len(ids) <= 2048 or not all(type(i) is int and i > 0 for i in ids)
                    or not all(type(k) is int and k >= 0 for k in kinds)):
                return None
            # Keep duplicate counts, including native fullscreen IDs. Order in
            # this global list is not the order of desktops on a display.
            records = sorted(zip(ids, kinds))
            if (len(set(ids)) != len(set(records)) or type(row["current"]) is not int
                    or (row["current"], 0) not in records or not isinstance(row["display"], str) or not row["display"]):
                return None
            observations.append((row["display"], row["current"], records))
        return observations
    except (KeyError, TypeError, ValueError):
        return None


def split_inventory_records(receipt, nonce):
    observations = split_inventory_samples(receipt, nonce)
    return observations[0] if observations is not None and observations[0] == observations[1] else None


def split_inventory_status(before, after, nonce, desktop):
    first = split_inventory_records(before, nonce)
    last = split_inventory_records(after, nonce)
    if (first is None or last is None or first[:2] != last[:2]
            or any(before[k] != after[k] for k in ("runID", "attempt", "boot"))
            or before["samples"][-1]["ended"] >= after["samples"][0]["started"]
            or not isinstance(desktop, dict) or desktop.get("status") != "READY" or desktop.get("cleanup") is not True
            or desktop.get("originalCurrent") != first[1] or desktop.get("current") != last[1]):
        return "UNKNOWN"
    return "PASS" if first[2] == last[2] else "FAIL"


def split_navigation_status(before, after, nonce, desktop):
    """The user's ordered managed desktops must return; raw private IDs remain diagnostics."""
    first = split_inventory_samples(before, nonce)
    last = split_inventory_samples(after, nonce)
    if (first is None or last is None or any(before[k] != after[k] for k in ("runID", "attempt", "boot"))
            or before["samples"][-1]["ended"] >= after["samples"][0]["started"]
            or not isinstance(desktop, dict) or desktop.get("status") != "READY" or desktop.get("cleanup") is not True):
        return "UNKNOWN"
    pairs = []
    for receipt, raw in ((before, first), (after, last)):
        observations = []
        for row, (display, current, inventory) in zip(receipt["samples"], raw):
            managed = row.get("managedDesktops")
            if not isinstance(managed, list) or not managed:
                return "UNKNOWN"
            records = []
            for item in managed:
                if (not isinstance(item, dict) or type(item.get("id")) is not int or item["id"] <= 0
                        or type(item.get("type")) is not int or item["type"] < 0
                        or not isinstance(item.get("uuid"), str) or (item["id"], item["type"]) not in inventory):
                    return "UNKNOWN"
                records.append((item["id"], item["type"], item["uuid"]))
            if len({r[0] for r in records}) != len(records) or sum(r[0] == current and r[1] == 0 for r in records) != 1:
                return "UNKNOWN"
            observations.append((display, current, records))
        if observations[0] != observations[1]:
            return "UNKNOWN"
        pairs.append(observations[0])
    if desktop.get("originalCurrent") != pairs[0][1] or desktop.get("current") != pairs[1][1]:
        return "UNKNOWN"
    return "PASS" if pairs[0] == pairs[1] else "FAIL"


def original_selection_readbacks(reads, enrolled, held, home, pressed, confirmed):
    """Validate the Host's two physical samples, whose verdict lives in their fields."""
    try:
        if len(reads) != 2 or len(enrolled) != 3 or len(held) != 2:
            return False
        source = enrolled[0]
        expected = {(source["pid"], source["number"]): (home, True)}
        for window, lease in zip(enrolled[1:], held):
            if ((lease["pid"], lease["birth"], lease["window"]) != (window["pid"], window["birth"], window["number"])
                    or type(lease["space"]) is not int or lease["space"] <= 0 or lease["space"] == home):
                return False
            expected[(window["pid"], window["number"])] = (lease["space"], False)
        if len(expected) != 3:
            return False
        times = [pressed]
        for sample in reads:
            times.extend(sample[key] for key in ("readStart", "readEnd", "received", "uptime"))
            focus, windows = sample["focus"], sample["windows"]
            if (sample.get("verified", True) is not True or len(windows) != 3
                    or {(row["pid"], row["number"]) for row in windows} != expected.keys()
                    or any(focus[key] is not True for key in ("required", "verified", "frontUnchanged", "focusedElementTypeConfirmed"))
                    or any(focus[key] != source["pid"] for key in ("expectedPID", "frontPIDBefore", "frontPID"))
                    or any(focus[key] != source["number"] for key in ("expectedWindow", "focusedWindow"))
                    or any(type(focus[key]) is not int or focus[key] != 0 for key in
                           ("rootTimeoutSetError", "focusedWindowRead", "focusedTimeoutSetError"))):
                return False
            for row in windows:
                space, visible = expected[(row["pid"], row["number"])]
                if ("failure" in row or type(row["space"]) is not int or row["space"] != space or row["home"] != home
                        or row["onScreen"] is not visible or row["homeRequired"] is not visible
                        or any(row[key] is not True for key in ("visibilityMatched", "framePreserved", "frameRequired"))):
                    return False
        times.append(confirmed)
        return all(type(t) in (int, float) and math.isfinite(t) and t > 0 for t in times) and times == sorted(times)
    except (AttributeError, KeyError, TypeError, ValueError, IndexError):
        return False


def host_split_observed(engine, config, product, fixture_cleanup, desktop, inventory_before=None, inventory_after=None):
    """The original product selection, native pair, and independent return must all belong to this run."""
    try:
        cancelling = "nativeSplitCancelFixture" in config
        if cancelling and (config["nativeSplitCancelFixture"] != engine["nonce"]
                or product["statusBeforeCleanup"] != "FAIL" or product["reasonBeforeCleanup"] != "independentFixtureRequestedCancel"
                or product["reason"] != "independentFixtureRequestedCancel"):
            return False
        if (split_navigation_status(inventory_before, inventory_after, config["nonce"], desktop) != "PASS"
                or not lifecycle_baseline_verified(engine, config)
                or product["status"] != ("FAIL" if cancelling else "NATIVE_SPLIT_HOST_RETURNED")
                or product["productScenario"] != "nativeSplitHost" or product["purpose"] != "product"
                or product["nonce"] != engine["nonce"] or product["hostExit"] != (1 if cancelling else 0)
                or product["qualificationGranted"] is not False or product["cleanup"] is not True
                or product["foreignWindowReadback"] is not True or product["fullScreenSplitView"] != ("BLOCKED" if cancelling else "PASS")
                or product["actualR4Inputs"] != 1 or product["independentWorkersAndHomeReturned"] is not True
                or product["shutdownReturnReadback"]["confirmed"] is not True
                or len(product["shutdownReturnReadback"]["observations"]) != 2
                or len(fixture_cleanup) != 2 or any(r.get("command") != "ownedWindowQuit" or r.get("exit") != 0 for r in fixture_cleanup)
                or desktop["status"] != "READY" or desktop["cleanup"] is not True or desktop["current"] != desktop["originalCurrent"]):
            return False
        source, sibling, peer = engine["enrolledWindows"]
        events = product["events"]
        press, = [e for e in events if e.get("phase") == "R4AccessibilityButton"]
        confirmed, = [e for e in events if e.get("phase") == "R4SwitchConfirmed"]
        settled, = [e for e in events if e.get("phase") == "R4SelectionSettled"]
        split, = [e for e in events if e.get("phase") == "fullScreenSplitView"]
        if (press["route"] != "externalAXPress" or press["newSelection"] is not True
                or any(e["step"] != "beforeNativeSplitView" or e["window"] != source["number"] or e["selection"] != press["selection"]
                       for e in (press, confirmed, settled)) or settled["exactMember"] is not True
                or len(confirmed["observations"]) != 2):
            return False
        held = split["heldBeforeMenu"]
        if len(held) != 2 or any((row["pid"], row["birth"], row["window"]) != (w["pid"], w["birth"], w["number"])
                or row["home"] != engine["ordinaryHome"] or row["space"] <= 0 or row["space"] == row["home"]
                for row, w in zip(held, (sibling, peer))):
            return False
        if not original_selection_readbacks(confirmed["observations"], engine["enrolledWindows"], held,
                                           engine["ordinaryHome"], press["inputUptime"], confirmed["uptime"]):
            return False
        pair, tile = split["pair"], split["tile"]
        samples = split["splitObservations"]
        if config.get("trackOriginalSplitMenus") and not original_menu_tracked(tile, source):
            return False
        if (tile["issued"] is not True or tile["axError"] != 0 or split["inactiveWindowsHandedBack"] is not True
                or len(split["sourceReturnBeforeOwnerFocus"]) != 2 or len(split["returnObservations"]) != 2):
            return False
        if cancelling:
            return independent_picker_cancelled(split, source, sibling, config["nativeSplitCancelFixture"], engine["ordinaryHome"])
        return (split["status"] == "PASS"
                and pair["issued"] is True and pair.get("axError", 0) == 0 and pair["originalDividerConfirmed"] is True
                and split["sameNativeSpaceAndSplitGeometry"] is True
                and len(samples) == 2 and all(s["space"] == split["nativeFullScreenSpace"] and
                    s["windows"] == [source["number"], sibling["number"]] for s in samples))
    except (AttributeError, KeyError, TypeError, ValueError, IndexError):
        return False


def legacy_yellow_refusal_verified(engine):
    """A worker-only owner hide is unavailable to the legacy in-process driver.

    This validates rejection and actual return, not successful yellow adoption.
    The original worker/Host lifecycle keeps its separate positive requirement.
    """
    try:
        proof = engine["legacyOwnerVisibilityRefusal"]
        checks = engine["checks"]
        original = proof["target"]
        windows = engine["enrolledWindows"]
        same = [w for w in windows if all(w[k] == original[k] for k in ("pid", "birth", "number"))]
        peer = [w for w in windows if w["number"] == proof["heldPeer"]["number"]
                and w["number"] != original["number"] and w["pid"] == original["pid"] and w["birth"] == original["birth"]]
        request = proof["request"]
        return (proof["driver"] == "inProcessCandidateABI" and proof["status"] == "REFUSED_AND_RETURNED"
                and proof["ownerVisibilityJournalAvailable"] is False and proof["positiveYellowVerified"] is False
                and len(windows) == 3 and len(same) == len(peer) == 1 and proof["home"] == engine["ordinaryHome"] > 0
                and proof["heldPeer"]["parking"] > 0 and proof["heldPeer"]["parking"] != proof["home"]
                and checks["yellowButton"] == {"status": "BLOCKED", "reason": "requiresOriginalWorkerOwnerVisibilityJournal"}
                and checks["yellowButtonGuardedRefusal"]["status"] == "PASS"
                and all(proof[k] is True for k in ("originalMinimized", "inputUnchanged", "refusedOnOriginalHome",
                    "targetReturnedWithTwoPhysicalReads", "bystandersPreserved", "applicationStayedVisible"))
                and request["operation"] == 14 and request["status"] == 2 and request["detail"] == 218
                and request["nativeSpace"] == 0 and request["owned"] == proof["ownedBefore"] == 2)
    except (KeyError, TypeError, ValueError):
        return False


def evaluate(engine, product=None, platform_diagnostic=None):
    checks = engine.get("checks", {})
    refusal = legacy_yellow_refusal_verified(engine)
    declared_refusal = "legacyOwnerVisibilityRefusal" in engine or "yellowButtonGuardedRefusal" in checks
    yellow_complete = refusal if declared_refusal else checks.get("yellowButton", {}).get("status") == "PASS"
    foreign_pass = (engine.get("status") == "FOREIGN_ENGINE_PASS" and engine.get("cleanup") is True
                    and engine.get("foreignProcesses") is True and engine.get("windowWrites", 0) > 0
                    and all(yellow_complete if name == "yellowButton" else checks.get(name, {}).get("status") == "PASS"
                            for name in ENGINE_CHECKS))
    target = engine.get("targetEnvironment", {})
    exact = target.get("kernelBuild") == "26A428" and target.get("sipEnabled") is True and target.get("exactTarget") is True
    product = product or {}
    product_pass = (product.get("status") == "PRODUCT_R4_PASS" and product.get("cleanup") is True
                    and product.get("actualR4Inputs", 0) > 0 and product.get("foreignWindowReadback") is True)
    platform_diagnostic = platform_diagnostic or {}
    platform_pass = (platform_diagnostic.get("status") == "PLATFORM_FOREIGN_PASS"
                     and platform_diagnostic.get("scope") == "platform-only-mechanism"
                     and platform_diagnostic.get("cleanup") is True
                     and platform_diagnostic.get("foreignProcesses") is True
                     and platform_diagnostic.get("completedForeignCycles") == 2
                     and platform_diagnostic.get("windowWrites", 0) >= 4
                     and platform_diagnostic.get("createdSpace", 0) > 0
                     and platform_diagnostic.get("numericHome", 0) > 0
                     and platform_diagnostic.get("qualificationGranted") is False
                     and platform_diagnostic.get("engineStateMachine") == "NOT_RUN"
                     and platform_diagnostic.get("R4ProductPath") == "NOT_RUN")
    return {
        "schema": 1,
        "platformForeignMechanism": "PASS" if platform_pass else (
            "UNKNOWN" if platform_diagnostic.get("status") == "PLATFORM_FOREIGN_PASS"
            else platform_diagnostic.get("status", "NOT_RUN")),
        "engine": "PASS" if foreign_pass else ("UNKNOWN" if engine.get("status") == "FOREIGN_ENGINE_PASS" else engine.get("status", "NOT_RUN")),
        "engineYellowButton": checks.get("yellowButton", {}).get("status", "NOT_RUN"),
        "engineYellowGuardedRefusal": "PASS" if refusal else "NOT_PROVEN",
        "exactTargetEngine": "PASS" if foreign_pass and exact else "NOT_PROVEN",
        "R4ProductPath": "PASS" if product_pass else ("UNKNOWN" if product.get("status") == "PRODUCT_R4_PASS" else product.get("status", "NOT_RUN")),
        "sameProfileRestart": product.get("sameProfileRestart", "NOT_RUN"),
        **{key: product.get(key, "NOT_RUN") for key in SYSTEM_CHECKS},
        "overall": "PASS" if foreign_pass and exact and product_pass and all(
            product.get(k) == "PASS" for k in SYSTEM_CHECKS) else "INCOMPLETE",
        "qualificationGranted": False,
    }
