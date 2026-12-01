"""Only private Sparkle scope/readback checks. No credentials, GUI or network."""

import copy
import hashlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

import r4_install_upgrade as upgrade
import r4_private_update as private


class PrivateFixtureTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        source = "a" * 40
        self.bound = dict(
            release=123,
            asset=789,
            size=12345,
            sha="b" * 64,
            source=source,
            name="Nearpane-0.1.0-106-arm64.zip",
            tag="nearpane-engineering-r4-sparkle-0.1.0-106-" + source[:12],
        )
        self.asset = dict(
            id=789, state="uploaded", name=self.bound["name"], size=12345, digest="sha256:" + self.bound["sha"]
        )
        self.draft = dict(
            id=123,
            target_commitish=source,
            tag_name=self.bound["tag"],
            assets=[self.asset],
            draft=True,
            prerelease=True,
        )

    def test_only_exact_new_draft_and_single_original_zip(self):
        private.check_draft(self.draft, self.bound, None)
        for change in (
            dict(id=private.OLD_DRAFT),
            dict(prerelease=False),
            dict(draft=False),
            dict(tag_name="nearpane-v0.0.1"),
            dict(target_commitish="main"),
            dict(assets=[]),
            dict(assets=[self.asset, self.asset]),
            dict(assets=[dict(self.asset, digest="sha256:" + "9" * 64)]),
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                private.check_draft(dict(self.draft, **change), self.bound, None)

    def test_resume_knows_its_own_feed_only(self):
        upload = dict(
            releaseID=123,
            feedAssetID=44,
            releaseMustRemainDraft=True,
            feedBytes=1024,
            feedSHA256="c" * 64,
            feedName="engineering-private-appcast-20261130T123456Z-abcdef97.xml",
        )
        feed = dict(id=44, state="uploaded", size=1024, digest="sha256:" + "c" * 64, name=upload["feedName"])
        draft = dict(self.draft, assets=[self.asset, feed])
        private.check_draft(draft, self.bound, upload)
        for change in (
            dict(feedAssetID=789),
            dict(feedBytes=512),
            dict(feedSHA256="9" * 64),
            dict(feedName="appcast.xml"),
            dict(releaseID=private.OLD_DRAFT),
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                private.check_draft(draft, self.bound, dict(upload, **change))
        with self.assertRaises(ValueError):
            private.check_draft(draft, self.bound, None)

    def test_seal_requires_new_anonymous_rss_and_original_target(self):
        rss = b"local simulated feed content"
        folder = self.work / "feed"
        (folder / "signed-feed").mkdir(parents=True)
        (folder / "signed-feed/appcast.xml").write_bytes(rss)
        ready = dict(
            repository="haohongfei2001-png/nearpane",
            targetStillDraft=True,
            releaseID=123,
            targetAssetID=789,
            sourceRevision=self.bound["source"],
            targetSHA256=self.bound["sha"],
            targetBytes=12345,
            feedSHA256=hashlib.sha256(rss).hexdigest(),
            feedBytes=len(rss),
            feedHTTPSReadback="PASS_EXACT_BYTES",
            targetHTTPSReadback="PASS_EXACT_BYTES",
        )
        (folder / "private-feed-ready.json").write_text(json.dumps(ready))
        url = "https://release-assets.githubusercontent.com/only-a-test?fixture=1"

        def answer(raw):
            response = io.BytesIO(raw)
            response.status = 200
            response.url = url
            return response

        with patch("urllib.request.build_opener") as opener:
            opener.return_value.open.return_value = answer(rss)
            private.verify_seal_input(self.work, self.bound, url)
            opener.return_value.open.return_value = answer(rss + b"X")
            with self.assertRaisesRegex(ValueError, "differs"):
                private.verify_seal_input(self.work, self.bound, url)
            opener.reset_mock()
            for invalid in ("https://example.com/asset?fixture=1", url.split("?")[0]):
                with self.assertRaisesRegex(ValueError, "host"):
                    private.verify_seal_input(self.work, self.bound, invalid)
            with self.assertRaisesRegex(ValueError, "original"):
                private.verify_seal_input(self.work, dict(self.bound, asset=44), url)
            opener.assert_not_called()

    def test_expiring_url_is_bound_to_signed_low_host_and_tree(self):
        url = "https://release-assets.githubusercontent.com/only-a-test?fixture=1"
        feed = hashlib.sha256(url.encode()).hexdigest()
        release = MagicMock()
        release.BUILD = 106
        release.info.return_value = {
            "CFBundleIdentifier": upgrade.HOST,
            "CFBundleExecutable": "NearpaneHost",
            "SUPublicEDKey": "fixture",
            "SURequireSignedFeed": True,
            "SUVerifyUpdateBeforeExtraction": True,
            "SUSignedFeedFailureExpirationInterval": 0,
            "CFBundleVersion": "100",
            "SUFeedURL": url,
            "NearpaneEngineeringFixture": True,
        }
        release.signing.gate.update_runtime.load_channel_config.return_value = {"ed25519PublicKey": "fixture"}
        release.sha.return_value = "a" * 64
        release.inventory_digest.return_value = "b" * 64
        binding = {"feedURLSHA256": feed, "host": "a" * 64, "tree": "b" * 64}
        with patch.object(upgrade, "cmd"):
            self.assertEqual(upgrade.host_child(release, binding)["privateMeasurement"], binding)
            for bad in (None, dict(binding, host="x"), dict(binding, tree="x"), dict(binding, feedURLSHA256="x")):
                with self.subTest(binding=bad), self.assertRaises(ValueError):
                    upgrade.host_child(release, bad)

    def test_prepublish_website_transition_does_not_remove_105_requirement(self):
        path = self.work / "101.json"
        identity = {
            "version": "0.0.0",
            "build": 101,
            "source": "51e81b81f07c683ff26b2f68cb7abdf07932e38e",
            "host": "7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b",
            "cdhash": "129c071964a6c3f9e5f78d0f841c47c497b71b05",
        }
        path.write_text(json.dumps({"prior": identity}))
        data = {"observations": {"signed101Baseline": {"raw": path.name}}}
        tracks = {"sources": [{"source": "publicWebsite", "version": "0.1.0"}]}
        with patch.object(upgrade, "verify_run"), self.assertRaisesRegex(ValueError, "Unhashed"):
            upgrade.verify_module_upgrade(
                "r4_module_install_delete_and_101_upgrade",
                data,
                self.work,
                {path.name},
                {"r4CurrentReleaseTracks": tracks},
                None,
            )

    def test_105_is_always_the_actual_published_predecessor(self):
        keys = ("version", "build", "source", "host", "cdhash")
        prior = dict(zip(keys, upgrade.PUBLIC_105_IDENTITY))
        upgrade.verify_public_105(prior)
        for key in keys:
            wrong = copy.copy(prior)
            wrong[key] = 101 if key == "build" else "other"
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.verify_public_105(wrong)


if __name__ == "__main__":
    unittest.main()
