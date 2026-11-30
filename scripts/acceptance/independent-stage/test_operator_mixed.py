import copy
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from operator_desktops import exclusive_activity, receipt
from operator_mixed import OperatorMeasurement, quiet_enrollment, signed_worker_return, prior_mixed_returns


class OperatorMixedTests(unittest.TestCase):
    def test_ordinary_native_dispatch_and_no_intervening_hardware(self):
        readings = {"freshEmptyReads": [{"stageManagerPreference": False}]*2}
        with patch("operator_mixed.enroll", return_value=readings), patch("operator_mixed.time.sleep"):
            with patch("operator_mixed.hardware", side_effect=[(1,), (1,)]):
                self.assertEqual(quiet_enrollment(None, None)[1], (1,))
            with patch("operator_mixed.hardware", side_effect=[(1,), (2,)]):
                with self.assertRaisesRegex(ValueError, "physicalInputChanged"):
                    quiet_enrollment(None, None)
            readings["freshEmptyReads"][0]["stageManagerPreference"] = True
            with patch("operator_mixed.hardware", return_value=(1,)):
                with self.assertRaisesRegex(ValueError, "StageManager"):
                    quiet_enrollment(None, None)

    def test_independent_three_windows_workers_and_two_fixture_exits_required(self):
        result = {"engineReceipt": dict(status="FOREIGN_BASELINE_OBSERVED", cleanup=True, windowWrites=0,setupAXWrites=0,
            fixtureFocusCommands=0,enrolledWindows=[1,2,3], targetEnvironment=dict(exactTarget=True,kernelBuild="26A428",sipEnabled=True),nonce="same"),
            "productReceipt": dict(nonce="same",purpose="product",productScenario="mixedSelection",qualificationGranted=False,
                operatorHostExit=0,cleanup=True,shutdownReturnReadback=dict(confirmed=True),operatorOriginalWorkersReturned=True,
                independentHomeAfterHost=dict(status="INDEPENDENT_READBACK_PASS", nonce="same", windowWrites=0,cleanup=True,observations=[{},{}]),
                operatorProfileReturn=dict(confirmed=True,matchingHostWorkers=[{}])),
            "fixtureCleanup": [dict(command="ownedWindowQuit",exit=0)]*2}
        self.assertTrue(signed_worker_return(result))
        for key, value in [("operatorOriginalWorkersReturned",False), ("nonce","other"), ("operatorHostExit",1),
                           ("independentHomeAfterHost",{}),("operatorProfileReturn",{"confirmed":True,"matchingHostWorkers":[]})]:
            other = copy.deepcopy(result)
            other["productReceipt"][key] = value
            self.assertFalse(signed_worker_return(other))
        result["fixtureCleanup"] = []
        self.assertFalse(signed_worker_return(result))

    def test_owned_home_is_verified_again_before_the_acceptance_host(self):
        item = object.__new__(OperatorMeasurement)
        item.plan, item.nonce, item.hid = {"cohort":{"home":4, "neighbor":5}}, "same", (1,)
        for engine in [dict(nonce="same",ordinaryHome=6),dict(nonce="other",ordinaryHome=4)]:
            with self.assertRaisesRegex(ValueError, "originalPhysicalBaseline"):
                item.before_host(engine, None)

    def test_same_protected_pair_cannot_launch_gesture_and_performance_together(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name).resolve()
            old = os.umask(0o077)
            try:
                receipt(root, "original", {"subject": "test"})
                with exclusive_activity(root):
                    with self.assertRaises(BlockingIOError):
                        with exclusive_activity(root):
                            self.fail("Concurrent access to the same pair")
                with exclusive_activity(root):
                    pass
            finally:
                os.umask(old)

    def test_unreturned_attempt_prevents_gesture_and_operator_release(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            self.assertEqual(prior_mixed_returns(root), [])
            (root/"mixed-start-123.json").write_text("{}")
            with self.assertRaises((OSError, ValueError)):
                prior_mixed_returns(root)


if __name__ == "__main__":
    unittest.main()
