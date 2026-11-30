#!/usr/bin/env python3
"""Checks the successor's packaging policy without signing or publishing."""
import base64
import importlib.util
import json
import os
import sys
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET": "spaces-r4"}):
    spec = importlib.util.spec_from_file_location("r4_release", Path(__file__).with_name("public-release.py"))
    release = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(release)


class SuccessorTests(unittest.TestCase):
    def test_asset_names_are_disjoint_and_worker_is_module_owned(self):
        self.assertEqual((release.VERSION, release.BUILD, release.TAG), ("0.1.0", 102, "nearpane-v0.1.0"))
        self.assertEqual(len(release.MODULES), 3)
        self.assertEqual([m[0] for m in release.MODULES if m[3]], ["lyrics"])
        self.assertIn("NearpaneSpacesEngine", release.FORBIDDEN_HELPERS)
        self.assertEqual({name for name, _ in release.R4_HOST_HELPERS}, {"NearpaneSpaceAction", "NearpaneCornerGuardian"})
        self.assertNotEqual(release.MODULE_TAG, release.PUBLISHED_MODULES["moduleTag"])
        self.assertFalse(release.requires_published_riftlet())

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
            verify()
            for field, value in (("cleanup", False), ("physicalConsole", False), ("sourceRevision", "d" * 40),
                                 ("spacesWorkerSHA256", "e" * 64)):
                with patch.dict(proof, {field: value}), self.assertRaises(ValueError):
                    verify()
            with patch.dict(proof["observations"]["nativeYellow"], {"raw": "proof"}), self.assertRaises(ValueError):
                verify()


if __name__ == "__main__":
    unittest.main()
