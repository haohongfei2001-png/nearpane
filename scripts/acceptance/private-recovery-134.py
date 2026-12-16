#!/usr/bin/env python3
"""Exercise cancellation and read-only recovery for exact signed 133 to draft 134 on a disposable hosted Mac.

Reuse the observed 133 recovery UI, the existing runner-only HTTPS fixture and exact archive pins.
No product code, signing key, update policy, or production feed is changed.
"""
from pathlib import Path
from types import SimpleNamespace
import base64
import json
import os
import plistlib
import re
import runpy
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SOURCE = "155bafa29a4e2842da0077021394c45cd884503f"
TARGET_SHA = "feab0bca163e09b585fee0937e34da5b4cc5f28c7f5cc575db30fc7411346f36"
OLD_DMG = "Nearpane-0.0.13-133-arm64.dmg"
DMG_SHA = "6eabfb0b5d411a293e067aa47c3273b0b8f2b1ba724d9823d1bbfa25446ed689"
PUBLIC = "https://github.com/haohongfei2001-png/nearpane/releases/download/"
FEED = "https://nearpane.com/updates/nearpane/appcast.xml"
QA = HERE
# Reuse exact frozen archive verification, native UI and runner-only HTTPS fixture.
up = SimpleNamespace(**runpy.run_path(str(QA/"private-upgrade-smoke.py")))
require, until, digest = up.require, up.until, up.digest
BUNDLE = up.install.HOST


def label(node):
    return (node or {}).get("AXTitle") or (node or {}).get("AXDescription", "")


def read_only_message(rows):
    for node in rows:
        if node.get("id") != "np.update.status":
            continue
        for key in ("AXTitle", "AXDescription", "value"):
            message = str(node.get(key, ""))
            if re.search(r"read[\s\-‐‑]?only|disk image|disk-image|只读|磁盘映像|唯讀", message, re.I):
                return message
    return None


