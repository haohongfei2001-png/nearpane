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

sys.path.insert(0, str(Path(__file__).resolve().parent))
from native_process_diagnostics import wait_for_host

ROOT = Path(__file__).resolve().parents[2]
TARGET_BUNDLE_ID = "com.nearpane.acceptance.fullscreen-target"
TARGET_EXECUTABLE = "NearpaneFullscreenTarget"


def build_target_app(stage, token, revision, identity):
    """Build an independent regular application admitted by the real reader.

    A bare swiftc executable has no NSRunningApplication bundle identity. The
    production work-window reader correctly excludes such an unidentified owner.
    This target therefore uses an ordinary APPL bundle, outside all Host namespaces.
    """
    target = stage / (TARGET_EXECUTABLE + ".app")
    binary = target / "Contents/MacOS" / TARGET_EXECUTABLE
    binary.parent.mkdir(parents=True)
    metadata = {
        "CFBundleIdentifier": TARGET_BUNDLE_ID,
        "CFBundleExecutable": TARGET_EXECUTABLE,
        "CFBundleName": "Nearpane Fullscreen Acceptance Target",
        "CFBundleDisplayName": "Nearpane Fullscreen Acceptance Target",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0",
        "CFBundleSupportedPlatforms": ["MacOSX"],
        "NSPrincipalClass": "NSApplication",
        "NSHighResolutionCapable": True,
        "NearpaneAcceptanceNonce": token,
        "NearpaneAcceptanceSourceRevision": revision,
    }
    (target / "Contents/Info.plist").write_bytes(plistlib.dumps(metadata, sort_keys=False))
    subprocess.run(["xcrun", "swiftc", str(ROOT / "scripts/acceptance/experience-v24-targets.swift"),
                    "-o", str(binary)], check=True)
    subprocess.run(["codesign", "--force", "--sign", identity, "--timestamp=none", str(target)], check=True)
    subprocess.run(["codesign", "--verify", "--strict", str(target)], check=True)
    return target, binary


def validate_target_identity(value, token, revision, pid):
    expected = {
        "nonce": token, "pid": pid, "bundleNonce": token, "sourceRevision": revision,
        "bundleIdentifier": TARGET_BUNDLE_ID,
        "runningApplicationBundleIdentifier": TARGET_BUNDLE_ID,
        "bundleIsApplication": True, "activationPolicy": 0,
    }
    for key, item in expected.items():
        if type(value.get(key)) is not type(item) or value[key] != item:
            raise RuntimeError("Independent target identity mismatch: " + key)


