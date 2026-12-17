"""Exercise receipt decisions only; no GUI, settings, permissions or subprocesses."""
import importlib.util
import tempfile
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("stage_coexistence", Path(__file__).with_name("stage-manager-coexistence.py"))
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)


class StageManagerReceiptTests(unittest.TestCase):
    def test_expanded_notebook_requires_independent_evidence(self):
        targets = [dict(label="A", pid=42), dict(label="B", pid=43)]
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            samples = []
            for surface in ("main-open", "sidebar-only"):
                for mode in ("join-all", "auxiliary"):
                    for target in targets:
                        name = f"{surface}-{mode}-{target['label']}"
                        (output / (name + ".png")).write_bytes(b"fixture")
                        (output / (name + "-notebook.png")).write_bytes(b"expanded")
                        samples.append(dict(name=name, targetActivated=True, targetPID=target["pid"],
                            frontmostPID=target["pid"], screenshot=name + ".png",
                            expandedNotebook=dict(editorVisible=True, sameForeground=True,
                                windowServerVisible=True, screenshotCaptured=True, clearancePoints=8,
                                clearanceViolations=0, screenshot=name + "-notebook.png",
                                thumbnailFrames=["frame"], clearanceObserved=True)))

            def verify():
                stage.write(output / "native-observations.json",
                            dict(schema=2, status="OBSERVED", sourceCommit="fixture", samples=samples))
                return stage.verify_observations(output, "fixture", targets)

            self.assertEqual(verify(), (8, 8))
            expanded = samples[0]["expandedNotebook"]
            expanded["thumbnailFrames"] = []
            self.assertEqual(verify(), (8, 7))
            expanded["clearanceViolations"] = 1
            with self.assertRaises(RuntimeError):
                verify()
            expanded["clearanceViolations"] = 0
            expanded["editorVisible"] = False
            with self.assertRaises(RuntimeError):
                verify()
            del samples[0]["expandedNotebook"]
            with self.assertRaises(RuntimeError):
                verify()
            for sample in samples:
                sample.pop("expandedNotebook", None)
            stage.write(output / "native-observations.json",
                        dict(schema=1, status="OBSERVED", sourceCommit="fixture", samples=samples))
            self.assertEqual(stage.verify_observations(output, "fixture", targets,
                                                       require_expanded=False), (8, None))
            with self.assertRaises(RuntimeError):
                stage.verify_observations(output, "fixture", targets)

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
