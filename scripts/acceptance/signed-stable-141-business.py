#!/usr/bin/env python3
"""Incremental signed 141 release evidence on fresh hosted Macs; never publish or alter the signed app."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import time

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("transfer141", HERE / "signed-stable-141-transfer.py")
transfer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(transfer)
up, install, require, digest = transfer.up, transfer.install, transfer.require, transfer.digest
SOURCE = transfer.SOURCE
SCREEN = "com.holdsnow.nearpane.riftlet"
CAPTURE_AUDIT = "9b73b2f9389bbe78d314327e91d4068a1e566696"
MEDIA_AUDIT = "46abd330577d4419d9e6ac33303a854033854fac"


def validate_driver():
    revision = os.environ.get("GITHUB_SHA")
    def git(*args):
        return subprocess.check_output(["git", "-C", str(HERE.parents[1]), *args], text=True, timeout=20).strip()
    require(git("rev-parse", "HEAD") == revision and git("merge-base", SOURCE, revision) == SOURCE,
            "Unexpected product ancestry or driver revision")
    require(not git("status", "--porcelain"), "Driver checkout is dirty")
    paths = set(git("diff", "--name-only", SOURCE, revision).splitlines())
    expected = install.QUALIFICATION_CHANGED_PATHS | {
        "scripts/acceptance/signed-stable-141-transfer.py", ".github/workflows/qa-015-signed-transfer.yml",
        "scripts/acceptance/signed-stable-141-business.py", ".github/workflows/qa-015-signed-business.yml"}
    require(paths == expected, "Non-acceptance changes relative to frozen product")
    return {"candidateSource": SOURCE, "driverRevision": revision, "changedPaths": sorted(paths)}


class Business(transfer.SignedTransfer):
    notebook = up.Upgrade.notebook
    write_note = up.Upgrade.write_note

    def __init__(self, args):
        super().__init__(args)
        self.receipt.update(scope="Exact signed 141 incremental business qualification: "+args.mode,
                            businessDriverSHA256=digest(Path(__file__)), mode=args.mode,
                            notTested=["physical_multidisplay", "sleep_recovery", "all_permission_combinations",
                                       "all_players_and_browsers", "website_download"])
        self.save()

    def save(self):
        self.write("signed-141-business.json", self.receipt)

    def install_screenshot(self, profile):
        self.go_modules()
        path=Path(profile["root"])/"generations"/profile["active"]/"Nearpane/Modules/Installed"/SCREEN
        require(not path.exists(),"Expected screenshot module absent before first download")
        self.press("module-download-"+SCREEN)
        self.wait(lambda:self.node("module-enabled-"+SCREEN) and (path/"install-receipt.json").is_file(),
                  "Screenshot module did not reach actual installed state",45)
        receipt=self.read_json(path/"install-receipt.json")
        item=next(x for x in self.catalog["modules"] if x["id"]==SCREEN)
        require(receipt["archiveSHA256"]==item["sha256"] and receipt["version"]==item["version"] and receipt["id"]==SCREEN,
                "Installed module differs from frozen published catalog")
        self.signature(path/item["bundleName"],item["bundleIdentifier"])
        self.receipt["moduleInstall"]={"receipt":receipt,"requestedURL":item["url"],"networkTransportOverride":False}
        self.receipt["checks"]["productionModuleDownloadInstall"]="PASS";self.save()
        if self.value("module-enabled-"+SCREEN) in (0,"0",False):
            self.press("module-enabled-"+SCREEN)
        self.wait(lambda:self.value("module-enabled-"+SCREEN) in (1,"1",True),"Screenshot module not enabled")
        self.receipt["checks"]["moduleEnabled"]="PASS"
        self.save()

    def scenario(self,label,arguments,env=None,timeout=240):
        with (self.output/(label+".log")).open("w") as f:
            try:
                code=subprocess.run([str(x) for x in arguments],env={k:v for k,v in {**os.environ,**(env or {})}.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")},
                                    stdout=f,stderr=subprocess.STDOUT,timeout=timeout).returncode
            except subprocess.TimeoutExpired:code=124
        self.receipt.setdefault("scenarios",{})[label]={"exit":code}
        self.save();print(label,code,flush=True)

    def snapshot(self,name):
        try:self.write(name+"-tree.json",self.tree())
        except Exception as e:self.write(name+"-tree-error.json",{"error":str(e)})
        self.run(name+"-screen",["/usr/sbin/screencapture","-x",self.output/(name+".png")],required=False)

    def uninstall_reinstall(self,profile):
        self.go_modules()
        if self.value("module-enabled-"+SCREEN) in (1,"1",True):self.press("module-enabled-"+SCREEN)
        self.wait(lambda:self.value("module-enabled-"+SCREEN) in (0,"0",False),"Screenshot module did not disable")
        self.receipt["checks"]["moduleDisabled"]="PASS";self.save()
        anchor=self.wait(lambda:self.node("module-actions-"+SCREEN),"Native module actions unavailable")
        self.snapshot("before-module-menu")
        code,data=self.control("click",identifier="module-actions-"+SCREEN)
        self.receipt["menuOpen"]={"exit":code,"receipt":data,"anchor":anchor["frame"]};self.save()
        require(code==0,"Physical module menu click did not reach its actual target")
        time.sleep(.4)
        self.snapshot("opened-module-menu")
        code,data=self.control("ownedMenuChoice",anchor=anchor["frame"],title="卸载模块")
        self.receipt["menuChoice"]={"exit":code,"receipt":data};self.save()
        require(code==0,"Native uninstall menu item not reached")
        def confirmation():
            rows=self.tree()
            matches=[n for n in rows if n.get("role")=="AXButton" and "frame" in n and
                n.get("AXEnabled",True) and (n.get("AXTitle")=="卸载模块" or n.get("AXDescription")=="卸载模块")]
            return matches[0] if len(matches)==1 else None
        button=self.wait(confirmation,"Actual uninstall confirmation unavailable")
        self.snapshot("uninstall-confirmation")
        code,data=self.control("click",identifier="卸载模块")
        self.receipt["uninstallConfirm"]={"exit":code,"receipt":data};self.save()
        require(code==0,"Uninstall confirmation click did not reach its actual target")
        path=Path(profile["root"])/"generations"/profile["active"]/"Nearpane/Modules/Installed"/SCREEN
        self.wait(lambda:not path.exists() and self.node("module-download-"+SCREEN),"Module did not uninstall",25)
        self.install_screenshot(profile)
        self.receipt["checks"]["moduleUninstallReinstall"]="PASS";self.save()


    def prepare_audit(self, ref):
        root = HERE.parents[1]
        # Read the pinned public audit source without putting additional files in the checked-out tree.
        self.run("fetch_pinned_audit", ["git", "-C", root, "fetch", "--no-tags", "--depth=1", "origin", ref], timeout=90)
        archive = self.work / ("audit-" + ref[:7] + ".tar")
        self.run("archive_pinned_audit", ["git", "-C", root, "archive", "--format=tar", "-o", archive, ref, "audit"], timeout=45)
        dest = self.work / ("audit-" + ref[:7])
        dest.mkdir(mode=0o700)
        self.run("extract_pinned_audit", ["/usr/bin/tar", "-xf", archive, "-C", dest], timeout=30)
        self.receipt.setdefault("auditSources", {})[ref] = digest(archive)
        self.save()
        return dest / "audit"

    def capture_driver(self, audit):
        original = audit / "capture_use.py"
        s = original.read_text()
        def change(a, b):
            nonlocal s
            require(s.count(a) == 1, "Pinned capture driver changed at "+a[:80])
            s = s.replace(a, b)
        change('SHA="a1b712f2e72da91b042ff990adf2519bc446fd4c"', 'SHA="'+SOURCE+'"')
        change('preset!="0.0.8") or str(info.get("CFBundleVersion"))!="128"', 'preset!="0.0.20") or str(info.get("CFBundleVersion"))!="141"')
        change('0.0.8 (128) source stamp', '0.0.20 (141) source stamp')
        change('''        if not find("tray-capture-mode-window"):
            if not find("nearpane-domain-"+mod):
                for i in ["np.sidebar.open.restore","nearpane-open-panel","nearpane-domain-more"]:
                    if find(i):press(i)
                    if find("nearpane-domain-"+mod):break
            press("nearpane-domain-"+mod)
        pause(lambda:find("tray-capture-mode-window"),"Camera window-mode control not exposed after enabling/opening screenshot domain")''',
               '''        camera="nearpane-domain-"+mod
        if not find(camera) and not find("tray-capture-cancel"):
            for i in ["np.sidebar.open.restore","nearpane-open-panel","nearpane-domain-more"]:
                if find(i):press(i)
                if find(camera) or find("tray-capture-cancel"):break
        if find("tray-capture-cancel"):physical_press("tray-capture-cancel")
        pause(lambda:find(camera),"Idle camera control not exposed")''')
        change('''            r["modePhysicalClick"]=physical_press("tray-capture-mode-"+camera_mode)
            save()
            pause(lambda:find(cancel),"Mode was pressed, but the active cancel control was not witnessed",4)''',
               '''            r["defaultCameraClick"]=physical_press(camera)
            pause(lambda:find(cancel) and find("tray-capture-mode-region") and find("tray-capture-mode-fullScreen"),"Default Window capture did not enter the three-mode slot",5)
            if camera_mode!="window":
                r["modePhysicalClick"]=physical_press("tray-capture-mode-"+camera_mode)
            pause(lambda:find(cancel) and not find("tray-capture-mode-"+camera_mode) and all(find("tray-capture-mode-"+m) for m in ("window","region","fullScreen") if m!=camera_mode),"Requested mode is not selected",5)
            save()''')
        change('r["returnedToWindowMode"]=bool(find("tray-capture-mode-window"))','r["returnedToWindowMode"]=bool(find(camera))')
        change('''            sample_record(capture_mode+str(i),lambda r,m=capture_mode,n=i:capture(m,n,r))
    except''',
               '''            sample_record(capture_mode+str(i),lambda r,m=capture_mode,n=i:capture(m,n,r))
        sample_record("cancelAfterCapture",cancel_test)
    except''')
        dest = audit / "capture-141.py"
        dest.write_text(s)
        self.receipt["captureDriver"]={"originalSHA256":digest(original),"adaptedSHA256":digest(dest)}
        self.save()
        return dest

    def media_inventory(self, profile):
        root = Path(profile["root"]) / "generations" / profile["active"]
        return {str(p.relative_to(root)):digest(p) for directory in root.rglob("media")
                if directory.is_dir() and not directory.is_symlink()
                for p in directory.iterdir() if p.is_file() and not p.is_symlink()}

    def capture_and_modules(self, first):
        self.install_screenshot(first)
        audit = self.prepare_audit(CAPTURE_AUDIT)
        driver = self.capture_driver(audit)
        self.scenario("capture", ["python3","-B",driver],
                      env={"APP":str(self.app),"OUT":str(self.output),"CAPTURE_REPO":str(HERE.parents[1])}, timeout=270)
        p = self.output / "capture/capture.json"
        if p.is_file():
            r = json.loads(p.read_text())
            ss = r.get("scenarios", {})
            self.receipt["captureReadback"] = {
                "cancel": ss.get("cancelAfterCapture",{}).get("noNewProductMediaObserved") is True and
                          ss.get("cancelAfterCapture",{}).get("noNewQueueRowsObserved") is True and
                          ss.get("cancelAfterCapture",{}).get("returnedToWindowMode") is True,
                "window0": ss.get("window0",{}).get("observedWindowMatches") is True and
                           ss.get("window0",{}).get("linkedToNewQueueRow") is True,
                "window1": ss.get("window1",{}).get("observedWindowMatches") is True and
                           ss.get("window1",{}).get("linkedToNewQueueRow") is True,
                "region": ss.get("region1",{}).get("matchesRequestedRegion") is True and
                          ss.get("region1",{}).get("linkedToNewQueueRow") is True,
                "fullscreen": ss.get("fullScreen1",{}).get("screenDimensionsMatch") is True and
                              ss.get("fullScreen1",{}).get("screenContainsExpectedMarkerAtFixture") is True,
                "incompleteReason": r.get("incompleteReason")}
            checks = self.receipt["captureReadback"]
            self.receipt["checks"]["realScreenshotCollection"] = "PASS" if all(checks[k] for k in ("cancel","window0","window1","region","fullscreen")) else "PARTIAL_OR_BLOCKED"
        else:
            self.receipt["checks"]["realScreenshotCollection"] = "BLOCKED"
        self.save()
        if self.node("tray-capture-cancel"):
            self.press("tray-capture-cancel")
        before = self.media_inventory(first)
        self.uninstall_reinstall(first)
        after = self.media_inventory(first)
        require(all(after.get(k)==v for k,v in before.items()),"Original captured media changed across module reinstall")
        self.receipt["mediaPreservation"]={"before":before,"after":after}
        self.receipt["checks"]["moduleReinstallPreservedCapturedMedia"] = "PASS" if before else "NOT_RUN_NO_CAPTURED_MEDIA"
        self.save()

    def media_business(self, mode):
        audit = self.prepare_audit(MEDIA_AUDIT)
        name = "music" if mode=="music" else "file"
        if mode=="music":
            target=audit/'music_use.py'
            require(digest(target)=='ed74bc7265de6f3096e0891ccda6526028a34ea7fa278e59d2bd958ba8d799f7',"Unexpected upstream audit")
            text=target.read_text()
            for a,b in [('        controls=[]\n        for expected in ("paused","playing"):\n            applied=press(host,"id","lyric-playback-toggle")\n            if applied:\n                time.sleep(.9)\n                result=read("after-host-toggle-"+expected)\n            else:\n                result={}\n            host_confirmed=applied and result.get("state")==expected and ready(result,titles[0])\n            ctrl={"expected":expected,"hostDispatched":applied,"hostConfirmedByMusic":host_confirmed}\n            if not host_confirmed:\n                action="pause" if expected=="paused" else "play"\n                captions=("Pause","暂停") if expected=="paused" else ("Play","播放")\n                gui=any(node(music_start,"text",c).get("role")=="AXButton" and press(music_start,"text",c) for c in captions)\n                if gui: rc,err=0,""\n                else: rc,_,err=script(\'tell application id "com.apple.Music" to \'+action)\n                ctrl["playerFallbackMethod"]="Music UI" if gui else "Apple Music scripting command"\n                time.sleep(.7)\n                state=read("after-player-"+action)\n                ctrl.update(playerFallbackExit=rc,playerFallbackConfirmed=state.get("state")==expected and ready(state,titles[0]),playerError=err[:280])\n            controls.append(ctrl);view("nearpane-"+expected+"-A",titles[0])\n        report["transport"]=controls\n', '        controls=[]\n        applied=press(host,"id","lyric-playback-toggle")\n        for _ in range(30):\n            state=read("pause-by-host")\n            if state.get("state")=="paused" and not node(host,"id","nearpane-lyrics-card"):break\n            time.sleep(.2)\n        paused=applied and ready(state,titles[0]) and state["state"]=="paused" and not node(host,"id","nearpane-lyrics-card")\n        if not paused:raise RuntimeError("Nearpane did not pause Apple Music and hide the card")\n        if node(host,"id","nearpane-domain-"+LYRIC):raise RuntimeError("Unexpected manual music shortcut")\n        rc,_,err=script(\'tell application id "com.apple.Music" to play\')\n        for _ in range(36):\n            state=read("resume-by-player")\n            if state.get("state")=="playing" and node(host,"id","nearpane-lyrics-card"):break\n            time.sleep(.25)\n        resumed=rc==0 and ready(state,titles[0]) and state["state"]=="playing" and bool(node(host,"id","nearpane-lyrics-card"))\n        if not resumed:raise RuntimeError("Missing automatic card after confirmed Apple Music resume")\n        report["transport"]={"hostPauseAndAutoHide":paused,"playerResumeAndAutoReturn":resumed,"resumedBy":"Apple Music"}\n'), ('"hostPauseAndResume":len(controls)==2 and all(x["hostConfirmedByMusic"] for x in controls),', '"hostPauseAndAutoHide":paused,"playerResumeAndAutoReturn":resumed,')]:
                require(a in text,"Unknown audit step")
                text=text.replace(a,b)
            target.write_text(text)
            target=audit/'music_lyrics.py'
            require(digest(target)=='97ad3ba6766d2951c97e336346f4ac4fd0f568dea738e0c8bb85d39e54255588',"Unexpected upstream audit")
            text=target.read_text()
            for a,b in [('            require(before["card"] and before["button"].get("role")=="AXButton" and before.get("window"),\n                    "The real sidebar music content or its window was not identified.")\n            # SwiftUI\'s inverse AX hit can name the enclosing scroll area even\n            # at the live semantic button centre. The owning WindowServer\n            # window and post-click unmount are independently required.\n            require(before["hit"].get("pid")==host,\n                    "The sidebar close point was not owned by this candidate.")\n            command(["/usr/sbin/screencapture","-x",out/"lyrics-full-window-sidebar-before.png"])\n            require(ctl("click",*before["point"]).get("posted"),"The sidebar close input was not posted.")\n            require(wait(lambda:not node(host,"id","nearpane-lyrics-card")),"The sidebar music content remained mounted.")\n            after=wait(collapsed_sidebar)\n            full["sidebarAfterClose"]=after or sidebar_state()\n            require(after and before["window"]["frame"][3]>after["window"]["frame"][3]+40,\n                    "The window geometry did not confirm only the compact button board remained.")\n', '            require(not before["card"] and not before["button"],"Pause must hide the automatic card without a manual music button")\n'), ('Real playback while only the full-lyrics management page is visible.', 'Live lyrics and automatic music card after player resumes.'), ('fullWindowPlaybackWithoutSidebar', 'fullWindowPlaybackWithAutoCard'), ('"sidebarContentUnmounted":not full["sidebarDuringPlayback"]["card"]', '"automaticCardReturned":bool(full["sidebarDuringPlayback"]["card"])'), ('"buttonBoardRetained":only_button_board(full["sidebarDuringPlayback"])', '"noManualMusicShortcut":not full["sidebarDuringPlayback"]["button"]')]:
                require(a in text,"Unknown audit step")
                text=text.replace(a,b)
            target.write_text(text)
            old_route = '        press(host,"id","main-nav-modules")\n        press(host,"id","module-open-com.holdsnow.nearpane.lyrictile")'
            new_route = '        music_entry="main-module-nav-com.holdsnow.nearpane.lyrictile"\n        if not node(host,"id",music_entry):\n            require(press(host,"id","main-nav-settings"),"Could not enter 141 settings")\n        require(wait(lambda:node(host,"id",music_entry),6),"Missing 141 music preferences")\n        require(press(host,"id",music_entry),"Unable to select 141 music preferences")\n        require(wait(lambda:node(host,"id","nearpane-lyrics-import"),7),"Missing real import for paused track")'
            require(target.name=="music_lyrics.py" and text.count(old_route)==1,"Unexpected music reader")
            target.write_text(text.replace(old_route,new_route))
        driver = audit / (name+"_use.py")
        self.receipt[name+"DriverSHA256"] = digest(driver)
        self.save()
        identity = ["--expected-source",SOURCE,"--version","0.0.20","--build","141"]
        options = ["--lyrics"] if mode=="music" else []
        self.scenario(name, ["python3","-B",driver,self.app,self.output/name,*identity,*options],timeout=300)
        p=self.output/name/"receipt.json"
        if p.exists():
            r=json.loads(p.read_text())
            self.receipt[name+"Readback"]={"status":r.get("status"),"checks":r.get("checks",{}),"reason":r.get("reason"),"host":r.get("host")}
            self.receipt["checks"][name+"NativeBusiness"]="PASS" if r.get("status")=="COMPLETED" and r.get("checks") and all(r["checks"].values()) else "PARTIAL_OR_BLOCKED"
        else:self.receipt["checks"][name+"NativeBusiness"]="BLOCKED"
        self.save()

    def notebook_roundtrip(self):
        self.write_note()
        self.terminate("notebook-normal-exit")
        root = self.support / "Nearpane Alpha Profiles"
        active = self.read_json(root/"profile-index.json")["active"]
        paths = list((root/"generations"/active).rglob("sidebar-notebook.json"))
        require(len(paths)==1,"Expected one stored notebook")
        before = digest(paths[0])
        self.launch("notebook-normal-restart",require_window=False)
        self.notebook()
        require(up.MARKER in self.node("notebook-editor-document").get("value",""),"Stored note not read back")
        require(digest(paths[0])==before,"Notebook bytes changed on reopen")
        self.receipt["checks"]["signedNotebookNormalRestartReadback"]="PASS"
        self.save()

    def execute(self):
        self.prepare()
        if self.args.mode=="boundary":
            self.scenario("ordinary-boundary",["python3","-B",HERE/"public-boundary-107.py",self.app,
                "--version","0.0.20","--build","141","--expected-source",SOURCE,"--temporarily-hide-other-apps",
                "--output",self.output/"ordinary-boundary"],timeout=420)
            p=self.output/"ordinary-boundary/receipt.json"
            self.receipt["checks"]["ordinaryBoundaryNoRestore"]=json.loads(p.read_text())["status"] if p.exists() else "BLOCKED"
        else:
            first=self.launch("first-launch",require_window=True)
            require(self.runtime_app==self.app,"Expected exact nontranslocated application path")
            self.receipt["checks"]["normalFirstLaunch"]="PASS";self.save()
            try:
                if self.args.mode=="module-capture":self.capture_and_modules(first)
                elif self.args.mode=="notebook":self.notebook_roundtrip()
                elif self.args.mode=="modules":
                    self.install_screenshot(first)
                    self.uninstall_reinstall(first)
                elif self.args.mode=="music":self.media_business("music")
                elif self.args.mode=="browser-notebook":
                    self.notebook_roundtrip()
                    self.media_business("browser")
            except Exception as error:
                self.receipt["primaryFailure"]=str(error)
                self.snapshot("before-failed-scenario-cleanup")
                if self.args.mode=="module-capture":
                    self.control("key",keyCode=53)
                raise
            finally:
                if self.active_identity is not None:
                    try:
                        self.terminate("final-normal-exit")
                        self.receipt["checks"]["normalExitAndWriterRelease"]="PASS"
                        self.save()
                    except Exception as cleanup:
                        self.receipt["checks"]["normalExitAndWriterRelease"]="BLOCKED"
                        self.receipt["cleanupFailure"]=str(cleanup)
                        self.save()
                        if not self.receipt.get("primaryFailure"):raise
        self.receipt["status"]="PASS_SIGNED_INCREMENTAL_BUSINESS" if all(x=="PASS" for x in self.receipt["checks"].values()) else "PARTIAL_OR_BLOCKED"


def main():
    up.hosted()
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--mode",choices=("module-capture","music","browser-notebook","boundary"),required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    a.expected_source=SOURCE
    a.overlay=validate_driver()
    s=Business(a)
    code=1
    try:
        s.execute()
        code=0 if s.receipt["status"]=="PASS_SIGNED_INCREMENTAL_BUSINESS" else 2
    except Exception as error:
        s.receipt.update(status="BLOCKED" if isinstance(error,install.Blocked) else "FAIL",reason=str(error))
    finally:
        s.receipt["finishedAt"]=install.now()
        s.receipt["decision"]="HOLD"
        s.save()
        print(json.dumps({"status":s.receipt["status"],"reason":s.receipt.get("reason"),"checks":s.receipt["checks"]},ensure_ascii=False))
    raise SystemExit(code)

if __name__=="__main__":
    main()
