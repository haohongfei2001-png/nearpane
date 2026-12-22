#!/usr/bin/env python3
"""Check fixed-candidate admission without downloading, opening or installing it."""
import copy
import json
import importlib.util
import json
import sys
from unittest.mock import patch
import tempfile
import uuid
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent / "acceptance"))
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


class R4InstallationAdmission(unittest.TestCase):
    def setUp(self):
        self.args = SimpleNamespace(mode="r4-installation-smoke", expected_source="a" * 40,
                                    release_id=81, asset_id=72, sha256="b" * 64, spaces_asset_id=None)
        self.package = {"version": "0.1.0", "build": 106, "sourceRevision": self.args.expected_source,
                        "sourceState": "clean", "signing": "DEVELOPER_ID", "installer": {"appStapled": True},
                        "artifacts": {"Nearpane-0.1.0-106-arm64.dmg": {"byteCount": 1024, "sha256": self.args.sha256}}}
        self.asset = {"id":72, "name":"Nearpane-0.1.0-106-arm64.dmg", "state":"uploaded",
                      "size":1024, "digest":"sha256:" + self.args.sha256}
        self.release = {"id":81, "draft":True, "prerelease":True, "published_at":None,
                        "tag_name":"nearpane-engineering-r4-install-0.1.0-106-aaaaaaaaaaaa",
                        "target_commitish":self.args.expected_source, "assets":[self.asset]}
        self.modules = [{"id":i, "preinstalled":i == smoke.LYRICS, "teamID":smoke.TEAM}
                        for i in (smoke.LYRICS, smoke.RIFTLET, smoke.SPACES)]

    def test_only_dedicated_single_original_dmg(self):
        self.assertEqual(smoke.fixed_draft_asset(self.release, self.args, self.package), self.asset)
        for change in (lambda x:x.update(id=82), lambda x:x.update(tag_name="nearpane-engineering-0.0.1-105-candidate"),
                       lambda x:x.update(tag_name=x["tag_name"]+"-other"), lambda x:x["assets"].append({"id":999}),
                       lambda x:x["assets"][0].pop("digest"), lambda x:x.update(target_commitish="main")):
            release = copy.deepcopy(self.release)
            change(release)
            with self.assertRaises(ValueError):
                smoke.fixed_draft_asset(release, self.args, self.package)
        self.args.release_id = self.release["id"] = 462419585
        with self.assertRaises(ValueError):
            smoke.fixed_draft_asset(self.release, self.args, self.package)

    def test_two_asset_draft_binds_both_github_ids_to_the_original_receipt_and_catalog(self):
        name = "Nearpane-0.1.0-106-spaces.zip"
        sealed = {"byteCount": 200, "sha256": "5" * 64}
        self.package["artifacts"][name] = sealed
        self.package["modules"] = [{"id": smoke.SPACES, "archiveName": name, **sealed}]
        self.args.spaces_asset_id = 99
        self.release["assets"].insert(0, {"id": 99, "name": name, "size": 200,
                                          "state": "uploaded", "digest": "sha256:" + sealed["sha256"]})
        self.assertEqual(smoke.fixed_draft_asset(self.release, self.args, self.package), self.asset)
        for edit in (lambda d: d["assets"][0].update(name="another.zip"), lambda d: d["assets"][0].update(id=72),
                     lambda d: d["assets"][0].update(size=False), lambda d: d["assets"][0].update(digest="sha256:" + "6"*64),
                     lambda d: d["assets"].append(self.asset), lambda d: d.update(id=464106346)):
            changed = copy.deepcopy(self.release)
            edit(changed)
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                smoke.fixed_draft_asset(changed, self.args, self.package)
        self.package["modules"][0]["sha256"] = "a" * 64
        with self.assertRaisesRegex(ValueError, "catalog"):
            smoke.fixed_draft_asset(self.release, self.args, self.package)

    def test_r4_and_105_are_distinct_copy_routes(self):
        info = {"CFBundleIdentifier":smoke.HOST,"CFBundleShortVersionString":"0.1.0","CFBundleVersion":"106",
                "NearpaneSourceRevision":self.args.expected_source,"NearpaneSourceState":"clean","NearpaneReleasePreset":"0.1.0"}
        smoke.validate_app_identity(info, self.args.expected_source, "0.1.0", "106")
        with self.assertRaises(ValueError):
            smoke.validate_app_identity(info, self.args.expected_source)
        driver = object.__new__(smoke.Smoke)
        driver.session, driver.app, driver.args = Path("/helper"), Path("/Applications/Nearpane.app"), self.args
        driver.build, driver.version, driver.receipt = "106","0.1.0",{"executableSHA256":"c"*64}
        target = {"pid":10,"birthSeconds":123,"birthMicros":456,"bundleID":smoke.HOST,
                  "bundlePath":str(driver.app),"liveCDHash":"d"*40}
        self.assertEqual(driver.copy_arguments("inspect-installation-copy", target)[-3:],
                         ["106","0.1.0","r4-installation-smoke"])

    def test_frozen_r4_package_and_catalog_explicit(self):
        package = {"version":"0.1.0","build":106,"sourceRevision":self.args.expected_source,"sourceState":"clean",
                   "signing":"DEVELOPER_ID","artifacts":{self.asset["name"]:{"sha256":self.args.sha256,"byteCount":1024}},
                   "app":{"stageEngineABI":1,"bundleTreeSHA256":"1"*64,"executableSHA256":"2"*64,
                          "spacesWorkerSHA256":"3"*64,"hostCDHash":"4"*40},"installer":{"appStapled":True},"modules":self.modules}
        self.assertEqual(smoke.r4_artifact(package,self.args)["byteCount"],1024)
        for key,value in (("stageEngineABI",True),("spacesWorkerSHA256","missing"),("hostCDHash","bad")):
            copy_ = copy.deepcopy(package);copy_["app"][key]=value
            with self.assertRaises(ValueError):smoke.r4_artifact(copy_,self.args)
        catalog={"format":1,"hostBuild":106,"modules":list(reversed(self.modules))}
        smoke.r4_catalog(catalog,package)
        for rows in (self.modules[:2],self.modules+[self.modules[0]],[{**r,"preinstalled":True} for r in self.modules],
                     self.modules + [{"id": smoke.NOTEBOOK, "preinstalled": True, "teamID": smoke.TEAM}]):
            with self.assertRaises(ValueError):smoke.r4_catalog({**catalog,"modules":rows},package)

    def test_r4_host_keeps_embedded_modules_separate_from_downloaded_packages(self):
        modules = [{"id": key, "enabled": key in (smoke.LYRICS, smoke.NOTEBOOK)}
                   for key in (smoke.LYRICS, smoke.RIFTLET, smoke.SPACES,
                               smoke.NOTEBOOK, smoke.FILES, smoke.TASKS)]
        smoke.validate_fresh_module_choices(modules, r4=True)
        for bad in (modules[:-1], modules + [dict(modules[-1])],
                    [{**row, "enabled": False} if row["id"] == smoke.NOTEBOOK else row for row in modules],
                    [{**row, "enabled": True} if row["id"] == smoke.SPACES else row for row in modules],
                    [{**row, "enabled": True} if row["id"] == smoke.RIFTLET else row for row in modules]):
            with self.assertRaises(ValueError):
                smoke.validate_fresh_module_choices(bad, r4=True)

    def test_future_r4_draft_uses_frozen_preset_and_compares_actual_build(self):
        source = self.args.expected_source
        self.package.update(build=108, notarization="ACCEPTED_APP_MODULE_AND_DMG")
        name = "Nearpane-0.1.0-108-arm64.dmg"
        self.package["artifacts"][name] = self.package["artifacts"].pop(self.asset["name"])
        self.release["tag_name"] = f"nearpane-engineering-r4-install-0.1.0-108-{source[:12]}"
        self.asset["name"] = name
        raw = json.dumps(self.package).encode()
        with patch("r4_install_draft.subprocess.check_output", return_value=raw) as git:
            self.assertEqual(smoke.committed_package(Path("/repo"), source, ("0.1.0", 108)), raw)
            self.assertIn("r4-108-signed-aaaaaaaa/", git.call_args.args[0][-1])
            with self.assertRaises(ValueError):
                smoke.committed_package(Path("/repo"), source, ("0.1.0", 106))
        self.assertEqual(smoke.fixed_draft_asset(self.release, self.args, self.package), self.asset)
        info = {"CFBundleIdentifier": smoke.HOST, "CFBundleShortVersionString": "0.1.0",
                "CFBundleVersion": "108", "NearpaneSourceRevision": source,
                "NearpaneSourceState": "clean", "NearpaneReleasePreset": "0.1.0"}
        smoke.validate_app_identity(info, source, "0.1.0", "108")
        with self.assertRaises(ValueError):
            smoke.validate_app_identity(info, source, "0.1.0", "106")

    def test_cohort_profile_keeps_original_directory_and_only_bundled_music(self):
        with tempfile.TemporaryDirectory() as td:
            driver=object.__new__(smoke.Smoke);driver.r4=True;driver.support=Path(td).resolve()
            root=driver.support/"Nearpane Alpha Profiles";active=str(uuid.uuid4());gen=root/"generations"/active
            mod=gen/"Nearpane/Modules/Installed"/smoke.LYRICS;mod.mkdir(parents=True)
            (root/"profile-index.json").write_text(json.dumps({"format":1,"active":active}))
            (gen/"profile.version").write_bytes(b"Nearpane P5.3\n")
            config=gen/"Nearpane/host-configuration.json"
            choices = [{"id": row["id"], "enabled": row["id"] == smoke.LYRICS} for row in self.modules]
            choices.append({"id": smoke.NOTEBOOK, "enabled": True})
            choices.extend({"id": key, "enabled": False} for key in (smoke.FILES, smoke.TASKS))
            config.write_text(json.dumps({"modules": choices}))
            driver.catalog={"modules":[{"id":smoke.LYRICS,"sha256":"a"*64,"version":"0.1.0"}]}
            (mod/"install-receipt.json").write_text(json.dumps({"id":smoke.LYRICS,"archiveSHA256":"a"*64,"version":"0.1.0"}))
            first=driver.profile()
            self.assertEqual(first,driver.profile())
            config.write_text(config.read_text().replace('"modules"', '"changed":true,"modules"'))
            self.assertNotEqual(first,driver.profile())
            (mod.parent/smoke.SPACES).mkdir()
            with self.assertRaises(ValueError):driver.profile()


if __name__ == "__main__":
    unittest.main()
