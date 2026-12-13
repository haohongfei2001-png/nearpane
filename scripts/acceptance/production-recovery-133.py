#!/usr/bin/env python3
"""Fresh GitHub-hosted Mac, two unmodified public releases, production HTTPS only.

Each job has an independent profile. The runner never changes OS networking,
permissions, certificate trust, the app's feed, Sparkle preferences, or releases.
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
SOURCE = "405fd899283e47745b845076f3f5529ff9565a0b"
TARGET_SHA = "6ef1d07ac8f8dcbb2eea01c78b57ca2f07ed328d151c51b801366abbadf1a346"
OLD_DMG = "Nearpane-0.0.12-132-arm64.dmg"
DMG_SHA = "1875bb12a9f29a76b0e69ba5f664cd54c311518fb159a50cb872b3ff5fe5adba"
PUBLIC = "https://github.com/haohongfei2001-png/nearpane/releases/download/"
FEED = "https://nearpane.com/updates/nearpane/appcast.xml"
QA = ROOT / "qualified-source/scripts/acceptance"
# Only reuse the identity checks, native UI driver, normal launch/exit observer,
# on-disk profile reader and update controls. No fixture transport is started.
up = SimpleNamespace(**runpy.run_path(str(QA/"private-upgrade-smoke.py")))
require, until, digest = up.require, up.until, up.digest
BUNDLE = up.install.HOST


def check_feed(raw, expected_length):
    require(0 < len(raw) < 1_000_000 and b"<!DOCTYPE" not in raw.upper()
            and b"<!ENTITY" not in raw.upper(), "Unexpected production feed")
    root = ET.fromstring(raw)
    item, = root.findall("./channel/item")
    enclosure, = root.iter("enclosure")
    require(root.tag == "rss" and enclosure is item.find("enclosure")
            and item.findtext(up.NS+"shortVersionString") == "0.0.13"
            and item.findtext(up.NS+"version") == "133"
            and item.findtext(up.NS+"minimumSystemVersion") == "26.0"
            and enclosure.get("url") == PUBLIC+"nearpane-v0.0.13/"+up.TARGET_NAME
            and enclosure.get("length") == str(expected_length)
            and len(base64.b64decode(enclosure.get(up.NS+"edSignature", ""), validate=True)) == 64,
            "The production feed does not advertise exactly the expected archive")
    return enclosure.get("url")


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


class Production(up.Upgrade):
    def save(self):
        self.write("production.json", self.receipt)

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

    def verify_archives(self):
        require((up.TARGET_VERSION,up.TARGET_BUILD,up.BASE_BUILD) == ("0.0.13","133","132"),
                "Mismatch in pinned release helpers")
        result = self.run("Gatekeeper-status", ["/usr/sbin/spctl","--status"], required=False)
        require(result.returncode == 0 and b"assessments enabled" in result.stdout + result.stderr,
                "Gatekeeper must already be enabled")
        self.receipt["checks"]["gatekeeperEnabled"] = "PASS"
        self.predecessor = self.download(up.BASE_NAME, PUBLIC+up.BASE_TAG+"/"+up.BASE_NAME, up.BASE_SHA)
        require(self.predecessor.stat().st_size == up.BASE_BYTES, "Unexpected 132 archive length")
        url = PUBLIC+"nearpane-v0.0.13/"+up.TARGET_NAME
        target = self.download(up.TARGET_NAME, url, TARGET_SHA)
        feed = self.download("production.xml", FEED)
        self.receipt["advertisedEnclosure"] = check_feed(feed.read_bytes(),target.stat().st_size)
        self.receipt["checks"]["publicFeedAdvertisesExactTarget"] = "PASS"
        expected = self.work / "expected-133" / "Nearpane.app"
        expected.parent.mkdir()
        self.run("unpack_reference", ["/usr/bin/ditto","-x","-k",target,expected.parent],timeout=60)
        self.reference = self.verify_app(expected, "0.0.13", "133", SOURCE)
        self.receipt["reference"] = self.reference
        self.app.parent.mkdir()
        self.save()

    def verify_public_download(self):
        site = "https://nearpane.com/"
        manifest = self.read_json(self.download("release.json", site+"release.json"))
        name = "Nearpane-0.0.13-133-arm64.dmg"
        url = PUBLIC+"nearpane-v0.0.13/"+name
        sha = "6eabfb0b5d411a293e067aa47c3273b0b8f2b1ba724d9823d1bbfa25446ed689"
        require((manifest.get("version"), manifest.get("build"), manifest.get("status"),
                 manifest.get("sourceCommit")) == ("0.0.13", 133, "GO", SOURCE)
                and manifest.get("download") == dict(url=url,bytes=29898926,sha256=sha),
                "Incorrect public download identity")
        dmg = self.download(name, url, sha)
        require(dmg.stat().st_size == 29898926, "Public DMG byte length mismatch")
        self.run("public-DMG-integrity", ["/usr/bin/hdiutil","verify",dmg], timeout=60)
        self.signature(dmg, BUNDLE+".installer")
        self.run("public-DMG-stapled", ["xcrun","stapler","validate",dmg])
        self.run("public-DMG-gatekeeper", ["/usr/sbin/spctl","--assess","--type","open",
                                          "--context","context:primary-signature","-vvv",dmg])
        self.receipt["checks"]["publicManifestAndSignedDMG"] = "PASS"
        self.save()
        text = self.download("privacy.html", site+"privacy.html?rev=e67b8dea").read_text(encoding="utf-8")
        require("适用于 Nearpane 0.0.13（133）" in text and "立即按默认方式开始截图" in text
                and "截图入口只打开工作板" not in text, "Outdated capture disclosure")
        self.receipt["checks"]["publishedPrivacyReadback"] = "PASS"
        self.save()

    def verify_baseline(self):
        original = self.verify_app(self.app, "0.0.12", "132", up.BASE_SOURCE)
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
            require(profile == self.baseline_profile, "132 profile or module choices changed on reopen")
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
        require(self.verify_baseline() == self.original, "Cancel replaced or changed the 132 bundle")
        self.receipt["checks"]["cancelThenOrdinaryExitWithoutInstalling"] = "PASS"
        self.save()
        self.open_old("reopen-after-cancel", False)
        require(target != self.active_identity, "Reopened process generation did not change")

    def uninstalled_attempt(self):
        # Mount the exact official 132 image at our otherwise empty Applications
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

    def stage_production(self):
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

    def finish_upgrade(self):
        old = self.active_identity
        self.stage_production()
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
                return plistlib.loads((self.app/"Contents/Info.plist").read_bytes()).get("CFBundleVersion") == "133"
            except (OSError,ValueError):
                return False

        until(replaced, 90, "Sparkle did not replace the installed predecessor")
        installed = self.verify_app(self.app,"0.0.13","133",SOURCE)
        require(installed == self.reference, "Installed bundle differs from the exact signed 133 public ZIP")
        self.receipt["installed"] = installed
        if immediate_started is None:
            require(self.notebook_files() == saved, "Notebook bytes changed after the observed normal exit")
            self.receipt["noteAfterExitAndReplacement"] = saved
            self.receipt["checks"]["samePathPublicSignedReplacementAndNotebook"] = "PASS"
        else:
            self.receipt["checks"]["samePathPublicSignedReplacement"] = "PASS"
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
        self.receipt["status"] = "PASS"
        self.save()

    def execute(self):
        mode = self.args.scenario
        self.receipt.update(scope="Public signed 132 to 133 on a clean hosted Mac, real production HTTPS, normal exit and manual reopen",
            scenario=mode, sourceRevision=SOURCE, recoveryDriverSHA256=digest(Path(__file__)),
            productionFeedChanged=False, automaticRelaunchClaimed=False)
        self.save()
        self.preflight()
        require(self.console_ready, "No usable fresh macOS session")
        self.verify_archives()
        if mode == "upgrade":
            self.verify_public_download()
        if mode == "immediate":
            self.receipt["scope"] = "Public signed 132 to 133 over production HTTPS, Install Now and observed Sparkle relaunch"
        clang = ["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","ApplicationServices",
                 "-framework","Carbon"]
        self.run("compile-control", clang+[QA/"stable-maturity/native-control.m","-o",self.controller],timeout=90)
        self.canceller = self.work / "update-buttons"
        self.run("compile-buttons", clang+[HERE/"production-cancel-133.m","-o",self.canceller], timeout=90)
        # A fresh writable install can complete automatic download before the
        # manual test even enters Settings. A normal second launch after the
        # read-only error offers a manual check without changing preferences.
        if mode in ("readonly", "cancel", "cancel-download"):
            self.uninstalled_attempt()
        require(not self.app.exists(), "Unexpected existing app")
        self.run("install-public-132", ["/usr/bin/ditto","-x","-k",self.predecessor,self.app.parent],timeout=60)
        self.original = self.verify_baseline()
        self.open_old("writable-install", mode in ("upgrade","immediate"))
        if mode in ("cancel","cancel-download"):
            self.cancel_then_reopen()
        elif mode in ("upgrade","immediate"):
            self.create_note("baselineNote")
        self.finish_upgrade()


def main():
    up.hosted()
    require(len(sys.argv) == 2 and sys.argv[1] in ("upgrade", "cancel", "readonly", "immediate", "cancel-download"),
            "Pick one supported scenario")
    require(subprocess_revision() == SOURCE, "Unexpected candidate checkout")
    args = SimpleNamespace(output=ROOT/"evidence", expected_source=SOURCE, install_mode="immediate" if sys.argv[1] == "immediate" else "on-quit",
                           scenario=sys.argv[1])
    smoke = Production(args)
    try:
        smoke.execute()
    except Exception as error:
        smoke.receipt.update(status="BLOCKED" if isinstance(error,up.install.Blocked) else "FAIL",
                            reason=str(error)[:500])
        if smoke.active_identity:
            try:
                smoke.write("last-tree.json", smoke.tree())
                smoke.run("last-desktop", ["/usr/sbin/screencapture","-x",smoke.output/"last.png"],required=False)
            except Exception:
                pass
        raise
    finally:
        smoke.receipt.update(finishedAt=up.install.now(),activeOwnedProcessAtFinish=smoke.active_identity)
        smoke.save()
        print(json.dumps({k:smoke.receipt.get(k) for k in ("status","scenario","checks","reason")},
                         ensure_ascii=False))


def subprocess_revision():
    return subprocess.check_output(["git","-C",QA,"rev-parse","HEAD"],text=True).strip()


if __name__ == "__main__":
    main()
