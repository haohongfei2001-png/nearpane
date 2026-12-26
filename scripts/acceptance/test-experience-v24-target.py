#!/usr/bin/env python3
"""Target packaging/identity regressions only; no macOS application is launched."""
import importlib.util
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location('experience_v24', Path(__file__).with_name('experience-v24.py'))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
NONCE = '2b17243c-a45a-4995-bb6d-a8bb382f2ed9'
SOURCE = '1' * 40
PID = 1234


def identity():
    return {
        'nonce': NONCE, 'pid': PID, 'bundleNonce': NONCE, 'sourceRevision': SOURCE,
        'bundleIdentifier': runner.TARGET_BUNDLE_ID,
        'runningApplicationBundleIdentifier': runner.TARGET_BUNDLE_ID,
        'bundleIsApplication': True, 'activationPolicy': 0,
    }


class FullscreenTargetIdentityTests(unittest.TestCase):
    def test_compiler_output_belongs_to_a_regular_nonhost_application_bundle(self):
        calls = []

        def command(arguments, check):
            self.assertTrue(check)
            calls.append(arguments)
            if arguments[:2] == ['xcrun', 'swiftc']:
                Path(arguments[arguments.index('-o') + 1]).write_bytes(b'compiler fixture')

        with tempfile.TemporaryDirectory() as temporary, patch.object(runner.subprocess, 'run', side_effect=command):
            app, binary = runner.build_target_app(Path(temporary), NONCE, SOURCE, '-')
            metadata = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
            self.assertEqual(app.suffix, '.app')
            self.assertEqual(binary, app / 'Contents/MacOS' / metadata['CFBundleExecutable'])
            self.assertEqual(binary.read_bytes(), b'compiler fixture')
            self.assertEqual(metadata['CFBundlePackageType'], 'APPL')
            self.assertEqual(metadata['NSPrincipalClass'], 'NSApplication')
            self.assertFalse(metadata.get('LSUIElement', False))
            self.assertFalse(metadata.get('LSBackgroundOnly', False))
            bundle_id = metadata['CFBundleIdentifier']
            self.assertTrue(bundle_id)
            self.assertFalse(bundle_id.startswith(('com.holdsnow.nearpane', 'org.nearpane.')))
            self.assertEqual(bundle_id, identity()['runningApplicationBundleIdentifier'])
            self.assertEqual(metadata['NearpaneAcceptanceNonce'], NONCE)
            self.assertEqual(metadata['NearpaneAcceptanceSourceRevision'], SOURCE)
            self.assertEqual(calls[-1], ['codesign', '--verify', '--strict', str(app)])

    def test_current_regular_application_identity_is_accepted(self):
        runner.validate_target_identity(identity(), NONCE, SOURCE, PID)

    def test_unidentified_bare_executable_and_host_namespace_are_rejected(self):
        for value in ('absent', '', 'com.holdsnow.nearpane.alpha', 'org.nearpane.fixture'):
            for field in ('bundleIdentifier', 'runningApplicationBundleIdentifier'):
                with self.subTest(field=field, value=value), self.assertRaisesRegex(RuntimeError, field):
                    runner.validate_target_identity(dict(identity(), **{field: value}), NONCE, SOURCE, PID)
        with self.assertRaisesRegex(RuntimeError, 'bundleIsApplication'):
            runner.validate_target_identity(dict(identity(), bundleIsApplication=False), NONCE, SOURCE, PID)

    def test_wrong_session_source_process_or_activation_policy_is_rejected(self):
        for field, value in (
            ('nonce', 'old-session'), ('bundleNonce', 'old-session'), ('sourceRevision', '2' * 40),
            ('pid', PID + 1), ('activationPolicy', 1), ('activationPolicy', False),
            ('bundleIsApplication', 1),
        ):
            with self.subTest(field=field, value=value), self.assertRaisesRegex(RuntimeError, field):
                runner.validate_target_identity(dict(identity(), **{field: value}), NONCE, SOURCE, PID)


