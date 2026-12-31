#!/usr/bin/env python3
"""Bounded capability probe. Retains JSON only, never screenshots or TCC changes.

Run last in a disposable native job, after its other GUI fixtures have closed:
  python3 scripts/acceptance/native-screenshot-controls.py --output /absolute/output
NOT_RUN and observed negative results are evidence, not release gate failures.
Do not run later GUI fixtures when desktopReadyForFollowingGUI is false/unknown.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import sys
import tempfile
import time


def stop_owned_group(child):
    """Only the session created for this exact child; never a system UI service."""
    signals = []
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(child.pid, sig)
            signals.append(signal.Signals(sig).name)
        except ProcessLookupError:
            break
        try:
            child.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            pass
    return signals


def stop_native_probe(child):
    """Signal only the probe and screencapture CLI in its private session.

    Never signal the Screenshot UI service, including one launched in this
    session. A residual selector is evidence that must remain observable.
    """
    signalled = []
    inspection_ok = True
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            listing = subprocess.run(["/bin/ps", "-ww", "-axo", "pid=,pgid=,comm="],
                                     capture_output=True, text=True, timeout=0.6, check=True)
            for line in listing.stdout.splitlines():
                fields = line.split(maxsplit=2)
                if len(fields) != 3:
                    continue
                pid, group, executable = fields
                if int(group) == child.pid and executable in ("/usr/sbin/screencapture", "screencapture"):
                    try:
                        os.kill(int(pid), sig)
                        signalled.append({"pid": int(pid), "signal": signal.Signals(sig).name})
                    except ProcessLookupError:
                        pass
        except (OSError, ValueError, subprocess.SubprocessError):
            inspection_ok = False
        if sig == signal.SIGTERM:
            time.sleep(0.05)
    probe_signals = []
    if child.poll() is None:
        child.terminate()
        probe_signals.append("SIGTERM")
        try:
            child.wait(timeout=0.3)
        except subprocess.TimeoutExpired:
            child.kill()
            probe_signals.append("SIGKILL")
    return {"ownedCaptureSignals": signalled, "probeSignals": probe_signals,
            "cleanupInspectionCompleted": inspection_ok, "sharedScreenshotUIUntouched": True}


def run_owned(command, timeout, native=False):
    child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, start_new_session=True)
    timed_out = False
    cleanup = None
    try:
        output, _ = child.communicate(timeout=max(0.1, timeout))
    except subprocess.TimeoutExpired:
        timed_out = True
        cleanup = stop_native_probe(child) if native else stop_owned_group(child)
        output, _ = child.communicate(timeout=1)
    if cleanup is None:
        cleanup = stop_native_probe(child) if native else stop_owned_group(child)
    return {"returnCode": child.returncode, "timedOut": timed_out,
            "cleanup": cleanup, "outputTail": output[-6000:]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    from desktop_policy import require_isolated
    require_isolated()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True, mode=0o700)
    receipt = output / "receipt.json"
    started = time.monotonic()
    deadline = started + 120
    report = {"schema": 1, "status": "NOT_RUN", "purpose": "native Screenshot capability observation",
              "releaseGate": False, "imagesRetained": False, "desktopReadyForFollowingGUI": None}
    receipt.write_text(json.dumps(report, sort_keys=True) + "\n")
    if sys.platform != "darwin":
        report["reason"] = "macOS-required"
    else:
        stage = None
        try:
            with tempfile.TemporaryDirectory(prefix="nearpane-native-screenshot-") as temporary:
                stage = Path(temporary)
                bundle = stage / "NearpaneScreenshotProbe.app"
                binary = bundle / "Contents/MacOS/NearpaneScreenshotProbe"
                binary.parent.mkdir(parents=True)
                (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleIdentifier": "com.nearpane.acceptance.native-screenshot-controls",
                    "CFBundleExecutable": binary.name,
                    "CFBundleName": "Nearpane Screenshot Capability Probe",
                    "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
                    "NSPrincipalClass": "NSApplication", "NSHighResolutionCapable": True,
                    "LSUIElement": True,
                }))
                source = Path(__file__).with_suffix(".swift")
                cursor_identity = source.parent / "native-spaces/pair-pointer-cursor.swift"
                point_ownership = source.parent / "public-000-ui.swift"
                build = run_owned(["xcrun", "swiftc", "-parse-as-library", "-D", "NEARPANE_PUBLIC_UI_LIBRARY",
                                   str(source), str(cursor_identity), str(point_ownership), "-o", str(binary)],
                                  min(65, deadline - time.monotonic() - 16))
                report["build"] = build
                if build["returnCode"] != 0 or build["timedOut"]:
                    report["reason"] = "probe-build-unavailable"
                else:
                    signing = run_owned(["codesign", "--force", "--sign", "-", "--timestamp=none", str(bundle)],
                                        min(5, deadline - time.monotonic() - 16))
                    report["signing"] = signing
                    budget = min(85, int(deadline - time.monotonic() - 5))
                    if signing["returnCode"] != 0 or budget < 12:
                        report["reason"] = "probe-signing-or-runtime-budget-unavailable"
                    else:
                        images = stage / "images"
                        images.mkdir(mode=0o700)
                        runtime = run_owned([str(binary), str(receipt), str(images), str(budget)], budget + 2, native=True)
                        native = json.loads(receipt.read_text())
                        report.update(native)
                        report["runtime"] = runtime
                        if runtime["timedOut"] or runtime["returnCode"] != 0 or native.get("status") == "RUNNING":
                            report["status"] = "INCOMPLETE"
                            report["reason"] = "native-process-timeout-or-failure"
                            report["desktopReadyForFollowingGUI"] = None
                        report["temporaryImageFilesBeforeRunnerCleanup"] = len(list(images.iterdir()))
            report["temporaryDirectoryRemoved"] = True
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report["status"] = "INCOMPLETE"
            report["reason"] = type(error).__name__ + ": " + str(error)
        if stage is not None:
            report["temporaryDirectoryRemoved"] = not stage.exists()
            report["imagesRetained"] = False if not stage.exists() else "unknown-cleanup-failed"
    report["elapsedSeconds"] = round(time.monotonic() - started, 3)
    report["releaseGate"] = False
    receipt.write_text(json.dumps(report, sort_keys=True, separators=(",", ":")) + "\n")
    print(json.dumps(report, sort_keys=True, separators=(",", ":")))
    return 0  # Negative capability findings are not a new product/release gate.


if __name__ == "__main__":
    raise SystemExit(main())
