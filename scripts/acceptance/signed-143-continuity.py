#!/usr/bin/env python3
"""Isolated signed 143 exit and note/configuration rollback checks. No publication."""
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

SOURCE = "5ecb8d326ba75dd38e5a5fded5836beb21ffce99"
ZIP_SHA = "e203d4567fa60b995e755904d22983aa5cf3ac2d8381384eb2a3c37c89880781"
EXE_SHA = "ee3bffd0f506dca1d6a667a63546cbb5938f4eaaba93353f6255aff4b3acc9e0"
TREE_SHA = "560c3cef71e38f3e1429f0760130194f5d9ca39e9c646cbeb66333df538c3793"
require, digest = install.require, install.digest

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
        self.receipt.update(scope="Exact frozen notarized 143 continuity and normal exit",
                            status="RUNNING", qualificationDriverOverlay=args.overlay,
                            observerSHA256=digest(HERE / "public-000-install-observe.swift"),
                            transferDriverSHA256=digest(Path(__file__)),
                            notTested=["real_music", "screenshots", "browser_attachment",
                                       "permission_denial_and_reauthorization", "website_download", "module_download"])
        self.save()

    def save(self):
        self.write("continuity.json", self.receipt)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "No usable hosted runner console")
        result = self.run("gatekeeper", ["/usr/sbin/spctl", "--status"], required=False)
        require(result.returncode == 0 and "assessments enabled" in (result.stdout + result.stderr).decode(errors="replace"),
                "Gatekeeper not enabled")
        draft = self.api("/releases/498115220")
        require(draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"] == SOURCE and draft["tag_name"] == "nearpane-engineering-0.0.21-143-5ecb8d3",
                "Expected exact unpublished candidate")
        archive = self.asset(draft, 944988463, "Nearpane-0.0.21-143-arm64.zip", ZIP_SHA, 188659628)
        self.app.parent.mkdir(mode=0o700)
        self.run("extract", ["/usr/bin/ditto", "-x", "-k", archive, self.app.parent], timeout=60)
        fact = self.verify_app(self.app, "0.0.21", "143", SOURCE)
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


    notebook = up.Upgrade.notebook
    write_note = up.Upgrade.write_note

    def scenario(self,label,arguments,env=None,timeout=240):
        with (self.output/(label+".log")).open("w") as f:
            try:
                code=subprocess.run([str(x) for x in arguments],env={k:v for k,v in {**os.environ,**(env or {})}.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")},
                                    stdout=f,stderr=subprocess.STDOUT,timeout=timeout).returncode
            except subprocess.TimeoutExpired:code=124
        self.receipt.setdefault("scenarios",{})[label]={"exit":code}
        self.save();print(label,code,flush=True)


class Roundtrip(SignedTransfer):
    """Run on a clean hosted user only. No customer profile ever enters these tests."""
    def profile(self):
        if not hasattr(self, "baseline"):
            return super().profile()
        root = self.support / "Nearpane Alpha Profiles"
        active = self.read_json(root/"profile-index.json")["active"]
        require(active == self.baseline["active"], "Profile generation changed")
        cfg = self.read_json(root/"generations"/active/"Nearpane/host-configuration.json")
        choices = sorted(cfg["modules"], key=lambda x:x["id"])
        require(choices == self.baseline["moduleChoices"], "Stored module choices changed")
        return {"root":str(root), "active":active, "moduleChoices":choices}

    def execute(self):
        self.prepare()
        self.receipt.update(scope="Isolated 143-141-143 note and preferences roundtrip",
                            notTested=["tasks","screenshot index","profile from a customer"])
        self.baseline=self.launch("start-143",require_window=True)
        self.write_note()
        self.terminate("commit-143")
        gen=Path(self.baseline["root"])/"generations"/self.baseline["active"]/"Nearpane"
        notebook=gen/"sidebar-notebook.json"
        config=gen/"host-configuration.json"
        require(notebook.is_file() and up.MARKER.encode() in notebook.read_bytes(),"Missing synthetic note")
        before=(digest(notebook),self.read_json(config))
        self.receipt["beforeNoteSHA256"]=before[0]
        self.save()
        marker=up.MARKER
        up.select_baseline("141")
        old=self.api("/releases/tags/"+up.BASE_TAG)
        require(old["tag_name"]==up.BASE_TAG and not old["draft"] and not old["prerelease"] and old["published_at"]
                and old["target_commitish"]==up.BASE_SOURCE,"Wrong stable version")
        arch=self.asset(old,up.BASE_ASSET,up.BASE_NAME,up.BASE_SHA,up.BASE_BYTES)
        other=self.work/"stable-only"
        other.mkdir(mode=0o700)
        self.run("extract-141",["/usr/bin/ditto","-x","-k",arch,other],timeout=60)
        baseline=other/"Nearpane.app"
        original=self.app
        saved=self.work/"saved-143.app"
        for build,v,source,app,exe in [("141",up.BASE_VERSION,up.BASE_SOURCE,baseline,up.BASE_EXE),
                                        ("143","0.0.21",SOURCE,original,EXE_SHA)]:
            require(not self.active_identity and not self.writer_held(), "App still writing")
            if build=="141":
                original.rename(saved)
                baseline.rename(original)
            else:
                original.rename(baseline)
                saved.rename(original)
            app=original
            fact=self.verify_app(app,v,build,source)
            require(fact["executableSHA256"]==exe,"App changed on disk")
            self.app=app
            self.receipt["executableSHA256"]=exe
            self.runtime_app=None
            self.cdhash=fact["cdHash"]
            self.args.expected_source=source
            self.version=install.VERSION=v
            self.build=install.BUILD=build
            self.catalog=json.loads((self.app/"Contents/Resources/OfficialModules.json").read_bytes())
            self.launch("normal-return-"+build,require_window=False)
            require(self.runtime_app==self.app,"Unexpected launch path")
            self.notebook()
            require(marker in self.node("notebook-editor-document").get("value",""),"Editor text lost")
            self.terminate("normal-exit-"+build)
            after=(digest(notebook),self.read_json(config))
            self.receipt["after"+build+"NoteSHA256"]=after[0]
            self.receipt["changedConfigKeys"+build]=sorted(k for k in set(before[1])|set(after[1]) if before[1].get(k)!=after[1].get(k))
            self.save()
            require(before==after,"Notebook bytes or settings changed")
            self.receipt["checks"]["preservedNoteAndSettings"+build]="PASS"
            self.save()



def main():
    up.hosted()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--mode", choices=["roundtrip", "boundary"], required=True)
    args = parser.parse_args()
    def git(*a):
        return subprocess.check_output(["git",*a],text=True,timeout=20).strip()
    check = os.environ["GITHUB_SHA"]
    require(git("rev-parse","HEAD")==check and git("merge-base",SOURCE,check)==SOURCE and not git("status","--porcelain"),"Driver checkout changed")
    allowed = {"scripts/acceptance/signed-143-continuity.py",".github/workflows/qa-021-continuity.yml"}
    require(set(git("diff","--name-only",SOURCE,check).splitlines())==allowed,"Non-test change")
    args.overlay={"candidateSource":SOURCE,"verifierRevision":check,"changedPaths":sorted(allowed)}
    args.expected_source=SOURCE
    smoke=Roundtrip(args) if args.mode=="roundtrip" else SignedTransfer(args)
    try:
        if args.mode=="roundtrip":
            smoke.execute()
        else:
            smoke.prepare()
            smoke.receipt.update(scope="Ordinary window boundary, stop and exit without restoring other apps")
            smoke.scenario("boundary",["python3","-B",HERE/"public-boundary-107.py",smoke.app,
                "--version","0.0.21","--build","143","--expected-source",SOURCE,"--temporarily-hide-other-apps",
                "--output",smoke.output/"boundary"],timeout=420)
            require(smoke.receipt["scenarios"]["boundary"]["exit"] == 0, "Ordinary boundary did not complete")
            smoke.receipt["checks"]["ordinaryBoundaryNoRestore"]=json.loads((smoke.output/"boundary/receipt.json").read_text())["status"]
        require(all(v=="PASS" for v in smoke.receipt["checks"].values()),"Incomplete signed check")
        smoke.receipt["status"]="PASS"
    except Exception as e:
        smoke.receipt.update(status="FAIL_OR_BLOCKED",reason=str(e))
        raise
    finally:
        smoke.receipt["finishedAt"]=install.now()
        smoke.save()
        print(json.dumps({k:smoke.receipt.get(k) for k in ("status","checks","reason")}))
if __name__=="__main__": main()
