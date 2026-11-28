#!/usr/bin/env python3
"""Run native visual acceptance with real, restored CI display preferences."""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import time


def main() -> int:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Environment preparation is restricted to disposable GitHub Actions runners.")
    if len(sys.argv) < 2:
        raise SystemExit("Usage: environment.py <candidate.app> [run.py arguments]")
    repo = Path(__file__).resolve().parents[3]
    output = repo / "build/sidebar-desktop-evidence"
    output.mkdir(parents=True, exist_ok=True)
    helper = output / "native-environment"
    receipt = {"schema": 1, "status": "RUNNING", "commands": [], "requestedResolution": [1920, 1080]}
    original = None
    preference = None
    preference_attempted = False
    mode_attempted = False

    def run(command: list[str], *, check: bool = True, timeout: int = 90) -> subprocess.CompletedProcess:
        result = subprocess.run(command, cwd=repo, capture_output=True, text=True, timeout=timeout)
        receipt["commands"].append({"argv": command, "exitCode": result.returncode, "stderr": result.stderr[-2000:]})
        if check and result.returncode:
            raise RuntimeError(f"Command failed ({result.returncode}): {command[0]}: {result.stderr[-1000:]}")
        return result

    def native() -> dict:
        return json.loads(run([str(helper), "query"]).stdout)

    try:
        run(["xcrun", "swiftc", "-swift-version", "5", str(Path(__file__).with_name("Environment.swift")), "-o", str(helper)])
        original = native()
        observed = run(["defaults", "read", "com.apple.universalaccess", "reduceTransparency"], check=False)
        preference = observed.stdout.strip() if observed.returncode == 0 else None
        if preference is not None and preference.lower() not in ("0", "1", "true", "false", "yes", "no"):
            raise RuntimeError("Original reduceTransparency preference is not a boolean; no changes made.")
        receipt["original"] = {"native": original, "reduceTransparencyPreference": preference}
        eligible = [mode for mode in original["availableModes"] if mode["width"] == 1920 and mode["height"] == 1080]
        selected = max(eligible, key=lambda mode: (mode["pixelWidth"], mode["refreshRate"])) if eligible else None
        receipt["resolutionSupported"] = selected is not None
        if selected and selected["id"] != original["currentMode"]["id"]:
            mode_attempted = True
            receipt["modeChange"] = json.loads(run([str(helper), "set", str(selected["id"])], check=False).stdout)
        preference_attempted = True
        run(["defaults", "write", "com.apple.universalaccess", "reduceTransparency", "-bool", "false"])
        for _ in range(10):
            active = native()  # Fresh native process reads the real NSWorkspace policy.
            if active["reduceTransparency"] is False:
                break
            time.sleep(0.3)
        receipt["active"] = active
        if active["reduceTransparency"] is not False:
            raise RuntimeError("Native NSWorkspace still reports Reduce Transparency; visual acceptance was not started.")
        capture = run([sys.executable, str(Path(__file__).with_name("run.py")), *sys.argv[1:]], check=False, timeout=540)
        (output / "environment-capture.log").write_text(capture.stdout + capture.stderr)
        if capture.returncode:
            raise RuntimeError(f"Native desktop acceptance exited {capture.returncode}; see environment-capture.log.")
        host = json.loads((output / "native/native-desktop-visual-receipt.json").read_text())
        receipt["hostObserved"] = {"reduceTransparency": host.get("reducesTransparency"), "display": host.get("display")}
        if host.get("reducesTransparency") is not False:
            raise RuntimeError("The running Host did not observe normal transparency; captures are not glass acceptance.")
        receipt["status"] = "PASS"
    except (Exception, KeyboardInterrupt) as error:
        receipt["status"] = "FAIL"
        receipt["error"] = str(error)
    finally:
        failures = []
        if preference_attempted:
            restore = ["defaults", "delete", "com.apple.universalaccess", "reduceTransparency"] if preference is None else [
                "defaults", "write", "com.apple.universalaccess", "reduceTransparency", "-bool",
                "true" if preference.lower() in ("1", "true", "yes") else "false"]
            try:
                run(restore)
            except Exception as error:
                failures.append(str(error))
        if mode_attempted and original:
            try:
                run([str(helper), "set", str(original["currentMode"]["id"])])
            except Exception as error:
                failures.append(str(error))
        if original:
            try:
                for _ in range(10):
                    restored = native()
                    if restored["reduceTransparency"] == original["reduceTransparency"]:
                        break
                    time.sleep(0.3)
                observed = run(["defaults", "read", "com.apple.universalaccess", "reduceTransparency"], check=False)
                final_preference = observed.stdout.strip() if observed.returncode == 0 else None
                receipt["restored"] = {"native": restored, "reduceTransparencyPreference": final_preference}
                if restored["currentMode"]["id"] != original["currentMode"]["id"]:
                    failures.append("Original display mode was not restored.")
                if restored["reduceTransparency"] != original["reduceTransparency"] or final_preference != preference:
                    failures.append("Original transparency preference/policy was not restored.")
            except Exception as error:
                failures.append(str(error))
        if failures:
            receipt["status"] = "FAIL"
            receipt["restoreErrors"] = failures
        (output / "environment.json").write_text(json.dumps(receipt, indent=2) + "\n")
        print(json.dumps({"environmentStatus": receipt["status"], "receipt": str(output / "environment.json")}))
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
