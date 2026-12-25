#!/usr/bin/env python3
"""Run the exact packaged native board in an executable-bound disposable profile.

No ordinary profile, installed application, TCC database or public update feed is modified.
Only owned fixture screenshots and explicit diagnostic receipts are copied to evidence.
"""
import argparse
import hashlib
import json
import math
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


def validate_capture_continuity(receipt, revision):
    """Qualify only the selector's own independent alpha evidence, not a display video."""
    status = receipt.get("status")
    if receipt.get("sourceCommit") != revision:
        raise RuntimeError("Selector continuity source revision mismatch")
    preflight = receipt.get("preflight")
    if preflight is None:
        # An early unavailable fixture may never reach preflight. A sampled
        # or completed observation cannot bypass the bounded strict proof.
        if status == "OBSERVED" or receipt.get("postedEvents", 0) or receipt.get("frames") or "source" in receipt:
            raise RuntimeError("Selector continuity lacks its strict preflight witness")
    else:
        if not isinstance(preflight, dict):
            raise RuntimeError("Malformed selector preflight witness")
        attempts, wait = preflight.get("attempts"), preflight.get("waitMS")
        consecutive, qualified = preflight.get("consecutiveStrictProofs"), preflight.get("qualified")
        first, last = preflight.get("firstDenial"), preflight.get("lastDenial")
        if (type(attempts) is not int or attempts < 1 or type(wait) not in (int, float)
                or not math.isfinite(wait) or wait < 0 or type(consecutive) is not int
                or not 0 <= consecutive <= min(2, attempts) or type(qualified) is not bool
                or qualified != (consecutive == 2)
                or not ((first is None and last is None) or all(
                    isinstance(x, dict) and isinstance(x.get("reason"), str) and x["reason"]
                    for x in (first, last)))):
            raise RuntimeError("Invalid bounded strict selector preflight witness")
        if not qualified and (status not in ("NOT_RUN", "FAIL")
                              or receipt.get("postedEvents", 0) != 0 or receipt.get("dragEvents")
                              or receipt.get("frames") or "source" in receipt):
            raise RuntimeError("Unqualified selector preflight cannot authorize input or a stream")
    if status in ("NOT_RUN", "PARTIAL", "FAIL"):
        if not receipt.get("reason"):
            raise RuntimeError("Incomplete selector observation has no explanation")
        return {"status": status, "reason": receipt["reason"]}
    if status != "OBSERVED":
        raise RuntimeError("Selector continuity did not finish")
    def need(condition, message):
        if not condition:
            raise RuntimeError("Incomplete selector continuity observation: " + message)
    source, cover = receipt.get("source", {}), receipt.get("hostedCover", {})
    scale = source.get("pixelScale")
    need(source.get("kind") == "desktopIndependentWindow"
         and source.get("wholeDisplay") is False and source.get("rawColorPixelsSaved") is False
         and source.get("panelClass") == "InteractiveScreenshotSelectionPanel"
         and source.get("viewClass") == "InteractiveScreenshotSelectionView"
         and type(source.get("windowID")) is int and source["windowID"] > 0
         and type(source.get("ownerPID")) is int and source["ownerPID"] > 0
         and type(scale) in (int, float) and 0 < scale <= 8
         and cover.get("level") == 101 and type(cover.get("windowID")) is int
         and cover["windowID"] > 0 and cover["windowID"] != source["windowID"],
         "exact selector/cover source")
    need(receipt.get("postedEvents") == receipt.get("receivedEvents") == 25
         and receipt.get("cancelConfirmed") is True and receipt.get("originalsUnchanged") is True,
         "24 actual drags, one press, cancellation and unchanged originals")
    events = receipt.get("dragEvents", [])
    need(len(events) == 50, "native delivery count")
    def finite(value):
        return type(value) in (int, float) and math.isfinite(value)
    roi = source.get("screenROI", [])
    need(len(roi) == 4 and all(finite(x) for x in roi) and roi[2:] == [200,128],
         "bounded exact selector ROI")
    drags, points = [], []
    for index in range(25):
        posted, received = events[2*index:2*index+2]
        kind = 1 if index == 0 else 6
        p, r = posted.get("point", []), received.get("point", [])
        expected = posted.get("expectedPixels", [])
        need(posted.get("kind") == "posted" and received.get("kind") == "received"
             and posted.get("type") == received.get("type") == kind
             and posted.get("windowID") == received.get("windowID") == source["windowID"]
             and isinstance(source.get("appKitFrame"), str) and source["appKitFrame"]
             and posted.get("overlayFrame") == received.get("overlayFrame") == source["appKitFrame"]
             and all(finite(x) for x in [posted.get("time"), received.get("time"), received.get("proofAfterTime"), *p, *r, *expected])
             and posted["time"] <= received["time"] <= received["proofAfterTime"] and len(p) == len(r) == 2 and len(expected) == 4
             and max(abs(a-b) for a,b in zip(p,r)) <= 1,
             "actual ordered delivery/coordinates")
        need(roi[0] <= r[0] < roi[0]+roi[2] and roi[1] <= r[1] < roi[1]+roi[3],
             "real input inside the proved synthetic ROI")
        if index:
            need(posted["time"] > events[2*index-1]["time"], "ordered drag timestamps")
            origin = points[0]
            actual = [(min(origin[0],r[0])-roi[0])*scale,
                      (roi[1]+roi[3]-max(origin[1],r[1]))*scale,
                      (max(origin[0],r[0])-roi[0])*scale,
                      (roi[1]+roi[3]-min(origin[1],r[1]))*scale]
            need(max(abs(a-b) for a,b in zip(actual,expected)) <= scale,
                 "independent delivered-point geometry")
            drags.append({"time": received["time"], "expected": actual})
        points.append(r)
    origin = points[0]
    need(len({tuple(p) for p in points}) >= 21
         and any(p[0]<origin[0] and p[1]<origin[1] for p in points[1:])
         and any(p[0]>origin[0] and p[1]>origin[1] for p in points[1:])
         and any(b["time"]-a["time"] >= .08 for a,b in zip(drags,drags[1:])),
         "actual reversal, enlargement and stationary hold")
    frames = receipt.get("frames", [])
    baseline = receipt.get("baselineFrame", {})
    calibration = receipt.get("innerCalibrationFrame", {})
    base_alpha = baseline.get("outside", [])
    need(baseline.get("completeAlpha") is True and baseline.get("lowCount") == 0
         and len(base_alpha) == 4 and all(type(x) is int and 35 <= x <= 51 for x in base_alpha)
         and calibration.get("completeAlpha") is True and calibration.get("lowCount", 0) > 30
         and finite(calibration.get("presentation")), "complete-frame transparent calibration")
    def complete(f):
        return (f.get("completeAlpha") is True and finite(f.get("presentation"))
                and finite(f.get("received")) and abs(f["received"] - f["presentation"]) < 1
                and len(f.get("outside", [])) == 4
                and isinstance(f.get("alphaSHA256"), str) and len(f["alphaSHA256"]) == 64)
    need(finite(receipt.get("cancelRequestedTime")) and finite(receipt.get("measurementEndTime"))
         and drags[-1]["time"] <= receipt["measurementEndTime"] <= receipt["cancelRequestedTime"],
         "measurement/cancellation clock")
    end = receipt["measurementEndTime"]
    if receipt.get("frameOverflow") is not False or receipt.get("leftButtonReleased") is not True:
        return {"status": "PARTIAL", "reason": "Frame queue overflow or physical button release not proved."}
    if any(not finite(f.get("presentation")) and f.get("idle") is not True and finite(f.get("received"))
           and calibration["presentation"] <= f["received"] <= end for f in frames):
        return {"status": "PARTIAL", "reason": "Stream returned an unsequenced active frame status."}
    if any(finite(f.get("presentation")) and calibration["presentation"] <= f["presentation"] <= end
           and not complete(f) and f.get("idle") is not True for f in frames):
        return {"status": "PARTIAL", "reason": "Stream reported a non-idle incomplete frame during the held drag."}
    during = [f for f in frames if complete(f) and calibration["presentation"] <= f["presentation"] <= end]
    if not during or not any(f.get("alphaSHA256") == calibration.get("alphaSHA256") for f in during):
        return {"status": "PARTIAL", "reason": "No continuous complete calibrated sample series."}
    times = [f["presentation"] for f in during]
    if any(b <= a for a,b in zip(times,times[1:])):
        return {"status": "PARTIAL", "reason": "Complete frame timestamps did not increase."}
    deviations = [abs(a-b) for f in during for a,b in zip(f["outside"], base_alpha)]
    if max(deviations, default=0) > 2:
        return {"status": "FAIL", "reason": "Actual owned selector outside alpha changed during held drag.",
                "outsideAlphaMaxDeviation": max(deviations)}
    if any(f.get("lowCount", 0) <= 0 or len(f.get("interior", [])) != 9
           or any(type(x) is not int or not 1 <= x <= 12 for x in f["interior"]) for f in during):
        return {"status": "FAIL", "reason": "A complete owned selector frame lost its calibrated region alpha."}
    # A frame can follow delivery only after WindowServer draws it. Match its
    # independently observed bounds to the event that precedes it rather than
    # pretending that a posted input itself was rendered.
    errors, delays, matched = [], [], 0
    previous_match = -1
    for i, event in enumerate(drags):
        deadline = drags[i+1]["time"] + 1/60 if i+1 < len(drags) else end
        candidates = [(j,f) for j,f in enumerate(during) if j > previous_match
                      and event["time"] <= f["presentation"] <= deadline and len(f.get("lowBounds", [])) == 4]
        matches = [(max(abs(x-y) for x,y in zip(f["lowBounds"], event["expected"])), f["presentation"], j)
                   for j,f in candidates]
        hits = [(e,t,j) for e,t,j in matches if e <= 3 * scale]
        if hits:
            error, time, previous_match = min(hits, key=lambda hit: hit[1])
            errors.append(error); delays.append((time-event["time"])*1000); matched += 1
    gaps = [(b-a)*1000 for a,b in zip(times,times[1:])]
    # A planned stationary hold and the final stable dwell do not demand a new
    # compositor frame. Count missing intervals only within moving segments.
    moving_gaps = []
    segments, start = [], drags[0]["time"]
    for a,b in zip(drags, drags[1:]):
        if b["time"]-a["time"] > .08:
            segments.append((start,a["time"])); start=b["time"]
    segments.append((start,drags[-1]["time"]))
    for a,b in zip(times,times[1:]):
        if any(start <= a < b <= stop for start,stop in segments):
            moving_gaps.append((b-a)*1000)
    metrics = {"matchedDrags": matched, "completeFrames": len(during), "outsideAlphaMaxDeviation": max(deviations),
               "interiorAlphaPeak": max(max(f["interior"]) for f in during),
               "maxEdgeErrorPixels": max(errors, default=None), "maxDeliveryToFrameMS": max(delays, default=None),
               "maxCompleteFrameGapMS": max(gaps, default=None), "maxMovingFrameGapMS": max(moving_gaps, default=None)}
    if matched != 24 or not moving_gaps or max(moving_gaps) > 2*1000/60 or max(delays, default=float("inf")) > 2*1000/60:
        return {"status": "PARTIAL", "reason": "Native frame/geometry timing coverage is insufficient for a continuity PASS.",
                "metrics": metrics}
    return {"status": "PASS", "scope": "Independent owned selector alpha/geometry only; not composited desktop or cross-display presentation",
            "metrics": metrics}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "build/experience-v24/native")
    parser.add_argument("--identity", default="-")
    parser.add_argument("--empty-desktop", action="store_true",
                        help="Temporarily hide and restore other regular apps for a real empty-desktop return")
    capture = parser.add_mutually_exclusive_group()
    capture.add_argument("--capture-rollover", action="store_true",
                         help="Opt in to the bounded owned Nearpane capture rollover probe")
    capture.add_argument("--capture-continuity", action="store_true",
                         help="Observe one cancelled physical selector drag, only on a disposable hosted Mac")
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
    env.pop("NEARPANE_EXPERIENCE_V24_CAPTURE_CONTINUITY", None)
    continuity_hosted = (args.capture_continuity and os.environ.get("GITHUB_ACTIONS") == "true"
                         and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted")
    if continuity_hosted:
        env["NEARPANE_EXPERIENCE_V24_CAPTURE_CONTINUITY"] = token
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
    if args.capture_continuity and result == 0 and receipt.get("status") == "PASS":
        path = output / "capture-continuity.json"
        if not continuity_hosted:
            path.write_text(json.dumps({"status": "NOT_RUN", "sourceCommit": revision,
                "reason": "Selector continuity requires a disposable GitHub-hosted desktop."}) + "\\n")
        try:
            value = json.loads(path.read_text())
            qualified = validate_capture_continuity(value, revision)
            (output / "capture-continuity-qualification.json").write_text(
                json.dumps(qualified, indent=2) + "\\n")
            print(json.dumps({"selectorContinuity": qualified}))
            if qualified["status"] == "FAIL":
                return 3
        except (OSError, ValueError, RuntimeError, TypeError, KeyError) as exc:
            print(str(exc), file=sys.stderr)
            return 3
    return result or (0 if receipt.get("status") == "PASS" else 3)



if __name__ == "__main__":
    raise SystemExit(main())