class OwnedCaptureRolloverReceiptTests(unittest.TestCase):
    def receipt(self):
        ids = [str(runner.uuid.UUID(int=i)) for i in range(1, 7)]
        events = [{"kind": kind, "type": type_, "window": 42}
                  for type_ in (1, 6, 6, 2) for kind in ("posted", "received")]
        return {"sourceCommit": SOURCE, "status": "PASS", "postedEvents": 24,
                "distinctOriginals": 6, "activeAfterX": False,
                "rounds": [{"shot": i+1, "events": [dict(e) for e in events],
                            "originalID": ident.upper(), "originalSHA256": "a"*64,
                            "originalQualified": True, "trayOrderMatches": True,
                            "width": 144+i*8, "height": 92+i*4,
                            "visibleIDs": ids[max(0, i-3):i+1]}
                           for i, ident in enumerate(ids)]}

    def test_complete_owned_native_receipt(self):
        self.assertEqual(runner.validate_capture_rollover(self.receipt(), SOURCE), "PASS")

    def test_partial_and_not_run_are_explicit_not_pass(self):
        for status in ("PARTIAL", "NOT_RUN"):
            self.assertEqual(runner.validate_capture_rollover(
                {"status": status, "reason": "existing permissions unavailable"}, SOURCE), status)
            with self.assertRaisesRegex(RuntimeError, "reason"):
                runner.validate_capture_rollover({"status": status}, SOURCE)

    def test_hosted_cover_pass_must_prove_same_owned_scope_and_red_green_coordinates(self):
        receipt = self.receipt()
        with self.assertRaisesRegex(RuntimeError, "coverage identity"):
            runner.validate_capture_rollover(receipt, SOURCE, require_hosted_cover=True)
        receipt["hostedCover"] = {"windowID": 51, "level": 101, "frame": "{{0, 0}, {960, 600}}"}
        for round_ in receipt["rounds"]:
            round_["authoredStripeSamplesRGBA"] = [[204,20,31,255],[26,189,38,255]]
        self.assertEqual(runner.validate_capture_rollover(receipt, SOURCE, require_hosted_cover=True), "PASS")
        receipt["rounds"][3]["authoredStripeSamplesRGBA"][0] = [26,189,38,255]
        with self.assertRaisesRegex(RuntimeError, "red/green boundary"):
            runner.validate_capture_rollover(receipt, SOURCE, require_hosted_cover=True)

    def test_pass_cannot_hide_missing_mouse_delivery_original_or_cleanup(self):
        for mutate in (
            lambda r: r.update(sourceCommit="2"*40),
            lambda r: r.update(postedEvents=20),
            lambda r: r.update(activeAfterX=True),
            lambda r: r["rounds"].pop(),
            lambda r: r["rounds"][0]["events"].pop(),
            lambda r: r["rounds"][0]["events"][3].update(window=88),
            lambda r: r["rounds"][0].update(originalQualified=False),
            lambda r: r["rounds"][0].update(originalSHA256="unavailable"),
            lambda r: r["rounds"][0].update(width=0),
            lambda r: r["rounds"][5].update(visibleIDs=[]),
        ):
            with self.subTest(mutate=mutate), self.assertRaisesRegex(RuntimeError, "Incomplete"):
                receipt = self.receipt()
                mutate(receipt)
                runner.validate_capture_rollover(receipt, SOURCE)