def validate_capture_rollover(receipt, revision, require_hosted_cover=False):
    """Only a complete, source-bound native receipt qualifies the six captures."""
    status = receipt.get("status")
    if status not in ("PASS", "NOT_RUN", "PARTIAL"):
        raise RuntimeError("Capture rollover failed or did not finish: " + str(status))
    if status != "PASS":
        if not receipt.get("reason"):
            raise RuntimeError("Incomplete capture rollover requires a reason")
        return status
    def need(condition, reason):
        if not condition:
            raise RuntimeError("Incomplete capture rollover PASS receipt: " + reason)
    rounds = receipt.get("rounds")
    need(receipt.get("sourceCommit") == revision, "source revision")
    need(isinstance(rounds, list) and len(rounds) == 6, "six rounds")
    need(receipt.get("postedEvents") == 24, "four native events per round")
    need(receipt.get("distinctOriginals") == 6 and receipt.get("activeAfterX") is False,
         "six originals and inactive selector after X")
    cover = receipt.get("hostedCover")
    if require_hosted_cover or cover is not None:
        need(isinstance(cover, dict) and isinstance(cover.get("windowID"), int) and cover["windowID"] > 0
             and cover.get("level") == 101 and isinstance(cover.get("frame"), str) and cover["frame"],
             "hosted opaque coverage identity")
    ids = []
    expected_types = [1, 6, 6, 2]  # left mouse down, drag twice, up.
    for index, shot in enumerate(rounds, 1):
        need(isinstance(shot, dict) and shot.get("shot") == index, "round order")
        events = shot.get("events", [])
        need(len(events) == 8 and all(isinstance(e, dict) for e in events),
             f"round {index} native event count")
        need([e.get("type") for e in events if e.get("kind") == "posted"] == expected_types and
             [e.get("type") for e in events if e.get("kind") == "received"] == expected_types,
             f"round {index} posted/witnessed mouse sequence")
        need(all(isinstance(e.get("window"), int) and e["window"] > 0
                 for e in events if e.get("kind") == "received") and
             len({e["window"] for e in events if e.get("kind") == "received"}) == 1,
             f"round {index} one receiving overlay")
        identifier = shot.get("originalID")
        try:
            ids.append(str(uuid.UUID(identifier)))
        except (TypeError, ValueError, AttributeError):
            raise RuntimeError(f"Incomplete capture rollover PASS receipt: round {index} original identity") from None
        sha = shot.get("originalSHA256")
        need(isinstance(sha, str) and len(sha) == 64 and all(c in "0123456789abcdef" for c in sha),
             f"round {index} original SHA")
        need(shot.get("originalQualified") is True and shot.get("trayOrderMatches") is True and
             all(isinstance(shot.get(k), int) and shot[k] > 0 for k in ("width", "height")),
             f"round {index} original dimensions/hash and ordering")
        need([str(i).lower() for i in shot.get("visibleIDs", [])] == ids[-4:],
             f"round {index} retained tray order")
        if require_hosted_cover or cover is not None:
            need(stripe_samples_match(shot.get("authoredStripeSamplesRGBA"), [[204, 20, 31], [26, 189, 38]]),
                 f"round {index} authored red/green boundary at capture coordinates")
    need(len(set(ids)) == 6, "distinct original identities")
    return "PASS"


def stripe_samples_match(samples, colors):
    return isinstance(samples, list) and len(samples) == len(colors) and all(
        isinstance(sample, list) and len(sample) == 4
        and all(isinstance(x, int) and 0 <= x <= 255 for x in sample)
        and sample[3] >= 245 and all(abs(x-y) <= 30 for x,y in zip(sample[:3], expected))
        for sample, expected in zip(samples, colors))


