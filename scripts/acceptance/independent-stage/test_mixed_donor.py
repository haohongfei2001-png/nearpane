import io
import stat
import unittest
from unittest.mock import patch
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


if __name__ == "__main__":
    unittest.main()
