"""Exercise the CLI in a disposable repo. No Swift, GUI, network or user app."""
from pathlib import Path
import fcntl
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch


SUITES = """DotWebPanelTests BoardDragGestureTests CompactRailPlacementTests WorkspacePanelTests
DomainButtonBoardTests FullscreenRailAnchoringTests PanelResizeGripTests
PreferenceInteractionTests LibraryToolbarContinuityTests
DesktopRosterPresentationTests PreferenceAccessibilityTests PaneAppearanceTests SidebarVisualV2RenderTests
WorkbenchVisualPolicyTests SettingsPlacementPersistenceTests SettingsPreferencePersistenceTests
TrayCaptureSessionTests WindowCaptureBackendTests CaptureConsentTests TrayThumbnailTests
SettingsExperienceTests TaskPresentationContinuityTests PanelGlassSettingsTests SurfaceGlassTests RefinedPlacementTests
MainWindowNavigationTests LocalScreenshotDraftTests ScreenshotArchiveBrowsingTests ScreenshotArchiveScrollTests
FilteredScreenshotCaptureTests TrayLayoutTests TrayWarehouseTests ChineseLyricCoverageTests
HostLyricsPresentationTests FullscreenLyricMountTests""".split()
CASES = {
    "TrayWarehouseTests": ["feedbackCannotCropTheFirstPairOrMoveTheHeldImage"],
    "WorkspacePanelTests": ["minimizedColumnUsesFullSizeButtonsOnEveryEdge",
                            "minimizedExpansionKeepsNaturalLengthAndConfiguredAnchorsOnEveryEdge",
                            "upperMiddleAndLowerColumnButtonsDirectlyChooseTheirDomainsOnEveryEdge"],
    "CompactRailPlacementTests": ["minimizedSelectorFitsDotAtTopAndBottomWithoutChangingTheSavedStrip",
                                  "dotByItselfHasANonemptySurfaceOnEachEdge"],
    "BoardDragGestureTests": ["ordinaryClickInPaddingStillOperatesOneRealSwiftUIButton"],
    "PreferenceAccessibilityTests": ["actionsSurviveNestedScrollContentWithoutKeyboardFocus",
                                     "settingReceivesOneClickAcrossTheLabelAndSwitch"],
    "DesktopRosterPresentationTests": ["onlyRemovedScrollPositionsReturnToTheFirstCard"],
    "ScreenshotArchiveScrollTests": ["copyTextFromTheActualDetailKeepsOriginalAndRespectsCancellation"],
    "SidebarVisualV2RenderTests": ["moduleManagementLayout", "sidebarReadingPairKeepsTheSameScaleAndFrame"],
    "DomainButtonBoardTests": ["selectionOutweighsHoverAndKeepsPressedSymbolsLegible"],
    "SurfaceGlassTests": ["backgroundWashHasOnlyNeutralComponentsAtBothMaterialDensities"],
}
TOTAL = len(SUITES) + sum(map(len, CASES.values()))


class DevTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.scripts = self.root / "scripts"
        self.scripts.mkdir()
        shutil.copy(Path(__file__).with_name("dev"), self.scripts)
        shutil.copy(Path(__file__).with_name("product_review.py"), self.scripts)
        (self.scripts / "acceptance").mkdir()
        shutil.copy(Path(__file__).with_name("acceptance") / "native_process_diagnostics.py", self.scripts / "acceptance")
        (self.root / "ISSUE_CENTER.md").write_text(
            "## 1. 当前未关闭的 Stable 问题\n| P0 | **NP-QUIT** | open |\n## 2. Beta R4\n")
        (self.root / ".gitignore").write_text(".build/\nbuild/\n")
        self.runner = self.scripts / "test-native-appkit.sh"
        self.policy = self.scripts / "dot-chromium/policy.test.cjs"
        self.policy.parent.mkdir()
        self.policy.write_text("require('node:test')('fixture', () => {})")
        lines = []
        for name in SUITES:
            lines.append(f"◇ Suite {name} started.")
            lines.extend(f"✔ Test {case}() passed after 0.1 seconds." for case in [name, *CASES.get(name, [])])
            lines.append(f"✔ Suite {name} passed after 0.1 seconds.")
        lines.append(f"✔ Test run with {TOTAL} tests passed after 0.1 seconds.")
        self.runner.write_text("cat <<'END'\n" + "\n".join(lines) + "\nEND\n")
        (self.scripts / "build-app.sh").write_text(
            'd=build/debug/Nearpane.app/Contents/MacOS\nmkdir -p "$d"\ntouch "$d/NearpaneHost"\n')
        (self.scripts / "verify-packages.py").write_text("import sys\nassert sys.argv[1].endswith('Nearpane.app')\n")
        for command in (["init", "-q"], ["add", "."], ["-c", "user.name=Test", "-c",
                        "user.email=test@example.invalid", "commit", "-qm", "fixture"]):
            subprocess.run(["git", *command], cwd=self.root, check=True)

    def cli(self, *args, code=0):
        env = os.environ.copy()
        for key in ("NEARPANE_RUN_ID", "NEARPANE_FOUNDATION_ONLY"):
            env.pop(key, None)
        result = subprocess.run(["scripts/dev", *args], cwd=self.root, env=env,
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode, code, result.stdout)
        return result.stdout

    def receipt(self):
        latest = (self.root / ".build/dev/latest").read_text()
        return json.loads((self.root / latest / "report.json").read_text())

    def test_experience_uses_real_cli_without_creating_a_release_receipt(self):
        shutil.copy(Path(__file__).with_name("experience.py"), self.scripts)
        sample = self.root / "measurement.json"
        rows = [dict(kind="input", source="test trace", hz=60, candidate=[[18], [24]])]
        sample.write_text(json.dumps(rows))
        report = json.loads(self.cli("experience", str(sample)))
        self.assertEqual(report["scope"], "diagnostic only")
        self.assertEqual(report["results"][0]["candidate"]["glyph"]["median"], 21)
        self.assertIn("20 samples", self.cli("experience", "--full", str(sample), code=1))
        rows[0]["candidate"] = [[55]] * 20
        sample.write_text(json.dumps({"productCases": {"version_delta": {"experience": rows}}}))
        self.assertIn("glyph p95", self.cli("experience", str(sample), code=1))
        self.assertFalse((self.root / ".build/dev/latest").exists())

    def test_product_triage(self):
        (self.root / "Sources").mkdir()
        (self.root / "Sources/App.swift").write_text("return .terminateCancel")
        output = self.cli("verify", "panel")
        self.assertIn("P0 1 NP-QUIT", output)
        self.assertIn("退出与安装", output)
        self.assertIn("update_on_quit", self.cli("review", "--all", "--base", "HEAD"))
        self.assertIn("incomplete", self.cli("review", "--base", "missing-ref", code=1))

    def test_full_review_checks_same_version_peer_without_switching(self):
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()
        git("branch", "-m", "dev/stable-020")
        (self.root / "Resources").mkdir()
        (self.root / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0.0.19"}))
        (self.root / "Sources").mkdir()
        source = self.root / "Sources/Peer.swift"
        source.write_text("return .terminateCancel")
        git("add", "Sources/Peer.swift")
        peer = git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                   "commit-tree", git("write-tree"), "-p", "HEAD", "-m", "peer")
        git("update-ref", "refs/remotes/origin/dev/020-fixture", peer)
        git("restore", "--staged", "Sources/Peer.swift")
        source.unlink()
        before = git("status", "--porcelain")
        result = self.cli("review", "--all")
        self.assertIn("PEER dev/020-fixture", result)
        self.assertIn("Sources/Peer.swift:1", result)
        self.assertEqual(before, git("status", "--porcelain"))

    def test_doctor_uses_development_series_even_with_shared_or_changed_build(self):
        def git(*args):
            subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True)
        git("branch", "-m", "dev/stable-021")
        with tempfile.TemporaryDirectory() as tmp:
            for branch in ("design/021-rail", "reliability/021-core", "dev/020-previous", "audit/021-native"):
                path = Path(tmp) / branch.split("/")[0]
                git("worktree", "add", "-qb", branch, str(path))
                (path / "shared.swift").touch()
            def doctor(*args):
                return subprocess.run(["scripts/dev", "doctor", "--paths", "shared.swift", *args],
                                      cwd=self.root, capture_output=True, text=True).stdout
            out = doctor()
            self.assertIn("design/021-rail", out)
            self.assertIn("reliability/021-core", out)
            self.assertEqual(out.count("OVERLAP 1 shared.swift"), 2)
            self.assertIn("CROSS-CHECK dev/020-previous", out)
            self.assertIn("CROSS-CHECK audit/021-native", out)
            self.assertIn("dev/020-previous", doctor("--series", "020"))
            self.assertIn("numeric", self.cli("doctor", "--series", "garbage", code=2))

    def test_editorial_history_is_advisory_and_does_not_cover_a_build(self):
        def commit(path):
            subprocess.run(["git", "add", path], cwd=self.root, check=True)
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "edit"], cwd=self.root, check=True)
        self.cli("verify", "panel")
        initial = self.receipt()
        ledger = self.root / "ISSUE_CENTER.md"
        ledger.write_text(ledger.read_text() + "\nHistory note\n")
        commit(ledger)
        self.assertIn("STALE", self.cli("report", code=2))
        related = self.cli("report", "--suite", "panel", code=2)
        self.assertIn("RELATED", related)
        self.assertIn(initial["source"], related)
        self.assertNotIn("PASS", related)
        self.assertNotIn("RELATED", self.cli("report", "--suite", "all", code=2))
        self.assertNotIn("RELATED", self.cli("report", "--suite", "dot", code=2))
        with patch.dict(os.environ, NEARPANE_DEVELOPMENT_APP="other"):
            self.assertNotIn("RELATED", self.cli("report", "--suite", "panel", code=2))
        package = self.root / "docs/release/0.0.21/INSTALL.md"
        package.parent.mkdir(parents=True)
        package.write_text("packaged document")
        commit(package)
        self.assertNotIn("RELATED", self.cli("report", "--suite", "panel", code=2))
        self.assertEqual(initial, self.receipt())

    def test_peer_hints_are_read_only_and_a_later_failure_wins(self):
        with tempfile.TemporaryDirectory() as tmp:
            peer = Path(tmp) / "nonnative"
            subprocess.run(["git", "worktree", "add", "-q", "--detach", str(peer)], cwd=self.root, check=True)
            self.cli("-C", str(peer), "verify", "panel")
            out = self.cli("report", "--suite", "panel", code=2)
            self.assertIn("RELATED", out)
            self.assertIn("nonnative", out)
            self.assertFalse((self.root / ".build/dev/latest").exists())
            latest = peer / (peer / ".build/dev/latest").read_text() / "report.json"
            data = json.loads(latest.read_text())
            data.update(state="FAIL", exit=1)
            latest.write_text(json.dumps(data))
            self.assertIn("CHECK newer unresolved", self.cli("report", "--suite", "panel", code=2))

    def test_peer_history_does_not_shadow_a_local_verdict(self):
        with tempfile.TemporaryDirectory() as tmp:
            peer = Path(tmp) / "peer"
            subprocess.run(["git", "worktree", "add", "-q", "--detach", str(peer)], cwd=self.root, check=True)
            self.cli("verify", "panel")
            self.cli("-C", str(peer), "verify", "panel")
            self.assertIn("REUSE?", self.cli("report", "--suite", "panel"))
            other = peer / (peer / ".build/dev/latest").read_text() / "report.json"
            other.write_text("{")
            out = self.cli("report", "--suite", "panel")
            self.assertIn("Ignored unreadable peer report", out)
            self.assertIn("REUSE?", out)
            local = self.root / (self.root / ".build/dev/latest").read_text() / "report.json"
            local.write_text("{")
            self.assertIn("CHECK unreadable local", self.cli("report", "--suite", "panel", code=2))

    def test_targeted_coverage(self):
        for group, suite in (("visual", "PaneAppearanceTests"), ("panel", "CompactRailPlacementTests"),
                             ("visual", "PreferenceInteractionTests"), ("visual", "LibraryToolbarContinuityTests"),
                             ("visual", "SettingsPlacementPersistenceTests"), ("visual", "DesktopRosterPresentationTests"),
                             ("screenshot", "TrayWarehouseTests"), ("screenshot", "TrayCaptureSessionTests"),
                             ("screenshot", "WindowCaptureBackendTests")):
            with self.subTest(group=group):
                self.cli("verify", group)
                command = self.receipt()["steps"][0]["command"]
                self.assertIn(suite, command[command.index("--filter") + 1].split("|"))

    def test_missing_case_despite_other_passes_in_same_suite(self):
        original = self.runner.read_text()
        for suite, group in (("TrayWarehouseTests", "screenshot"), ("ScreenshotArchiveScrollTests", "screenshot"),
                             ("PreferenceAccessibilityTests", "visual"), ("DesktopRosterPresentationTests", "visual"),
                             ("SidebarVisualV2RenderTests", "visual"), ("DomainButtonBoardTests", "visual"),
                             ("SurfaceGlassTests", "visual")):
            for case in CASES[suite]:
                with self.subTest(suite=suite, case=case):
                    self.runner.write_text(original.replace(case + "()", "unrelated()"))
                    self.assertIn(f"{group}/{suite}/{case}", self.cli("verify", group, code=1))
        self.runner.write_text(original)
        case = CASES["WorkspacePanelTests"][0]
        self.cli("verify", "panel")
        self.assertIn("WorkspacePanelTests/" + case, self.receipt()["steps"][0]["command"][-1])
        original = self.runner.read_text()
        self.runner.write_text(original.replace(case + "()", "unrelated()"))
        for suites in [("panel",), ("panel", "visual"), ("all",)]:
            self.assertIn("panel/WorkspacePanelTests/" + case, self.cli("verify", *suites, code=1))
        self.runner.write_text(original.replace(f"✔ Test {case}() passed after 0.1 seconds.",
                                                f"➜ Test {case}() skipped."))
        self.assertIn("1 skipped", self.cli("verify", "panel", code=1))
        self.assertIn("PARTIAL", self.cli("verify", "visual", code=2))

    def test_doctor_follows_version_and_commit_ancestry(self):
        info = self.root / "Resources/Info.plist"
        info.parent.mkdir()
        info.write_bytes(plistlib.dumps(dict(CFBundleShortVersionString="0.1.5", CFBundleVersion="200")))
        def git(*args, cwd=self.root):
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid", *args],
                           cwd=cwd, check=True, capture_output=True)
        git("add", "Resources")
        git("commit", "-qm", "manifest")
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "parallel work"
            git("worktree", "add", "-qb", "future-feature", str(path))
            git("commit", "--allow-empty", "-qm", "parallel", cwd=path)
            (path / "untracked").touch()
            def status(*args):
                return subprocess.run(["scripts/dev", "doctor", *args], cwd=self.root, text=True,
                                      stdout=subprocess.PIPE).stdout
            self.assertRegex(status(), r"future-feature .*PENDING .*DIRTY")
            git("merge", "--ff-only", "future-feature")
            self.assertRegex(status(), r"future-feature .*INCLUDED .*DIRTY")
            (path / "work in progress").touch()
            git("add", "work in progress", cwd=path)
            git("commit", "-qm", "in progress", cwd=path)
            for tree in (self.root, path):
                (tree / "same.md").write_text("identical")
                git("add", "same.md", cwd=tree)
                git("commit", "-qm", "shared change", cwd=tree)
            (path / "scripts/dev").write_text("# older tool")
            (self.root / "untracked").touch()
            out = status("--paths", "work in progress")
            self.assertIn("OVERLAP 2 untracked | work in progress", out)
            self.assertIn("TOUCH 1 scripts/dev", out)
            self.assertNotIn("same.md", out)
            self.assertIn("TOOLS DIFFER", out)
            self.assertEqual((path / "scripts/dev").read_text(), "# older tool")

    def test_ci_hints_separate_branch_and_candidate_without_dispatching(self):
        head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=self.root, text=True).strip()
        def run(branch="dev/a", title="Stable native regression", state="queued"):
            return dict(headSha=head, headBranch=branch, displayTitle=title, status=state,
                        conclusion="success" if state == "completed" else "", url="link")
        rows = [run(), run("dev/b"), run(title="Candidate 5 / pinyin"), run(state="completed"),
                run(state="completed"), run(state="completed"), run(state="in_progress"),
                dict(run(), headSha="a" * 40), dict(run(state="completed"), headSha="b" * 40)]
        gh = self.root / "gh"
        gh.write_text("#!/bin/sh\n" + 'echo "$@" >> .calls\n' + "echo '" + json.dumps(rows) + "'\n")
        gh.chmod(0o755)
        with patch.dict(os.environ, PATH=str(self.root) + os.pathsep + os.environ["PATH"]):
            def doctor(*args):
                return subprocess.run(["scripts/dev", "doctor", *args], cwd=self.root,
                                      text=True, stdout=subprocess.PIPE).stdout
            doctor()
            self.assertFalse((self.root / ".calls").exists())
            out = doctor("--ci")
        calls = (self.root / ".calls").read_text().splitlines()
        self.assertEqual(len(calls), 1)
        self.assertIn("headSha", calls[0])
        self.assertIn(head[:10], out)
        self.assertIn("a" * 10, out)
        self.assertNotIn("b" * 10, out)
        self.assertEqual(out.count("ACTIVE "), 4)
        self.assertEqual(out.count("DUPLICATE?"), 1)
        self.assertIn("DUPLICATE? dev/a Stable native regression in_progress", out)

    def test_reuse_hint_only_for_clean_current_verified_scope(self):
        self.cli("verify", "panel", "visual", "panel")
        self.assertIn("REUSE? verify panel visual ", self.cli("report"))
        first = self.receipt()["folder"]
        self.cli("verify", "panel", "visual")
        self.assertNotEqual(self.receipt()["folder"], first)
        with patch.dict(os.environ, NEARPANE_DEVELOPMENT_APP="other"):
            self.assertNotIn("REUSE?", self.cli("report", code=2))
        pattern = "|".join(SUITES)
        output = self.cli("test", "--filter", pattern)
        self.assertIn("full args in report.json", output)
        self.assertNotIn(pattern, output)
        self.assertEqual(self.receipt()["args"][-1], pattern)
        self.assertNotIn("REUSE?", self.cli("report"))
        (self.root / "changed").touch()
        self.cli("verify", "panel")
        self.assertNotIn("REUSE?", self.cli("report"))

    def test_scoped_history_never_changes_latest_or_expands_a_custom_filter(self):
        pattern = "WorkspacePanelTests|BoardDragGestureTests"
        self.cli("test", "--filter", pattern)
        self.cli("verify", "visual", "music")
        self.cli("test", "--filter", "Custom")
        latest = self.receipt()
        self.assertIn("REUSE? exact filter only", self.cli("report", "--filter", pattern))
        self.assertIn("REUSE? verify visual music", self.cli("report", "--suite", "music"))
        self.assertIn("No matching", self.cli("report", "--filter", "WorkspacePanelTests", code=2))
        self.assertIn("No matching", self.cli("report", "--suite", "visual", "panel", code=2))
        self.assertEqual(self.receipt(), latest)
        with patch.dict(os.environ, NEARPANE_DEVELOPMENT_APP="changed"):
            self.assertIn("STALE", self.cli("report", "--filter", pattern, code=2))
        (self.root / "modified").touch()
        self.assertNotIn("REUSE?", self.cli("report", "--suite", "music", code=2))

    def test_history_cannot_resurrect_a_failed_or_partial_run(self):
        for state, code in (("FAIL", 1), ("PARTIAL", 2), ("INCOMPLETE", 2)):
            self.cli("verify", "panel")
            self.cli("verify", "panel")
            receipt = self.receipt()
            receipt.update(state=state, exit=code)
            (self.root / receipt["folder"] / "report.json").write_text(json.dumps(receipt))
            self.cli("test", "--filter", "Other")
            out = self.cli("report", "--suite", "panel", code=code)
            self.assertIn(state, out)
            self.assertNotIn("REUSE?", out)

    def test_batch_is_union_and_runs_swift_once(self):
        patterns = set()
        for group in ("panel", "visual", "screenshot"):
            self.cli("verify", group)
            patterns.update(self.receipt()["steps"][0]["command"][-1].split("|"))
        self.cli("verify", "panel", "visual", "screenshot", "panel", "--wait")
        steps = self.receipt()["steps"]
        self.assertEqual([s["step"] for s in steps], ["test"])
        self.assertCountEqual(steps[0]["command"][-1].split("|"), patterns)

    def test_all_dominates_and_packaging_releases_only_shared_lock(self):
        (self.scripts / "verify-packages.py").write_text(
            "import fcntl\n"
            "with open('.git/nearpane-appkit.lock') as gui, open('.build/dev/run.lock') as local:\n"
            "    fcntl.flock(gui, fcntl.LOCK_EX | fcntl.LOCK_NB)\n"
            "    try: fcntl.flock(local, fcntl.LOCK_EX | fcntl.LOCK_NB)\n"
            "    except BlockingIOError: pass\n"
            "    else: raise AssertionError('lost worktree lock')\n")
        self.cli("verify", "visual", "all", "panel")
        steps = self.receipt()["steps"]
        self.assertEqual([s["step"] for s in steps], ["chromium-policy", "test", "build", "package"])
        self.assertNotIn("--filter", steps[1]["command"])

    def test_full_and_scoped(self):
        self.cli("verify", "all")
        steps = self.receipt()["steps"]
        self.assertEqual([s["step"] for s in steps], ["chromium-policy", "test", "build", "package"])
        self.assertNotIn("--filter", steps[1]["command"])
        report = self.cli("report")
        self.assertIn("PASS", report)
        self.assertIn("REUSE? verify all ", report)
        self.cli("verify", "dot")
        self.assertIn("REUSE? verify all ", self.cli("report", "--suite", "panel"))
        (self.root / "build/debug/Nearpane.app/info").touch()
        self.assertIn("STALE", self.cli("report", "--suite", "panel", code=2))
        self.assertEqual(self.receipt()["steps"][1]["command"][-2:], ["--filter", "DotWebPanelTests|Dot.*Tests"])
        self.assertEqual(len(self.receipt()["steps"]), 2)

    def test_gallery_pairs_only_hosted_desktop_pixels_with_their_native_panel(self):
        import base64
        import hashlib
        from acceptance.native_process_diagnostics import verify_native_captures as verify
        raw = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
        bounds = dict(width=1, height=1, scale=1)
        meta = dict(sha256=hashlib.sha256(raw).hexdigest(), pixelsWide=1, pixelsHigh=1)
        panel = dict(meta, file="one-sidebar.png", scene="one", captureBoundary=dict(passed=True),
                     method="WindowServer screencapture", captureWidth=1, captureHeight=1, captureScale=1)
        desktop = dict(meta, file="one-desktop.png")
        pair = dict(panel, desktop=desktop)
        (self.root / panel["file"]).write_bytes(raw)
        self.assertEqual(verify(self.root, [panel], gallery=True), (1, []))
        with self.assertRaises(ValueError):
            verify(self.root, [pair], gallery=True, hosted_display=bounds)
        (self.root / desktop["file"]).write_bytes(raw)
        for row in (panel, pair):
            with self.assertRaises(ValueError):
                verify(self.root, [row], gallery=True)
        self.assertEqual(verify(self.root, [pair], gallery=True, hosted_display=bounds), (1, []))
        for row in (panel, dict(pair, scene="other"), dict(pair, desktop=dict(desktop, sha256="altered")),
                    dict(pair, desktop=dict(desktop, file="../one-desktop.png"))):
            with self.assertRaises(ValueError):
                verify(self.root, [row], gallery=True, hosted_display=bounds)
        with self.assertRaises(ValueError):
            verify(self.root, [pair], gallery=True, hosted_display=dict(bounds, width=2))
        (self.root / "extra-desktop.png").write_bytes(raw)
        with self.assertRaises(ValueError):
            verify(self.root, [pair], gallery=True, hosted_display=bounds)

    def test_native_window_pixels_match_receipt_and_content_at_one_scale(self):
        from acceptance.native_process_diagnostics import verify_capture_size as verify
        import struct
        import zlib

        def png(width, height):
            def chunk(tag, data):
                return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
            header = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
            scanlines = zlib.compress(bytes((width + 1) * height))
            return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", scanlines) + chunk(b"IEND", b"")

        def window(width, height):
            return dict(file="window.png", pixelsWide=width, pixelsHigh=height, captureWidth=920, captureHeight=660,
                        captureScale=2 if width >= 1840 else 1)

        for size in ((920, 660), (922, 662), (1840, 1320), (1844, 1324)):
            with self.subTest(valid=size):
                verify(png(*size), window(*size))
        for size in ((198, 210), (946, 806), (460, 330), (1840, 660), (1840, 1325)):
            with self.subTest(invalid=size), self.assertRaisesRegex(ValueError, "Non-native"):
                verify(png(*size), window(*size))
        with self.assertRaisesRegex(ValueError, "differs from receipt"):
            verify(png(198, 210), window(1840, 1320))
        with self.assertRaisesRegex(ValueError, "Invalid PNG"):
            verify(png(920, 660)[:24], window(920, 660))
        with self.assertRaisesRegex(ValueError, "Non-native"):
            verify(png(198, 210), dict(file="panel.png", pixelsWide=198, pixelsHigh=210))
        with self.assertRaisesRegex(ValueError, "Non-native"):
            verify(png(920, 660), dict(window(920, 660), captureScale=2))
        verify(png(480, 288), dict(window(480, 288), captureWidth=240, captureHeight=144, captureScale=2))

    def test_native_resume_honors_failed_session_and_does_not_hide_independent_results(self):
        for name in ("unified-workbench", "stable-settings", "sidebar-desktop"):
            path = self.scripts / "acceptance" / name / "run.py"
            path.parent.mkdir(parents=True)
            path.write_text("""
import base64, hashlib, json, subprocess, uuid
from pathlib import Path
name = Path(__file__).parent.name
out = Path("build") / (name + "-evidence")
native = out / "native"
native.mkdir(parents=True, exist_ok=True)
state = "FAIL" if name == "stable-settings" and not (out / "retry").exists() else "PASS"
head = subprocess.check_output(["git","rev-parse","HEAD"], text=True).strip()
identity = str(uuid.uuid4())
candidate = Path("build/debug/Nearpane.app/Contents/MacOS/NearpaneHost")
runner = dict(status=state, sourceCommit=head, candidateSHA256=hashlib.sha256(candidate.read_bytes()).hexdigest())
data = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
def image(file):
    (native / file).write_bytes(data)
    return dict(file=file, sha256=hashlib.sha256(data).hexdigest(), method="WindowServer screencapture",
                windowServerVisible=True, pixelsWide=1, pixelsHigh=1, captureWidth=1, captureHeight=1, captureScale=1)
row = image("window.png")
report = dict(status=state, sourceCommit=head, fixtureSession=identity, screenshots=[row])
if name == "sidebar-desktop":
    file = "native-desktop-visual-receipt.json"
    runner.update(session=identity, study="desktop-gallery", sceneCount=1, fullDesktopCaptured=False)
    report.update(fixtureSession=identity, study="desktop-gallery", fullDesktopCaptured=False)
    viewport = image("viewport.png")
    viewport.pop("method")
    row.update(captureBoundary=dict(passed=True), writingBoard=dict(screenshot=image("board.png")),
               lyricsViewport=dict(screenshot=viewport), captureMenu=dict(screenshot=image("menu.png")),
               scrolledSidebar=image("scroll.png"))
else:
    file = "native-workbench-receipt.json" if name == "unified-workbench" else "native-settings-receipt.json"
    runner.update(fixtureSession=identity)
    report.update(checks=[dict(check="native-window", passed=True)])
    if name == "stable-settings":
        row["method"] = "Native NSView cacheDisplay of visible NSWindow (screen capture unavailable)"
(native / file).write_text(json.dumps(report))
(out / "runner-receipt.json").write_text(json.dumps(runner))
print(state)
""")
        for args in (["add", "."], ["-c","user.name=Test","-c","user.email=test@example.invalid","commit","-qm","native"]):
            subprocess.run(["git", *args], cwd=self.root, check=True)
        with patch.dict(os.environ, {"GITHUB_ACTIONS": "", "NEARPANE_VISUAL_CANDIDATE_SOURCE": ""}):
            command = ["verify", "all", "--desktop"]
            self.cli(*command, code=1)
            self.assertEqual([s["exit"] for s in self.receipt()["steps"][-3:]], [0,1,0])
            (self.root / "build/stable-settings-evidence/retry").touch()
            self.cli(*command)
            steps = self.receipt()["steps"]
            self.assertEqual([s["step"] for s in steps if "reusedFrom" not in s], ["stable-settings"])
            self.assertIn("Window captures 0 view snapshots 1", self.cli("report"))
            def verify_repair(group):
                self.assertIn("STALE", self.cli("report", code=2))
                self.cli(*command)
                self.assertEqual([s["step"] for s in self.receipt()["steps"] if "reusedFrom" not in s], [group])

            settings = self.root / "build/stable-settings-evidence/native"
            page = settings / "native-settings-receipt.json"
            page.unlink()
            verify_repair("stable-settings")
            data = json.loads(page.read_bytes())
            data["checks"][0]["passed"] = False
            page.write_text(json.dumps(data))
            verify_repair("stable-settings")
            # Even a valid different native receipt must not inherit the old session's pass.
            page.write_text(page.read_text() + " ")
            verify_repair("stable-settings")
            (settings / "window.png").write_bytes(b"changed")
            verify_repair("stable-settings")
            (self.root / "build/unified-workbench-evidence/native/window.png").unlink()
            verify_repair("unified-workbench")
            gallery = self.root / "build/sidebar-desktop-evidence/native"
            for file in ("board.png", "viewport.png", "scroll.png", "menu.png"):
                (gallery / file).write_bytes(b"changed")
                self.assertIn("STALE", self.cli("report", code=2))
                (gallery / file).write_bytes((gallery / "window.png").read_bytes())
            (gallery / "board.png").unlink()
            verify_repair("sidebar-desktop")
            raw = gallery / "native-desktop-visual-receipt.json"
            for field, invalid in (("fullDesktopCaptured", True), ("fixtureSession", "other"),
                                   ("sourceCommit", "old"), ("screenshots", [])):
                raw.write_text(json.dumps({**json.loads(raw.read_bytes()), field: invalid}))
                verify_repair("sidebar-desktop")
            for file in ("scene-context.png", "scene-composited.png", "scene-desktop.png"):
                (gallery / file).touch()
                self.assertIn("STALE", self.cli("report", code=2))
                (gallery / file).unlink()

            (self.root / "build/unified-workbench-evidence/runner-receipt.json").write_text("{}")
            self.assertIn("STALE", self.cli("report", code=2))
            self.cli(*command)
            self.assertEqual([s["step"] for s in self.receipt()["steps"] if "reusedFrom" not in s],
                             ["unified-workbench"])
            (self.root / "build/debug/Nearpane.app/extra").touch()
            self.cli(*command)
            self.assertNotIn("reusedFrom", self.receipt()["steps"][-1])
            (self.root / "untested").touch()
            self.assertIn("clean local", self.cli(*command, code=1))

    def test_package_failure_and_replaced_binary(self):
        self.cli("build")
        (self.root / "build/debug/Nearpane.app/Contents/MacOS/NearpaneHost").write_text("different")
        self.assertIn("STALE", self.cli("report", code=2))
        (self.scripts / "verify-packages.py").write_text("raise SystemExit(4)")
        self.assertIn("FAIL", self.cli("build", code=4))

    def test_empty_and_truncated(self):
        for line in ["Test run with 0 tests passed", "Test run started", "Test run with 4 tests failed"]:
            self.runner.write_text(f"echo '{line}'\n")
            self.assertIn("No completed", self.cli("test", code=1))

    def test_swift_diagnostics_prioritize_actual_issues(self):
        self.runner.write_text("""echo '148 | NSAlert(error: error)'
echo '✔ Test failedWriteIsRetried() passed'
echo '✘ Test caret() recorded an issue at Editor.swift:67:9: Expectation failed'
echo '✘ Test caret() recorded an issue at Editor.swift:73:9: Expectation failed'
echo '✘ Test run with 2052 tests in 289 suites failed with 2 issues'
exit 1
""")
        summary = self.cli("test", code=1)
        self.assertIn("2052 tests", summary)
        self.assertIn("Editor.swift:67", summary)
        self.assertNotIn("Editor.swift:73", summary)
        self.assertNotIn("failedWrite", summary)
        self.assertNotIn("NSAlert", summary)

    def test_failure_stops_build(self):
        self.runner.write_text("for i in {1..200}; do echo 'error: example'; done\nexit 7\n")
        self.assertEqual(self.cli("verify", "all", code=7).count("error: example"), 1)
        self.assertFalse((self.root / "build").exists())
        self.cli("report", code=7)

    def test_dirty_and_changed(self):
        path = self.root / "new.swift"
        path.write_text("a")
        self.cli("test")
        path.write_text("b")
        self.assertIn("STALE", self.cli("report", code=2))
        self.runner.write_text(self.runner.read_text() + "echo c > new.swift\n")
        self.assertIn("SOURCE_CHANGED", self.cli("verify", "all", code=2))

    def test_target_and_chromium(self):
        self.cli("-C", str(self.root), "verify", "dot", "visual", "dot")
        steps = self.receipt()["steps"]
        self.assertEqual([s["step"] for s in steps], ["chromium-policy", "test"])
        self.assertEqual(steps[0]["tests"], 1)

    def test_skipped_and_unrelated_cannot_fill_a_group(self):
        self.runner.write_text(self.runner.read_text().replace("✔ Test PaneAppearanceTests() passed after 0.1 seconds.",
                                                               "➜ Test PaneAppearanceTests() skipped."))
        output = self.cli("verify", "panel", "visual", code=1)
        self.assertIn("visual/PaneAppearanceTests", output)
        self.assertIn("1 skipped", output)
        self.runner.write_text("echo '✔ Test unrelated() passed after 0.1 seconds.'\n"
                               "echo '✔ Test run with 1 test passed after 0.1 seconds.'\n")
        self.assertIn("panel/", self.cli("verify", "panel", "visual", code=1))

    def test_partial_keeps_package_and_counts_cases(self):
        self.runner.write_text(self.runner.read_text().replace(
            "✔ Test run with ", "➜ Test conditional() skipped.\n✔ Test run with ").replace(
            f"with {TOTAL} tests", f"with {TOTAL+1} tests"))
        self.assertIn("PARTIAL", self.cli("verify", "all", code=2))
        data = self.receipt()
        native = next(s for s in data["steps"] if s["step"] == "test")
        self.assertEqual((native["tests"], native["skipped"]), (TOTAL, ["conditional()"]))
        self.assertEqual(data["steps"][-1]["step"], "package")
        report = self.cli("report", code=2)
        self.assertIn("PARTIAL", report)
        self.assertNotIn("REUSE?", report)

    def test_deferred_appkit_keeps_background_checks_and_package_without_full_pass(self):
        shutil.copy(Path(__file__).with_name("acceptance") / "desktop_policy.py", self.scripts / "acceptance")
        self.runner.write_text('if [[ "$*" != *WindowGeometryCoreTests* ]]; then echo "NEARPANE_DISPLAY_DEFERRED: test"; exit 78; fi\n' + self.runner.read_text())
        self.assertIn("PARTIAL", self.cli("verify", "all", code=2))
        data = self.receipt()
        self.assertEqual(data["pending"], ["test"])
        self.assertEqual([step["step"] for step in data["steps"]],
                         ["chromium-policy", "test", "background-core", "build", "package"])
        self.assertTrue(data["steps"][1]["deferred"])
        self.assertEqual(data["steps"][2]["exit"], 0)
        self.assertNotIn("REUSE?", self.cli("report", code=2))

    def test_missing_policy_blocks_and_reports_unrun_steps(self):
        self.policy.unlink()
        self.assertIn("BLOCKED", self.cli("verify", "all", code=2))
        self.assertEqual(self.receipt()["pending"], ["test", "build", "package"])

    def test_policy_skip_does_not_pass(self):
        self.policy.write_text("const t=require('node:test');t('ok',()=>{});t.skip('later',()=>{})")
        output = self.cli("verify", "dot", code=1)
        self.assertIn("Incomplete Chromium", output)
        self.assertIn("1 passed, 0 failed, 1 skipped", output)
        self.assertIn("NOT RUN test", output)

    def test_multiple_summaries_cannot_hide_a_failed_run(self):
        self.runner.write_text("echo '✘ Test run with 1 test failed after 0.1 seconds.'\n" +
                               self.runner.read_text())
        self.assertIn("inconsistent counts", self.cli("verify", "panel", code=1))

    def test_changed_resources_and_configuration_invalidate_result(self):
        self.cli("build")
        with patch.dict(os.environ, {"NEARPANE_DEVELOPMENT_APP": "different"}):
            self.assertIn("STALE", self.cli("report", code=2))
        resources = self.root / "build/debug/Nearpane.app/Contents/Resources"
        resources.mkdir()
        (resources / "icon").write_bytes(b"v1")
        self.cli("build")
        (resources / "icon").write_bytes(b"v2")
        self.assertIn("STALE", self.cli("report", code=2))

    def test_count_and_completion_must_agree(self):
        self.runner.write_text("echo '✔ Test one() passed after 0.1 seconds.'\n"
                               "echo '✔ Test run with 2 tests passed after 0.1 seconds.'\n")
        self.assertIn("inconsistent counts", self.cli("test", code=1))

    def test_common_lock_does_not_block_build(self):
        with (self.root / ".git/nearpane-appkit.lock").open("w") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            self.assertIn("BUSY", self.cli("test", code=1))
            self.cli("build")


if __name__ == "__main__":
    unittest.main()
