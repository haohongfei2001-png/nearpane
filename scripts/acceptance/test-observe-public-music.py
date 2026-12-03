#!/usr/bin/env python3
"""Package identity regression only; no player, application or helper is run."""
import importlib.util
import json
from pathlib import Path
import plistlib
import stat
import tempfile
import unittest
from unittest.mock import patch
import zipfile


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


class InstalledMusicResourceTests(unittest.TestCase):
    """Real file/ZIP layout; only macOS codesign invocation is mocked offline."""
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.app, self.profile = self.root / 'Nearpane.app', self.root / 'profile'
        self.generation = '11111111-1111-1111-1111-111111111111'
        self.profile.mkdir()
        self.pointer = self.profile / 'profile-index.json'
        self.pointer.write_text(json.dumps({'format': 1, 'active': self.generation}))
        self.module_root = self.profile / 'generations' / self.generation / 'Nearpane/Modules'
        self.module = self.module_root / 'Installed' / observer.LYRICS / 'LyricTile.nearmodule'
        self.media = self.module / 'Contents/Resources/MediaRemote'
        self.framework = self.media / 'MediaRemoteAdapter.framework'
        (self.framework / 'Versions/A').mkdir(parents=True)
        (self.framework / 'Versions/A/MediaRemoteAdapter').write_bytes(b'owned framework fixture')
        (self.framework / 'Versions/Current').symlink_to('A')
        (self.framework / 'MediaRemoteAdapter').symlink_to('Versions/Current/MediaRemoteAdapter')
        (self.media / 'mediaremote-adapter.pl').write_bytes(b'owned adapter fixture')
        (self.media / 'SOURCE.json').write_text('{"repository":"owned fixture"}')
        self.info = self.module / 'Contents/Info.plist'
        self.info.write_bytes(plistlib.dumps({'CFBundleIdentifier': observer.LYRICS_BUNDLE,
            'NearpaneModuleID': observer.LYRICS, 'CFBundleShortVersionString': '0.0.2',
            'NearpaneMinimumHostBuild': 107, 'NearpaneMaximumHostBuild': 107}))
        self.archive = self.app / 'Contents/Resources/BundledModules/Nearpane-0.0.2-107-lyrics.zip'
        self.archive.parent.mkdir(parents=True)
        with zipfile.ZipFile(self.archive, 'w') as packed:
            for path in [self.info, self.media / 'mediaremote-adapter.pl', self.media / 'SOURCE.json',
                         self.framework / 'Versions/A/MediaRemoteAdapter']:
                entry = zipfile.ZipInfo('LyricTile.nearmodule/' + str(path.relative_to(self.module)))
                entry.external_attr = (stat.S_IFREG | 0o644) << 16
                packed.writestr(entry, path.read_bytes())
        self.catalog = self.app / 'Contents/Resources/OfficialModules.json'
        item = dict(id=observer.LYRICS, bundleIdentifier=observer.LYRICS_BUNDLE, bundleName='LyricTile.nearmodule',
                    version='0.0.2', teamID=observer.TEAM, preinstalled=True, minimumHostBuild=107,
                    maximumHostBuild=107, archiveName=self.archive.name, byteCount=self.archive.stat().st_size,
                    sha256=observer.file_sha(self.archive))
        self.catalog.write_text(json.dumps({'format': 1, 'hostBuild': 107, 'modules': [item]}))
        self.receipt = self.module.parent / 'install-receipt.json'
        self.receipt.write_text(json.dumps(dict(format=1, id=observer.LYRICS, version='0.0.2',
                                               archiveSHA256=item['sha256'], installedAt=1)))
        self.signature = patch.object(observer, 'run', return_value='').start()
        self.addCleanup(patch.stopall)

    def bind(self):
        return observer.installed_lyric_resources(self.app, self.profile, self.generation, '0.0.2', 107)

    def test_real_official_layout_and_internal_framework_symlink(self):
        # The Host deliberately has no MediaRemote directory, just the sealed archive.
        self.assertFalse((self.app / 'Contents/Resources/MediaRemote').exists())
        proof = self.bind()
        self.assertEqual(proof['mediaRemoteDirectory'], str(self.media))
        binary = proof['resources']['Contents/Resources/MediaRemote/MediaRemoteAdapter.framework/MediaRemoteAdapter']
        self.assertEqual(binary['resolvedRelativePath'],
                         'Contents/Resources/MediaRemote/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter')
        self.assertEqual(len(proof['resources']), 4)
        calls = [call.args[0] for call in self.signature.call_args_list]
        self.assertEqual([call[-1] for call in calls], [str(self.app), str(self.module)])
        self.assertTrue(all('--deep' in call and '--strict' in call and observer.TEAM in call[-2] for call in calls))
        receipt = json.loads(self.receipt.read_text()); receipt['installedAt'] = 2
        self.receipt.write_text(json.dumps(receipt))
        self.assertNotEqual(self.bind()['installReceiptSHA256'], proof['installReceiptSHA256'])

    def test_wrong_generation_or_removed_module_cannot_reuse_resources(self):
        with self.assertRaisesRegex(ValueError, 'Active profile generation changed'):
            observer.installed_lyric_resources(self.app, self.profile,
                '22222222-2222-2222-2222-222222222222', '0.0.2', 107)
        (self.module_root / (observer.LYRICS + '.removed')).write_text('removed')
        with self.assertRaisesRegex(ValueError, 'marked removed'):
            self.bind()

    def test_installed_receipt_must_match_the_signed_catalog(self):
        original = self.receipt.read_bytes()
        for field, value in [('id', 'another.module'), ('version', '0.0.1'), ('archiveSHA256', '0' * 64)]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'receipt differs'):
                altered = json.loads(original); altered[field] = value
                self.receipt.write_text(json.dumps(altered)); self.bind()
        self.receipt.write_bytes(original)

    def test_resource_or_archive_replacement_is_refused_even_with_signature_stub(self):
        adapter = self.media / 'mediaremote-adapter.pl'; original = adapter.read_bytes()
        adapter.write_bytes(b'replaced resource')
        with self.assertRaisesRegex(ValueError, 'resource differs from the Host-sealed archive'):
            self.bind()
        adapter.write_bytes(original)
        self.archive.write_bytes(self.archive.read_bytes() + b'changed archive')
        with self.assertRaisesRegex(ValueError, 'archive differs from the signed catalog'):
            self.bind()

    def test_framework_link_cannot_escape_the_installed_module(self):
        outside = self.root / 'unrelated-framework'; outside.write_bytes(b'outside')
        entry = self.framework / 'MediaRemoteAdapter'; entry.unlink(); entry.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, 'escapes the installed module'):
            self.bind()

    def test_module_signature_failure_and_ambiguous_catalog_are_not_accepted(self):
        self.signature.side_effect = ['', ValueError('module signature rejected')]
        with self.assertRaisesRegex(ValueError, 'module signature rejected'):
            self.bind()
        self.signature.side_effect = None
        catalog = json.loads(self.catalog.read_text()); catalog['modules'] *= 2
        self.catalog.write_text(json.dumps(catalog))
        with self.assertRaisesRegex(ValueError, 'one official music module'):
            self.bind()


if __name__ == '__main__':
    unittest.main()
