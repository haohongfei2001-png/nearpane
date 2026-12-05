#!/usr/bin/env python3
"""Build three distinct ordinary apps; neither build nor signing launches them."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
ENGINE = ROOT / "Engine/nearpane-window-engine"
FRAMEWORKS = ("AppKit", "Foundation", "CoreGraphics", "ApplicationServices", "Security", "QuartzCore",
              "CoreFoundation", "Carbon", "ImageIO", "ScreenCaptureKit", "ColorSync")


def build_workspace(out, execute, reader=None):
    """Compile the guarded desktop borrower without building foreign fixtures."""
    out.mkdir(parents=True, exist_ok=True)
    read_only = ROOT / "Sources/CReadOnlySpaces"
    if reader is None:
        reader = out / "ci-workspace-reader.o"
        execute(["xcrun", "clang", "-c", str(read_only / "ReadOnlySpaces.c"), "-I", str(read_only / "include"),
                 "-o", str(reader)])
    workspace = out / "CIWorkspace"
    execute(["xcrun", "swiftc", "-parse-as-library", "-D", "SECONDARY_FOCUS_OBSERVER", "-import-objc-header",
             str(read_only / "include/ReadOnlySpaces.h"), str(HERE / "ci-workspace.swift"), str(HERE / "system-space-tiles.swift"),
             str(HERE / "rapid-cursor-readback.swift"), str(HERE.parent / "native-spaces/pair-pointer-cursor.swift"),
             str(HERE.parent / "observe-secondary-space-controls.swift"), str(reader),
             "-framework", "ColorSync", "-o", str(workspace)])
    identifier = "com.holdsnow.nearpane.independent-stage-ci-workspace"
    execute(["codesign", "--force", "--sign", os.environ.get("NP_ENGINE_FIXTURE_SIGN_IDENTITY", "-"),
             "--timestamp=none", "--identifier", identifier, str(workspace)])
    execute(["codesign", "--verify", "--strict", str(workspace)])
    return {"bundle": identifier, "executable": str(workspace),
            "sha256": hashlib.sha256(workspace.read_bytes()).hexdigest()}


def build(archive: Path, out: Path, *, controller_only=False, signed_measurement=False, stdout=None, stderr=None):
    out.mkdir(parents=True, exist_ok=False)
    apps = {}
    def execute(command):
        return subprocess.run(command, check=True, stdout=stdout, stderr=stderr)
    for name, bundle, source in (("FixtureA", "com.holdsnow.stage-engine-fixture-a", "fixture.m"),
                                  ("FixtureB", "com.holdsnow.stage-engine-fixture-b", "fixture.m"),
                                  ("Controller", "com.holdsnow.nearpane.independent-stage-controller", "controller.m")):
        if controller_only and name != "Controller":
            continue
        app = out / (name + ".app")
        executable = app / "Contents/MacOS" / name
        executable.parent.mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundlePackageType": "APPL", "CFBundleIdentifier": bundle, "CFBundleExecutable": name,
            "CFBundleName": name, "CFBundleVersion": "1", "NSPrincipalClass": "NSApplication",
            "LSUIElement": name == "Controller",
        }))
        command = ["xcrun", "clang", "-fobjc-arc", "-O1", "-Wall", "-Wextra", "-Werror",
                   "-I", str(ENGINE / "include"), "-I", str(ENGINE / "src/spaces"), str(HERE / source)]
        if name == "Controller":
            command += [str(archive)]
        command += [x for framework in FRAMEWORKS for x in ("-framework", framework)]
        execute(command + ["-lc++", "-o", str(executable)])
        execute(["codesign", "--force", "--sign", os.environ.get("NP_ENGINE_FIXTURE_SIGN_IDENTITY", "-"),
                 "--timestamp=none", "--identifier", bundle, str(app)])
        execute(["codesign", "--verify", "--strict", "--deep", str(app)])
        apps[name] = {"bundle": bundle, "app": str(app), "executable": str(executable),
                      "sha256": hashlib.sha256(executable.read_bytes()).hexdigest()}
    if not controller_only:
        native = HERE.parent / "native-spaces"
        reader, source, helper = out / "reader.o", out / "SplitViewHelper.swift", out / "SplitViewHelper"
        source.write_text("\n".join(path.read_text() for path in
            [HERE / "split-view-helper.swift", HERE / "split-menu-tracking.swift", native / "lifecycle-menu.swift"]))
        read_only = ROOT / "Sources/CReadOnlySpaces"
        execute(["xcrun", "clang", "-c", str(read_only / "ReadOnlySpaces.c"), "-I", str(read_only / "include"),
                 "-o", str(reader)])
        header = out / "split-acceptance.h"
        header.write_text('#include "ReadOnlySpaces.h"\n#import "r4-signed-host.h"\n')
        execute(["xcrun", "swiftc", "-parse-as-library", "-D", "SECONDARY_FOCUS_OBSERVER", "-import-objc-header",
                        str(header), "-Xcc", "-I" + str(read_only / "include"), "-Xcc", "-I" + str(HERE),
                        str(ROOT / "Sources/NearpaneUI/WallpaperRevealMonitor.swift"), str(HERE / "wallpaper-input-probe.swift"),
                        str(ROOT / "Sources/NearpaneUI/NativeSplitMembership.swift"),
                        str(source), str(HERE / "split-menu-presentation.swift"), str(HERE / "system-space-tiles.swift"), str(native / "split-picker-geometry.swift"),
                        str(native / "split-picker.swift"), str(HERE.parent / "observe-secondary-space-controls.swift"),
                        str(reader), "-framework", "ColorSync", "-o", str(helper)])
        identifier = "com.holdsnow.nearpane.independent-stage-split-helper"
        execute(["codesign", "--force", "--sign", os.environ.get("NP_ENGINE_FIXTURE_SIGN_IDENTITY", "-"),
                 "--timestamp=none", "--identifier", identifier, str(helper)])
        execute(["codesign", "--verify", "--strict", str(helper)])
        apps["SplitViewHelper"] = {"bundle": identifier, "executable": str(helper),
                                   "sha256": hashlib.sha256(helper.read_bytes()).hexdigest()}
        apps["CIWorkspace"] = build_workspace(out, execute, reader)
    if signed_measurement:
        observer = out / "FeedbackFrames"
        execute(["xcrun", "swiftc", "-O", "-parse-as-library", "-D", "R4_SIGNED_OBSERVER", "-import-objc-header",
                 str(HERE / "r4-signed-host.h"), str(HERE / "feedback-frames.swift"), "-o", str(observer)])
        identifier = "com.holdsnow.nearpane.independent-stage-feedback"
        execute(["codesign", "--force", "--sign", os.environ.get("NP_ENGINE_FIXTURE_SIGN_IDENTITY", "-"),
                 "--timestamp=none", "--identifier", identifier, str(observer)])
        execute(["codesign", "--verify", "--strict", str(observer)])
        apps["FeedbackFrames"] = {"bundle": identifier, "executable": str(observer),
                                  "sha256": hashlib.sha256(observer.read_bytes()).hexdigest()}
    revision = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "HEAD"], text=True).strip()
    dirty = subprocess.check_output(["git", "-C", ROOT, "status", "--porcelain", "--untracked-files=all"], text=True).strip()
    (out / "build.json").write_text(json.dumps({"schema": 1, "apps": apps, "sourceRevision": revision, "sourceState": "modified" if dirty else "clean",
        "archiveSHA256": hashlib.sha256(archive.read_bytes()).hexdigest()}, indent=2) + "\n")
    return apps


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--signed-measurement", action="store_true", help="include the signed external feedback frame observer")
    p.add_argument("--workspace-only", action="store_true")
    p.add_argument("path", type=Path)
    p.add_argument("output", type=Path, nargs="?")
    a = p.parse_args()
    if a.workspace_only and a.output is None and not a.signed_measurement:
        print(json.dumps(build_workspace(a.path.resolve(), lambda command: subprocess.run(command, check=True)), indent=2))
    elif not a.workspace_only and a.output is not None:
        print(json.dumps(build(a.path.resolve(strict=True), a.output.resolve(), signed_measurement=a.signed_measurement), indent=2))
    else:
        p.error("use <archive> <output> or --workspace-only <output>")
