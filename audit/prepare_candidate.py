"""Download and verify an exact unpublished signed candidate for native QA."""
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import tempfile
import zipfile


def main():
    if platform.system() != "Darwin" or platform.machine() != "arm64" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Use a disposable Apple Silicon macOS Actions runner.")
    spec = json.loads(Path(__file__).with_name("candidate.json").read_text())
    for key, env in (("candidateArtifactID", "CANDIDATE_ARTIFACT_ID"),
                     ("sourceSHA", "CANDIDATE_SOURCE_SHA"),
                     ("version", "CANDIDATE_VERSION"),
                     ("build", "CANDIDATE_BUILD")):
        if os.environ.get(env):
            spec[key] = os.environ[env]
    source = spec["sourceSHA"]
    if not re.fullmatch(r"[0-9a-f]{40}", source):
        raise RuntimeError("The candidate sourceSHA must be a full 40-character commit.")
    version, build = str(spec["version"]), str(spec["build"])
    repository = os.environ["GITHUB_REPOSITORY"]
    work = Path(tempfile.mkdtemp(prefix="nearpane-native-candidate-", dir=os.environ["RUNNER_TEMP"]))
    release_tag = spec.get("releaseTag")
    release_id = int(spec.get("releaseID", 0) or 0)
    release_asset_name = spec.get("releaseAssetName")
    release_asset_id = int(spec.get("releaseAssetID", 0) or 0)
    if release_id > 0 and release_asset_id > 0 and release_asset_name:
        release = json.loads(subprocess.check_output(
            ["gh", "api", f"repos/{repository}/releases/{release_id}"], text=True))
        if (not release.get("draft") or release.get("target_commitish") != source
                or release.get("tag_name") != release_tag):
            raise RuntimeError("The signed audit asset must belong to the pinned unpublished draft for the exact source commit.")
        assets = [asset for asset in release.get("assets", [])
                  if asset.get("id") == release_asset_id and asset.get("name") == release_asset_name]
        if len(assets) != 1:
            raise RuntimeError("Expected exactly one pinned signed candidate release asset.")
        asset = assets[0]
        expected_asset_sha = spec.get("releaseAssetSHA256")
        if expected_asset_sha and asset.get("digest") and asset["digest"] != "sha256:" + expected_asset_sha:
            raise RuntimeError("The draft release asset metadata does not match candidate.json.")
        archive = work / release_asset_name
        with archive.open("wb") as target:
            subprocess.run([
                "gh", "api", f"repos/{repository}/releases/assets/{release_asset_id}",
                "-H", "Accept: application/octet-stream"
            ], stdout=target, check=True)
        archive_sha = hashlib.file_digest(archive.open("rb"), "sha256").hexdigest()
        if expected_asset_sha and archive_sha != expected_asset_sha:
            raise RuntimeError("The downloaded signed candidate does not match its pinned SHA-256.")
        if asset.get("digest") and asset["digest"] != "sha256:" + archive_sha:
            raise RuntimeError("The downloaded signed candidate does not match GitHub's recorded digest.")
        artifact_name = release["name"]
        artifact_digest = asset.get("digest")
        artifact_id = release_id
    else:
        artifact_id = str(spec.get("candidateArtifactID", ""))
        if not artifact_id.isdecimal() or int(artifact_id) <= 0:
            raise RuntimeError("Set candidateArtifactID or provide a pinned draft release asset.")
        api = f"repos/{repository}/actions/artifacts/{artifact_id}"
        metadata = json.loads(subprocess.check_output(["gh", "api", api], text=True))
        if metadata.get("expired") or metadata.get("workflow_run", {}).get("head_sha") != source:
            raise RuntimeError("The artifact is expired or was produced from another source revision.")
        outer = work / "artifact.zip"
        with outer.open("wb") as target:
            subprocess.run(["gh", "api", api + "/zip"], stdout=target, check=True)
        archive_sha = hashlib.file_digest(outer.open("rb"), "sha256").hexdigest()
        artifact_digest = metadata.get("digest")
        if artifact_digest and artifact_digest != "sha256:" + archive_sha:
            raise RuntimeError("The downloaded artifact does not match GitHub's recorded digest.")
        unpacked = work / "artifact"
        with zipfile.ZipFile(outer) as package:
            package.extractall(unpacked)
        archives = list(unpacked.rglob("Nearpane-Stable-development-only.zip"))
        if not archives:
            archives = list(unpacked.rglob(f"Nearpane-{version}-{build}-arm64*.zip"))
        if len(archives) != 1:
            raise RuntimeError("Expected one original Stable engineering app ZIP in the artifact.")
        archive = archives[0]
        artifact_name = metadata["name"]
    installed = work / "installed"
    installed.mkdir()
    subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), str(installed)], check=True)
    apps = list(installed.rglob("Nearpane.app"))
    if len(apps) != 1:
        raise RuntimeError("Expected one Nearpane app in the original candidate ZIP.")
    app = apps[0]
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    identity = (info.get("CFBundleShortVersionString"), str(info.get("CFBundleVersion")),
                info.get("NearpaneReleasePreset"), info.get("NearpaneStageEngineSourceRevision"))
    if identity != (version, build, version, source):
        raise RuntimeError("The embedded app identity does not match the requested Stable candidate.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    evidence = Path("evidence")
    evidence.mkdir(exist_ok=True)
    report = {
        "candidate": spec, "artifactName": artifact_name, "artifactID": artifact_id,
        "artifactDigest": artifact_digest, "artifactSHA256": archive_sha,
        "archiveSHA256": hashlib.file_digest(archive.open("rb"), "sha256").hexdigest(),
        "host": {key: info.get(key) for key in ("CFBundleIdentifier", "CFBundleShortVersionString",
                "CFBundleVersion", "NearpaneReleasePreset", "NearpaneStageEngineSourceRevision")},
        "macOS": subprocess.check_output(["sw_vers"], text=True).strip(), "machine": platform.machine(),
        "scope": "Original Developer ID signed engineering candidate, unchanged bundle and signature. Not a formal release or notarization qualification.",
    }
    (evidence / "candidate.json").write_text(json.dumps(report, indent=2) + "\n")
    with open(os.environ["GITHUB_ENV"], "a") as env:
        for key, value in (("NEARPANE_CANDIDATE_APP", app), ("NEARPANE_EXPECTED_SOURCE", source),
                           ("NEARPANE_CANDIDATE_VERSION", version), ("NEARPANE_CANDIDATE_BUILD", build)):
            env.write(f"{key}={value}\n")
    print(json.dumps({"releaseTag": release_tag, "asset": release_asset_name,
                      "artifactID": artifact_id, "sourceSHA": source, "version": version, "build": build}))


if __name__ == "__main__":
    main()
