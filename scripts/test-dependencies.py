#!/usr/bin/env python3
"""Network-free regression checks for the locked source boundary."""
import hashlib
import difflib
import importlib.util
import io
import json
from pathlib import Path
import tarfile
import shutil
import tempfile
import unittest
from unittest.mock import patch

from domain_resources import verify_module_samples

spec = importlib.util.spec_from_file_location("domain_resolver", Path(__file__).with_name("prepare-domains.py"))
resolver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(resolver)
COMMIT = "a" * 40
FILES = {"Sources/one.swift": b"first", "Sources/two.swift": b"second"}


class HostArtworkTests(unittest.TestCase):
    def test_staged_artwork_requires_all_and_only_original_local_files(self):
        source = Path(__file__).resolve().parents[1] / "Resources/ModuleSamples"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "ModuleSamples"
            with self.assertRaises(ValueError):
                verify_module_samples(root)
            folder.symlink_to(source)
            with self.assertRaises(ValueError):
                verify_module_samples(root)
            folder.unlink()
            shutil.copytree(source, folder)
            verify_module_samples(root)
            extra = folder / "Unlisted.jpg"
            extra.write_bytes(b"extra")
            with self.assertRaises(ValueError):
                verify_module_samples(root)
            extra.unlink()
            for item in list(folder.iterdir()):
                with self.subTest(sample=item.name):
                    data = item.read_bytes()
                    item.write_bytes(data[:-1] + bytes([data[-1] ^ 1]))
                    with self.assertRaises(ValueError):
                        verify_module_samples(root)
                    item.unlink()
                    with self.assertRaises(ValueError):
                        verify_module_samples(root)
                    item.symlink_to(source / item.name)
                    with self.assertRaises(ValueError):
                        verify_module_samples(root)
                    item.unlink()
                    item.write_bytes(data)
            verify_module_samples(root)


class SaytileRuntimeTests(unittest.TestCase):
    def test_offline_worktree_requires_verified_image_before_build(self):
        spec = importlib.util.spec_from_file_location("runtime", Path(__file__).with_name("prepare-saytile-runtime.py"))
        runtime = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runtime)
        with tempfile.TemporaryDirectory() as tmp, patch.dict(runtime.os.environ, {"NEARPANE_OFFLINE": "1"}), \
                patch.object(Path, "home", return_value=Path(tmp)), patch.object(runtime.subprocess, "run") as network:
            runtime.ROOT = Path(tmp) / "first"
            runtime.DMG = hashlib.sha256(b"fixture").hexdigest()
            with self.assertRaisesRegex(SystemExit, "Missing pinned"):
                runtime.prepare()
            original = runtime.ROOT / ".build/saytile-021/saytile.dmg"
            original.write_bytes(b"fixture")
            self.assertEqual(runtime.prepare(), original)
            runtime.ROOT = Path(tmp) / "second"
            copied = runtime.prepare()
            self.assertEqual(copied.read_bytes(), b"fixture")
            copied.write_bytes(b"invalid")
            with self.assertRaisesRegex(SystemExit, "Unexpected"):
                runtime.prepare()
            copied.unlink()
            shared, = (Path(tmp) / "Library/Caches/Nearpane/BuildInputs").glob("*.dmg")
            shared.write_bytes(b"invalid")
            with self.assertRaisesRegex(SystemExit, "Unexpected"):
                runtime.prepare()
            self.assertFalse(copied.exists())
            network.assert_not_called()


