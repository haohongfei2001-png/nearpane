#!/usr/bin/env python3
"""Check fixed-candidate admission without downloading, opening or installing it."""
import copy
import json
import importlib.util
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "public_install_smoke", Path(__file__).parent / "acceptance/public-000-install-smoke.py")
smoke = importlib.util.module_from_spec(spec)
spec.loader.exec_module(smoke)


upgrade_spec = importlib.util.spec_from_file_location(
    "private_upgrade_smoke", Path(__file__).parent / "acceptance/private-upgrade-smoke.py")
upgrade = importlib.util.module_from_spec(upgrade_spec)
upgrade_spec.loader.exec_module(upgrade)


class FrozenQualificationOverlayAdmission(unittest.TestCase):
    def setUp(self):
        self.source = smoke.FROZEN_QUALIFICATION_SOURCE
        self.revision = "b" * 40
        self.paths = "\n".join(sorted(smoke.QUALIFICATION_CHANGED_PATHS))

    def test_exact_descendant_and_test_only_paths(self):
        with patch.object(smoke.subprocess, "check_output",
                          side_effect=[self.revision, self.source, "", self.paths]) as git:
            evidence = smoke.validate_qualification_driver(self.source, self.revision)
        self.assertEqual(evidence["candidateSource"], self.source)
        self.assertEqual(evidence["driverRevision"], self.revision)
        self.assertEqual(set(evidence["changedPaths"]), smoke.QUALIFICATION_CHANGED_PATHS)
        self.assertEqual(git.call_count, 4)

    def test_rejects_wrong_source_or_revision_before_git(self):
        for source, revision in [("a" * 40, self.revision), (self.source, None), (self.source, "main")]:
            with self.subTest(source=source, revision=revision):
                with patch.object(smoke.subprocess, "check_output") as git:
                    with self.assertRaises(ValueError):
                        smoke.validate_qualification_driver(source, revision)
                    git.assert_not_called()

    def test_rejects_checkout_ancestry_dirty_or_product_changes(self):
        for observations in [
            ["c" * 40],
            [self.revision, "c" * 40],
            [self.revision, self.source, " M Resources/Info.plist"],
            [self.revision, self.source, "", self.paths + "\nSources/NearpaneHost/AppDelegate.swift"],
            [self.revision, self.source, "", ""],
        ]:
            with self.subTest(observations=observations):
                with patch.object(smoke.subprocess, "check_output", side_effect=observations):
                    with self.assertRaises(ValueError):
                        smoke.validate_qualification_driver(self.source, self.revision)


class SignedUpgradeCandidateAdmission(unittest.TestCase):
    def setUp(self):
        self.args = SimpleNamespace(expected_source="a" * 40, release_id=42, zip_asset_id=10,
                                    feed_asset_id=11, zip_sha256="b" * 64, feed_sha256="c" * 64)

    def test_qualification_uses_the_checked_out_candidate(self):
        upgrade.validate_target(self.args, self.args.expected_source)
        self.assertEqual(upgrade.target_path(self.args.expected_source),
                         f"/updates/nearpane/qualification-aaaaaaa/Nearpane-{smoke.VERSION}-{smoke.BUILD}-arm64.zip")
        self.assertEqual(upgrade.FEED_NAME, f"private-upgrade-{upgrade.BASE_BUILD}-to-{smoke.BUILD}-appcast.xml")

    def test_predecessor_matches_public_distribution_record(self):
        record = Path(__file__).resolve().parents[1] / "docs/release" / upgrade.BASE_VERSION / "UPDATE-RELEASE.json"
        published = json.loads(record.read_bytes())
        self.assertEqual((published["sourceRevision"], str(published["build"]), published["version"]),
                         (upgrade.BASE_SOURCE, upgrade.BASE_BUILD, upgrade.BASE_VERSION))
        self.assertLess(published["build"], int(smoke.BUILD))
        self.assertEqual(published["tag"], upgrade.BASE_TAG)
        self.assertEqual(published["releaseURL"], f"https://github.com/{smoke.REPOSITORY}/releases/tag/{upgrade.BASE_TAG}")
        asset, = [a for a in published["assets"] if a["name"] == upgrade.BASE_NAME]
        self.assertEqual((asset["id"], asset["bytes"], asset["sha256"]),
                         (upgrade.BASE_ASSET, upgrade.BASE_BYTES, upgrade.BASE_SHA))
        verification = published["verification"]
        self.assertEqual(verification["executableSHA256"], upgrade.BASE_EXE)
        self.assertEqual(verification["productionDMGAndFeed"]["result"], "PASS")
        self.assertEqual(published["productionFeed"]["url"], f"https://{upgrade.HOSTNAME}{upgrade.FEED_PATH}")
        # Pin the predecessor's public feed, not a moving copy on the website.
        self.assertEqual(published["productionFeed"]["sha256"],
                         "9acd789c3c380048504488818ba91207aef9a2762277b6387256338106331521")
        sparkle = verification["sparkle"]
        self.assertEqual(sparkle["toBuild"], published["build"])
        for mode in ("immediateInstallAndAutomaticRelaunch", "automaticDownloadOrdinaryQuitAndManualReopen"):
            self.assertEqual(sparkle["productionHTTPS"][mode]["result"], "PASS")

    def test_mismatched_revision_and_incomplete_or_aliased_assets_stop_before_install(self):
        for key, value in [("expected_source", "c" * 40), ("release_id", 0), ("zip_asset_id", 11),
                           ("feed_asset_id", -1), ("zip_sha256", "f" * 63), ("feed_sha256", "b" * 64)]:
            args = copy.copy(self.args)
            setattr(args, key, value)
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.validate_target(args, "a" * 40)