class Recovery(up.Upgrade):
    def save(self):
        self.write("recovery-smoke.json", self.receipt)

    def download(self, name, url, expected=None):
        path = self.work / name
        command = ["/usr/bin/curl", "--fail", "--silent", "--show-error", "--location",
                   "--proto", "=https", "--proto-redir", "=https", "--max-redirs", "5",
                   "--retry", "3", "--retry-all-errors", "--retry-delay", "2", "--retry-max-time", "170", "--max-time", "55",
                   "--max-filesize", str(1000000 if url == FEED else 120000000),
                   "--output", path, url]
        self.run("public_download", command, timeout=250, log=False)
        actual = digest(path)
        self.receipt.setdefault("publicDownloads", []).append(
            dict(name=name, url=url, sha256=actual, bytes=path.stat().st_size))
        self.save()
        require(expected is None or actual == expected, "Public release hash mismatch: " + name)
        return path

    def verify_baseline(self):
        original = self.verify_app(self.app, up.BASE_VERSION, up.BASE_BUILD, up.BASE_SOURCE)
        require(original["executableSHA256"] == up.BASE_EXE and
                original["publicKey"] == self.reference["publicKey"], "Incorrect installed baseline or channel")
        self.cdhash = original["cdHash"]
        self.catalog = self.read_json(self.app / "Contents/Resources/OfficialModules.json")
        self.receipt["executableSHA256"] = original["executableSHA256"]
        self.receipt["baseline"] = original
        self.receipt["checks"]["exactSignedNotarizedPredecessorAndReference"] = "PASS"
        self.save()
        return original

    def create_note(self, phase):
        self.write_note()
        self.receipt[phase] = until(self.notebook_files_if_saved, 12, "Typed edit was not present on disk")
        self.save()

    def note_check(self, phase):
        node = self.notebook()
        require(up.MARKER in node.get("value", ""), "Existing note missing in editor: " + phase)
        self.receipt[phase] = self.notebook_files()
        self.receipt["checks"][phase+"Readback"] = "PASS"
        self.save()

    def open_old(self, name, first):
        profile = self.launch(name, require_window=first)
        require(self.runtime_app == self.app, "Predecessor did not run from the exact installed path")
        if first:
            self.baseline_profile = profile
        else:
            require(profile == self.baseline_profile, "133 profile or module choices changed on reopen")
            self.note_check(name)

    def show_updates(self):
        if not self.node("main-nav-settings"):
            self.run("show_main", ["/usr/bin/open", self.app])
        self.settings()

    @staticmethod
    def update_buttons(rows):
        return [label(n) for n in rows if n.get("role") == "AXButton"
                and n.get("AXEnabled") and n.get("id") in
                ("np.update.primary", "np.update.secondary", "np.update.embedded")]

    def press_update(self, title):
        target = self.active_identity
        action = self.run("native_update", [self.canceller,target["pid"],target["bundlePath"],title],
                          required=False, timeout=12, log=False)
        details = json.loads(action.stdout or b"{}")
        self.receipt.setdefault("embeddedActions", []).append(details)
        self.save()
        require(action.returncode == 0 and details.get("dispatched") is True
                and details["pid"] == target["pid"] and len(details["events"]) == 1
                and details["events"][0]["label"] == title and details["events"][0]["axResult"] == 0,
                "No unique enabled update action: " + title)

    def cancel_then_reopen(self):
        # Early manual request on a fresh launch. If a noncancellable automatic
        # update is already prepared, refuse to label it a successful cancel.
        self.show_updates()
        target = self.active_identity
        action = self.run("native_cancel", [self.canceller,target["pid"],target["bundlePath"],self.args.scenario],
                          required=False, timeout=45, log=False)
        details = json.loads(action.stdout or b"{}")
        self.receipt["cancel"] = details
        self.save()
        require(action.returncode == 0 and details.get("dispatched") is True
                and details["pid"] == target["pid"] and details["events"][0]["id"] == "np.update.check"
                and [e["label"] for e in details["events"][1:]] == (
                    ["下载更新","取消下载"] if self.args.scenario == "cancel-download" else ["取消检查"])
                and all(e["axResult"] == 0 for e in details["events"]), "No confirmed cancellation action")

        def returned_to_idle():
            rows = self.tree()
            return (self.node("np.update.check",rows) and not self.update_buttons(rows) and
                    not any(self.node("np.update."+k,rows) for k in
                            ("install-now","continue","primary","secondary")) and rows)
        after = until(returned_to_idle, 25, "Updater did not return to the enabled check state")
        self.write("after-cancel.json", after)
        self.note_check("noteAfterCancel")
        self.terminate("quit-after-cancel")
        require(self.verify_baseline() == self.original, "Cancel replaced or changed the predecessor bundle")
        self.receipt["checks"]["cancelThenOrdinaryExitWithoutInstalling"] = "PASS"
        self.save()
        self.open_old("reopen-after-cancel", False)
        require(target != self.active_identity, "Reopened process generation did not change")

    def uninstalled_attempt(self):
        # Mount the exact official 133 image at our otherwise empty Applications
        # folder. The normal observer still verifies the same owned absolute path.
        dmg = self.download(OLD_DMG, PUBLIC+up.BASE_TAG+"/"+OLD_DMG, DMG_SHA)
        self.run("DMG-integrity", ["/usr/bin/hdiutil","verify",dmg],timeout=60)
        self.signature(dmg, BUNDLE+".installer")
        self.run("DMG-stapled", ["xcrun","stapler","validate",dmg])
        self.run("DMG-gatekeeper", ["/usr/sbin/spctl","--assess","--type","open",
                                   "--context","context:primary-signature","-vvv",dmg])
        mount = self.app.parent
        self.run("mount", ["/usr/bin/hdiutil","attach","-readonly","-nobrowse","-noautoopen",
                           "-mountpoint",mount,dmg],timeout=60)
        try:
            require(os.statvfs(mount).f_flag & os.ST_RDONLY, "Not an actual read-only volume")
            self.receipt["readOnlyIdentity"] = self.verify_baseline()
            self.open_old("mounted-launch", True)
            self.create_note("mountedNote")
            self.show_updates()
            clicked = False
            end = time.monotonic() + 55
            while time.monotonic() < end:
                rows = self.tree()
                failure = read_only_message(rows)
                if failure:
                    self.write("read-only-error.json", rows)
                    self.receipt["observedReadOnlyError"] = failure
                    self.receipt["checks"]["realReadOnlyVolumeError"] = "PASS"
                    self.save()
                    break
                if not clicked and self.node("np.update.check", rows):
                    self.press("np.update.check")
                    clicked = True
                time.sleep(.4)
            else:
                self.write("unconfirmed-read-only.json", self.tree())
                raise up.install.Blocked("The update UI did not report a read-only error")
            if "知道了" in self.update_buttons(self.tree()):
                self.press_update("知道了")
            self.terminate("read-only-normal-exit")
            self.receipt["mountedExitNote"] = self.notebook_files()
        finally:
            if not self.active_identity:
                self.run("detach", ["/usr/bin/hdiutil","detach",mount],timeout=60)
        mount.mkdir(exist_ok=True)
        require(not (os.statvfs(mount).f_flag & os.ST_RDONLY) and not self.app.exists(),
                "Expected empty writable install destination after detach")

    def stage_retry(self):
        self.show_updates()
        started = time.monotonic()
        checked = primary_sent = choice_sent = False
        self.receipt.update(manualCheckRequested=False, manualDownloadRequested=False, installOnQuitChoiceRequested=False)
        rows = self.tree()
        self.receipt["updaterPreferences"] = [n for n in rows if n.get("id") in
            ("np.update.daily","np.update.automatic-download")]
        self.save()
        # Keep the existing app's automatic path intact. A later manual
        # request, if needed, uses a real enabled control and is disclosed.
        while time.monotonic() - started < 210:
            state = self.ready()
            if state is True:
                self.receipt["checks"]["preparedUpdateVisible"] = "PASS"
                self.save()
                return
            rows = self.tree()
            buttons = self.update_buttons(rows)
            if choice_sent and not buttons:
                # A manual Sparkle offer closes after the user selects install
                # on quit. This distinct ready state has no Install Now button.
                # Still require normal exit and exact on-disk signed replacement.
                status = self.node("np.update.status", rows)
                if (status and status.get("value") == "更新已准备好，将在正常退出 Nearpane 后安装。"
                        and self.node("np.update.check", rows)):
                    self.receipt["manualPreparedStatus"] = status
                    self.receipt["checks"]["explicitOnQuitAcknowledged"] = "PASS"
                    self.save()
                    return
            if "退出时安装" in buttons and not choice_sent:
                self.press_update("退出时安装")
                choice_sent = True
                self.receipt["installOnQuitChoiceRequested"] = True
                self.save()
                continue
            action = next((name for name in buttons if name in ("下载更新","继续安装…","知道了")), None)
            if action in ("下载更新", "继续安装…") and not primary_sent:
                self.press_update(action)
                primary_sent = True
            elif action == "知道了" and "observedUpdateResult" not in self.receipt:
                result = [n for n in rows if n.get("id") == "np.update.status"]
                self.write("first-update-result.json", rows)
                self.receipt["observedUpdateResult"] = result
                self.save()
                self.press_update(action)
                self.press("np.update.check")
                self.receipt["explicitRetryAfterObservedResult"] = True
                checked, primary_sent = True, False
            elif not state and not checked and not primary_sent and time.monotonic()-started >= 30 and self.node("np.update.check",rows):
                self.press("np.update.check")
                checked = True
            self.receipt.update(manualCheckRequested=checked, manualDownloadRequested=primary_sent,
                                installOnQuitChoiceRequested=choice_sent)
            self.save()
            time.sleep(.65)
        self.write("unprepared-native-tree.json", self.tree())
        raise up.install.Blocked("Public update did not reach Sparkle install-on-quit readiness")

    def finish_upgrade(self, server):
        old = self.active_identity
        self.stage_retry()
        actual=[r for r in server.requests() if r["method"]=="GET" and r["complete"] and r["path"]==up.target_path(SOURCE) and r["sha256"]==TARGET_SHA]
        require(actual, "No complete exact signed target download observed on isolated HTTPS")
        self.receipt["checks"]["actualSparkleDownloadAndPreparedInstallation"]="PASS"
        self.save()
        self.receipt["noteBeforeQuit"] = self.notebook_files()
        immediate_started = None
        if self.args.scenario == "immediate":
            require(self.receipt["checks"].get("preparedUpdateVisible") == "PASS",
                    "No visible Install Now control for automatic relaunch test")
            immediate_started = time.time()
            self.install_immediately()
        else:
            self.terminate("ordinary-quit-for-update")
            self.receipt["checks"]["normalExitBeforeReplacement"] = "PASS"
            saved = self.notebook_files()
        self.save()

        def replaced():
            try:
                return plistlib.loads((self.app/"Contents/Info.plist").read_bytes()).get("CFBundleVersion") == up.TARGET_BUILD
            except (OSError,ValueError):
                return False

        until(replaced, 90, "Sparkle did not replace the installed predecessor")
        installed = self.verify_app(self.app,up.TARGET_VERSION,up.TARGET_BUILD,SOURCE)
        require(installed == self.reference, "Installed bundle differs from the exact signed target ZIP")
        self.receipt["installed"] = installed
        if immediate_started is None:
            require(self.notebook_files() == saved, "Notebook bytes changed after the observed normal exit")
            self.receipt["noteAfterExitAndReplacement"] = saved
            self.receipt["checks"]["samePathExactSignedReplacementAndNotebook"] = "PASS"
        else:
            self.receipt["checks"]["samePathExactSignedReplacement"] = "PASS"
        self.updated = True
        self.version, self.build = up.TARGET_VERSION, up.TARGET_BUILD
        up.install.VERSION, up.install.BUILD = self.version, self.build
        self.args.expected_source = SOURCE
        self.cdhash = installed["cdHash"]
        self.receipt["executableSHA256"] = installed["executableSHA256"]
        self.save()
        self.reopen_after_replacement(old, immediate_started)
        self.note_check("firstUpdatedOpen")
        self.terminate("updated-normal-exit")
        self.receipt["checks"]["updatedNormalExitAndWriterRelease"] = "PASS"
        self.receipt["status"] = "PASS_REAL_133_TO_134_RECOVERY"
        self.save()

    def execute(self):
        mode=self.args.scenario
        self.receipt.update(scope="Real signed 133 to exact notarized 134 isolated recovery; genuine update UI and owned read-only volume",
            scenario=mode,sourceRevision=SOURCE,recoveryDriverSHA256=digest(Path(__file__)),
            productionFeedChanged=False,networkFixture="runner-loopback HTTPS, deliberately paced archive transfer",
            automaticRelaunchClaimed=False)
        self.save()
        self.preflight()
        require(self.console_ready,"No usable fresh macOS session")
        feed,archive=self.prepare_assets()
        clang=["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","ApplicationServices","-framework","Carbon"]
        self.run("compile-control",clang+[HERE/"stable-maturity/native-control.m","-o",self.controller],timeout=90)
        self.canceller=self.work/"update-buttons"
        self.run("compile-buttons",clang+[HERE/"production-cancel-133.m","-o",self.canceller],timeout=90)
        held=self.work/"held-predecessor"/"Nearpane.app"
        held.parent.mkdir()
        require(self.app.is_dir() and not held.exists(),"Expected exact isolated predecessor")
        self.app.rename(held)
        with up.PrivateHTTPS(self,feed,archive) as server:
            self.uninstalled_attempt()
            require(not self.app.exists() and held.is_dir(),"Expected empty writable location after owned DMG detach")
            held.rename(self.app)
            self.original=self.verify_baseline()
            self.open_old("writable-install",False)
            if mode=="cancel-download":
                self.cancel_then_reopen()
            self.finish_upgrade(server)
            require(all(v=="PASS" for v in self.receipt["checks"].values()),"Incomplete recovery checks")

