#!/usr/bin/env python3
"""Read only a run-bound, ad-hoc 137 package; never install or re-sign it."""
import hashlib
import io
import json
import plistlib
import re
import sys
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

MAX_ARCHIVE = 200 * 1024 * 1024
VERSION, BUILD = "0.0.16", 137
APP = "Nearpane.app/Contents/"
ZIP = f"Nearpane-{VERSION}-{BUILD}-arm64.zip"

def require(condition, message):
    if not condition:
        raise ValueError(message)

def sha(value):
    return hashlib.sha256(value).hexdigest()

def unique_member(archive, basename):
    matches = [n for n in archive.namelist() if PurePosixPath(n).name == basename]
    require(len(matches) == 1, f"Expected a unique {basename}")
    return matches[0]

def member(archive, name, limit=MAX_ARCHIVE):
    require(archive.namelist().count(name) == 1, f"Missing or duplicate {name}")
    entry = archive.getinfo(name)
    require(0 < entry.file_size <= limit, f"Unexpected size for {name}")
    return archive.read(entry)

def qualify(path, source, digest):
    require(re.fullmatch(r"[0-9a-f]{40}", source), "Malformed expected source")
    require(re.fullmatch(r"sha256:[0-9a-f]{64}", digest), "Missing Actions digest")
    require(0 < path.stat().st_size <= MAX_ARCHIVE, "Unexpected outer archive size")
    raw = path.read_bytes()
    require(f"sha256:{sha(raw)}" == digest, "Actions digest mismatch")
    with ZipFile(io.BytesIO(raw)) as outer:
        receipt_path = unique_member(outer, "package-verification.json")
        receipt = json.loads(member(outer, receipt_path, 128 * 1024))
        facts = (receipt["sourceRevision"], receipt["sourceState"], receipt["version"],
                 receipt["build"], receipt["signing"], receipt["decision"])
        require(facts == (source, "clean", VERSION, BUILD, "ADHOC_ENGINEERING_ONLY", "HOLD"),
                "Not the expected engineering package")
        app_path = unique_member(outer, ZIP)
        require(PurePosixPath(app_path).parent == PurePosixPath(receipt_path).parent,
                "Package ZIP does not accompany its verification receipt")
        app_zip = member(outer, app_path)
        require({"sha256": sha(app_zip), "byteCount": len(app_zip)} == receipt["artifacts"][ZIP],
                "Inner package ZIP does not match its receipt")
    with ZipFile(io.BytesIO(app_zip)) as bundle:
        plist = plistlib.loads(member(bundle, APP + "Info.plist", 128 * 1024))
        keys = ("NearpaneSourceRevision", "NearpaneSourceState", "NearpaneReleasePreset",
                "CFBundleShortVersionString", "CFBundleVersion")
        require(tuple(plist.get(k) for k in keys) == (source, "clean", VERSION, VERSION, str(BUILD)),
                "App Info.plist does not match requested identity")
        host = member(bundle, APP + "MacOS/NearpaneHost")
        require(sha(host) == receipt["app"]["executableSHA256"], "Host bytes do not match receipt")
        require(receipt["app"]["binaries"]["Contents/MacOS/NearpaneHost"]["architectures"] == ["arm64"],
                "Not an Apple silicon Host")
    return app_zip, {"sourceRevision": source, "version": VERSION, "build": BUILD,
                     "signing": "ADHOC_ENGINEERING_ONLY", "outerDigest": digest,
                     "appZipSHA256": sha(app_zip), "hostSHA256": sha(host)}

if __name__ == "__main__":
    archive, source, digest, output = sys.argv[1:]
    app_zip, receipt = qualify(Path(archive), source, digest)
    Path(output).write_bytes(app_zip)
    print(json.dumps(receipt, indent=2))
