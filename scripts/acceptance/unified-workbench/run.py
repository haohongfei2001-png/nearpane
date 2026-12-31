#!/usr/bin/env python3
"""Drive the packaged app's existing disposable native acceptance entry point.

This is run on an ephemeral macOS CI desktop. The original candidate is untouched;
an ad-hoc signed copy uses the existing alpha fixture identity. Captured UI is real
AppKit/SwiftUI, while library entries and playback state are explicitly fixtures.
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
                                       wait_for_host, write_receipt)


def main() -> int:
    repo = Path(__file__).resolve().parents[3]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    candidate = parser.parse_args().candidate.resolve()
    from desktop_policy import require_isolated
    require_isolated()
    output = repo / "build/unified-workbench-evidence"
    with fresh_evidence(output, "native-prepare.log", "native-workbench.log", "status-menu.json",
                        "app-startup.jsonl", "real-player"):
        return run(repo, output, candidate)


def run(repo: Path, output: Path, candidate: Path) -> int:
    session_id = str(uuid.uuid4())
    staging = repo / "build" / ("unified-workbench." + session_id)
    app = staging / "Nearpane.app"
    session = repo / "build/native-acceptance" / session_id
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    receipt = {
        "schema": 1,
        "sourceCommit": commit,
        "status": "RUNNING",
        "scope": "Packaged native UI / isolated fixture data / no real Spaces qualification",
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
        receipt["fixtureBundleID"] = "com.holdsnow.nearpane.alpha"
        env = dict(os.environ, NEARPANE_ACCEPTANCE_CHECKOUT=str(repo),
                   NEARPANE_WORKBENCH_EXPERIENCE=session_id)
        for mode, name, timeout in [
            ("--native-acceptance-prepare", "native-prepare.log", 45),
            ("--native-settings-readback", "native-workbench.log", 180),
        ]:
            with (output / name).open("w") as log:
                process = subprocess.Popen([str(binary), "--verify-bundled-resources", mode, session_id],
                                           cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT)
                code = wait_for_host(process, timeout=timeout, output=output, label=Path(name).stem)
            if code:
                raise RuntimeError(f"{mode} exited {code}; see {name}")
        verify_native_result(session, receipt, "workbench/native-workbench-receipt.json", compact_tray=True)
        receipt["status"] = "PASS"
    except Exception as error:
        receipt["status"] = "FAIL"
        receipt["error"] = str(error)
    finally:
        # Persist only the generated acceptance evidence, never a reusable fixture
        # library or an unknown system window/screen capture.
        if (session / "workbench").is_dir():
            shutil.copytree(session / "workbench", output / "native")
        if (session / "status-menu.json").is_file():
            shutil.copy2(session / "status-menu.json", output / "status-menu.json")
        if (session / "app-startup.jsonl").is_file():
            shutil.copy2(session / "app-startup.jsonl", output / "app-startup.jsonl")
        write_receipt(output / "runner-receipt.json", receipt)
        print(json.dumps(receipt, indent=2))
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
