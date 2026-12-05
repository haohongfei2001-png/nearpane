"""Summarize the actual three-window cohort. No new input or system read."""
from collections import Counter
import math
import statistics

from selection_timing import number


def measurement_home_layout(configuration, product):
    """Keep original identities/home/inventory; use the pre-exit measured layout."""
    if product.get("automaticLayoutReadbackRequired") is not True:
        return configuration
    try:
        baseline = product["shutdownLayoutBaseline"]
        if (product.get("fixtureLayout") != "automatic" or product.get("productScenario") not in ("mixedSelection", "full")
                or product.get("nonce") != configuration["nonce"] or configuration["mode"] != "home"
                or baseline["confirmed"] is not True or baseline["source"] != "twoCurrentPhysicalReads"):
            return None
        rows = baseline["windows"]
        originals = configuration["windows"]
        keys = lambda r: (r["pid"], r["birth"], r["number"], r["executable"])
        measured = {keys(r): r for r in rows}
        if len(rows) != len(measured) or len(rows) != len(originals) or set(measured) != {keys(r) for r in originals}:
            return None
        windows = []
        for original in originals:
            current = measured[keys(original)]
            frame = current["frame"]
            if (current["home"] != original["home"] or original["expectedSpace"] != original["home"]
                    or original["expectedOnScreen"] is not True or len(frame) != 4 or frame[2] <= 0 or frame[3] <= 0
                    or any(type(v) not in (int, float) or not math.isfinite(v) for v in frame)):
                return None
            windows.append(dict(original, frame=list(frame)))
        return dict(configuration, windows=windows)
    except (KeyError, TypeError, ValueError, IndexError):
        return None


