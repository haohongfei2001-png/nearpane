#!/usr/bin/env python3
"""Checks the successor's packaging policy without signing or publishing."""
import base64
import importlib.util
import io
import json
import os
import re
import shutil
import sys
import subprocess
import tempfile
import unittest
import uuid
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET": "spaces-r4"}):
    spec = importlib.util.spec_from_file_location("r4_release", Path(__file__).with_name("public-release.py"))
    release = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(release)


class SuccessorTests(unittest.TestCase):
    @staticmethod
    def predecessor_catalog(version, build):
        modules = []
        for slug, identifier, bundle, bundled in release.MODULES[:2]:
            archive = f"Nearpane-{version}-{build}-{slug}.zip"
            modules.append(dict(id=identifier, bundleName=bundle, preinstalled=bundled, teamID=release.TEAM,
                bundleIdentifier="com.holdsnow.nearpane.module." + slug, archiveName=archive, minimumHostBuild=build,
                maximumHostBuild=build, version=version, sha256="1" * 64, byteCount=64,
                url=f"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-{version}-{build}/" + archive))
        return dict(format=1, hostBuild=build, modules=modules)

    def test_engineering_signing_clears_runtime_without_weakening_distribution(self):
        identity = "1" * 40
        listing = f'  1) {identity} "Developer ID Application: Fixture ({release.TEAM})"'
        entitlements = dict(release.PUBLIC_ENTITLEMENTS)
        for r4 in (False, True):
            for certificate in ("-", identity):
                with self.subTest(r4=r4, certificate=certificate), patch.object(release, "R4", r4), \
                        patch.object(release, "cmd", return_value=listing) as command, \
                        patch.object(release, "r4_timestamped_codesign") as timestamped:
                    seal, distribution = release.signer(certificate)
                    seal(Path("Fixture.app"), "com.holdsnow.nearpane.alpha", entitlements)
                    sign = timestamped if r4 and distribution else command
                    signing_calls = [call.args for call in sign.call_args_list if "--force" in call.args]
                    self.assertEqual(len(signing_calls), 1)
                    args = signing_calls[0]
                    self.assertEqual(distribution, certificate != "-")
                    if distribution or r4:
                        self.assertEqual(args[args.index("--options") + 1], "runtime" if distribution else "0")
                    else:
                        self.assertNotIn("--options", args)
                    self.assertIn("--timestamp" if distribution else "--timestamp=none", args)
                    self.assertNotIn("com.apple.security.cs.disable-library-validation", entitlements)
                    self.assertEqual(entitlements, release.PUBLIC_ENTITLEMENTS)

    def test_missing_timestamp_reuses_exact_object_arguments_and_verifies_the_distribution_seal(self):
        with tempfile.TemporaryDirectory() as tmp:
            module = Path(tmp) / "Riftlet.nearmodule"
            module.mkdir()
            (module / "worker").write_bytes(b"original")
            profile = Path(tmp) / "entitlements"
            profile.write_bytes(b"original entitlements")
            identifier = "com.holdsnow.nearpane.module.riftlet"
            args = ("codesign", "--sign", "original", "--timestamp", "--identifier", identifier,
                    "--entitlements", profile, module)
            missing = f"{module}: A timestamp was expected but was not found."
            error = subprocess.CalledProcessError(1, args, output=f"{module}: replacing existing signature\n{missing}\n")
            envelope = module / "Contents/_CodeSignature"
            def sign_once(*invocation):
                if not envelope.exists():
                    envelope.mkdir(parents=True)
                    for name in ("CodeDirectory", "CodeRequirements", "CodeResources"):
                        (envelope / name).write_bytes(b"partial signing output")
                    raise error
                return ""
            log = io.StringIO()
            with patch.object(release, "cmd", side_effect=sign_once) as sign, patch.object(release.time, "sleep") as wait, \
                    patch.object(release, "bundle_signature") as verify, redirect_stderr(log):
                release.r4_timestamped_codesign(*args)
            self.assertEqual([call.args for call in sign.call_args_list], [args, args])
            wait.assert_called_once_with(1)
            verify.assert_called_once_with(module, identifier, distribution=True)
            self.assertIn(missing, log.getvalue())

    def test_timestamp_failure_is_bounded_and_other_errors_are_terminal(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "worker"
            target.write_bytes(b"original")
            args = ("codesign", "--identifier", "worker", target)
            missing = f"{target}: A timestamp was expected but was not found."
            for code, output, attempts in [(1, missing, 3), (2, missing, 1), (1, missing + "\nkeychain failure", 1),
                                          (1, missing.replace(str(target), "another-file"), 1), (1, "keychain failure", 1)]:
                with self.subTest(output=output, code=code), patch.object(release, "cmd",
                        side_effect=subprocess.CalledProcessError(code, args, output=output)) as sign, \
                        patch.object(release.time, "sleep") as wait, patch.object(release, "bundle_signature") as verify, \
                        redirect_stderr(io.StringIO()) as log, self.assertRaises(subprocess.CalledProcessError):
                    release.r4_timestamped_codesign(*args)
                self.assertEqual(sign.call_count, attempts)
                self.assertEqual(wait.call_count, attempts - 1)
                self.assertIn(output, log.getvalue())
                verify.assert_not_called()

    def test_timestamp_retry_refuses_replaced_object_or_changed_entitlements(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "helper"
            target.write_bytes(b"original")
            profile = Path(tmp) / "entitlements"
            profile.write_bytes(b"original entitlements")
            args = ("codesign", "--identifier", "helper", "--entitlements", profile, target)
            error = subprocess.CalledProcessError(1, args, output=f"{target}: A timestamp was expected but was not found.")
            for changed in ("object", "contents", "entitlements"):
                def change(_delay):
                    if changed == "object":
                        replacement = target.with_suffix(".replacement")
                        replacement.write_bytes(target.read_bytes())
                        replacement.replace(target)
                    else:
                        (profile if changed == "entitlements" else target).write_bytes(b"changed")
                with self.subTest(changed=changed), patch.object(release, "cmd", side_effect=error) as sign, \
                        patch.object(release.time, "sleep", side_effect=change), redirect_stderr(io.StringIO()), \
                        self.assertRaisesRegex(ValueError, "changed signing input"):
                    release.r4_timestamped_codesign(*args)
                sign.assert_called_once()

    def test_timestamp_retry_is_exclusive_to_the_r4_distribution_preset(self):
        identity = "1" * 40
        listing = f'  1) {identity} "Developer ID Application: Fixture ({release.TEAM})"'
        for r4, certificate in ((False, identity), (False, "-"), (True, "-")):
            with self.subTest(r4=r4, certificate=certificate), patch.object(release, "R4", r4), \
                    patch.object(release, "cmd", return_value=listing), patch.object(release, "r4_timestamped_codesign") as retry:
                seal, _ = release.signer(certificate)
                seal(Path("fixture"), "identifier")
                retry.assert_not_called()

    def test_asset_names_are_disjoint_and_worker_is_module_owned(self):
        self.assertEqual((release.VERSION, release.BUILD, release.TAG), ("0.1.0", 141, "nearpane-v0.1.0"))
        self.assertGreater(release.BUILD, max(release.release_versions.PREDECESSOR_VERSIONS))
        self.assertIn("beta_download_readback", release.REQUIRED_CHECKS)
        self.assertNotIn("website_download_readback", release.REQUIRED_CHECKS)
        self.assertEqual(len(release.MODULES), 3)
        self.assertEqual([m[0] for m in release.MODULES if m[3]], ["lyrics"])
        self.assertIn("NearpaneSpacesEngine", release.FORBIDDEN_HELPERS)
        self.assertEqual({name for name, _ in release.R4_HOST_HELPERS}, {"NearpaneSpaceAction", "NearpaneCornerGuardian"})
        self.assertNotEqual(release.MODULE_TAG, release.PUBLISHED_MODULES_101["moduleTag"])
        self.assertFalse(release.requires_published_riftlet())
        self.assertEqual(set(release.R4_QUALIFICATION["r4_sidebar_pressure_and_native_gestures"]),
                         {"fourEdges", "twoAndThreeGroups", "visibleHeldDisjoint", "zeroThreeEightZero",
                          "fileOnlyTrayAndOverflow"})
        self.assertIn("application_automatic_update", release.REQUIRED_CHECKS)
        self.assertEqual(set(release.R4_QUALIFICATION["r4_module_install_delete_and_101_upgrade"]),
                         {"signed101Baseline", "sameProfile", "moduleOrderAndEnablement",
                          "deletedStaysDeleted", "realDownloadAndDelete", "appAndWorkerHashes"})

    def test_trackpad_gate_binds_round_trips_to_the_signed_candidate(self):
        import copy
        package = {"sourceRevision": "a" * 40, "app": {"executableSHA256": "b" * 64, "hostCDHash": "c" * 40,
                                                    "spacesWorkerSHA256": "d" * 64, "stageEngineABI": 1}}
        actions = ("desktopSwitch", "missionControl", "appExpose")
        witness = dict(origin=10, systemTransition=11, windowsReturned=12, selectionAndFocusRestored=13)
        raw = dict(status="PASS", hostPID=801, hostBirth=123456, physicalContactSource="operatorAfterEachRoundTrip", syntheticInputs=0,
                   systemPreferenceWrites=0, preferencesUnchanged=True,
                   hostCurrentPermissions=dict(screenCapture=True, accessibility=True),
                   host=dict(bundle=release.HOST_ID, team=release.TEAM, version=release.VERSION, build=str(release.BUILD),
                             sha256="b" * 64, source="a" * 40, cdhash="c" * 40),
                   platform=dict(model="Mac17,3", os="27.0", build="26A428", SIP="System Integrity Protection status: enabled."),
                   plan=dict.fromkeys(actions, "THREE"), operatorSettings=dict.fromkeys(actions, "three"),
                   cases={f"{origin}/{action}": dict(status="PASS", operatorConfirmed=True, witness=dict(witness))
                          for origin in ("desktop", "sidebar") for action in actions})
        worker = {"pid": 42, "hostPID": 801, "hostBirth": 123456, "ownerVisibilityReturned": True,
                  "lifecycleSchema": 2, "sourceRevision": "a" * 40, "hostCDHash": "c" * 40,
                  "installedWorkerSHA256": "d" * 64, "measuredWorkerSHA256": "d" * 64,
                  "hostExecutable": "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost",
                  "workerExecutable": "/private/profile/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"}
        raw["return"] = {"physicalTwice": True, "ledgerAndWorkers": {"workers": [worker]}}
        alternate = "/private/tmp/nearpane-beta/Nearpane Beta.app/Contents/MacOS/NearpaneHost"
        with patch.dict(worker,hostExecutable=alternate):
            release.verify_physical_gestures(raw,package,host_executable=alternate)
            with self.assertRaises(ValueError):
                release.verify_physical_gestures(raw,package,host_executable="/Applications/Nearpane.app/Contents/MacOS/NearpaneHost")
        for invalid in ("Nearpane.app/Contents/MacOS/NearpaneHost", "/tmp/NearpaneHost",
                        "/tmp/Nearpane.app/../Other.app/Contents/MacOS/NearpaneHost", "/tmp/Nearpane.app/Contents/Helpers/NearpaneHost"):
            with self.subTest(path=invalid),patch.dict(worker,hostExecutable=invalid),self.assertRaises(ValueError):
                release.verify_physical_gestures(raw,package)
        for changes in (dict(lifecycleSchema=1), dict(measuredWorkerSHA256=None), dict(hostCDHash="e" * 40),
                        dict(ownerVisibilityReturned=False)):
            with patch.dict(worker, changes), self.assertRaises(ValueError):
                release.verify_physical_gestures(raw, package)
        release.verify_physical_gestures(raw, package)
        for model, os, build in (("Mac18,2", "27.1", "26B200"), ("Mac15,3", "27.0.1", "26A434")):
            with patch.dict(raw["platform"], model=model, os=os, build=build):
                release.verify_physical_gestures(raw, package)
        for field, value in (("model", ""), ("build", "27A1"), ("os", "28.0"), ("SIP", "disabled")):
            with patch.dict(raw["platform"], {field: value}), self.assertRaises(ValueError):
                release.verify_physical_gestures(raw, package)
        with patch.dict(package["app"], stageEngineABI=2), self.assertRaises(ValueError):
            release.verify_physical_gestures(raw, package)
        for field, value in (("status", "INCOMPLETE"), ("syntheticInputs", 1), ("preferencesUnchanged", False),
                             ("return", {"physicalTwice": True, "ledgerAndWorkers": {"neverStarted": True}}),
                             ("host", dict(raw["host"], team="not set"))):
            with self.subTest(field=field), self.assertRaises(ValueError):
                release.verify_physical_gestures(dict(raw, **{field: value}), package)
        for changes in (dict(operatorConfirmed=False), dict(witness=dict(witness, windowsReturned=10))):
            broken = copy.deepcopy(raw)
            broken["cases"]["sidebar/appExpose"].update(changes)
            with self.assertRaises(ValueError):
                release.verify_physical_gestures(broken, package)

        requested = ("desktopSwitch", "missionControl")
        pair = dict(raw, physicalContactSource="operatorAfterBothNativeRoundTrips",
                    plan={a: raw["plan"][a] for a in requested},
                    operatorSettings={a: raw["operatorSettings"][a] for a in requested},
                    cases={f"sidebar/{a}": raw["cases"][f"sidebar/{a}"] for a in requested})
        release.verify_physical_gestures(pair, package)
        with self.assertRaises(ValueError):
            release.verify_physical_gestures(dict(pair, cases={"sidebar/desktopSwitch": pair["cases"]["sidebar/desktopSwitch"]}), package)
        with patch.dict(pair["cases"]["sidebar/missionControl"], operatorConfirmed=False), self.assertRaises(ValueError):
            release.verify_physical_gestures(pair, package)

    def test_physical_release_environment_keeps_candidate_identity_and_abi(self):
        app = dict(executableSHA256="a"*64, bundleTreeSHA256="b"*64, spacesWorkerSHA256="c"*64,
                   hostCDHash="d"*40, qualificationEvidenceID="CF7DC535-F50C-4A39-8C7B-302EEB1E2920", stageEngineABI=1)
        package = dict(sourceRevision="e"*40, app=app)
        target = dict(model="Mac18,2", kernelBuild="26B200", sipEnabled=True, physicalConsole=True,
                      hostCDHash=app["hostCDHash"], evidenceID=app["qualificationEvidenceID"])
        receipt = dict(format=1, sourceRevision=package["sourceRevision"], r4Environment=target, checks={},
                       **{k: app[k] for k in ("executableSHA256", "bundleTreeSHA256", "spacesWorkerSHA256")})
        # Isolate the environment binding; scenario evidence is tested separately.
        with patch.object(release, "REQUIRED_CHECKS", ()):
            self.assertEqual(release.validate_acceptance(receipt, package, Path("/unused")), [])
            for field, value in (("model", ""), ("kernelBuild", "27A1"), ("sipEnabled", False),
                                 ("physicalConsole", False), ("hostCDHash", "f"*40), ("evidenceID", "another")):
                with patch.dict(target, {field: value}), self.assertRaisesRegex(ValueError, "candidate identity"):
                    release.validate_acceptance(receipt, package, Path("/unused"))
            with patch.dict(app, stageEngineABI=2), self.assertRaisesRegex(ValueError, "supported ABI"):
                release.validate_acceptance(receipt, package, Path("/unused"))

    def test_tied_worker_must_verify_the_reviewed_release_host(self):
        import subprocess
        worker = Path("/tmp/test-worker")
        args = [worker, "--protocol-selftest", release.VERSION, str(release.BUILD)]
        line = f"Release host: {release.VERSION} ({release.BUILD})"
        for outcome, valid in ((subprocess.CompletedProcess(args, 0, f"Spaces worker protocol: PASS\n{line}\n"), True),
                               (subprocess.CompletedProcess(args, 13, ""), False),
                               (subprocess.CompletedProcess(args, 0, "Spaces worker protocol: PASS\n"), False),
                               (subprocess.CompletedProcess(args, 0, "Spaces worker protocol: PASS\nRelease host: prior\n"), False)):
            with patch.object(release.subprocess, "run", return_value=outcome) as run:
                if valid:
                    self.assertEqual(release.verify_r4_worker_protocol(worker).splitlines()[-1], line)
                else:
                    with self.assertRaisesRegex(ValueError, "exact R4 Host"):
                        release.verify_r4_worker_protocol(worker)
                run.assert_called_once_with(args, capture_output=True, text=True, timeout=10)

    def test_qualification_accepts_only_canonical_p256_public_key(self):
        # SEC 2's public P-256 curve generator. No release key or physical evidence is involved.
        point = bytes.fromhex("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296"
                              "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5")
        header = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004")
        pin = {"evidenceID": str(uuid.uuid4()), "publicKeyDER": base64.b64encode(header + point).decode()}
        self.assertEqual(release.validate_pin(pin)["evidenceID"], pin["evidenceID"].upper())
        for invalid in ({**pin, "private": "unsupported"}, {**pin, "evidenceID": str(uuid.UUID(int=0))},
                        {**pin, "publicKeyDER": base64.b64encode(header + bytes(64)).decode()}):
            with self.assertRaises(ValueError):
                release.validate_pin(invalid)

    def test_cloud_qualification_tool_is_bound_to_the_original_native_input(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            tool = root / "NearpaneQualificationTool"
            tool.write_bytes(b"same-source native qualification verifier")
            record = dict(file=tool.name, byteCount=tool.stat().st_size, sha256=release.sha(tool))
            receipt = dict(format=1, scope="native_build_input_not_distribution", channel="beta",
                           version=release.VERSION, build=release.BUILD, sourceRevision="a"*40,
                           sourceState="clean", qualificationTool=record)
            path = root / "native-input.json"
            path.write_text(json.dumps(receipt))
            with patch.object(release, "cmd") as command:
                selected, pinned = release.native_qualification_tool(path, "a"*40)
                self.assertEqual(selected, tool)
                self.assertEqual(pinned, dict(record, file="tools/NearpaneQualificationTool", sourceRevision="a"*40))
                command.assert_called_once_with("/usr/bin/codesign", "--verify", "--strict", tool)
                for changed in (dict(receipt,sourceRevision="b"*40), dict(receipt,sourceState="modified"),
                                dict(receipt,channel="stable"), dict(receipt,qualificationTool=dict(record,sha256="0"*64))):
                    path.write_text(json.dumps(changed))
                    with self.assertRaises(ValueError):
                        release.native_qualification_tool(path, "a"*40)

    def test_qualification_reuses_the_pinned_cloud_tool_without_compilation(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary).resolve()
            tool = output / "tools/NearpaneQualificationTool"
            tool.parent.mkdir()
            tool.write_bytes(b"native verifier")
            package = dict(sourceRevision="a"*40, qualificationTool=dict(file="tools/NearpaneQualificationTool",
                           sourceRevision="a"*40, byteCount=tool.stat().st_size, sha256=release.sha(tool)))
            release.write_json(output / "package-verification.json", package)
            subject = dict(hostCDHash="b"*40)
            with patch.object(release, "qualification_subject", return_value=subject), \
                 patch.object(release.r4_measurement_tools, "build") as build, \
                 patch.object(release.subprocess, "run") as run:
                self.assertEqual(release.qualification_operation(output, "verify", output/"evidence.json"), subject)
                build.assert_not_called()
                run.assert_called_once_with([tool, "verify", output/"Nearpane.app/Contents/Info.plist", "b"*40,
                                             output/"evidence.json"], check=True, cwd=release.ROOT)
                tool.write_bytes(b"changed verifier")
                with self.assertRaises(ValueError):
                    release.qualification_operation(output, "verify", output/"evidence.json")
                build.assert_not_called()
                self.assertEqual(run.call_count, 1)

    def test_prepare_keeps_qualification_pin_separate_and_checks_it_before_host_signing(self):
        # Public SEC 2 generator, never a release authority or private key.
        der = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004"
                            "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296"
                            "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5")
        pin = {"evidenceID": str(uuid.uuid4()).upper(), "publicKeyDER": base64.b64encode(der).decode()}
        class HostSigningReached(Exception):
            pass
        for remove_pin in (False, True):
            with self.subTest(remove_pin=remove_pin), tempfile.TemporaryDirectory() as temporary:
                source, output = Path(temporary)/"Nearpane.app", Path(temporary)/"candidate"
                helpers = source/"Contents/Helpers"
                helpers.mkdir(parents=True)
                (source/"Contents/Resources").mkdir()
                metadata = dict(NearpaneStageEngineSourceRevision="a"*40, NearpaneStageEngineSourceState="clean",
                                NearpaneAutomationSHA256={})
                for name in ("NearpaneDesktopReader", "NearpaneOrdinaryWindowController", "NearpaneAutomation",
                             *(name for name, _ in release.R4_HOST_HELPERS)):
                    path = helpers/name
                    path.write_bytes(b"test-only helper")
                    if name != "NearpaneAutomation":
                        metadata[name+"SHA256"] = release.sha(path)
                release.write_plist(source/"Contents/Info.plist", metadata)
                pin_file = Path(temporary)/"public-pin.json"
                pin_file.write_text(json.dumps(pin))
                original_write = release.write_plist
                signed_hosts = []
                def write(path, value):
                    value = dict(value)
                    if remove_pin:
                        value.pop(release.R4_PIN_KEY, None)
                    original_write(path, value)
                def command(*args):
                    if args[0] == "/usr/bin/ditto":
                        shutil.copytree(args[-2], args[-1])
                    return ""
                def seal(path, *args):
                    if path == output/"Nearpane.app":
                        signed_hosts.append(path)
                        self.assertEqual(release.info(path)[release.R4_PIN_KEY], pin)
                        raise HostSigningReached()
                with patch.object(release.sys, "platform", "darwin"), \
                     patch.object(release, "cmd", side_effect=command), \
                     patch.object(release, "source_state", return_value=("a"*40, "clean")), \
                     patch.object(release.signing, "product_fingerprint", return_value="1"*40), patch.object(release, "signer", return_value=(seal, True)), \
                     patch.object(release, "make_modules", return_value={"modules":[]}), \
                     patch.object(release, "build_distribution_dot"), patch.object(release.dot_bundle, "verify"), patch.object(release, "bundle_signature"), patch.object(release, "write_plist", side_effect=write), \
                     patch.object(release.signing.gate.update_runtime, "validate_configuration"), \
                     patch.object(release.release_versions, "freeze_inventory", return_value={}), \
                     patch.object(release.release_versions, "verify_predecessor"):
                    if remove_pin:
                        with self.assertRaisesRegex(ValueError, "before Host signing"):
                            release.prepare(source, output, "installed-product", qualification_pin=pin_file)
                        self.assertEqual(signed_hosts, [])
                    else:
                        with self.assertRaises(HostSigningReached):
                            release.prepare(source, output, "installed-product", qualification_pin=pin_file)
                        self.assertEqual(len(signed_hosts), 1)

    def test_predecessor_seals_follow_actual_host_and_reject_module_or_track_substitution(self):
        with patch.object(release, "BUILD", 119):
            for version, build in (("0.0.0", 101), ("0.0.1", 102), ("0.0.1", 103), ("0.0.1", 104),
                                   ("0.0.1", 105), ("0.0.2", 107), ("0.0.3", 113), ("0.0.3", 118)):
                previous = self.predecessor_catalog(version, build)
                modules = previous["modules"]
                release.previous_catalog(json.dumps(previous).encode(), version, build)
                with self.assertRaises(ValueError):
                    release.previous_catalog(json.dumps(previous).encode(), version, build + 1)
                for changes in ({"url": "https://example.invalid/file"}, {"version": "0.1.0"}, {"sha256": ""},
                                {"teamID": ""}, {"maximumHostBuild": build + 1}, {"archiveName": "../other.zip"}):
                    with self.assertRaises(ValueError):
                        release.previous_catalog(json.dumps(dict(previous, modules=[modules[0], dict(modules[1], **changes)])).encode(), version, build)
        raw = json.dumps(self.predecessor_catalog("0.0.3", 113)).encode()
        for build in (108, 113):
            with patch.object(release, "BUILD", build), self.assertRaises(ValueError):
                release.previous_catalog(raw, "0.0.3", 113)
        for version, build in (("0.0.5", 123), ("0.0.7", 127), ("0.0.9", 129)):
            release.previous_catalog(json.dumps(self.predecessor_catalog(version, build)).encode(), version, build)

    def test_predecessor_host_keeps_signature_source_and_original_catalog_binding(self):
        with tempfile.TemporaryDirectory() as temporary:
            # macOS can return /var rather than its /private/var backing path.
            # The donor fixture must obey the same canonical-path contract as a real bundle.
            app = Path(temporary).resolve() / "Nearpane.app"
            catalog = app / "Contents/Resources/OfficialModules.json"
            catalog.parent.mkdir(parents=True)
            raw = json.dumps(self.predecessor_catalog("0.0.3", 118)).encode()
            catalog.write_bytes(raw)
            metadata = dict(CFBundleIdentifier=release.HOST_ID, CFBundleVersion="118", CFBundleShortVersionString="0.0.3",
                            NearpaneReleasePreset="0.0.3", NearpaneSourceState="clean", NearpaneSourceRevision="a" * 40)
            with patch.object(release, "BUILD", 119), patch.object(release, "info", return_value=metadata), \
                    patch.object(release, "cmd") as command, patch.object(release, "bundle_signature") as signature:
                copied, pin = release.read_predecessor(app)
                self.assertEqual(copied, raw)
                self.assertEqual(pin, dict(version="0.0.3", build=118, sourceRevision="a" * 40,
                                           catalogSHA256=release.hashlib.sha256(raw).hexdigest()))
                self.assertEqual(signature.call_count, 2)
                signature.assert_called_with(app, release.HOST_ID, distribution=True)
                command.assert_called_once_with("xcrun", "stapler", "validate", app)
                for changes in ({"NearpaneSourceState": "dirty"}, {"NearpaneSourceRevision": ""},
                                {"NearpaneReleasePreset": "0.0.2"}, {"CFBundleIdentifier": "foreign.host"},
                                {"CFBundleVersion": "115"}):
                    with patch.object(release, "info", return_value=dict(metadata, **changes)), self.assertRaises(ValueError):
                        release.read_predecessor(app)
                signature.side_effect = ValueError("Invalid Developer ID signature")
                with self.assertRaisesRegex(ValueError, "signature"):
                    release.read_predecessor(app)

    def test_freeze_reads_published_feed_main_and_immutable_pending_manifest_and_rejects_ties(self):
        import plistlib
        tools = release.release_versions
        def resolve(_root, reservations):
            self.assertEqual([r["pullRequest"] for r in reservations], [35])
            heads = {"refs/heads/main": "1" * 40, "refs/pull/35/head": "2" * 40}
            def read(sha, path):
                if path == "website/release.json":
                    return json.dumps(dict(product="Nearpane", status="GO", version="0.0.0", build=101, sourceCommit="d" * 40)).encode()
                if path.endswith(".xml"):
                    return b'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>101</sparkle:version><sparkle:shortVersionString>0.0.0</sparkle:shortVersionString></item></channel></rss>'
                return plistlib.dumps(dict(CFBundleIdentifier="com.holdsnow.nearpane.host", CFBundleExecutable="NearpaneHost",
                    CFBundleVersion="105" if sha == "2" * 40 else "101",
                    CFBundleShortVersionString="0.0.1" if sha == "2" * 40 else "0.0.0"))
            return heads, read
        subject = tools.reviewed_preset(release.ROOT)
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        dependencies = root / "Dependencies"
        dependencies.mkdir()
        (dependencies / "nearpane-release-tracks.json").write_text(json.dumps(dict(schema=1, pending=[
            dict(pullRequest=35, version="0.0.1", reviewedBuild=105, reviewedRevision="b" * 40)])))
        receipt = tools.freeze_inventory(root, subject, resolve)
        self.assertEqual(receipt["highestOtherBuild"], 105)
        tools.validate_inventory(receipt, subject, tools.tracks(root))
        for versions in (("0.1.0", 104), ("0.1.0", 105)):
            with self.assertRaises(ValueError):
                tools.freeze_inventory(root, versions, resolve)
        for missing in ("publicFeed", "pendingHost"):
            broken = {**receipt, "sources": [r for r in receipt["sources"] if r["source"] != missing]}
            with self.assertRaises(ValueError):
                tools.validate_inventory(broken, subject, tools.tracks(root))

    def test_a_pending_reservation_and_a_published_predecessor_have_distinct_freeze_requirements(self):
        v = release.release_versions
        pin = dict(version="0.0.1", build=103)
        rows = [dict(source="publicWebsite", version="0.0.0", build=101),
                dict(source="pendingHost", version="0.0.1", build=103)]
        live = dict(version="0.1.0", build=release.BUILD, sources=rows)
        v.verify_predecessor(live, None)
        v.verify_predecessor(live, pin)
        pending = dict(source="pendingHost", version="0.0.2", build=107)
        v.verify_predecessor(dict(live, sources=rows + [pending]), pin)
        for publication in ("publicWebsite", "publicFeed"):
            published = dict(pending, source=publication, releaseSourceRevision="c" * 40)
            inventory = dict(live, sources=rows + [published])
            with self.assertRaises(ValueError):
                v.verify_predecessor(inventory, pin)
            v.verify_predecessor(inventory, dict(version="0.0.2", build=107, sourceRevision="c" * 40))
        with self.assertRaises(ValueError):
            v.verify_predecessor(live, dict(version="0.0.1", build=102))
        rows[0] = dict(source="publicFeed", version="0.0.1", build=103)
        with self.assertRaises(ValueError):
            v.verify_predecessor(live, None, measured_revision="a" * 40)
        v.verify_predecessor(live, pin, measured_revision="a" * 40)
        rows.append(dict(source="publicWebsite", version=release.VERSION, build=release.BUILD, releaseSourceRevision="a" * 40))
        v.verify_predecessor(live, pin, measured_revision="a" * 40)
        with self.assertRaises(ValueError):
            v.verify_predecessor(live, pin, measured_revision="b" * 40)
        rows[1]["build"] = release.BUILD
        with self.assertRaises(ValueError):
            v.verify_predecessor(live, pin, measured_revision="a" * 40)

    def test_current_predecessor_accepts_feed_history_but_rejects_stale_wrong_or_nonincreasing_donors(self):
        v = release.release_versions
        rows = [dict(source="publicFeed", version=version, build=build)
                for version, build in (("0.0.0", 101), ("0.0.1", 105), ("0.0.2", 107), ("0.0.3", 118))]
        rows += [dict(source="publicWebsite", version="0.0.3", build=118, releaseSourceRevision="c" * 40),
                 dict(source="mainHost", version="0.0.3", build=118)]
        live = dict(version="0.1.0", build=119, sources=rows)
        pin = dict(version="0.0.3", build=118, sourceRevision="c" * 40)
        v.verify_predecessor(live, pin)
        for wrong in (None, dict(version="0.0.2", build=107), dict(pin, sourceRevision="d" * 40),
                      dict(pin, version="0.0.2"), dict(pin, build=113), dict(pin, build=119)):
            with self.assertRaises(ValueError):
                v.verify_predecessor(live, wrong)
        for build in (108, 118):
            with self.assertRaises(ValueError):
                v.verify_predecessor(dict(live, build=build), pin)
        # The signed 118 Host can be a reviewed donor while the website still
        # serves 107. The inventory must actually contain that Host identity.
        prior_live = dict(live, sources=[r for r in rows if r["source"] == "mainHost" or r["build"] <= 107])
        v.verify_predecessor(prior_live, pin)
        unknown = dict(source="publicFeed", version="0.0.4", build=112)
        with self.assertRaises(ValueError):
            v.verify_predecessor(dict(live, sources=rows + [unknown]), pin)

    def test_predecessor_compatibility_follows_the_compiled_host_and_rejects_unparsed_rules(self):
        tools = release.release_versions
        self.assertTrue(tools.supported_predecessor("0.0.3", 118))
        self.assertTrue(tools.supported_predecessor("0.0.5", 123))
        self.assertTrue(tools.supported_predecessor("0.0.7", 127))
        self.assertTrue(tools.supported_predecessor("0.0.9", 129))
        self.assertFalse(tools.supported_predecessor("0.0.3", 119))
        self.assertFalse(tools.supported_predecessor("0.0.2", 118))
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            core = root / "Sources/NearpaneCore"
            core.mkdir(parents=True)
            preset = (release.ROOT / "Sources/NearpaneCore/PublicReleasePreset.swift").read_text()
            future_build = max(tools.PREDECESSOR_VERSIONS) + 1
            preset, version_count = re.subn(r'static let currentVersion = "[^"]+"',
                                            'static let currentVersion = "9.9.9"', preset)
            preset, build_count = re.subn(r'static let currentBuild = [0-9]+',
                                          f'static let currentBuild = {future_build}', preset)
            self.assertEqual((version_count, build_count), (1, 1))
            (core / "PublicReleasePreset.swift").write_text(preset)
            source = (release.ROOT / "Sources/NearpaneCore/OfficialModules.swift").read_text()
            catalog = core / "OfficialModules.swift"
            catalog.write_text(source)
            versions = tools.reviewed_predecessors(root)
            self.assertEqual(versions[future_build], "9.9.9")
            self.assertEqual(versions[120], "0.0.4")
            self.assertEqual(versions[117], "0.0.3")
            self.assertNotIn(119, versions)
            catalog.write_text(source.replace('case 107: "0.0.2"', 'case 107 where build > 100: "0.0.2"'))
            with self.assertRaisesRegex(ValueError, "Unrecognized"):
                tools.reviewed_predecessors(root)

    def test_signed_host_must_launch_and_refuse_both_unqualified_operations(self):
        app = Path("/candidate/Nearpane.app")
        proof = {"abi": 1, "closed": True, "engines": [
            {"backend": backend, "unqualifiedWriteRefused": True} for backend in ("corner", "spaces")]}
        with patch.object(release.subprocess, "run") as launch:
            launch.return_value.returncode = 0
            launch.return_value.stderr = ""
            launch.return_value.stdout = json.dumps(proof)
            self.assertEqual(release.verify_r4_host_abi(app), proof)
            self.assertEqual(launch.call_args.args[0], [app / "Contents/MacOS/NearpaneHost", "--verify-stage-window-engine"])
            proof["engines"][1]["unqualifiedWriteRefused"] = False
            launch.return_value.stdout = json.dumps(proof)
            with self.assertRaises(ValueError):
                release.verify_r4_host_abi(app)
            launch.return_value.returncode = -6
            launch.return_value.stderr = "dyld: different Team IDs"
            with self.assertRaisesRegex(ValueError, "different Team IDs"):
                release.verify_r4_host_abi(app)

    def test_staging_rejects_an_engineering_image_or_an_existing_profile_before_launch(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            output = root / "release"
            output.mkdir()
            (output / "package-verification.json").write_text(json.dumps({"signing": "ADHOC_ENGINEERING_ONLY"}))
            profile = root / "new-profile"
            with patch.object(release.subprocess, "run") as launch:
                with self.assertRaisesRegex(ValueError, "final signed"):
                    release.stage_qualification_fixture(output, profile)
                self.assertFalse(profile.exists())
                profile.mkdir()
                with self.assertRaisesRegex(ValueError, "fresh external"):
                    release.stage_qualification_fixture(output, profile)
                with self.assertRaisesRegex(ValueError, "fresh external"):
                    release.stage_qualification_fixture(output, output / "profile")
                launch.assert_not_called()

    def test_release_gate_requires_local_sidecar_before_readback(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaisesRegex(ValueError, "Missing detached"):
                release.qualification_gate(Path(directory), prepublish=True)

    def test_beta_final_gate_reads_beta_assets_without_replacing_stable_website(self):
        import r4_public_assets
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            artifacts = {}
            names = [f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.{ext}" for ext in ("dmg", "zip")]
            names += [f"Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip" for slug, *_ in release.MODULES]
            for name in names:
                path = output / name; path.write_bytes(name.encode())
                artifacts[name] = {"sha256": release.sha(path), "byteCount": path.stat().st_size}
            package = dict(version=release.VERSION, build=release.BUILD, tag=release.TAG, moduleTag=release.MODULE_TAG,
                           sourceRevision="a" * 40, signing="DEVELOPER_ID", sourceState="clean",
                           notarization="ACCEPTED_APP_MODULE_AND_DMG", gatekeeper="PASS", app={}, artifacts=artifacts)
            (output / "package-verification.json").write_text(json.dumps(package))
            acceptance = output / "acceptance.json"
            acceptance.write_text(json.dumps({"r4Environment": {"hostCDHash": "b" * 40, "evidenceID": "accepted"}}))
            qualification = {"hostCDHash": "b" * 40, "evidenceID": "accepted"}
            readback = Mock(side_effect=[{"assets": {release.R4_SIDECAR: {"anonymousReadback": "PASS"}}},
                                        {"assets": {name: artifacts[name] for name in names[:2]}}])
            with patch.object(release, "info", return_value={"NearpaneSourceRevision": "a" * 40}), \
                    patch.object(release, "verify_app", return_value={}), \
                    patch.object(release.release_versions, "release_inventory", return_value={}) as inventory, \
                    patch.object(release.release_versions, "verify_predecessor"), \
                    patch.object(release, "validate_acceptance", return_value=[]), \
                    patch.object(release, "verify_r4_module_set"), \
                    patch.object(release, "qualification_gate", return_value=qualification), \
                    patch.object(release, "r4_module_assets", return_value={}), \
                    patch.object(r4_public_assets, "readback", readback), \
                    patch.object(r4_public_assets, "website_readback") as website:
                result = release.final_gate(output, acceptance)
            inventory.assert_called_once_with(release.ROOT, (release.VERSION, release.BUILD))
            website.assert_not_called()
            self.assertTrue(all(call.kwargs == {"prerelease": True} for call in readback.call_args_list))
            self.assertEqual(result["decision"], "GO")
            self.assertEqual(result["publication"], {"channel": "beta", "prerelease": True, "makeLatest": False,
                "feedURL": release.signing.gate.update_runtime.BETA_FEED_URL})

    def test_all_r4_families_read_original_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "summary.json").write_text('{"status":"PASS"}')
            package = {"sourceRevision": "a" * 40, "app": {"executableSHA256": "b" * 64,
                           "spacesWorkerSHA256": "c" * 64, "hostCDHash": "d" * 40, "bundleTreeSHA256": "e" * 64}}
            for name, keys in release.R4_QUALIFICATION.items():
                packet = dict(schema=1, scenario=name, sourceRevision=package["sourceRevision"],
                              executableSHA256=package["app"]["executableSHA256"], spacesWorkerSHA256=package["app"]["spacesWorkerSHA256"],
                              physicalConsole=True, cleanup=True,
                              observations=dict.fromkeys(keys, {"status":"PASS", "raw":"summary.json"}))
                (root / "proof.json").write_text(json.dumps(packet))
                manifest = {"observation":"proof.json", "evidence":[{"path":"proof.json"}, {"path":"summary.json"}]}
                with self.subTest(name=name), self.assertRaises(ValueError):
                    release.verify_r4_proof(name, manifest, root, package)

    def test_physical_trackpad_observation_is_optional_but_never_assumed_or_unverified(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            name = "r4_sidebar_pressure_and_native_gestures"
            package = dict(sourceRevision="a"*40,app=dict(executableSHA256="b"*64,spacesWorkerSHA256="c"*64))
            proof = dict(schema=1,scenario=name,sourceRevision=package["sourceRevision"],
                executableSHA256=package["app"]["executableSHA256"],spacesWorkerSHA256=package["app"]["spacesWorkerSHA256"],
                physicalConsole=True,cleanup=True,
                observations={key:dict(status="PASS",raw="trace.json") for key in release.R4_QUALIFICATION[name]})
            check = dict(observation="proof.json",evidence=[dict(path=p) for p in ("proof.json","trace.json","gesture.json")])
            (root/"gesture.json").write_text('{"status":"FAIL"}')
            def verify():
                (root/"proof.json").write_text(json.dumps(proof))
                release.verify_r4_proof(name,check,root,package)
            with patch("r4_sidebar_evidence.verify_sidebar_groups") as sidebar, \
                    patch.object(release,"verify_physical_gestures",side_effect=ValueError("physical original failed")) as physical:
                verify()
                sidebar.assert_called_once()
                physical.assert_not_called()
                proof["observations"]["nativeThreeFingerGesture"] = dict(status="PASS",raw="gesture.json")
                with self.assertRaisesRegex(ValueError,"physical original failed"):
                    verify()
                physical.assert_called_once()
                proof["observations"]["nativeThreeFingerGesture"]["status"] = "NOT_RUN"
                with self.assertRaisesRegex(ValueError,"Missing bound raw"):
                    verify()

    def test_r4_observation_requires_bound_raw_and_clean_physical_endpoint(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source, host, worker = "a" * 40, "b" * 64, "c" * 64
            name = "r4_last_window_yellow_and_safe_input"
            package = {"sourceRevision": source, "app": {"executableSHA256": host, "spacesWorkerSHA256": worker}}
            proof = {"schema": 1, "scenario": name, "sourceRevision": source, "executableSHA256": host,
                     "spacesWorkerSHA256": worker, "physicalConsole": True, "cleanup": True,
                     "observations": {k: {"status": "PASS", "raw": "trace"} for k in release.R4_QUALIFICATION[name]}}
            check = {"evidence": [{"path": "proof"}, {"path": "trace"}], "observation": "proof"}
            def verify():
                (root / "proof").write_text(json.dumps(proof))
                release.verify_r4_proof(name, check, root, package)
            (root / "trace").write_text(json.dumps({"status": "PASS"}))
            with self.assertRaises(ValueError):
                verify()
            for field, value in (("cleanup", False), ("physicalConsole", False), ("sourceRevision", "d" * 40),
                                 ("spacesWorkerSHA256", "e" * 64)):
                with patch.dict(proof, {field: value}), self.assertRaises(ValueError):
                    verify()
            with patch.dict(proof["observations"]["nativeYellow"], {"raw": "proof"}), self.assertRaises(ValueError):
                verify()


if __name__ == "__main__":
    unittest.main()
