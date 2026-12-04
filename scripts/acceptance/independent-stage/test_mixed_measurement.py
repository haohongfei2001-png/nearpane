import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import run
from mixed_measurement import summarize_mixed
from selection_timing import summarize


def fixture_run():
    identities = {11: 101, 12: 101, 21: 202}
    baseline = {"ordinaryHome": 9, "enrolledWindows": [{"number": w, "pid": pid} for w, pid in identities.items()]}
    product = {"selectionTimingSchema": 1, "groupMergeSplit": "PASS", "yellowButtonRouting": "NOT_RUN", "actualR4Inputs": 7,
               "mixedGroupFixture": {"cycles": 1, "pairGroup": "ab", "singletonGroup": "a1",
                                     "pairWindows": [11, 21], "singletonWindow": 12}, "events": []}
    def rows(visible):
        return [{"number": w, "pid": pid, "onScreen": w in visible, "home": 9, "space": 9 if w in visible else 12,
                 "framePreserved": True, "visibilityMatched": True} for w, pid in identities.items()]
    product["events"].append({"phase": "R4PhysicalBaseline", "uptime": 8, "windows": rows([11, 21])})
    navigation = []
    for idx, (phase, window) in enumerate([("singleton", 12), ("pair", 11), ("otherMember", 21), ("firstMember", 11)]):
        token, step, start = str(idx), "mixedSelection/0/" + phase, 10.0 + idx
        common = {"selection": token, "step": step}
        events = product["events"]
        selected_id = ("native-held-group:" + ("a1" if idx == 0 else "ab") if idx < 2
                       else f"current-desktop-window:{identities[window]}:{window}")
        events.append(dict(common, phase="R4AccessibilityButton", selectedIdentifier=selected_id, newSelection=True, route="externalAXPress",
                           exactMember=idx >= 2, group="a1" if idx == 0 else "ab", window=window, inputUptime=start))
        proofs = []
        for increment in (.1, .2):
            read = {"readStart": start + increment, "readEnd": start + increment + .01,
                    "received": start + increment + .012, "windows": rows([12] if idx == 0 else [11, 21])}
            proofs.append(read)
            events.append(dict(common, phase="R4PhysicalPoll", uptime=start + increment + .013, observation=dict(read, verified=True, focus={
                "verified": True, "frontPID": identities[window], "focusedWindow": window})))
        events.append(dict(common, phase="R4SwitchConfirmed", observations=proofs, uptime=start+.25, pressToDoubleReadMS=230))
        for name, delay in (("selection-accepted", .01), ("dequeue", .02), ("job-finished", .35), ("user-activity-end", .39)):
            navigation.append({"phase": "navigation-" + name, "job": token, "epoch": 3, "uptime": start+delay, "successful": True})
    return product, navigation, baseline