class InstallationCandidateAdmission(unittest.TestCase):
    def setUp(self):
        self.args = SimpleNamespace(expected_source="a" * 40, asset_id=72, sha256="b" * 64)
        self.asset = {"id": 72, "name": f"Nearpane-{smoke.VERSION}-{smoke.BUILD}-arm64.dmg",
                      "state": "uploaded", "size": 1024, "digest": "sha256:" + self.args.sha256}
        self.release = {"draft": True, "prerelease": True, "published_at": None,
                        "tag_name": f"nearpane-engineering-{smoke.VERSION}-{smoke.BUILD}-candidate",
                        "target_commitish": self.args.expected_source, "assets": [self.asset]}
        self.info = {"CFBundleIdentifier": smoke.HOST, "CFBundleShortVersionString": smoke.VERSION,
                     "CFBundleVersion": smoke.BUILD, "NearpaneSourceRevision": self.args.expected_source,
                     "NearpaneSourceState": "clean", "NearpaneReleasePreset": smoke.VERSION}

    def test_current_release_is_admitted_and_old_or_unnotarized_assets_are_rejected(self):
        self.assertEqual(smoke.fixed_draft_asset(self.release, self.args), self.asset)
        for name in ("Nearpane-0.0.0-101-arm64.dmg",
                     f"Nearpane-{smoke.VERSION}-{int(smoke.BUILD) - 1}-arm64.dmg",
                     f"Nearpane-{smoke.VERSION}-{smoke.BUILD}-arm64-unnotarized.dmg",
                     f"Nearpane-{smoke.VERSION}-{smoke.BUILD}-arm64.zip"):
            changed = copy.deepcopy(self.release)
            changed["assets"][0]["name"] = name
            with self.subTest(name=name), self.assertRaises(ValueError):
                smoke.fixed_draft_asset(changed, self.args)

    def test_release_source_and_exact_asset_receipt_remain_mandatory(self):
        changes = (
            lambda value: value.update(draft=False),
            lambda value: value.update(prerelease=False),
            lambda value: value.update(published_at="2026-11-30T00:00:00Z"),
            lambda value: value.update(tag_name="nearpane-engineering-0.0.0-101-other"),
            lambda value: value.update(target_commitish="main"),
            lambda value: value["assets"][0].update(id=73),
            lambda value: value["assets"][0].update(digest="sha256:" + "c" * 64),
            lambda value: value["assets"][0].update(size=True),
            lambda value: value["assets"].append(copy.deepcopy(value["assets"][0])),
        )
        for change in changes:
            changed = copy.deepcopy(self.release)
            change(changed)
            with self.subTest(release=changed), self.assertRaises(ValueError):
                smoke.fixed_draft_asset(changed, self.args)

    def test_app_identity_must_match_the_selected_version_build_preset_and_source(self):
        smoke.validate_app_identity(self.info, self.args.expected_source)
        for key, value in (("CFBundleIdentifier", "com.example.other"),
                           ("CFBundleShortVersionString", "0.0.0"),
                           ("CFBundleVersion", "101"), ("NearpaneReleasePreset", "0.0.0"),
                           ("NearpaneSourceState", "modified"), ("NearpaneSourceRevision", "d" * 40)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                smoke.validate_app_identity(dict(self.info, **{key: value}), self.args.expected_source)

    def test_independent_embedded_modules_have_the_correct_fresh_install_defaults(self):
        modules = [{"id": smoke.LYRICS, "enabled": True},
                   {"id": smoke.RIFTLET, "enabled": False},
                   {"id": smoke.NOTEBOOK, "enabled": True},
                   {"id": smoke.FILES, "enabled": False},
                   {"id": smoke.TASKS, "enabled": False}]
        smoke.validate_fresh_module_choices(modules)
        for bad in (modules[:2], modules + [dict(modules[2])],
                    [dict(entry, enabled=False) if entry["id"] == smoke.NOTEBOOK else entry
                     for entry in modules],
                    [dict(entry, enabled=True) if entry["id"] == smoke.FILES else entry
                     for entry in modules],
                    [dict(entry, enabled=True) if entry["id"] == smoke.TASKS else entry
                     for entry in modules],
                    modules + [{"id": "experimental.spaces", "enabled": True}]):
            with self.assertRaises(ValueError):
                smoke.validate_fresh_module_choices(bad)

    def test_native_copy_proof_receives_the_same_fixed_version_and_build(self):
        driver = smoke.Smoke.__new__(smoke.Smoke)
        driver.args, driver.session = self.args, Path("install-session")
        driver.app, driver.receipt = Path("Nearpane.app"), {"executableSHA256": "e" * 64}
        driver.version, driver.build = smoke.VERSION, smoke.BUILD
        target = {"pid": 42, "birthSeconds": 10, "birthMicros": 2, "bundleID": smoke.HOST,
                  "bundlePath": "/exact/runtime/Nearpane.app", "liveCDHash": "f" * 40}
        command = driver.copy_arguments("inspect-installation-copy", target)
        self.assertEqual(command[2:8], [42, 10, 2, smoke.HOST, target["bundlePath"], "f" * 40])
        self.assertEqual(command[8:], [driver.app, self.args.expected_source, "e" * 64,
                                      smoke.BUILD, smoke.VERSION])


if __name__ == "__main__":
    unittest.main()
