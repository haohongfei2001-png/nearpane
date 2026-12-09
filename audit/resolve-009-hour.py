"""Resolve and verify one available Stable 0.0.9 package for one native GUI session."""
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
def download(args,target):
    with target.open("wb") as out:
        subprocess.run(args,stdout=out,check=True)

remaining=(datetime.fromisoformat("2026-12-10T04:22:30+00:00")-datetime.now(timezone.utc)).total_seconds()
env("IN_WINDOW",int(remaining>0))
if remaining<=0:raise SystemExit(0)

work=Path(os.environ["RUNNER_TEMP"])
archive=work/"nearpane-input.zip"
dest=work/"verified-nearpane";dest.mkdir()
pr=api("pulls/64")
head=pr["head"]["sha"]
package_type=""
release_asset=None
selected=None
source=""

# Once the immutable public 0.0.9 Release exists, it is the primary product under
# review. Keep the exact frozen source and byte identity separate from later PR
# documentation and from ad-hoc engineering candidates.
release_source="ef3ba8739587fe2cc17217132878a9bd9b20d6f9"
release_digest="945537c23b0e36e7bace7389e917e7994d7402fb38b953d4b497e2c3942a55d2"
try:
    release=api("releases/tags/nearpane-v0.0.9")
    release_asset=next(a for a in release["assets"] if a["name"]=="Nearpane-0.0.9-129-arm64.zip")
    if release_asset.get("digest") not in (None,"sha256:"+release_digest):
        raise RuntimeError("Public Release API digest disagrees with frozen package receipt")
    download(["gh","api","--method","GET","-H","Accept: application/octet-stream",
              "repos/"+repo+"/releases/assets/"+str(release_asset["id"])],archive)
    outer=hashlib.file_digest(archive.open("rb"),"sha256").hexdigest()
    if outer!=release_digest:raise RuntimeError("Public Release ZIP digest mismatch")
    subprocess.run(["ditto","-x","-k",str(archive),str(dest)],check=True)
    source=release_source
    package_type="Developer ID notarized public Release ZIP"
except (subprocess.CalledProcessError,KeyError,StopIteration,RuntimeError):
    # Before publication, keep the newest PR commit with a verifiable development
    # package. Never call this fallback a signed or public-release result.
    commits=api("pulls/64/commits?per_page=100")
    sources=[]
    for item in [head]+[entry["sha"] for entry in reversed(commits)]+["64d8eb3899f4580a7541ebe9db17239d249f5303"]:
        if item not in sources:sources.append(item)
    for item in sources:
        name="Nearpane-stable-development-ARM64-"+item
        artifacts=api("actions/artifacts?per_page=12&name="+name)["artifacts"]
        selected=next((a for a in artifacts if a["name"]==name and not a["expired"] and a.get("digest","").startswith("sha256:") and (a.get("workflow_run") or {}).get("head_sha")==item),None)
        if selected:
            source=item
            break
    if not selected:raise RuntimeError("No verifiable public Release or 0.0.9 development package")
    download(["gh","api","--method","GET","repos/"+repo+"/actions/artifacts/"+str(selected["id"])+"/zip"],archive)
    outer=hashlib.file_digest(archive.open("rb"),"sha256").hexdigest()
    if "sha256:"+outer!=selected["digest"]:raise RuntimeError("Artifact digest mismatch")
    inner=work/"candidate.zip"
    with zipfile.ZipFile(archive) as z:
        inner.write_bytes(z.read("stable-development/Nearpane-Stable-development-only.zip"))
    subprocess.run(["ditto","-x","-k",str(inner),str(dest)],check=True)
    package_type="ad-hoc engineering artifact"

app=dest/"Nearpane.app"
if not app.exists():raise RuntimeError("Package did not contain Nearpane.app")
plist=plistlib.loads((app/"Contents/Info.plist").read_bytes())
build=str(plist.get("CFBundleVersion",""))
if not build.isdecimal() or (plist.get("NearpaneSourceRevision"),plist.get("CFBundleShortVersionString"),plist.get("NearpaneReleasePreset"))!=(source,"0.0.9","0.0.9"):
    raise RuntimeError("Embedded candidate identity mismatch")
subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
if release_asset:
    subprocess.run(["spctl","--assess","--type","execute","-vv",str(app)],check=True)
app_zip_digest=outer if release_asset else hashlib.file_digest((work/"candidate.zip").open("rb"),"sha256").hexdigest()
receipt={
    "prHead":head,
    "source":source,
    "version":"0.0.9",
    "build":build,
    "packageType":package_type,
    "artifact":None if release_asset else selected["id"],
    "releaseAsset":None if not release_asset else release_asset["id"],
    "releaseTag":None if not release_asset else "nearpane-v0.0.9",
    "outerDigest":outer,
    "appZipDigest":app_zip_digest,
    "macOS":subprocess.check_output(["sw_vers"],text=True),
    "seconds":max(2400,min(3600,int(remaining)))
}
Path("startup").mkdir(exist_ok=True)
Path("startup/candidate.json").write_text(json.dumps(receipt,indent=2)+"\n")
env("APP",app);env("USAGE_SOURCE",source);env("USAGE_BUILD",build);env("USAGE_SECONDS",receipt["seconds"])
print(json.dumps(receipt))
