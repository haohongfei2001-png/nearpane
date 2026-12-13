"""Resolve one fixed Stable host before opening any native windows."""
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import zipfile

REPO = "repos/haohongfei2001-png/nearpane/"
def api(path):
    return json.loads(subprocess.check_output(["gh", "api", REPO + path], timeout=60))

def fetch_bytes(path, target):
    with target.open("wb") as output:
        headers = ["-H", "Accept: application/octet-stream"] if path.startswith("releases/assets/") else []
        subprocess.run(["gh", "api", "--method", "GET", *headers, REPO + path],
                       stdout=output, timeout=240, check=True)

def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()

def verify_hash(path, expected):
    if "sha256:" + digest(path) != expected:
        raise ValueError("Missing or inconsistent SHA-256 for " + path.name)

def export(name, value):
    with open(os.environ["GITHUB_ENV"], "a") as stream:
        print(f"{name}={value}", file=stream)

def version_key(version):
    return tuple(map(int, version.split(".")))

# Only run reviewed qualifiers from immutable revisions. The untrusted PR
# checkout must never supply executable verification logic to the resolver.
MODULE_QUALIFIERS = {
    "0.0.13": ("aef61ee25f39d7415de7da589e671648bda5d755", 143),
    "0.0.14": ("562fafec59eedb2e6997e1608dadb5d38da97713", 153),
}

def qualify_modules(archive, artifact, sha, directory, version):
    # Both qualifiers bind the original signed module fixtures to published bytes.
    revision, _ = MODULE_QUALIFIERS[version]
    directory = directory / revision
    script = "scripts/acceptance/qualify-development-artifact.py"
    record = "docs/release/0.0.12/UPDATE-RELEASE.json"
    for path in (script, record):
        target = directory / path
        if not target.exists():
            blob = api(f"contents/{path}?ref={revision}")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(base64.b64decode(blob["content"]))
    result = subprocess.run(
        ["python3", "-I", str(directory / script), str(archive), "--source", sha,
         "--artifact-sha256", artifact["digest"]],
        capture_output=True, text=True, timeout=90, env={"PATH": os.environ["PATH"]})
    if result.returncode:
        print("Module qualification failed:", artifact["id"], result.stderr[-500:], flush=True)
        return None
    receipt = json.loads(result.stdout)
    if receipt["status"] != "PASS" or receipt["sourceRevision"] != sha or receipt["version"] != version:
        raise ValueError("Unmatched module qualification")
    return receipt

base = Path(os.environ["RUNNER_TEMP"])
archive = base / "nearpane-input.zip"
inner = base / "candidate.zip"
destination = base / "verified-nearpane"
destination.mkdir()
releases = api("releases?per_page=100")
hosts = {}
for release in releases:
    match = re.fullmatch(r"nearpane-v(\d+\.\d+\.\d+)", release["tag_name"])
    if match and not release["draft"] and not release["prerelease"]:
        hosts[match[1]] = release
prs = {}
for pr in api("pulls?state=open&base=main&per_page=100"):
    match = re.search(r"\bStable\s+v?(\d+\.\d+\.\d+)\b", pr["title"], re.I)
    if match and not re.search(r"\bBeta\b", pr["title"], re.I) and pr["head"]["repo"]["full_name"] == REPO[6:-1]:
        prs[match[1]] = pr
