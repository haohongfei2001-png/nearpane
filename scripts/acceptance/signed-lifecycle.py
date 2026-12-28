"""Unmodified, pinned 147 on a fresh hosted Mac. No daily product, TCC or updater overrides."""
import argparse
import fcntl
import plistlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import traceback

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("upgrade", HERE / "private-upgrade-smoke.py")
u = importlib.util.module_from_spec(spec)
spec.loader.exec_module(u)
install, require, until = u.install, u.require, u.until
SOURCE = "f4367346a46922f7f3a110ff86d48797f13732e1"
EXE = "c622fd91a59608b53370b7394976c0f3690e0e011e6418c946c3034354e5d35f"
ZIP = "877ccd8581ffbe1488ff7a8aabb956add12956199b94370eb3538070196aa823"
u.MARKER = "NEARPANE_147_READBACK_28361"


class Lifecycle(u.Upgrade):
    def __init__(self):
        args = argparse.Namespace(expected_source=SOURCE, output=Path("build/observations"))
        install.Smoke.__init__(self, args)
        self.updated = False
        self.controller = self.work / "native-control"
        self.receipt.update(scope="signed 147 isolated observations only",
                            driverSHA256=install.digest(Path(__file__)))
        self.save()

    def save(self):
        self.write("signed-observations.json", self.receipt)

    def passed(self, name, **details):
        self.receipt["checks"][name] = "PASS"
        self.receipt.setdefault("measurements", {})[name] = details
        self.save()
        print(name, "PASS", flush=True)

    def unpack(self, app):
        require(not app.exists() and not app.is_symlink() and self.work in app.parents,
                "Only a fresh, task-owned application path")
        app.parent.mkdir(exist_ok=True, mode=0o700)
        self.run("extract_signed_zip", ["/usr/bin/ditto", "-x", "-k", self.archive, app.parent], timeout=90)
        proof = self.verify_app(app, self.version, self.build, SOURCE)
        require(proof["executableSHA256"] == EXE, "Unexpected executable")
        return proof

    def predecessors(self):
        self.legacy={}
        for build in ("140","141"):
            version,source,aid,size,sha,exe = u.BASELINES[build]
            published=self.api("/releases/tags/nearpane-v"+version)
            require(not published["draft"] and not published["prerelease"] and published["published_at"]
                    and published["target_commitish"]==source and published["tag_name"]=="nearpane-v"+version,
                    "Unexpected public predecessor")
            archive=self.asset(published,aid,"Nearpane-"+version+"-"+build+"-arm64.zip",sha,size)
            path=self.work/("proof-"+build)
            path.mkdir(mode=0o700)
            self.run("unpack_"+build,["/usr/bin/ditto","-x","-k",archive,path],timeout=80)
            app=path/"Nearpane.app"
            proof=self.verify_app(app,version,build,source)
            require(proof["executableSHA256"]==exe,"Unexpected public predecessor executable")
            self.legacy[build]=(app,proof)
            self.passed("verifiedPrior"+build,archiveSHA=sha,source=source)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "Requires unlocked fresh runner")
        result = self.run("Gatekeeper", ["/usr/sbin/spctl", "--status"])
        require(b"assessments enabled" in result.stdout + result.stderr, "Gatekeeper is not enabled")
        draft = self.api("/releases/500457390")
        require(draft["id"] == 500457390 and draft["draft"] is True and draft["prerelease"] is True
                and not draft["published_at"] and draft["target_commitish"] == SOURCE
                and draft["tag_name"] == "nearpane-engineering-0.0.23-147-f436734", "Wrong draft")
        self.archive = self.asset(draft, 956725632, "Nearpane-0.0.23-147-arm64.zip", ZIP, 189694149)
        if os.environ.get("OBSERVE_DOWNGRADE")=="yes":self.predecessors()
        os.environ.pop("GH_TOKEN", None)
        self.proof = self.unpack(self.app)
        self.cdhash = self.proof["cdHash"]
        self.catalog = self.read_json(self.app / "Contents/Resources/OfficialModules.json")
        self.receipt.update(executableSHA256=EXE, signedArchiveSHA256=ZIP, installedApp=str(self.app))
        self.run("controller", ["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework",
                   "ApplicationServices", "-framework", "Carbon", HERE/"stable-maturity/native-control.m",
                   "-o", self.controller], timeout=80)
        self.passed("exactDeveloperIDStapled147", **self.proof)

    def start(self):
        first = time.monotonic()
        self.baseline_profile = self.launch("initial", require_window=True)
        self.verify_installed_signatures(self.baseline_profile)
        self.root = Path(self.baseline_profile["root"])
        self.generation = self.root/"generations"/self.baseline_profile["active"]
        self.write_note()
        until(self.notebook_files_if_saved, 14, "No persistent note")
        self.passed("firstLaunchToPersistedAXEdit", wallSeconds=round(time.monotonic()-first, 3),
                    includesIdentityVerificationAndAutomation=True)
        self.terminate("first-exit")
        self.notes = self.notebook_files()
        self.passed("normalExit", notebook=self.notes)

    def check_note(self, name):
        require(u.MARKER in self.notebook().get("value", ""), "Synthetic note did not reopen")
        require(self.profile() == self.baseline_profile, "Unexpected profile, module or receipt change")
        self.terminate(name + "-quit")
        require(self.notebook_files() == self.notes, "A normal read modified a notebook file")
        self.passed(name, notebook=self.notes)

    def observe_pid(self, app):
        def pid():
            state = self.observe("pending")
            return next((p["pid"] for p in state["productProcesses"] if p["bundleID"] == install.HOST
                         and Path(p["bundlePath"]).resolve() == app), None)
        actual = until(pid, 15, "No process for exact copy")
        result = json.loads(self.run("bind", [self.session, "inspect", actual], log=False).stdout)
        target = result["target"]
        require(result["ok"] and target["liveCDHash"] == self.cdhash and target["pid"] == actual
                and target["bundleID"] == install.HOST and Path(target["bundlePath"]).resolve() == app,
                "Process identity differs from hosted copy")
        return target

    def modal(self, label, title, button):
        def find():
            code, rows = self.control("tree", includeMenus=False)
            if code == 0 and isinstance(rows, list):
                self.write(label+"-modal.json", rows)
                if title in self.visible_text(rows):
                    return rows
        rows = until(find, 16, "Expected startup message missing: "+label)
        buttons = [self.action_title(r) for r in rows if r["role"]=="AXButton" and r.get("AXEnabled",True)]
        require(buttons.count(button)==1, "Expected unique modal action")
        require(self.observe_pid(Path(self.active_identity["bundlePath"])) == self.active_identity,
                "Modal owner changed")
        self.receipt.setdefault("messages", {})[label] = dict(title=title, buttons=buttons)
        self.save()
        return buttons

    def click_modal(self, name):
        code, result = self.control("press", identifier=name)
        require(code == 0, "Modal action refused: "+str(result))

    def duplicate(self):
        other = self.work/"other"/"Nearpane.app"
        require(self.unpack(other) == self.proof, "Second copy changed")
        require(self.launch("before-collision", require_window=False) == self.baseline_profile,
                "First profile changed")
        original = self.active_identity
        self.run("launch_other", ["/usr/bin/open", "-n", other])
        with (other/"Contents/Info.plist").open("rb") as f:
            require(plistlib.load(f).get("LSMultipleInstancesProhibited") is True,"No single instance contract")
        for sample in range(12):
            observed=self.observe("collision-"+str(sample))
            require([r["pid"] for r in observed["productProcesses"] if r["bundleID"]==install.HOST]
                    ==[original["pid"]] and self.writer_held(),"Unexpected host or unlocked profile")
            time.sleep(.25)
        require(self.observe_pid(self.app) == original, "Original process changed")
        self.check_note("secondCopyRefusedAndOwnerStillUsable")

    def busy(self):
        # LaunchServices rejects duplicates before they can display the lease error.
        # Hold the existing synthetic writer lease separately with the host stopped.
        require(not self.writer_held() and not self.observe("busy-before")["productProcesses"], "Live writer")
        lock=self.root/"writer.lock"
        require(lock.resolve()==lock and lock.is_file() and lock.stat().st_nlink==1,"Unexpected writer lock")
        with lock.open("rb") as held:
            fcntl.flock(held,fcntl.LOCK_EX|fcntl.LOCK_NB)
            self.runtime_app=None
            self.normal_open("busy")
            self.active_identity=self.observe_pid(self.app)
            buttons=self.modal("busy","Nearpane 资料正在使用","重试")
            require("退出" in buttons and "另存文字副本…" not in buttons and
                    self.notebook_files()==self.notes and self.writer_held(),"Incorrect occupied profile handling")
        self.click_modal("重试")
        self.observe_launch("busy-retry",require_window=False,launch_started=time.time())
        self.check_note("busyRecoverySameProcess")

    def reinstall(self):
        require(not self.writer_held(), "Writer remains live")
        old = self.work/"previous"
        old.mkdir()
        self.app.rename(old/"Nearpane.app")
        require(self.unpack(self.app) == self.proof, "Reinstalled application differs")
        require(self.launch("reinstall", require_window=False) == self.baseline_profile, "Reinstall changed data")
        self.verify_installed_signatures(self.baseline_profile)
        self.check_note("reinstallPreservesGenerationNotebookModules")

    def fault(self, label):
        require(not self.writer_held() and not self.observe(label+"-before")["productProcesses"], "Live writer")
        marker = self.generation / "profile.version"
        require(marker.is_file() and marker.resolve() == marker and marker.stat().st_nlink == 1
                and marker.read_bytes() == b"Nearpane P5.3\n", "Unexpected active generation")
        original = marker.read_bytes()
        mode = marker.stat().st_mode & 0o777
        journal = self.root / ".launch-status-v1.json"
        if label == "corrupt":
            marker.write_bytes(b"Nearpane !\n")
        elif label == "denied":
            marker.chmod(0)
        elif label == "interrupted":
            state = self.read_json(journal)
            require(state["phase"]=="stopped" and state["build"]==147, "No prior clean shutdown")
            state.update(phase="host", consecutive=1)
            journal.write_text(json.dumps(state))
        else:
            raise ValueError("Unknown synthetic fault")
        self.runtime_app = None
        self.normal_open(label)
        self.active_identity = self.observe_pid(self.app)
        interrupted = label == "interrupted"
        title = "Nearpane 启动恢复" if interrupted else "暂时无法打开 Nearpane 资料"
        choice = "正常启动" if interrupted else "重试"
        buttons = self.modal(label, title, choice)
        require("另存文字副本…" in buttons and self.writer_held() == interrupted, "Invalid launch recovery state")
        require(self.notebook_files() == self.notes, "Notebook changed before explicit retry")
        if label == "corrupt":
            require(marker.read_bytes() == b"Nearpane !\n", "Damaged marker overwritten")
            marker.write_bytes(original)
        if label == "denied":
            require(marker.stat().st_mode & 0o777 == 0, "Permissions overwritten")
            marker.chmod(mode)
        self.click_modal(choice)
        self.observe_launch(label+"-retry", require_window=False, launch_started=time.time())
        self.check_note(label+"RecoverySameProcess")
    def preferences(self):
        require(self.launch("settings",require_window=False) == self.baseline_profile, "Changed profile")
        self.run("reopen", ["/usr/bin/open", self.app])
        until(lambda:self.node("main-nav-settings") or self.node("settings-nav-general"), 10, "No main window")
        if not self.node("settings-nav-general"):
            self.press("main-nav-settings")
        if not self.node("settings-login-item"):
            self.press("settings-nav-general")
        login = "settings-login-item"
        first = until(lambda:(s if (s:=self.node(login)) and s.get("AXEnabled") else None), 10, "Login switch unreadable")
        require(first.get("value") == 0, "Initial login status was not off")
        self.press(login)
        def stable():
            rows = self.tree()
            button = self.node(login,rows)
            if not button:return None
            issue = "未能更改登录启动" in self.visible_text(rows)
            approval = bool(self.node("settings-login-item-approval",rows))
            if button.get("value") or issue:
                return {"value":button.get("value"),"needsApproval":approval,"registrationFailed":issue}
        observed = until(stable,12,"No login status after request")
        self.receipt["loginItem"] = observed
        self.save()
        if observed["value"]:
            self.press(login)
            until(lambda:(self.node(login) or {}).get("value")==0,12,"Login preference failed to revert")
        self.passed("loginItemRoundTripOrVisibleRefusal", **observed)
        self.press("settings-nav-permissions")
        until(lambda:self.node("settings-permission-accessibility"),10,"No permissions section")
        rows = self.tree()
        self.write("permissions.json",[r for r in rows if r["id"].startswith("settings-permission")])
        self.press("settings-nav-general")
        until(lambda: self.node(login),10,"No return to general")
        self.terminate("settings-exit")
        self.passed("permissionsReadOnlyRoundTrip")

    def cold_check(self):
        """One upper bound on first usable controls, including LaunchServices and AX traversal."""
        self.prepare()
        opened = self.normal_open
        sample = {}
        def measured_open(label):
            started = time.monotonic()
            launch = opened(label)
            deadline = started + 45
            request = self.work / "cold-tree.json"
            while time.monotonic() < deadline:
                candidates = [p for p in self.observe("cold-poll")["productProcesses"]
                              if p["bundleID"] == install.HOST and Path(p["bundlePath"]).resolve() == self.app]
                require(len(candidates) <= 1, "Multiple launch targets")
                if candidates:
                    pid = candidates[0]["pid"]
                    request.write_text(json.dumps(dict(operation="tree",pid=pid,bundlePath=str(self.app))))
                    proc = subprocess.run([self.controller, request], capture_output=True, timeout=12)
                    rows = json.loads(proc.stdout) if proc.returncode == 0 else []
                    controls = [row["id"] for row in rows if row.get("id", "").startswith(
                        ("main-nav-", "settings-nav-")) and row.get("AXEnabled",True) and "frame" in row]
                    if controls:
                        sample.update(pid=pid, controls=sorted(set(controls)),
                                      elapsedMs=round((time.monotonic()-started)*1000, 1))
                        return launch
                time.sleep(0.04)
            raise RuntimeError("No visible enabled navigation control")
        self.normal_open = measured_open
        probe = self.work / "first-windows"
        source = HERE / "signed-first-windows.swift"
        log = self.output / "first-windows.jsonl"
        self.run("build-first", ["xcrun","swiftc",source,"-o",probe], timeout=90)
        with log.open("xb") as output:
            child = subprocess.Popen([probe], stdout=output)
            try:
                until(lambda: log.stat().st_size > 0, 12, "No desktop baseline")
                self.start()
                require(child.poll() is None, "Window probe stopped early")
            finally:
                if child.poll() is None:
                    child.terminate()
                child.wait(timeout=8)
        rows = [json.loads(line) for line in log.read_text().splitlines()]
        require(len(rows)>5 and all(x["count"]>0 for x in rows), "Unavailable window stream")
        additions = [w for r in rows[1:] for w in r["new"]]
        require(any(w["pid"] == sample["pid"] for w in additions), "Missing host in stream")
        self.receipt["launchWindows"] = dict(driver=install.digest(source),sha256=install.digest(log),
            count=len(rows),maxGapMs=round(max(b["time"]-a["time"] for a,b in zip(rows,rows[1:]))*1000,1),
            owners=sorted({w["bundle"] or w["owner"] for w in additions}))
        self.save()
        self.normal_open = opened
        require(sample["pid"] == self.receipt["runtimeCopies"][0]["pid"], "Unverified sample PID")
        self.passed("firstOpenToEnabledNavigationUpperBound", **sample)
        self.launch("reopen", require_window=False)
        self.check_note("persistedEditOnReopen")
        self.receipt["status"] = "PASS_SCOPED_COLD"

    def check_modules(self):
        self.cold_check()
        self.receipt["status"] = "IN_PROGRESS"
        self.launch("module-check", require_window=False)
        self.run("open_modules", ["/usr/bin/open", self.app])
        until(lambda: self.node("main-nav-modules") or self.node("main-go-back"), 10, "Main window absent")
        if not self.node("main-nav-modules"):
            self.press("main-go-back")
        self.press("main-nav-modules")
        screen = install.RIFTLET
        switch = "module-enabled-" + screen
        path = self.generation / "Nearpane/Modules/Installed" / screen
        def enabled(value):
            n = self.node(switch)
            return n and n.get("value") in (value, str(value))
        until(lambda: enabled(1), 12, "Expected active screenshot switch")
        self.press(switch)
        until(lambda: enabled(0), 12, "Screenshot module did not disable")
        require(path.is_dir(), "Disabling removed the module")
        self.passed("disabledPreservesPackage")
        menu = "module-actions-" + screen
        until(lambda: self.node(menu), 10, "Missing screenshot menu")
        for step in range(6):
            rows = self.tree()
            anchor = self.node(menu, rows)
            viewport = self.node("module-management", rows)
            require(anchor and viewport, "Lost the module pane")
            _, top, _, height = viewport["frame"]
            _, y, _, h = anchor["frame"]
            if top <= y and y+h <= top+height:
                break
            pixels = max(-300, min(300, int(top+height/2-y-h/2)))
            code, _ = self.control("scroll", identifier="module-management", pixels=pixels)
            if code:
                code, _ = self.control("action", identifier="module-management",
                                       actionName="AXScrollDownByPage" if pixels < 0 else "AXScrollUpByPage")
            require(code == 0, "Could not scroll module pane")
            time.sleep(.55)
        else:
            raise RuntimeError("Screenshot actions outside scroll viewport")
        code, point = self.control("point", identifier=menu)
        self.write("module-hit.json", dict(target=point, viewport=viewport["frame"]))
        require(code == 0 and point["hitsTarget"], "Screenshot menu covered after scroll")
        code, _ = self.control("click", identifier=menu)
        require(code == 0, "Unreachable module menu")
        time.sleep(.5)
        code, data = self.control("ownedMenuChoice",anchor=anchor["frame"],title="卸载模块")
        self.write("menu-action.json", data)
        require(code == 0, "Missing uninstall action")
        def confirmation():
            buttons=[n for n in self.tree() if n.get("role")=="AXButton" and "frame" in n and
                n.get("AXEnabled",True) and "卸载模块" in (n.get("AXTitle"),n.get("AXDescription"))]
            return len(buttons)==1
        until(confirmation,10,"Confirmation not visible")
        code, _ = self.control("click", identifier="卸载模块")
        require(code == 0, "Uninstall not confirmed")
        restore = "module-download-" + screen
        until(lambda: not path.exists() and self.node(restore), 20, "Module did not uninstall")
        self.passed("uninstalledOnlyScreenshotPackage")
        self.press(restore)
        until(lambda: self.node(switch) and (path/"install-receipt.json").is_file(),45,"Module not reinstalled")
        if enabled(0):
            self.press(switch)
        until(lambda: enabled(1), 15, "Screenshot not re-enabled")
        restored = self.profile()
        self.verify_installed_signatures(restored)
        require(restored["active"] == self.baseline_profile["active"], "Profile changed")
        self.passed("restoredSignedCatalogAndSwitch", receipt=restored["installedReceiptSHA256"][screen])
        self.baseline_profile = restored
        self.terminate("after-restore")
        self.launch("post-restore", require_window=False)
        self.check_note("moduleRoundTripNotePreserved")
        self.receipt["status"] = "PASS_SCOPED_MODULES"

    def run_suite(self):
        self.prepare()
        self.start()
        # Each scenario starts with a stopped signed app. Failures stop the
        # suite, without further input to a potentially unverified window.
        self.reinstall()
        self.duplicate()
        self.busy()
        for fault in ("corrupt","denied","interrupted"):
            self.fault(fault)
        self.preferences()
        self.receipt["status"]="PASS_SCOPED_LIFECYCLE"


