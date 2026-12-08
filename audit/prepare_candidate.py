#!/usr/bin/env python3
"""Download the named engineering artifact without rebuilding or modifying its app."""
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
    for key, env in (("candidateArtifactID", "CANDIDATE_ARTIFACT_ID"), ("sourceSHA", "CANDIDATE_SOURCE_SHA"),
                     ("version", "CANDIDATE_VERSION"), ("build", "CANDIDATE_BUILD")):
        if os.environ.get(env):
            spec[key] = os.environ[env]
    artifact_id = str(spec["candidateArtifactID"])
    source = spec["sourceSHA"]
    if not artifact_id.isdecimal() or int(artifact_id) <= 0 or not re.fullmatch(r"[0-9a-f]{40}", source):
        raise RuntimeError("Set the exact candidateArtifactID and full sourceSHA before starting this run.")
    version, build = str(spec["version"]), str(spec["build"])
    repository = os.environ["GITHUB_REPOSITORY"]
    api = f"repos/{repository}/actions/artifacts/{artifact_id}"
    metadata = json.loads(subprocess.check_output(["gh", "api", api]))
    if metadata.get("expired") or metadata.get("workflow_run", {}).get("head_sha") != source:
        raise RuntimeError("The artifact is expired or was produced from another source revision.")
    work = Path(tempfile.mkdtemp(prefix="nearpane-native-candidate-", dir=os.environ["RUNNER_TEMP"]))
    outer = work / "artifact.zip"
    with outer.open("wb") as target:
        subprocess.run(["gh", "api", api + "/zip"], stdout=target, check=True)
    outer_hash = hashlib.file_digest(outer.open("rb"), "sha256").hexdigest()
    digest = metadata.get("digest")
    if digest and digest != "sha256:" + outer_hash:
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
        "candidate": spec, "artifactName": metadata["name"], "artifactDigest": digest,
        "artifactSHA256": outer_hash, "archiveSHA256": hashlib.file_digest(archive.open("rb"), "sha256").hexdigest(),
        "host": {key: info.get(key) for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "NearpaneReleasePreset", "NearpaneStageEngineSourceRevision")},
        "macOS": subprocess.check_output(["sw_vers"], text=True).strip(), "machine": platform.machine(),
        "scope": "Original engineering artifact, unchanged bundle and signature. Not a formal release or notarization qualification.",
    }
    (evidence / "candidate.json").write_text(json.dumps(report, indent=2) + "\n")
    with open(os.environ["GITHUB_ENV"], "a") as env:
        for key, value in (("NEARPANE_CANDIDATE_APP", app), ("NEARPANE_EXPECTED_SOURCE", source),
                           ("NEARPANE_CANDIDATE_VERSION", version), ("NEARPANE_CANDIDATE_BUILD", build)):
            env.write(f"{key}={value}\n")
    print(json.dumps({"candidateArtifactID": artifact_id, "sourceSHA": source, "version": version, "build": build}))


if __name__ == "__main__":
    main()
