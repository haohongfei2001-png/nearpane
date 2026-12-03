#!/usr/bin/env python3
"""Exercise public package rejection gates without signing or publishing anything."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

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


def hypothetical_101_pin():
    # Test-only registration: never an assertion that these bytes were signed or
    # published. Production gains a 101 entry only from the actual new candidate.
    return {"hostBuild": 101, "moduleTag": "nearpane-modules-0.0.0-101",
            "sourceRevision": "1" * 40, "hostExecutableSHA256": "2" * 64,
            "sha256": "3" * 64, "byteCount": 300001}


class PublicReleaseGates(unittest.TestCase):
    def test_current_identity_uses_info_and_preserves_historical_pin(self):
        self.assertEqual(release.VERSION, release.RELEASE_IDENTITY["CFBundleShortVersionString"])
        self.assertEqual(str(release.BUILD), release.RELEASE_IDENTITY["CFBundleVersion"])
        preset = (Path(__file__).resolve().parents[1] / "Sources/NearpaneCore/PublicReleasePreset.swift").read_text()
        self.assertEqual(re.search(r'public static let version = "([^"]+)"', preset).group(1), release.VERSION)
        self.assertEqual(int(re.search(r'public static let build = ([0-9]+)', preset).group(1)), release.BUILD)
        self.assertEqual(release.MODULE_TAG, f"nearpane-modules-{release.VERSION}-{release.BUILD}")
        self.assertEqual(release.PUBLISHED_RIFTLET_BY_TAG[release.PUBLISHED_RIFTLET["moduleTag"]],
                         release.PUBLISHED_RIFTLET)

    def test_published_riftlet_reuse_rejects_other_host_or_archive_identity(self):
        pins = [release.PUBLISHED_RIFTLET, hypothetical_101_pin()]
        for pin in pins:
            tag = pin["moduleTag"]
            with self.subTest(tag=tag), patch.dict(release.PUBLISHED_RIFTLET_BY_TAG,
                    {p["moduleTag"]: p for p in pins}, clear=True), patch.multiple(
                    release, BUILD=pin["hostBuild"], MODULE_TAG=tag,
                    DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
                self.assertEqual(release.published_riftlet_pin(), pin)
                self.assertTrue(release.requires_published_riftlet())
                self.check_published_riftlet_reuse_identity(pin)

    def check_published_riftlet_reuse_identity(self, pin):
        value = catalog()
        value["modules"][1].update(sha256=pin["sha256"], byteCount=pin["byteCount"])
        metadata = {"NearpaneSourceRevision": pin["sourceRevision"]}
        host = {"executableSHA256": pin["hostExecutableSHA256"]}
        self.assertEqual(release.published_riftlet_item(value, metadata, host), value["modules"][1])
        for mutate in (
            lambda c, m, h: c["modules"][1].update(sha256="e" * 64),
            lambda c, m, h: c["modules"][1].update(byteCount=c["modules"][1]["byteCount"] + 1),
            lambda c, m, h: c["modules"][1].update(teamID="WRONGTEAM0"),
            lambda c, m, h: c["modules"][1].update(url=c["modules"][1]["url"].replace(pin["moduleTag"], "another-tag")),
            lambda c, m, h: m.update(NearpaneSourceRevision="b" * 40),
            lambda c, m, h: h.update(executableSHA256="c" * 64),
        ):
            changed, info, verification = copy.deepcopy((value, metadata, host))
            mutate(changed, info, verification)
            with self.assertRaises(ValueError): release.published_riftlet_item(changed, info, verification)

    def test_registered_101_cannot_resign_without_original_candidate(self):
        pin = hypothetical_101_pin()
        with tempfile.TemporaryDirectory() as tmp:
            source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
            source.mkdir()
            with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG, {pin["moduleTag"]: pin}), \
                    patch.multiple(release, BUILD=101, MODULE_TAG=pin["moduleTag"]), \
                    patch.object(release.sys, "platform", "darwin"), \
                    patch.object(release, "signer") as signer:
                with self.assertRaisesRegex(ValueError, "require --reuse-modules-from"):
                    release.prepare(source, output, "installed-product")
                signer.assert_not_called()
                self.assertFalse(output.exists())

    def test_unregistered_build_cannot_reuse_another_tag_and_invalid_pin_fails_closed(self):
        tag = "nearpane-modules-0.0.0-102"
        with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG,
                        {release.PUBLISHED_RIFTLET["moduleTag"]: release.PUBLISHED_RIFTLET}, clear=True), \
                patch.multiple(release, BUILD=102, MODULE_TAG=tag,
                               DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
            self.assertIsNone(release.published_riftlet_pin())
            self.assertFalse(release.requires_published_riftlet())
            with self.assertRaisesRegex(ValueError, "different host build/tag"):
                release.published_riftlet_item(catalog(), {}, {})
            with tempfile.TemporaryDirectory() as tmp:
                source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
                source.mkdir()
                with patch.object(release.sys, "platform", "darwin"), \
                        patch.object(release, "signer") as signer:
                    with self.assertRaisesRegex(ValueError, "No frozen Riftlet resource"):
                        release.prepare(source, output, "installed-product", Path(tmp) / "old-candidate")
                    signer.assert_not_called()
                    self.assertFalse(output.exists())
            with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG, {tag: release.PUBLISHED_RIFTLET}):
                with self.assertRaisesRegex(ValueError, "different host build/tag"):
                    release.requires_published_riftlet()

    def test_all_published_modules_keep_their_original_source_and_bytes(self):
        for version, build in (("0.0.0", 101), ("0.0.2", 107)):
            tag = f"nearpane-modules-{version}-{build}"
            with self.subTest(tag=tag), patch.multiple(release, VERSION=version, BUILD=build, MODULE_TAG=tag,
                    DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
                self.check_all_published_modules_keep_their_original_source_and_bytes(release.published_modules_pin())
                with tempfile.TemporaryDirectory() as tmp:
                    source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
                    source.mkdir()
                    with patch.object(release.sys, "platform", "darwin"), self.assertRaisesRegex(ValueError, "require --reuse-modules-from"):
                        release.prepare(source, output, "installed-product")
                    self.assertFalse(output.exists())
            with patch.multiple(release, BUILD=build + 1, MODULE_TAG=tag), self.assertRaisesRegex(ValueError, "different host build/tag"):
                release.published_modules_pin()

    def check_all_published_modules_keep_their_original_source_and_bytes(self, pin):
        value = catalog()
        for item in value['modules']:
            item.update(pin['modules'][item['id']])
        metadata = {'NearpaneSourceRevision': pin['sourceRevision']}
        origin = {'executableSHA256': pin['hostExecutableSHA256'], 'bundleTreeSHA256': pin['hostBundleTreeSHA256']}
        release.validate_published_modules(value, metadata, origin)
        for mutate in (
            lambda c, m, h: c['modules'][0].update(sha256='a' * 64),
            lambda c, m, h: c['modules'][1].update(byteCount=c['modules'][1]['byteCount'] + 1),
            lambda c, m, h: m.update(NearpaneSourceRevision='e' * 40),
            lambda c, m, h: h.update(bundleTreeSHA256='f' * 64),
            lambda c, m, h: h.update(executableSHA256='f' * 64),
        ):
            changed, identity, verification = copy.deepcopy((value, metadata, origin))
            mutate(changed, identity, verification)
            with self.assertRaises(ValueError):
                release.validate_published_modules(changed, identity, verification)

    def test_framework_archive_accepts_internal_links_and_rejects_escaping_or_cycles(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / 'music.zip'
            root = 'LyricTile.nearmodule'
            for target, accepted in (("Versions/A/code", True), ("../../outside", False), ("link", False)):
                with zipfile.ZipFile(archive, 'w') as zipped:
                    zipped.writestr(root + '/Versions/A/code', b'framework code')
                    link = zipfile.ZipInfo(root + '/link')
                    link.create_system = 3; link.external_attr = 0o120777 << 16
                    zipped.writestr(link, target)
                if accepted:
                    release.verify_module_archive_paths(archive, root)
                else:
                    with self.assertRaises(ValueError): release.verify_module_archive_paths(archive, root)

    def test_automatic_update_is_the_only_added_acceptance_gate(self):
        self.assertEqual(len(release.REQUIRED_CHECKS), 18)
        self.assertEqual(release.REQUIRED_CHECKS[-1], 'application_automatic_update')

    def test_resource_reuse_requires_identical_info_upstream_and_runtime_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundles = [Path(tmp) / name for name in ("staged", "published")]
            for bundle in bundles:
                (bundle / "Contents/Resources/Upstream").mkdir(parents=True)
                release.write_plist(bundle / "Contents/Info.plist", {"CFBundleIdentifier": "example.resource", "CFBundleVersion": "100"})
                (bundle / "Contents/Resources/current.js").write_text("resource program")
                (bundle / "Contents/Resources/Upstream/source.json").write_text('{"commit":"pinned"}')
                (bundle / "Contents/_CodeSignature").mkdir()
                (bundle / "Contents/_CodeSignature/CodeResources").write_text(bundle.name)
            staged, published = bundles
            release.compare_resource_payloads(staged, published)
            for relative in ("Contents/Info.plist", "Contents/Resources/current.js", "Contents/Resources/Upstream/source.json"):
                path = staged / relative
                original = path.read_bytes()
                if path.name == "Info.plist":
                    release.write_plist(path, {"CFBundleIdentifier": "example.resource", "CFBundleVersion": "101"})
                else:
                    path.write_bytes(original + b"changed")
                with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
                path.write_bytes(original)
            extra = staged / "Contents/Resources/extra"
            extra.write_bytes(b"untracked resource")
            with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
            extra.unlink()
            original = (staged / "Contents/Resources/current.js").read_bytes()
            (staged / "Contents/Resources/current.js").unlink()
            with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
            (staged / "Contents/Resources/current.js").write_bytes(original)
            extra.symlink_to("current.js")
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)
            extra.unlink()
            extra.write_bytes(next(iter(release.signing.gate.MAGICS)) + b"native payload")
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)
            extra.unlink()
            release.write_plist(staged / "Contents/Info.plist", {"CFBundleExecutable": "helper"})
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)

    def test_resource_archive_rejects_traversal_extra_roots_duplicates_and_links(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "module.zip"
            safe = "Riftlet.nearmodule/Contents/Info.plist"
            with zipfile.ZipFile(archive, "w") as zipped: zipped.writestr(safe, b"resource")
            release.verify_resource_archive_paths(archive, "Riftlet.nearmodule")
            link = zipfile.ZipInfo("Riftlet.nearmodule/link")
            link.create_system = 3
            link.external_attr = 0o120777 << 16
            for bad in ("Riftlet.nearmodule/../../outside", "/absolute", "other-root/file",
                        "__MACOSX/extra", "Riftlet.nearmodule\\outside", safe, link):
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore", UserWarning)
                    with zipfile.ZipFile(archive, "w") as zipped:
                        zipped.writestr(safe, b"resource")
                        zipped.writestr(bad, b"outside")
                with self.assertRaises(ValueError): release.verify_resource_archive_paths(archive, "Riftlet.nearmodule")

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
            staged = copy.deepcopy(receipt)
            staged['checks']['website_download_readback'] = {'status': 'NOT_RUN', 'evidence': []}
            staged['checks']['application_automatic_update'] = {'status': 'NOT_RUN', 'evidence': []}
            with self.assertRaisesRegex(ValueError, 'application_automatic_update'):
                release.validate_acceptance(staged, package, root, prepublish=True)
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