def validate_owned_modes(receipt, revision):
    """Independent hosted window/fullscreen results; no partial scope promotion."""
    if receipt.get("sourceCommit") != revision:
        raise RuntimeError("Owned capture modes source revision mismatch")
    cases = receipt.get("cases", [])
    if not isinstance(cases, list) or [c.get("mode") for c in cases] != ["window", "fullScreen", "fullScreenDisplay"]:
        raise RuntimeError("Owned capture modes require separate window, native-Space and display-cover case results")
    for case in cases:
        mode, status = case["mode"], case.get("status")
        if status in ("NOT_RUN", "PARTIAL"):
            if not case.get("reason"):
                raise RuntimeError(mode + ": missing scope explanation")
            continue
        if status != "PASS":
            raise RuntimeError(mode + ": actual capture failed or did not finish: " + str(status))
        if "coverageDenial" in case:
            raise RuntimeError(mode + ": unresolved coverage denial on a passing capture")
        if (case.get("postedEvents") != 2 or case.get("receivedEvents") != [1, 2]
                or not isinstance(case.get("targetWindowID"), int) or case["targetWindowID"] <= 0
                or not isinstance(case.get("overlayWindowID"), int) or case["overlayWindowID"] <= 0
                or case.get("activeAfterX") is not False or case.get("patternMatches") is not True):
            raise RuntimeError(mode + ": incomplete native delivery or capture witness")
        pixels = case.get("observedPixels")
        sha = case.get("originalSHA256")
        if (not isinstance(pixels, list) or len(pixels) != 2
                or any(not isinstance(x, int) or x <= 0 for x in pixels)
                or pixels != case.get("expectedPixels")
                or not isinstance(sha, str) or len(sha) != 64
                or any(c not in "0123456789abcdef" for c in sha)):
            raise RuntimeError(mode + ": missing exact PNG dimensions or original SHA")
        try:
            uuid.UUID(case.get("originalID"))
        except (TypeError, ValueError, AttributeError):
            raise RuntimeError(mode + ": invalid original identity") from None
        samples = case.get("authoredStripeSamplesRGBA")
        colors = [[204, 20, 31], [26, 189, 38], [31, 61, 214], [212, 184, 20]] * 2
        if not stripe_samples_match(samples, colors):
            raise RuntimeError(mode + ": authored positional stripe evidence missing/wrong")
        if mode == "fullScreenDisplay":
            cover = case.get("hostedCover")
            if (not isinstance(cover, dict) or cover.get("windowID") != case["targetWindowID"]
                    or cover.get("level") != 101 or not isinstance(cover.get("frame"), str) or not cover["frame"]):
                raise RuntimeError(mode + ": opaque full-display cover identity missing")
            if cases[1].get("status") != "NOT_RUN":
                raise RuntimeError(mode + ": fallback may not substitute for a genuine native-Space result")
    return {case["mode"]: case["status"] for case in cases}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "build/experience-v24/native")
    parser.add_argument("--identity", default="-")
    parser.add_argument("--empty-desktop", action="store_true",
                        help="Temporarily hide and restore other regular apps for a real empty-desktop return")
    parser.add_argument("--capture-rollover", action="store_true",
                        help="Opt in to the bounded owned Nearpane capture rollover probe")
    args = parser.parse_args()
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
    stage = Path(tempfile.mkdtemp(prefix="nearpane-experience-v24-" + token + "-", dir="/private/tmp"))
    app = stage / "Nearpane.app"
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    subprocess.run(["ditto", "--norsrc", "--noextattr", str(source), str(app)], check=True)
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["CFBundleIdentifier"] = "com.holdsnow.nearpane.alpha"
    info["NearpaneUnifiedWorkbenchCommit"] = revision
    info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
    # Keep the copied, already sealed helper bytes intact: the production reader
    # verifies its exact Info.plist SHA before every launch. Deep re-signing with
    # Developer ID would change that helper hash and invalidate the observation.
    subprocess.run(["codesign", "--force", "--sign", args.identity, "--timestamp=none", str(app)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
    target_app, target_binary = build_target_app(stage, token, revision, args.identity)
    session = ROOT / "build/native-acceptance" / token
    target_manifest = session / "v24-targets.json"
    env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(ROOT), NEARPANE_EXPERIENCE_V24=token,
               NEARPANE_EXPERIENCE_V24_TARGETS=str(target_manifest))
    if args.empty_desktop:
        env["NEARPANE_EXPERIENCE_V24_EMPTY_DESKTOP"] = token
    owned_modes = (args.capture_rollover and os.environ.get("GITHUB_ACTIONS") == "true"
                   and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted")
    if args.capture_rollover:
        env["NEARPANE_EXPERIENCE_V24_CAPTURE_ROLLOVER"] = token
    # Never commit a whole display from a developer's own Mac or a self-hosted runner.
    env.pop("NEARPANE_EXPERIENCE_V24_OWNED_MODES", None)
    if owned_modes:
        env["NEARPANE_EXPERIENCE_V24_OWNED_MODES"] = token
    result = 3
    error = None
    targets = None
    try:
        with (output / "native.log").open("wb") as log:
            prepare = subprocess.Popen([str(executable), "--verify-bundled-resources", "--native-acceptance-prepare-draft", token],
                                       cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
            prepare_code = wait_for_host(prepare, timeout=60, output=output, label="native-prepare")
            if prepare_code:
                raise subprocess.CalledProcessError(prepare_code, prepare.args)
            targets = subprocess.Popen([str(target_binary), str(target_manifest), token],
                                       stdout=log, stderr=subprocess.STDOUT)
            deadline = time.monotonic() + 15
            while not target_manifest.exists() and targets.poll() is None and time.monotonic() < deadline:
                time.sleep(0.05)
            if not target_manifest.exists():
                raise RuntimeError("Independent native target windows did not open")
            validate_target_identity(json.loads(target_manifest.read_text()), token, revision, targets.pid)
            host = subprocess.Popen([str(executable), "--verify-bundled-resources", "--native-settings-readback", token],
                                    cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
            result = wait_for_host(host, timeout=360, output=output, label="native-readback")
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
        evidence = session / "experience-v24"
        if target_manifest.is_file():
            shutil.copyfile(target_manifest, output / "target-manifest.json")
        if (session / "app-startup.jsonl").is_file():
            shutil.copyfile(session / "app-startup.jsonl", output / "app-startup.jsonl")
        if evidence.is_dir():
            for item in evidence.iterdir():
                if item.is_file() and item.suffix in (".png", ".json"):
                    shutil.copyfile(item, output / item.name)
        (output / "runner.json").write_text(json.dumps({
            "schema": 1, "exitCode": result, "error": error,
            "sourceCommit": info["NearpaneUnifiedWorkbenchCommit"], "fixtureSession": token,
            "sourceBinarySHA256": source_binary_sha,
            "binarySHA256": hashlib.sha256(executable.read_bytes()).hexdigest(),
            "targetBundleIdentifier": TARGET_BUNDLE_ID,
            "targetBinarySHA256": hashlib.sha256(target_binary.read_bytes()).hexdigest(),
            "targetInfoSHA256": hashlib.sha256((target_app / "Contents/Info.plist").read_bytes()).hexdigest(),
            "signingIdentity": "ad-hoc" if args.identity == "-" else "authorized Developer ID",
            "sourceAppModified": False, "publicReleaseModified": False,
            "emptyDesktopReturnRequested": args.empty_desktop,
            "scope": "Candidate-only native input/pixel/result verification; not a release qualification"
        }, indent=2) + "\n")
    if not (output / "receipt.json").is_file():
        print("Native fullscreen fixture did not produce a receipt", file=sys.stderr)
        return result or 3
    receipt = json.loads((output / "receipt.json").read_text())
    print(json.dumps({"status": receipt.get("status"),
                      "checks": len(receipt.get("checks", [])), "error": receipt.get("error")}))
    if args.capture_rollover and result == 0 and receipt.get("status") == "PASS":
        rollover_path = output / "capture-rollover.json"
        if not rollover_path.is_file():
            print("Requested owned capture rollover produced no receipt", file=sys.stderr)
            return 3
        rollover = json.loads(rollover_path.read_text())
        print(json.dumps({"captureRollover": rollover.get("status"), "reason": rollover.get("reason"),
                          "postedRegionEvents": rollover.get("postedEvents", 0), "rounds": len(rollover.get("rounds", []))}))
        try:
            validate_capture_rollover(rollover, revision, require_hosted_cover=owned_modes)
        except RuntimeError as exc:
            print(str(exc), file=sys.stderr)
            return 3
    if args.capture_rollover and result == 0 and receipt.get("status") == "PASS":
        owned_path = output / "capture-owned-modes.json"
        if not owned_modes:
            owned_path.write_text(json.dumps({
                "sourceCommit": revision,
                "cases": [{"mode": mode, "status": "NOT_RUN",
                           "reason": "Whole-window/display commits require a disposable GitHub-hosted runner."}
                          for mode in ("window", "fullScreen", "fullScreenDisplay")]
            }, indent=2) + "\n")
        try:
            modes = json.loads(owned_path.read_text())
            print(json.dumps({"ownedCaptureModes": validate_owned_modes(modes, revision)}))
        except (OSError, ValueError, RuntimeError, TypeError) as exc:
            print(str(exc), file=sys.stderr)
            return 3
    return result or (0 if receipt.get("status") == "PASS" else 3)



if __name__ == "__main__":
    raise SystemExit(main())
