#!/usr/bin/env python3
"""Compile the unchanged Vision reader once; optionally replay an existing PNG."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import time

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--image", type=Path)
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    args.binary.parent.mkdir(parents=True, exist_ok=True)
    args.output = args.output.resolve()
    source = Path(__file__).with_name("lyric_lines.swift").resolve()
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / "vision-source.swift").write_bytes(source.read_bytes())
    report = {"status": "FAIL", "sourceSHA256": digest(source),
              "scope": "QA OCR preparation; no live capture, application launch or input",
              "sourcePath": str(source), "binaryPath": str(args.binary),
              "macOS": platform.mac_ver()[0], "machine": platform.machine(),
              "compileBudgetSeconds": 90, "executionBudgetSeconds": 35, "phases": {}}
    def run(name, command, timeout):
        started = time.monotonic()
        timed_out = False
        try:
            reply = subprocess.run(command, capture_output=True, timeout=timeout)
            code, stdout, stderr = reply.returncode, reply.stdout, reply.stderr
        except subprocess.TimeoutExpired as exc:
            code, stdout, stderr = 124, exc.stdout or b"", exc.stderr or b""
            timed_out = True
        (args.output / (name + "-stdout.log")).write_bytes(stdout)
        (args.output / (name + "-stderr.log")).write_bytes(stderr)
        report["phases"][name] = {"exitCode": code, "timedOut": timed_out,
                                  "seconds": round(time.monotonic() - started, 3)}
        if code:
            raise RuntimeError(name + " failed; see retained stdout/stderr")
        return stdout
    try:
        if args.binary.exists():
            raise RuntimeError("Refusing to reuse or overwrite an existing OCR executable")
        report["compilerVersion"] = run("compiler-version", ["xcrun", "swiftc", "--version"], 10).decode(errors="replace").strip()
        report["macOSSDK"] = run("sdk-version", ["xcrun", "--sdk", "macosx", "--show-sdk-version"], 10).decode(errors="replace").strip()
        run("compile", ["xcrun", "swiftc", str(source), "-o", str(args.binary)], 90)
        report["binarySHA256"] = digest(args.binary)
        if args.image:
            report["imageSHA256"] = digest(args.image)
            raw = run("replay", [str(args.binary), str(args.image.resolve())], 35)
            readings = json.loads(raw)
            if not isinstance(readings, list) or not readings:
                raise RuntimeError("Existing PNG replay did not produce text observations")
            report["rowCount"] = len(readings)
            (args.output / "replay-screen-text.json").write_bytes(raw)
            report["status"] = "PASS"
        else:
            report["status"] = "READY"
    except (OSError, ValueError, RuntimeError) as exc:
        report["reason"] = str(exc)
    finally:
        (args.output / "receipt.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report))
    return 0 if report["status"] in ("READY", "PASS") else 1

if __name__ == "__main__":
    raise SystemExit(main())
