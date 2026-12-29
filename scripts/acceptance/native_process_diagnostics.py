"""Shared candidate identity and bounded diagnostics for native runners."""
from __future__ import annotations

from contextlib import contextmanager
import fcntl
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile


@contextmanager
def fresh_evidence(output: Path, *owned: str):
    """Keep CI paths stable. Retire only runner outputs, not builds or test logs."""
    output.mkdir(parents=True, exist_ok=True)
    if output.is_symlink():
        raise ValueError("Refusing a linked evidence directory")
    with (output.parent / ("." + output.name + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        # Invalidate the previous verdict first, even if the new run never
        # reaches Host startup. Keep the old files together outside uploads.
        previous = None
        for pattern in ("runner-receipt.json", "runner-receipt.json.next", "native", "*-timeout.sample.*", *owned):
            for path in output.glob(pattern):
                if previous is None:
                    previous = Path(tempfile.mkdtemp(prefix="previous-" + output.name + "-", dir=output.parent))
                path.rename(previous / path.name)
        try:
            yield
        except (Exception, KeyboardInterrupt) as error:
            # A failed evidence copy or interrupted run must not leave a pass.
            write_receipt(output / "runner-receipt.json", {"status": "FAIL", "error": repr(error)})
            raise


def write_receipt(path: Path, receipt: dict) -> None:
    temporary = path.with_suffix(".json.next")
    temporary.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    temporary.replace(path)


def verify_capture_size(data, row):
    """Check the PNG itself. Stage Manager can return a valid thumbnail of a visible window."""
    if len(data) < 33 or not data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
        raise ValueError("Invalid PNG header: " + row["file"])
    pixels = (int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big"))
    recorded = (row.get("pixelsWide"), row.get("pixelsHigh"))
    if not all(type(n) is int and n > 0 for n in recorded) or pixels != recorded:
        raise ValueError(f"PNG size {pixels} differs from receipt {recorded}: {row['file']}")
    points = (row.get("captureWidth"), row.get("captureHeight"))
    scale = row.get("captureScale")
    if (type(scale) not in (int, float) or scale not in (1, 2)
            or not all(type(n) in (int, float) and 0 < n < 2**31 for n in points)
            or any(abs(px / scale - pt) > 2 for px, pt in zip(pixels, points))):
        raise ValueError(f"Non-native window capture {pixels} px for {points} pt at {scale}x: {row['file']}")


def verify_native_captures(native: Path, shots, *, gallery=False, hosted_display=None):
    """Use the same on-disk pixels for the first verdict and every later review."""
    def require(ok, detail):
        if not ok:
            raise ValueError(f"{native.name}: {detail}")

    require(isinstance(shots, list) and shots, "missing native screenshots")
    seen, snapshots = set(), []

    def image(row, *, nested=False):
        file = row.get("file") if isinstance(row, dict) else None
        require(isinstance(file, str) and Path(file).name == file and file.endswith(".png")
                and file not in seen, "missing, duplicate or unsafe screenshot path")
        seen.add(file)
        target = native / file
        require(not target.is_symlink() and target.is_file(), f"missing or linked screenshot {file}")
        data = target.read_bytes()
        require(hashlib.sha256(data).hexdigest() == row.get("sha256"), f"changed screenshot {file}")
        verify_capture_size(data, row)
        # The sidebar's nested captures come from its explicit -l window calls.
        method = row.get("method", "WindowServer screencapture" if nested else None)
        if method == "Native NSView cacheDisplay of visible NSWindow (screen capture unavailable)":
            snapshots.append(file)
        else:
            require(method == "WindowServer screencapture", f"unexpected capture method {file}")
        if not gallery:
            require(row.get("windowServerVisible") is True, f"window was not visible for {file}")

    # Local evidence is window-only. The disposable runner pairs each panel with
    # its own desktop. Check those bytes too, without counting them as windows.
    hosted = hosted_display is not None
    if hosted:
        require(gallery and isinstance(hosted_display, dict), "unexpected desktop scope")
        width, height, scale = (hosted_display.get(k) for k in ("width", "height", "scale"))
        require(all(type(n) in (float, int) and 0 < n < 2**31 for n in (width, height, scale))
                and scale in (1, 2), "invalid desktop geometry")
    external = {p.name for p in native.glob("*.png")
                if p.name.endswith(("-desktop.png", "-context.png", "-composited.png"))}
    require(hosted or not external, "external desktop pixels")
    for row in shots:
        require(isinstance(row, dict) and not {"context", "composited"}.intersection(row)
                and ("desktop" in row) == hosted, "invalid or external screenshot")
        image(row)
        if hosted:
            scene, desktop = row.get("scene"), row["desktop"]
            require(isinstance(scene, str) and scene and row["file"] == scene + "-sidebar.png"
                    and isinstance(desktop, dict) and desktop.get("file") == scene + "-desktop.png"
                    and desktop["file"] in external, "unpaired desktop")
            require((desktop.get("pixelsWide"), desktop.get("pixelsHigh")) == (width * scale, height * scale),
                    "desktop size differs from display")
            external.remove(desktop["file"])
            image(dict(desktop, captureWidth=width, captureHeight=height, captureScale=scale), nested=True)
        if gallery:
            boundary = row.get("captureBoundary")
            require(isinstance(boundary, dict) and boundary.get("passed") is True, "missing capture boundary")
            for key in ("writingBoard", "captureMenu", "lyricsViewport"):
                if key in row:
                    image(row[key].get("screenshot") if isinstance(row[key], dict) else None, nested=True)
            if "scrolledSidebar" in row:
                image(row["scrolledSidebar"], nested=True)
    require(not external, "unclaimed desktop pixels")
    return len(seen) - len(snapshots) - (len(shots) if hosted else 0), snapshots


def verify_native_result(session: Path, receipt: dict, relative: str, *, compact_tray=False) -> None:
    """Bind native results to this fixture and the actual compact tray capture."""
    marker = json.loads((session / "session.json").read_text())
    path = session / relative
    native = json.loads(path.read_text())
    if (marker["session"].lower() != receipt["fixtureSession"] or
            marker["executableSHA256"] != receipt["fixtureExecutableSHA256"] or
            native["sourceCommit"] != receipt["sourceCommit"] or native["status"] != "PASS"):
        raise RuntimeError("Missing passing native result for this candidate and session")
    try:
        verify_native_captures(path.parent, native.get("screenshots"))
    except (OSError, ValueError) as error:
        raise RuntimeError(str(error)) from error
    if compact_tray:
        name = "13-menu-camera-two-key-height.png"
        checks = [row.get("passed") for row in native["checks"] if row.get("check") == "compact-menu-four-thumbnails"]
        if len(checks) != 1 or checks[0] is not True or not any(row["file"] == name for row in native["screenshots"]):
            raise RuntimeError("Missing compact tray geometry or native capture")


def require_exact_clean_candidate(app: Path, revision: str) -> dict:
    """Validate the original package before adding any fixture metadata or signing."""
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    actual = info.get("NearpaneStageEngineSourceRevision")
    state = info.get("NearpaneStageEngineSourceState")
    if actual != revision or state != "clean":
        raise RuntimeError(
            f"Candidate source mismatch: expected {revision} (clean), got {actual} ({state})"
        )
    if info.get("CFBundleExecutable") != "NearpaneHost" or not (app / "Contents/MacOS/NearpaneHost").is_file():
        raise RuntimeError("Candidate Host executable is absent or incorrect")
    return info


def wait_for_host(child: subprocess.Popen, *, timeout: float, output: Path, label: str) -> int:
    """Retain the original timeout failure, even if the Host exits during sampling."""
    try:
        try:
            return child.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            sample_live_host(child, output=output, label=label, host_timeout=timeout)
            raise
    finally:
        if child.poll() is None:
            child.kill()
            child.wait(timeout=10)


def sample_live_host(child: subprocess.Popen, *, output: Path, label: str, host_timeout: float) -> None:
    report = {"diagnosticOnly": True, "pid": child.pid, "hostTimeoutSeconds": host_timeout,
              "durationSeconds": 3, "intervalMilliseconds": 10, "samplerTimeoutSeconds": 12,
              "status": "NOT_RUN"}
    try:
        output.mkdir(parents=True, exist_ok=True)
        # No PID discovery: this unreaped direct child owns its PID even if it
        # exits during sampling. A completed child must never start a sampler.
        if child.poll() is not None:
            report["reason"] = "Host exited before timeout sampling"
        else:
            sample = output / (label + "-timeout.sample.txt")
            report["sampleFile"] = sample.name
            with (output / (label + "-timeout.sample.log")).open("w") as log:
                result = subprocess.run(["/usr/bin/sample", str(child.pid), "3", "10", "-file", str(sample)],
                                        stdout=log, stderr=subprocess.STDOUT, timeout=12, check=False)
            report.update(status="COMPLETE" if result.returncode == 0 else "FAILED", exit=result.returncode)
    except (OSError, subprocess.SubprocessError) as error:
        report.update(status="UNAVAILABLE", reason=str(error))
    try:
        (output / (label + "-timeout.sample.json")).write_text(json.dumps(report, indent=2) + "\n")
    except OSError as error:
        # A diagnostic write failure must not replace the original Host timeout.
        print("Host timeout sample could not be recorded: " + str(error), file=sys.stderr)
