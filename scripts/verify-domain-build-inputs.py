#!/usr/bin/env python3
"""Reject packaging when the actual SwiftPM capture inputs use an old domain.

The source lock and generated directory alone cannot attest which directory the
build plan used. Read the compiler's input list, then authenticate those inputs.
This gate complements native result verification; it is not a binary proof.
"""
import hashlib
import json
import os
from pathlib import Path
import sys


def verify(root: Path, binary_dir: Path) -> str:
    root = root.resolve()
    pin = json.loads((root / "Dependencies/domains.lock.json").read_text())["domains"]["riftlet"]
    adaptation = pin["filteredCapture"]
    run_id = os.environ.get("NEARPANE_RUN_ID", "")
    if len(run_id) > 64 or any(not (c.isascii() and (c.isalnum() or c in "_-")) for c in run_id):
        raise ValueError("Invalid isolated run ID")
    cache = root / ("build/standalone." + run_id + "/cache" if run_id else ".build") / "domain-cache-v1"
    expected = cache / ("capture-" + pin["commit"] + "-" + pin["treeSHA256"] + "-" + adaptation["compiledSHA256"])
    sources_file = binary_dir / "RiftletCapture.build/sources"
    sources = [Path(line.strip()) for line in sources_file.read_text().splitlines() if line.strip()]
    if not sources or len(sources) != len(set(sources)):
        raise ValueError("Missing or duplicate actual RiftletCapture compiler inputs")
    if any(not path.is_absolute() or path.parent != expected or path.suffix != ".swift" for path in sources):
        raise ValueError("Actual RiftletCapture build inputs do not use current domain " + adaptation["compiledSHA256"])
    names = {path.name: path for path in sources}
    required = dict(adaptation["files"])
    required["InteractiveScreenshotFilteredCapture.swift"] = {"compiledSHA256": adaptation["addedSHA256"]}
    for name, spec in required.items():
        path = names.get(name)
        if path is None or hashlib.sha256(path.read_bytes()).hexdigest() != spec["compiledSHA256"]:
            raise ValueError("Actual compiled capture input is missing or differs from the lock: " + name)
    # Stable 0.0.19+ keeps historical file storage in Git, outside the app.
    # Check the real compile list as a stale build plan can bypass the manifest.
    source_list = binary_dir / "NearpaneTray.build/sources"
    tray = {Path(line.strip()).name for line in source_list.read_text().splitlines() if line.strip()}
    if not {"TrayModule.swift", "TraySurface.swift"}.issubset(tray):
        raise ValueError("Incomplete screenshot tray compiler inputs")
    retired = {
        "DownloadFileCollection.swift", "DroppedFileURLs.swift", "FileArchiveIndex.swift",
        "FileBoardInput.swift", "FileQuickLook.swift", "FileTrayModule.swift",
        "RetainedFileHistory.swift", "SavedFileAttachment.swift", "SavedFileAttachmentProgram.swift",
        "SavedFileIcon.swift", "TrayFiles.swift",
    }
    if retired & tray:
        raise ValueError("Retired file board in tray inputs: " + ", ".join(sorted(retired & tray)))
    return adaptation["compiledSHA256"]


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit("Usage: verify-domain-build-inputs.py SWIFTPM_BINARY_DIRECTORY")
    try:
        digest = verify(Path(__file__).resolve().parents[1], Path(sys.argv[1]))
    except (OSError, ValueError, KeyError, TypeError) as error:
        print("Refusing to package unverified SwiftPM domain inputs: " + str(error), file=sys.stderr)
        return 1
    print("Actual SwiftPM RiftletCapture input domain verified: " + digest)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
