"""Offline tests. Do not contact the network or touch local user profiles."""
from pathlib import Path
import subprocess
import tempfile
import unittest
import hashlib
from io import BytesIO
from unittest.mock import patch
import review_distribution as distribution
import product_review as review


LEDGER = """### P0 · NP-QUIT · 退出
| NP-OPT | P1 · 另见 NP-QUIT |
| NP-MENU | 设计复核 |
## 1. 当前未关闭的 Stable 问题
| P1/P2 | **NP-A、NP-B** | 证据 NP-QUIT |
| P2 | NP-POLISH | |
## 2. Beta R4
| P1 | NP-OTHER | |
## 3. 已验证
| P0 | NP-OLD | |
"""


class ProductReviewTests(unittest.TestCase):
    def test_scopes(self):
        self.assertEqual(review.inventory(LEDGER), {
            "NP-MENU": "UNRATED", "NP-QUIT": "P0", "NP-OPT": "P1", "NP-A": "P1", "NP-B": "P1", "NP-POLISH": "P2"})

    def test_malformed_or_duplicate_is_never_silent(self):
        for bad in ("", LEDGER.replace("NP-A", "NP-QUIT"), LEDGER.replace("NP-OPT", "missing")):
            with self.assertRaises(ValueError):
                review.inventory(bad)

    def test_frozen_and_new_risks_survive_deletion_and_downgrade(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
            git("init", "-q")
            ledger = root / "ISSUE_CENTER.md"
            ledger.write_text(LEDGER.replace("设计复核","P2 · 设计复核"))
            git("add", ".")
            git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "candidate")
            ledger.write_text(ledger.read_text().replace("P0 ·", "P1 ·").replace("NP-OPT", "NP-NEW"))
            issues = review.priorities(root, git("rev-parse", "HEAD"))
            self.assertEqual(issues, {"NP-QUIT":"P0", "NP-OPT":"P1", "NP-NEW":"P1", "NP-A":"P1", "NP-B":"P1"})

    def test_prose_is_not_a_declaration(self):
        result = review.inventory(LEDGER.replace("P1 · 另见", "P0退出失败，另见").replace("设计复核", "参考 P0 问题"))
        self.assertEqual(result["NP-OPT"], "P0")
        self.assertEqual(result["NP-MENU"], "UNRATED")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/"ISSUE_CENTER.md").write_text(LEDGER)
            with self.assertRaisesRegex(ValueError, "NP-MENU"):
                review.priorities(root)

    def test_shallow_review_includes_old_merged_and_unmerged_peers(self):
        import os
        script = Path(__file__).resolve().with_name("fetch-review-peers.sh")
        with tempfile.TemporaryDirectory() as tmp:
            origin, work = Path(tmp)/"origin", Path(tmp)/"review"
            origin.mkdir()
            def git(root, *args):
                return subprocess.check_output(["git", "-c", "user.name=Test", "-c",
                    "user.email=test@example.invalid", *args], cwd=root, text=True).strip()
            git(origin, "init", "-q", "-b", "dev/stable-020")
            git(origin, "config", "uploadpack.allowFilter", "true")
            git(origin, "commit", "--allow-empty", "-qm", "fork")
            fork = git(origin, "rev-parse", "HEAD")
            git(origin, "branch", "dev/020-included")
            git(origin, "branch", "dev/019-retired")
            git(origin, "checkout", "-qb", "dev/020-pending")
            git(origin, "commit", "--allow-empty", "-qm", "independent work")
            git(origin, "checkout", "-q", "dev/stable-020")
            for i in range(70):
                git(origin, "commit", "--allow-empty", "-qm", str(i))
            git(origin, "clone", "-q", "--depth=2", origin.as_uri(), str(work))
            head = git(work, "rev-parse", "HEAD")
            subprocess.run(["bash", str(script)], cwd=work, check=True,
                           env=dict(os.environ, GITHUB_REF_NAME="dev/stable-020",
                                    GITHUB_REF="refs/heads/dev/stable-020"))
            for peer in ("included", "pending"):
                self.assertEqual(git(work, "merge-base", "HEAD", "origin/dev/020-" + peer), fork)
            self.assertFalse(git(work, "for-each-ref", "refs/remotes/origin/dev/019-*"))
            self.assertEqual(git(work, "rev-parse", "HEAD"), head)

    def test_missing_guard_and_deleted_tests_across_branches(self):
        import os
        with tempfile.TemporaryDirectory() as tmp:
            here = Path.cwd()
            os.chdir(tmp)
            try:
                def git(*args):
                    return review.git("-c","user.name=Test","-c","user.email=test@example.invalid",*args)
                git("init","-q")
                Path("Tests").mkdir()
                Path("Sources").mkdir()
                app = Path("Sources/App.swift")
                test = Path("Tests/Exit.swift")
                app.write_text("guard saveDocument() else { return .terminateCancel }\n")
                test.write_text("@Test func exit() { #expect(saved) }\n")
                git("add",".")
                git("commit","-qm","baseline")
                app.write_text('// .terminateCancel\n/*\n .terminateCancel\n*/\nlet title = "terminateCancel"\n')
                test.unlink()
                for new in (None,"HEAD"):
                    if new:
                        git("commit","-qam","change")
                    with patch("builtins.print"):
                        risks = review.triage("HEAD^" if new else "HEAD", new)
                    self.assertIn("删除保护或保存逻辑（旧版行号）", risks)
                    self.assertIn("移除测试或断言", risks)
                    self.assertNotIn("退出与安装被无关任务否决", risks)
            finally:
                os.chdir(here)

    def test_design_is_permanent_and_never_deferred_even_with_an_active_p1(self):
        design = {"design_integration", "NP-022-MODULES", "NP-022-VOICE-DAYS", "NP-022-WRITE-TODAY",
                  "NP-022-ARCHIVE-SCROLL", "NP-022-RAIL", "NP-022-RAIL-PROOF", "NP-022-BOARD-DRAG",
                  "NP-022-SCREEN"}
        self.assertLessEqual(design, set(review.template({})["requiredCases"]))
        issues = {key: "P1" for key in design if key.startswith("NP-")}
        receipt = review.template(issues)
        for key in design:
            self.assertEqual(receipt["requiredCases"].count(key), 1)
        receipt["counterexample"] = "hover a thumbnail"
        for row in receipt["rows"]:
            row.update(status="PASS", observation=row["scope"], evidence=["checked.json"])
        evidence = {k: {"checked.json"} for k in review.SCENARIO_CHECKS.values()}
        cases = {k: ("checked.json", "PASS") for k in review.SCENARIO_CHECKS}
        self.assertEqual(review.validate(receipt, issues, evidence, cases), [])
        for key in issues:
            receipt["rows"].append(dict(covers=[key], status="DEFERRED", evidence=["checked.json"],
                observation="not measured", decidedBy="owner", rationale="fixture", decisionRef="fixture"))
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                review.validate(receipt, issues, evidence, {**cases, key: ("checked.json", "DEFERRED")})
            receipt["rows"].pop()

    def test_release_requires_every_scenario_even_after_issue_archived(self):
        receipt = review.template({})
        receipt["counterexample"] = "unplug storage"
        self.assertEqual(len(receipt["rows"]), 5)
        self.assertTrue({"dot_login", "dot_session", "upgrade_preservation",
                         "onboarding", "permission_continuity"} <= set(receipt["requiredCases"]))
        self.assertEqual(set(receipt["requiredCases"]), set(review.SCENARIO_CHECKS))
        self.assertEqual(set(" ".join(review.SCENARIOS.values()).split()), set(review.SCENARIO_CHECKS))
        for row in receipt["rows"]:
            row.update(status="PASS", observation=row["scope"], evidence=["checked.log"])
        evidence = {k: {"checked.log"} for k in review.SCENARIO_CHECKS.values()}
        cases = {k: ("checked.log", "PASS") for k in review.SCENARIO_CHECKS}
        self.assertEqual(review.validate(receipt, {}, evidence, cases), [])
        with self.assertRaisesRegex(ValueError, "application_automatic_update"):
            review.validate(receipt, {}, dict(evidence, application_automatic_update={"other.log"}), cases)
        for key in cases:
            with self.assertRaisesRegex(ValueError, key):
                review.validate(receipt, {}, evidence, {**cases, key: ("checked.log", "NOT_RUN")})
            with self.assertRaisesRegex(ValueError, key):
                review.validate(receipt, {}, evidence, {k: v for k, v in cases.items() if k != key})
        for row in receipt["rows"]:
            key = row["covers"].pop()
            with self.assertRaises(ValueError):
                review.validate(receipt, {}, evidence, cases)
            row["covers"].append(key)


