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


if __name__ == '__main__':
    unittest.main()
