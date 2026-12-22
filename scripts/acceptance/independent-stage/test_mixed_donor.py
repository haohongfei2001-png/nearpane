import io
import json
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile, ZipInfo

import mixed_donor as donor


class MixedDonorTests(unittest.TestCase):
    def setUp(self):
        self.sha = "b" * 40
        repo = {"full_name": donor.REPO, "id": 6}
        self.run = {"id": 4, "head_sha": self.sha, "status": "completed", "event": "workflow_dispatch",
                    "path": donor.WORKFLOW, "head_branch": donor.BRANCH, "repository": repo, "head_repository": repo,
                    "run_attempt": 1}
        self.job = {"id": 7, "name": "Independent Stage (product-lifecycle)", "run_id": 4, "run_attempt": 1,
                    "head_sha": self.sha, "conclusion": "failure", "steps": [{"name": name, "conclusion": "success"}
                    for name in ("Build complete candidate with embedded tools", "Preserve every terminal result and candidate")]}
        self.artifact = {"id": 3, "name": f"nearpane-independent-stage-{self.sha}-product-lifecycle", "expired": False,
                         "digest": "sha256:" + "a" * 64, "size_in_bytes": 9,
                         "workflow_run": {"id": 4, "head_sha": self.sha, "head_branch": donor.BRANCH,
                                          "repository_id": 6, "head_repository_id": 6}}

    def check(self):
        return donor.provenance(4, self.sha, self.run, [self.job], [self.artifact])

    def test_original_packaging_can_precede_a_real_lifecycle_failure(self):
        self.assertEqual(self.check()["jobConclusion"], "failure")
        self.job["steps"][0]["conclusion"] = "failure"
        with self.assertRaises(ValueError):
            self.check()

    def test_completed_full_release_reuses_source_and_build_without_claiming_native_success(self):
        self.job["name"] = "Independent Stage (full)"
        self.job["status"] = "completed"
        self.artifact["name"] = f"nearpane-independent-stage-{self.sha}-full"
        self.job["steps"].insert(0, {"name": "Rust, FFI, group lifecycle and R4 integration source tests", "conclusion": "success"})
        for event in ("push", "workflow_dispatch"):
            self.run["event"] = event
            for status in ("in_progress", "completed"):
                self.run["status"] = status
                for split in (False, True):
                    with self.subTest(event=event, status=status, split=split):
                        result = donor.provenance(4, self.sha, self.run, [self.job], [self.artifact], split=split)
                        self.assertEqual((result["lane"], result["jobConclusion"]), ("full", "failure"))
        for status in ("queued", "in_progress"):
            with self.subTest(job_status=status), patch.dict(self.job, {"status": status}), self.assertRaises(ValueError):
                self.check()
        for step in self.job["steps"]:
            for conclusion in ("failure", "skipped", None):
                with self.subTest(step=step["name"], conclusion=conclusion), \
                     patch.dict(step, {"conclusion": conclusion}), self.assertRaises(ValueError):
                    self.check()
        for key, value in (("event", "pull_request"), ("head_branch", "codex/pr16-native-split-" + self.sha[:8]),
                           ("head_sha", "a" * 40), ("status", "queued")):
            with self.subTest(key=key), patch.dict(self.run, {key: value}), self.assertRaises(ValueError):
                donor.provenance(4, self.sha, self.run, [self.job], [self.artifact], split=True)

    def test_source_manifest_matches_the_actual_full_or_dedicated_donor(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            for lane in ("full", "product-lifecycle"):
                for source in ("PASS", "NOT_RUN", "FAIL"):
                    with self.subTest(lane=lane, source=source):
                        outer = base / f"{lane}-{source}.zip"
                        manifest = dict(schema=1, revision=self.sha, sourceChecks=source,
                                        fullBuild="PASS", bundleSignature="PASS", qualificationGranted=False)
                        with ZipFile(outer, "w") as zipped:
                            zipped.writestr(donor.BASE + ".json", json.dumps(manifest))
                            zipped.writestr(donor.BASE + ".sha256", "invalid checksum")
                            zipped.writestr(donor.BASE + ".zip", b"")
                        receipt = dict(lane=lane, productRevision=self.sha, artifactSize=outer.stat().st_size,
                                       artifactSHA256=donor.digest(outer))
                        # The correct source result proceeds to the independent
                        # archive check; it does not bypass that existing gate.
                        accepted = source == ("PASS" if lane == "full" else "NOT_RUN")
                        reason = "checksum filename mismatch" if accepted else "build manifest mismatch"
                        with self.assertRaisesRegex(ValueError, reason):
                            donor.extract_candidate(outer, base, receipt)

    def test_only_lifecycle_replay_accepts_an_executed_failed_source_check(self):
        self.job.update(name="Independent Stage (full)", status="completed")
        self.artifact["name"] = f"nearpane-independent-stage-{self.sha}-full"
        source = {"name": "Rust, FFI, group lifecycle and R4 integration source tests", "conclusion": "failure"}
        self.job["steps"].insert(0, source)
        replay = lambda: donor.provenance(4, self.sha, self.run, [self.job], [self.artifact], lifecycle_replay=True)
        for conclusion, expected in (("success", "PASS"), ("failure", "FAIL")):
            with self.subTest(conclusion=conclusion), patch.dict(source, {"conclusion": conclusion}):
                proof = replay()
                self.assertEqual(proof["sourceChecks"], expected)
                self.assertIs(proof["qualificationGranted"], False)
        with self.assertRaises(ValueError):
            self.check()
        for conclusion in ("skipped", "cancelled", "timed_out", "neutral", None):
            with self.subTest(conclusion=conclusion), patch.dict(source, {"conclusion": conclusion}), self.assertRaises(ValueError):
                replay()
        for step in self.job["steps"][1:]:
            with self.subTest(step=step["name"]), patch.dict(step, {"conclusion": "failure"}), self.assertRaises(ValueError):
                replay()
        for obj, key, value in ((self.job, "status", "in_progress"), (self.artifact, "digest", ""),
                                (self.run, "head_sha", "a" * 40), (self.job, "steps", self.job["steps"][1:])):
            with self.subTest(key=key), patch.dict(obj, {key: value}), self.assertRaises(ValueError):
                replay()
        with patch.dict(self.job, {"name": "Independent Stage (product-lifecycle)"}), self.assertRaisesRegex(ValueError, "executed full source"):
            replay()

    def test_lifecycle_manifest_preserves_failure_and_still_requires_the_original_archive(self):
        cases = (("PASS", "PASS", "checksum filename mismatch"),
                 ("FAIL", "FAIL", "checksum filename mismatch"),
                 ("FAIL", "PASS", "build manifest mismatch"),
                 ("PASS", "FAIL", "build manifest mismatch"),
                 ("NOT_RUN", "NOT_RUN", "executed full source"),
                 ("UNKNOWN", "UNKNOWN", "executed full source"))
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            for observed, declared, reason in cases:
                with self.subTest(observed=observed, declared=declared):
                    outer = base / f"{observed}-{declared}.zip"
                    manifest = dict(schema=1, revision=self.sha, sourceChecks=declared,
                                    fullBuild="PASS", bundleSignature="PASS", qualificationGranted=False)
                    with ZipFile(outer, "w") as zipped:
                        zipped.writestr(donor.BASE + ".json", json.dumps(manifest))
                        zipped.writestr(donor.BASE + ".sha256", "invalid checksum")
                        zipped.writestr(donor.BASE + ".zip", b"")
                    receipt = dict(lane="full", productRevision=self.sha, sourceChecks=observed,
                                   artifactSize=outer.stat().st_size, artifactSHA256=donor.digest(outer))
                    with self.assertRaisesRegex(ValueError, reason):
                        donor.extract_candidate(outer, base, receipt, lifecycle_replay=True)
                    if observed == "FAIL":
                        with self.assertRaisesRegex(ValueError, "donor source result mismatch"):
                            donor.extract_candidate(outer, base, receipt)

    def test_other_workflows_refs_forks_lanes_and_retry_attempts_do_not_count(self):
        for obj, key, invalid in [(self.run, "path", "other"), (self.run, "head_repository", {"id": 3, "full_name": "other"}),
                                  (self.run, "head_branch", "main"), (self.job, "name", "Independent Stage (r4-fast)"),
                                  (self.job, "run_attempt", 2), (self.artifact["workflow_run"], "id", 9),
                                  (self.artifact, "expired", True), (self.artifact, "digest", "")]:
            with self.subTest(key=key), patch.dict(obj, {key: invalid}), self.assertRaises(ValueError):
                self.check()

    def test_split_fixture_reuses_the_exact_release_from_its_original_source_job(self):
        lane = "native-split-host"
        branch = "codex/pr16-native-split-" + self.sha[:8]
        self.run["head_branch"] = self.artifact["workflow_run"]["head_branch"] = branch
        self.job["name"] = "Independent Stage (" + lane + ")"
        self.artifact["name"] = f"nearpane-independent-stage-{self.sha}-{lane}"
        def check():
            return donor.provenance(4, self.sha, self.run, [self.job], [self.artifact], split=True)
        self.assertEqual(check()["sourceBranch"], branch)
        for obj, key, other in [(self.job, "head_sha", "a" * 40),
                                (self.artifact["workflow_run"], "head_branch", donor.BRANCH),
                                (self.run, "head_branch", "codex/pr16-native-split-00000000")]:
            with self.subTest(key=key), patch.dict(obj, {key: other}), self.assertRaises(ValueError):
                check()

    def test_donor_spec_requires_an_exact_revision(self):
        self.assertEqual(donor.donor_spec("46531804549@" + self.sha), (46531804549, self.sha))
        for arg in ("12@main", "-1@" + self.sha, "12@" + self.sha + "/.."):
            with self.subTest(arg=arg), self.assertRaises(ValueError):
                donor.donor_spec(arg)

    def test_engine_or_acceptance_packaging_drift_rejected(self):
        def object_id(*argv):
            return "changed" if argv[-1] == "harness:Resources/NearpaneHost.entitlements" else "original"
        with patch.object(donor, "command", side_effect=object_id), self.assertRaises(ValueError):
            donor.engine_inputs("candidate", "harness")

    def test_archives_cannot_escape_or_write_through_links(self):
        for name, target, child in (("../escape", None, False), ("link", "../outside", False),
                                    ("link", "real", True), ("link", "real", False)):
            with self.subTest(name=name, target=target, child=child):
                with ZipFile(io.BytesIO(), "w") as z:
                    entry = ZipInfo(donor.APP + "/" + name)
                    if target:
                        entry.external_attr = (stat.S_IFLNK | 0o777) << 16
                    z.writestr(entry, target or "")
                    if child:
                        z.writestr(entry.filename + "/surprise", "")
                    if target == "real" and not child:
                        donor.verify_archive_names(z)
                    else:
                        with self.assertRaises(ValueError):
                            donor.verify_archive_names(z)

    def test_missing_frames_cannot_be_counted_as_feedback(self):
        self.assertEqual(donor.frame_coverage({"R4ProductPath": "MIXED_SELECTION_COMPLETE"}), {})
        row = {"available": 0, "missing": {"noCorrelatedPendingDisplayFrame": 3}}
        kinds = {"singleton": {"feedbackPresented": row, "targetGroupUsableObserved": {"available": 3}}}
        self.assertEqual(donor.frame_coverage({"productReceipt": {"mixedTiming": {"distributionBySelection": kinds}}}),
                         {"singleton": row})

    def test_rapid_reuses_the_verified_release_and_retains_original_cleanup_gate(self):
        harness = "c" * 40
        env = dict(GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted", GITHUB_REPOSITORY=donor.REPO,
                   GITHUB_REF_NAME=donor.BRANCH, GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_SHA=harness)
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            app = base / donor.APP
            archive = base / "libengine.a"
            archive.write_bytes(b"external-controller-only")
            def build(_command, output, _name, _env):
                (output / "build-controller-engine.log").write_text(str(archive) + "\n")
                return {"status": "PASS"}
            for defect in ("none", "fixtureExit", "systemFailure", "firstChange", "missingFirstChange"):
                out = base / defect
                runtime = dict(R4ProductPath="RAPID_SELECTION_COMPLETE", engine="PASS",
                               fixtureCleanup=[{"exit": 0}, {"exit": int(defect == "fixtureExit")}])
                if defect == "systemFailure":
                    runtime["nativeDesktopSwitch"] = "FAIL"
                current_env = dict(env)
                if defect in ("firstChange", "missingFirstChange"):
                    current_env["NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE"] = "1"
                    if defect == "firstChange":
                        runtime["productReceipt"] = {"rapidFirstWindowChange": {"status": "OBSERVED"}}
                with (patch("sys.argv", ["mixed_donor.py", str(out), "4@" + self.sha, "--rapid-selection"]),
                      patch.dict(donor.os.environ, current_env, clear=True), patch.object(donor.os, "umask"),
                      patch.object(donor, "api", side_effect=[self.run, {"jobs": [self.job]}, {"artifacts": [self.artifact]}]),
                      patch.object(donor, "command", return_value=harness),
                      patch.object(donor, "engine_inputs", return_value={"verified": "original"}),
                      patch.object(donor.subprocess, "run", return_value=Mock(returncode=0)),
                      patch.object(donor, "extract_candidate", return_value=(app, {"originalBundle": {"hash": "original"}})),
                      patch.object(donor, "bundle_identity", return_value={"hash": "original"}),
                      patch.object(donor, "select_toolchain", return_value={"status": "AVAILABLE"}),
                      patch.object(donor, "digest", return_value="archive-hash"),
                      patch.object(donor, "execute", side_effect=build),
                      patch.object(donor, "runtime_checks", return_value=runtime) as replay):
                    self.assertEqual(donor.main(), int(defect not in ("none", "firstChange")))
                    args, keywords = replay.call_args
                    self.assertEqual(args[3:6], (app, 1, self.sha))
                    self.assertEqual(args[1]["NEARPANE_R4_FEEDBACK_FRAMES"], "0")
                    self.assertEqual(keywords, dict(host_sampling=False, product_scenario="rapidSelection", trace_policy="diagnostic"))
                    receipt = json.loads((out / "donor.json").read_text())
                    self.assertEqual(receipt["jobConclusion"], "failure")
                    self.assertEqual(receipt["lane"], "product-lifecycle")


if __name__ == "__main__":
    unittest.main()
