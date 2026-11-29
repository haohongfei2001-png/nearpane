#!/usr/bin/env python3
"""Exercise public package rejection gates without signing or publishing anything."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("public_release", Path(__file__).with_name("public-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


def catalog():
    return {"format": 1, "hostBuild": release.BUILD, "modules": [
        {"id": module_id, "version": release.VERSION, "bundleName": name,
         "bundleIdentifier": "com.holdsnow.nearpane.module." + slug,
         "archiveName": f"Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip",
         "sha256": "a" * 64, "byteCount": 4096,
         "url": release.DOWNLOAD_BASE + f"/Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip",
         "teamID": release.TEAM, "minimumHostBuild": release.BUILD,
         "maximumHostBuild": release.BUILD, "preinstalled": preinstalled}
        for slug, module_id, name, preinstalled in release.MODULES]}


class PublicReleaseGates(unittest.TestCase):
    def test_catalog_has_only_two_official_modules_and_music_preinstalled(self):
        release.validate_catalog(catalog())
        for mutate in (
            lambda c: c["modules"].append(copy.deepcopy(c["modules"][0])),
            lambda c: c["modules"][1].update(preinstalled=True),
            lambda c: c["modules"][0].update(url="https://github.com/haohongfei2001-png/nearpane/releases/latest/download/appcast.xml"),
            lambda c: c["modules"][0].update(url=c["modules"][0]["url"].replace(release.MODULE_TAG, release.TAG)),
            lambda c: c["modules"][0].update(teamID="WRONGTEAM0"),
            lambda c: c["modules"][0].update(sha256="unknown"),
            lambda c: c["modules"][0].update(maximumHostBuild=99),
            lambda c: c["modules"][0].update(bundleName="../../Nearpane.app"),
            lambda c: c["modules"][0].update(byteCount=True),
        ):
            bad = catalog(); mutate(bad)
            with self.assertRaises(ValueError): release.validate_catalog(bad)

    def test_no_go_for_old_code_missing_evidence_or_modified_receipt(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            evidence = root / "native.json"
            evidence.write_text('{"observation":"real receipt supplied by verifier"}')
            entry = {"path": evidence.name, "sha256": release.sha(evidence)}
            package = {"sourceRevision": "a" * 40, "app": {"executableSHA256": "b" * 64}}
            receipt = {"format": 1, "sourceRevision": package["sourceRevision"],
                "executableSHA256": package["app"]["executableSHA256"],
                "checks": {key: {"status": "PASS", "evidence": [entry]} for key in release.REQUIRED_CHECKS}}
            release.validate_acceptance(receipt, package, root)
            for mutate in (
                lambda r: r.update(sourceRevision="c" * 40),
                lambda r: r.update(executableSHA256="d" * 64),
                lambda r: r["checks"].pop("real_music_playback"),
                lambda r: r["checks"]["real_music_playback"].update(status="BLOCKED"),
                lambda r: r["checks"]["real_music_playback"].update(evidence=[]),
                lambda r: r["checks"]["real_music_playback"].update(evidence=[{"path": "../outside", "sha256": "a" * 64}]),
            ):
                bad = copy.deepcopy(receipt); mutate(bad)
                with self.assertRaises(ValueError): release.validate_acceptance(bad, package, root)
            staged = copy.deepcopy(receipt)
            staged["checks"]["website_download_readback"] = {"status": "NOT_RUN", "evidence": []}
            release.validate_acceptance(staged, package, root, prepublish=True)
            with self.assertRaises(ValueError): release.validate_acceptance(staged, package, root)
            staged["checks"]["real_music_playback"] = {"status": "NOT_RUN", "evidence": []}
            with self.assertRaises(ValueError): release.validate_acceptance(staged, package, root, prepublish=True)
            evidence.write_text("changed after review")
            with self.assertRaises(ValueError): release.validate_acceptance(receipt, package, root)

    def test_resource_symlink_must_stay_inside_module(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = root / "module"; bundle.mkdir()
            (bundle / "payload").write_bytes(b"real payload")
            (bundle / "local").symlink_to("payload")
            self.assertIn("local", release.file_inventory(bundle))
            (root / "outside").write_bytes(b"must not package")
            (bundle / "outside").symlink_to("../outside")
            with self.assertRaises(ValueError): release.file_inventory(bundle)


if __name__ == "__main__": unittest.main()
