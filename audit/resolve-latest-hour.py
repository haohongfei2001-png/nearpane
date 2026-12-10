"""Resolve and verify the newest runnable Stable 0.0.10 package for one native GUI session."""
import hashlib, json, os, plistlib, subprocess, zipfile
from pathlib import Path

repo="haohongfei2001-png/nearpane"
def api(path):
    return json.loads(subprocess.check_output(["gh","api","--method","GET","repos/"+repo+"/"+path],timeout=45))
def env(name,value):
    with open(os.environ["GITHUB_ENV"],"a") as out: print(name+"="+str(value),file=out)
def download(args,target):
    with target.open("wb") as out: subprocess.run(args,stdout=out,check=True)

work=Path(os.environ["RUNNER_TEMP"])
archive=work/"nearpane-input.zip"
dest=work/"verified-nearpane"; dest.mkdir()
pr=api("pulls/66")
head=pr["head"]["sha"]
commits=api("pulls/66/commits?per_page=100")
sources=[]
for item in [head]+[entry["sha"] for entry in reversed(commits)]:
    if item not in sources: sources.append(item)
selected=None; source=""
for item in sources:
    name="Nearpane-stable-development-ARM64-"+item
    artifacts=api("actions/artifacts?per_page=100&name="+name)["artifacts"]
    selected=next((a for a in artifacts if a["name"]==name and not a["expired"]
        and a.get("digest","").startswith("sha256:")
        and (a.get("workflow_run") or {}).get("head_sha")==item),None)
    if selected:
        source=item
        break
if not selected: raise RuntimeError("No verifiable 0.0.10 development package for PR #66")
download(["gh","api","--method","GET","repos/"+repo+"/actions/artifacts/"+str(selected["id"])+"/zip"],archive)
outer=hashlib.file_digest(archive.open("rb"),"sha256").hexdigest()
if "sha256:"+outer!=selected["digest"]: raise RuntimeError("Artifact digest mismatch")
inner=work/"candidate.zip"
with zipfile.ZipFile(archive) as z:
    inner.write_bytes(z.read("stable-development/Nearpane-Stable-development-only.zip"))
subprocess.run(["ditto","-x","-k",str(inner),str(dest)],check=True)
app=dest/"Nearpane.app"
if not app.exists(): raise RuntimeError("Package did not contain Nearpane.app")
plist=plistlib.loads((app/"Contents/Info.plist").read_bytes())
build=str(plist.get("CFBundleVersion",""))
identity=(plist.get("NearpaneSourceRevision"),plist.get("CFBundleShortVersionString"),plist.get("NearpaneReleasePreset"))
if not build.isdecimal() or identity!=(source,"0.0.10","0.0.10"):
    raise RuntimeError("Embedded candidate identity mismatch: "+repr(identity))
subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
receipt={
    "pr":66, "prHead":head, "source":source, "sourceGapCommits":sources.index(source),
    "version":"0.0.10", "build":build,
    "packageType":"ad-hoc engineering artifact from newest runnable PR #66 commit",
    "artifact":selected["id"], "artifactDigest":selected["digest"],
    "outerDigest":outer,
    "appZipDigest":hashlib.file_digest(inner.open("rb"),"sha256").hexdigest(),
    "macOS":subprocess.check_output(["sw_vers"],text=True),
    "seconds":3000
}
Path("startup").mkdir(exist_ok=True)
Path("startup/candidate.json").write_text(json.dumps(receipt,indent=2)+"\n")
env("APP",app); env("USAGE_SOURCE",source); env("USAGE_BUILD",build); env("USAGE_SECONDS",receipt["seconds"])
print(json.dumps(receipt))
