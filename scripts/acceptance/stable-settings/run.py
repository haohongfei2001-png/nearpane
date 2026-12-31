#!/usr/bin/env python3
"""Exercise production settings in the existing disposable macOS acceptance profile.

Only the copied, ad-hoc signed candidate is launched. This checks native UI,
navigation and local settings, not signing, player I/O or system permission grants.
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
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from native_process_diagnostics import (fresh_evidence, require_exact_clean_candidate, verify_native_result,
                                       write_receipt)


def main() -> int:
    repo = Path(__file__).resolve().parents[3]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    candidate = parser.parse_args().candidate.resolve()
    from desktop_policy import require_isolated
    require_isolated()
    output = repo / "build/stable-settings-evidence"
    with fresh_evidence(output, "prepare.log", "native-settings.log"):
        return run(repo, output, candidate)


def run(repo: Path, output: Path, candidate: Path) -> int:
    session_id = str(uuid.uuid4())
    staging = repo / "build" / ("stable-settings." + session_id)
    app = staging / "Nearpane.app"
    session = repo / "build/native-acceptance" / session_id
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    receipt = {
        "schema": 1,
        "sourceCommit": commit,
        "status": "RUNNING",
        "scope": "Production native settings; isolated generated data; no release or system-permission qualification",
        "fixtureSession": session_id,
    }
    try:
        require_exact_clean_candidate(candidate, commit)
        receipt["candidateSHA256"] = hashlib.sha256((candidate / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()
        staging.mkdir(parents=True)
        subprocess.run(["/usr/bin/ditto", str(candidate), str(app)], check=True)
        info = app / "Contents/Info.plist"
        with info.open("rb") as stream:
            values = plistlib.load(stream)
        values["CFBundleIdentifier"] = "com.holdsnow.nearpane.alpha"
        values["NearpaneUnifiedWorkbenchCommit"] = commit
        with info.open("wb") as stream:
            plistlib.dump(values, stream)
        subprocess.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)], check=True, capture_output=True)
        binary = app / "Contents/MacOS/NearpaneHost"
        receipt["fixtureExecutableSHA256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
        env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(repo), NEARPANE_SETTINGS_EXPERIENCE=session_id)
        for mode, name, timeout in [
            ("--native-acceptance-prepare", "prepare.log", 45),
            ("--native-settings-readback", "native-settings.log", 150),
        ]:
            with (output / name).open("w") as log:
                process = subprocess.run([str(binary), "--verify-bundled-resources", mode, session_id],
                                         cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
            if process.returncode:
                raise RuntimeError(f"{mode} exited {process.returncode}; see {name}")
        verify_native_result(session, receipt, "settings-experience/native-settings-receipt.json")
        receipt["status"] = "PASS"
    except Exception as error:
        receipt["status"] = "FAIL"
        receipt["error"] = str(error)
    finally:
        if (session / "settings-experience").is_dir():
            shutil.copytree(session / "settings-experience", output / "native")
        write_receipt(output / "runner-receipt.json", receipt)
        print(json.dumps(receipt, indent=2))
        shutil.rmtree(staging, ignore_errors=True)
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
