#!/usr/bin/env python3
"""Package identity regression only; no player, application or helper is run."""
import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location('music_observer', Path(__file__).with_name('observe-public-music.py'))
observer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(observer)
SOURCE = '1' * 40


def info(version='0.0.2', build=107):
    return {'CFBundleIdentifier': 'com.holdsnow.nearpane.alpha', 'CFBundleShortVersionString': version,
            'CFBundleVersion': str(build), 'NearpaneSourceRevision': SOURCE,
            'NearpaneSourceState': 'clean', 'CFBundleExecutable': 'NearpaneHost'}


class PublicMusicIdentityTests(unittest.TestCase):
    def test_existing_reviewed_packages_and_explicit_107_are_recognized(self):
        for version, build in [('0.0.1', 103), ('0.0.1', 104), ('0.0.1', 105), ('0.0.2', 107)]:
            with self.subTest(version=version, build=build):
                observer.validate_package_identity(info(version, build), version, build, SOURCE)

    def test_107_cannot_be_misreported_as_105_or_001(self):
        for version, build in [('0.0.1', 105), ('0.0.1', 107), ('0.0.2', 105), ('0.0.2', 106), ('0.0.2', 108)]:
            with self.subTest(version=version, build=build), self.assertRaises(ValueError):
                observer.validate_package_identity(info(), version, build, SOURCE)

    def test_package_version_build_and_bundle_identity_must_match(self):
        for field, value in [('CFBundleShortVersionString', '0.0.1'), ('CFBundleVersion', '105'),
                             ('CFBundleIdentifier', 'com.holdsnow.nearpane.host')]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'Expected public Nearpane 0.0.2'):
                package = info()
                package[field] = value
                observer.validate_package_identity(package, '0.0.2', 107, SOURCE)

    def test_source_and_clean_state_remain_required(self):
        for field, value in [('NearpaneSourceRevision', '2' * 40), ('NearpaneSourceState', 'dirty')]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'Public packaged source identity mismatch'):
                package = info()
                package[field] = value
                observer.validate_package_identity(package, '0.0.2', 107, SOURCE)

    def test_executable_identity_remains_required(self):
        package = info()
        package['CFBundleExecutable'] = 'OtherHost'
        with self.assertRaisesRegex(ValueError, 'Unexpected public executable'):
            observer.validate_package_identity(package, '0.0.2', 107, SOURCE)


if __name__ == '__main__':
    unittest.main()
