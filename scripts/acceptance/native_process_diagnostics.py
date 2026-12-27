"""Shared candidate identity and bounded diagnostics for native runners."""
from __future__ import annotations

import json
from pathlib import Path
import plistlib
import subprocess
import sys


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
