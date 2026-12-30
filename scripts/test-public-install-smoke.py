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


class SignedUpgradeCandidateAdmission(unittest.TestCase):
    def setUp(self):
        self.args = SimpleNamespace(expected_source="a" * 40, release_id=42, zip_asset_id=10,
                                    feed_asset_id=11, zip_sha256="b" * 64, feed_sha256="c" * 64)
        self.verifier = "d" * 40
        checkout = patch.object(upgrade.subprocess, "check_output", return_value=self.verifier + "\n")
        self.checkout = checkout.start()
        self.addCleanup(checkout.stop)

    def test_target_identity_is_independent_of_checked_out_verifier(self):
        upgrade.validate_target(self.args, self.verifier)
        self.checkout.assert_called_once_with(["git", "rev-parse", "HEAD"], text=True)
        self.assertNotEqual(self.args.expected_source, self.verifier)
        self.assertEqual(upgrade.target_path(self.args.expected_source),
                         f"/updates/nearpane/qualification-aaaaaaa/Nearpane-{smoke.VERSION}-{smoke.BUILD}-arm64.zip")
        self.assertEqual(upgrade.FEED_NAME, f"private-upgrade-{upgrade.BASE_BUILD}-to-{smoke.BUILD}-appcast.xml")

    def test_predecessor_matches_public_distribution_record(self):
        folder = Path(__file__).resolve().parents[1] / "docs/release" / upgrade.BASE_VERSION
        package = json.loads((folder / "UPDATE-RELEASE.json").read_bytes())
        publication = json.loads((folder / "PUBLICATION.json").read_bytes())
        self.assertEqual((package["sourceRevision"], str(package["build"]), package["version"],
                          package["executableSHA256"]),
                         (upgrade.BASE_SOURCE, upgrade.BASE_BUILD, upgrade.BASE_VERSION, upgrade.BASE_EXE))
        self.assertLess(package["build"], int(smoke.BUILD))
        self.assertEqual((package["signing"], package["notarization"], package["gatekeeper"]),
                         ("DEVELOPER_ID", "ACCEPTED_APP_MODULE_AND_DMG", "PASS"))
        host = publication["publicDownloads"]["host"]
        self.assertEqual(host["url"], f"https://github.com/{smoke.REPOSITORY}/releases/tag/{upgrade.BASE_TAG}")
        self.assertEqual(host["assets"][upgrade.BASE_NAME], upgrade.BASE_ASSET)
        asset = publication["publicHostReadback"]
        self.assertEqual(asset["url"], f"https://github.com/{smoke.REPOSITORY}/releases/download/{upgrade.BASE_TAG}/{upgrade.BASE_NAME}")
        self.assertEqual((asset["assetID"], asset["byteCount"], asset["sha256"], asset["anonymousReadback"]),
                         (upgrade.BASE_ASSET, upgrade.BASE_BYTES, upgrade.BASE_SHA, "PASS"))
        self.assertEqual(publication["feedURL"], f"https://{upgrade.HOSTNAME}{upgrade.FEED_PATH}")
        self.assertEqual(publication["feedSHA256"], "4f1d2e8969bbdfa85431aff1598fa0aa63d33fb2f87496ebb7fa9f2c6f047896")
        self.assertEqual(publication["signatureVerification"], "PASS")

    def test_historical_136_public_distribution_record(self):
        self.addCleanup(upgrade.select_baseline, upgrade.BASE_BUILD)
        upgrade.select_baseline("136")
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
                         "dfdcd65ce782ea21e4dfbf32c39918beaca9b261a445fa32ce6b3a9beed43d5c")
        sparkle = verification["sparkle"]
        self.assertEqual(sparkle["toBuild"], published["build"])
        self.assertEqual(sparkle["productionHTTPS"]["immediateInstallAndAutomaticRelaunch"]["result"], "PASS")
        ordinary = sparkle["isolated"]["automaticDownloadOrdinaryQuitAndManualReopen"]
        self.assertEqual((ordinary["result"], ordinary["run"]), ("PASS", 50074174019))

    def test_historical_133_production_upgrade_receipts(self):
        record = Path(__file__).resolve().parents[1] / "docs/release/0.0.13/UPDATE-RELEASE.json"
        published = json.loads(record.read_bytes())
        self.assertEqual(published["productionFeed"]["sha256"],
                         "9acd789c3c380048504488818ba91207aef9a2762277b6387256338106331521")
        sparkle = published["verification"]["sparkle"]
        for mode in ("immediateInstallAndAutomaticRelaunch", "automaticDownloadOrdinaryQuitAndManualReopen"):
            self.assertEqual(sparkle["productionHTTPS"][mode]["result"], "PASS")

    def test_mismatched_verifier_stops_before_install(self):
        with self.assertRaisesRegex(ValueError, "exact verifier revision"):
            upgrade.validate_target(self.args, "e" * 40)

    def test_invalid_target_and_incomplete_or_aliased_assets_stop_before_install(self):
        for key, value in [("expected_source", "c" * 39), ("release_id", 0), ("zip_asset_id", 11),
                           ("feed_asset_id", -1), ("zip_sha256", "f" * 63), ("feed_sha256", "b" * 64)]:
            args = copy.copy(self.args)
            setattr(args, key, value)
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.validate_target(args, self.verifier)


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
                   {"id": smoke.TASKS, "enabled": False}]
        for build, version, extras in ((136, "0.0.15", [smoke.FILES]), (139, "0.0.18", [smoke.FILES]),
                                       (140, "0.0.19", []), (141, "0.0.20", [smoke.VOICE]),
                                       (143, "0.0.21", [smoke.VOICE]),
                                       (144, "0.0.22", [smoke.VOICE, "com.holdsnow.nearpane.space-management"])):
            expected = modules + [{"id": extra, "enabled": False} for extra in extras]
            smoke.validate_fresh_module_choices(expected, str(build), version)
            if build == int(smoke.BUILD):
                smoke.validate_fresh_module_choices(expected)
            if smoke.SPACE_MANAGEMENT in extras:
                with self.assertRaises(ValueError):
                    smoke.validate_fresh_module_choices(expected[:-1] + [dict(expected[-1], enabled=True)], build, version)
            for bad in (expected[:-1], expected + [dict(expected[2])],
                        [dict(e, enabled=not e["enabled"]) if e["id"] == smoke.NOTEBOOK else e for e in expected],
                        [dict(e, enabled=True) if e["id"] == smoke.TASKS else e for e in expected],
                        expected + [{"id": "experimental.spaces", "enabled": False}],
                        expected + [{"id": smoke.FILES, "enabled": False}],
                        modules + [{"id": "com.holdsnow.nearpane.saytile", "enabled": True}],
                        [dict(e, enabled=0) if e["id"] == smoke.TASKS else e for e in expected]):
                with self.subTest(build=build, bad=bad), self.assertRaises(ValueError):
                    smoke.validate_fresh_module_choices(bad, build, version)
            if build >= 140:
                with self.assertRaises(ValueError):
                    smoke.validate_fresh_module_choices(modules + [{"id": smoke.FILES, "enabled": False}], build, version)

    def test_023_new_profiles_have_four_ordered_keys_and_upgrades_keep_old_locations(self):
        fresh = [dict(id=i, enabled=i != smoke.SPACE_MANAGEMENT, pinned=True, inStatusMenu=False)
                 for i in (smoke.NOTEBOOK, smoke.TASKS, smoke.VOICE, smoke.RIFTLET, smoke.LYRICS, smoke.SPACE_MANAGEMENT)]
        smoke.validate_fresh_module_choices(fresh, 147, "0.0.23")
        for bad in (fresh[::-1], fresh[1:], [dict(fresh[0], inStatusMenu=True)] + fresh[1:],
                    [dict(fresh[0], enabled=False)] + fresh[1:]):
            with self.assertRaises(ValueError):
                smoke.validate_fresh_module_choices(bad, 147, "0.0.23")
        old = [dict(id=smoke.TASKS, enabled=False, pinned=False)]
        for new in (old, [dict(old[0], inStatusMenu=False)]):
            self.assertTrue(upgrade.preserved_choices(old, new, 145, 147))
        for new in (dict(old[0], inStatusMenu=True), dict(old[0], enabled=True), dict(old[0], inStatusMenu=0)):
            self.assertFalse(upgrade.preserved_choices(old, [new], 145, 147))

        ordered = old + [dict(id=smoke.VOICE, enabled=True, pinned=True)]
        self.assertFalse(upgrade.preserved_choices(ordered, ordered[::-1], 145, 147))

    def test_every_installed_module_is_signature_checked(self):
        driver = smoke.Smoke.__new__(smoke.Smoke)
        driver.catalog = {"modules": [dict(id=i, bundleName=i+".bundle", bundleIdentifier=i)
                                      for i in (smoke.LYRICS, smoke.RIFTLET)]}
        for ids in ([smoke.LYRICS], [smoke.LYRICS, smoke.RIFTLET]):
            with patch.object(driver, "signature") as verify:
                driver.verify_installed_signatures(dict(root="/test", active="new", installedReceiptSHA256=dict.fromkeys(ids)))
                self.assertEqual([args[1] for args, _ in verify.call_args_list], ids)

    def test_finder_installation_requires_an_unused_applications_target(self):
        import tempfile
        with tempfile.TemporaryDirectory() as folder:
            driver = object.__new__(smoke.Smoke)
            driver.work = Path(folder).resolve()
            driver.app = driver.work / "Applications/Nearpane.app"
            driver.app.parent.mkdir()
            target = patch.object(smoke, "INSTALL_APP", driver.app)
            target.start()
            self.addCleanup(target.stop)
            source = driver.work / "mount/Nearpane.app"
            source.mkdir(parents=True)
            driver.console_ready = True
            driver.receipt = {}
            def copy(label, args, **options):
                self.assertEqual(args[0], "/usr/bin/osascript")
                self.assertEqual(args[-2:], [source, driver.app.parent])
                self.assertIn("without replacing", args[2])
                driver.app.mkdir()
                return SimpleNamespace(returncode=0, stdout=str(driver.app).encode())
            driver.run = copy
            with patch.dict(smoke.os.environ, RUNNER_ENVIRONMENT="self-hosted"):
                with self.assertRaises(ValueError):
                    driver.copy_from_disk_image(source)
            with patch.dict(smoke.os.environ, RUNNER_ENVIRONMENT="github-hosted"):
                with self.assertRaises(ValueError):
                    driver.copy_from_disk_image(driver.work)
                driver.app.symlink_to(driver.work / "missing")
                with self.assertRaises(FileExistsError):
                    driver.copy_from_disk_image(source)
                driver.app.unlink()
                driver.copy_from_disk_image(source)
                self.assertEqual(driver.receipt["installMethod"], "Finder")
                with self.assertRaises(FileExistsError):
                    driver.copy_from_disk_image(source)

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
