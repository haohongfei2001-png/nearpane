#!/usr/bin/env python3
"""Offline failure gates for feed preparation. No real keys, signing or publication."""
import base64
import copy
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

spec = importlib.util.spec_from_file_location('update_appcast', Path(__file__).with_name('prepare-update-appcast.py'))
appcast = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appcast)


def public_metadata():
    name = f'Nearpane-{appcast.release.VERSION}-{appcast.release.BUILD}-arm64.zip'
    expected = {'sha256': hashlib.sha256(b'accepted archive').hexdigest(), 'byteCount': len(b'accepted archive')}
    asset = {'id': 123, 'name': name, 'state': 'uploaded', 'size': expected['byteCount'],
             'digest': 'sha256:' + expected['sha256'], 'browser_download_url': appcast.PUBLIC_BASE + '/' + name}
    metadata = {'id': 456, 'draft': False, 'prerelease': False, 'tag_name': appcast.release.TAG,
                'target_commitish': 'b' * 40, 'published_at': '2026-11-29T00:00:00Z',
                'html_url': 'https://github.com/' + appcast.REPOSITORY + '/releases/tag/' + appcast.release.TAG,
                'assets': [asset]}
    return metadata, expected, {'type': 'commit', 'sha': 'b' * 40}


class AppcastGates(unittest.TestCase):
    def test_beta_release_must_remain_prerelease(self):
        metadata, expected, tag = public_metadata()
        with patch.object(appcast.release, 'R4', True):
            with self.assertRaises(ValueError):
                appcast.validate_public_release(metadata, expected, 'b' * 40, tag)
            metadata['prerelease'] = True
            self.assertEqual(appcast.validate_public_release(metadata, expected, 'b' * 40, tag), metadata['assets'][0])

    def test_public_release_requires_exact_non_draft_source_and_asset(self):
        metadata, expected, tag = public_metadata()
        self.assertEqual(appcast.validate_public_release(metadata, expected, 'b' * 40, tag), metadata['assets'][0])
        changes = (
            lambda m, t: m.update(draft=True), lambda m, t: m.update(prerelease=True),
            lambda m, t: m.update(target_commitish='main'), lambda m, t: t.update(sha='c' * 40),
            lambda m, t: m.update(published_at=None),
            lambda m, t: m['assets'].append(copy.deepcopy(m['assets'][0])),
            lambda m, t: m['assets'][0].update(digest='sha256:' + 'd' * 64),
            lambda m, t: m['assets'][0].update(browser_download_url='https://example.org/other.zip'),
            lambda m, t: m['assets'][0].update(size=expected['byteCount'] + 1),
        )
        for change in changes:
            altered, reference = copy.deepcopy((metadata, tag)); change(altered, reference)
            with self.assertRaises(ValueError):
                appcast.validate_public_release(altered, expected, 'b' * 40, reference)

    def test_anonymous_readback_rejects_changed_bytes_even_when_github_metadata_matches(self):
        metadata, expected, tag = public_metadata()
        class Download(io.BytesIO):
            url = 'https://release-assets.githubusercontent.com/accepted.zip'
        for payload, accepted in ((b'accepted archive', True), (b'changed artifact', False), (b'too short', False)):
            with patch.object(appcast, 'github_json', side_effect=[metadata, {'object': tag}]), \
                    patch.object(appcast, 'request', return_value=Download(payload)):
                if accepted:
                    receipt = appcast.public_host_asset({'sourceRevision': 'b' * 40}, expected)
                    self.assertEqual(receipt['sha256'], expected['sha256'])
                else:
                    with self.assertRaises(ValueError):
                        appcast.public_host_asset({'sourceRevision': 'b' * 40}, expected)

    def test_tool_directory_must_match_the_pinned_tar_member_bytes(self):
        channel = appcast.runtime.load_channel_config()
        with tempfile.TemporaryDirectory() as work:
            root = Path(work); tools = root / 'bin'; tools.mkdir()
            archive = root / 'tools.tar.xz'
            with tarfile.open(archive, 'w:xz') as package:
                for name in ('generate_keys', 'sign_update', 'generate_appcast'):
                    file = tools / name; file.write_bytes(('original ' + name).encode()); file.chmod(0o755)
                    package.add(file, arcname='bin/' + name)
            with patch.multiple(appcast, TOOLS_BYTES=archive.stat().st_size, TOOLS_SHA256=appcast.sha(archive)), \
                    patch.object(appcast, 'run_tool', return_value=channel['ed25519PublicKey']) as command:
                appcast.verify_tools(tools, archive, channel)
                command.assert_called_once_with(tools, 'generate_keys', '--account', channel['keychainAccount'], '-p')
                (tools / 'sign_update').write_bytes(b'replaced after extraction')
                with self.assertRaisesRegex(ValueError, 'differs from pinned archive'):
                    appcast.verify_tools(tools, archive, channel)
                self.assertEqual(command.call_count, 1)

    def test_hold_feed_cannot_contain_an_enclosure_or_candidate(self):
        with tempfile.TemporaryDirectory() as work:
            feed = Path(work) / 'appcast.xml'
            feed.write_text('<rss version="2.0"><channel><title>Nearpane</title></channel></rss>')
            self.assertIsNone(appcast.validate_feed(feed))
            for content in ('<item/>', '<enclosure url="https://example.org/unsigned.zip"/>'):
                feed.write_text('<rss version="2.0"><channel>' + content + '</channel></rss>')
                with self.assertRaises(ValueError): appcast.validate_feed(feed)
            feed.write_text('<!DOCTYPE rss [<!ENTITY x "untrusted">]><rss version="2.0"><channel/></rss>')
            with self.assertRaises(ValueError): appcast.validate_feed(feed)

    def test_generated_item_must_match_the_frozen_public_host(self):
        metadata, expected, _ = public_metadata()
        public = dict(expected, url=metadata['assets'][0]['browser_download_url'])
        signature = base64.b64encode(bytes(range(64))).decode()
        xml = (f'<rss version="2.0" xmlns:sparkle="{appcast.SPARKLE_NS}"><channel><item>'
               f'<sparkle:version>{appcast.release.BUILD}</sparkle:version><sparkle:shortVersionString>{appcast.release.VERSION}</sparkle:shortVersionString>'
               f'<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>'
               f'<enclosure url="{public["url"]}" length="{public["byteCount"]}" sparkle:edSignature="{signature}"/>'
               '</item></channel></rss>')
        with tempfile.TemporaryDirectory() as work:
            feed = Path(work) / 'appcast.xml'; feed.write_text(xml)
            self.assertEqual(appcast.validate_feed(feed, public), signature)
            for old, new in ((f'>{appcast.release.BUILD}<', f'>{appcast.release.BUILD - 1}<'),
                             (f'>{appcast.release.VERSION}<', '>1.0<'), ('>26.0<', '>14.0<'),
                             (public['url'], 'https://example.org/different.zip'), (signature, 'invalid')):
                feed.write_text(xml.replace(old, new))
                with self.assertRaises(ValueError): appcast.validate_feed(feed, public)

    def test_advertised_zip_must_contain_the_verified_app_bytes(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work); app = root / 'Nearpane.app'; app.mkdir()
            (app / 'host').write_bytes(b'accepted native bytes')
            archive = root / 'candidate.zip'
            with zipfile.ZipFile(archive, 'w') as zipped:
                zipped.write(app / 'host', 'Nearpane.app/host')
            appcast.verify_host_archive(archive, app)
            with zipfile.ZipFile(archive, 'w') as zipped:
                zipped.writestr('Nearpane.app/host', b'another native bytes!')
            with self.assertRaises(ValueError): appcast.verify_host_archive(archive, app)

    def test_failed_acceptance_never_contacts_signing_tools_or_creates_output(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work); output = root / 'feed'
            with patch.object(appcast.sys, 'platform', 'darwin'), \
                    patch.object(appcast.release, 'final_gate', side_effect=ValueError('application_automatic_update')), \
                    patch.object(appcast, 'verify_tools') as tools:
                with self.assertRaisesRegex(ValueError, 'application_automatic_update'):
                    appcast.prepare_feed(output, root / 'bin', root / 'tools.tar.xz',
                                         candidate=root / 'candidate', acceptance=root / 'acceptance.json')
                tools.assert_not_called()
                self.assertFalse(output.exists())

    def test_empty_feed_requires_real_signature_verification_and_no_public_readback(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work); output = root / 'feed'
            with patch.object(appcast.sys, 'platform', 'darwin'), patch.object(appcast, 'verify_tools'), \
                    patch.object(appcast, 'public_host_asset') as public, \
                    patch.object(appcast, 'run_tool', side_effect=['', ValueError('signature invalid')]):
                with self.assertRaisesRegex(ValueError, 'signature invalid'):
                    appcast.prepare_feed(output, root / 'bin', root / 'tools.tar.xz')
                public.assert_not_called()
                self.assertFalse(output.exists())

    def test_existing_feed_is_never_overwritten(self):
        with tempfile.TemporaryDirectory() as work, patch.object(appcast.sys, 'platform', 'darwin'):
            output = Path(work) / 'published'; output.mkdir()
            feed = output / 'appcast.xml'; feed.write_bytes(b'original signed feed')
            with self.assertRaisesRegex(ValueError, 'preserve'):
                appcast.prepare_feed(output, Path(work) / 'tools', Path(work) / 'tools.tar.xz')
            self.assertEqual(feed.read_bytes(), b'original signed feed')


if __name__ == '__main__':
    unittest.main()