versions = sorted((set(hosts) | set(prs)), key=version_key, reverse=True)
receipt = {}
source = None
for version in versions:
    if version_key(version) < (0, 0, 10):
        break
    if version in hosts:
        release = hosts[version]
        asset = next(a for a in release["assets"] if re.fullmatch(
            rf"Nearpane-{re.escape(version)}-[0-9]+-arm64\.zip", a["name"]))
        fetch_bytes(f"releases/assets/{asset['id']}", inner)
        verify_hash(inner, asset["digest"])
        source = api("commits/" + release["tag_name"])["sha"]
        receipt.update(packageType="public Stable host", tag=release["tag_name"],
                       releaseId=release["id"], assetId=asset["id"], assetName=asset["name"],
                       assetDigest=asset["digest"])
        break
    pr = prs[version]
    # If the list omits a known draft, try its exact read endpoint before choosing an ad-hoc ZIP.
    known_draft = {"c53f2ddff116e2a627b7f507744a5fa3411d6da8": 478651752, "10881c657995782997c350181551a5cf0bfa1a27": 477553242}.get(pr["head"]["sha"])
    if known_draft and not any(r["id"] == known_draft for r in releases):
        result = subprocess.run(["gh", "api", REPO + f"releases/{known_draft}"],
                                capture_output=True, text=True, timeout=60)
        if result.returncode == 0:
            releases.append(json.loads(result.stdout))
        else:
            receipt["privateCandidateRead"] = {"releaseId": known_draft,
                                               "error": result.stderr.strip()[:200]}
    # Use the frozen notarized original when this PR head has a qualified private candidate.
    signed = next((r for r in releases if r["draft"] and r["prerelease"]
                   and r["target_commitish"] == pr["head"]["sha"]
                   and re.fullmatch(rf"nearpane-engineering-{re.escape(version)}-\d+-[0-9a-f]+", r["tag_name"])
                   and (any(a["name"] == "notarization-receipts.zip" for a in r["assets"])
                        or (r["id"] == 478651752 and version == "0.0.12" and
                            r["target_commitish"] == "c53f2ddff116e2a627b7f507744a5fa3411d6da8" and
                            any(a["id"] == 866625294 and a["name"] == "Nearpane-0.0.12-132-arm64.zip"
                                and a["digest"] == "sha256:0200a0f16e05b99e422ebe9608ad5c0ae4f591b60e8f0dd53e7cc9e630ccb76d"
                                for a in r["assets"])))), None)
    if signed:
        asset = next(a for a in signed["assets"] if re.fullmatch(
            rf"Nearpane-{re.escape(version)}-\d+-arm64\.zip", a["name"]))
        fetch_bytes(f"releases/assets/{asset['id']}", inner)
        verify_hash(inner, asset["digest"])
        if signed["id"] == 478651752:
            verify_hash(inner, "sha256:0200a0f16e05b99e422ebe9608ad5c0ae4f591b60e8f0dd53e7cc9e630ccb76d")
        source = pr["head"]["sha"]
        receipt.update(packageType="notarized private candidate", pr=pr["number"], prHead=source,
                       tag=signed["tag_name"], releaseId=signed["id"], assetId=asset["id"],
                       assetName=asset["name"], assetDigest=asset["digest"])
        break
    branch = pr["head"]["ref"]
    from urllib.parse import quote
    runs = api("actions/runs?per_page=100&status=completed&branch=" + quote(branch, safe=""))["workflow_runs"]
    head = pr["head"]["sha"]
    eligible = []
    distances = {head: 0}
    for run in runs:
        sha = run["head_sha"]
        if run["name"] not in ("Stable development", "Nearpane public candidate"):
            continue
        if sha not in distances:
            comparison = api(f"compare/{sha}...{head}?per_page=1")
            distances[sha] = comparison["ahead_by"] if comparison["status"] == "ahead" and comparison["behind_by"] == 0 else None
        if distances[sha] is not None:
            eligible.append(run)
    eligible.sort(key=lambda r:r["created_at"], reverse=True)
    eligible.sort(key=lambda r:distances[r["head_sha"]])
    # Prefer the nearest runnable revision. At the same revision the verified
    # module package supports real music and screenshots, unlike the unsigned
    # module payloads in the general engineering archive. Never retry a rejected
    # module package as an unchecked fallback.
    choices = []
    for run in eligible:
        verify_modules = version in MODULE_QUALIFIERS and run["name"] == "Stable development"
        if verify_modules and (run["conclusion"] != "success"
                              or run["run_number"] < MODULE_QUALIFIERS[version][1]):
            continue
        choices.append((run, verify_modules))
    choices.sort(key=lambda pair: (distances[pair[0]["head_sha"]], not pair[1]))
    for run, verify_modules in choices:
        release_profile = run["name"] == "Nearpane public candidate"
        if release_profile and run["conclusion"] != "success":
            continue
        # A later GUI check can fail after successful packaging. In that case
        # require evidence that both assembly and archival actually succeeded.
        if run["conclusion"] != "success":
            jobs = api(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs")["jobs"]
            required = {"Assemble the Stable preset for isolated native use",
                        "Preserve scoped diagnostics and development candidate"}
            if not any(required <= {step["name"] for step in job.get("steps", [])
                                    if step["conclusion"] == "success"} for job in jobs):
                continue
        sha = run["head_sha"]
        name = "Nearpane-stable-development-ARM64-" + sha
        artifact = next((a for a in api(f"actions/runs/{run['id']}/artifacts")["artifacts"]
                         if not a["expired"] and (a["name"] == name if not release_profile else
                             re.fullmatch(rf"Nearpane-{re.escape(version)}-[0-9]+-engineering-only", a["name"]))), None)
        if not artifact:
            continue
        fetch_bytes(f"actions/artifacts/{artifact['id']}/zip", archive)
        verify_hash(archive, artifact["digest"])
        qualification = None
        if verify_modules:
            qualification = qualify_modules(archive, artifact, sha, base / "module-qualification", version)
            if not qualification:
                continue
        with zipfile.ZipFile(archive) as bundle:
            member = "stable-development/Nearpane-Stable-development-only.zip"
            if release_profile:
                build_number = artifact["name"].split("-")[-3]
                prefix = f"public-{version}-{build_number}/"
                filename = f"Nearpane-{version}-{build_number}-arm64.zip"
                member = prefix + filename
                checks = bundle.read(prefix + "SHA256SUMS").decode().splitlines()
                inner_hashes = [line.split()[0] for line in checks if line.split()[1:] == [filename]]
                if len(inner_hashes) != 1:
                    raise ValueError("Candidate lacks a unique application ZIP checksum")
            if member not in bundle.namelist():
                continue
            inner.write_bytes(bundle.read(member))
        if release_profile:
            verify_hash(inner, "sha256:" + inner_hashes[0])
        with zipfile.ZipFile(inner) as app_archive:
            info = next((path for path in app_archive.namelist()
                         if path.endswith("Nearpane.app/Contents/Info.plist") and "__MACOSX/" not in path), None)
            if not info:
                continue
            metadata = plistlib.loads(app_archive.read(info))
            if (metadata.get("NearpaneSourceRevision") != sha or metadata.get("NearpaneReleasePreset") != version
                    or metadata.get("CFBundleShortVersionString") != version):
                continue
        source = sha
        if qualification:
            if digest(inner) != qualification["appZipSHA256"]:
                raise ValueError("Selected ZIP differs from the module-qualified ZIP")
            receipt["moduleQualification"] = qualification
        receipt.update(packageType="engineering candidate", producerWorkflow=run["name"], archiveMember=member, pr=pr["number"], prHead=pr["head"]["sha"],
                       sourceGapCommits=distances[sha], workflowConclusion=run["conclusion"], artifact=artifact["id"],
                       artifactDigest=artifact["digest"], outerDigest=digest(archive), producer=run["id"])
        break
    if source:
        break
else:
    raise RuntimeError("No Stable release or development PR")
if not receipt.get("packageType"):
    raise RuntimeError("No verified runnable Stable package at or above 0.0.10")
subprocess.run(["ditto", "-x", "-k", str(inner), str(destination)], check=True)
app = next(p for p in destination.rglob("Nearpane.app") if "Contents" not in p.relative_to(destination).parts)
plist = plistlib.loads((app/"Contents/Info.plist").read_bytes())
build = str(plist["CFBundleVersion"])
revision = plist["NearpaneSourceRevision"]
if (not build.isdecimal() or not re.fullmatch(r"[a-f0-9]{40}", revision)
    or (source is not None and revision != source)
    or plist["CFBundleShortVersionString"] != version or plist["NearpaneReleasePreset"] != version):
    raise RuntimeError("Bundle does not match resolved identity")
subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)
signature = subprocess.check_output(["codesign","-dv","--verbose=4",str(app)],stderr=subprocess.STDOUT,text=True)
if receipt["packageType"] in ("public Stable host", "notarized private candidate"):
    if receipt["assetName"] != f"Nearpane-{version}-{build}-arm64.zip":
        raise RuntimeError("Public asset build mismatch")
    assessment = subprocess.run(["spctl","--assess","--type","execute","--verbose=4",str(app)],
                                capture_output=True,text=True)
    receipt["gatekeeper"] = assessment.stderr.strip()
    if assessment.returncode or "Notarized Developer ID" not in assessment.stderr or "TeamIdentifier=ZB9D4T66QB" not in signature:
        raise RuntimeError("Public package publisher/notarization unverified")
receipt.update(source=revision, version=version, build=build, appZipDigest=digest(inner),
               signature=[s for s in signature.splitlines() if s.startswith(("Authority=","Signature=","TeamIdentifier=","CDHash="))],
               macOS=subprocess.check_output(["sw_vers"],text=True), architecture=subprocess.check_output(["uname","-m"],text=True).strip())
Path("startup").mkdir(exist_ok=True)
Path("startup/candidate.json").write_text(json.dumps(receipt,indent=2)+"\n")
for name, value in dict(APP=app,USAGE_SOURCE=revision,USAGE_BUILD=build,USAGE_VERSION=version).items():
    export(name,value)
print(json.dumps(receipt))
