import gzip
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from evaluate import SYSTEM_CHECKS
from run import (sampled_owner_surfaces, stable_owner_scope, yellow_run_returned, original_dock_observed, parked_owner_observed, original_raise_observed, home_hide_observed, confirmed_r4_press, delayed_directory_task, execute, main, observe_capture_markers,
                 observe_directory_task, runtime_checks, selection_preparation_start, footprint_sample, summarize_footprint,
                 finish_observed_idle, idle_spaces_worker)


class LifecycleRunnerTests(unittest.TestCase):
    def test_resource_reader_keeps_legacy_columns_and_binds_actual_pid_birth_parent(self):
        raw = b"21 20 1700 9 4096 100 200"
        row = footprint_sample(raw, 21, 1_700_000_009, 20, 0, 100, 100.01)
        self.assertEqual((row["cpuUserNs"], row["cpuSystemNs"]), (100, 200))
        self.assertNotIn("reapedChildUserNs", row)
        expanded = footprint_sample(raw + b" 300 400", 21, 1_700_000_009, 20, 0, 100, 100.01, children=True)
        self.assertEqual((expanded["reapedChildUserNs"], expanded["reapedChildSystemNs"]), (300, 400))
        for values in ((raw, 22, 1_700_000_009, 20), (raw, 21, 1_700_000_010, 20),
                       (raw, 21, 1_700_000_009, 19), (raw + b" 300 400", 21, 1_700_000_009, 20)):
            with self.assertRaises(ValueError):
                footprint_sample(*values, 0, 100, 100.01)

    def test_resource_interval_uses_cumulative_nanoseconds_without_capping_multicore_cpu(self):
        rows = [footprint_sample(f"21 20 1700 9 {4096+i} {i*2_000_000_000} {i*500_000_000} {i*250_000_000} 0".encode(),
                                 21, 1_700_000_009, 20, i, 100+i, 100.125+i, children=True) for i in range(61)]
        result = summarize_footprint(rows)
        self.assertEqual((result["elapsedSeconds"], result["cpuTotalDeltaNs"], result["oneCoreCPUPercent"]),
                         (60, 150_000_000_000, 250))
        self.assertEqual((result["reapedChildOneCoreCPUPercent"], result["peakPhysicalFootprint"]), (25, 4156))
        for changed in (rows[:-1], rows[:-1] + [dict(rows[-1], readEnd=159.99)],
                        rows[:-1] + [dict(rows[-1], reapedChildUserNs=0)]):
            with self.assertRaises(ValueError):
                summarize_footprint(changed)

    def test_resource_interval_requires_the_original_host_completion_without_changing_product_result(self):
        ready = dict(nonce="original", hostPID=21, hostBirth=99, selection="selection", ownershipEpoch="epoch",
                     actualR4Inputs=15, startedUptime=100)
        sampled = dict(status="SAMPLES_RECORDED", ready=ready, firstReadStart=100.1, lastReadEnd=160.2)
        interval = dict(ready, status="INTERVAL_COMPLETE", sameAcceptedInput=True, endedUptime=165)
        product = dict(status="MIXED_SELECTION_HOST_RETURNED", nonce="original", hostPID=21, hostBirth=99,
                       observedIdle=interval)
        self.assertEqual(finish_observed_idle(sampled, product)["status"], "OBSERVED")
        for changed in (dict(interval, sameAcceptedInput=False), dict(interval, endedUptime=159), dict(interval, hostBirth=100)):
            self.assertEqual(finish_observed_idle(sampled, dict(product, observedIdle=changed))["status"], "INCOMPLETE")
        self.assertEqual((product["status"], sampled["status"]), ("MIXED_SELECTION_HOST_RETURNED", "SAMPLES_RECORDED"))

    def test_resource_worker_comes_only_from_the_current_wal_and_same_host(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve(); support = root / "profile/Nearpane"; support.mkdir(parents=True)
            owner = dict(backend="spaces", generation="12345678-1234-1234-1234-123456789012")
            (support / "stage-visibility-v1.json").write_text(json.dumps(dict(owner=owner)))
            path = support / ("spaces-lifecycle-" + owner["generation"] + ".json")
            record = dict(owner=owner, host=dict(pid=21, birth=99, executable=str(root / "Host")),
                          worker=dict(pid=22, birth=100))
            path.write_text(json.dumps(record))
            worker, omission = idle_spaces_worker(root, root / "Host", dict(hostPID=21, hostBirth=99))
            self.assertEqual((worker["pid"], worker["birth"], worker["parentPID"], omission), (22, 100, 21, None))
            self.assertIsNone(idle_spaces_worker(root, root / "Host", dict(hostPID=21, hostBirth=101))[0])

    def test_resource_opt_in_rejects_diagnostic_capture_before_starting_native_tools(self):
        env = dict(NEARPANE_R4_OBSERVED_IDLE="1")
        with tempfile.TemporaryDirectory() as directory, patch("run.build") as build:
            for values, policy in ((env, "diagnostic"), (dict(env, NEARPANE_R4_FEEDBACK_FRAMES="1"), "production")):
                with self.assertRaisesRegex(ValueError, "observed idle"):
                    runtime_checks(Path(directory) / "runtime", values, Path(directory) / "engine.a", "host", 3, "source",
                                   product_scenario="mixedSelection", trace_policy=policy, host_sampling=False)
            build.assert_not_called()
            build.side_effect = ValueError("stop at original fixture setup")
            custom = dict(env, GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="xcode-27", GITHUB_REPOSITORY="runner/checkout")
            result = runtime_checks(Path(directory) / "permitted", custom, Path(directory) / "engine.a", "host", 3, "source",
                                    product_scenario="mixedSelection", trace_policy="production", host_sampling=False)
            self.assertEqual(result["phase"], "runtimeToolsBuild")
            build.assert_called_once()

    def test_owner_surface_report_keeps_a_cg_only_surface_unknown(self):
        def sample(pid, birth, doc):
            cg = dict(complete=True, openingCount=44, describedCount=44, closingCount=44,
                      surfaces=[dict(number=doc), dict(number=doc + 1)])
            return dict(complete=True, pid=pid, birth=birth, ownerHidden=False, documents=[doc], axWindowsRead=0,
                        axWindows=[], fixtureBound=True, fixture=cg, external=cg)
        pair = [sample(2, 20, 10), sample(3, 30, 12)]
        enrolled = [dict(pid=2, birth=20, number=10), dict(pid=3, birth=30, number=12)]
        trial = {phase: [dict(ownerSurfaces=pair), dict(ownerSurfaces=pair)]
                 for phase in ("before", "afterHide", "afterExternalUnhide")}
        trial["afterTicketOwnerSurfaces"] = pair
        focus = dict(originalOwnerSurfaces=pair, applicationHide=trial, returnedOwnerSurfaces=pair)
        report = sampled_owner_surfaces(focus, enrolled)
        self.assertEqual(report["status"], "PAIRED_INVENTORIES_OBSERVED")
        self.assertEqual(report["samples"][0]["owners"][0]["surfaces"][1]["classification"], "unboundCGSurface")
        self.assertFalse(report["grantsApplicationWrite"])
        for bad in (dict(pair[1], birth=31), pair[0], dict(pair[1], fixture=None), dict(pair[1], documents=[])):
            focus["returnedOwnerSurfaces"] = [pair[0], bad]
            self.assertEqual(sampled_owner_surfaces(focus, enrolled)["status"], "INCOMPLETE")
        focus["returnedOwnerSurfaces"] = []
        self.assertEqual(sampled_owner_surfaces(focus, enrolled)["status"], "INCOMPLETE")

    def test_sole_owner_measurement_rejects_changed_or_incomplete_rosters(self):
        def sample(count=1, listed=True, **changes):
            surface = dict(openingCount=55, descriptionCount=55, closingCount=55, originalPresent=listed,
                           status=int(listed and count == 1), ownerSurfaceCount=count)
            surface.update(changes)
            return dict(originalMinimizedAtHome=True, owner=dict(axWindowsRead=0, ownerAXCount=1,
                        singletonAXWindow=True, externalOwnerSurfaces=surface))
        self.assertEqual(stable_owner_scope([sample(), sample()])["surfaceStatus"], 1)
        self.assertEqual(stable_owner_scope([sample(2), sample(2)])["surfaceStatus"], 0)
        self.assertEqual(stable_owner_scope([sample(0, False), sample(0, False)])["surfaceStatus"], 0)
        for bad in (sample(2), sample(status=False), sample(descriptionCount=54), sample(ownerSurfaceCount=0), sample(listed=1)):
            self.assertIsNone(stable_owner_scope([sample(), bad]))
        numeric_predicate = sample()
        numeric_predicate["originalMinimizedAtHome"] = 1
        self.assertIsNone(stable_owner_scope([numeric_predicate, numeric_predicate]))
        numeric_singleton = sample()
        numeric_singleton["owner"]["singletonAXWindow"] = 1
        self.assertIsNone(stable_owner_scope([numeric_singleton, numeric_singleton]))
        missing = sample()
        missing["owner"]["axWindowsRead"] = -25204
        self.assertIsNone(stable_owner_scope([missing, missing]))

    def test_yellow_focus_refuses_local_or_shared_desktops_before_build_or_input(self):
        hosted = {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "haohongfei2001-png/nearpane",
                  "RUNNER_ENVIRONMENT": "github-hosted"}
        for env, host in (({}, None), (dict(hosted, RUNNER_ENVIRONMENT="self-hosted"), None),
                          (dict(hosted, NEARPANE_HOSTED_PLATFORM_ONLY="1"), None),
                          (dict(hosted, GITHUB_REPOSITORY="other/project"), None), (hosted, "product")):
            with self.subTest(env=env, host=host), tempfile.TemporaryDirectory() as root, patch("run.build") as build:
                for visible, owner, reordered in ((False, False, False), (True, False, False), (False, True, False), (False, False, True)):
                    result = runtime_checks(Path(root) / f"{visible}-{owner}-{reordered}", env, None, host, 1, "revision",
                                            yellow_focus=True, visible_receiver=visible, owner_visibility=owner, home_then_hide=reordered)
                    self.assertEqual((result["status"], result["fixtureProcessesStarted"]), ("BLOCKED", 0))
                    self.assertFalse(result["qualificationGranted"])
                result = runtime_checks(Path(root) / "raise", env, None, host, 1, "revision", yellow_focus=True, original_raise=True)
                self.assertEqual((result["status"], result["fixtureProcessesStarted"]), ("BLOCKED", 0))
                result = runtime_checks(Path(root) / "parked", env, None, host, 1, "revision", yellow_focus=True, parked_owner=True)
                self.assertEqual((result["status"], result["fixtureProcessesStarted"]), ("BLOCKED", 0))
                build.assert_not_called()

    def test_dock_title_or_action_alone_cannot_authorize_a_press(self):
        sample = dict(known=True, exactDockTileCount=1, originalAX={"minimized": True}, noFocus=True, cgRead=0)
        rows = [dict(sample, fixture={"uptime": beat}) for beat in (3.1, 3.2)]
        miss = dict(complete=True, uniqueOriginal=False, equalOriginal=0)
        link = dict(complete=True, uniqueOriginal=True, equalOriginal=1, nonmatching=0, code=0,
                    originalPID=21, originalWindow=22)
        attrs = dict(AXWindow=miss, AXTopLevelUIElement=miss, AXLinkedUIElements=link)
        bound = dict(status="ready", dockPID=31, dockBirth=45, dockPIDRead=0, attributeNamesCode=0, candidateCount=1,
                     actions={"code": 0, "valid": True, "names": ["AXPress"]}, links=attrs)
        trial = dict(observed=True, usedForRetirement=False, inputEvents=0, firstBinding=bound, secondBinding=bound,
                     originalDeadline=1, start=2, actionBoundaryEnded=3, ended=3.5, deadline=5, after=rows,
                     startingSpaces=[5], endingSpaces=[5], endpoint="originalRemainedMinimized", sameDockAXObject=True,
                     pid=21, window=22, outcome="originalEndpointAfterOneExactDockPressAttempt", attempts=1, actionCode=-25204)
        self.assertTrue(original_dock_observed(trial))
        for delta in (dict(links=dict(attrs, AXLinkedUIElements=miss)), dict(actions={"code": 0, "valid": True, "names": []}),
                      dict(dockBirth=46), dict(links=dict(attrs, AXLinkedUIElements=dict(link, originalPID=33)))):
            self.assertFalse(original_dock_observed(dict(trial, secondBinding=dict(bound, **delta))))
        missing = dict(bound, status="noExactPublicLink", links=dict(attrs, AXLinkedUIElements=miss))
        negative = dict(trial, firstBinding=missing, secondBinding=missing, outcome="noExactPublicLink", attempts=0)
        del negative["actionCode"]
        self.assertTrue(original_dock_observed(negative))
        self.assertFalse(original_dock_observed(dict(negative, attempts=1)))

    def test_original_raise_needs_advertisement_original_window_and_two_fresh_reads(self):
        row = dict(known=True, exactDockTileCount=1, originalAX={"minimized": True},
                   noFocus=True, originalFocus=False, cgRead=0, cgOnScreen=None)
        rows = [dict(row, fixture={"uptime": n}) for n in (12, 12.1)]
        catalog = dict(valid=True, code=0, advertised=True, names=["AXRaise"])
        trial = dict(action="AXRaise", observed=True, usedForRetirement=False, inputEvents=0, attempts=1,
                     originalActionNames=catalog, after=rows, originalDeadline=9, start=10, actionBoundaryEnded=11,
                     ended=12.2, deadline=13, startingSpaces=[1, 2], endingSpaces=[1, 2], actionCode=0,
                     outcome="advertisedRaiseReturnedSuccess", endpoint="originalRemainedMinimized")
        self.assertTrue(original_raise_observed(trial))
        no = dict(valid=True, code=0, advertised=False, names=[])
        missing = dict(trial, originalActionNames=no, finalActionNames=no, attempts=0, outcome="originalWindowDidNotAdvertiseRaise")
        del missing["actionCode"]
        self.assertTrue(original_raise_observed(missing))
        for change in (dict(attempts=1), dict(finalActionNames=catalog), dict(actionCode=0)):
            self.assertFalse(original_raise_observed(dict(missing, **change)))
        for change in (dict(attempts=2), dict(originalActionNames=no), dict(inputEvents=1), dict(after=rows[:1]),
                       dict(after=[rows[0], rows[0]]), dict(after=[dict(rows[0], cgRead=-1), rows[1]]),
                       dict(endpoint="originalClearedVisibleWithFocus"), dict(originalDeadline=10.5), dict(endingSpaces=[2])):
            self.assertFalse(original_raise_observed(dict(trial, **change)))

    def test_parked_owner_requires_the_exact_sealed_delivery_and_new_endpoint_evidence(self):
        path = (Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage"
                / "yellow-focus-46427759568/runtime-engine-result.json.gz")
        with gzip.open(path) as stream:
            receipt = json.load(stream)
        baseline = receipt["yellowFocus"]["homeThenHide"]
        original = {k: v for k, v in baseline.items() if k != "originalReturnConfirmed"}
        key = original["independentRouting"]
        t = key["timestamp"] + 1
        sealed = dict(nonce=receipt["nonce"], sealed=t, originalExperiment=original)
        physical = key["postInputPhysical"]
        rows = [dict(windowSpace=baseline["expectedParking"], parkedMatches=1,
                     sample=dict(physical, fixture=dict(physical["fixture"], uptime=t+n))) for n in (1, 1.1)]
        owner = dict(scope="originalDisposableOwnerNSWindowOnly", observed=True, usedForRetirement=False,
                     inputEventsAfterSeal=0, ownerWrites=1, distinctEndpointSamples=2, countsUnchanged=True,
                     originalReturnConfirmed=True, reorderAcknowledged=True, sealed=t, originalDeadline=original["deadline"],
                     originalKeyboardTimestamp=key["timestamp"], start=t+.1, ownerActionBegan=t+.2, ownerAcknowledged=t+.3,
                     ended=t+1.2, deadline=t+3.1, window=baseline["target"], parked=baseline["expectedParking"],
                     pid=baseline["pid"], birth=baseline["birth"], after=rows,
                     outcome="parkedOwnerRetainedKeyWithHiddenMembershipAndFrame")
        def check(o=owner, receipt=sealed):
            return parked_owner_observed(dict(parkedOwner=o, homeThenHide=baseline), receipt, sealed["nonce"])
        self.assertTrue(check())
        self.assertFalse(check(receipt=dict(sealed, originalExperiment=dict(original, target=0))))
        self.assertFalse(check(receipt=dict(sealed, nonce="another")))
        for change in (dict(inputEventsAfterSeal=1), dict(countsUnchanged=False), dict(ownerAcknowledged=t+1.1),
                       dict(originalReturnConfirmed=False), dict(reorderAcknowledged=False), dict(after=rows[:1]),
                       dict(outcome="parkedOwnerLostKeyWithHiddenMembershipAndFrame")):
            self.assertFalse(check(dict(owner, **change)))

    def test_fresh_ordinary_hide_without_a_retained_key_never_runs_owner_write(self):
        base = dict(known=True, originalFocus=True, cgOnScreen=1, originalAX={"minimized": False}, exactDockTileCount=0)
        rows = [dict(base, fixture=dict(key=True, main=True, windowCount=0, appCount=0, unassignedCount=0, uptime=t))
                for t in (10.1, 10.2)]
        trial = dict(observed=True, target=13, originalHome=1, expectedParking=5, hideParking=5, source="freshVisibleKeyNoYellow",
                     nativeYellowAttempts=0, ordinaryHideAttempts=1, clearAttempts=0, visibleKeyObserved=True, onscreenReappearance=False,
                     originalReturnConfirmed=True, finalDistinctSamples=2, productionQualification=False, inputUsedForRetirement=False,
                     start=10, freshVisibleKeyConfirmed=10.21, hideBegan=10.22, hideEnded=10.30, readbackEnded=10.38, lastInBudgetEnd=12.98,
                     deadline=13, keyboardExperiment="NOT_RUN", outcome="sameFrontOwnerNoKeyAfterOrdinaryHide", beforeFreshOrdinaryHide=rows)
        focus = dict(homeThenHide=trial, parkedOwner=dict(ownerWrites=0, reason="freshOrdinaryHideAlreadyReleasedOriginalKey"))
        self.assertTrue(parked_owner_observed(focus, {}, "nonce", fresh_visible=True))
        self.assertFalse(parked_owner_observed(focus, {}, "nonce"))
        for delta in (dict(clearAttempts=1), dict(nativeYellowAttempts=1), dict(beforeFreshOrdinaryHide=rows[:1]),
                      dict(beforeFreshOrdinaryHide=[rows[0], rows[0]]), dict(freshVisibleKeyConfirmed=10.19), dict(originalReturnConfirmed=False)):
            self.assertFalse(parked_owner_observed(dict(focus, homeThenHide=dict(trial, **delta)), {}, "nonce", fresh_visible=True))
        self.assertFalse(parked_owner_observed(focus, {"sealed": 7}, "nonce", fresh_visible=True))

    def test_second_disposable_run_requires_original_cleanup_independent_of_dock_outcome(self):
        engine = dict(status="UNKNOWN", nonce="abc", cleanup=True, qualificationGranted=False, checks={"cleanup": {"status": "PASS"}})
        children = [{"command": "ownedWindowQuit", "exit": 0}]*2
        workspace = {"status": "READY", "cleanup": True}
        self.assertTrue(yellow_run_returned(engine, "abc", 1, children, workspace))
        for e, exit_code, c, w in ((dict(engine, nonce="x"), 1, children, workspace), (engine, -9, children, workspace),
                                   (dict(engine, cleanup=False), 1, children, workspace), (engine, 1, children[:1], workspace),
                                   (engine, 1, children, dict(workspace, cleanup=False))):
            self.assertFalse(yellow_run_returned(e, "abc", exit_code, c, w))

    def test_home_hide_requires_real_visible_reappearance_and_post_deadline_keyboard(self):
        trial = dict(observed=True, target=13, originalHome=1, expectedParking=5, hideParking=5,
                     ordinaryHideAttempts=1, clearAttempts=1, visibleKeyObserved=True, onscreenReappearance=True,
                     originalReturnConfirmed=True, finalDistinctSamples=2, productionQualification=False,
                     inputUsedForRetirement=False, productOutcome="visibleOriginalReappearedDuringYellowRetirement",
                     start=10, clearEnded=10.04, hideBegan=10.12, hideEnded=10.2, readbackEnded=10.3,
                     lastInBudgetEnd=12.98, deadline=13, keyboardExperiment="NOT_RUN", outcome="sameFrontOwnerNoKeyAfterOrdinaryHide")
        self.assertTrue(home_hide_observed(trial))
        key = dict(sent=True, verified=True, appDeliveries=1, appUnassignedDeliveries=0, timestamp=13.1, receiverWindows=[13])
        received = dict(trial, keyboardExperiment="ATTEMPTED", outcome="hiddenOriginalReceivedKeyAfterOrdinaryHide", independentRouting=key)
        self.assertTrue(home_hide_observed(received))
        self.assertTrue(home_hide_observed(dict(received, independentRouting=dict(key, verified=1))))
        for bad in (dict(verified="1"), dict(verified=1.0), dict(appDeliveries=0), dict(appUnassignedDeliveries=1)):
            self.assertFalse(home_hide_observed(dict(received, independentRouting=dict(key, **bad))))
        self.assertFalse(home_hide_observed(dict(received, independentRouting=dict(key, receiverWindows=[14]))))
        self.assertFalse(home_hide_observed(dict(received, independentRouting=dict(key, timestamp=12.999))))
        for change in ({"hideParking": 7}, {"onscreenReappearance": False}, {"originalReturnConfirmed": False},
                       {"finalDistinctSamples": 1}, {"inputUsedForRetirement": True}, {"lastInBudgetEnd": 13.01}):
            self.assertFalse(home_hide_observed(dict(trial, **change)))

    def test_startup_sample_survives_failure_before_any_r4_input(self):
        result, startup, press, selection, calls, late = self.run_sampled_host(request_press=False)
        self.assertEqual(result["exit"], 2)
        self.assertEqual(result["status"], "FAIL")
        self.assertEqual(startup["status"], "COMPLETE")
        self.assertEqual(startup["trigger"], "startup")
        self.assertEqual(startup["durationSeconds"], 1)
        self.assertEqual(press["status"], "NOT_RUN")
        self.assertEqual(press["reason"], "successfulR4PressNotObserved")
        self.assertEqual(selection["status"], "NOT_RUN")
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0][1], str(startup["pid"]))
        self.assertEqual(late["status"], "NOT_RUN")

    def test_startup_sample_preserves_separate_first_r4_input_sample(self):
        result, startup, press, selection, calls, _ = self.run_sampled_host(request_press=True)
        self.assertEqual(result["exit"], 0)
        self.assertEqual(startup["status"], "COMPLETE")
        self.assertEqual(press["status"], "COMPLETE")
        self.assertEqual(press["trigger"], "firstConfirmedExternalAXPress")
        self.assertEqual(press["durationSeconds"], 3)
        self.assertEqual(startup["pid"], press["pid"])
        self.assertEqual(selection["status"], "COMPLETE")
        self.assertEqual(selection["trigger"], "firstGroupSelectionJob")
        self.assertEqual(selection["actualPressUptime"], press["actualPressUptime"])
        self.assertLessEqual(press["requestObservedMonotonic"], press["receiptObservedMonotonic"])
        self.assertLessEqual(press["sampleLaunchMonotonic"], press["receiptObservedMonotonic"])
        self.assertLessEqual(press["receiptObservedMonotonic"], press["triggerObservedMonotonic"])
        self.assertEqual(press["sharedWith"], "host-selection-preparation-main-thread")
        self.assertEqual(press["sampleFile"], selection["sampleFile"])
        self.assertEqual(press["sampleLaunchMonotonic"], selection["sampleLaunchMonotonic"])
        self.assertEqual(press["reapedMonotonic"], selection["reapedMonotonic"])
        self.assertIn("reapedMonotonic", press)
        self.assertNotIn("finishedMonotonic", press)
        self.assertEqual(len(calls), 2)
        self.assertEqual({Path(call[-1]).name for call in calls},
                         {"host-startup-main-thread.sample.txt", "host-selection-preparation-main-thread.sample.txt"})

    def test_press_and_selection_observed_in_the_same_poll_share_one_sampler(self):
        result, startup, press, selection, calls, _ = self.run_sampled_host(request_press=True, mode="together")
        self.assertEqual(result["exit"], 0)
        self.assertEqual(press["status"], "COMPLETE")
        self.assertEqual(selection["status"], "COMPLETE")
        self.assertNotIn("sharedWith", press)
        self.assertEqual(selection["sharedWith"], "host-main-thread")
        self.assertEqual(selection["sampleFile"], press["sampleFile"])
        self.assertEqual(selection["sampleLaunchMonotonic"], press["sampleLaunchMonotonic"])
        self.assertEqual(selection["reapedMonotonic"], press["reapedMonotonic"])
        self.assertEqual(selection["trigger"], "firstGroupSelectionJob")
        self.assertIn("selectionStartUptime", selection)
        self.assertEqual(press["trigger"], "firstConfirmedExternalAXPress")
        self.assertIn("receiptObservedMonotonic", press)
        self.assertLessEqual(press["receiptObservedMonotonic"], press["sampleLaunchMonotonic"])
        self.assertEqual(len(calls), 2)
        self.assertEqual({Path(call[-1]).name for call in calls},
                         {"host-startup-main-thread.sample.txt", "host-main-thread.sample.txt"})

    def test_later_press_opens_a_new_window_after_the_prior_sampler_exits(self):
        result, startup, press, selection, calls, _ = self.run_sampled_host(request_press=True, mode="prior-ended")
        self.assertEqual(result["exit"], 0)
        self.assertEqual(press["status"], "COMPLETE")
        self.assertEqual(selection["status"], "COMPLETE")
        self.assertNotIn("sharedWith", press)
        self.assertNotIn("sharedWith", selection)
        self.assertNotEqual(press["sampleFile"], selection["sampleFile"])
        self.assertLess(selection["sampleLaunchMonotonic"], press["sampleLaunchMonotonic"])
        self.assertLessEqual(press["receiptObservedMonotonic"], press["sampleLaunchMonotonic"])
        self.assertEqual(len(calls), 3)
        self.assertEqual({Path(call[-1]).name for call in calls},
                         {"host-startup-main-thread.sample.txt", "host-main-thread.sample.txt", "host-selection-preparation-main-thread.sample.txt"})

    def test_later_selection_gets_a_new_capture_after_press_capture_completes_before_process_exit(self):
        result, _, press, selection, calls, _ = self.run_sampled_host(True, mode="press-first-capture-ended")
        self.assertEqual(result["exit"], 0)
        self.assertEqual((press["status"], selection["status"]), ("COMPLETE", "COMPLETE"))
        self.assertNotIn("sharedWith", selection)
        self.assertNotEqual(press["sampleFile"], selection["sampleFile"])
        self.assertLessEqual(press["captureCompletionObservedMonotonic"], selection["sampleLaunchMonotonic"])
        self.assertEqual(len(calls), 3)

    def test_only_a_complete_matching_successful_press_receipt_is_input_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            (output / "config.json").write_text(json.dumps({"nonce": "fixture"}))
            result = output / "r4-press-test.result.json"
            request = {"schema": 1, "nonce": "fixture", "host": {"pid": 123}, "result": str(result)}
            (output / "r4-press-test.request.json").write_text(json.dumps(request))
            seen = {}
            with patch("run.time.monotonic", return_value=10):
                for partial in ["", '{"schema":1,"status":"ISSUED"']:
                    result.write_text(partial)
                    self.assertIsNone(confirmed_r4_press(output, 123, seen))
            valid = {"schema": 1, "nonce": "fixture", "status": "ISSUED", "issued": True,
                     "axError": 0, "inputUptime": 12, "uptime": 13}
            scrolls = [dict(action="AXScrollDownByPage", axError=-25204,
                            reason="scrollActionReturnedError", rediscoverForScrollbar=True),
                       dict(action="AXValue", axError=0, reason="scrollIssuedRequiresRediscovery")]
            replaced_control = dict(reason="scrollTargetChanged", rediscoverForControl=True,
                                    target=dict(batchRead=-25202))
            wheel = dict(action="CGEventScrollWheel", posted=True, privateEventObserved=True,
                         privateCounterBefore=0, privateCounterAfter=1,
                         originalHIDInput=[1, 2, 3, 4, 5], hidBefore=[1, 2, 3, 4, 5], hidAfter=[1, 2, 3, 4, 5],
                         reason="wheelObservedRequiresRediscovery")
            visible = dict(reason="targetAlreadyInViewport", viewport=[778, 351, 240, 353],
                           targetFrame=[778, 520, 240, 184])
            # Even positive evidence of our one private wheel event only proves
            # scrolling preparation. It is not a real visible-card AXPress.
            for preparation in ([replaced_control], scrolls[:1], scrolls, scrolls + [replaced_control],
                                scrolls + [wheel], scrolls + [wheel, visible],
                                scrolls + [dict(wheel, privateEventObserved=False, privateCounterAfter=0)],
                                scrolls + [dict(wheel, privateEventObserved=False, hidAfter=[1, 2, 3, 4, 6])]):
                result.write_text(json.dumps(dict(valid, status="BLOCKED", issued=False,
                                                  scrollPreparation=preparation)))
                self.assertIsNone(confirmed_r4_press(output, 123, seen))
            binding = dict(source="AXWindowsCanonicalDiscovery", uptime=11, ownerMatches=True,
                           ownerRead=0, canonicalNumber=68, expectedNumber=68, canonicalNumberRead=0)
            # Complete discovery and a freshly matched original button are still
            # preparation; only the later successful AXPress is an actual input.
            prepared = dict(discoveredPanelIdentity=binding, tree=dict(complete=True, matchingButtons=1),
                            prePress=dict(sameOriginalElement=True, sameRetainedPanel=True, ownerMatches=True))
            result.write_text(json.dumps(dict(valid, **prepared, status="BLOCKED", issued=False)))
            self.assertIsNone(confirmed_r4_press(output, 123, seen))
            valid.update(prepared)
            valid["scrollPreparation"] = scrolls + [replaced_control, wheel, visible]
            for field, value in [("status", "BLOCKED"), ("issued", False), ("axError", -25200), ("nonce", "other"),
                                 ("axError", -25204), ("inputUptime", float("nan")), ("uptime", 11)]:
                result.write_text(json.dumps(dict(valid, **{field: value})))
                self.assertIsNone(confirmed_r4_press(output, 123, seen))
            result.write_text(json.dumps(valid))
            self.assertIsNone(confirmed_r4_press(output, 124, seen))
            with patch("run.time.monotonic", return_value=20):
                receipt = confirmed_r4_press(output, 123, seen)
            self.assertEqual(receipt["requestObservedMonotonic"], 10)
            self.assertEqual(receipt["actualPressUptime"], 12)
            self.assertEqual(receipt["pressReceiptUptime"], 13)
            self.assertEqual(receipt["receiptObservedMonotonic"], 20)

    def test_selection_trigger_waits_for_a_complete_host_log_line(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "host.stderr.log"
            event = json.dumps({"event": "independentStageProduct", "phase": "group-job-start", "uptime": 14,
                                "current": True, "window": 54})
            path.write_text("not JSON\n" + event[:20])
            with path.open() as reader:
                partial, evidence = selection_preparation_start(reader, "")
                self.assertIsNone(evidence)
                with path.open("a") as writer:
                    writer.write(event[20:] + "\n")
                partial, evidence = selection_preparation_start(reader, partial)
            self.assertEqual(partial, "")
            self.assertEqual(evidence["selectionStartUptime"], 14)
            self.assertEqual(evidence["selectionWindow"], 54)

    def test_queue_watchdog_correlates_both_session_and_revision_without_mixing_clocks(self):
        pending = {}
        created = {"phase": "desktop-read-task-created", "readSession": "feed-a", "requestRevision": 1,
                   "dispatching": True, "taskCreatedUptime": 100, "creatorPriority": 25}
        with patch("run.time.monotonic", return_value=10):
            observe_directory_task(dict(created, dispatching=False), pending)
            self.assertFalse(pending)
            observe_directory_task(created, pending)
            observe_directory_task(dict(created, readSession="feed-b"), pending)
        with patch("run.time.monotonic", return_value=10.1):
            observe_directory_task(created, pending)  # Duplicate creation cannot postpone the threshold.
            observe_directory_task({"phase": "desktop-read-task-started", "readSession": "feed-a",
                                    "requestRevision": 2, "taskStartedUptime": 101}, pending)
        self.assertIsNone(delayed_directory_task(pending, 10.24))
        delayed = delayed_directory_task(pending, 10.25)
        self.assertEqual(delayed["readSession"], "feed-a")
        self.assertEqual(delayed["pendingForObservedMS"], 250)
        with patch("run.time.monotonic", return_value=10.3):
            observe_directory_task({"phase": "desktop-read-task-started", "readSession": "feed-b",
                                    "requestRevision": 1, "taskStartedUptime": 102}, pending)
        self.assertIs(delayed_directory_task(pending, 10.4), delayed)
        with patch("run.time.monotonic", return_value=10.5):
            observe_directory_task({"phase": "desktop-read-task-started", "readSession": "feed-a",
                                    "requestRevision": 1, "taskStartedUptime": 103, "taskPriority": 25}, pending)
        self.assertFalse(pending)
        self.assertEqual(delayed["taskQueueMS"], 3000)
        self.assertEqual(delayed["taskStartedObservedMonotonic"], 10.5)
        self.assertEqual(delayed["taskStartPriority"], 25)

    def test_trace_reader_consumes_task_events_after_selection_and_waits_for_complete_start_line(self):
        pending = {}
        selection = {"event": "independentStageProduct", "phase": "group-job-start", "uptime": 11}
        created = {"event": "independentStageProduct", "phase": "desktop-read-task-created", "readSession": "feed",
                   "requestRevision": 1, "taskCreatedUptime": 12, "dispatching": True}
        started = json.dumps({"event": "independentStageProduct", "phase": "desktop-read-task-started",
                              "readSession": "feed", "requestRevision": 1, "taskStartedUptime": 13})
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "host.stderr.log"
            path.write_text(json.dumps(selection) + "\n" + json.dumps(created) + "\n" + started[:30])
            with path.open() as reader:
                partial, evidence = selection_preparation_start(reader, "", lambda event: observe_directory_task(event, pending))
                self.assertEqual(evidence["selectionStartUptime"], 11)
                self.assertEqual(len(pending), 1)
                with path.open("a") as writer:
                    writer.write(started[30:] + "\n")
                partial, evidence = selection_preparation_start(reader, partial, lambda event: observe_directory_task(event, pending))
                self.assertEqual(partial, "")
                self.assertIsNone(evidence)
                self.assertFalse(pending)

    def test_capture_completion_is_observed_from_a_complete_marker_not_process_reaping(self):
        report = {"reapedMonotonic": 90}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "sample.stderr.log"
            path.write_text("Sampling process 123 for 3 seconds\nSampling completed, processing")
            with path.open() as reader:
                with patch("run.time.monotonic", return_value=20):
                    partial = observe_capture_markers(reader, "", report)
                self.assertEqual(report["captureStartObservedMonotonic"], 20)
                self.assertNotIn("captureCompletionObservedMonotonic", report)
                with path.open("a") as writer:
                    writer.write(" symbols...\n")
                with patch("run.time.monotonic", return_value=30):
                    partial = observe_capture_markers(reader, partial, report)
                self.assertEqual(partial, "")
                self.assertEqual(report["captureCompletionObservedMonotonic"], 30)
                self.assertEqual(report["reapedMonotonic"], 90)

    def test_queued_read_gets_one_late_capture_after_completion_while_original_process_is_alive(self):
        result, _, press, selection, calls, late = self.run_sampled_host(True, mode="queue")
        self.assertEqual(result["exit"], 0)
        self.assertEqual(late["status"], "COMPLETE")
        self.assertNotIn("sharedWith", late)
        self.assertEqual(late["trigger"], "directoryReadQueuedAtLeast250MS")
        task = late["queueObservation"]
        self.assertEqual((task["readSession"], task["requestRevision"]), ("first-feed", 7))
        self.assertGreaterEqual(task["pendingForObservedMS"], 250)
        self.assertGreater(task["taskStartedUptime"], task["taskCreatedUptime"])
        self.assertLessEqual(selection["captureCompletionObservedMonotonic"], late["sampleLaunchMonotonic"])
        self.assertEqual(press["sampleFile"], selection["sampleFile"])
        self.assertEqual(len(calls), 3)
        self.assertEqual(sum(Path(call[-1]).name == "host-read-queue-main-thread.sample.txt" for call in calls), 1)

    def test_started_read_cancels_late_capture_while_original_sampling_continues(self):
        result, _, _, _, calls, late = self.run_sampled_host(True, mode="queue-resolved")
        self.assertEqual(result["exit"], 0)
        self.assertEqual(late["status"], "NOT_RUN")
        self.assertEqual(late["reason"], "queuedReadStartedBeforeAdditionalSample")
        self.assertIn("taskStartedUptime", late["queueObservation"])
        self.assertEqual(len(calls), 2)

    def test_cli_sampling_opt_out_reaches_runtime_and_default_stays_enabled(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive = root / "engine.a"
            archive.touch()
            for disabled, scenario, policy in ((False, "full", "diagnostic"), (True, "full", "diagnostic"),
                                               (True, "switching", "diagnostic"), (True, "switching", "production")):
                output = root / (("disabled-" if disabled else "enabled-") + scenario + "-" + policy)
                argv = ["run.py", str(output), "--scope", "runtime", "--archive", str(archive),
                        "--product-host", str(root / "Nearpane.app")]
                if disabled:
                    argv.append("--no-host-sampling")
                if scenario == "switching": argv += ["--product-scenario", "switching"]
                if policy == "production": argv += ["--trace-policy", policy]
                receipt = dict.fromkeys(SYSTEM_CHECKS, "PASS")
                receipt.update(status="PASS", R4ProductPath="PASS", productReceipt={
                    "sameProfileRestart": "PASS",
                    "hostCrashReceipt": {"status": "PASS", "cleanup": True,
                                         "restartReceipt": {"status": "PASS", "cleanup": True}},
                    "lifecycleReceipt": {"status": "PRODUCT_LIFECYCLE_PASS", "actualR4Inputs": 9, "cleanup": True}})
                if scenario == "switching":
                    receipt = {"status": "PASS", "R4ProductPath": "MEASUREMENT_COMPLETE"}
                with patch.object(sys, "argv", argv), patch("run.platform.system", return_value="Darwin"), \
                        patch("run.os.umask"), patch("run.select_toolchain", return_value={"status": "AVAILABLE"}), \
                        patch("run.subprocess.check_output", return_value="fixture-revision\n"), \
                        patch("run.runtime_checks", return_value=receipt) as runtime, \
                        patch("builtins.print"):
                    self.assertEqual(main(), 1 if scenario == "switching" else 0)
                self.assertEqual(runtime.call_args.kwargs["host_sampling"], not disabled)
                self.assertEqual(runtime.call_args.kwargs["product_scenario"], scenario)
                self.assertEqual(runtime.call_args.kwargs["trace_policy"], policy)
                receipt = json.loads((output / "summary.json").read_text())
                self.assertEqual(receipt["hostSampling"], "disabledByRequest" if disabled else "enabled")
                self.assertEqual(receipt["productScenario"], scenario)
                self.assertEqual(receipt["tracePolicy"], policy)

    def test_switching_receipt_cannot_launch_crash_or_lifecycle_or_claim_full_pass(self):
        apps = {name: {"executable": name} for name in ("FixtureA", "FixtureB", "Controller", "SplitViewHelper")}
        for change, status in (({}, "MEASUREMENT_COMPLETE"), ({"status": "FAIL", "reason": "focus"}, "FAIL"),
                               ({"status": "PRODUCT_R4_PASS"}, "UNKNOWN"), ({"nonce": "wrong"}, "UNKNOWN"),
                               ({"purpose": "lifecycle"}, "UNKNOWN"), ({"productScenario": "full"}, "UNKNOWN"),
                               ({"cleanup": False}, "UNKNOWN"), ({"qualificationGranted": True}, "UNKNOWN")):
            with self.subTest(change=change), tempfile.TemporaryDirectory() as temporary:
                directory = Path(temporary) / "runtime"
                pids = iter((601, 602))
                commands = []
                def execute_product(command, out, name, env, *args, **kwargs):
                    commands.append(name)
                    if name == "engine":
                        config = json.loads((out / "config.json").read_text())
                        (out / "engine-result.json").write_text(json.dumps({"cleanup": True, "nonce": config["nonce"]}))
                    else:
                        self.assertEqual(name, "product")
                        config = json.loads(Path(command[-1]).read_text())
                        self.assertEqual(config["productScenario"], "switching")
                        receipt = dict(status="MEASUREMENT_COMPLETE", cleanup=True, nonce=config["nonce"], purpose="product",
                                       productScenario="switching", qualificationGranted=False, actualR4Inputs=4, foreignWindowReadback=True)
                        receipt.update(change)
                        (Path(config["output"]) / "product-result.json").write_text(json.dumps(receipt))
                    return {"status": "PASS", "exit": 0}
                def fixture(directory, child, nonce, count):
                    return {"pid": child.pid, "birth": 1, "windows": [{"number": index + 1} for index in range(count)]}
                with patch("run.build", return_value=apps), patch("run.wait_fixture", side_effect=fixture), \
                        patch("run.close_fixture", return_value={"exit": 0}), patch("run.candidate_copy", return_value="host"), \
                        patch("run.execute", side_effect=execute_product), \
                        patch("run.subprocess.Popen", side_effect=lambda *a, **k: type("Fixture", (), {"pid": next(pids)})()), \
                        patch("run.run_host_crash") as crash:
                    result = runtime_checks(directory, {}, Path(temporary) / "engine.a", "host", 1, "revision",
                                            host_sampling=False, product_scenario="switching")
                crash.assert_not_called()
                self.assertEqual(commands, ["engine", "product"])
                self.assertEqual(result["productReceipt"]["status"], status)
                self.assertEqual(result["productReceipt"]["hostCrashRecovery"], "NOT_RUN")
                self.assertEqual(result["productReceipt"]["lifecycleReceipt"]["reason"], "switchingMeasurementOnly")
                self.assertEqual(result["overall"], "INCOMPLETE")
                self.assertFalse(result["qualificationGranted"])
                if status == "FAIL": self.assertEqual(result["productReceipt"]["reason"], "focus")

    def test_disabled_sampling_runs_the_product_command_and_records_explicit_disabled_receipts(self):
        self.run_unsampled_product("diagnostic")

    def test_production_trace_policy_reaches_the_real_child_without_either_inherited_trace_variable(self):
        self.run_unsampled_product("production")

    def test_unknown_trace_policy_cannot_build_or_launch_native_tools(self):
        with tempfile.TemporaryDirectory() as directory, patch("run.build") as build:
            output = Path(directory) / "runtime"
            with self.assertRaisesRegex(ValueError, "unknownTracePolicy"):
                runtime_checks(output, {}, Path(directory) / "engine.a", "host", 3, "revision", trace_policy="off")
            self.assertFalse(output.exists())
            build.assert_not_called()

    def run_unsampled_product(self, trace_policy):
        real_popen = subprocess.Popen
        product_sampling = []
        fixture_pids = iter((601, 602))
        original_env = {"NP_SPACES_LAUNCH_TRACE": "inherited", "NP_SPACES_TOPOLOGY_TRACE": "0", "UNCHANGED": "kept"}
        expected_trace = {"NP_SPACES_LAUNCH_TRACE": "1", "NP_SPACES_TOPOLOGY_TRACE": "1"} if trace_policy == "diagnostic" else {}

        def check_environment(env):
            self.assertEqual({key: env[key] for key in expected_names if key in env}, expected_trace)
            self.assertEqual(env["UNCHANGED"], "kept")

        expected_names = ("NP_SPACES_LAUNCH_TRACE", "NP_SPACES_TOPOLOGY_TRACE")

        def popen(command, **kwargs):
            self.assertNotEqual(str(command[0]), "/usr/bin/sample")
            if command[0] in ("fixture-a", "fixture-b"):
                check_environment(kwargs["env"])
                return type("Fixture", (), {"pid": next(fixture_pids)})()
            return real_popen(command, **kwargs)

        def prepared_fixture(directory, child, nonce, count):
            return {"pid": child.pid, "birth": 1, "windows": [{"number": index + 1} for index in range(count)]}

        def run_process(command, out, name, env, *args, **kwargs):
            check_environment(env)
            if name == "engine":
                config = json.loads((out / "config.json").read_text())
                (out / "engine-result.json").write_text(json.dumps({"status": "PASS", "cleanup": True, "nonce": config["nonce"]}))
                return {"status": "PASS"}
            self.assertEqual(name, "product")
            product_sampling.append(kwargs["sample_host"])
            self.assertIsNone(kwargs["idle_resources"])
            return execute(command, out, name, env, *args, **kwargs)

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            host = root / "controlled-product"
            host.write_text("#!" + sys.executable + "\n" + """
from pathlib import Path
import json, os, sys
config = json.loads(Path(sys.argv[-1]).read_text())
output = Path(config['output'])
(output / 'product-action-ran').write_text('controlled action executed')
(output / 'product-result.json').write_text(json.dumps({'status': 'FAIL', 'cleanup': True,
    'nonce': config['nonce'], 'reason': 'controlledProductActionCompleted',
    'traceSeen': {key: os.environ[key] for key in ('NP_SPACES_LAUNCH_TRACE', 'NP_SPACES_TOPOLOGY_TRACE') if key in os.environ},
    'unrelatedEnvironment': os.environ['UNCHANGED']}))
""")
            host.chmod(0o700)
            apps = {name: {"executable": executable} for name, executable in
                    (("FixtureA", "fixture-a"), ("FixtureB", "fixture-b"),
                     ("Controller", "controller"), ("SplitViewHelper", "split-helper"))}
            with patch("run.build", return_value=apps), patch("run.wait_fixture", side_effect=prepared_fixture), \
                    patch("run.close_fixture", return_value={"exit": 0}), patch("run.candidate_copy", return_value=host), \
                    patch("run.execute", side_effect=run_process), patch("run.subprocess.Popen", side_effect=popen):
                options = {} if trace_policy == "diagnostic" else {"trace_policy": trace_policy}
                result = runtime_checks(root / "runtime", original_env, root / "engine.a", host, 1, "fixture-revision",
                                        host_sampling=False, **options)
            self.assertEqual(product_sampling, [None])
            self.assertTrue((root / "runtime/product/product-action-ran").is_file())
            self.assertEqual(result["hostSampling"], "disabledByRequest")
            self.assertEqual(result["productReceipt"]["reason"], "controlledProductActionCompleted")
            self.assertEqual(result["productReceipt"]["hostSampling"], "disabledByRequest")
            self.assertEqual(result["tracePolicy"], trace_policy)
            self.assertEqual(result["traceEnvironment"], expected_trace)
            self.assertEqual(result["productReceipt"]["traceSeen"], expected_trace)
            self.assertEqual(result["productReceipt"]["unrelatedEnvironment"], "kept")
            self.assertEqual(result["productReceipt"]["status"], "FAIL")
            self.assertFalse(result["qualificationGranted"])
            self.assertEqual(original_env, {"NP_SPACES_LAUNCH_TRACE": "inherited", "NP_SPACES_TOPOLOGY_TRACE": "0", "UNCHANGED": "kept"})
            receipts = list((root / "runtime/product").glob("host-*-sample.json"))
            self.assertEqual(len(receipts), 4)
            for path in receipts:
                receipt = json.loads(path.read_text())
                self.assertEqual((receipt["status"], receipt["reason"]), ("NOT_RUN", "diagnosticsDisabled"))
            self.assertFalse(list((root / "runtime/product").glob("*.sample.txt")))

    def run_sampled_host(self, request_press, mode="selection-first"):
        # The Host waits for observable diagnostic files rather than a scheduling
        # delay; only /usr/bin/sample is substituted on non-macOS test hosts.
        observer = """
from pathlib import Path
import json, os, sys, time
output = Path(sys.argv[1])
(output / 'config.json').write_text(json.dumps({'nonce': 'fixture'}))
def wait_for(name):
    deadline = time.monotonic() + 4
    while time.monotonic() < deadline:
        if (output / name).exists():
            return
        time.sleep(.01)
    sys.exit(1)
wait_for('host-startup-main-thread.sample.txt')
if sys.argv[2] != 'no':
    result = output / 'r4-press-first.result.json'
    request = {'schema': 1, 'nonce': 'fixture', 'host': {'pid': os.getpid()}, 'result': str(result)}
    (output / 'r4-press-first.request.json').write_text(json.dumps(request))
    result.touch()  # Production creates this path before discovery, not atomically at completion.
    pressed = time.monotonic()
    event = {'event': 'independentStageProduct', 'phase': 'group-job-start', 'uptime': pressed + .001,
             'window': 54, 'current': True}
    if sys.argv[2] not in ('together', 'press-first-capture-ended'):
        print(json.dumps(event), file=sys.stderr, flush=True)
        wait_for('host-selection-preparation-main-thread.sample.txt')
        assert not (output / 'host-main-thread.sample.txt').exists()
        if sys.argv[2] == 'prior-ended':
            (output / 'prior-sampler-ended').touch()
    result.write_text(json.dumps({'schema': 1, 'nonce': 'fixture', 'status': 'ISSUED', 'issued': True,
                                 'axError': 0, 'inputUptime': pressed, 'uptime': time.monotonic()}))
    if sys.argv[2] == 'together':
        print(json.dumps(event), file=sys.stderr, flush=True)
        (output / 'both-triggers-ready').touch()
    elif sys.argv[2] == 'press-first-capture-ended':
        wait_for('host-main-thread.sample.txt')
        (output / 'finish-capture').touch()
        wait_for('capture-completion-observed')
        event['uptime'] = time.monotonic()
        print(json.dumps(event), file=sys.stderr, flush=True)
        wait_for('host-selection-preparation-main-thread.sample.txt')
    wait_for('press-receipt-observed')
    if sys.argv[2] in ('queue', 'queue-resolved'):
        def task_event(phase, session='first-feed', revision=7):
            event = {'event': 'independentStageProduct', 'phase': 'desktop-read-task-' + phase,
                     'readSession': session, 'requestRevision': revision, 'dispatching': True,
                     'creatorPriority': 25, 'taskPriority': 25}
            event['taskCreatedUptime' if phase == 'created' else 'taskStartedUptime'] = time.monotonic()
            print(json.dumps(event), file=sys.stderr, flush=True)
        task_event('created')
        wait_for('queued-read-overdue')
        if sys.argv[2] == 'queue-resolved':
            task_event('started')
            wait_for('queued-read-start-observed')
        (output / 'finish-capture').touch()
        if sys.argv[2] == 'queue':
            wait_for('host-read-queue-main-thread.sample.txt')
            task_event('started')
            wait_for('queued-read-start-observed')
            task_event('created', 'later-feed', 7)
            wait_for('later-read-created-observed')
            # Let a second queue cross the diagnostic threshold after the first
            # late capture has completed. It must not create another sample.
            time.sleep(.35)
            task_event('started', 'later-feed', 7)
            wait_for('later-read-start-observed')
        wait_for('capture-completion-observed')
else:
    sys.exit(2)
"""
        real_popen = subprocess.Popen
        calls = []
        samplers = []

        class Sampler:
            # A controlled process lifetime makes overlap deterministic. The
            # real Host still writes the receipts and complete stderr events.
            def __init__(self, command, stderr):
                self.path = Path(command[-1])
                self.stderr = stderr
                self.returncode = None
                self.wait_calls = 0
                self.capture_completed = False
                self.stderr.write("Sampling process 123 for 3 seconds\n")
                self.stderr.flush()
                self.path.write_text("sample")
                if self.path.name == "host-read-queue-main-thread.sample.txt":
                    self.complete_capture()

            def complete_capture(self):
                if not self.capture_completed:
                    self.stderr.write("Sampling completed, processing symbols...\n")
                    self.stderr.flush()
                    self.capture_completed = True

            def poll(self):
                if self.path.name == "host-selection-preparation-main-thread.sample.txt" and (self.path.parent / "prior-sampler-ended").exists():
                    self.returncode = 0
                return self.returncode

            def wait(self, timeout):
                self.wait_calls += 1
                self.complete_capture()
                self.returncode = 0
                return 0

        def popen(command, **kwargs):
            if command[0] == "/usr/bin/sample":
                if mode == "press-first-capture-ended" and Path(command[-1]).name == "host-selection-preparation-main-thread.sample.txt":
                    previous = next(s for s in samplers if s.path.name == "host-main-thread.sample.txt")
                    self.assertIsNone(previous.returncode)
                    self.assertTrue(previous.capture_completed)
                if Path(command[-1]).name == "host-read-queue-main-thread.sample.txt":
                    # Completion of acquisition, not process exit, admits the
                    # extra capture. The original is still processing symbols.
                    previous = next(s for s in samplers if s.path.name == "host-selection-preparation-main-thread.sample.txt")
                    self.assertIsNone(previous.returncode)
                    self.assertTrue(previous.capture_completed)
                calls.append(command)
                sampler = Sampler(command, kwargs["stderr"])
                samplers.append(sampler)
                return sampler
            return real_popen(command, **kwargs)

        def observe_press(directory, host_pid, seen):
            if mode == "together" and not (directory / "both-triggers-ready").exists():
                return None
            receipt = confirmed_r4_press(directory, host_pid, seen)
            if receipt is not None:
                (directory / "press-receipt-observed").touch()
            return receipt

        def observe_selection(reader, partial, on_event=None):
            if mode == "together" and not (output / "both-triggers-ready").exists():
                return partial, None
            return selection_preparation_start(reader, partial, on_event)

        def observe_task(event, pending):
            observe_directory_task(event, pending)
            if event.get("phase") == "desktop-read-task-started":
                marker = "later-read-start-observed" if event.get("readSession") == "later-feed" else "queued-read-start-observed"
                (output / marker).touch()
            elif event.get("phase") == "desktop-read-task-created" and event.get("readSession") == "later-feed":
                (output / "later-read-created-observed").touch()

        def observe_delay(pending, now):
            delayed = delayed_directory_task(pending, now)
            if delayed is not None:
                (output / "queued-read-overdue").touch()
            return delayed

        def observe_capture(reader, partial, report):
            # Acquisition completes independently of callers polling process
            # liveness, including after a queued task has already started.
            if (output / "finish-capture").exists():
                next(s for s in samplers if s.path.name == report["sampleFile"]).complete_capture()
            partial = observe_capture_markers(reader, partial, report)
            if report.get("durationSeconds") == 3 and "captureCompletionObservedMonotonic" in report:
                (output / "capture-completion-observed").touch()
            return partial

        with tempfile.TemporaryDirectory() as directory, patch("run.subprocess.Popen", side_effect=popen), \
                patch("run.confirmed_r4_press", side_effect=observe_press), \
                patch("run.selection_preparation_start", side_effect=observe_selection), \
                patch("run.observe_directory_task", side_effect=observe_task), \
                patch("run.delayed_directory_task", side_effect=observe_delay), \
                patch("run.observe_capture_markers", side_effect=observe_capture):
            output = Path(directory)
            result = execute([sys.executable, "-c", observer, directory, mode if request_press else "no"],
                             output, "sampled-host", dict(os.environ), 5, sample_host=output)
            startup = json.loads((output / "host-startup-main-thread-sample.json").read_text())
            press = json.loads((output / "host-main-thread-sample.json").read_text())
            selection = json.loads((output / "host-selection-preparation-main-thread-sample.json").read_text())
            late = json.loads((output / "host-read-queue-main-thread-sample.json").read_text())
            self.assertEqual([sampler.wait_calls for sampler in samplers], [1] * len(samplers))
            for report in (startup, press, selection, late):
                if report["status"] == "COMPLETE":
                    self.assertTrue((output / report["sampleFile"]).is_file())
        return result, startup, press, selection, calls, late

    def test_exited_fixture_is_reaped_while_the_acceptance_host_observes_it(self):
        fixture = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(.1)"])
        observer = """
import os, sys, time
pid = int(sys.argv[1])
deadline = time.monotonic() + 3
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        sys.exit(0)
    time.sleep(.02)
sys.exit(1)
"""
        try:
            with tempfile.TemporaryDirectory() as directory:
                result = execute([sys.executable, "-c", observer, str(fixture.pid)], Path(directory),
                                 "lifecycle-owner-exit", dict(os.environ), 5, reap_children=(fixture,))
                self.assertEqual(result["exit"], 0)
                self.assertEqual(fixture.returncode, 0)
        finally:
            if fixture.poll() is None:
                fixture.terminate()
            fixture.wait(timeout=3)


if __name__ == "__main__":
    unittest.main()
