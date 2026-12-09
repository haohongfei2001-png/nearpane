"""Resolve and verify one available Stable 0.0.9 artifact for one native GUI session."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import zipfile

repo="haohongfei2001-png/nearpane"
def api(path):
    return json.loads(subprocess.check_output(["gh","api","--method","GET","repos/"+repo+"/"+path],timeout=40))
def env(name,value):
    with open(os.environ["GITHUB_ENV"],"a") as out:print(name+"="+str(value),file=out)

remaining=(datetime.fromisoformat("2026-12-10T04:22:30+00:00")-datetime.now(timezone.utc)).total_seconds()
env("IN_WINDOW",int(remaining>0))
if remaining<=0:raise SystemExit(0)
selected=None
pr=api("pulls/64")
head=pr["head"]["sha"]
# Choose the newest PR commit that already has a verifiable packaged application.
# A newly pushed head may still be building (or an independent check may fail after
# the package was uploaded); neither case should send the next hour back to the
# oldest known candidate while a newer runnable package is available.
commits=api("pulls/64/commits?per_page=100")
sources=[]
for source in [head]+[item["sha"] for item in reversed(commits)]+["64d8eb3899f4580a7541ebe9db17239d249f5303"]:
    if source not in sources:sources.append(source)
for source in sources:
    name="Nearpane-stable-development-ARM64-"+source
    artifacts=api("actions/artifacts?per_page=12&name="+name)["artifacts"]
    selected=next((a for a in artifacts if a["name"]==name and not a["expired"] and a.get("digest","").startswith("sha256:") and (a.get("workflow_run") or {}).get("head_sha")==source),None)
    if selected:break
if not selected:raise RuntimeError("No verifiable 0.0.9 build for the observed PR history")
work=Path(os.environ["RUNNER_TEMP"])
archive=work/"nearpane-input.zip"
with archive.open("wb") as target:
    subprocess.run(["gh","api","--method","GET","repos/"+repo+"/actions/artifacts/"+str(selected["id"])+"/zip"],stdout=target,check=True)
outer=hashlib.file_digest(archive.open("rb"),"sha256").hexdigest()
if "sha256:"+outer!=selected["digest"]:raise RuntimeError("Artifact digest mismatch")
inner=work/"candidate.zip"
with zipfile.ZipFile(archive) as z:
    inner.write_bytes(z.read("stable-development/Nearpane-Stable-development-only.zip"))
dest=work/"verified-nearpane";dest.mkdir()
subprocess.run(["ditto","-x","-k",str(inner),str(dest)],check=True)
app=dest/"Nearpane.app"
plist=plistlib.loads((app/"Contents/Info.plist").read_bytes())
build=str(plist.get("CFBundleVersion",""))
if not build.isdecimal() or (plist.get("NearpaneSourceRevision"),plist.get("CFBundleShortVersionString"),plist.get("NearpaneReleasePreset"))!=(source,"0.0.9","0.0.9"):
    raise RuntimeError("Embedded candidate identity mismatch")
receipt={"prHead":head,"source":source,"version":"0.0.9","build":build,"artifact":selected["id"],"outerDigest":outer,"appZipDigest":hashlib.file_digest(inner.open("rb"),"sha256").hexdigest(),"macOS":subprocess.check_output(["sw_vers"],text=True),"seconds":max(2400,min(3600,int(remaining)))}
Path("startup").mkdir(exist_ok=True)
Path("startup/candidate.json").write_text(json.dumps(receipt,indent=2)+"\n")
env("APP",app);env("USAGE_SOURCE",source);env("USAGE_BUILD",build);env("USAGE_SECONDS",receipt["seconds"])
print(json.dumps(receipt))
