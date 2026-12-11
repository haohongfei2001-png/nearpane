"""Separate latency observations for selection, presentation, physical state and navigation; never a qualification or an extra system read.

Physical timestamps bound observations, not first presented frames. A navigation
job ending is separate from physical usability and from the next input's queue.
Old receipts remain usable by the legacy comparator, but cannot supply this schema.
"""
from feedback_capture import feedback

import json
import math
from pathlib import Path

SCHEMA = 1
METRICS = ("feedbackPresented", "firstWindowChangeObserved", "exactFocusObserved", "targetGroupUsableObserved",
           "completePhysicalConfirmation", "transactionTaskFinished", "retainedActivityFinished",
           "transactionWorkFinished", "inputQueueWait")
NAVIGATION_PHASES = {"navigation-selection-accepted", "navigation-dequeue", "navigation-job-finished",
                     "navigation-user-activity-end"}


def number(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def unavailable(reason):
    return {"status": "UNAVAILABLE", "durationMS": None, "reason": reason}


def measured(start, end, **evidence):
    if not number(start) or not number(end) or end < start:
        return unavailable("invalidOrUnorderedTimestamps")
    return {"status": "OBSERVED", "durationMS": (end - start) * 1000,
            "startUptime": start, "endUptime": end, **evidence}


def read_navigation_trace(path):
    """Keep only the already emitted, correlated lifecycle rows."""
    try:
        with Path(path).open() as stream:
            for line in stream:
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                if isinstance(row, dict) and row.get("phase") in NAVIGATION_PHASES:
                    yield row
    except OSError:
        return


def window_states(rows):
    """A failed/partial identity row cannot invent a visibility or membership change."""
    result = {}
    if not isinstance(rows, list):
        return result
    for row in rows:
        if (not isinstance(row, dict) or row.get("failure") is not None
                or any(type(row.get(key)) is not int or row[key] <= 0 for key in ("pid", "number", "space"))
                or type(row.get("onScreen")) is not bool):
            continue
        key = (row["pid"], row["number"])
        if key in result:
            return {}
        result[key] = (row["space"], row["onScreen"])
    return result


def valid_poll(row, input_uptime):
    return (isinstance(row, dict) and all(number(row.get(key)) for key in ("readStart", "readEnd", "received"))
            and input_uptime <= row["readStart"] <= row["readEnd"] <= row["received"])


def one(rows, phase):
    matches = [row for row in rows if row.get("phase") == phase]
    return matches[0] if len(matches) == 1 else None


def summarize(product, navigation_rows, frame_evidence=None):
    report = {"schema": SCHEMA, "qualificationGranted": False, "sourceProductStatus": product.get("status"),
              "fixtureLayout": product.get("fixtureLayout", "automatic"),
              "samples": [], "limits": [
                  "Actual sidebar presentation and first displayed pixels need native visual measurement; accepted-model time is only a lower bound.",
                  "Physical polls reuse existing reads after AX action acknowledgement; observation end is an upper bound, not the mutation instant.",
                  "First window change compares membership/visibility with a preceding verified read; focus-only changes have no such sample.",
                  "Focus and usability use the poll event recorded after foreground validation on the UI actor, not the earlier background-read end; confirmation still requires two reads.",
                  "The navigation task and its retained activity each report their own end. The combined completion is the later of those events.",
                  "Queue wait is this input's admission-to-dequeue interval, including scheduling; successive inputs expose blocking by preceding work.",
                  "Missing evidence remains null. This schema requires a new common-instrumentation baseline; old pressToDoubleReadMS retains its original meaning."]}
    if product.get("selectionTimingSchema") != SCHEMA:
        return dict(report, status="UNAVAILABLE", reason="selectionTimingSchemaUnsupported")
    events = [row for row in product.get("events", []) if isinstance(row, dict)]
    # The isolated acceptance may retain these same four native lifecycle
    # events in memory while production tracing stays off. Prefer one source;
    # diagnostic stderr can contain the very same events and must not duplicate them.
    retained = product.get("selectionNavigation")
    if product.get("selectionNavigationSource") == "existingLifecycleEventsInMemory" and isinstance(retained, list):
        navigation = [] if product.get("selectionNavigationOverflow") is True else [r for r in retained if isinstance(r, dict)]
    else:
        navigation = [row for row in navigation_rows if isinstance(row, dict)]
    presses = [row for row in events if row.get("phase") == "R4AccessibilityButton"]
    baselines = [(row.get("uptime"), window_states(row.get("windows")))
                 for row in events if row.get("phase") == "R4PhysicalBaseline"]
    for row in events:
        if row.get("phase") != "R4PhysicalPoll":
            continue
        observation = row.get("observation", {})
        if isinstance(observation, dict) and observation.get("verified") is True:
            baselines.append((observation.get("readEnd"), window_states(observation.get("windows"))))
    for press in presses:
        step, token, start = press.get("step"), press.get("selection"), press.get("inputUptime")
        metrics = {key: unavailable("correlationUnavailable") for key in METRICS}
        metrics["feedbackPresented"] = unavailable("noCompositorOrPresentedFrameObservation")
        sample = {"step": step, "selection": token, "inputUptime": start, "metrics": metrics,
                  "acceptedModel": unavailable("correlationUnavailable")}
        report["samples"].append(sample)
        if (not number(start) or start <= 0 or press.get("newSelection") is not True
                or press.get("route") not in ("externalAXPress", "inProcessAccessibilityButton")
                or not isinstance(token, str) or not token
                or sum(row.get("selection") == token for row in presses) != 1
                or sum(row.get("step") == step for row in presses) != 1):
            continue
        correlated = [row for row in events if row.get("selection") == token and row.get("step") == step]
        jobs = [row for row in navigation if row.get("job") == token]
        admitted, dequeued, finished, activity = [one(jobs, phase) for phase in
            ("navigation-selection-accepted", "navigation-dequeue", "navigation-job-finished", "navigation-user-activity-end")]
        if (finished and finished.get("successful") is False and number(finished.get("uptime"))
                and product.get("selectionRejectionsSource") == "existingFailureEventsInMemory"):
            rejected = product.get("selectionRejections", [])
            observed = [r for r in rejected[:16] if isinstance(r, dict) and r.get("rejection") is True
                        and number(r.get("uptime")) and start <= r["uptime"] <= finished["uptime"]
                        and ((r.get("phase") == "navigation-job-failed" and r.get("job") == token)
                             or (r.get("phase") in ("witness-read-rejected", "host-freeze", "group-choice-activation-error")
                                 and r.get("selectionAtObservation") == token))] if isinstance(rejected, list) else []
            if observed:
                sample["firstRejectionObserved"] = min(observed, key=lambda r: r["uptime"])
                terminal = [r for r in observed if r.get("phase") == "navigation-job-failed"]
                if len(terminal) == 1:
                    sample["navigationFailure"] = terminal[0]
            sample["rejectionsTruncated"] = product.get("selectionRejectionsOverflow") is True
        if admitted and frame_evidence is not None:
            # Bound each row by the next real input and completion of this job.
            cutoffs = [start + 1]
            cutoffs.extend(q["inputUptime"] for q in presses if number(q.get("inputUptime")) and q["inputUptime"] > start)
            if finished and number(finished.get("uptime")):
                cutoffs.append(finished["uptime"])
            presented = feedback(frame_evidence, product.get("nonce"), press, admitted, min(cutoffs))
            if presented:
                metrics["feedbackPresented"] = presented
            else:
                metrics["feedbackPresented"] = unavailable("noCorrelatedPendingDisplayFrame")
        if admitted:
            sample["acceptedModel"] = measured(start, admitted.get("uptime"),
                meaning="selection generation accepted; no presented feedback is claimed")
        if admitted and dequeued and number(admitted.get("uptime")) and start <= admitted["uptime"]:
            metrics["inputQueueWait"] = measured(admitted["uptime"], dequeued.get("uptime"),
                precedingJob=admitted.get("precedingJob"), runningAtAdmission=admitted.get("running"),
                inputToDequeueMS=(dequeued["uptime"] - start) * 1000 if number(dequeued.get("uptime")) else None)
        if finished and activity and admitted and dequeued:
            times = [row.get("uptime") for row in (admitted, dequeued, finished, activity)]
            if (all(number(value) for value in times) and start <= times[0] <= times[1]
                    and times[1] <= times[2] and times[1] <= times[3]
                    and admitted.get("epoch") == finished.get("epoch")
                    and type(finished.get("successful")) is bool):
                metrics["transactionTaskFinished"] = measured(start, times[2], successful=finished["successful"])
                metrics["retainedActivityFinished"] = measured(start, times[3])
                metrics["transactionWorkFinished"] = measured(start, max(times[2:]),
                    successful=finished["successful"], jobFinishedUptime=times[2], retainedWorkFinishedUptime=times[3])
        polls = [row for row in correlated if row.get("phase") == "R4PhysicalPoll"
                 and valid_poll(row.get("observation"), start)]
        polls.sort(key=lambda row: row["observation"]["readEnd"])
        earlier = [(time, states) for time, states in baselines if number(time) and time <= start and states]
        baseline = max(earlier, key=lambda item: item[0]) if earlier else None
        metrics["firstWindowChangeObserved"] = unavailable("noPriorPhysicalBaseline" if baseline is None else "noWindowStateDifferenceObserved")
        for event in polls:
            poll = event["observation"]
            verified_at = event.get("uptime")
            # The UI actor checks the foreground PID after receiving the native
            # read. Only the enclosing event is recorded after that validation.
            validation_recorded = number(verified_at) and poll["received"] <= verified_at
            states = window_states(poll.get("windows"))
            focus = poll.get("focus")
            if (validation_recorded and metrics["exactFocusObserved"]["durationMS"] is None
                    and isinstance(focus, dict) and focus.get("verified") is True):
                metrics["exactFocusObserved"] = measured(start, verified_at,
                    readStartUptime=poll["readStart"], physicalReadEndUptime=poll["readEnd"], receivedUptime=poll["received"])
            if baseline and metrics["firstWindowChangeObserved"]["durationMS"] is None:
                changed = sorted(key for key in baseline[1].keys() & states.keys() if baseline[1][key] != states[key])
                if changed:
                    metrics["firstWindowChangeObserved"] = measured(start, poll["readEnd"],
                        readStartUptime=poll["readStart"], receivedUptime=poll["received"],
                        baselineUptime=baseline[0], changedWindows=[{"pid": key[0], "number": key[1]} for key in changed])
            if (product.get("automaticLayoutReadbackRequired") is not True and validation_recorded
                    and metrics["targetGroupUsableObserved"]["durationMS"] is None and poll.get("verified") is True):
                if states and isinstance(poll.get("focus"), dict) and poll["focus"].get("verified") is True:
                    metrics["targetGroupUsableObserved"] = measured(start, verified_at,
                        readStartUptime=poll["readStart"], physicalReadEndUptime=poll["readEnd"], receivedUptime=poll["received"])
        confirmed = one(correlated, "R4SwitchConfirmed")
        if confirmed:
            reads = confirmed.get("observations", [])
            legacy = confirmed.get("pressToDoubleReadMS")
            if (isinstance(reads, list) and len(reads) == 2 and all(valid_poll(row, start) for row in reads)
                    and reads[1]["readStart"] > reads[0]["readEnd"] and number(legacy)
                    and number(confirmed.get("uptime")) and reads[1]["received"] <= confirmed["uptime"]
                    and start + legacy / 1000 >= reads[1]["readEnd"]
                    and start + legacy / 1000 <= confirmed["uptime"] + 0.001):
                metrics["completePhysicalConfirmation"] = measured(start, start + legacy / 1000,
                    physicalReadEndUptime=reads[1]["readEnd"], source="unchanged pressToDoubleReadMS")
                if product.get("automaticLayoutReadbackRequired") is True:
                    frames = [[(r.get("pid"), r.get("number"), r.get("frame")) for r in read.get("windows", [])] for read in reads]
                    committed = one(correlated, "R4SelectionSettled")
                    if (confirmed.get("requiresCommittedLayoutAndTwoStablePhysicalReads") is True
                            and committed and number(committed.get("uptime")) and committed["uptime"] <= reads[0]["readStart"]
                            and frames[0] and frames[0] == frames[1]
                            and all(read.get("additionalProof", {}).get("sameSelectionAndCommittedGroup") is True
                                    and read.get("focus", {}).get("verified") is True
                                    and all(r.get("frameRequired") is True and r.get("framePreserved") is True
                                            and isinstance(r.get("frame"), list) and len(r["frame"]) == 4
                                            and all(type(v) in (int, float) and math.isfinite(v) for v in r["frame"])
                                            for r in read.get("windows", [])) for read in reads)):
                        metrics["targetGroupUsableObserved"] = measured(start, start + legacy / 1000,
                            physicalReadEndUptime=reads[1]["readEnd"], settlementObservedUptime=committed["uptime"],
                            observationUpperBound=True, source="committed group and two stable current-layout reads")
    report["status"] = "OBSERVATIONS_ONLY"
    return report
