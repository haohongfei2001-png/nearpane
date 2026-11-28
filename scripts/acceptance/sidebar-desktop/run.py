#!/usr/bin/env python3
"""Capture the actual sidebar and attributed native documents on a macOS desktop.

The candidate is copied and receives the existing alpha acceptance identity. A
separate, signed AppKit document process supplies actual WindowServer surfaces to
the unchanged production thumbnail pipeline. Only CI captures the full desktop;
local runs preserve only the candidate panel, never the user's desktop or files.
"""
from __future__ import annotations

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


def main() -> int:
    repo = Path(__file__).resolve().parents[3]
    candidate = Path(sys.argv[1]).resolve()
    output = repo / "build/sidebar-desktop-evidence"
    output.mkdir(parents=True, exist_ok=True)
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
               "scope": "Native desktop visual evidence; owned document fixtures; no Spaces dispatch qualification"}
    try:
        stage.mkdir(parents=True)
        subprocess.run(["/usr/bin/ditto", str(candidate), str(app)], check=True)
        info = app / "Contents/Info.plist"
        values = plistlib.loads(info.read_bytes())
        values["CFBundleIdentifier"] = "com.holdsnow.nearpane.alpha"
        values["NearpaneUnifiedWorkbenchCommit"] = receipt["sourceCommit"]
        info.write_bytes(plistlib.dumps(values))
        subprocess.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)], check=True, capture_output=True)
        binary = app / "Contents/MacOS/NearpaneHost"
        receipt["fixtureExecutableSHA256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
        env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(repo), NEARPANE_SIDEBAR_DESKTOP_VISUAL=identifier)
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
        with (output / "documents.log").open("w") as log:
            fixture = subprocess.Popen([str(executable), str(document_directory)], stdout=log, stderr=subprocess.STDOUT)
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
                           cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=240)
        native = json.loads((session / "desktop-visual/native-desktop-visual-receipt.json").read_text())
        if native["status"] != "PASS":
            raise RuntimeError("Native desktop visual capture did not pass")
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
                shutil.copytree(session / source, output / target, dirs_exist_ok=True)
        if (session / "visual-documents").is_dir():
            shutil.copytree(session / "visual-documents", output / "cohort", dirs_exist_ok=True)
        (output / "runner-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
        print(json.dumps(receipt, indent=2))
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
