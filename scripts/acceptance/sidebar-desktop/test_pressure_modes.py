"""Exercise display borrowing and failure propagation without an AppKit session."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import run


class DisplayLoanTests(unittest.TestCase):
    def trial(self, sizes, fail_direction=None, refuse_restore=False):
        modes = [{"id": i + 1, "width": w, "height": h, "pixelWidth": w} for i, (w, h) in enumerate(sizes)]
        current = modes[0]
        visited = []

        def helper(command, **kwargs):
            nonlocal current
            if command[1] == "set":
                selected = next(mode for mode in modes if mode["id"] == int(command[2]))
                if refuse_restore and selected is modes[0]:
                    return json.dumps({"setModeResult": 1})
                current = selected
                return json.dumps({"setModeResult": 0})
            return json.dumps({"currentMode": current, "displayBounds": current, "screenFrame": current,
                               "availableModes": modes})

        def candidate(repo, app, output, direction):
            visited.append((direction, current["width"], current["height"]))
            return 1 if direction == fail_direction else 0

        with tempfile.TemporaryDirectory() as temp, patch.object(run.subprocess, "run"), \
             patch.object(run.subprocess, "check_output", side_effect=helper), \
             patch.object(run, "run_candidate", side_effect=candidate):
            root = Path(temp)
            code = run.pressure_modes(root, root / "donor.app")
            report = json.loads((root / "build/sidebar-pressure-evidence/runner-receipt.json").read_text())
        return code, report, visited

    def test_both_orientations_and_original_mode_readback(self):
        code, report, visited = self.trial([(1024, 768), (1280, 720), (1920, 1080)])
        self.assertEqual(code, 0)
        self.assertTrue(report["restored"])
        self.assertEqual(visited, [("right", 1280, 720), ("left", 1280, 720),
                                   ("crowded", 1280, 720), ("top", 1920, 1080), ("bottom", 1920, 1080)])

    def test_remainder_only_runs_the_three_unfinished_scenarios(self):
        with patch.dict(run.os.environ, {"NEARPANE_SIDEBAR_SCROLL_REMAINDER": "true"}):
            code, report, visited = self.trial([(1024, 768), (1280, 720), (1920, 1080)])
        self.assertEqual(code, 0)
        self.assertEqual([direction for direction, _, _ in visited], ["left", "crowded", "top"])
        self.assertEqual(report["scope"], "left-crowded-top-remainder")
        self.assertTrue(report["restored"])

    def test_missing_vertical_mode_keeps_horizontal_result(self):
        code, report, visited = self.trial([(1024, 768), (1920, 1080)])
        self.assertEqual(code, 1)
        self.assertTrue(report["restored"])
        self.assertEqual(visited, [("top", 1920, 1080), ("bottom", 1920, 1080)])
        self.assertEqual(report["directions"]["right"]["status"], "FAIL")

    def test_child_failure_keeps_the_other_observation_and_restores(self):
        code, report, visited = self.trial([(1024, 768), (1280, 720), (1920, 1080)], "right")
        self.assertEqual(code, 1)
        self.assertTrue(report["restored"])
        self.assertEqual(len(visited), 5)
        self.assertEqual(report["directions"]["left"]["status"], "PASS")
        self.assertEqual(report["directions"]["crowded"]["status"], "PASS")
        self.assertEqual(report["directions"]["bottom"]["status"], "PASS")

    def test_unverified_restoration_fails_even_if_both_samples_pass(self):
        code, report, _ = self.trial([(1024, 768), (1280, 720), (1920, 1080)], refuse_restore=True)
        self.assertEqual(code, 1)
        self.assertFalse(report["restored"])
        self.assertIn("restoreError", report)


class WorkspaceLoanTests(unittest.TestCase):
    def trial(self, *, has_uuid=True, prepare_timeout=False, cleanup_proven=True, controls_pass=True):
        calls = []

        def helper(command, **kwargs):
            operation = command[1]
            if operation == "-B":
                return subprocess.CompletedProcess(command, 0)
            calls.append(operation)
            if operation == "prepare":
                Path(command[2]).touch()
                if prepare_timeout:
                    raise subprocess.TimeoutExpired(command, 90)
                record = {"status": "READY", "currentHasSystemUUID": has_uuid}
            else:
                record = {"status": "READY", "cleanup": cleanup_proven}
            return subprocess.CompletedProcess(command, 0, json.dumps(record), "")

        def controls(root, candidate):
            calls.append("controls")
            (root / "build/sidebar-pressure-evidence/runner-receipt.json").write_text(
                json.dumps({"status": "PASS" if controls_pass else "FAIL", "directions": {}}))
            return 0 if controls_pass else 1

        with tempfile.TemporaryDirectory() as directory, patch.object(run.subprocess, "run", side_effect=helper), \
                patch.object(run, "pressure_modes", side_effect=controls):
            root = Path(directory)
            code = run.pressure_workspace(root, root / "donor.app")
            receipt = json.loads((root / "build/sidebar-pressure-evidence/runner-receipt.json").read_text())
            with self.assertRaisesRegex(ValueError, "earlier desktop loan"):
                run.pressure_workspace(root, root / "donor.app")
        return code, receipt, calls

    def test_confirmed_original_desktop_restored_after_controls(self):
        code, report, calls = self.trial()
        self.assertEqual((code, calls), (0, ["prepare", "controls", "cleanup"]))
        self.assertTrue(report["workspace"]["restored"])

    def test_refused_identity_and_interrupted_prepare_restore_before_controls(self):
        for kwargs in ({"has_uuid": False}, {"prepare_timeout": True}):
            with self.subTest(kwargs=kwargs):
                code, report, calls = self.trial(**kwargs)
                self.assertEqual((code, calls), (1, ["prepare", "cleanup"]))
                self.assertEqual(report["displayAndControlsStatus"], "NOT_RUN")
                self.assertTrue(report["workspace"]["restored"])

    def test_unproven_cleanup_overrides_pass_and_failed_controls_require_cleanup(self):
        code, report, _ = self.trial(cleanup_proven=False)
        self.assertEqual((code, report["status"], report["displayAndControlsStatus"]), (1, "FAIL", "PASS"))
        code, report, calls = self.trial(controls_pass=False)
        self.assertEqual((code, calls[-1], report["status"]), (1, "cleanup", "FAIL"))


if __name__ == "__main__":
    unittest.main()