class MixedMeasurementTests(unittest.TestCase):
    def test_natural_fixture_rule_is_explicit_for_latency_and_scoped_for_native_handoff(self):
        self.assertEqual(run.measurement_fixture_layout("mixedSelection"), "automatic")
        self.assertEqual(run.measurement_fixture_layout("mixedSelection", "naturalSize"), "naturalSize")
        self.assertEqual(run.measurement_fixture_layout("nativeSplitHost"), "naturalSize")
        self.assertEqual(run.measurement_fixture_layout("nativeSplitCancel"), "naturalSize")
        self.assertEqual(run.measurement_fixture_layout("full"), "automatic")
        with tempfile.TemporaryDirectory() as temporary, patch.object(run, "build") as build:
            with self.assertRaises(ValueError):
                run.runtime_checks(Path(temporary) / "runtime", {}, Path("archive"), "host", 1, "ref",
                                   product_scenario="full", fixture_layout="naturalSize")
            build.assert_not_called()

    def test_actual_metrics_separate_absent_frames_member_changes_and_retained_jobs(self):
        product, nav, baseline = fixture_run()
        result = summarize_mixed(product, summarize(product, nav), baseline, 1)
        self.assertEqual(result["status"], "OBSERVATIONS_RECORDED")
        self.assertFalse(result["qualificationGranted"])
        self.assertEqual([r["selectedWindow"] for r in result["samples"]], [12, 11, 21, 11])
        members = result["distributionBySelection"]["member"]
        self.assertEqual(members["feedbackPresented"]["available"], 0)
        self.assertEqual(members["firstWindowChangeObserved"]["missing"], {"noWindowStateDifferenceObserved": 2})
        self.assertAlmostEqual(members["jobFinishedMS"]["medianMS"], 350)
        self.assertAlmostEqual(members["retainedWorkFinishedMS"]["medianMS"], 390)
        self.assertAlmostEqual(members["inputQueueWait"]["medianMS"], 10)
        self.assertAlmostEqual(members["exactFocusObserved"]["medianMS"], 113)
        self.assertAlmostEqual(members["targetGroupUsableObserved"]["medianMS"], 113)
        self.assertEqual(result["threeOrMoreMembers"], "NOT_RUN")

    def test_changed_identity_lost_focus_incomplete_job_or_single_read_is_incomplete(self):
        for defect in ("windowOwner", "frontPID", "home", "job", "missingPoll", "member", "groupAsMember", "input"):
            with self.subTest(defect=defect):
                product, nav, baseline = fixture_run()
                events = product["events"]
                if defect == "windowOwner":
                    baseline["enrolledWindows"][2]["pid"] = 101
                elif defect == "frontPID":
                    events[-2]["observation"]["focus"]["frontPID"] = 202
                elif defect == "home":
                    events[-2]["observation"]["windows"][0]["home"] = 12
                elif defect == "job":
                    nav.pop()
                elif defect == "missingPoll":
                    events.pop(-2)
                elif defect == "groupAsMember":
                    events[-4]["selectedIdentifier"] = "native-held-group:ab"
                elif defect == "member":
                    events[-4]["window"] = 21
                else:
                    product["actualR4Inputs"] += 1
                self.assertEqual(summarize_mixed(product, summarize(product, nav), baseline, 1)["status"], "INCOMPLETE")

    def test_runner_needs_original_baseline_independent_home_and_clean_exits(self):
        names = ("FixtureA", "FixtureB", "Controller", "SplitViewHelper", "CIWorkspace")
        apps = {name: {"executable": name} for name in names}
        hosted = {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "haohongfei2001-png/nearpane", "RUNNER_ENVIRONMENT": "github-hosted"}
        for defect in (None, "baseline", "changedNonce", "hostExit", "fullPass", "home", "fixtureExit", "desktopCleanup"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as temporary:
                commands, pids = [], iter((101, 202))
                def workspace(apps, out, env, operation):
                    (out / "ci-workspace-state.json").touch()
                    return {"status": "READY", "cleanup": not (defect == "desktopCleanup" and operation == "cleanup")}
                def execute(args, out, name, env, *params, **kwargs):
                    commands.append(name)
                    config = json.loads(Path(args[-1]).read_text())
                    self.assertEqual(config["engineScenario"], "mixedSelectionBaseline")
                    if name == "engine":
                        receipt = dict(status="FOREIGN_BASELINE_OBSERVED", cleanup=True, nonce=config["nonce"],
                                       qualificationGranted=False, windowWrites=0, fixtureFocusCommands=0,
                                       setupAXWrites=1 if defect == "baseline" else 0)
                        path = out / "engine-result.json"
                    else:
                        self.assertEqual(name, "product")
                        self.assertEqual(config["productScenario"], "mixedSelection")
                        receipt = dict(status="PRODUCT_R4_PASS" if defect == "fullPass" else "MIXED_SELECTION_HOST_RETURNED",
                                       nonce="different" if defect == "changedNonce" else config["nonce"], purpose="product",
                                       productScenario="mixedSelection", qualificationGranted=False, cleanup=True, foreignWindowReadback=True)
                        path = Path(config["output"]) / "product-result.json"
                    path.write_text(json.dumps(receipt))
                    return {"exit": 1 if name == "product" and defect == "hostExit" else 0}
                with patch.object(run, "build", return_value=apps), patch.object(run, "ci_workspace", side_effect=workspace), \
                        patch.object(run.subprocess, "Popen", side_effect=lambda *a, **k: type("Child", (), {"pid": next(pids)})()), \
                        patch.object(run, "wait_fixture", side_effect=lambda d,p,n,c: {"pid": p.pid, "birth": 1, "windows": []}), \
                        patch.object(run, "close_fixture", return_value={"exit": 1 if defect == "fixtureExit" else 0, "command": "ownedWindowQuit"}), \
                        patch.object(run, "execute", side_effect=execute), patch.object(run, "candidate_copy", return_value="host"), \
                        patch.object(run, "readback_configuration", return_value={}), \
                        patch.object(run, "independent_readback", return_value={"status": "INDEPENDENT_READBACK_PASS", "cleanup": defect != "home"}), \
                        patch.object(run, "summarize_mixed", return_value={"status": "OBSERVATIONS_RECORDED"}), \
                        patch.object(run, "run_host_crash") as crash:
                    out = Path(temporary) / "runtime"
                    result = run.runtime_checks(out, hosted, Path("archive"), "host", 1, "ref", host_sampling=False, product_scenario="mixedSelection")
                crash.assert_not_called()
                self.assertEqual(commands, ["engine"] if defect == "baseline" else ["engine", "product"])
                expected = "INCOMPLETE" if defect else "MIXED_SELECTION_COMPLETE"
                self.assertEqual(result["R4ProductPath"], expected)
                self.assertEqual(json.loads((out / "mixed-selection-timing.json").read_text())["status"], expected)
                self.assertFalse(result["qualificationGranted"])
                self.assertEqual(result["overall"], "INCOMPLETE")