class OwnedAdditionalModeReceiptTests(unittest.TestCase):
    def receipt(self):
        colors = [[204, 20, 31, 255], [26, 189, 38, 255], [31, 61, 214, 255], [212, 184, 20, 255]]
        return {"sourceCommit": SOURCE, "cases": [
            {"mode": mode, "status": "PASS", "postedEvents": 2, "receivedEvents": [1, 2],
             "targetWindowID": 17, "overlayWindowID": 16, "activeAfterX": False, "patternMatches": True,
             "expectedPixels": [1280, 800], "observedPixels": [1280, 800], "originalSHA256": "a"*64,
             "originalID": str(runner.uuid.UUID(int=i)),
             "authoredStripeSamplesRGBA": [list(color) for color in colors*2]}
            for i, mode in enumerate(("window", "fullScreen"), 1)
        ] + [{"mode":"fullScreenDisplay", "status":"NOT_RUN", "reason":"Native Space qualified."}]}

    def test_both_actual_modes_and_partial_are_distinct(self):
        receipt = self.receipt()
        self.assertEqual(runner.validate_owned_modes(receipt, SOURCE), {"window": "PASS", "fullScreen": "PASS", "fullScreenDisplay": "NOT_RUN"})
        receipt["cases"][1] = {"mode": "fullScreen", "status": "NOT_RUN", "reason": "Opaque full-display coverage unavailable"}
        self.assertEqual(runner.validate_owned_modes(receipt, SOURCE), {"window": "PASS", "fullScreen": "NOT_RUN", "fullScreenDisplay": "NOT_RUN"})
        receipt["cases"][1] = {"mode": "fullScreen", "status": "PARTIAL", "reason": "Exposure permission changed"}
        self.assertEqual(runner.validate_owned_modes(receipt, SOURCE), {"window": "PASS", "fullScreen": "PARTIAL", "fullScreenDisplay": "NOT_RUN"})

    def test_cursor_level_never_excuses_a_foreign_surface(self):
        receipt = self.receipt()
        case = receipt["cases"][1]
        case.update(cursorHideAccepted=True, coverageDenial={
            "reason": "foreign-surface-before-owned-cover", "identityEvidence": {"atCursorLevel": True}})
        with self.assertRaisesRegex(RuntimeError, "coverage denial"):
            runner.validate_owned_modes(receipt, SOURCE)
        case.update(status="PARTIAL", reason="Lost coverage at exposure")
        self.assertEqual(runner.validate_owned_modes(receipt, SOURCE)["fullScreen"], "PARTIAL")

    def test_display_cover_pass_is_separate_and_requires_exact_owned_identity(self):
        receipt = self.receipt()
        cover = dict(receipt["cases"][1], mode="fullScreenDisplay",
                     hostedCover={"windowID":17,"level":101,"frame":"{{0, 0}, {1280, 800}}"})
        receipt["cases"][2] = cover
        with self.assertRaisesRegex(RuntimeError, "fallback"):
            runner.validate_owned_modes(receipt, SOURCE)
        receipt["cases"][1] = {"mode":"fullScreen","status":"NOT_RUN","reason":"Unknown surface"}
        self.assertEqual(runner.validate_owned_modes(receipt, SOURCE), {
            "window":"PASS","fullScreen":"NOT_RUN","fullScreenDisplay":"PASS"})
        cover["hostedCover"]["level"] = 102
        with self.assertRaisesRegex(RuntimeError, "cover identity"):
            runner.validate_owned_modes(receipt, SOURCE)

    def test_missing_mode_wrong_size_wrong_color_and_unwitnessed_input_rejected(self):
        for mutate in (
            lambda r: r.update(sourceCommit="2"*40),
            lambda r: r["cases"].pop(),
            lambda r: r["cases"][0].update(status="FAIL"),
            lambda r: r["cases"][0].update(receivedEvents=[1]),
            lambda r: r["cases"][0].update(observedPixels=[1281, 800]),
            lambda r: r["cases"][0].update(patternMatches=False),
            lambda r: r["cases"][0]["authoredStripeSamplesRGBA"][2].__setitem__(0, 255),
            lambda r: r["cases"][1].update(activeAfterX=True),
        ):
            with self.subTest(mutate=mutate), self.assertRaises(RuntimeError):
                receipt = self.receipt()
                mutate(receipt)
                runner.validate_owned_modes(receipt, SOURCE)


if __name__ == '__main__':
    unittest.main()
