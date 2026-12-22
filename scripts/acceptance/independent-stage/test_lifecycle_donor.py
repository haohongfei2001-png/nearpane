from pathlib import Path
import json
import tempfile
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile

import lifecycle_donor as donor
from mixed_donor import WORKFLOW


class LifecycleDonorTests(unittest.TestCase):
    def test_source_failure_reaches_only_full_engineering_replay_without_qualification(self):
        revision, harness = "b" * 40, "c" * 40
        repo = {"full_name": donor.REPO, "id": 6}
        run = dict(id=4, head_sha=revision, status="completed", event="push", path=WORKFLOW,
                   head_branch=donor.BRANCH, repository=repo, head_repository=repo, run_attempt=1)
        job = dict(id=7, name="Independent Stage (full)", run_id=4, head_sha=revision, run_attempt=1,
                   status="completed", conclusion="failure", steps=[
                       dict(name="Rust, FFI, group lifecycle and R4 integration source tests", conclusion="failure"),
                       dict(name="Build complete candidate with embedded tools", conclusion="success"),
                       dict(name="Preserve every terminal result and candidate", conclusion="success")])
        artifact = dict(id=3, name=f"nearpane-independent-stage-{revision}-full", expired=False,
                        digest="sha256:" + "a" * 64, size_in_bytes=9,
                        workflow_run=dict(id=4, head_sha=revision, head_branch=donor.BRANCH, repository_id=6, head_repository_id=6))
        env = dict(GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted", GITHUB_REPOSITORY=donor.REPO,
                   GITHUB_REF_NAME=donor.BRANCH, GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_SHA=harness)
        for rapid in (False, True):
            with self.subTest(rapid=rapid), tempfile.TemporaryDirectory() as temporary:
                out = Path(temporary) / "out"
                argv = ["lifecycle_donor.py", str(out), "4@" + revision] + (["--rapid-takeover"] if rapid else [])
                with (patch("sys.argv", argv), patch.dict(donor.os.environ, env, clear=True), patch.object(donor.os, "umask"),
                      patch.object(donor, "api", side_effect=[run, {"jobs": [job]}, {"artifacts": [artifact]}]),
                      patch.object(donor, "command", side_effect=lambda *args: "" if args[1] == "status" else harness),
                      patch.object(donor, "engine_inputs", return_value={"verified": "original"}),
                      patch.object(donor.subprocess, "run", return_value=Mock(returncode=0)),
                      patch.object(donor, "extract_candidate", side_effect=ValueError("original archive still required")) as extract):
                    self.assertEqual(donor.main(), 2)
                summary = json.loads((out / "summary.json").read_text())
                self.assertIs(summary["qualificationGranted"], False)
                if rapid:
                    extract.assert_not_called()
                    self.assertEqual(summary["reason"], "missing successful donor source tests")
                else:
                    self.assertEqual(summary["sourceChecks"], "FAIL")
                    self.assertEqual(summary["reason"], "original archive still required")
                    self.assertTrue(extract.call_args.kwargs["lifecycle_replay"])
                    self.assertEqual(extract.call_args.args[2]["sourceChecks"], "FAIL")

    def test_original_acceptance_files_and_framework_aliases_are_exact(self):
        for defect in (None, "changedAlias", "missingSeal", "falseProduct", "notEngineering", "badPath"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp).resolve()
                workspace = root / "workspace"
                for name in donor.BINDINGS + ("Contents/versioned", "Contents/workspaceOnly"):
                    path = workspace / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"workspace")
                (workspace / "Contents/alias").symlink_to("versioned")
                archive = root / "source.zip"
                with ZipFile(archive, "w") as z:
                    prefix = donor.BASE + donor.APP + "/"
                    for name in donor.BINDINGS + ("Contents/versioned", "Contents/alias"):
                        if defect == "missingSeal" and name == donor.BINDINGS[1]:
                            continue
                        value = b"actual deployed" if name.endswith(("versioned", "alias")) else name.encode()
                        z.writestr(prefix + name, b"wrong" if defect == "changedAlias" and name.endswith("alias") else value)
                    if defect == "badPath":
                        z.writestr(prefix + "Contents/../outside", b"wrong")
                    z.writestr(donor.BASE + "product-result.json", json.dumps({
                        "purpose": "restartLifecycle" if defect == "falseProduct" else "product",
                        "productScenario": "full", "actualR4Inputs": 22,
                        "qualificationGranted": defect == "notEngineering",
                        "reasonBeforeCleanup": "realR4ButtonsDispatchedAndReadBack",
                        "cleanup": True, "hostPID": 15, "hostBirth": 30,
                        "profile": "/original", "nonce": "session"}))
                if defect:
                    with self.assertRaises(ValueError):
                        donor.restore_original(archive, workspace, root / "restored")
                else:
                    files, subject = donor.restore_original(archive, workspace, root / "restored")
                    self.assertEqual(files[donor.BINDINGS[2]], donor.digest(root / "restored" / donor.BINDINGS[2]))
                    self.assertEqual(subject["hostPID"], 15)
                    self.assertTrue((root / "restored/Contents/alias").is_symlink())
                    self.assertFalse((root / "restored/Contents/workspaceOnly").exists())
