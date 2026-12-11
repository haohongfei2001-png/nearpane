"""Only private Sparkle scope/readback checks. No credentials, GUI or network."""

import copy
import hashlib
import importlib
import io
import json
import plistlib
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
        release.BUILD = 121
        predecessor = dict(version="0.0.4", build=120, source="c" * 40, catalogSHA256="a" * 64,
                           id=upgrade.HOST, team=upgrade.TEAM, publicKey="fixture")
        release.info.return_value = {
            "CFBundleIdentifier": upgrade.HOST,
            "CFBundleExecutable": "NearpaneHost",
            "SUPublicEDKey": "fixture",
            "SURequireSignedFeed": True,
            "SUVerifyUpdateBeforeExtraction": True,
            "SUSignedFeedFailureExpirationInterval": 0,
            "CFBundleVersion": "120",
            "CFBundleShortVersionString": "0.0.4",
            "NearpaneSourceRevision": predecessor["source"],
            "NearpaneEngineeringParentSourceRevision": predecessor["source"],
            "NearpaneSourceState": "engineering-private-update",
            "SUFeedURL": url,
            "NearpaneEngineeringFixture": True,
        }
        release.signing.gate.update_runtime.load_channel_config.return_value = {"ed25519PublicKey": "fixture"}
        release.sha.return_value = "a" * 64
        release.inventory_digest.return_value = "b" * 64
        binding = {"feedURLSHA256": feed, "host": "a" * 64, "tree": "b" * 64, "predecessor": predecessor}
        with patch.object(upgrade, "cmd"):
            self.assertEqual(upgrade.host_child(release, binding)["privateMeasurement"], binding)
            for bad in (None, dict(binding, host="x"), dict(binding, tree="x"), dict(binding, feedURLSHA256="x")):
                with self.subTest(binding=bad), self.assertRaises(ValueError):
                    upgrade.host_child(release, bad)
            for change in (dict(build=100), dict(build=118), dict(source="d" * 40), dict(catalogSHA256="x")):
                with self.subTest(change=change), self.assertRaises(ValueError):
                    upgrade.host_child(release, dict(binding, predecessor=dict(predecessor, **change)))

    def test_preparation_requires_actual_published_archive_source_and_signature(self):
        source, app = self.work / "source", self.work / "Nearpane.app"
        source.mkdir()
        app.mkdir()
        lock = source / "Package.resolved"
        lock.write_bytes(b"the predecessor dependency lock")
        archive = self.work / "Nearpane-0.0.3-118-arm64.zip"
        archive.write_bytes(b"the published ZIP")
        prior = dict(version="0.0.3", build=118, source="e" * 40)
        release = MagicMock(BUILD=121)
        release.sha.side_effect = private.previous.sha
        publication = dict(version=prior["version"], build=prior["build"], sourceRevision=prior["source"],
                           assets={archive.name: dict(sha256=private.previous.sha(archive), byteCount=archive.stat().st_size)})
        release.release_versions.manifests.return_value = ({"refs/heads/main": "f" * 40}, lambda *args: b"{}")
        release.release_versions.published_predecessor.side_effect = lambda *args: copy.deepcopy(publication)
        low = MagicMock()
        low.sha.side_effect = private.previous.sha
        appcast = importlib.import_module("prepare-update-appcast")
        with patch.object(upgrade, "signed_app", return_value=prior) as signed, \
                patch.object(private, "publication_verifier", return_value=release.release_versions), \
                patch.object(private, "baseline_helpers", return_value=low) as source_guard, \
                patch.object(appcast, "verify_host_archive") as archived:
            result = private.inspect_inputs(self.work, source, app, archive, release)
            self.assertEqual(result["predecessor"], prior)
            self.assertEqual(result["packageResolvedSHA256"], private.previous.sha(lock))
            source_guard.assert_called_once_with(self.work, source, prior["source"])
            archived.assert_called_once_with(archive, app)
            for change in (dict(build=120), dict(sourceRevision="a" * 40)):
                with patch.dict(publication, change), self.assertRaisesRegex(ValueError, "actual published"):
                    private.inspect_inputs(self.work, source, app, archive, release)
            archive.write_bytes(b"changed ZIP")
            with self.assertRaisesRegex(ValueError, "ZIP changed"):
                private.inspect_inputs(self.work, source, app, archive, release)
            signed.side_effect = ValueError("Invalid Developer ID signature")
            with self.assertRaisesRegex(ValueError, "signature"):
                private.inspect_inputs(self.work, source, app, archive, release)

    def test_prepared_baseline_binds_dependency_lock_restoration_and_original_app(self):
        package = importlib.import_module("public-release")
        release = MagicMock()
        for name in ("sha", "inventory_digest", "info", "file_inventory"):
            setattr(release, name, getattr(package, name))
        prepared = self.work / "prepared-run"
        prepared.mkdir(mode=0o700)
        app = prepared / "prepared/Nearpane.app"
        donor = self.work / "official/Nearpane.app"
        for path in (app, donor):
            for name in ("MacOS", "Resources", "Frameworks", "Helpers"):
                (path / "Contents" / name).mkdir(parents=True)
        source = self.work / "source"
        (source / private.POLICY).parent.mkdir(parents=True)
        (source / private.POLICY).write_bytes(b"original policy")
        prior = dict(version="0.0.4", build=120, source="e" * 40, id=upgrade.HOST)
        metadata = dict(CFBundleIdentifier=upgrade.HOST, CFBundleShortVersionString="0.0.4", CFBundleVersion="120",
                        NearpaneSourceRevision=prior["source"], NearpaneEngineeringParentSourceRevision=prior["source"],
                        NearpaneEngineeringFixture=True, SUFeedURL="", NearpaneSourceState="engineering-private-update")
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(metadata))
        host = app / "Contents/MacOS/NearpaneHost"
        host.write_bytes(b"prepared engineering Host")
        compiled = prepared / "compiled-NearpaneHost"
        compiled.write_bytes(b"compiled engineering Host")
        official = dict(predecessor=prior, packageResolvedSHA256="f" * 64,
                        inputs={"source": str(source), "app": str(donor), "archive": str(self.work / "official.zip")})
        record = dict(phase="PREPARED_UNSIGNED", doNotLaunch=True, notAReleaseCandidate=True,
                      official=official, sourceRevision=prior["source"], packageResolvedSHA256=official["packageResolvedSHA256"],
                      fixturePolicySHA256=hashlib.sha256(private.fixture_policy(prior)).hexdigest(),
                      compiledHostSHA256=release.sha(compiled), preparedHostSHA256=release.sha(host),
                      preparedAppTreeSHA256=release.inventory_digest(app))
        restored = dict(restored=True, sourceRevision=prior["source"], conflictsPreserved=[],
                        originalSHA256={private.POLICY: release.sha(source / private.POLICY)})

        def save(name, value):
            path = prepared / name
            path.write_text(json.dumps(value))
            path.chmod(0o600)

        save("prepared-baseline.json", record)
        save("source-restoration.json", restored)
        with patch.object(private, "inspect_inputs", return_value=official) as inspect_inputs:
            self.assertEqual(private.checked_baseline(self.work, prepared, release), record)
            inspect_inputs.return_value = dict(official, packageResolvedSHA256="0" * 64)
            with self.assertRaisesRegex(ValueError, "binding changed"):
                private.checked_baseline(self.work, prepared, release)
            inspect_inputs.return_value = official
            save("source-restoration.json", dict(restored, restored=False))
            with self.assertRaisesRegex(ValueError, "restoration"):
                private.checked_baseline(self.work, prepared, release)
            save("source-restoration.json", restored)
            host.write_bytes(b"different engineering Host")
            with self.assertRaisesRegex(ValueError, "immutable"):
                private.checked_baseline(self.work, prepared, release)

    def test_policy_and_seal_commands_have_no_legacy_build_or_directory(self):
        verifier = private.publication_verifier()
        self.assertEqual(Path(verifier.__file__), private.SCRIPTS / "r4_release_versions.py")
        self.assertNotEqual(verifier.__name__, "r4_release_versions")
        for build in (118, 120):
            policy = private.fixture_policy(dict(build=build, source="e" * 40)).decode()
            self.assertIn(f'== "{build}"', policy)
            self.assertIn('== "' + "e" * 40 + '"', policy)
            self.assertNotIn('== "100"', policy)
        feed, seal = private.commands(self.work, self.work / self.bound["name"], self.bound,
                                      "identity", "notary", self.work / "helpers", self.work / "source")
        self.assertIn("seal", seal)
        self.assertEqual(seal[seal.index("--helpers") + 1], str(self.work / "helpers"))
        self.assertNotIn("upgrade-001", seal)
        self.assertNotIn(str(self.work / private.LOW), seal)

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
