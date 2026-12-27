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


def verify_native_result(session: Path, receipt: dict, relative: str, *, compact_tray=False) -> None:
    """Bind native results to this fixture and the actual compact tray capture."""
    marker = json.loads((session / "session.json").read_text())
    path = session / relative
    native = json.loads(path.read_text())
    if (marker["session"].lower() != receipt["fixtureSession"] or
            marker["executableSHA256"] != receipt["fixtureExecutableSHA256"] or
            native["sourceCommit"] != receipt["sourceCommit"] or native["status"] != "PASS"):
        raise RuntimeError("Missing passing native result for this candidate and session")
    if compact_tray:
        name = "13-menu-camera-two-key-height.png"
        images = [row for row in native["screenshots"] if row.get("file") == name]
        checks = [row.get("passed") for row in native["checks"] if row.get("check") == "compact-menu-four-thumbnails"]
        if (len(checks) != 1 or checks[0] is not True or len(images) != 1 or
                images[0].get("sha256") != hashlib.sha256((path.parent / name).read_bytes()).hexdigest()):
            raise RuntimeError("Missing compact tray geometry or mismatched native capture")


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
