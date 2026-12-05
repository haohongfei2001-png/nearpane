import copy
import json
from pathlib import Path
import tempfile
import unittest

from selection_timing import read_navigation_trace, summarize
from compare import selection_stage_comparison


def source():
    token, epoch, step = "job-1", "epoch-1", "singletonCycle/0"
    original = [{"pid": 1001, "number": 51, "space": 12, "onScreen": True},
                {"pid": 1002, "number": 52, "space": 12, "onScreen": True}]
    changed = [original[0], dict(original[1], space=14, onScreen=False)]
    def poll(start, end, verified):
        return {"phase": "R4PhysicalPoll", "selection": token, "step": step, "uptime": end + .01,
                "observation": {"readStart": start, "readEnd": end, "received": end + .001,
                                "verified": verified, "windows": changed, "focus": {"verified": verified}}}
    product = {"status": "FAIL", "selectionTimingSchema": 1, "events": [
        {"phase": "R4PhysicalBaseline", "uptime": 99, "windows": original},
        {"phase": "R4AccessibilityButton", "selection": token, "newSelection": True,
         "step": step, "route": "externalAXPress", "inputUptime": 100},
        poll(100.15, 100.2, False), poll(100.3, 100.32, True), poll(100.38, 100.4, True),
        {"phase": "R4SwitchConfirmed", "selection": token, "step": step, "uptime": 100.421,
         "pressToDoubleReadMS": 420,
         "observations": [{"readStart": 100.3, "readEnd": 100.32, "received": 100.321},
                          {"readStart": 100.38, "readEnd": 100.4, "received": 100.401}]}]}
    trace = [{"phase": "navigation-selection-accepted", "job": token, "uptime": 100.01,
              "epoch": epoch, "running": True, "precedingJob": "job-0"},
             {"phase": "navigation-dequeue", "job": token, "uptime": 100.11},
             {"phase": "navigation-job-finished", "job": token, "uptime": 100.55,
              "epoch": epoch, "successful": True},
             {"phase": "navigation-user-activity-end", "job": token, "uptime": 100.6}]
    return product, trace


