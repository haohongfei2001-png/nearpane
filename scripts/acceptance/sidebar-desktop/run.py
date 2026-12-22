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
    repo = Path(__file__).resolve().parents[3]
    parser.add_argument("--pressure-only", action="store_true", help="Measure native module controls and the owned document groups only")
    args = parser.parse_args()
    candidate = args.candidate.resolve(strict=True)
    if args.pressure_only and os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("The pressure fixture requires an isolated macOS CI login desktop.")
    if args.pressure_only:
        if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or os.environ.get("RUNNER_OS") != "macOS":
            raise SystemExit("Pressure display changes require a disposable GitHub-hosted macOS runner.")
        checkout = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
        donor = plistlib.loads((candidate / "Contents/Info.plist").read_bytes())
        if donor.get("NearpaneStageEngineSourceRevision") != checkout or donor.get("NearpaneStageEngineSourceState") != "clean":
            raise SystemExit("Pressure measurement requires the exact checkout's complete Debug donor.")
        return pressure_workspace(repo, candidate)
    return run_candidate(repo, candidate, repo / "build/sidebar-desktop-evidence", workspace_study=args.workspace_study)


def pressure_workspace(repo: Path, candidate: Path) -> int:
    output = repo / "build/sidebar-pressure-evidence"
    output.mkdir(parents=True, exist_ok=True)
    state = output / "ci-workspace-state.json"
    summary = output / "runner-receipt.json"
    if state.exists() or summary.exists():
        raise ValueError("An earlier desktop loan or measurement is present in this output")
    helper = repo / "build/sidebar-pressure-tools/CIWorkspace"
    receipt = {"status": "FAIL", "controlsRun": False, "restored": False}

    def workspace(operation):
        process = subprocess.run([str(helper), operation, str(state)],
                                 text=True, capture_output=True, timeout=90)
        (output / ("workspace-" + operation + ".log")).write_text(process.stdout + process.stderr)
        evidence = json.loads(process.stdout)
        receipt[operation] = evidence
        return process.returncode == 0 and evidence.get("status") == "READY"

    try:
        subprocess.run([sys.executable, "-B", str(Path(__file__).resolve().parents[1] / "independent-stage/build.py"),
                        "--workspace-only", str(helper.parent)], check=True, timeout=90, stdout=subprocess.DEVNULL)
        if (not workspace("prepare") or not state.is_file()
                or receipt["prepare"].get("currentHasSystemUUID") is not True):
            raise RuntimeError("The hosted ordinary desktop identity could not be verified")
        receipt["controlsRun"] = True
        receipt["status"] = "PASS" if pressure_modes(repo, candidate) == 0 else "FAIL"
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        receipt.update(status="FAIL", error=str(error))
    finally:
        if state.exists():
            try:
                receipt["restored"] = workspace("cleanup") and receipt["cleanup"].get("cleanup") is True
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                receipt["restoreError"] = str(error)
        if not receipt["restored"]:
            receipt["status"] = "FAIL"
        modes = json.loads(summary.read_text()) if summary.exists() else {"directions": {}}
        modes["displayAndControlsStatus"] = modes.get("status", "NOT_RUN")
        modes["workspace"] = receipt
        modes["status"] = receipt["status"]
        summary.write_text(json.dumps(modes, indent=2) + "\n")
    return 0 if receipt["status"] == "PASS" else 1


