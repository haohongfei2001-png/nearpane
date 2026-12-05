import hashlib
from pathlib import Path
import plistlib
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from package import AUTOMATION_FILES, HELPER_SEALS, ROOT, package, workspace_tools


class CandidatePackageTests(unittest.TestCase):
    def test_ad_hoc_host_clears_runtime_and_certificate_copy_keeps_hardened_runtime(self):
        revision = "a" * 40
        for identity in ("-", "fixture-certificate"):
            with self.subTest(identity=identity), tempfile.TemporaryDirectory() as folder:
                root = Path(folder).resolve()
                source, target = root / "Source.app", root / "Candidate.app"
                (source / "Contents/Helpers").mkdir(parents=True)
                worker = source / "Contents/Helpers/NearpaneSpacesEngine"
                worker.write_bytes(b"fixture-worker")
                (source / "Contents/MacOS").mkdir()
                (source / "Contents/MacOS/NearpaneHost").write_bytes(b"fixture-host")
                (source / "Contents/Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleExecutable": "NearpaneHost",
                    "NearpaneReleasePreset": "0.0.3",
                    "NearpaneStageEngineSourceRevision": revision,
                    "NearpaneStageEngineSourceState": "clean",
                    "NearpaneSpacesEngineSHA256": hashlib.sha256(worker.read_bytes()).hexdigest(),
                }))
                with patch.dict("package.os.environ", {"NP_ENGINE_FIXTURE_SIGN_IDENTITY": identity}), \
                     patch("package.subprocess.run") as command:
                    package(source, target, revision, mode="acceptance")
                signatures = [call.args[0] for call in command.call_args_list if "--sign" in call.args[0]]
                self.assertEqual(len(signatures), 3)
                self.assertEqual(signatures[0][signatures[0].index("--options") + 1], "runtime")
                for args in signatures[1:]:
                    if identity == "-":
                        self.assertEqual(args[args.index("--options") + 1], "0")
                    else:
                        self.assertEqual(args[args.index("--options") + 1], "runtime")
                metadata = plistlib.loads((target / "Contents/Info.plist").read_bytes())
                self.assertEqual(metadata["NearpaneSourceRevision"], revision)
                self.assertEqual(metadata["NearpaneIndependentStageAcceptance"], 1)
                self.assertNotIn("NearpaneIndependentStageWorkspace", metadata)
                self.assertEqual(metadata["NearpaneReleasePreset"], "0.0.3")

    def test_certificate_copy_signs_nested_code_before_the_host_and_rebinds_changed_helper_bytes(self):
        revision = "a" * 40
        updater = runpy.run_path(str(ROOT / "scripts/prepare-update-runtime.py"))
        for failure in (None, "Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc", "changed-helper"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as folder:
                root = Path(folder).resolve()
                source, target = root / "Source.app", root / "Workspace.app"
                metadata = self.sealed_runtime(source)
                payloads = {}

                def write(relative, content=b"original-code"):
                    path = source / relative
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(content)
                    return path

                for name, key in {**HELPER_SEALS, "NearpaneSpacesEngine": "NearpaneSpacesEngineSHA256"}.items():
                    metadata[key] = hashlib.sha256(write("Contents/Helpers/" + name).read_bytes()).hexdigest()
                write("Contents/MacOS/NearpaneHost")
                for name in ("Nearpane_SaytileKit.bundle", "Riftlet_RiftletAdapters.bundle"):
                    (source / "Contents/Resources" / name).mkdir()
                for relative, _ in updater["COMPONENTS"]:
                    if relative.endswith(".xpc") or relative.endswith(".app"):
                        binary = relative + "/Contents/MacOS/" + Path(relative).stem
                    elif relative.endswith(".framework"):
                        binary = relative + "/Versions/B/Sparkle"
                    else:
                        binary = relative
                    write(binary)
                    payloads[relative] = binary
                media = "Contents/Resources/MediaRemote/MediaRemoteAdapter.framework"
                payloads[media] = media + "/Versions/A/MediaRemoteAdapter"
                write(payloads[media])
                child = "Contents/Helpers/NearpaneFixtureWindows.app"
                child_reader = child + "/Contents/Helpers/NearpaneDesktopReader"
                payloads[child] = child + "/Contents/MacOS/NearpaneFixtureWindows"
                write(payloads[child])
                child_metadata = {"CFBundleIdentifier": "fixture.windows", "CFBundleExecutable": "NearpaneFixtureWindows",
                                  "NearpaneDesktopReaderSHA256": hashlib.sha256(write(child_reader).read_bytes()).hexdigest()}
                write(child + "/Contents/Info.plist", plistlib.dumps(child_metadata))
                metadata.update(CFBundleExecutable="NearpaneHost", NearpaneReleasePreset="0.0.3",
                    NearpaneStageEngineSourceRevision=revision, NearpaneStageEngineSourceState="clean")
                write("Contents/Info.plist", plistlib.dumps(metadata))
                if failure == "changed-helper":
                    write(child_reader, b"changed-after-build")
                donor = {str(p.relative_to(source)): p.read_bytes() for p in source.rglob("*") if p.is_file()}
                signed, host_plists = [], []

                def sign(command, **_):
                    args = list(map(str, command))
                    if "--sign" not in args:
                        return
                    self.assertEqual(args[args.index("--sign") + 1], "fixture-certificate")
                    component = Path(args[-1])
                    relative = str(component.relative_to(target))
                    if relative == failure:
                        raise subprocess.CalledProcessError(1, args)
                    signed.append(relative)
                    if relative in ("Contents/MacOS/NearpaneHost", "."):
                        self.assertEqual(args[args.index("--options") + 1], "runtime")
                        host_plists.append(plistlib.loads((target / "Contents/Info.plist").read_bytes()))
                    else:
                        self.assertTrue(any(a.startswith("--preserve-metadata=") and "entitlements" in a for a in args))
                    binary = target / payloads[relative] if relative in payloads else component
                    if relative == ".":
                        binary = target / "Contents/MacOS/NearpaneHost"
                    binary.write_bytes(binary.read_bytes() + b"-certificate-signature")

                with patch.dict("package.os.environ", {"NP_ENGINE_FIXTURE_SIGN_IDENTITY": "fixture-certificate"}), \
                     patch("package.subprocess.run", side_effect=sign):
                    if failure:
                        with self.assertRaises(ValueError if failure == "changed-helper" else subprocess.CalledProcessError):
                            package(source, target, revision)
                        self.assertEqual(host_plists, [])
                    else:
                        package(source, target, revision)
                self.assertEqual(donor, {str(p.relative_to(source)): p.read_bytes() for p in source.rglob("*") if p.is_file()})
                if failure:
                    continue
                framework_order = [relative for relative, _ in updater["COMPONENTS"]]
                self.assertEqual([p for p in signed if p in framework_order], framework_order)
                self.assertLess(signed.index(child_reader), signed.index(child))
                self.assertLess(signed.index(media), signed.index("Contents/MacOS/NearpaneHost"))
                self.assertEqual(signed[-2:], ["Contents/MacOS/NearpaneHost", "."])
                self.assertEqual(len(host_plists), 2)
                for actual in host_plists:
                    self.assertNotIn("NearpaneReleasePreset", actual)
                    for name, key in {**HELPER_SEALS, "NearpaneSpacesEngine": "NearpaneSpacesEngineSHA256"}.items():
                        self.assertNotEqual(actual[key], metadata[key])
                        self.assertEqual(actual[key], hashlib.sha256((target / "Contents/Helpers" / name).read_bytes()).hexdigest())
                    bound = actual["NearpaneAutomationSHA256"]
                    for relative in AUTOMATION_FILES:
                        self.assertEqual(bound[relative], hashlib.sha256((target / "Contents" / relative).read_bytes()).hexdigest())
                actual_child = plistlib.loads((target / child / "Contents/Info.plist").read_bytes())
                self.assertNotEqual(actual_child["NearpaneDesktopReaderSHA256"], child_metadata["NearpaneDesktopReaderSHA256"])
                self.assertEqual(actual_child["NearpaneDesktopReaderSHA256"], hashlib.sha256((target / child_reader).read_bytes()).hexdigest())

    def test_workspace_uses_its_own_catalog_before_signing_without_changing_public_donor(self):
        revision = "a" * 40
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            source, target = root / "Source.app", root / "Workspace.app"
            metadata = self.sealed_runtime(source)
            worker = source / "Contents/Helpers/NearpaneSpacesEngine"
            worker.write_bytes(b"fixture-worker")
            (source / "Contents/MacOS").mkdir()
            (source / "Contents/MacOS/NearpaneHost").write_bytes(b"fixture-host")
            for name in ("Nearpane_SaytileKit.bundle", "Riftlet_RiftletAdapters.bundle"):
                (source / "Contents/Resources" / name).mkdir()
            metadata.update(
                CFBundleExecutable="NearpaneHost",
                CFBundleIdentifier="com.holdsnow.nearpane.alpha",
                CFBundleShortVersionString="0.0.3",
                CFBundleVersion="113",
                NearpaneReleasePreset="0.0.3",
                NearpaneStageEngineSourceRevision=revision,
                NearpaneStageEngineSourceState="clean",
                NearpaneSpacesEngineSHA256=hashlib.sha256(worker.read_bytes()).hexdigest(),
            )
            donor = plistlib.dumps(metadata)
            (source / "Contents/Info.plist").write_bytes(donor)
            signed_host_metadata = []

            def sign(command, **_):
                if "--sign" in command and "com.holdsnow.nearpane.independent-stage-candidate" in command:
                    current = plistlib.loads((target / "Contents/Info.plist").read_bytes())
                    self.assertNotIn("NearpaneReleasePreset", current)
                    signed_host_metadata.append(current)

            with patch.dict("package.os.environ", {"NP_ENGINE_FIXTURE_SIGN_IDENTITY": "-"}), \
                 patch("package.subprocess.run", side_effect=sign):
                package(source, target, revision, mode="workspace")
            self.assertEqual((source / "Contents/Info.plist").read_bytes(), donor)
            self.assertEqual(len(signed_host_metadata), 2)
            actual = plistlib.loads((target / "Contents/Info.plist").read_bytes())
            self.assertNotIn("NearpaneReleasePreset", actual)
            self.assertEqual(actual["CFBundleIdentifier"], "com.holdsnow.nearpane.independent-stage-candidate")
            self.assertEqual(actual["NearpaneIndependentStageWorkspace"], 1)
            self.assertNotIn("NearpaneIndependentStageAcceptance", actual)
            for key in ("CFBundleShortVersionString", "CFBundleVersion", "NearpaneStageEngineSourceRevision",
                        "NearpaneStageEngineSourceState", "NearpaneAutomationSHA256", "NearpaneSpacesEngineSHA256"):
                self.assertEqual(actual[key], metadata[key])
            self.assertEqual(actual["NearpaneSourceRevision"], revision)

    def test_old_or_modified_donor_is_not_relabelled_or_copied(self):
        revision = "a" * 40
        for built, state in (("b" * 40, "clean"), (revision, "modified"), (revision, None)):
            with self.subTest(built=built, state=state), tempfile.TemporaryDirectory() as folder:
                root = Path(folder).resolve()
                source, target = root / "Source.app", root / "Candidate.app"
                (source / "Contents").mkdir(parents=True)
                (source / "Contents/Info.plist").write_bytes(plistlib.dumps({
                    "NearpaneStageEngineSourceRevision": built,
                    **({"NearpaneStageEngineSourceState": state} if state is not None else {}),
                }))
                with patch("package.subprocess.run") as command:
                    with self.assertRaisesRegex(ValueError, "clean source revision"):
                        package(source, target, revision)
                    command.assert_not_called()
                self.assertFalse(target.exists())

    def test_existing_runtime_requires_exact_untampered_seal(self):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder).resolve() / "Candidate.app"
            metadata = self.sealed_runtime(app)
            with patch("package.subprocess.run") as command:
                self.assertEqual(workspace_tools(app, metadata), metadata)
                command.assert_not_called()
                (app / "Contents" / AUTOMATION_FILES[-1]).write_bytes(b"changed")
                with self.assertRaisesRegex(ValueError, "integrity mismatch"):
                    workspace_tools(app, metadata)

    def test_sealed_runtime_cannot_resolve_outside_bundle(self):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder).resolve() / "Candidate.app"
            metadata = self.sealed_runtime(app)
            helper = app / "Contents/Helpers"
            outside = Path(folder).resolve() / "ExternalHelpers"
            helper.rename(outside)
            helper.symlink_to(outside, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "integrity mismatch"):
                workspace_tools(app, metadata)

    @staticmethod
    def sealed_runtime(app):
        seals = {}
        for relative in AUTOMATION_FILES:
            path = app / "Contents" / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(relative.encode())
            seals[relative] = hashlib.sha256(path.read_bytes()).hexdigest()
        return {"NearpaneAutomationSHA256": seals}


if __name__ == "__main__":
    unittest.main()