class SelectionTimingTests(unittest.TestCase):
    def test_only_a_failed_selection_reports_its_bounded_first_observed_rejection(self):
        product, trace = source()
        product.update(selectionRejectionsSource="existingFailureEventsInMemory", selectionRejectionsOverflow=False,
                       selectionRejections=[dict(phase="witness-read-rejected", rejection=True, uptime=100.21,
                                                selectionAtObservation="job-1", step="physical-read", guardReason="permission"),
                                            dict(phase="navigation-job-failed", rejection=True, uptime=100.53,
                                                 job="job-1", reason="interrupted", errorType="StageSwitchError")])
        successful = summarize(product, trace)["samples"][0]
        self.assertNotIn("firstRejectionObserved", successful)
        trace[2]["successful"] = False
        failed = summarize(product, trace)["samples"][0]
        self.assertEqual(failed["firstRejectionObserved"]["guardReason"], "permission")
        self.assertEqual(failed["navigationFailure"]["reason"], "interrupted")
        self.assertFalse(failed["metrics"]["transactionWorkFinished"]["successful"])
        for change in (dict(selectionAtObservation="other"), dict(uptime=99.9), dict(uptime=100.7)):
            changed = copy.deepcopy(product)
            changed["selectionRejections"][0].update(change)
            self.assertEqual(summarize(changed, trace)["samples"][0]["firstRejectionObserved"]["phase"], "navigation-job-failed")
        product["selectionRejectionsOverflow"] = True
        self.assertTrue(summarize(product, trace)["samples"][0]["rejectionsTruncated"])

    def test_automatic_group_usability_waits_for_commit_and_two_stable_layout_reads(self):
        product, trace = source()
        product["automaticLayoutReadbackRequired"] = True
        metric = lambda: summarize(product, trace)["samples"][0]["metrics"]["targetGroupUsableObserved"]["durationMS"]
        self.assertIsNone(metric())
        confirmed = next(e for e in product["events"] if e["phase"] == "R4SwitchConfirmed")
        confirmed["requiresCommittedLayoutAndTwoStablePhysicalReads"] = True
        for read in confirmed["observations"]:
            read.update(windows=[dict(pid=1001, number=51, frame=[0,31,778,678], frameRequired=True, framePreserved=True)],
                        focus={"verified": True}, additionalProof={"sameSelectionAndCommittedGroup": True})
        product["events"].append(dict(phase="R4SelectionSettled", selection="job-1", step="singletonCycle/0", uptime=100.28))
        self.assertAlmostEqual(metric(), 420)
        measured = summarize(product, trace)["samples"][0]["metrics"]["targetGroupUsableObserved"]
        self.assertTrue(measured["observationUpperBound"])
        self.assertEqual(measured["settlementObservedUptime"], 100.28)
        confirmed["observations"][1]["windows"][0]["frame"][3] = 677
        self.assertIsNone(metric())
        confirmed["observations"][1]["windows"][0]["frame"][3] = 678
        confirmed["observations"][1]["additionalProof"]["sameSelectionAndCommittedGroup"] = False
        self.assertIsNone(metric())
        confirmed["observations"][1]["additionalProof"]["sameSelectionAndCommittedGroup"] = True
        product["events"][-1]["uptime"] = 100.39
        self.assertIsNone(metric())

    def test_presented_feedback_requires_both_edges_on_original_enrolled_group(self):
        product, trace = source()
        product["nonce"] = "session"
        press = product["events"][1]
        press["group"] = "A"
        trace[0]["running"] = False
        panel, card = [10, 10, 240, 376], [10, 202, 240, 184]
        host = {"pid": 43, "birth": 999, "number": 87}
        key = "native-held-group:A"
        request = {"nonce": "session", "host": host, "identifiers": [key]}
        receipt = {"nonce": "session", "status": "ISSUED", "issued": True, "axError": 0, "inputUptime": 100,
                   "selectedIdentifier": key, "prePressPanelFrame": panel, "prePress": {
                       "identifier": key, "frame": card, "sameOriginalElement": True, "sameRetainedPanel": True,
                       "insidePanel": True, "ownerMatches": True}}
        def frame(time, tick):
            return dict(host, nonce="session", top=[], bottom=[], lightTop=[], lightBottom=[], hid=[0]*5, ticks=tick, low=time, high=time+.00001,
                        callback=time+.001, strip=[100, 10, 60, 376], panel=panel)
        base, later = frame(99.9, 1), frame(100.04, 2)
        def measure(before=base, after=later):
            evidence = ([before,after], [(request,receipt,"press.json")])
            return summarize(product, trace, evidence)["samples"][0]["metrics"]["feedbackPresented"]["durationMS"]
        later.update(top=[202],bottom=[385])
        self.assertAlmostEqual(measure(),40.01)
        self.assertAlmostEqual(measure(dict(base, captureID="first", scopeRevision=1),
                                       dict(later, captureID="first", scopeRevision=1)),40.01)
        self.assertIsNone(measure(dict(base, captureID="first"), dict(later, captureID="restarted")))
        self.assertIsNone(measure(dict(base, scopeRevision=1), dict(later, scopeRevision=3)))
        for changed in ({"bottom":[]}, {"top":[]}, {"top":[], "lightTop":[202]}, {"hid":[0,0,1,0,0]}, {"birth":1000}, {"nonce":"other"}, {"number":4},
                        {"panel":[10,10,240,500]}, {"strip":[100,60,60,260]}, {"ticks":1}):
            self.assertIsNone(measure(after=dict(later,**changed)))
        self.assertIsNone(measure(before=dict(base,top=[202],bottom=[385])))
        self.assertIsNone(measure(before=dict(base,high=100.11)))
        with_panel = [dict(f, requiresPanelExclusion=True) for f in (base, later)]
        without_panel = [dict(f, status="FRAME_WITHOUT_TARGET_PANEL", requiresPanelExclusion=True,
                              top=[], bottom=[]) for f in (base, later)]
        def observed(control):
            evidence = ([*with_panel, *control], [(request,receipt,"press.json")])
            return summarize(product, trace, evidence)["samples"][0]["metrics"]["feedbackPresented"]
        self.assertTrue(observed(without_panel)["matchedPanelExclusion"])
        self.assertIsNone(observed(without_panel[:1])["durationMS"])
        for changed in (dict(top=[202]), dict(lightBottom=[385]), dict(ticks=3), dict(number=56),
                        dict(low=100.09, high=100.09001), dict(hid=[1]*5)):
            self.assertIsNone(observed([without_panel[0], dict(without_panel[1], **changed)])["durationMS"])
        self.assertIsNone(observed(without_panel + [without_panel[1]])["durationMS"])
        product["events"].append(dict(press,inputUptime=100.02,selection="other",step="second"))
        self.assertIsNone(measure())
        product["events"].pop()
        press["group"] = "B"
        self.assertIsNone(measure())
        member = "native-space-window:desktop:12:123:21"
        press.update(group="A", window=21, exactMember=True, selectedIdentifier=member)
        request["identifiers"] = [member]
        receipt["selectedIdentifier"] = member
        ancestor = dict(identifier="native-window-group:A", ownerPID=43, sameRetainedPanel=True, frame=card)
        receipt["prePress"].update(identifier=member, frame=[52,238,50,40], enclosingGroupCard=ancestor)
        self.assertAlmostEqual(measure(),40.01)
        for change in (dict(identifier="native-window-group:B"), dict(frame=[10,10,240,184]), dict(ownerPID=99),
                       dict(sameRetainedPanel=False)):
            receipt["prePress"]["enclosingGroupCard"] = dict(ancestor, **change)
            self.assertIsNone(measure())

    def test_physical_phases_and_tail_are_separate_without_presented_feedback_claim(self):
        product, trace = source()
        before = copy.deepcopy(product)
        report = summarize(product, trace)
        sample = report["samples"][0]
        metrics = sample["metrics"]
        for name, expected in (("firstWindowChangeObserved", 200), ("exactFocusObserved", 330), ("targetGroupUsableObserved", 330),
                               ("completePhysicalConfirmation", 420), ("transactionWorkFinished", 600),
                               ("inputQueueWait", 100)):
            self.assertAlmostEqual(metrics[name]["durationMS"], expected, places=6)
        self.assertAlmostEqual(sample["acceptedModel"]["durationMS"], 10, places=6)
        self.assertIsNone(metrics["feedbackPresented"]["durationMS"])
        finish = next(row["uptime"] for row in trace if row["phase"] == "navigation-job-finished")
        activity = next(row["uptime"] for row in trace if row["phase"] == "navigation-user-activity-end")
        self.assertNotEqual(finish, activity)
        self.assertAlmostEqual(metrics["transactionTaskFinished"]["durationMS"], (finish - sample["inputUptime"]) * 1000)
        self.assertAlmostEqual(metrics["retainedActivityFinished"]["durationMS"], (activity - sample["inputUptime"]) * 1000)
        self.assertEqual(metrics["inputQueueWait"]["precedingJob"], "job-0")
        self.assertEqual(report["sourceProductStatus"], "FAIL")
        self.assertFalse(report["qualificationGranted"])
        self.assertEqual(product, before)

    def test_production_receipt_reuses_native_events_without_stderr_or_duplicate_timestamps(self):
        product, trace = source()
        expected = summarize(product, trace)["samples"]
        product.update(selectionNavigationSource="existingLifecycleEventsInMemory", selectionNavigation=trace,
                       selectionNavigationOverflow=False, fixtureLayout="naturalSize")
        self.assertEqual(summarize(product, [])["samples"], expected)
        self.assertEqual(summarize(product, trace)["samples"], expected)
        self.assertEqual(summarize(product, [])["fixtureLayout"], "naturalSize")
        product["selectionNavigationOverflow"] = True
        metrics = summarize(product, trace)["samples"][0]["metrics"]
        self.assertIsNone(metrics["transactionWorkFinished"]["durationMS"])
        self.assertIsNotNone(metrics["targetGroupUsableObserved"]["durationMS"])

    def test_exact_focus_is_separate_from_a_still_incomplete_target_group(self):
        product, trace = source()
        product["events"][2]["observation"]["focus"]["verified"] = True
        metrics = summarize(product, trace)["samples"][0]["metrics"]
        self.assertAlmostEqual(metrics["exactFocusObserved"]["durationMS"], 210)
        self.assertAlmostEqual(metrics["targetGroupUsableObserved"]["durationMS"], 330)

    def test_focus_and_group_use_the_event_after_ui_actor_foreground_validation(self):
        product, trace = source()
        product["events"][2]["observation"]["focus"]["verified"] = True
        product["events"][2]["uptime"] = 100.29
        product["events"][3]["uptime"] = 100.37
        metrics = summarize(product, trace)["samples"][0]["metrics"]
        self.assertAlmostEqual(metrics["exactFocusObserved"]["durationMS"], 290)
        self.assertAlmostEqual(metrics["targetGroupUsableObserved"]["durationMS"], 370)
        self.assertAlmostEqual(metrics["exactFocusObserved"]["physicalReadEndUptime"], 100.2)
        self.assertAlmostEqual(metrics["targetGroupUsableObserved"]["physicalReadEndUptime"], 100.32)
        self.assertAlmostEqual(metrics["firstWindowChangeObserved"]["durationMS"], 200)
        self.assertAlmostEqual(metrics["completePhysicalConfirmation"]["durationMS"], 420)

    def test_missing_or_unordered_validation_event_cannot_borrow_the_earlier_read_end(self):
        for mutation in ("missing", "beforeReceived", "nan"):
            with self.subTest(mutation=mutation):
                product, trace = source()
                for event in product["events"]:
                    if event["phase"] != "R4PhysicalPoll":
                        continue
                    if mutation == "missing":
                        del event["uptime"]
                    else:
                        event["uptime"] = event["observation"]["readEnd"] if mutation == "beforeReceived" else float("nan")
                metrics = summarize(product, trace)["samples"][0]["metrics"]
                self.assertIsNone(metrics["exactFocusObserved"]["durationMS"])
                self.assertIsNone(metrics["targetGroupUsableObserved"]["durationMS"])
                self.assertAlmostEqual(metrics["firstWindowChangeObserved"]["durationMS"], 200)
                self.assertAlmostEqual(metrics["completePhysicalConfirmation"]["durationMS"], 420)

    def test_absent_trace_or_old_receipt_does_not_invent_zero_costs(self):
        product, _ = source()
        metrics = summarize(product, [])["samples"][0]["metrics"]
        self.assertIsNone(metrics["transactionWorkFinished"]["durationMS"])
        self.assertIsNone(metrics["inputQueueWait"]["durationMS"])
        self.assertIsNotNone(metrics["completePhysicalConfirmation"]["durationMS"])
        del product["selectionTimingSchema"]
        self.assertEqual(summarize(product, [])["samples"], [])

    def test_failed_identity_and_no_baseline_are_not_physical_changes(self):
        product, trace = source()
        for row in product["events"]:
            if row["phase"] == "R4PhysicalPoll":
                row["observation"]["windows"] = [{"pid": 1002, "number": 52, "space": 14,
                    "onScreen": False, "failure": "processIdentityUnavailableOrChanged"}]
                row["observation"]["verified"] = False
        metrics = summarize(product, trace)["samples"][0]["metrics"]
        self.assertIsNone(metrics["firstWindowChangeObserved"]["durationMS"])
        self.assertIsNone(metrics["targetGroupUsableObserved"]["durationMS"])
        product["events"] = [row for row in product["events"] if row["phase"] != "R4PhysicalBaseline"]
        metrics = summarize(product, trace)["samples"][0]["metrics"]
        self.assertEqual(metrics["firstWindowChangeObserved"]["reason"], "noPriorPhysicalBaseline")

    def test_overlap_preinput_or_future_receipt_cannot_form_confirmation(self):
        for mutation in ("overlap", "preinput", "future", "nan"):
            with self.subTest(mutation=mutation):
                product, trace = source()
                result = product["events"][-1]
                if mutation == "overlap": result["observations"][1]["readStart"] = 100.31
                if mutation == "preinput": result["observations"][0]["readStart"] = 99.9
                if mutation == "future": result["observations"][1]["received"] = 101
                if mutation == "nan": result["pressToDoubleReadMS"] = float("nan")
                metrics = summarize(product, trace)["samples"][0]["metrics"]
                self.assertIsNone(metrics["completePhysicalConfirmation"]["durationMS"])

    def test_duplicate_rows_and_wrong_job_do_not_borrow_a_completion(self):
        product, trace = source()
        trace.append(dict(trace[-1], job="different-job", uptime=150))
        self.assertAlmostEqual(summarize(product, trace)["samples"][0]["metrics"]["transactionWorkFinished"]["durationMS"], 600)
        trace.append(copy.deepcopy(trace[-2]))
        self.assertIsNone(summarize(product, trace)["samples"][0]["metrics"]["transactionWorkFinished"]["durationMS"])
        product["events"].append(copy.deepcopy(product["events"][1]))
        for sample in summarize(product, trace)["samples"]:
            self.assertTrue(all(value["durationMS"] is None for value in sample["metrics"].values()))

    def test_changed_epoch_or_end_before_start_cannot_claim_completed_work(self):
        product, trace = source()
        trace[2]["epoch"] = "other-epoch"
        self.assertIsNone(summarize(product, trace)["samples"][0]["metrics"]["transactionWorkFinished"]["durationMS"])
        trace[2]["epoch"] = "epoch-1"
        trace[2]["uptime"] = 99
        self.assertIsNone(summarize(product, trace)["samples"][0]["metrics"]["transactionWorkFinished"]["durationMS"])

    def test_reader_ignores_nonjson_and_missing_logs(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "trace.log"
            path.write_text("diagnostic text\n" + json.dumps(source()[1][0]) + "\n" + json.dumps({"phase": "unrelated"}))
            self.assertEqual(len(list(read_navigation_trace(path))), 1)
            self.assertEqual(list(read_navigation_trace(path.parent / "missing")), [])

    def test_comparison_requires_all_matched_samples_and_keeps_instrumentation_separate(self):
        product, trace = source()
        timing = summarize(product, trace)
        runs = [{"label": label, "measurement": {"samples": {"singletonCycle/0": {}}},
                 "selectionTiming": copy.deepcopy(timing)} for label in "ABBA"]
        result = selection_stage_comparison(runs, True)
        self.assertEqual(result["metrics"]["targetGroupUsableObserved"]["cold"]["status"], "COMPARABLE")
        self.assertEqual(result["metrics"]["feedbackPresented"]["cold"]["status"], "INCOMPLETE")
        runs[1]["selectionTiming"]["samples"] = []
        partial = selection_stage_comparison(runs, True)["metrics"]["targetGroupUsableObserved"]["cold"]
        self.assertEqual(partial["status"], "INCOMPLETE")
        self.assertNotIn("candidateMinusBaselineMedianMS", partial)
        runs[1]["selectionTiming"] = copy.deepcopy(timing)
        instrument = selection_stage_comparison(runs, True, "instrumentation")
        cold = instrument["metrics"]["targetGroupUsableObserved"]["cold"]
        self.assertIn("diagnosticMinusProductionMedianMS", cold)
        self.assertNotIn("candidateMinusBaselineMedianMS", cold)


if __name__ == "__main__":
    unittest.main()
