#!/usr/bin/env python3
"""Embed the signed Saytile 1.0.0 local workers, never the separate app or a model."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
URL = "https://github.com/haohongfei2001-png/saytile/releases/download/v1.0.0/Saytile-1.0.0-arm64.dmg"
DMG = "60e4abf60618d510c7f99d8e92a6ec456f16840f22cc0fcd7eb74ac729c9dba2"
FILES = {
    "Helpers/SaytileSherpa": "4575a201b98cf5dd2481d03cec19c771d502e99563348259c2ac658dfc62ba9d",
    "Frameworks/libonnxruntime.dylib": "288f8fc025cd7fdc3c9b83f3f561957fe10f71268199a804fc1bc13a8653986b",
    "Frameworks/libsherpa-onnx-c-api.dylib": "387a51be0a5085bdd9e355a42836a42c52b58794438e77ea86ba7da7d750d2e0",
    "Helpers/SaytileModelWorker": "fc6a05714209b3971bf1d06b9f2bbdff7e2a4f27e7d723b56d00a46f989d1e9c",
    "Resources/default.metallib": "ba981ecf4fd7cdf808946c2be37b7eecff3a7b44eddbb9b7c8c51dc47b8b1617",
}

def check(path, expected):
    if path.is_symlink() or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        raise SystemExit("Unexpected Saytile input: " + path.name)

def prepare():
    # Only the pinned image is shared between worktrees. Each build verifies
    # its private input again before mounting, including in offline mode.
    cache = ROOT / ".build/saytile-021"
    cache.mkdir(parents=True, exist_ok=True)
    image = cache / "saytile.dmg"
    shared = Path.home() / "Library/Caches/Nearpane/BuildInputs" / (DMG + ".dmg")
    with tempfile.TemporaryDirectory(dir=cache) as temp:
        if not image.exists() and not image.is_symlink():
            stage = Path(temp) / "input.dmg"
            if shared.is_file() and not shared.is_symlink():
                shutil.copyfile(shared, stage)
            elif os.environ.get("NEARPANE_OFFLINE") == "1":
                raise SystemExit("Missing pinned Saytile 1.0.0. Run scripts/prepare-saytile-runtime.py --prepare-only with python3 online before the offline build.")
            else:
                subprocess.run(["/usr/bin/curl", "--proto", "=https", "--proto-redir", "=https",
                                "-fsSL", "--retry", "2", "--max-time", "240", "-o", stage, URL], check=True)
            check(stage, DMG)
            stage.replace(image)
        check(image, DMG)
        if not shared.exists():
            try:
                shared.parent.mkdir(parents=True, exist_ok=True)
                with tempfile.TemporaryDirectory(dir=shared.parent) as folder:
                    staged = Path(folder) / "verified.dmg"
                    shutil.copyfile(image, staged)
                    check(staged, DMG)
                    staged.replace(shared)
            except OSError:
                # Read-only user caches do not invalidate the checked local input.
                pass
    return image

def install(app):
    image = prepare()
    with tempfile.TemporaryDirectory(dir=image.parent) as temp:
        mount = Path(temp) / "volume"
        mount.mkdir()
        subprocess.run(["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-quiet",
                        "-mountpoint", mount, image], check=True)
        try:
            source = mount / "Saytile.app/Contents"
            subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", source.parent], check=True)
            for rel, digest in FILES.items():
                check(source / rel, digest)
                dst = app / "Contents" / rel
                dst.parent.mkdir(parents=True, exist_ok=True)
                if dst.exists() or dst.is_symlink():
                    raise SystemExit("Refusing to replace existing payload: " + rel)
                shutil.copy(source / rel, dst)
                check(dst, digest)
            shutil.copytree(source / "Resources/LocalASRLicenses", app / "Contents/Resources/LocalASRLicenses")
        finally:
            subprocess.run(["/usr/bin/hdiutil", "detach", "-quiet", mount], check=True)

if __name__ == "__main__":
    if sys.argv[1:] == ["--prepare-only"]:
        prepare()
    else:
        install(Path(sys.argv[1]))
