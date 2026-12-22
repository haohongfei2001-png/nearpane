#!/usr/bin/env python3
"""Offline regressions for exact updater input verification; no application launch."""
import hashlib
import importlib.util
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('update_runtime', Path(__file__).with_name('prepare-update-runtime.py'))
runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runtime)


class UpdateRuntimeTests(unittest.TestCase):
    def test_expired_github_redirect_retries_same_pinned_asset_once(self):
        expired_body = io.BytesIO(b'expired redirect')
        expired = runtime.urllib.error.HTTPError(
            'https://release-assets.githubusercontent.com/expired', 618, 'jwt:expired', {}, expired_body)
        response = io.BytesIO(b'pinned archive fixture')
        with patch.object(runtime.urllib.request, 'urlopen', side_effect=[expired, response]) as download:
            with runtime.open_pinned_archive() as result:
                self.assertEqual(result.read(), b'pinned archive fixture')
        self.assertEqual(download.call_count, 2)
        self.assertTrue(expired_body.closed, "The expired redirect must release its response.")
        self.assertEqual(download.call_args_list[0].args, (runtime.PIN['url'],))
        original = runtime.urllib.parse.urlsplit(runtime.PIN['url'])
        fresh_request = download.call_args_list[1].args[0]
        fresh = runtime.urllib.parse.urlsplit(fresh_request.full_url)
        self.assertEqual(fresh._replace(query=original.query), original)
        query = runtime.urllib.parse.parse_qs(fresh.query)
        self.assertRegex(query['nearpane-download'][0], r'^[0-9a-f]{32}$')
        self.assertEqual(fresh_request.get_header('Cache-control'), 'no-cache')

    def test_expired_redirect_retry_is_bounded_and_other_http_failures_are_not_retried(self):
        for code, expected_calls in ((618, 2), (403, 1), (404, 1), (500, 1)):
            with self.subTest(status=code):
                failures = [runtime.urllib.error.HTTPError(runtime.PIN['url'], code, 'failure', {}, io.BytesIO(b'HTTP failure'))
                            for _ in range(expected_calls)]
                with patch.object(runtime.urllib.request, 'urlopen', side_effect=failures) as download:
                    with self.assertRaises(runtime.urllib.error.HTTPError):
                        runtime.open_pinned_archive()
                self.assertEqual(download.call_count, expected_calls)

    def test_expired_redirect_retry_is_limited_to_pinned_sparkle_github_release(self):
        for url in ('http://github.com/sparkle-project/Sparkle/releases/download/2.10.1/archive.zip',
                    'https://other.example/sparkle.zip', 'https://github.com/other/project/archive.zip'):
            failure = runtime.urllib.error.HTTPError(url, 618, 'jwt:expired', {}, io.BytesIO(b'expired redirect'))
            with self.subTest(url=url), patch.object(runtime, 'PIN', dict(runtime.PIN, url=url)), \
                    patch.object(runtime.urllib.request, 'urlopen', side_effect=failure) as download:
                with self.assertRaises(runtime.urllib.error.HTTPError):
                    runtime.open_pinned_archive()
                self.assertEqual(download.call_count, 1)

    def test_expired_redirect_retry_cannot_cache_an_archive_with_wrong_sha(self):
        failure = runtime.urllib.error.HTTPError(runtime.PIN['url'], 618, 'jwt:expired', {}, io.BytesIO(b'expired redirect'))
        response = io.BytesIO(b'untrusted archive after retry')
        response.url = 'https://release-assets.githubusercontent.com/fresh'
        with tempfile.TemporaryDirectory() as work, patch.object(runtime, 'CACHE', Path(work)), \
                patch.object(runtime.urllib.request, 'urlopen', side_effect=[failure, response]) as download:
            with self.assertRaisesRegex(ValueError, 'archive SHA-256 mismatch'):
                runtime.prepare()
            self.assertFalse((Path(work) / f"Sparkle-{runtime.PIN['version']}.zip").exists())
            self.assertEqual(download.call_count, 2)

    def test_production_key_and_automatic_defaults_are_required(self):
        channel = runtime.load_channel_config()
        metadata = {'NearpaneManualUpdateURL': 'https://nearpane.com/#download',
                    'SUFeedURL': 'https://old.invalid/feed', 'SUAllowsAutomaticUpdates': False}
        runtime.configure_info(metadata)
        runtime.validate_configuration(metadata)
        self.assertEqual(metadata['SUPublicEDKey'], channel['ed25519PublicKey'])
        self.assertTrue(metadata['SUEnableAutomaticChecks'])
        self.assertTrue(metadata['SUAllowsAutomaticUpdates'])
        self.assertTrue(metadata['SUAutomaticallyUpdate'])
        self.assertNotIn('NearpaneManualUpdateURL', metadata)

    def test_cannot_relax_signed_feed_or_substitute_channel(self):
        valid = {}; runtime.configure_info(valid)
        for key, value in (
            ('SUFeedURL', 'http://nearpane.com/updates/nearpane/appcast.xml'),
            ('SUPublicEDKey', 'A' * 43 + '='), ('SURequireSignedFeed', False),
            ('SUVerifyUpdateBeforeExtraction', False), ('SUSignedFeedFailureExpirationInterval', 1728000),
            ('SUSignedFeedFailureExpirationInterval', False), ('SUEnableAutomaticChecks', False),
            ('SUAllowsAutomaticUpdates', False), ('SUAutomaticallyUpdate', False),
            ('SUEnableSystemProfiling', True), ('SUEnableJavaScript', True),
            ('SUUnreviewedSetting', True), ('NearpaneUpdateMode', 'manual'),
            ('NearpaneManualUpdateURL', 'https://nearpane.com/#download'),
        ):
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                runtime.validate_configuration(dict(valid, **{key: value}))
        for key in ('SUPublicEDKey', 'SUSignedFeedFailureExpirationInterval', 'SUAutomaticallyUpdate'):
            missing = dict(valid); missing.pop(key)
            with self.subTest(missing=key), self.assertRaises(ValueError):
                runtime.validate_configuration(missing)

    def test_beta_packaging_keeps_stable_channel_and_signed_donors_independent(self):
        stable = runtime.load_channel_config(beta=False)
        beta = runtime.load_channel_config(beta=True)
        self.assertEqual(stable['feedURL'], runtime.FEED_URL)
        self.assertNotEqual(beta['feedURL'], stable['feedURL'])
        self.assertEqual(beta['ed25519PublicKey'], stable['ed25519PublicKey'])
        with patch.dict(runtime.os.environ, {'NEARPANE_PUBLIC_PRESET': 'spaces-r4'}):
            metadata = {}; runtime.configure_info(metadata)
            self.assertEqual(metadata['SUFeedURL'], runtime.BETA_FEED_URL)
            self.assertEqual(metadata['NearpaneUpdateChannel'], 'beta')
            runtime.validate_configuration(metadata, beta)
            donor = {}; runtime.configure_info(donor, stable)
            runtime.validate_configuration(donor)
            self.assertNotIn('NearpaneUpdateChannel', donor)
        for metadata, channel in ((metadata, stable), (donor, beta)):
            with self.assertRaises(ValueError):
                runtime.validate_configuration(metadata, channel)
        with self.assertRaises(ValueError):
            runtime.validate_configuration(dict(donor, SUFeedURL=runtime.BETA_FEED_URL))

    def test_channel_rejects_placeholder_key_or_unreviewed_endpoint(self):
        channel = runtime.load_channel_config()
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / 'channel.json'
            for change in ({'ed25519PublicKey': ''}, {'ed25519PublicKey': 'A' * 43 + '='},
                           {'ed25519PublicKey': 'not-a-key'}, {'feedURL': 'https://other.example/appcast.xml'},
                           {'keychainAccount': 'ed25519'}, {'schemaVersion': True}, {'privateKey': 'forbidden'}):
                changed = copy.deepcopy(channel); changed.update(change)
                path.write_text(json.dumps(changed))
                with self.subTest(change=change), self.assertRaises(ValueError):
                    runtime.load_channel_config(path)

    def test_offline_missing_never_downloads(self):
        with tempfile.TemporaryDirectory() as work, patch.object(runtime, 'CACHE', Path(work)), \
                patch.object(runtime.urllib.request, 'urlopen') as download:
            with self.assertRaisesRegex(ValueError, 'missing in offline mode'):
                runtime.prepare(True)
            download.assert_not_called()

    def test_bad_archive_is_retained_and_rejected(self):
        with tempfile.TemporaryDirectory() as work, patch.object(runtime, 'CACHE', Path(work)), \
                patch.object(runtime.urllib.request, 'urlopen') as download:
            archive = Path(work) / f"Sparkle-{runtime.PIN['version']}.zip"
            archive.write_bytes(b'corrupt source')
            with self.assertRaisesRegex(ValueError, 'archive SHA-256 mismatch'):
                runtime.prepare()
            self.assertEqual(archive.read_bytes(), b'corrupt source')
            download.assert_not_called()

    def test_changed_cached_framework_does_not_fall_back(self):
        with tempfile.TemporaryDirectory() as work, patch.object(runtime, 'CACHE', Path(work)), \
                patch.object(runtime.urllib.request, 'urlopen') as download:
            folder = Path(work)
            archive = folder / f"Sparkle-{runtime.PIN['version']}.zip"
            archive.write_bytes(b'verified fixture archive')
            framework = folder / 'Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework'
            framework.mkdir(parents=True)
            code = framework / 'Sparkle'
            code.write_bytes(b'original fixture executable')
            pin = dict(runtime.PIN, sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),
                       frameworkSHA256=runtime.framework_digest(framework))
            code.write_bytes(b'replaced fixture executable')
            with patch.object(runtime, 'PIN', pin), self.assertRaisesRegex(ValueError, 'framework content mismatch'):
                runtime.prepare(True)
            self.assertEqual(code.read_bytes(), b'replaced fixture executable')
            download.assert_not_called()

    def test_framework_external_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            source = folder / 'framework'
            source.mkdir()
            (folder / 'foreign').write_text('foreign')
            (source / 'Sparkle').symlink_to('../foreign')
            with self.assertRaisesRegex(ValueError, 'leaves its framework'):
                runtime.framework_digest(source)


if __name__ == '__main__':
    unittest.main()
