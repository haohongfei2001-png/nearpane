#!/usr/bin/env python3
"""Verify actual native file import, exact-byte drag, rejection and recovery on frozen notarized Stable 140.

Runs only on a disposable repository-owned macOS runner. Reuses the independently
exercised signed-130 native transfer driver and the corrected process observer.
No product build, signature, profile override, permission change or release write.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import time

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("private_upgrade", HERE / "private-upgrade-smoke.py")
up = importlib.util.module_from_spec(spec)
spec.loader.exec_module(up)
install = up.install
SOURCE = "cfe150f996fa2b2c7f73873bdcc29502a4ce1209"
ZIP_SHA = "ef4593405817bb19b4b01d72c72da862cd69625a807037c61065c928260d0378"
EXE_SHA = "64f70ba78823517065d6f3ed97d7809de951da4dc88b1fc14aed93fbccaf79fd"
TREE_SHA = "ea61be1461946786de1a0364752748e2693419e7be64277b4d9432d8867382af"
require, digest = install.require, install.digest


def validate_driver():
    revision = os.environ.get("GITHUB_SHA")
    def git(*args):
        return subprocess.check_output(["git", "-C", str(HERE.parents[1]), *args], text=True, timeout=20).strip()
    require(git("rev-parse", "HEAD") == revision, "Driver checkout differs from workflow revision")
    require(git("merge-base", SOURCE, revision) == SOURCE, "Driver must descend from the frozen product")
    require(not git("status", "--porcelain"), "Driver checkout is dirty")
    paths = set(git("diff", "--name-only", SOURCE, revision).splitlines())
    expected = install.QUALIFICATION_CHANGED_PATHS | {"scripts/acceptance/signed-stable-140-transfer.py", ".github/workflows/qa-015-signed-transfer.yml"}
    require(paths == expected, "Unapproved difference from the frozen product")
    return {"candidateSource": SOURCE, "driverRevision": revision, "changedPaths": sorted(paths)}


class SignedTransfer(install.Smoke):
    asset = up.Upgrade.asset
    verify_app = up.Upgrade.verify_app
    action_title = staticmethod(up.Upgrade.action_title)
    control = up.Upgrade.control
    tree = up.Upgrade.tree
    node = up.Upgrade.node
    press = up.Upgrade.press

    def __init__(self, args):
        super().__init__(args)
        self.controller = self.work / "native-control"
        self.receipt.update(scope="Exact frozen notarized 140 native file transfer, independent receiving app and normal exit",
                            status="RUNNING", qualificationDriverOverlay=args.overlay,
                            observerSHA256=digest(HERE / "public-000-install-observe.swift"),
                            transferDriverSHA256=digest(Path(__file__)),
                            notTested=["real_music", "screenshots", "browser_attachment",
                                       "permission_denial_and_reauthorization", "website_download", "module_download"])
        self.save()

    def save(self):
        self.write("signed-140-transfer.json", self.receipt)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "No usable hosted runner console")
        result = self.run("gatekeeper", ["/usr/sbin/spctl", "--status"], required=False)
        require(result.returncode == 0 and "assessments enabled" in (result.stdout + result.stderr).decode(errors="replace"),
                "Gatekeeper not enabled")
        draft = self.api("/releases/492277926")
        require(draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"] == SOURCE and draft["tag_name"] == "nearpane-engineering-0.0.19-140-cfe150f",
                "Expected exact unpublished candidate")
        archive = self.asset(draft, 919643577, "Nearpane-0.0.19-140-arm64.zip", ZIP_SHA, 146012671)
        self.app.parent.mkdir(mode=0o700)
        self.run("extract", ["/usr/bin/ditto", "-x", "-k", archive, self.app.parent], timeout=60)
        fact = self.verify_app(self.app, "0.0.19", "140", SOURCE)
        require(fact["executableSHA256"] == EXE_SHA and fact["bundleTreeSHA256"] == TREE_SHA,
                "Frozen candidate changed")
        self.cdhash = fact["cdHash"]
        self.receipt.update(app=str(self.app), executableSHA256=EXE_SHA, identity=fact,
                            archiveSHA256=ZIP_SHA)
        self.catalog = json.loads((self.app / "Contents/Resources/OfficialModules.json").read_text())
        self.receipt["checks"]["frozenNotarizedApp"] = "PASS"
        self.save()
        self.run("compile_native_control", ["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa",
                 "-framework", "ApplicationServices", "-framework", "Carbon",
                 HERE / "stable-maturity/native-control.m", "-o", self.controller], timeout=60)

    def value(self,ident):
        return (self.node(ident) or {}).get("value")

    def wait(self,predicate,reason,seconds=12):
        return up.until(predicate,seconds,reason)

    def go_modules(self):
        if not self.node("main-nav-modules"):
            self.run("open_main_window",["/usr/bin/open",self.app])
        self.press("main-nav-modules")

    def snapshot(self,name):
        try:self.write(name+"-tree.json",self.tree())
        except Exception as e:self.write(name+"-tree-error.json",{"error":str(e)})
        self.run(name+"-screen",["/usr/sbin/screencapture","-x",self.output/(name+".png")],required=False)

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
        first = self.launch("first-launch", require_window=True)
        require(self.runtime_app == self.app, "Expected exact nontranslocated application path")
        self.receipt["checks"]["normalFirstLaunch"] = "PASS"
        self.save()
        try:
            self.native_file_transfer(first)
        except Exception as error:
            self.receipt["primaryFailure"] = str(error)
            self.snapshot("before-failed-scenario-cleanup")
            raise
        finally:
            if self.active_identity is not None:
                try:
                    self.terminate("final-normal-exit")
                    self.receipt["checks"]["normalExitAndWriterRelease"] = "PASS"
                    self.save()
                except Exception as cleanup:
                    self.receipt["cleanupFailure"] = str(cleanup)
                    self.receipt["checks"]["normalExitAndWriterRelease"] = "BLOCKED"
                    self.snapshot("quit-blocked")
                    self.save()
                    if not self.receipt.get("primaryFailure"):
                        raise
        require(self.receipt["checks"].get("actualNativeFileImportExactBytes") == "PASS" and
                self.receipt["checks"].get("nativeRepeatedFileDragAndRejectionRecovery") == "PASS" and
                self.receipt["checks"].get("normalExitAndWriterRelease") == "PASS",
                "Incomplete signed transfer checks")
        self.receipt["status"] = "PASS_SIGNED_NATIVE_FILE_TRANSFER"


def main():
    up.hosted()
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    args.expected_source = SOURCE
    args.overlay = validate_driver()
    smoke = SignedTransfer(args)
    code = 1
    try:
        smoke.execute()
        code = 0
    except Exception as error:
        smoke.receipt.update(status="BLOCKED" if isinstance(error, install.Blocked) else "FAIL", reason=str(error))
    finally:
        smoke.receipt["finishedAt"] = install.now()
        smoke.receipt["decision"] = "HOLD"
        smoke.save()
        print(json.dumps({"status":smoke.receipt["status"], "reason":smoke.receipt.get("reason"),
                          "checks":smoke.receipt["checks"]}, ensure_ascii=False))
    raise SystemExit(code)


if __name__ == "__main__":
    main()