class PackagedWindowEngineTests(unittest.TestCase):
    def test_only_the_reviewed_installed_guest_rule_and_pin_are_admitted(self):
        spec = importlib.util.spec_from_file_location("package_verifier", Path(__file__).with_name("verify-packages.py"))
        verifier = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(verifier)
        rule = verifier.FIXTURE_REQUIREMENT
        pin = verifier.ENROLLED_FIXTURE_CDHASH
        def image(*records):
            return b"\x00" + b"\x00".join(records) + b"\x00"

        verifier.verify_fixture_boundary(image(rule, pin))
        verifier.verify_fixture_boundary(image(b"no fixture route"))
        loose = b'identifier "com.holdsnow.nearpane.engine-fixture.a"'
        for invalid in (image(rule), image(rule, b"0" * 40), image(loose, pin),
                        image(rule + b" or always", pin), image(b"always or " + rule, pin),
                        image(rule.replace(b"ZB9D4T66QB", b"OTHERTEAM1"), pin),
                        image(rule, pin, loose), image(rule, pin, b"np_is_enrolled_fixture"),
                        image(rule, pin, b"np_fixture_corner_unposted_mouse"), image(rule, pin, b"SLSOrderWindow")):
            with self.subTest(image=invalid), self.assertRaises(ValueError):
                verifier.verify_fixture_boundary(invalid)


class PrivateWindowSourceTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("package_verifier", Path(__file__).with_name("verify-packages.py"))
        self.verifier = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.verifier)
        self.path = self.verifier.ROOT / "Sources/NearpaneHost/ExperienceV23DesktopPrivacy.swift"
        self.source = self.path.read_bytes()

    def test_reviewed_identity_path_and_all_current_host_sources_are_admitted(self):
        self.verifier.verify_private_window_source(self.path, self.source)
        for module in ("NearpaneCore", "NearpaneHost", "NearpaneUI", "NearpaneWindowEngine"):
            for path in (self.verifier.ROOT / "Sources" / module).rglob("*.swift"):
                self.verifier.verify_private_window_source(path, path.read_bytes())

    def test_identity_path_does_not_allow_private_symbols_or_loading(self):
        additions = [b'\nlet handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)',
                     b'\nlet handle = dlopen(allowed.keys.first!, RTLD_NOW)',
                     b'\nlet lookup = dlsym(handle, symbol)',
                     b'\nlet lookup = CFBundleGetFunctionPointerForName(bundle, symbol)']
        additions += [b"\n" + name + b"()" for name in self.verifier.PRIVATE_WINDOW_NAMES[1:]]
        for extra in additions:
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                self.verifier.verify_private_window_source(self.path, self.source + extra)

    def test_identity_exception_is_scoped_to_one_exact_dictionary_entry(self):
        entry = self.verifier.WINDOW_SERVER_OWNER_ENTRY
        other_path = self.path.with_name("Other.swift")
        cases = [(other_path, self.source), (self.path, self.source + entry),
                 (self.path, self.source.replace(b'"com.apple.WindowServer"', b'"com.example.other"')),
                 (self.path, self.source.replace(b"Versions/A/Resources/WindowServer", b"Versions/B/Resources/WindowServer")),
                 (self.path, self.source.replace(b"let allowed = [", b"let other = [")),
                 (self.path, b'let path = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer"')]
        for path, source in cases:
            with self.subTest(path=path, source=source), self.assertRaises(ValueError):
                self.verifier.verify_private_window_source(path, source)


def fixture():
    hashes = {p: hashlib.sha256(b).hexdigest() for p, b in FILES.items()}
    return dict(repository="example/Upstream", commit=COMMIT, treeSHA256=resolver.tree_hash(hashes),
                sources=["Sources"], hostSources=[], notices=[], files=hashes)


def archive(files, commit=COMMIT):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode="w:gz", format=tarfile.PAX_FORMAT, pax_headers={"comment": commit}) as tgz:
        for path, value in files.items():
            entry = tarfile.TarInfo("Upstream-" + COMMIT + "/" + path)
            entry.size = len(value)
            tgz.addfile(entry, io.BytesIO(value))
    data.seek(0)
    return data


class DependencyTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parents[1] / "build")
        self.addCleanup(self.scratch.cleanup)
        self.cache = Path(self.scratch.name)
        self.pin = fixture()

    def test_wrong_commit_and_incomplete_or_tampered_stream_are_never_published(self):
        for payload in (archive(FILES, "b"*40), archive({"Sources/one.swift": b"first"}),
                        archive(dict(FILES, **{"Sources/two.swift": b"altered"}))):
            with self.subTest(), patch.object(resolver, "remote", return_value=payload):
                with self.assertRaises(resolver.DependencyError):
                    resolver.prepare(self.cache, self.pin, False)
                self.assertEqual(list(self.cache.iterdir()), [])

    def test_download_failure_and_empty_offline_cache_fail_closed(self):
        with patch.object(resolver, "remote", side_effect=OSError("network unavailable")) as fetch:
            with self.assertRaisesRegex(resolver.DependencyError, "Offline cache missing"):
                resolver.prepare(self.cache, self.pin, True)
            fetch.assert_not_called()
            with self.assertRaisesRegex(resolver.DependencyError, COMMIT):
                resolver.prepare(self.cache, self.pin, False)
        self.assertEqual(list(self.cache.iterdir()), [])

    def test_cache_reuse_checks_every_byte_even_without_network(self):
        with patch.object(resolver, "remote", return_value=archive(FILES)):
            dest = resolver.prepare(self.cache, self.pin, False)
        with patch.object(resolver, "remote", side_effect=AssertionError("offline network use")):
            self.assertEqual(resolver.prepare(self.cache, self.pin, True), dest)
            (dest / "Sources/one.swift").write_bytes(b"changed")
            with self.assertRaisesRegex(resolver.DependencyError, "checksum mismatch"):
                resolver.prepare(self.cache, self.pin, True)

    def test_unlisted_compiler_input_or_link_invalidates_cache(self):
        with patch.object(resolver, "remote", return_value=archive(FILES)):
            dest = resolver.prepare(self.cache, self.pin, False)
        extra = dest / "Sources/unlisted.swift"
        extra.write_bytes(b"extra")
        with self.assertRaisesRegex(resolver.DependencyError, "Unexpected cache file"):
            resolver.verify(dest, self.pin)
        extra.unlink()
        (dest / "alias").symlink_to(dest / "Sources", target_is_directory=True)
        with self.assertRaisesRegex(resolver.DependencyError, "symlink"):
            resolver.verify(dest, self.pin)

    def test_checked_in_lock_is_self_consistent(self):
        lock = json.loads(resolver.LOCK.read_text())
        for pin in lock["domains"].values():
            resolver.validate(pin)
            self.assertIn("upstreamBuild", pin)
            self.assertEqual(resolver.source_receipt(pin)["upstreamBuild"], pin["upstreamBuild"])
            self.assertIn("latestStableRelease", pin)
            self.assertEqual(resolver.source_receipt(pin)["latestStableRelease"], pin["latestStableRelease"])
            with self.assertRaisesRegex(resolver.DependencyError, "Invalid stable release"):
                resolver.validate(dict(pin, latestStableRelease=dict(tag="v7-beta",version="7-beta",build=7,commit=COMMIT)))
            with self.assertRaisesRegex(resolver.DependencyError, "upstream product build"):
                resolver.validate(dict(pin, upstreamBuild=dict(pin["upstreamBuild"], build=0)))
            bad = dict(pin, treeSHA256="f"*64)
            with self.assertRaisesRegex(resolver.DependencyError, "inventory SHA"):
                resolver.validate(bad)
        self.assertIn("Sources/SaytileVoiceUI", lock["domains"]["saytile"]["sources"])
        self.assertNotIn("saytileUpdates", lock)

    def test_published_stable_tag_does_not_require_a_development_pull_request(self):
        stable = dict(self.pin, releaseTag="v1.0.3-zip", upstreamBuild=dict(version="1.0.3", build=29, channel="release"))
        resolver.validate(stable)
        with self.assertRaisesRegex(resolver.DependencyError, "upstream product build"):
            resolver.validate(dict(stable, upstreamBuild=dict(stable["upstreamBuild"], channel="development")))

    def test_packaged_resources_must_match_the_entire_locked_inventory(self):
        root = self.cache.resolve()
        folder = root / "Riftlet_RiftletAdapters.bundle/Contents/Resources"
        folder.mkdir(parents=True)
        asset = folder / "page.js"
        asset.write_bytes(b"reviewed")
        pin = {"files": {"Sources/RiftletAdapters/Resources/page.js": hashlib.sha256(b"reviewed").hexdigest()}}
        resolver.verify_resources(root, "riftlet", pin)
        asset.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Incorrect bundled"):
            resolver.verify_resources(root, "riftlet", pin)
        asset.unlink()
        with self.assertRaisesRegex(ValueError, "inventory differs"):
            resolver.verify_resources(root, "riftlet", pin)
        asset.write_bytes(b"reviewed")
        (folder / "unlocked.js").write_bytes(b"extra")
        with self.assertRaisesRegex(ValueError, "inventory differs"):
            resolver.verify_resources(root, "riftlet", pin)

    def test_voice_update_only_replaces_the_named_locked_sources(self):
        lock = json.loads(resolver.LOCK.read_text())
        base = lock["domains"]["saytile"]
        paths = ["Sources/SaytileKit/InputCoordinator.swift", "THIRD_PARTY_NOTICES.md"]
        files = {path: base["files"][path] for path in paths}
        updates = dict(base, sharedSources={}, sources=paths[:1], notices=paths[1:], files=files, treeSHA256=resolver.tree_hash(files))
        resolver.validate_voice_updates(base, updates)
        for bad in (dict(updates, repository="different/Upstream"),
                    dict(updates, sources=["Sources/SaytileKit"]),
                    dict(updates, sources=updates["sources"] * 2)):
            with self.subTest(), self.assertRaises(resolver.DependencyError):
                resolver.validate_voice_updates(base, bad)

    def test_voice_updates_are_exact_compiler_inputs_and_reject_redirection(self):
        upstream = self.cache / resolver.key(self.pin) / "Sources/SaytileKit"
        upstream.mkdir(parents=True)
        updates = dict(fixture(), commit="b"*40, sources=["Sources/one.swift", "Sources/two.swift"])
        for path, contents in FILES.items():
            target = self.cache / resolver.key(updates) / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(contents)
        resolver.voice_bindings(self.cache, self.pin, updates)
        bound = self.cache / ("voice-" + resolver.key(self.pin) + "-" + resolver.key(updates))
        for path, contents in FILES.items():
            self.assertEqual((bound / Path(path).name).read_bytes(), contents)
        replacement = bound / "one.swift"
        replacement.unlink()
        replacement.symlink_to(self.cache / resolver.key(updates) / "Sources/two.swift")
        with self.assertRaisesRegex(resolver.DependencyError, "Invalid binding for one.swift"):
            resolver.voice_bindings(self.cache, self.pin, updates)

    def capture_fixture(self):
        root = self.cache / "capture-repository"
        dependencies = root / "Dependencies"
        dependencies.mkdir(parents=True)
        pin = fixture()
        upstream = self.cache / resolver.key(pin) / "Sources/RiftletCapture"
        upstream.mkdir(parents=True)
        adaptation = {"addedSource": "riftlet-filtered-capture.swift", "addedSHA256": "", "files": {}}
        for name in ("InteractiveScreenshotController.swift", "InteractiveScreenshotSystemCapture.swift", "CaptureService.swift", "PrivateAssetImporter.swift"):
            before = "let original = true\n"
            after = "let reviewed = true\n"
            (upstream / name).write_text(before)
            patch_name = name + ".patch"
            patch_file = dependencies / patch_name
            patch_file.write_text("".join(difflib.unified_diff(before.splitlines(keepends=True),
                after.splitlines(keepends=True), fromfile=name, tofile=name)))
            adaptation["files"][name] = {"patch": patch_name,
                "patchSHA256": hashlib.sha256(patch_file.read_bytes()).hexdigest(),
                "compiledSHA256": hashlib.sha256(after.encode()).hexdigest()}
        (upstream / "Unchanged.swift").write_text("let untouched = true\n")
        addition = dependencies / adaptation["addedSource"]
        addition.write_text("let filtered = true\n")
        adaptation["addedSHA256"] = hashlib.sha256(addition.read_bytes()).hexdigest()
        adaptation["compiledSHA256"] = hashlib.sha256(json.dumps(adaptation,
            sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        pin["filteredCapture"] = adaptation
        return root, pin, upstream

    def test_filtered_capture_uses_derived_inputs_and_refuses_changed_cache(self):
        root, pin, upstream = self.capture_fixture()
        originals = {p.name: p.read_bytes() for p in upstream.iterdir()}
        with patch.object(resolver, "ROOT", root):
            resolver.capture_bindings(self.cache, pin)
            bound = self.cache / ("capture-" + resolver.key(pin) + "-" + pin["filteredCapture"]["compiledSHA256"])
            self.assertEqual({p.name: p.read_bytes() for p in upstream.iterdir()}, originals)
            self.assertEqual((bound / "InteractiveScreenshotController.swift").read_text(), "let reviewed = true\n")
            self.assertEqual((bound / "InteractiveScreenshotFilteredCapture.swift").read_text(), "let filtered = true\n")
            self.assertEqual((bound / "Unchanged.swift").resolve(), upstream / "Unchanged.swift")
            resolver.capture_bindings(self.cache, pin)
            compiled = bound / "InteractiveScreenshotController.swift"
            data = compiled.read_bytes()
            compiled.write_bytes(b"tampered")
            with self.assertRaisesRegex(resolver.DependencyError, "Modified Riftlet filtered capture"):
                resolver.capture_bindings(self.cache, pin)
            compiled.write_bytes(data)
            link = bound / "Unchanged.swift"
            link.unlink()
            link.symlink_to(upstream / "InteractiveScreenshotController.swift")
            with self.assertRaisesRegex(resolver.DependencyError, "Invalid Riftlet filtered capture link"):
                resolver.capture_bindings(self.cache, pin)
            self.assertEqual({p.name: p.read_bytes() for p in upstream.iterdir()}, originals)

    def test_filtered_capture_rejects_changed_patch_or_added_source(self):
        root, pin, upstream = self.capture_fixture()
        addition = root / "Dependencies" / pin["filteredCapture"]["addedSource"]
        patch_file = root / "Dependencies" / pin["filteredCapture"]["files"]["InteractiveScreenshotController.swift"]["patch"]
        with patch.object(resolver, "ROOT", root):
            for path in (addition, patch_file):
                original = path.read_bytes()
                path.write_bytes(original + b"changed")
                with self.subTest(path=path.name), self.assertRaises(resolver.DependencyError):
                    resolver.capture_bindings(self.cache, pin)
                path.write_bytes(original)
            altered = dict(pin["filteredCapture"], compiledSHA256="0" * 64)
            with self.assertRaisesRegex(resolver.DependencyError, "Invalid Riftlet filtered capture receipt"):
                resolver.capture_bindings(self.cache, dict(pin, filteredCapture=altered))
        self.assertFalse(any(p.name.startswith("capture-") and p.name != "capture-repository" for p in self.cache.iterdir()))

    def test_host_capture_provenance_preserves_published_resource_metadata(self):
        pin = json.loads(resolver.LOCK.read_text())["domains"]["riftlet"]
        upstream_resource_pin = {k: v for k, v in pin.items() if k != "filteredCapture"}
        self.assertEqual(resolver.source_receipt(pin), resolver.source_receipt(upstream_resource_pin))
        receipt = resolver.host_capture_receipt(pin)
        self.assertIsNotNone(receipt)
        self.assertEqual(receipt["scope"], "host-static-capture")
        self.assertEqual(receipt["commit"], pin["commit"])
        self.assertEqual(receipt["filteredCapture"], pin["filteredCapture"])
        self.assertIsNone(resolver.host_capture_receipt(upstream_resource_pin))

    def test_voice_bridge_refuses_redirected_upstream_inputs(self):
        domain = self.cache / resolver.key(self.pin) / "Sources/SaytileKit"
        domain.mkdir(parents=True)
        resolver.voice_bindings(self.cache, self.pin)
        link = self.cache / ("voice-" + resolver.key(self.pin)) / "Upstream"
        self.assertEqual(link.resolve(strict=True), domain)
        link.unlink()
        link.symlink_to(self.cache)
        with self.assertRaisesRegex(resolver.DependencyError, "Invalid binding for Upstream"):
            resolver.voice_bindings(self.cache, self.pin)


class ActualBuildInputTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("domain_build_inputs", Path(__file__).with_name("verify-domain-build-inputs.py"))
        self.gate = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.gate)
        self.environment = patch.dict(self.gate.os.environ, {"NEARPANE_RUN_ID": ""})
        self.environment.start()
        self.addCleanup(self.environment.stop)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        values = {"InteractiveScreenshotController.swift": b"current controller",
                  "InteractiveScreenshotSystemCapture.swift": b"current native reader",
                  "InteractiveScreenshotFilteredCapture.swift": b"current filter"}
        adaptation = {"compiledSHA256": "c" * 64,
                      "addedSHA256": hashlib.sha256(values["InteractiveScreenshotFilteredCapture.swift"]).hexdigest(),
                      "files": {name: {"compiledSHA256": hashlib.sha256(data).hexdigest()} for name, data in values.items()
                                if name != "InteractiveScreenshotFilteredCapture.swift"}}
        pin = {"commit": COMMIT, "treeSHA256": "b" * 64, "filteredCapture": adaptation}
        (self.root / "Dependencies").mkdir()
        (self.root / "Dependencies/domains.lock.json").write_text(json.dumps({"domains": {"riftlet": pin}}))
        self.expected = self.root / ".build/domain-cache-v1" / ("capture-" + COMMIT + "-" + "b" * 64 + "-" + "c" * 64)
        self.expected.mkdir(parents=True)
        self.paths = []
        for name, data in values.items():
            path = self.expected / name
            path.write_bytes(data)
            self.paths.append(path)
        self.binary = self.root / "output/debug"
        self.sources = self.binary / "RiftletCapture.build/sources"
        self.sources.parent.mkdir(parents=True)
        self.write_sources(self.paths)
        self.tray = self.binary / "NearpaneTray.build/sources"
        self.tray.parent.mkdir()
        self.tray.write_text("/tray/Host/TrayModule.swift\n/tray/Host/TraySurface.swift\n")

    def test_retired_file_board_cannot_be_packaged_with_screenshot_history(self):
        current = self.tray.read_text()
        for name in ("FileTrayModule.swift", "TrayFiles.swift", "DownloadFileCollection.swift"):
            with self.subTest(name=name):
                self.tray.write_text(current + "/tray/Host/" + name + "\n")
                with self.assertRaisesRegex(ValueError, "Retired file board"):
                    self.gate.verify(self.root, self.binary)

    def test_empty_tray_input_list_does_not_count_as_a_clean_build(self):
        self.tray.write_text("")
        with self.assertRaisesRegex(ValueError, "Incomplete screenshot tray"):
            self.gate.verify(self.root, self.binary)

    def write_sources(self, paths):
        self.sources.write_text("\n".join(map(str, paths)) + "\n")

    def test_current_compiler_inputs_are_admitted(self):
        self.assertEqual(self.gate.verify(self.root, self.binary), "c" * 64)

    def test_old_or_mixed_build_plan_is_rejected_even_when_current_sources_exist(self):
        old = self.expected.with_name(self.expected.name[:-64] + "d" * 64)
        old.mkdir()
        stale = []
        for current in self.paths:
            path = old / current.name
            path.write_bytes(current.read_bytes())
            stale.append(path)
        for inputs in (stale, [stale[0], *self.paths[1:]]):
            self.write_sources(inputs)
            with self.subTest(inputs=inputs), self.assertRaisesRegex(ValueError, "do not use current domain"):
                self.gate.verify(self.root, self.binary)

    def test_missing_or_tampered_actual_input_cannot_be_packaged(self):
        self.write_sources(self.paths[1:])
        with self.assertRaisesRegex(ValueError, "missing or differs"):
            self.gate.verify(self.root, self.binary)
        self.write_sources(self.paths)
        self.paths[0].write_bytes(b"old controller copied into new directory")
        with self.assertRaisesRegex(ValueError, "missing or differs"):
            self.gate.verify(self.root, self.binary)


if __name__ == "__main__":
    (Path(__file__).resolve().parents[1] / "build").mkdir(exist_ok=True)
    unittest.main()