def pressure_modes(repo: Path, candidate: Path) -> int:
    output = repo / "build/sidebar-pressure-evidence"
    output.mkdir(parents=True, exist_ok=True)
    helper = output / "pressure-display"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(Path(__file__).with_name("Environment.swift")),
                    "-o", str(helper)], check=True, timeout=90)

    def query(*args: str) -> dict:
        return json.loads(subprocess.check_output([str(helper), *args], text=True, timeout=15))

    def select(mode: dict) -> None:
        if query("query")["currentMode"]["id"] != mode["id"]:
            if query("set", str(mode["id"])).get("setModeResult") != 0:
                raise RuntimeError("WindowServer declined the borrowed display mode")
        for _ in range(15):
            read = query("query")
            if (read["currentMode"]["id"] == mode["id"] and all(
                (read[key]["width"], read[key]["height"]) == (mode["width"], mode["height"])
                for key in ("displayBounds", "screenFrame")
            )):
                return
            time.sleep(0.1)
        raise RuntimeError("The selected mode was not observed by a fresh process")

    inventory = query("query")
    original = inventory["currentMode"]
    result = {"status": "RUNNING", "originalMode": original, "directions": {}, "restored": False}
    receipt = output / "runner-receipt.json"

    def save():
        receipt.write_text(json.dumps(result, indent=2) + "\n")
    save()
    try:
        # Each edge has its own candidate, document process and zero-window
        # return. A failing edge cannot consume the opposite edge's evidence.
        remainder = os.environ.get("NEARPANE_SIDEBAR_SCROLL_REMAINDER") == "true"
        result["scope"] = "left-only-remainder" if remainder else "full-sidebar-differences"
        for direction in (("left",) if remainder else ("right", "left", "crowded", "top", "bottom")):
            desired = (1920, 1080) if direction in {"bottom", "top"} else (1280, 720)
            directory = direction + "-" + str(uuid.uuid4())
            entry = {"directory": directory, "requested": desired, "status": "RUNNING"}
            result["directions"][direction] = entry
            save()
            try:
                eligible = [mode for mode in inventory["availableModes"] if (mode["width"], mode["height"]) == desired]
                if not eligible:
                    raise RuntimeError(f"No supported display mode for {direction} at {desired}")
                mode = next((m for m in eligible if m["id"] == original["id"]),
                            min(eligible, key=lambda m: abs(m["pixelWidth"] - m["width"])))
                entry["mode"] = mode
                select(mode)
                exit_code = run_candidate(repo, candidate, output / directory, direction)
                entry["status"] = "PASS" if exit_code == 0 else "FAIL"
            except Exception as error:
                entry.update(status="FAIL", error=str(error))
            save()
        result["status"] = "PASS" if all(v["status"] == "PASS" for v in result["directions"].values()) else "FAIL"
    except Exception as error:
        result.update(status="FAIL", error=str(error))
    finally:
        try:
            select(original)
            result["restored"] = True
        except Exception as error:
            result.update(status="FAIL", restoreError=str(error))
        save()
    return 0 if result["status"] == "PASS" else 1


def run_candidate(repo: Path, candidate: Path, output: Path, direction: str | None = None, workspace_study: bool = False) -> int:
    pressure = direction is not None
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
               "study": "workspace-area" if workspace_study else "desktop-gallery",
               "scope": "Native desktop visual evidence; owned document fixtures; no Spaces dispatch qualification"}
    try:
        stage.mkdir(parents=True)
        subprocess.run(["/usr/bin/ditto", str(candidate), str(app)], check=True)
        info = app / "Contents/Info.plist"
        values = plistlib.loads(info.read_bytes())
        if pressure and (source != checkout or values.get("NearpaneStageEngineSourceRevision") != checkout
                         or values.get("NearpaneStageEngineSourceState") != "clean"):
            raise RuntimeError("Pressure fixture requires an exact-revision complete Debug donor")
        receipt["donorHostSHA256"] = hashlib.sha256((candidate / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()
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
        if pressure:
            env["NEARPANE_SIDEBAR_PRESSURE"] = identifier
            env["NEARPANE_SIDEBAR_PRESSURE_DIRECTION"] = direction
        # The opt-in is bound to the same disposable profile, never a normal
        # installed app session or an inherited unrelated study identity.
        env.pop("NEARPANE_WORKSPACE_STUDY", None)
        if workspace_study:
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
                           cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=420)
        native_name = "sidebar-pressure.json" if pressure else "native-desktop-visual-receipt.json"
        native = json.loads((session / "desktop-visual" / native_name).read_text())
        if native["status"] != "PASS":
            raise RuntimeError("Native desktop visual capture did not pass")
        if workspace_study:
            report = build_report(session / "desktop-visual/native-desktop-visual-receipt.json")
            write_report(report, output)
            receipt["workspaceStudy"] = "workspace-area-study.json"
        receipt["status"] = "PASS"
        receipt["sceneCount"] = len(native["scenes"] if pressure else native["screenshots"])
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
        if fixture is not None:
            receipt["documentsChild"] = {"pid": fixture.pid, "exitCode": fixture.returncode,
                                         "reaped": fixture.returncode is not None}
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