def main():
    import argparse
    up.hosted()
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenario",choices=("readonly","cancel-download"),required=True)
    parser.add_argument("--output",type=Path,required=True)
    args=parser.parse_args()
    args.expected_source=SOURCE
    args.install_mode="on-quit"
    args.release_id=485186923
    args.zip_asset_id=891592039
    args.zip_sha256=TARGET_SHA
    args.feed_asset_id=891592029
    args.feed_sha256="464415c7431a5e4957f7ba717519ee48e3a5a2c941f2bfb3dd3efe7d265efcc0"
    overlay=up.install.validate_qualification_driver(SOURCE,os.environ.get("GITHUB_SHA"))
    up.validate_target(args,overlay["candidateSource"])
    smoke=Recovery(args)
    smoke.receipt["qualificationDriverOverlay"]=overlay
    code=1
    try:
        smoke.execute()
        code=0
    except Exception as error:
        smoke.receipt.update(status="BLOCKED" if isinstance(error,up.install.Blocked) else "FAIL",reason=str(error)[:500])
        if smoke.active_identity:
            try:smoke.write("last-tree.json",smoke.tree())
            except Exception:pass
    finally:
        smoke.receipt.update(finishedAt=up.install.now(),activeOwnedProcessAtFinish=smoke.active_identity,forceTerminationUsed=False,decision="HOLD")
        smoke.save()
        print(json.dumps({k:smoke.receipt.get(k) for k in ("status","scenario","checks","reason")},ensure_ascii=False))
    raise SystemExit(code)

if __name__=="__main__":
    main()