def main():
    u.hosted()
    require(os.environ.get("GITHUB_REF") == "refs/heads/qa/023-signed-lifecycle" and
            install.BUILD == "147" and install.VERSION=="0.0.23","Unexpected verifier")
    case = Lifecycle()
    try:
        if os.environ.get("SIGNED_SUITE") in ("signed-modules", "signed-modules-27"):
            case.check_modules()
        elif os.environ.get("SIGNED_SUITE")=="signed-cold":
            case.cold_check()
        elif os.environ.get("SIGNED_SUITE")=="signed-undo":
            import signed_undo
            case.receipt.update(undoDriver=install.digest(Path(signed_undo.__file__)))
            signed_undo.run(case,u)
        elif os.environ.get("SIGNED_SUITE") in ("signed-music","signed-player-exit"):
            import signed_music
            case.receipt.update(musicDriver=install.digest(Path(signed_music.__file__)))
            signed_music.run(case,u)
        elif os.environ.get("SIGNED_SUITE")=="signed-draft":
            import signed_draft
            case.receipt.update(draftDriver=install.digest(Path(signed_draft.__file__)))
            signed_draft.run(case,u)
        elif os.environ.get("OBSERVE_DOWNGRADE")=="yes":
            import signed_writing
            case.receipt.update(writingDriver=install.digest(Path(signed_writing.__file__)))
            signed_writing.run(case,u)
        else:
            case.run_suite()
    except Exception as error:
        case.receipt.update(status="BLOCKED" if isinstance(error,install.Blocked) else "FAIL", reason=str(error))
        traceback.print_exc()
        if case.active_identity:
            try:
                case.write("last-ax.json",case.tree())
            except Exception:
                pass
        return 1
    finally:
        case.save()
        print(case.receipt["status"], list(case.receipt["checks"]), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
