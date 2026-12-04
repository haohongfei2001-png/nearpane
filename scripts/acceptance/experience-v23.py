#!/usr/bin/env python3
"""Run the exact packaged native board in an executable-bound disposable profile.

No ordinary profile, installed application, TCC database or public update feed is modified.
Only owned fixture screenshots and explicit diagnostic receipts are copied to evidence.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "build/experience-v23/native")
    parser.add_argument("--identity", default="-")
    parser.add_argument("--menu-only", action="store_true",
                        help="Verify only the native status icon crop; no screenshot-business or layout-matrix claim")
    parser.add_argument("--inspect-menu", action="store_true",
                        help="Keep a failed menu-only fixture alive for 30 seconds for independent read-only observation")
    args = parser.parse_args()
    if args.inspect_menu and not args.menu_only:
        parser.error("--inspect-menu requires --menu-only")
    source = args.app.resolve()
    if sys.platform != "darwin" or not source.is_dir() or source.name != "Nearpane.app":
        raise SystemExit("A native macOS candidate is required")
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    source_info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
    if (source_info.get("NearpaneStageEngineSourceRevision") != revision
            or source_info.get("NearpaneStageEngineSourceState") != "clean"):
        raise SystemExit("The packaged candidate must come from this exact clean source revision")
    source_binary_sha = hashlib.sha256(
        (source / "Contents/MacOS" / source_info["CFBundleExecutable"]).read_bytes()).hexdigest()
    token = str(uuid.uuid4())
    stage = Path(tempfile.mkdtemp(prefix="nearpane-experience-v23-" + token + "-", dir="/private/tmp"))
    app = stage / "Nearpane.app"
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    subprocess.run(["ditto", "--norsrc", "--noextattr", str(source), str(app)], check=True)
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["CFBundleIdentifier"] = "com.holdsnow.nearpane.alpha"
    info["NearpaneUnifiedWorkbenchCommit"] = revision
    info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
    subprocess.run(["codesign", "--force", "--sign", args.identity, "--timestamp=none", str(app)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
    target_binary = stage / "experience-targets"
    if not args.menu_only:
        subprocess.run(["xcrun", "swiftc", str(ROOT / "scripts/acceptance/experience-v23-targets.swift"),
                        "-o", str(target_binary)], check=True)
    target_manifest = stage / "targets.json"
    env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(ROOT), NEARPANE_EXPERIENCE_V23=token)
    env.pop("NEARPANE_EXPERIENCE_V23_MENU_ONLY", None)
    env.pop("NEARPANE_EXPERIENCE_V23_MENU_INSPECT", None)
    env.pop("NEARPANE_EXPERIENCE_TARGETS", None)
    if args.menu_only:
        env["NEARPANE_EXPERIENCE_V23_MENU_ONLY"] = token
        if args.inspect_menu:
            env["NEARPANE_EXPERIENCE_V23_MENU_INSPECT"] = token
    else:
        env["NEARPANE_EXPERIENCE_TARGETS"] = str(target_manifest)
    session = ROOT / "build/native-acceptance" / token
    if args.inspect_menu:
        (output / "inspection-context.json").write_text(json.dumps({
            "fixtureSession": token, "sessionPath": str(session),
            "sourceCommit": revision, "scope": "Read-only private menu diagnosis; no product qualification"
        }, indent=2) + "\n")
    result = 3
    error = None
    targets = None
    try:
        with (output / "native.log").open("wb") as log:
            subprocess.run([str(executable), "--verify-bundled-resources", "--native-acceptance-prepare-draft", token],
                           cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=60)
            if not args.menu_only:
                targets = subprocess.Popen([str(target_binary), str(target_manifest), token],
                                           stdout=log, stderr=subprocess.STDOUT)
                deadline = time.monotonic() + 15
                while not target_manifest.exists() and targets.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.05)
                if not target_manifest.exists():
                    raise RuntimeError("Independent native target windows did not open")
            result = subprocess.run([str(executable), "--verify-bundled-resources", "--native-settings-readback", token],
                                    cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=300).returncode
    except (subprocess.SubprocessError, OSError, RuntimeError) as exc:
        error = str(exc)
    finally:
        if targets is not None:
            targets.terminate()
            try:
                targets.wait(timeout=5)
            except subprocess.TimeoutExpired:
                targets.kill()
                targets.wait(timeout=5)
        evidence = session / "experience-v23"
        if evidence.is_dir():
            for item in evidence.iterdir():
                if item.is_file() and item.suffix in (".png", ".json"):
                    shutil.copyfile(item, output / item.name)
        (output / "runner.json").write_text(json.dumps({
            "schema": 1, "exitCode": result, "error": error,
            "sourceCommit": info["NearpaneUnifiedWorkbenchCommit"], "fixtureSession": token,
            "sourceBinarySHA256": source_binary_sha,
            "binarySHA256": hashlib.sha256(executable.read_bytes()).hexdigest(),
            "signingIdentity": "ad-hoc" if args.identity == "-" else "authorized Developer ID",
            "sourceAppModified": False, "publicReleaseModified": False,
            "executionMode": "MENU_ICON_ONLY" if args.menu_only else "PRODUCT_AND_VISUAL_MATRIX",
            "scope": "Candidate-only native input/pixel/result verification; not a release qualification"
        }, indent=2) + "\n")
    if args.menu_only:
        path = output / "menu-receipt.json"
        if not path.is_file():
            print("Native fixture did not produce the menu-only receipt", file=sys.stderr)
            return result or 3
        menu = json.loads(path.read_text())
        print(json.dumps({"menuStatus": menu.get("status"), "productStatus": "NOT_RUN",
                          "matrixStatus": "NOT_RUN", "error": menu.get("error")}))
        return result or (0 if menu.get("status") == "PASS" else 3)
    if not all((output / name).is_file() for name in ("receipt.json", "visual-receipt.json")):
        print("Native fixture did not produce both product and visual receipts", file=sys.stderr)
        return result or 3
    receipt = json.loads((output / "receipt.json").read_text())
    visual = json.loads((output / "visual-receipt.json").read_text())
    print(json.dumps({"productStatus": receipt.get("status"), "visualStatus": visual.get("status"),
                      "checks": len(receipt.get("checks", [])), "error": receipt.get("error") or visual.get("error")}))
    return result or (0 if receipt.get("status") == visual.get("status") == "PASS" else 3)


if __name__ == "__main__":
    raise SystemExit(main())