def summarize_mixed(product, timing, baseline, cycles):
    out = {"status": "INCOMPLETE", "samples": [], "qualificationGranted": False,
           "threeOrMoreMembers": "NOT_RUN", "cycles": cycles,
           "fixtureLayout": product.get("fixtureLayout", "automatic")}
    if out["fixtureLayout"] == "naturalSize":
        out["automaticTilingValidation"] = "NOT_RUN"
    group = product.get("mixedGroupFixture") or {}
    pair = group.get("pairWindows", [])
    single = group.get("singletonWindow")
    identities = {r.get("number"): r.get("pid") for r in baseline.get("enrolledWindows", [])}
    if (type(single) is not int or not isinstance(pair, list) or len(pair) != 2
            or any(type(w) is not int or w <= 0 for w in pair + [single]) or len(set(pair + [single])) != 3
            or set(identities) != set(pair + [single]) or len(set(identities.values())) != 2
            or identities[pair[0]] == identities[pair[1]] or not baseline.get("ordinaryHome")
            or not group.get("pairGroup") or not group.get("singletonGroup") or group["pairGroup"] == group["singletonGroup"]
            or group.get("cycles") != cycles or product.get("actualR4Inputs") != 3 + 4 * cycles
            or product.get("groupMergeSplit") != "PASS" or product.get("yellowButtonRouting") != "NOT_RUN"):
        return dict(out, reason="actualPairSingletonOrSplitUnconfirmed")
    phases = ("singleton", "pair", "otherMember", "firstMember")
    expected = [f"mixedSelection/{cycle}/{phase}" for cycle in range(cycles) for phase in phases]
    events = product.get("events", [])
    presses = [e for e in events if e.get("phase") == "R4AccessibilityButton" and e.get("step", "").startswith("mixedSelection/")]
    if [p.get("step") for p in presses] != expected or len({p.get("selection") for p in presses}) != len(expected):
        return dict(out, reason="distinctMixedInputsUnconfirmed")
    samples = {s["step"]: s for s in timing.get("samples", [])}
    for i, press in enumerate(presses):
        step, phase = press["step"], phases[i % 4]
        chosen = press.get("window")
        visible = {single} if phase == "singleton" else set(pair)
        exact = phase in ("otherMember", "firstMember")
        selected_id = press.get("selectedIdentifier")
        if chosen not in visible or not isinstance(selected_id, str):
            return dict(out, reason="mixedInputControlIdentityMissing")
        group_id = group["singletonGroup" if phase == "singleton" else "pairGroup"]
        member_suffix = f":{identities[chosen]}:{chosen}"
        correct_control = ((selected_id.startswith("native-space-window:") and selected_id.endswith(member_suffix))
                           or selected_id == "current-desktop-window" + member_suffix) if exact else (
                               selected_id in ("native-held-group:" + group_id, "stage-group-select:" + group_id))
        if (not correct_control or press.get("exactMember") is not exact or press.get("newSelection") is not True
                or press.get("route") != "externalAXPress"
                or press.get("group") != group_id
                or (phase == "otherMember" and chosen == presses[i-1]["window"])
                or (phase == "firstMember" and chosen != presses[i-2]["window"])):
            return dict(out, reason="mixedInputGroupOrMemberMismatch")
        confirmed = [e for e in events if e.get("phase") == "R4SwitchConfirmed" and e.get("selection") == press["selection"]
                     and e.get("step") == step]
        polls = [e.get("observation", {}) for e in events if e.get("phase") == "R4PhysicalPoll"
                 and e.get("step") == step and e.get("selection") == press["selection"]]
        if len(confirmed) != 1 or len(confirmed[0].get("observations", [])) != 2:
            return dict(out, reason="mixedDoubleReadbackMissing")
        for witness in confirmed[0]["observations"]:
            rows = witness.get("windows", [])
            matching = [p for p in polls if p.get("verified") is True and p.get("readStart") == witness.get("readStart")
                        and p.get("readEnd") == witness.get("readEnd") and p.get("windows") == rows]
            if (len(rows) != 3 or {r.get("number") for r in rows} != set(identities) or len(matching) != 1
                    or any(r.get("pid") != identities[r["number"]] or r.get("onScreen") is not (r["number"] in visible)
                           or r.get("framePreserved") is not True or r.get("visibilityMatched") is not True
                           or r.get("home") != baseline["ordinaryHome"] or not r.get("space")
                           or (r["space"] == r["home"]) != (r["number"] in visible)
                           for r in rows)):
                return dict(out, reason="mixedPhysicalGroupMismatch")
            focus = matching[0].get("focus", {})
            if (focus.get("verified") is not True or focus.get("focusedWindow") != chosen
                    or focus.get("frontPID") != identities[chosen]):
                return dict(out, reason="mixedExactFocusMismatch")
        sample = samples.get(step, {})
        metrics = sample.get("metrics", {})
        required = ["targetGroupUsableObserved", "completePhysicalConfirmation", "transactionWorkFinished", "inputQueueWait"]
        if not exact:
            required.append("firstWindowChangeObserved")
        if (sample.get("selection") != press["selection"] or any(not number(metrics.get(k, {}).get("durationMS")) for k in required)
                or metrics.get("transactionWorkFinished", {}).get("successful") is not True):
            return dict(out, reason="mixedPhysicalOrNavigationTimingUnavailable")
        transaction = metrics["transactionWorkFinished"]
        start = sample.get("inputUptime")
        if (not number(start) or any(not number(transaction.get(k)) or transaction[k] < start
                                   for k in ("jobFinishedUptime", "retainedWorkFinishedUptime"))):
            return dict(out, reason="mixedJobEndUnavailable")
        out["samples"].append({"step": step, "kind": phase if not exact else "member", "group": press["group"],
            "selectedWindow": chosen, "visibleWindows": sorted(visible), "selection": press["selection"],
            "inputUptime": start, "metrics": metrics, "jobFinishedMS": (transaction["jobFinishedUptime"] - start) * 1000,
            "retainedWorkFinishedMS": (transaction["retainedWorkFinishedUptime"] - start) * 1000})
    out["distributionBySelection"] = {}
    for kind in ("singleton", "pair", "member"):
        selected = [s for s in out["samples"] if s["kind"] == kind]
        summary = {}
        for metric in ("feedbackPresented", "firstWindowChangeObserved", "exactFocusObserved", "targetGroupUsableObserved",
                       "completePhysicalConfirmation", "jobFinishedMS", "retainedWorkFinishedMS", "inputQueueWait"):
            observed = sorted(v for s in selected if number(v := s.get(metric, s["metrics"].get(metric, {}).get("durationMS"))))
            missing = Counter(s["metrics"].get(metric, {}).get("reason", "unavailable") for s in selected
                              if not number(s.get(metric, s["metrics"].get(metric, {}).get("durationMS"))))
            summary[metric] = {"available": len(observed), "missing": dict(missing),
                               "medianMS": statistics.median(observed) if observed else None,
                               "p95MS": observed[math.ceil(len(observed) * .95) - 1] if observed else None,
                               "maximumMS": max(observed, default=None)}
        out["distributionBySelection"][kind] = summary
    out["status"] = "OBSERVATIONS_RECORDED"
    return out
