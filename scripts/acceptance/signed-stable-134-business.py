#!/usr/bin/env python3
"""Incremental signed 134 release evidence on fresh hosted Macs; never publish or alter the signed app."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import time

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("transfer134", HERE / "signed-stable-134-transfer.py")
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
        "scripts/acceptance/signed-stable-134-transfer.py", ".github/workflows/qa-014-signed-transfer.yml",
        "scripts/acceptance/signed-stable-134-business.py", ".github/workflows/qa-014-signed-business.yml"}
    require(paths == expected, "Non-acceptance changes relative to frozen product")
    return {"candidateSource": SOURCE, "driverRevision": revision, "changedPaths": sorted(paths)}


class Business(transfer.SignedTransfer):
    notebook = up.Upgrade.notebook
    write_note = up.Upgrade.write_note

    def __init__(self, args):
        super().__init__(args)
        self.receipt.update(scope="Exact signed 134 incremental business qualification: "+args.mode,
                            businessDriverSHA256=digest(Path(__file__)), mode=args.mode,
                            notTested=["physical_multidisplay", "sleep_recovery", "all_permission_combinations",
                                       "all_players_and_browsers", "website_download"])
        self.save()

    def save(self):
        self.write("signed-134-business.json", self.receipt)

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
        change('preset!="0.0.8") or str(info.get("CFBundleVersion"))!="128"', 'preset!="0.0.14") or str(info.get("CFBundleVersion"))!="134"')
        change('0.0.8 (128) source stamp', '0.0.14 (134) source stamp')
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
        dest = audit / "capture-134.py"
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
        driver = audit / (name+"_use.py")
        self.receipt[name+"DriverSHA256"] = digest(driver)
        self.save()
        identity = ["--expected-source",SOURCE,"--version","0.0.14","--build","134"]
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

    def fullscreen_quit(self):
        # Only a fresh hosted runner and synthetic owned target. No live user
        # process is stopped, no journal or permission is altered.
        spec=importlib.util.spec_from_file_location("boundary134",HERE/"public-boundary-107.py")
        b=importlib.util.module_from_spec(spec)
        spec.loader.exec_module(b)
        args=argparse.Namespace(app=self.app,output=self.output/"fullscreen-quit",build="134",version="0.0.14",
            expected_source=SOURCE,engineering_candidate=False,fixture_identity="-",temporarily_hide_other_apps=True)
        r=b.Runner(args)
        r.receipt["scope"]="Exact notarized 134 owned native fullscreen transition, recovery and normal exit"
        r.save()
        def invoke(operation, identity, **kw):
            # Revalidate generation before reaching a public native UI target.
            observed=r.session("inspect",identity["pid"])["target"]
            for k in ("pid","birthSeconds","birthMicros","bundleID","bundlePath","liveCDHash"):
                b.require(observed[k]==identity[k],"Owned process identity changed",b.Blocked)
            request=r.kit/"control-request.json"
            request.write_text(json.dumps(dict(operation=operation,pid=identity["pid"],bundlePath=identity["bundlePath"],**kw)))
            result=subprocess.run([r.kit/"control",request],capture_output=True,text=True,timeout=15)
            b.require(result.returncode==0,"Native control failed: "+operation,b.Blocked)
            return json.loads(result.stdout)
        def wait_for(fn,seconds,reason):
            end=time.monotonic()+seconds
            while time.monotonic()<end:
                value=fn()
                if value:return value
                time.sleep(.25)
            raise b.Blocked(reason)
        def native_fullscreen():
            data=json.loads(r.target_manifest.read_text())
            b.require((data["nonce"],data["pid"])==(r.nonce,r.target.pid),"Owned fullscreen target changed",b.Blocked)
            matches=[x for x in data["windows"] if x["identifier"]=="nearpane-boundary-owned-1" and x["nativeFullscreen"] and x["visible"]]
            return matches[0] if len(matches)==1 else None
        def finish_target():
            if r.target and r.target.poll() is None:
                r.target_action("finish")
                r.target.wait(timeout=15)
                b.require(r.target.returncode==0,"Owned fixture did not exit normally",b.Blocked)
        def empty_journal():
            return r.journal().get("windows")==[]
        try:
            r.build()
            # Already verified exact signed distribution bytes. Use the runner’s existing child launch mechanism, keeping the real host permission check.
            r.args.engineering_candidate=True
            r.receipt.update(launchScope="original-notarized-host-via-runner-child",launchSourceProcess=dict(pid=os.getpid(),method="Popen"))
            r.command(["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","Carbon","-framework","ApplicationServices",
                       HERE/"stable-maturity/native-control.m","-o",r.kit/"control"],timeout=90)
            r.isolate_desktop()
            r.start_target_and_host()
            r.await_avoidance()
            target=r.session("inspect",r.target.pid)["target"]
            r.target_action("front")
            r.record("owned-fullscreen-request",invoke("fullscreen",target,identifier="nearpane-boundary-owned-1",enabled=True))
            r.record("owned-fullscreen-readback",wait_for(native_fullscreen,20,"Owned window did not enter native fullscreen"))
            r.passed("native-fullscreen-actually-entered")
            records=b.journal_records(r.journal(),r.target_identity,set(r.original))
            b.require(bool(records),"No owned pending restoration in fullscreen",b.Blocked)
            r.passed("actual-owned-restoration-journal-before-quit")
            try:
                r.normal_quit("normal-quit-from-fullscreen")
            except RuntimeError as e:
                # Only the specifically observed refusal/timeout is eligible
                # for the recovery path. An abnormal process exit cannot pass.
                if str(e)!="The normal Host Quit did not finish; no force quit is used": raise
                def retry_control():
                    rows=invoke("tree",r.host)
                    found=[x for x in rows if x.get("id")=="termination-recovery-retry" and x.get("AXEnabled") is True and x.get("frame")]
                    return found[0] if len(found)==1 else None
                r.record("actual-recovery-panel",wait_for(retry_control,10,"New nonmodal retry control not observable after actual refused exit"))
                r.passed("visible-recovery-control-after-refusal")
                finish_target()
                wait_for(empty_journal,20,"Owned target ended but recovery journal remained")
                r.passed("owned-journal-drained-without-edit")
                r.normal_quit("normal-quit-after-fullscreen-target-end")
            b.require(r.host_exited and empty_journal(),"Host normal exit or empty recovery journal not confirmed")
            r.passed("normal-exit-and-empty-recovery-journal")
            b.require(r.initial_hashes=={"binary":b.digest(r.binary),"info":b.digest(r.app/"Contents/Info.plist")},
                "The original signed candidate changed")
            r.passed("same-signed-product-bytes")
            r.receipt["status"]="PASS"
        except Exception as e:
            r.receipt["status"]="BLOCKED" if isinstance(e,b.Blocked) else "FAIL"
            r.receipt["error"]=str(e)
        finally:
            # Only the owned synthetic target may end; keep failures visible.
            if r.target and r.target.poll() is None and not r.host_exited and r.receipt["hostAccessibility"]["state"]=="granted":
                try:finish_target()
                except Exception as e:r.receipt["fixtureCleanupError"]=str(e)
            r.cleanup()
            if not r.receipt["cleanup"].get("complete") and r.receipt["status"]=="PASS":r.receipt["status"]="BLOCKED"
            r.save()
        self.receipt["fullscreenQuitReadback"]={"status":r.receipt["status"],"reason":r.receipt.get("error"),"checks":r.receipt["checks"]}
        self.receipt["checks"]["realNativeFullscreenQuitAndRestore"]=r.receipt["status"]
        self.save()

    def execute(self):
        self.prepare()
        if self.args.mode=="fullscreen-quit":
            self.fullscreen_quit()
        elif self.args.mode=="boundary":
            self.scenario("ordinary-boundary",["python3","-B",HERE/"public-boundary-107.py",self.app,
                "--version","0.0.14","--build","134","--expected-source",SOURCE,"--temporarily-hide-other-apps",
                "--output",self.output/"ordinary-boundary"],timeout=420)
            p=self.output/"ordinary-boundary/receipt.json"
            self.receipt["checks"]["realOrdinaryBoundaryAndRestore"]=json.loads(p.read_text())["status"] if p.exists() else "BLOCKED"
        else:
            first=self.launch("first-launch",require_window=True)
            require(self.runtime_app==self.app,"Expected exact nontranslocated application path")
            self.receipt["checks"]["normalFirstLaunch"]="PASS";self.save()
            try:
                if self.args.mode=="module-capture":self.capture_and_modules(first)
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
    p.add_argument("--mode",choices=("module-capture","music","browser-notebook","boundary","fullscreen-quit"),required=True)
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
