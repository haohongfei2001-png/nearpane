#!/usr/bin/env python3
"""Regression for command-only staging, with disposable synthetic byte fixtures.

Production helper pins are asserted separately and never rewritten on disk.
Positive transformation tests temporarily enroll only their in-memory fixtures;
they do not qualify a real signed package, feed, download or installed upgrade.
"""
import argparse
import ast
import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import stat
import tempfile
import unittest
from unittest.mock import patch
import zipfile


spec = importlib.util.spec_from_file_location("upgrade_stager", Path(__file__).with_name("stage-private-upgrade-103.py"))
stager = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stager)

ORIGINAL_PINS = {
    "prepare-private-update-fixture.py": "2ae0c25c3c2ca300d06c20bb7beab0d58eb1452e127b94a06da3cc618fce9a51",
    "prepare-private-appcast.py": "6a62af2480606a12bea64f4800613a4adf7ecce2009c41b173ff963d083ada88",
    "build100-update-baseline.py": "223aae38a2a0c6c213d5b103fc1ce863a8192afc5a1f57d0888482869713743f",
}
FIXTURE = b'''# Only token-level version literals are eligible for adaptation.
VERSION = "0.0.0"
BUILD = 101
BUILD_TEXT = "101"
TITLE = "Nearpane 0.0.0 (101)"
CHECK_VERSION = "0.0.0"
CHECK_BUILD = 101
BASELINE = 100
IDENTITY = "fixed-enrollment-101-is-not-a-build-literal"
raise RuntimeError("Synthetic helpers must not be executed by the stager")
'''
FIXTURES = {
    "prepare-private-update-fixture.py": FIXTURE,
    "prepare-private-appcast.py": FIXTURE + b'SECOND_VERSION = "0.0.0"\nSECOND_BUILD = "101"\n',
    "build100-update-baseline.py": b'BUILD = 100\nIDENTITY = "original-enrollment"\n',
}
FIXTURE_PINS = {name: hashlib.sha256(raw).hexdigest() for name, raw in FIXTURES.items()}
SOURCE = "1" * 40


def assignments(raw):
    return {node.targets[0].id: ast.literal_eval(node.value) for node in ast.parse(raw).body
            if isinstance(node, ast.Assign)}


class SealedAdaptationTests(unittest.TestCase):
    def test_production_enrollment_and_original_pins_are_unchanged(self):
        self.assertEqual(stager.PINS, ORIGINAL_PINS)
        self.assertEqual(stager.ACCEPTANCE, Path("/private/tmp/nearpane-auto-update-20261129/acceptance"))

    def test_real_seal_rejects_unenrolled_bytes_including_the_baseline(self):
        for name, raw in FIXTURES.items():
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "Legacy helper differs"):
                stager.adapt(name, raw, 107, "0.0.2")

    def test_only_explicit_reviewed_version_build_pairs_are_accepted(self):
        for version, build in [("0.0.1", 107), ("0.0.2", 105), ("0.0.2", 106), ("0.0.3", 107), ("0.0.2", 108)]:
            with self.subTest(version=version, build=build), self.assertRaisesRegex(ValueError, "Unreviewed target version/build pair"):
                stager.adapt("prepare-private-update-fixture.py", FIXTURE, build, version)
        with self.assertRaisesRegex(ValueError, "Unreviewed target version/build pair"):
            stager.adapt("prepare-private-update-fixture.py", FIXTURE, 107)

    def test_target_literals_change_without_changing_baseline_or_unrelated_identity(self):
        with patch.object(stager, "PINS", FIXTURE_PINS):
            for version, build in [("0.0.1", 103), ("0.0.1", 104), ("0.0.1", 105), ("0.0.2", 107)]:
                for name in ["prepare-private-update-fixture.py", "prepare-private-appcast.py"]:
                    with self.subTest(version=version, build=build, helper=name):
                        adapted = stager.adapt(name, FIXTURES[name], build, version)
                        actual = assignments(adapted)
                        self.assertEqual(actual["VERSION"], version)
                        self.assertEqual(actual["BUILD"], build)
                        self.assertEqual(actual["BUILD_TEXT"], str(build))
                        self.assertEqual(actual["TITLE"], f"Nearpane {version} ({build})")
                        self.assertEqual(actual["BASELINE"], 100)
                        self.assertEqual(actual["IDENTITY"], "fixed-enrollment-101-is-not-a-build-literal")
            self.assertIsNone(stager.adapt("build100-update-baseline.py", FIXTURES["build100-update-baseline.py"], 107, "0.0.2"))
        self.assertEqual(stager.PINS, ORIGINAL_PINS)

    def test_original_six_and_eight_token_edit_guards_remain_required(self):
        for name in ["prepare-private-update-fixture.py", "prepare-private-appcast.py"]:
            incomplete = FIXTURES[name].replace(b'CHECK_BUILD = 101\n', b'CHECK_BUILD = 100\n')
            with self.subTest(name=name), patch.object(stager, "PINS", {name: hashlib.sha256(incomplete).hexdigest()}):
                with self.assertRaisesRegex(ValueError, "Unexpected target-version edit count"):
                    stager.adapt(name, incomplete, 107, "0.0.2")


class CommandPlanTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.acceptance = self.root / "acceptance"
        self.acceptance.mkdir()
        self.legacy = self.acceptance / "original-helpers"
        self.legacy.mkdir()
        for name, raw in FIXTURES.items():
            (self.legacy / name).write_bytes(raw)
        self.candidate = self.root / "candidate"
        self.candidate.mkdir()
        self.output = self.acceptance / "107-private-stage"
        self.args = argparse.Namespace(candidate=self.candidate, legacy_acceptance=self.legacy,
            output=self.output, target_version="0.0.2", target_build=107,
            release_id=42, target_asset_id=43, stage=False)
        for attribute, value in [("ACCEPTANCE", self.acceptance), ("PINS", FIXTURE_PINS)]:
            replacement = patch.object(stager, attribute, value)
            replacement.start()
            self.addCleanup(replacement.stop)
        self.make_candidate()

    def make_candidate(self, version="0.0.2", build=107, **plist_changes):
        archive = self.candidate / f"Nearpane-{version}-{build}-arm64.zip"
        info = {"CFBundleShortVersionString": version, "CFBundleVersion": str(build), "NearpaneSourceRevision": SOURCE}
        info.update(plist_changes)
        with zipfile.ZipFile(archive, "w") as package:
            package.writestr("Nearpane.app/Contents/Info.plist", plistlib.dumps(info))
        self.archive = archive
        self.report = {"version": version, "build": build, "signing": "DEVELOPER_ID", "sourceState": "clean",
            "notarization": "ACCEPTED_APP_MODULE_AND_DMG", "gatekeeper": "PASS", "sourceRevision": SOURCE,
            "artifacts": {archive.name: {"sha256": stager.sha(archive), "byteCount": archive.stat().st_size}}}
        self.save_report()

    def save_report(self):
        (self.candidate / "package-verification.json").write_text(json.dumps(self.report))

    def test_107_read_only_plan_keeps_private_build100_and_all_side_effect_counters(self):
        before = {str(path.relative_to(self.root)): path.read_bytes() for path in self.root.rglob("*") if path.is_file()}
        result = stager.plan(self.args)
        after = {str(path.relative_to(self.root)): path.read_bytes() for path in self.root.rglob("*") if path.is_file()}
        self.assertEqual(before, after)
        self.assertFalse(self.output.exists())
        self.assertEqual(result["scope"], "prepare_private_engineering_100_to_107_commands_only")
        self.assertEqual((result["baselineBuild"], result["targetVersion"], result["targetBuild"]), (100, "0.0.2", 107))
        self.assertIn("not a public 105-to-107", result["baselineScope"])
        self.assertEqual(result["releaseQualification"], "HOLD")
        self.assertEqual((result["networkRequests"], result["keychainAccess"], result["applicationStarts"], result["profileWrites"]),
                         (0, False, 0, 0))
        # The planner resolves both existing inputs. On macOS, TMPDIR may use
        # /var while the canonical paths passed to the subprocess use /private/var.
        command = result["feedCommand"]
        self.assertEqual(command.count("--target-zip"), 1)
        self.assertEqual(command[command.index("--target-zip") + 1], str(self.archive.resolve(strict=True)))
        baseline = (self.legacy / "build100-update-baseline.py").resolve(strict=True)
        self.assertEqual(result["sealOnlyCommand"][1], str(baseline))
        self.assertEqual(result["sealOnlyCommand"][2:5], ["--seal-only", "--run", "upgrade-001"])

    def test_staging_writes_only_two_adapted_copies_and_command_plan(self):
        self.args.stage = True
        result = stager.plan(self.args)
        self.assertEqual({path.name for path in self.output.iterdir()},
            {"prepare-private-update-fixture.py", "prepare-private-appcast.py", "commands.json"})
        self.assertEqual(stat.S_IMODE(self.output.stat().st_mode), 0o700)
        for name, raw in FIXTURES.items():
            self.assertEqual((self.legacy / name).read_bytes(), raw)
        self.assertEqual(assignments((self.output / "prepare-private-update-fixture.py").read_bytes())["VERSION"], "0.0.2")
        self.assertEqual(json.loads((self.output / "commands.json").read_text()), result)
        self.assertFalse((self.output / "feed").exists())

    def test_previous_reviewed_001_pairs_keep_their_existing_plan(self):
        for build in [103, 104, 105]:
            with self.subTest(build=build):
                self.args.target_version, self.args.target_build = "0.0.1", build
                self.make_candidate("0.0.1", build)
                result = stager.plan(self.args)
                self.assertEqual((result["targetVersion"], result["targetBuild"], result["baselineBuild"]), ("0.0.1", build, 100))
                self.assertFalse(self.output.exists())

    def test_107_cannot_be_requested_as_001(self):
        self.args.target_version = "0.0.1"
        with self.assertRaisesRegex(ValueError, "Unreviewed target version/build pair"):
            stager.plan(self.args)
        self.assertFalse(self.output.exists())

    def test_candidate_signing_notarization_gatekeeper_source_and_version_gates_remain_strict(self):
        rejected = {"version": "0.0.1", "build": 106, "signing": "ADHOC", "sourceState": "dirty",
                    "notarization": "REJECTED", "gatekeeper": "FAIL", "sourceRevision": "unknown"}
        for field, bad in rejected.items():
            with self.subTest(field=field):
                original = self.report[field]
                self.report[field] = bad
                self.save_report()
                with self.assertRaises(ValueError):
                    stager.plan(self.args)
                self.assertFalse(self.output.exists())
                self.report[field] = original

    def test_changed_zip_bytes_are_rejected_before_staging(self):
        with self.archive.open("ab") as stream:
            stream.write(b"changed")
        with self.assertRaisesRegex(ValueError, "Frozen ZIP changed"):
            stager.plan(self.args)
        self.assertFalse(self.output.exists())

    def test_wrong_zip_byte_count_is_rejected_even_with_correct_hash(self):
        self.report["artifacts"][self.archive.name]["byteCount"] += 1
        self.save_report()
        with self.assertRaisesRegex(ValueError, "Frozen ZIP changed"):
            stager.plan(self.args)

    def test_plist_version_build_and_source_must_match_the_frozen_report(self):
        for field, bad in [("CFBundleShortVersionString", "0.0.1"), ("CFBundleVersion", "105"),
                           ("NearpaneSourceRevision", "2" * 40)]:
            with self.subTest(field=field):
                self.make_candidate(**{field: bad})
                with self.assertRaisesRegex(ValueError, "ZIP source/version differs"):
                    stager.plan(self.args)
                self.assertFalse(self.output.exists())

    def test_changed_original_baseline_is_not_accepted_or_copied(self):
        original = self.legacy / "build100-update-baseline.py"
        original.write_bytes(original.read_bytes() + b"# changed\n")
        self.args.stage = True
        with self.assertRaisesRegex(ValueError, "Legacy helper differs: build100-update-baseline.py"):
            stager.plan(self.args)
        self.assertFalse(self.output.exists())

    def test_output_must_be_new_and_inside_the_enrolled_boundary(self):
        self.args.stage = True
        self.args.output = self.root / "outside"
        with self.assertRaisesRegex(ValueError, "enrolled acceptance boundary"):
            stager.plan(self.args)
        self.assertFalse(self.args.output.exists())
        self.args.output = self.output
        self.output.mkdir()
        marker = self.output / "keep"
        marker.write_bytes(b"original")
        with self.assertRaisesRegex(ValueError, "new private staging directory"):
            stager.plan(self.args)
        self.assertEqual(marker.read_bytes(), b"original")


if __name__ == "__main__":
    unittest.main()
