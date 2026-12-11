#!/usr/bin/env python3
"""Real Music transport and lyric observations for the exact notarized 131; disposable hosted Mac only."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("private_upgrade", HERE/"private-upgrade-smoke.py")
up = importlib.util.module_from_spec(spec); spec.loader.exec_module(up)
install = up.install
SOURCE = "10881c657995782997c350181551a5cf0bfa1a27"
ZIP_SHA = "63483e378f48d68f44ce7416a5f3cfdc5bdb8fc4a9eab69c3330bfd8e3ba3080"
EXE_SHA = "909e90aef14348a23802b8be78947195cf7d5f2d5a39fdc757cc1358e364ce79"
TREE_SHA = "29666e12b5a1ade12d41502fe59aec9abd041877a5e4c5560b43f6edf75565e7"
require = install.require


class SignedMusic(install.Smoke):
    asset = up.Upgrade.asset
    verify_app = up.Upgrade.verify_app

    def save(self):
        self.write("signed-131-music.json", self.receipt)

    def execute(self):
        self.preflight()
        require(self.console_ready, "No usable hosted runner console")
        gate = self.run("gatekeeper", ["/usr/sbin/spctl", "--status"], required=False)
        require(gate.returncode == 0 and "assessments enabled" in (gate.stdout+gate.stderr).decode(errors="replace"),
                "Gatekeeper is not enabled")
        draft = self.api("/releases/477553242")
        require(draft["draft"] is True and draft["prerelease"] is True and draft["published_at"] is None and
                draft["target_commitish"] == SOURCE and draft["tag_name"] == "nearpane-engineering-0.0.11-131-10881c6",
                "Unexpected candidate draft")
        archive = self.asset(draft, 863198557, up.TARGET_NAME, ZIP_SHA, 26257570)
        self.app.parent.mkdir(mode=0o700)
        self.run("extract", ["/usr/bin/ditto","-x","-k",archive,self.app.parent], timeout=60)
        fact = self.verify_app(self.app, "0.0.11", "131", SOURCE)
        require(fact["executableSHA256"] == EXE_SHA and fact["bundleTreeSHA256"] == TREE_SHA, "Frozen candidate changed")
        self.cdhash = fact["cdHash"]
        self.receipt.update(app=str(self.app), executableSHA256=EXE_SHA, identity=fact)
        self.catalog = json.loads((self.app/"Contents/Resources/OfficialModules.json").read_text())
        self.receipt["checks"]["exactSignedApp"] = "PASS"
        self.save()
        self.launch("first-launch", require_window=True)
        require(self.runtime_app == self.app, "Expected exact normal signed application")
        self.receipt["checks"]["normalFirstLaunch"] = "PASS"
        self.save()
        try:
            with (self.output/"music-driver.log").open("w") as log:
                env={k:v for k,v in os.environ.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")}
                code = subprocess.run([sys.executable, str(self.args.audit/"music_use.py"),
                    str(self.app), str(self.output/"music"), "--expected-source", SOURCE,
                    "--version", "0.0.11", "--build", "131", "--lyrics"], env=env, stdout=log,
                    stderr=subprocess.STDOUT, timeout=300).returncode
            raw = json.loads((self.output/"music/receipt.json").read_text())
            self.receipt["music"]={"driverExit":code, "status":raw.get("status"),"reason":raw.get("reason"),"checks":raw.get("checks",{})}
            require(raw.get("host",{}).get("executableSHA256")==EXE_SHA, "Music driver observed different host")
            self.receipt["checks"]["actualMusicBusiness"] = "PASS" if code==0 and raw.get("status")=="COMPLETED" and all(raw.get("checks",{}).values()) else "PARTIAL_OR_BLOCKED"
            self.save()
        finally:
            self.terminate("normal-final-exit")
            self.receipt["checks"]["normalExitAndWriterRelease"] = "PASS"
            self.save()
        self.receipt["status"]="PASS_SIGNED_MUSIC" if all(x=="PASS" for x in self.receipt["checks"].values()) else "PARTIAL_OR_BLOCKED"


def main():
    up.hosted()
    p=argparse.ArgumentParser()
    p.add_argument("--audit",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args();a.expected_source=SOURCE
    s=SignedMusic(a);code=1
    try:
        s.execute();code=0 if s.receipt["status"]=="PASS_SIGNED_MUSIC" else 2
    except Exception as e:
        s.receipt.update(status="BLOCKED" if isinstance(e,install.Blocked) else "FAIL",reason=str(e))
    finally:
        s.receipt.update(finishedAt=install.now(),decision="HOLD")
        s.save()
        print(json.dumps({"status":s.receipt["status"],"reason":s.receipt.get("reason"),"music":s.receipt.get("music"),"checks":s.receipt["checks"]},ensure_ascii=False))
    raise SystemExit(code)

if __name__=="__main__":main()
