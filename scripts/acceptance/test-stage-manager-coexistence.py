"""Exercise receipt decisions only; no GUI, settings, permissions or subprocesses."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("stage_coexistence", Path(__file__).with_name("stage-manager-coexistence.py"))
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)


class StageManagerReceiptTests(unittest.TestCase):
    def confirmed(self, current, **changes):
        result = dict(status="OK", helperExitCode=0, current=current,
                      pendingStageManagerModalCount=0, readbackConfirmations=2)
        result.update(changes)
        return result

    def test_off_switch_with_pending_introduction_is_not_restored(self):
        self.assertFalse(stage.confirmed_state(self.confirmed(False, pendingStageManagerModalCount=1), False))
        # This is the old artifact's successful-looking restoration receipt.
        self.assertFalse(stage.confirmed_state(dict(status="OK", original=False, current=False, changed=False), False))
        self.assertTrue(stage.confirmed_state(self.confirmed(False), False))

    def test_matching_on_switch_with_pending_introduction_cannot_start_ab(self):
        self.assertFalse(stage.confirmed_state(self.confirmed(True, pendingStageManagerModalCount=1), True))
        self.assertFalse(stage.confirmed_state(self.confirmed(True, pendingStageManagerModalCount=None), True))
        self.assertTrue(stage.confirmed_state(self.confirmed(True), True))

    def test_action_success_never_replaces_real_readback(self):
        self.assertFalse(stage.confirmed_state(self.confirmed(False, switchAction=dict(action="AXPress", axError=0)), True))
        self.assertFalse(stage.confirmed_state(self.confirmed(True, readbackConfirmations=1), True))
        self.assertFalse(stage.confirmed_state(self.confirmed(True, helperExitCode=1), True))
        self.assertFalse(stage.confirmed_state(self.confirmed(True, status="NOT_RUN"), True))


if __name__ == "__main__":
    unittest.main()
