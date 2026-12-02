import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from host_crash import full_product_handoff, restart_same_profile, run_host_crash


class CrashContinuityTests(unittest.TestCase):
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
            def observation(_controller, request, *_):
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


if __name__ == "__main__":
    unittest.main()
