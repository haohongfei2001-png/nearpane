#!/usr/bin/env python3
"""Exact frozen notarized Stable candidate on disposable hosted Macs only."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("private_upgrade",HERE/"private-upgrade-smoke.py")
up=importlib.util.module_from_spec(spec);spec.loader.exec_module(up)
install=up.install
REPO=up.REPO
SOURCE=up.TARGET_SOURCE
ZIP_SHA="2f0aed32a2df556d261057e052d2094f03bdc71cf23106b124edf6c705ffa2a4"
EXE_SHA="6991bd0734bd88c21731e049adc0a7391a01e68d3d7601d9ce5461a072d69271"
TREE_SHA="ed867a3af616cf6408f61be890f7f86cb6c980072012ef099347cc8ff98fe85f"
SCREEN="com.holdsnow.nearpane.riftlet"
require=install.require
digest=install.digest

class Signed(install.Smoke):
    asset=up.Upgrade.asset
    verify_app=up.Upgrade.verify_app
    control=up.Upgrade.control
    tree=up.Upgrade.tree
    node=up.Upgrade.node
    press=up.Upgrade.press

    def __init__(self,args):
        super().__init__(args)
        self.controller=self.work/"native-control"
        self.receipt.update(scope="Exact notarized Stable 130, normal user process and live module resources",status="RUNNING")
        self.save()

    def save(self):
        self.write("signed-130.json",self.receipt)

    def prepare(self):
        self.preflight()
        require(self.console_ready,"No usable hosted runner console")
        status=self.run("gatekeeper",["/usr/sbin/spctl","--status"],required=False)
        require(status.returncode==0 and "assessments enabled" in (status.stdout+status.stderr).decode(errors="replace"),
                "Gatekeeper not enabled")
        draft=self.api("/releases/475972127")
        require(draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"]==SOURCE and draft["tag_name"]=="nearpane-engineering-0.0.10-130-0481d85",
                "Expected exact unpublished candidate")
        archive=self.asset(draft,857792744,up.TARGET_NAME,ZIP_SHA,25311242)
        self.app.parent.mkdir(mode=0o700)
        self.run("extract",["/usr/bin/ditto","-x","-k",archive,self.app.parent],timeout=60)
        fact=self.verify_app(self.app,"0.0.10","130",SOURCE)
        require(fact["executableSHA256"]==EXE_SHA and fact["bundleTreeSHA256"]==TREE_SHA,"Frozen candidate changed")
        self.cdhash=fact["cdHash"];self.receipt.update(app=str(self.app),executableSHA256=EXE_SHA,identity=fact)
        self.catalog=json.loads((self.app/"Contents/Resources/OfficialModules.json").read_text())
        self.receipt["checks"]["frozenNotarizedApp"]="PASS";self.save()
        self.run("compile_native_control",["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","ApplicationServices","-framework","Carbon",
                  HERE/"stable-maturity/native-control.m","-o",self.controller],timeout=60)
        return fact

    def value(self,ident):
        return (self.node(ident) or {}).get("value")

    def wait(self,predicate,reason,seconds=12):
        return up.until(predicate,seconds,reason)

    def go_modules(self):
        if not self.node("main-nav-modules"):
            self.run("open_main_window",["/usr/bin/open",self.app])
        self.press("main-nav-modules")

    def install_screenshot(self, profile):
        self.go_modules()
        path=Path(profile["root"])/"generations"/profile["active"]/"Nearpane/Modules/Installed"/SCREEN
        require(not path.exists(),"Expected screenshot module absent before first download")
        self.press("module-download-"+SCREEN)
        self.wait(lambda:self.node("module-enabled-"+SCREEN) and (path/"install-receipt.json").is_file(),
                  "Screenshot module did not reach actual installed state",45)
        receipt=self.read_json(path/"install-receipt.json")
        item=next(x for x in self.catalog["modules"] if x["id"]==SCREEN)
        require(receipt["archiveSHA256"]==item["sha256"] and receipt["version"]=="0.0.10" and receipt["id"]==SCREEN,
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

    def native_file_transfer(self,profile):
        files="com.holdsnow.nearpane.files"
        self.go_modules()
        if self.value("module-enabled-"+files) in (0,"0",False):self.press("module-enabled-"+files)
        self.wait(lambda:self.value("module-enabled-"+files) in (1,"1",True),"File module not enabled")
        domain="nearpane-domain-"+files
        if not self.node("file-board-content"):
            if not self.node(domain):self.press("nearpane-domain-more")
            self.press(domain)
        self.wait(lambda:self.node("file-board-content"),"File board unavailable")
        fixture=self.work/"NearpaneDropFixture.app"
        self.run("compile_drop_fixture",["bash",HERE/"stable-maturity/build-drop-fixture.sh",fixture],timeout=75)
        data_dir=self.output/"native-receiver"
        exe=fixture/"Contents/MacOS/drop-fixture"
        with (self.output/"receiver.log").open("w") as log:
            child=subprocess.Popen([str(exe),str(data_dir)],stdout=log,stderr=subprocess.STDOUT,
                env={k:v for k,v in os.environ.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")})
        def state():
            p=data_dir/"state.json"
            try:
                v=json.loads(p.read_text())
                return v if v["pid"]==child.pid and Path(v["bundlePath"]).resolve()==fixture else None
            except (OSError,ValueError,KeyError):return None
        def ctl(operation,**kwargs):
            r=self.work/"receiver-request.json"
            r.write_text(json.dumps({"operation":operation,"pid":child.pid,"bundlePath":str(fixture),**kwargs}))
            p=self.run("receiver_"+operation,[self.controller,r],required=False,log=False,timeout=15)
            try:d=json.loads(p.stdout)
            except ValueError:d={}
            return p.returncode,d
        def center(rect):return [rect[0]+rect[2]/2,rect[1]+rect[3]/2]
        try:
            v=self.wait(state,"Independent native receiver did not launch",15)
            source=next(x for x in v["sources"] if x["id"]=="1")
            name=source["file"]["name"]
            sha=source["file"]["sha256"]
            size=source["file"]["byteCount"]
            self.receipt["nativeTransferSource"]={"name":name,"sha256":sha,"byteCount":size}
            self.save()
            board=self.wait(lambda:self.node("file-board-content"),"File board was obscured")
            point=center(board["frame"])
            code,fact=ctl("drag",identifier="fixture-source-1",destination=point,destinationPID=self.active_identity["pid"])
            self.receipt["nativeImportAction"]={"exit":code,"receipt":fact};self.save()
            require(code==0,"Original native file source or file board could not be hit")
            def tile():
                return next((n for n in self.tree() if n.get("id","").startswith("file-board-item-") and
                    (n.get("AXTitle")==name or n.get("AXDescription")==name) and "frame" in n),None)
            t=self.wait(tile,"Real file did not appear in board",20)
            root=Path(profile["root"])/"generations"/profile["active"]
            stored=[p for p in root.rglob(name) if p.is_file() and not p.is_symlink() and digest(p)==sha]
            require(stored,"No exact saved file copy in the isolated profile")
            self.receipt["checks"]["actualNativeFileImportExactBytes"]="PASS";self.save()
            results=[]
            for i,accept in enumerate([True,True,False,True],1):
                v=self.wait(state,"Receiver state disappeared")
                if v["acceptingDrops"]!=accept:
                    code,d=ctl("press",identifier="fixture-accept-toggle")
                    require(code==0,"Receiver acceptance switch refused")
                    v=self.wait(lambda:(lambda x:x if x and x["acceptingDrops"]==accept else None)(state()),"Receiver did not change acceptance")
                target=v["receiver"]["quartz"]
                dest=[target["centerX"],target["centerY"]]
                before=v["rounds"]
                t=self.wait(tile,"Original file disappeared before repeated drag")
                code,d=self.control("drag",identifier=t["id"],destination=dest,destinationPID=child.pid)
                round_fact={"round":i,"acceptedExpected":accept,"inputExit":code,"inputReceipt":d}
                results.append(round_fact);self.receipt["nativeTransfers"]=results;self.save()
                require(code==0,"Native source or independent receiver lost actual hit ownership")
                def received():
                    cur=state()
                    if not cur or cur["rounds"]<=before:return None
                    p=data_dir/("drop-%s-%04d.json"%(cur["run"],cur["rounds"]))
                    try:r=json.loads(p.read_text())
                    except (OSError,ValueError):return None
                    return r if r["verification"]!="pending" else None
                result=self.wait(received,"Receiver did not observe the delivered drag",15)
                round_fact["receiver"]=result
                if accept:
                    require(result["accepted"] and result["verification"]=="complete" and len(result["files"])==1 and
                        result["files"][0]["sha256"]==sha and result["files"][0]["byteCount"]==size,"Received file bytes differ")
                else:require(not result["accepted"] and result["verification"]=="receiverRejected","Receiver did not reject the drag")
                round_fact["status"]="PASS";self.save()
            self.receipt["checks"]["nativeRepeatedFileDragAndRejectionRecovery"]="PASS"
            self.save()
        finally:
            if child.poll() is None:
                code,_=ctl("quit")
                try:child.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    # Only this disposable receiver is owned by the test.
                    child.terminate()
                    try:child.wait(timeout=5)
                    except subprocess.TimeoutExpired:child.kill();child.wait()
            self.receipt["receiverExitCode"]=child.returncode
            self.save()

    def execute(self):
        self.prepare()
        if self.args.mode=="boundary":
            self.scenario("ordinary-boundary",["python3","-B",HERE/"public-boundary-107.py",self.app,
                "--version","0.0.10","--build","130","--expected-source",SOURCE,"--temporarily-hide-other-apps",
                "--output",self.output/"ordinary-boundary"],timeout=420)
            p=self.output/"ordinary-boundary/receipt.json"
            if p.exists():
                r=json.loads(p.read_text());self.receipt["checks"]["realOrdinaryBoundaryAndRestore"]=r["status"]
            require(self.receipt["checks"].get("realOrdinaryBoundaryAndRestore")=="PASS","Ordinary boundary scenario not passed")
            self.receipt["status"]="PASS_SIGNED_BOUNDARY"
            return
        first=self.launch("first-launch",require_window=True)
        require(self.runtime_app==self.app,"Expected exact nontranslocated application path")
        self.receipt["checks"]["normalFirstLaunch"]="PASS";self.save()
        try:
            if self.args.mode=="transfer":
                self.native_file_transfer(first)
            else:
                self.install_screenshot(first)
            if self.args.mode=="module":
                self.uninstall_reinstall(first)
            elif self.args.mode=="capture":
                # Reuse the audited independent-window capture driver. It is
                # pinned to its source; only candidate identity is adapted.
                driver=self.args.audit/"capture_use.py"
                s=driver.read_text()
                old='SHA="a1b712f2e72da91b042ff990adf2519bc446fd4c"'
                require(s.count(old)==1,"Unexpected capture driver identity")
                s=s.replace(old,'SHA="'+SOURCE+'"').replace('preset!="0.0.8"','preset!="0.0.10"').replace('!="128"','!="130"').replace('0.0.8 (128) source stamp','0.0.10 (130) source stamp')
                adapted=self.args.audit/"capture-130.py";require(not adapted.exists(),"Adapted driver already exists")
                adapted.write_text(s)
                self.receipt["captureDriverSHA256"]=digest(adapted);self.save()
                self.scenario("capture",["python3",adapted],env={"APP":str(self.app),"OUT":str(self.output),"CAPTURE_REPO":str(HERE.parents[1])},timeout=240)
                p=self.output/"capture/capture.json"
                if p.exists():
                    r=json.loads(p.read_text());ss=r.get("scenarios",{})
                    checks={"cancel":ss.get("cancel",{}).get("noNewProductMediaObserved") is True and ss.get("cancel",{}).get("noNewQueueRowsObserved") is True,
                            "window0":ss.get("window0",{}).get("observedWindowMatches") is True and ss.get("window0",{}).get("linkedToNewQueueRow") is True,
                            "window1":ss.get("window1",{}).get("observedWindowMatches") is True and ss.get("window1",{}).get("linkedToNewQueueRow") is True,
                            "region":ss.get("region1",{}).get("matchesRequestedRegion") is True and ss.get("region1",{}).get("linkedToNewQueueRow") is True,
                            "fullscreen":ss.get("fullScreen1",{}).get("screenDimensionsMatch") is True and ss.get("fullScreen1",{}).get("screenContainsExpectedMarkerAtFixture") is True}
                    self.receipt["captureReadback"]={"checks":checks,"reason":r.get("incompleteReason"),"scenarios":{k:v.get("blocked") for k,v in ss.items()}}
                    self.receipt["checks"]["realScreenshotCollection"]="PASS" if all(checks.values()) else "PARTIAL_OR_BLOCKED"
                    self.save()
            elif self.args.mode=="business":
                identity=["--expected-source",SOURCE,"--version","0.0.10","--build","130"]
                self.scenario("music",["python3",self.args.audit/"music_use.py",self.app,self.output/"music",*identity,"--lyrics"],timeout=260)
                self.scenario("file",["python3",self.args.audit/"file_use.py",self.app,self.output/"file",*identity,"--warehouse"],timeout=260)
                for name in ("music","file"):
                    p=self.output/name/"receipt.json"
                    if p.exists():
                        r=json.loads(p.read_text());self.receipt["checks"][name+"NativeBusiness"]="PASS" if r.get("status")=="COMPLETED" and all(r.get("checks",{}).values()) else r.get("status","BLOCKED")
                self.save()
        except Exception as original:
            self.receipt["primaryFailure"]=str(original)
            self.snapshot("before-failed-scenario-cleanup")
            # A tracking menu or confirmation can own AppKit's modal event loop.
            # Send Escape only to our exact isolated process, never force quit.
            if self.args.mode=="module":
                self.control("key",keyCode=53)
                time.sleep(.4)
                self.snapshot("after-owned-menu-dismiss")
            raise
        finally:
            if self.active_identity is not None:
                try:
                    self.terminate("final-normal-exit")
                    self.receipt["checks"]["normalExitAndWriterRelease"]="PASS";self.save()
                except Exception as cleanup:
                    self.receipt["cleanupFailure"]=str(cleanup)
                    self.receipt["checks"]["normalExitAndWriterRelease"]="BLOCKED"
                    self.snapshot("quit-blocked")
                    self.save()
                    if not self.receipt.get("primaryFailure"):raise
        self.receipt["status"]="PASS_SIGNED_BUSINESS" if all(x=="PASS" for x in self.receipt["checks"].values()) else "PARTIAL_OR_BLOCKED"


def main():
    up.hosted()
    p=argparse.ArgumentParser()
    p.add_argument("--mode",choices=("boundary","capture","business","module","transfer"),required=True)
    p.add_argument("--audit",type=Path)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args();a.expected_source=SOURCE
    from desktop_policy import require_isolated
    require_isolated()
    require(a.mode in ("boundary","module","transfer") or a.audit is not None,"Pinned audit helpers required")
    s=Signed(a);code=1
    try:
        s.execute();code=0 if s.receipt["status"].startswith("PASS") else 2
    except Exception as e:
        s.receipt.update(status="BLOCKED" if isinstance(e,install.Blocked) else "FAIL",reason=str(e))
    finally:
        s.receipt["finishedAt"]=install.now()
        s.receipt["decision"]="HOLD"
        s.save()
        print(json.dumps({"status":s.receipt["status"],"reason":s.receipt.get("reason"),"checks":s.receipt["checks"]},ensure_ascii=False))
    raise SystemExit(code)

if __name__=="__main__":main()
