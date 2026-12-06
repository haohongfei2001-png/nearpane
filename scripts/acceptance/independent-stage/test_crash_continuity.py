import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from host_crash import completed_profile, full_product_handoff, independent_readback, readback_configuration, returned_phase_baseline, restart_same_profile, run_host_crash


class CrashContinuityTests(unittest.TestCase):
    @staticmethod
    def normal_return():
        windows = [dict(pid=41 if i<2 else 42, birth=61 if i<2 else 62, number=10+i,
                        executable="/fixture/A" if i<2 else "/fixture/B", frame=[20+200*i,30,180,160]) for i in range(3)]
        topology = [dict(display="original-display", spaces=[dict(id=7, kind=0, current=1, uuid="original-home")])]
        original = dict(nonce="original", ordinaryHome=7, enrolledWindows=windows,
                        originalSpaceInventory=[1,7], originalManagedDesktopTopology=topology)
        actual = copy.deepcopy(original)
        actual["originalSpaceInventory"] = [1,7,44]
        actual["enrolledWindows"][2]["frame"] = [0,31,778,678]
        actual["baselineFinalObservations"] = [dict(originalManagedTopologyRestored=True,
            managedBefore=copy.deepcopy(topology), managedAfter=copy.deepcopy(topology)) for _ in range(2)]
        rows = [dict(row, home=7) for row in actual["enrolledWindows"]]
        observed = [dict(pid=w["pid"],number=w["number"],home=7,space=7,frame=w["frame"],onScreen=True,
                         frameRequired=True,framePreserved=True,homeRequired=True,visibilityMatched=True) for w in rows]
        product = dict(nonce="original", fixtureLayout="automatic", productScenario="full", automaticLayoutReadbackRequired=True,
            shutdownLayoutBaseline=dict(source="twoCurrentPhysicalReads",confirmed=True,windows=rows),
            shutdownReturnReadback=dict(confirmed=True,observations=[dict(windows=copy.deepcopy(observed)) for _ in range(2)]))
        return original, product, actual

    def test_next_owner_uses_returned_layout_and_complete_current_inventory_without_rewriting_initial_raw(self):
        original, product, actual = self.normal_return()
        untouched = copy.deepcopy(original)
        returned = returned_phase_baseline(original, product, actual)
        self.assertEqual(returned["originalSpaceInventory"], [1,7,44])
        self.assertEqual(returned["enrolledWindows"][2]["frame"], [0,31,778,678])
        self.assertEqual(original, untouched)

    def test_independent_return_requires_both_original_managed_snapshots_without_rewriting_raw_inventory(self):
        original, _, _ = self.normal_return()
        request = readback_configuration(original, {}, "Host", "home")
        topology = original["originalManagedDesktopTopology"]
        self.assertEqual(request["originalManagedDesktopTopology"], topology)
        self.assertEqual(request["originalSpaceInventory"], [1, 7])
        for defect in (None, "missing", "flag", "before", "after", "single"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as name:
                pair = [dict(verified=True, managedBefore=copy.deepcopy(topology), managedAfter=copy.deepcopy(topology),
                             originalManagedTopologyRestored=True, observedSpaceInventory=[1, 7, 13],
                             originalInventoryRestored=False) for _ in range(2)]
                if defect == "missing": pair[1].pop("managedAfter")
                elif defect == "flag": pair[1]["originalManagedTopologyRestored"] = False
                elif defect in ("before", "after"):
                    pair[1]["managed" + defect.title()][0]["spaces"][0]["uuid"] = "replacement"
                elif defect == "single": pair.pop()
                receipt = dict(status="INDEPENDENT_READBACK_PASS", nonce=original["nonce"], mode="home",
                               windowWrites=0, observations=pair, cleanup=True)
                def controller(args, **kwargs):
                    Path(args[-1]).write_text(json.dumps(receipt))
                    return Mock(returncode=0)
                with patch("host_crash.subprocess.run", side_effect=controller):
                    result = independent_readback("Controller", request, Path(name), "return", {})
                self.assertEqual(result["status"], "UNKNOWN" if defect else "INDEPENDENT_READBACK_PASS")
                self.assertFalse(result["observations"][0]["originalInventoryRestored"])
                self.assertEqual(result["observations"][0]["observedSpaceInventory"], [1, 7, 13])
        with self.assertRaises(ValueError):
            readback_configuration(dict(original, originalManagedDesktopTopology=None), {}, "Host", "home")

    def test_return_boundary_rejects_changed_home_identity_topology_or_physical_frame(self):
        original, product, actual = self.normal_return()
        for patch in (dict(ordinaryHome=1), dict(originalManagedDesktopTopology=None),
                      dict(baselineFinalObservations=actual["baselineFinalObservations"][:1])):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                returned_phase_baseline(original, product, dict(actual, **patch))
        for key, value in (("birth",99), ("executable","/other"), ("frame",[1,31,700,678])):
            changed = copy.deepcopy(actual); changed["enrolledWindows"][2][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                returned_phase_baseline(original, product, changed)
        changed = copy.deepcopy(actual)
        changed["baselineFinalObservations"][1]["managedAfter"][0]["spaces"][0]["uuid"] = "replacement"
        with self.assertRaises(ValueError): returned_phase_baseline(original, product, changed)
        for field, value in (("space",44), ("onScreen",False), ("frame",[0,31,700,678])):
            changed = copy.deepcopy(product)
            changed["shutdownReturnReadback"]["observations"][1]["windows"][2][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                returned_phase_baseline(original, changed, actual)

    def test_unreleased_empty_worker_space_prevents_baseline_advance_and_next_host(self):
        with tempfile.TemporaryDirectory() as name, patch("host_crash.subprocess.Popen") as spawn, \
                patch("host_crash.observe_foreign_baseline") as observe, \
                patch("host_crash.completed_profile", return_value={"confirmed":False,"failures":["workerTerminalNotReleased"]}):
            root = Path(name)
            result = run_host_crash(root/"Host", "Controller", {"profile":str(root/"profile")}, {}, root/"crash", {}, {}, ())
            spawn.assert_not_called(); observe.assert_not_called()
            self.assertFalse(result["hostKilled"])
            self.assertEqual(result["sameProfileRestart"], "NOT_RUN")

    def test_full_handoff_requires_original_identity_complete_return_and_successful_exit(self):
        config = {"profile": "/accepted/profile", "nonce": "once", "iterations": 1,
                  "fixtures": [{"windows": [{"number": 11}, {"number": 12}]}, {"windows": [{"number": 13}]}]}
        events = [dict(phase="R4SwitchConfirmed", step=f"singletonCycle/{i}", window=n)
                  for i, n in enumerate([11, 12, 13, 11])]
        receipt = dict(config, purpose="product", productScenario="full", qualificationGranted=False,
                       status="PRODUCT_R4_PASS", hostPID=87, hostBirth=91, actualR4Inputs=17, events=events,
                       foreignWindowReadback=True, yellowButtonRouting="PASS", groupMergeSplit="PASS",
                       cleanup=True, stageWindowShutdown={"released": True},
                       shutdownReturnReadback={"confirmed": True, "observations": [{}, {}]})
        self.assertTrue(full_product_handoff(receipt, {"exit": 0}, config))
        for changed in ({"profile": "/empty"}, {"purpose": "hostRestart"}, {"nonce": "other"},
                        {"cleanup": False}, {"yellowButtonRouting": "FAIL"}, {"hostBirth": 0},
                        {"actualR4Inputs": 1}, {"events": []}, {"events": events[:-1]},
                        {"events": events + [events[-1]]}, {"events": [dict(events[0], window=12)] + events[1:]},
                        {"stageWindowShutdown": {"released": False}},
                        {"shutdownReturnReadback": {"confirmed": True, "observations": [{}]}}):
            self.assertFalse(full_product_handoff(dict(receipt, **changed), {"exit": 0}, config))
        self.assertFalse(full_product_handoff(receipt, {"exit": 1}, config))

    def test_missing_normal_journal_never_spawns_crash_host(self):
        with tempfile.TemporaryDirectory() as name, patch("host_crash.subprocess.Popen") as spawn:
            parent = Path(name)
            config = {"profile": str(parent / "product/profile")}
            result = run_host_crash(parent / "NearpaneHost", "Controller", config, {}, parent / "product-crash",
                                    {}, {}, ())
            spawn.assert_not_called()
            self.assertFalse(result["cleanup"])
            self.assertEqual(result["sameProfileRestart"], "NOT_RUN")

    def resumed(self, exit_event=True, original_changed=False):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            profile, phase = root / "product/profile", root / "product-crash"
            profile.mkdir(parents=True)
            phase.mkdir()
            ledger = profile / "stage-visibility-v1.json"
            ledger.write_bytes(b"original")
            single = {"pid": 124, "birth": 81, "windows": [{"number": 2}]}
            config = {"nonce": "nonce", "profile": str(profile), "output": str(phase), "fixtures": [single]}
            fixture = Mock(pid=124)
            fixture.poll.return_value = 0
            home = {}
            def spawn(args, **kwargs):
                actual = json.loads(Path(args[-1]).read_text())
                self.assertEqual((actual["purpose"], actual["profile"]), ("restartLifecycle", str(profile)))
                events = [{"phase": "lifecycleApplicationExited", "pid": 124, "birth": 81,
                           "commandAcknowledged": True, "observations": [{}, {}]}] if exit_event else []
                (phase / "product-result.json").write_text(json.dumps(dict(actual, hostPID=123, hostBirth=45,
                    status="PRODUCT_LIFECYCLE_PASS", qualificationGranted=False, cleanup=True, events=events,
                    sameProfileSelection={"status": "PASS", "hostPID": 123, "hostBirth": 45, "inputs": 1})))
                process = Mock(pid=123, returncode=0)
                process.poll.return_value = 0
                return process
            def observation(_controller, request, *_, **_options):
                home.update(request)
                return request.get("exitedWindow") == 2
            with patch("host_crash.subprocess.Popen", side_effect=spawn) as process, \
                 patch("host_crash.readback_configuration", return_value={}), \
                 patch("host_crash.completed_profile", return_value={"confirmed": True}), \
                 patch("host_crash.confirm_home_and_workers", side_effect=observation):
                result = restart_same_profile("Host", "Controller", config, {}, {}, {}, ledger,
                                              b"changed" if original_changed else b"original", phase, {}, (fixture,))
            return result, process.call_count, home

    def test_single_restarted_child_owns_selection_and_lifecycle(self):
        result, children, home = self.resumed()
        self.assertEqual(children, 1)
        self.assertEqual(result["status"], "PASS")
        self.assertTrue(result["cleanup"])
        self.assertEqual(home["exitedWindow"], 2)

    def test_unacknowledged_exit_cannot_turn_three_originals_into_two(self):
        result, _, home = self.resumed(exit_event=False)
        self.assertNotIn("exitedWindow", home)
        self.assertFalse(result["cleanup"])
        self.assertEqual(result["status"], "UNKNOWN")

    def test_ledger_substitution_prevents_restarted_host_even_if_path_is_identical(self):
        result, children, _ = self.resumed(original_changed=True)
        self.assertEqual(children, 0)
        self.assertFalse(result["originalLedgerUnchanged"])

    def test_unissued_restart_requires_real_return_but_never_qualifies_missing_lifecycle(self):
        for defect in (None, "oldWorkerPending", "oldWorkerIdentity", "hostPair", "externalReturn", "issued", "acceptedInput"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as name:
                root = Path(name)
                profile, phase = root / "product/profile", root / "product-crash"
                support = profile / "Nearpane"
                support.mkdir(parents=True); phase.mkdir()
                ledger = support / "stage-visibility-v1.json"
                ledger.write_bytes(b'{}'); (support / "host-configuration.json").write_bytes(b'{}')
                _, returned, engine = self.normal_return()
                returned = copy.deepcopy(returned)
                for i, sample in enumerate(returned["shutdownReturnReadback"]["observations"]):
                    sample.update(readStart=10+i, readEnd=10.1+i)
                if defect == "hostPair":
                    returned["shutdownReturnReadback"]["observations"][1]["windows"][0]["space"] = 99
                config = dict(nonce="original", profile=str(profile), output=str(phase), fixtures=[
                    dict(pid=41, birth=61, windows=[dict(number=10), dict(number=11)]),
                    dict(pid=42, birth=62, windows=[dict(number=12)])])
                worker = dict(pid=201, birth=301, executable="/original/worker")
                old = dict(pid=201, birth=301, workerExecutable=worker["executable"],
                           hostPID=100, hostBirth=40, hostExecutable=str(root / "Host"))
                if defect == "oldWorkerIdentity": old["birth"] += 1
                proof = dict(confirmed=defect != "oldWorkerPending",
                    failures=["workerTerminalNotReleased"] if defect == "oldWorkerPending" else [], workers=[old],
                    ledgers=[dict(path="profile/Nearpane/stage-visibility-v1.json", sha256="original-ledger")])
                def spawn(args, **kwargs):
                    actual = json.loads(Path(args[-1]).read_text())
                    product = dict(returned, **actual, hostPID=123, hostBirth=45, qualificationGranted=False,
                        status="FAIL", reason="realExternalR4ButtonNotAccepted", cleanup=True,
                        actualR4Inputs=1 if defect == "acceptedInput" else 0,
                        lastExternalR4Press=dict(issued=defect == "issued"),
                        stageWindowShutdown=dict(released=True), events=[])
                    (phase / "product-result.json").write_text(json.dumps(product))
                    child = Mock(pid=123, returncode=0); child.poll.return_value = 0
                    return child
                fixture = Mock(pid=42); fixture.poll.return_value = None
                observed = dict(status="UNKNOWN" if defect == "externalReturn" else "INDEPENDENT_READBACK_PASS",
                                cleanup=defect != "externalReturn")
                with patch("host_crash.subprocess.Popen", side_effect=spawn), \
                     patch("host_crash.profile_return", side_effect=lambda *_: copy.deepcopy(proof)), \
                     patch("host_crash.independent_readback", return_value=observed) as outside:
                    self.assertFalse(completed_profile(config, dict(hostPID=123, hostBirth=45), root / "Host")["confirmed"])
                    result = restart_same_profile(root / "Host", "Controller", config, engine, {}, worker,
                                                  ledger, b'{}', phase, {}, (fixture,))
                self.assertEqual(result["status"], "UNKNOWN")
                self.assertEqual(result["sameProfileSelection"], "UNKNOWN")
                self.assertEqual(result["cleanup"], defect is None)
                self.assertEqual(result["profileReturn"]["matchingHostWorkers"], [])
                if defect in (None, "externalReturn"):
                    self.assertEqual(outside.call_count, 1)
                    self.assertEqual(outside.call_args.args[1]["worker"], worker)
                    self.assertEqual(len(outside.call_args.args[1]["windows"]), 3)
                else:
                    outside.assert_not_called()


if __name__ == "__main__":
    unittest.main()