class DistributionTests(unittest.TestCase):
    def test_missing_asset_wrong_build_and_modified_download(self):
        tag = "nearpane-v0.0.20"
        def asset(suffix):
            name = "Nearpane-0.0.20-" + suffix
            return dict(name=name, browser_download_url=distribution.BASE + tag + "/" + name,
                        state="uploaded", size=3, digest="sha256:" + hashlib.sha256(b"abc").hexdigest())
        dmg, app = asset("141-arm64.dmg"), asset("141-arm64.zip")
        release = dict(tag_name=tag, draft=False, prerelease=False, assets=[dmg, app])
        for bad in ([dmg], [dmg, dmg, app], [dmg, asset("140-arm64.zip")]):
            with self.assertRaises(ValueError):
                distribution.assets(dict(release, assets=bad))
        with patch("builtins.print"), patch.object(distribution, "urlopen", side_effect=[BytesIO(b"abc"), BytesIO(b"BAD")]):
            with self.assertRaisesRegex(ValueError, "bytes changed"):
                distribution.download(release)

    def test_stale_website(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "release.json").write_bytes(b"v2")
            with patch.object(distribution, "urlopen", return_value=BytesIO(b"v1")):
                with self.assertRaisesRegex(ValueError, "Website differs"):
                    distribution.website(root)


if __name__ == "__main__":
    unittest.main()
