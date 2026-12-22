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
            "NP-QUIT": "P0", "NP-OPT": "P1", "NP-A": "P1", "NP-B": "P1", "NP-POLISH": "P2"})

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
            ledger.write_text(LEDGER)
            git("add", ".")
            git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "candidate")
            ledger.write_text(LEDGER.replace("P0 ·", "P1 ·").replace("NP-OPT", "NP-NEW"))
            issues = review.priorities(root, git("rev-parse", "HEAD"))
            self.assertEqual(issues, {"NP-QUIT":"P0", "NP-OPT":"P1", "NP-NEW":"P1", "NP-A":"P1", "NP-B":"P1"})

    def test_release_requires_every_scenario_even_after_issue_archived(self):
        receipt = review.template({})
        receipt["reviewer"] = "test reviewer"
        for row in receipt["rows"]:
            row.update(status="PASS", observation=row["scope"], evidence=["checked.log"])
        evidence = {k: {"checked.log"} for k in review.SCENARIO_CHECKS.values()}
        self.assertEqual(review.validate(receipt, {}, evidence), [])
        with self.assertRaisesRegex(ValueError, "application_automatic_update"):
            review.validate(receipt, {}, dict(evidence, application_automatic_update={"other.log"}))
        for row in receipt["rows"]:
            key = row["covers"].pop()
            with self.assertRaises(ValueError):
                review.validate(receipt, {}, evidence)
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
