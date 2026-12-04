#!/usr/bin/env python3
"""Stage reviewed private-feed helpers for an explicit version/build pair. Never sign, upload, launch or touch profiles.

Default is read-only. --stage writes only a new private helper directory and its
command plan. The operator separately runs the reviewed commands on the Mac.
The enrolled predecessor is private build 100; this is not a 105-to-107 trial.
"""
import argparse
import ast
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import tokenize
import zipfile

# Hash original file bytes, including any terminal LF; text-tool displays may omit it.
PINS = {
    "prepare-private-update-fixture.py": "2ae0c25c3c2ca300d06c20bb7beab0d58eb1452e127b94a06da3cc618fce9a51",
    "prepare-private-appcast.py": "6a62af2480606a12bea64f4800613a4adf7ecce2009c41b173ff963d083ada88",
    "build100-update-baseline.py": "223aae38a2a0c6c213d5b103fc1ce863a8192afc5a1f57d0888482869713743f",
}
ACCEPTANCE = Path("/private/tmp/nearpane-auto-update-20261129/acceptance")
TARGETS = frozenset({("0.0.1", 103), ("0.0.1", 104), ("0.0.1", 105), ("0.0.2", 107)})


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def sha(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
        return digest.hexdigest()


def adapt(name, raw, target_build=103, target_version="0.0.1", *, r4_version=None):
    if r4_version is None:
        require((target_version, target_build) in TARGETS, "Unreviewed target version/build pair")
    else:
        import sys
        sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
        from r4_release_versions import reviewed_preset
        require((r4_version, target_build) == reviewed_preset(Path(__file__).resolve().parents[2]), "Unreviewed R4 target")
        require(target_version in ("0.0.1", r4_version), "Conflicting target versions")
        target_version = r4_version
    require(hashlib.sha256(raw).hexdigest() == PINS[name], "Legacy helper differs: " + name)
    if name == "build100-update-baseline.py":
        return None  # The original enrolled, compiled predecessor stays unchanged.
    tokens, changed = [], 0
    for token in tokenize.generate_tokens(io.StringIO(raw.decode("utf-8")).readline):
        replacement = None
        if token.type == tokenize.NUMBER and token.string == "101":
            replacement = str(target_build)
        elif token.type == tokenize.STRING:
            try:
                value = ast.literal_eval(token.string)
            except (SyntaxError, ValueError):
                value = None
            if value in ("0.0.0", "101"):
                replacement = repr({"0.0.0": target_version, "101": str(target_build)}[value])
            elif isinstance(value, str) and "0.0.0 (101)" in value:
                replacement = repr(value.replace("0.0.0 (101)", f"{target_version} ({target_build})"))
        if replacement is not None:
            token = token._replace(string=replacement)
            changed += 1
        tokens.append(token)
    require(changed == (6 if name.endswith("fixture.py") else 8), "Unexpected target-version edit count")
    result = tokenize.untokenize(tokens).encode("utf-8")
    compile(result, name, "exec")
    return result


def plan(args):
    target_build, target_version = args.target_build, args.target_version
    require((target_version, target_build) in TARGETS, "Unreviewed target version/build pair")
    candidate, legacy, output = args.candidate.resolve(strict=True), args.legacy_acceptance.resolve(strict=True), args.output.absolute()
    require(not output.exists() and not output.is_symlink(), "Use a new private staging directory")
    require(ACCEPTANCE.resolve(strict=True) in output.resolve().parents, "Feed must stay inside the enrolled acceptance boundary")
    report = json.loads((candidate / "package-verification.json").read_bytes())
    require((report.get("version"), report.get("build"), report.get("signing"), report.get("sourceState"),
             report.get("notarization"), report.get("gatekeeper")) ==
            (target_version, target_build, "DEVELOPER_ID", "clean", "ACCEPTED_APP_MODULE_AND_DMG", "PASS"),
            f"Expected frozen notarized {target_version} ({target_build})")
    source = report["sourceRevision"]
    require(re.fullmatch(r"[a-f0-9]{40}", source) and args.release_id > 0 and args.target_asset_id > 0, "Invalid source/asset identity")
    archive = candidate / f"Nearpane-{target_version}-{target_build}-arm64.zip"
    record = report["artifacts"][archive.name]
    require(sha(archive) == record["sha256"] and archive.stat().st_size == record["byteCount"], "Frozen ZIP changed")
    with zipfile.ZipFile(archive) as package:
        info = plistlib.loads(package.read("Nearpane.app/Contents/Info.plist"))
    require((info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"), info.get("NearpaneSourceRevision")) ==
            (target_version, str(target_build), source), "ZIP source/version differs from candidate")
    staged = {name: adapt(name, (legacy / name).read_bytes(), target_build, target_version) for name in PINS}
    feed = output / "feed"
    command = ["python3", str(output / "prepare-private-update-fixture.py"),
               "--release-id", str(args.release_id), "--target-asset-id", str(args.target_asset_id),
               "--target-zip", str(archive), "--target-sha256", record["sha256"],
               "--target-bytes", str(record["byteCount"]), "--source", source,
               "--channel-config", str(Path(__file__).resolve().parents[2] / "Dependencies/nearpane-update-channel.json"),
               "--output", str(feed), "--minimum-validity-seconds", "1200",
               "--minimum-feed-validity-seconds", "240", "--execute"]
    result = {"scope": f"prepare_private_engineering_100_to_{target_build}_commands_only", "targetSource": source,
              "baselineBuild": 100, "targetVersion": target_version, "targetBuild": target_build,
              "baselineScope": "Original enrolled private build 100 only; not a public 105-to-107 upgrade qualification",
              "legacyHelperSHA256": PINS, "feedCommand": command,
              "sealOnlyCommand": ["python3", str(legacy / "build100-update-baseline.py"), "--seal-only",
                                  "--run", "upgrade-001", "--feed-url-file", str(feed / "feed-url.txt"),
                                  "--keychain-profile", "Riftlet-Notary", "--execute"],
              "staged": args.stage, "networkRequests": 0, "keychainAccess": False,
              "applicationStarts": 0, "profileWrites": 0, "releaseQualification": "HOLD"}
    if args.stage:
        output.mkdir(mode=0o700)
        for name, data in staged.items():
            if data is not None:
                (output / name).write_bytes(data)
        (output / "commands.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy-acceptance", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--target-version", choices=("0.0.1", "0.0.2"), default="0.0.1",
                        help="Expected frozen candidate version; 107 requires explicit --target-version 0.0.2")
    parser.add_argument("--target-build", type=int, choices=(103, 104, 105, 107), default=103,
                        help="Reviewed build paired with target version; use --target-version 0.0.2 --target-build 107")
    parser.add_argument("--release-id", type=int, required=True)
    parser.add_argument("--target-asset-id", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--stage", action="store_true", help="Write helper copies and command plan only")
    os.umask(0o077)
    try:
        print(json.dumps(plan(parser.parse_args()), ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        raise SystemExit("Upgrade staging: " + str(error))
