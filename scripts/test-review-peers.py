"""Exercise actual shallow fetch + review in disposable, offline repositories."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

from product_review import branch_series


class PeerTests(unittest.TestCase):
    def test_series_is_a_work_scope_not_a_bundle_version(self):
        for role in "dev design fix reliability quality feature integrate".split():
            self.assertEqual(branch_series(role + "/021-topic"), "021")
        self.assertEqual(branch_series("fix/021-dot-session"), "021")
        self.assertEqual(branch_series("dev/stable-022"), "022")
        for name in ("audit/021-evidence", "qa/021-successor-144", "pro/independent-stage-engine-20261126",
                     "fix/dot-lifecycle-1223", "dot/021-separate", "dev/stable-021x", "main"):
            self.assertIsNone(branch_series(name))

    def test_end_to_end(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        origin, work = Path(tmp.name) / "source", Path(tmp.name) / "runner"
        origin.mkdir()

        def git(*args, root=origin):
            return subprocess.check_output(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                                            *args], cwd=root, text=True).strip()

        git("init", "-q", "-b", "main")
        git("config", "uploadpack.allowFilter", "true")
        for folder in ("scripts", "Resources", "Sources", "Dependencies", ".github/workflows"):
            (origin / folder).mkdir(parents=True)
        for name in ("dev", "product_review.py", "fetch-review-peers.sh"):
            shutil.copy(Path(__file__).with_name(name), origin / "scripts")
        (origin / "scripts/test-native-appkit.sh").touch()
        (origin / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0.0.20"}))
        ledger = origin / "ISSUE_CENTER.md"
        ledger.write_text("## 1. 当前未关闭的 Stable 问题\n| P2 | NP-OLD |\n## 2. Beta R4\n")
        git("add", ".")
        git("commit", "-qm", "baseline")
        base = git("rev-parse", "HEAD")
        git("tag", "nearpane-v0.0.20")
        git("branch", "dev/021-included")
        git("checkout", "-qb", "design/021-buttons")
        ledger.write_text(ledger.read_text().replace("P2", "P0"))
        (origin / "scripts/dev").write_text("open('UNTRUSTED','w').close()")
        (origin / "Sources/Button.swift").write_text("return .terminateCancel\n")
        git("add", ".")
        git("commit", "-qm", "peer")
        for branch in ("quality/021-review", "reliability/021-save", "dev/020-previous", "audit/021-fixture",
                       "fix/dot-lifecycle-1223"):
            git("branch", branch)
        git("checkout", "-qb", "dev/stable-021", "main")
        (origin / "Dependencies/Change.patch").write_text(
            "--- a/file\n+++ b/file\n@@ -1 +1 @@\n-guard saveDraft() else { return }\n+removeItem(old)\n")
        (origin / ".github/workflows/product-review.yml").write_text("name: sample\n")
        git("add", ".")
        git("commit", "-qm", "first change")
        git("commit", "--allow-empty", "-qm", "final metadata")
        head = git("rev-parse", "HEAD")
        git("clone", "-q", "--depth=2", origin.as_uri(), str(work))
        git("checkout", "-q", "--detach", root=work)
        output = Path(tmp.name) / "outputs"

        def review(event, branch, start="", **refs):
            env = dict(os.environ, GITHUB_EVENT_NAME=event, GITHUB_REF_NAME=branch, REVIEW_BASE=start,
                       GITHUB_BASE_REF="", GITHUB_HEAD_REF="", MERGE_BASE_REF="", GITHUB_OUTPUT=str(output))
            env.update(refs)
            output.write_text("")
            return subprocess.check_output(["bash", "scripts/fetch-review-peers.sh", "--review"],
                                           cwd=work, env=env, text=True, stderr=subprocess.STDOUT)

        result = review("push", "fix/021-example", base)
        self.assertIn("Change.patch:5", result)
        self.assertNotIn("PEER ", result)
        self.assertNotIn("design/021", git("branch", "-r", root=work))
        self.assertIn("review_tools=true", output.read_text())
        review("push", "fix/021-example", git("rev-parse", "HEAD^"))
        self.assertNotIn("review_tools=true", output.read_text())
        for event, start in (("workflow_dispatch", ""), ("push", base), ("push", "0" * 40)):
            result = review(event, "dev/stable-021", start)
            for expected in (base, "PEER design/021-buttons", "PEER reliability/021-save", "PEER quality/021-review",
                             "PEER 独有或等级更高 NP-OLD", "Button.swift:1", "Change.patch:4", "Change.patch:5",
                             ".github/workflows/product-review.yml"):
                self.assertIn(expected, result)
            for skipped in ("PEER dev/021-included", "dev/020-previous", "audit/021", "dot-lifecycle"):
                self.assertNotIn(skipped, result)
            self.assertEqual(git("rev-parse", "HEAD", root=work), head)
            self.assertEqual(git("status", "--porcelain", root=work), "")

        # Compare the actual PR head to its fork even after main moved independently.
        git("checkout", "-q", "main")
        (origin / "Sources").mkdir(exist_ok=True)
        (origin / "Sources/MainOnly.swift").write_text("guard saveDraft() else { return }\n")
        git("add", ".")
        git("commit", "-qm", "main advanced")
        result = review("pull_request", "123/merge", git("rev-parse", "HEAD"),
                        GITHUB_BASE_REF="main", GITHUB_HEAD_REF="dev/stable-021")
        self.assertIn(base, result)
        self.assertNotIn("MainOnly.swift", result)
        self.assertIn("PEER design/021-buttons", result)
        result = review("merge_group", "queue", base, MERGE_BASE_REF="refs/heads/dev/stable-021")
        self.assertIn("PEER design/021-buttons", result)
        target = subprocess.check_output(["python3", "-B", "scripts/dev", "review", "--all", "--target",
                                          "origin/design/021-buttons"], cwd=work, text=True)
        self.assertIn("PEER 独有或等级更高 NP-OLD", target)
        self.assertNotIn("quality/021-review", target)
        git("merge", "-q", "--no-edit", "dev/stable-021")
        self.assertIn(base, review("workflow_dispatch", "dev/stable-021"))


if __name__ == "__main__":
    unittest.main()
