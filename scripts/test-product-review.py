"""Offline tests. Do not contact the network or touch local user profiles."""
from pathlib import Path
import subprocess
import tempfile
import unittest
import hashlib
import json
from io import BytesIO
from unittest.mock import patch
import review_distribution as distribution
import product_review as review
import experience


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


class ExperienceTests(unittest.TestCase):
    def row(self, kind, data, **options):
        return dict(kind=kind, candidate=data, source="instrument fixture", hz=120, **options)

    def test_nearest_rank_and_isolated_delay_are_distinct(self):
        row = self.row("switch", [[50, 100, 200]] * 19 + [[101, 150, 201]])
        result, = experience.analyze([row])
        self.assertEqual(result["candidate"]["feedback"], {"median": 50, "p95": 50, "max": 101})
        self.assertEqual(result["status"], "REVIEW")
        with self.assertRaisesRegex(ValueError, "isolated"):
            experience.check([result])
        row.update(investigation="retained trace and compared second run")
        with self.assertRaisesRegex(ValueError, "isolated"):
            experience.check(experience.analyze([row]))
        row.update(baseline=[[50, 100, 200]] * 20,
                   retest=dict(source="second capture", candidate=[[50, 100, 200]] * 20))
        result, = experience.analyze([row])
        experience.check([result])
        self.assertIn("feedback isolated delay", result["alerts"])
        self.assertEqual(result["retest"]["candidate"]["feedback"]["max"], 50)
        row["candidate"][0] = [51, 101, 201]
        with self.assertRaisesRegex(ValueError, "feedback.*ready.*settled"):
            experience.check(experience.analyze([row]))

    def test_retest_preserves_comparison_and_checks_both_runs(self):
        row = self.row("input", [[32]] * 20, baseline=[[20]] * 20, investigation="background indexing")
        retry = dict(source="second trace", candidate=[[21]] * 20)
        self.assertEqual(experience.analyze([row])[0]["status"], "REVIEW")
        for bad in (None, dict(retry, hz=60), dict(retry, source="instrument fixture "),
                    dict(retry, baseline=[[32]] * 20), dict(retry, candidate=[[21]] * 19)):
            with self.subTest(retry=bad), self.assertRaises(ValueError):
                experience.analyze([{**row, "retest": bad}])
        for ms, expected in ((21, "MEASURED"), (32, "REVIEW"), (51, "FAIL")):
            result, = experience.analyze([{**row, "retest": dict(retry, candidate=[[ms]] * 20)}])
            self.assertEqual(result["status"], expected)
        self.assertEqual(experience.analyze([{**row, "retest": retry, "investigation": ""}])[0]["status"], "REVIEW")

    def test_do_not_promote_short_samples_or_accept_impossible_values(self):
        row = self.row("input", [[14]])
        self.assertNotIn("p95", experience.analyze([row])[0]["candidate"]["glyph"])
        with self.assertRaisesRegex(ValueError, "20 samples"):
            experience.analyze([row], full=True)
        for bad in (None, [], [[1, 2]], [[True]], [[0]], [[float("nan")]], [[float("inf")]], [[-1]]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                experience.analyze([self.row("input", bad)])
        for bad in ({"hz": 0}, {"source": " "}, {"kind": "unknown"}, {"baseline": []}):
            with self.assertRaises(ValueError):
                experience.analyze([{**row, **bad}])
        with self.assertRaisesRegex(ValueError, "ordered"):
            experience.analyze([self.row("load", [[71, 40]])])

    def test_hitches_use_active_time_and_keep_the_worst_pause(self):
        row = self.row("scroll", dict(activeMs=5000, hitchesMs=[8, 16]))
        result, = experience.analyze([row])
        self.assertAlmostEqual(result["candidate"]["msPerSecond"], 4.8)
        self.assertEqual(result["status"], "MEASURED")
        for active, hitches in ((5000, [9, 16]), (60000, [100])):
            with self.assertRaisesRegex(ValueError, "hitch"):
                experience.check(experience.analyze([row, self.row("drag", dict(activeMs=active, hitchesMs=hitches))]))
        short = dict(activeMs=3000, hitchesMs=[16.67])
        with self.assertRaisesRegex(ValueError, "5000"):
            experience.analyze([self.row("transition", short, baseline=short)], full=True)
        for invalid in (None, [True], [0], [float("inf")], [5001]):
            with self.assertRaises(ValueError):
                experience.analyze([self.row("drag", dict(activeMs=5000, hitchesMs=invalid))])

    def test_separate_refresh_rates_regressions_and_launch_tail(self):
        row = self.row("input", [[32]] * 20, baseline=[[20]] * 20)
        slow_launch = self.row("launch", [[810], [850], [120000]], baseline=[[800], [840], [820]])
        results = experience.analyze([{**row, "hz": 60}, row, slow_launch])
        self.assertEqual([r["status"] for r in results], ["MEASURED", "REVIEW", "REVIEW"])
        self.assertIn("launch outlier", results[-1]["alerts"])

    def test_resource_comparison_rejects_stale_or_incomparable_counters(self):
        prior = dict(status="MEASURED", exceeded=[], unavailable=[], elapsedSeconds=60, samples=13,
                     macOS="27", arch="arm64", onDiskVersion="0.0.22", onDiskBuild="145",
                     familyCPUPercent=0.2, familyPeakMiB=130, familyEndMiB=110)
        now = dict(prior, onDiskVersion="0.0.23", onDiskBuild="146", hostEstimatedMilliwatts=None)
        row = self.row("idle", now, baseline=prior)
        experience.check(experience.analyze([row]))
        for bad in (prior, dict(now, arch="other"), dict(now, elapsedSeconds=120),
                    dict(now, status="INCOMPLETE"), dict(now, exceeded=["familyPeakMiB"])):
            with self.assertRaises(ValueError):
                experience.analyze([{**row, "candidate": bad}])
        now.update(familyCPUPercent=1.2)
        with self.assertRaisesRegex(ValueError, "familyCPUPercent"):
            experience.check(experience.analyze([row]))


class ProductReviewTests(unittest.TestCase):
    def test_scopes(self):
        self.assertEqual(review.inventory(LEDGER), {
            "NP-MENU": "UNRATED", "NP-QUIT": "P0", "NP-OPT": "P1", "NP-A": "P1", "NP-B": "P1", "NP-POLISH": "P2"})

    def test_malformed_or_duplicate_is_never_silent(self):
        for bad in ("", LEDGER.replace("NP-A", "NP-QUIT"), LEDGER.replace("NP-OPT", "missing")):
            with self.assertRaises(ValueError):
                review.inventory(bad)

    def test_current_table_is_one_declaration_per_row(self):
        row = "| NP-021-GRANT | P0 | 已修待验 | check NP-OTHER | link |"
        table = ("## 1. 当前未关闭的 Stable 问题\n| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |\n"
                 + row + "\n## 2. Beta R4\n| NP-OTHER | P0 | 待核 | ... | url |")
        self.assertEqual(review.inventory(table), {"NP-021-GRANT": "P0"})
        self.assertEqual(review.inventory(table.replace(row, row.strip("|"))), {"NP-021-GRANT": "P0"})
        for bad in (row + "\n" + table, table.replace("P0", "P0/P2"), table.replace("已修待验", "已关闭"),
                    table.replace("已修待验", ""), table.replace("NP-021-GRANT", "NP-X、NP-Y"),
                    table.replace("NP-021-GRANT | P0", "N-021-GRANT | PO")):
            with self.assertRaises(ValueError):
                review.inventory(bad)

    def test_daily_work_keeps_low_priority_defects_and_design_separate_from_release(self):
        table = """## 1. 当前未关闭的 Stable 问题
| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
| NP-023-VOICE-PROFESSIONAL | P2 | 待修 | 关键事实错录 | sample |
| NP-REVIEW | P3 | 待核 | 设计分歧，预期不一致 | note |
| NP-020-INCIDENT | P1 | 待核 | 模拟启动事故 | log |
| NP-020-PREFLIGHT | P0 | 已修待验 | 升级预检 | log |
| NP-020-UPDATE-ROLLOUT | P1 | 回归 | 升级重试 | log |
| NP-LATER | P2 | 暂缓 | 转 0.0.23 跟进 | note |
## 2. Beta R4
| NP-BETA | P0 | 待修 | 不属于 Stable | sample |
"""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "ISSUE_CENTER.md").write_text(table)
            work = {}
            self.assertEqual(review.priorities(root, work=work), {
                "NP-020-PREFLIGHT": "P0", "NP-020-INCIDENT": "P1", "NP-020-UPDATE-ROLLOUT": "P1"})
        self.assertEqual(len(work), 6)
        for full in (False, True):
            with patch("builtins.print") as output:
                review.daily_review(work, full)
            lines = [" ".join(map(str, c.args)) for c in output.call_args_list]
            result = "\n".join(lines)
            for expected in ("确认缺陷 P2 NP-023-VOICE-PROFESSIONAL", "ISSUE_CENTER.md:3", "设计分歧 · 交付时说明",
                             "NP-REVIEW", "延期复核 P2 NP-LATER", "转 0.0.23 跟进"):
                self.assertIn(expected, result)
            self.assertNotIn("NP-BETA", result)
            group, = [line for line in lines if review.UPDATE in line]
            self.assertIn("P1/待核/NP-020-INCIDENT", group)
            self.assertIn("P0/已修待验/NP-020-PREFLIGHT", group)
            self.assertIn("REVIEW P0 未关闭 1 已修待验 1", result)
            self.assertEqual("P1/回归/NP-020-UPDATE-ROLLOUT" in group, full)

    def test_pr_target_beats_prefix_and_overlap_alone_is_not_a_release_assignment(self):
        self.assertEqual(review.branch_series("refactor/023-product-1227"), "023")
        rows = [["other/topic", "abc", "dev/stable-023"], ["fix/023-topic", "def", "dev/stable-024"]]
        with patch.dict("os.environ", REVIEW_PULL_TARGETS=json.dumps(rows)):
            refs = "refs/remotes/origin/other/topic abc\nrefs/remotes/origin/fix/023-topic def"
            targets = review.peer_targets()
            self.assertTrue(review.same_series("other/topic", "abc", "023", targets))
            self.assertFalse(review.same_series("other/topic", "stale", "023", targets))
            self.assertFalse(review.same_series("fix/023-topic", "def", "023", targets))
            def git(*args):
                return refs if args[0] == "for-each-ref" else "Sources/Shared.swift\0"
            with patch.object(review, "git", side_effect=git), patch.object(review, "triage") as triage, \
                    patch.object(review, "peer_issues"), patch("builtins.print") as output, \
                    patch("subprocess.run", return_value=subprocess.CompletedProcess([], 0, "fork")):
                review.review_peers("023", {}, {}, {"Sources/Shared.swift"})
            triage.assert_called_once_with("fork", "abc")
            output.assert_any_call("REVIEW 同版相交", "other/topic", "Sources/Shared.swift")
            output.assert_any_call("REVIEW 跨分支相交，版本待核", "fix/023-topic", "Sources/Shared.swift")

    def test_unassigned_release_work_surfaces_even_in_brief_daily_review(self):
        work = {"NP-NEW": ("P1", "已修待验", "待复测", 13),
                "NP-URGENT": ("P0", "暂缓", "待复查", 16),
                "NP-SMALL": ("P2", "回归", "待复查", 18)}
        for full in (False, True):
            with patch("builtins.print") as output:
                review.daily_review(work, full)
            warnings = [c.args for c in output.call_args_list if c.args[:2] == ("REVIEW", "缺少验收绑定")]
            self.assertEqual(warnings, [
                ("REVIEW", "缺少验收绑定", "P0", "NP-URGENT", "ISSUE_CENTER.md:16", "ISSUES_BY_CHECK"),
                ("REVIEW", "缺少验收绑定", "P1", "NP-NEW", "ISSUE_CENTER.md:13", "ISSUES_BY_CHECK")])

    def test_real_ledger_binds_each_release_obligation_exactly_once(self):
        issues = review.priorities(Path(__file__).resolve().parents[1])
        bindings = [key for group in review.ISSUES_BY_CHECK.values() for key in group.split()]
        self.assertEqual(len(set(bindings)), len(bindings))
        self.assertEqual(set(issues) - set(bindings), set())
        checks = review.template(issues)["expectedChecks"]
        self.assertEqual(set(checks), set(review.SCENARIO_CHECKS) | set(issues))
        for key in issues:
            self.assertEqual(checks[key], review.evidence_check(key))

    def test_shared_and_forged_checks(self):
        # The receipt below has the right identity and a verified path under
        # *both* checks. A generic path check cannot detect swapped labels.
        grant = "permission_deny_reauthorize_recover"
        paths = {grant: {"test.json"}, review.UPDATE: {"test.json"}}
        package = {"sourceRevision": "test", "app": {"version": "0.0.23", "executableSHA256": "fixture"}}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            def read(key, check):
                payload = dict(sourceRevision="test", executableSHA256="fixture",
                               checks=dict.fromkeys(paths, "PASS"),
                               productCases={key: dict(status="PASS", observed="test observation", check=check)})
                (root / "test.json").write_text(json.dumps(payload))
                return review.observations(root, paths, package, {"test.json": "digest"})
            self.assertEqual(read("NP-021-GRANT", grant)["NP-021-GRANT"], ("test.json", "PASS"))
            for key, wrong in (("NP-021-GRANT", review.UPDATE), ("NP-021-DOT", grant),
                               ("NP-UNBOUND", grant), ("permission_continuity", review.UPDATE)):
                with self.assertRaisesRegex(ValueError, key):
                    read(key, wrong)

    def test_shared_checks_without_cases_still_bind_both_candidate_fields(self):
        package = {"sourceRevision": "current", "app": {"version": "0.0.23", "executableSHA256": "binary"}}
        paths = {"a": {"shared.json"}, "b": {"shared.json"}}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = dict(sourceRevision="current", executableSHA256="binary", checks=dict.fromkeys(paths, "PASS"))
            def read(report):
                (root / "shared.json").write_text(json.dumps(report))
                return review.observations(root, paths, package, {"shared.json": "digest"})
            self.assertEqual(read(data), {})
            for field in ("sourceRevision", "executableSHA256"):
                for value in (None, "old"):
                    with self.assertRaisesRegex(ValueError, "Wrong review candidate"):
                        read({**data, field: value})

            # JSON parsers commonly discard the first result, silently hiding a failure.
            (root / "shared.json").write_text(json.dumps(data).replace('"a": "PASS"', '"a": "FAIL", "a": "PASS"'))
            with self.assertRaisesRegex(ValueError, "Duplicate evidence field a"):
                review.observations(root, paths, package, {"shared.json": "digest"})

    def test_raw_measurement_can_support_but_not_contradict_a_named_report(self):
        package = {"sourceRevision": "current", "app": {"version": "0.0.23", "executableSHA256": "binary"}}
        paths = {"a": {"report.json", "raw.json"}}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "report.json").write_text(json.dumps(dict(sourceRevision="current",
                executableSHA256="binary", checks={"a": "PASS"})))
            def read(data):
                (root / "raw.json").write_text(json.dumps(data))
                return review.observations(root, paths, package, {"report.json": "r", "raw.json": "s"})
            self.assertEqual(read({"status": "MEASURED"}), {})
            self.assertEqual(read({"status": "PASS", "checks": [{"check": "window", "passed": True}]}), {})
            for raw in ({"status": "RUNNING"}, {"status": "PARTIAL"}, {"status": "SKIPPED"},
                        {"status": "PASS", "checks": [{"check": "window", "passed": False}]}):
                with self.subTest(raw=raw), self.assertRaisesRegex(ValueError, "raw.json"):
                    read(raw)

    def test_unknown_check_cannot_default_to_any_verified_file(self):
        for key in ("NP-UNBOUND", "NP-021-GRANT"):
            issues = {key: "P0"}
            receipt = review.template(issues)
            receipt.update(counterexample="counterexample", expectedChecks={key: review.UPDATE})
            # Keep all permanent cases valid so an unrelated omission cannot mask this error.
            evidence = {check: {"valid.json"} for check in review.SCENARIO_CHECKS.values()}
            evidence[review.UPDATE].add("update.json")
            cases = {case: ("valid.json", "PASS") for case in review.SCENARIO_CHECKS}
            with self.assertRaisesRegex(ValueError, key):
                review.validate(receipt, issues, evidence, {**cases, key: ("update.json", "PASS")})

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

    def test_owner_disagreement_in_evidence_and_removed_from_a_branch(self):
        import os
        with tempfile.TemporaryDirectory() as tmp:
            here = Path.cwd()
            os.chdir(tmp)
            try:
                def git(*args):
                    return review.git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", *args)
                git("init", "-q")
                ledger = Path("ISSUE_CENTER.md")
                table = """## 1. 当前未关闭的 Stable 问题
| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
| NP-OWNER | P2 | 已修待验 | 保留 | 设计分歧，原意待核 |
## 2. Beta R4
| NP-BETA | P0 | 待核 | 设计分歧 | Beta |
"""
                ledger.write_text(table)
                git("add", ".")
                git("commit", "-qm", "baseline")
                def scan(*args):
                    with patch("builtins.print") as output:
                        review.scan(False, *args)
                    return "\n".join(" ".join(map(str, c.args)) for c in output.call_args_list)
                with self.subTest("evidence"):
                    self.assertIn("设计分歧 · 交付时说明 P2 NP-OWNER", scan("HEAD"))
                ledger.write_text(table.replace("设计分歧，原意待核", "note").replace("设计分歧", "normal"))
                for target in (None, "HEAD"):
                    if target:
                        git("commit", "-qam", "remove marker")
                        ledger.write_text(table)
                    with self.subTest(target=target):
                        result = scan("HEAD^" if target else "HEAD", target)
                        self.assertIn("移除设计分歧", result)
                        self.assertIn("NP-OWNER", result)
                        self.assertNotIn("NP-BETA", result)
                ledger.write_text(table.replace("保留 | 设计分歧，原意待核", "设计分歧 | note"))
                self.assertNotIn("移除设计分歧", scan("HEAD^"))
            finally:
                os.chdir(here)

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
                Path("design/proposals").mkdir(parents=True)
                authority = Path("design/INTERACTION-SPEC.md")
                authority.write_text("Keep first click focus.\n")
                Path("PRODUCT_DEFINITION.md").write_text("Sidebar\n")
                Path("design/proposals/README.md").write_text("Draft\n")
                protected = ["AGENTS.md", "DEVELOPMENT_CENTER.md", "Resources/Nearpane.icns",
                             "design/assets/brand-20261205/brand-reference-approved.png"]
                for name in protected:
                    Path(name).parent.mkdir(parents=True, exist_ok=True)
                    Path(name).write_bytes(b"owner" if name.endswith(".md") else b"old\0")
                app = Path("Sources/App.swift")
                test = Path("Tests/Exit.swift")
                app.write_text("guard saveDocument() else { return .terminateCancel }\n")
                test.write_text("@Test func exit() { #expect(saved) }\n")
                git("add",".")
                git("commit","-qm","baseline")
                app.write_text('// .terminateCancel\n/*\n .terminateCancel\n*/\nlet title = "terminateCancel"\n')
                test.unlink()
                for name in protected:
                    Path(name).write_bytes(b"new" if name.endswith(".md") else b"new\0")
                authority.write_text("Move focus.\n")
                Path("PRODUCT_DEFINITION.md").unlink()
                Path("design/proposals/README.md").write_text("Still a draft.\n")
                for new in (None,"HEAD"):
                    if new:
                        git("commit","-qam","change")
                    with patch("builtins.print"):
                        risks = review.triage("HEAD^" if new else "HEAD", new)
                    self.assertCountEqual(next(v for k, v in risks.items() if k.startswith("产品或设计定义")),
                                          ["PRODUCT_DEFINITION.md", "design/INTERACTION-SPEC.md", *protected])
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

    def test_maintenance_tag_cannot_relabel_the_first_build(self):
        original, revision = "nearpane-v0.0.24", "nearpane-v0.0.24-b151"
        def pair(tag, build):
            names = [f"Nearpane-0.0.24-{build}-arm64.{kind}" for kind in ("zip", "dmg")]
            return dict(tag_name=tag, draft=False, prerelease=False, assets=[
                dict(name=name, browser_download_url=distribution.BASE+tag+"/"+name,
                     state="uploaded", size=1, digest="sha256:"+"a"*64) for name in names])
        for tag, build in ((original, 149), (revision, 151)):
            self.assertEqual(len(distribution.assets(pair(tag, build))), 2)
        for tag, build in ((original, 151), (revision, 149), (revision, 152)):
            with self.assertRaises(ValueError):
                distribution.assets(pair(tag, build))

    def test_stale_website(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "release.json").write_bytes(b"v2")
            with patch.object(distribution, "urlopen", return_value=BytesIO(b"v1")):
                with self.assertRaisesRegex(ValueError, "Website differs"):
                    distribution.website(root)


if __name__ == "__main__":
    unittest.main()
