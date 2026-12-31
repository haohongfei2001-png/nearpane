#!/usr/bin/env python3
"""Capture the actual sidebar and attributed native documents on a macOS desktop.

The candidate is copied and receives the existing alpha acceptance identity. A
separate, signed AppKit document process supplies actual WindowServer surfaces to
the unchanged production thumbnail pipeline. Only CI captures the full desktop;
local runs preserve only the candidate panel, never the user's desktop or files.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import time
import uuid

from workspace_measurements import build_report, write_report

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from native_process_diagnostics import (fresh_evidence, require_exact_clean_candidate,
                                       verify_native_captures, write_receipt)


def helper_inventory(app: Path) -> dict:
    """Record every nested helper byte without following symbolic links."""
    root = app / "Contents/Helpers"
    if not root.is_dir() or root.is_symlink():
        raise RuntimeError("Candidate helpers directory is absent or redirected")
    result = {}
    for path in sorted(root.rglob("*")):
        name = path.relative_to(app / "Contents").as_posix()
        if path.is_symlink():
            result[name] = {"kind": "symlink", "target": os.readlink(path)}
        elif path.is_file():
            data = path.read_bytes()
            result[name] = {"kind": "file", "bytes": len(data),
                            "sha256": hashlib.sha256(data).hexdigest()}
        elif not path.is_dir():
            raise RuntimeError("Unsupported candidate helper entry: " + name)
    if not result:
        raise RuntimeError("Candidate helpers inventory is empty")
    return result


def inventory_sha256(inventory: dict) -> str:
    return hashlib.sha256(json.dumps(inventory, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--workspace-study", action="store_true",
                        help="Measure 1/3/5 direct entries with long notes and screenshots in light/dark; defaults only")
    args = parser.parse_args()
    from desktop_policy import require_isolated
    require_isolated()
    repo = Path(__file__).resolve().parents[3]
    candidate = args.candidate.resolve()
    output = repo / "build/sidebar-desktop-evidence"
    with fresh_evidence(output, "prepare.log", "documents-build.log", "documents.log", "native-desktop.log",
                        "source-window-captures", "cohort", "workspace-area-study.json", "workspace-area-study.csv"):
        return run(repo, output, candidate, args)


def run(repo: Path, output: Path, candidate: Path, args: argparse.Namespace) -> int:
    identifier = str(uuid.uuid4())
    stage = repo / "build" / ("sidebar-desktop." + identifier)
    session = repo / "build/native-acceptance" / identifier
    app = stage / "Nearpane.app"
    documents = stage / "Visual Documents.app"
    fixture = None
    checkout = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    source = os.environ.get("NEARPANE_VISUAL_CANDIDATE_SOURCE", checkout)
    receipt = {"schema": 1, "status": "RUNNING", "session": identifier,
               "sourceCommit": source, "captureCheckout": checkout,
               "study": "workspace-area" if args.workspace_study else "desktop-gallery",
               "scope": "Native desktop visual evidence; owned document fixtures; no Spaces dispatch qualification"}
    try:
        require_exact_clean_candidate(candidate, source)
        receipt["candidateSHA256"] = hashlib.sha256((candidate / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()
        stage.mkdir(parents=True)
        subprocess.run(["/usr/bin/ditto", str(candidate), str(app)], check=True)
        info = app / "Contents/Info.plist"
        values = plistlib.loads(info.read_bytes())
        before = helper_inventory(app)
        reader = before.get("Helpers/NearpaneDesktopReader", {})
        expected_reader = values.get("NearpaneDesktopReaderSHA256")
        signing = receipt["candidateSigning"] = {
            "status": "RUNNING", "helpersDirectory": "Contents/Helpers",
            "signingArguments": ["--force", "--sign", "-"],
            "verificationArguments": ["--verify", "--strict", "--deep"],
            "helpersBefore": before, "helpersBeforeSHA256": inventory_sha256(before),
            "readerExpectedBeforeSHA256": expected_reader,
            "readerActualBeforeSHA256": reader.get("sha256")}
        if reader.get("kind") != "file" or reader.get("sha256") != expected_reader:
            raise RuntimeError("Original packaged desktop reader does not match its existing SHA-256 seal")
        values["CFBundleIdentifier"] = "com.holdsnow.nearpane.alpha"
        values["NearpaneUnifiedWorkbenchCommit"] = receipt["sourceCommit"]
        info.write_bytes(plistlib.dumps(values))
        # Only the outer acceptance identity changed. Recursive re-signing would
        # change sealed helper bytes and correctly fail the production reader pin.
        subprocess.run(["/usr/bin/codesign", *signing["signingArguments"], str(app)], check=True, capture_output=True)
        after = helper_inventory(app)
        after_expected = plistlib.loads(info.read_bytes()).get("NearpaneDesktopReaderSHA256")
        signing.update({"helpersAfter": after, "helpersAfterSHA256": inventory_sha256(after),
                        "helperBytesPreserved": before == after,
                        "readerExpectedAfterSHA256": after_expected,
                        "readerActualAfterSHA256": after.get("Helpers/NearpaneDesktopReader", {}).get("sha256")})
        if before != after or after_expected != expected_reader:
            raise RuntimeError("Outer acceptance signing changed the sealed helper inventory or reader pin")
        verification = subprocess.run(["/usr/bin/codesign", *signing["verificationArguments"], str(app)],
                                      capture_output=True, text=True)
        signing["strictDeepVerificationExit"] = verification.returncode
        signing["strictDeepVerificationPassed"] = verification.returncode == 0
        if verification.returncode != 0:
            signing["verificationError"] = verification.stderr.strip()
            verification.check_returncode()
        signing["status"] = "PASS"
        binary = app / "Contents/MacOS/NearpaneHost"
        receipt["fixtureExecutableSHA256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
        env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(repo), NEARPANE_SIDEBAR_DESKTOP_VISUAL=identifier)
        # The opt-in is bound to the same disposable profile, never a normal
        # installed app session or an inherited unrelated study identity.
        env.pop("NEARPANE_WORKSPACE_STUDY", None)
        if args.workspace_study:
            env["NEARPANE_WORKSPACE_STUDY"] = identifier
        with (output / "prepare.log").open("w") as log:
            subprocess.run([str(binary), "--verify-bundled-resources", "--native-acceptance-prepare-draft", identifier],
                           cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=45)
        document_directory = session / "visual-documents"
        document_directory.mkdir()
        (document_directory / "command.json").write_text(json.dumps({"count": 3, "edge": "right", "dark": False}))
        executable = documents / "Contents/MacOS/VisualDocuments"
        executable.parent.mkdir(parents=True)
        (documents / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.holdsnow.visualdocuments", "CFBundleExecutable": "VisualDocuments",
            "CFBundleName": "Visual Documents", "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": "14.0",
            "NSHighResolutionCapable": True}))
        with (output / "documents-build.log").open("w") as log:
            subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-O",
                            str(Path(__file__).with_name("Documents.swift")), "-o", str(executable)],
                           stdout=log, stderr=subprocess.STDOUT, check=True, timeout=90)
        subprocess.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(documents)], check=True, capture_output=True)
        local_gallery = not args.workspace_study and os.environ.get("GITHUB_ACTIONS") != "true"
        receipt["documentMode"] = "local-gallery" if local_gallery else "regular"
        with (output / "documents.log").open("w") as log:
            fixture = subprocess.Popen([str(executable), str(document_directory)], stdout=log, stderr=subprocess.STDOUT,
                                       env=dict(os.environ, NEARPANE_LOCAL_GALLERY="1" if local_gallery else "0"))
        ready = False
        for _ in range(150):
            try:
                observed = json.loads((document_directory / "windows.json").read_text())
                rows = observed.get("windows", [])
                ready = (observed.get("pid") == fixture.pid and observed.get("ready") is True
                         and observed.get("expectedWindowCount") == 3 and len(rows) == 3
                         and len({row["number"] for row in rows}) == 3
                         and all(row["number"] > 0 and row["frame"]["width"] > 0
                                 and row["frame"]["height"] > 0 for row in rows))
            except (OSError, ValueError, KeyError, TypeError):
                ready = False
            if ready:
                break
            if fixture.poll() is not None:
                raise RuntimeError("Native document fixture exited before publishing its windows")
            time.sleep(0.1)
        if not ready:
            raise RuntimeError("Native document WindowServer handshake did not produce all three owned windows; see cohort diagnostics")
        with (output / "native-desktop.log").open("w") as log:
            subprocess.run([str(binary), "--verify-bundled-resources", "--native-settings-readback", identifier],
                           cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=420)
        native = json.loads((session / "desktop-visual/native-desktop-visual-receipt.json").read_text())
        if native["status"] != "PASS":
            raise RuntimeError("Native desktop visual capture did not pass")
        if args.workspace_study:
            report = build_report(session / "desktop-visual/native-desktop-visual-receipt.json")
            write_report(report, output)
            receipt["workspaceStudy"] = "workspace-area-study.json"
        else:
            hosted = not local_gallery and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            if native.get("fullDesktopCaptured") is not hosted:
                raise RuntimeError("Desktop capture scope does not match the runner")
            verify_native_captures(session / "desktop-visual", native["screenshots"], gallery=True,
                                   hosted_display=native["display"] if hosted else None)
        receipt["status"] = "PASS"
        receipt["sceneCount"] = len(native["screenshots"])
        receipt["fullDesktopCaptured"] = native["fullDesktopCaptured"]
    except Exception as error:
        receipt["status"] = "FAIL"
        receipt["error"] = str(error)
    finally:
        if fixture is not None and fixture.poll() is None:
            fixture.terminate()
            try:
                fixture.wait(timeout=10)
            except subprocess.TimeoutExpired:
                fixture.kill()
                fixture.wait(timeout=5)
        for source, target in [("desktop-visual", "native"), ("visual-document-captures", "source-window-captures")]:
            if (session / source).is_dir():
                shutil.copytree(session / source, output / target)
        if (session / "visual-documents").is_dir():
            shutil.copytree(session / "visual-documents", output / "cohort")
        write_receipt(output / "runner-receipt.json", receipt)
        print(json.dumps(receipt, indent=2))
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
