#!/usr/bin/env python3
"""Build or re-sign the ordinary measurement kit without launching its tools."""
import argparse
import hashlib
import importlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
ENGINE = ROOT / "Engine/nearpane-window-engine"
FRAMEWORKS = ("AppKit", "Foundation", "CoreGraphics", "ApplicationServices", "Security", "QuartzCore",
              "CoreFoundation", "Carbon", "ImageIO", "ScreenCaptureKit", "ColorSync")
KIT_IDENTIFIERS = {
    "FixtureA": "com.holdsnow.stage-engine-fixture-a",
    "FixtureB": "com.holdsnow.stage-engine-fixture-b",
    "Controller": "com.holdsnow.nearpane.independent-stage-controller",
    "SplitViewHelper": "com.holdsnow.nearpane.independent-stage-split-helper",
    "CIWorkspace": "com.holdsnow.nearpane.independent-stage-ci-workspace",
    "FeedbackFrames": "com.holdsnow.nearpane.independent-stage-feedback",
}


def resign(kit: Path, manifest_sha256: str, identity="installed-product"):
    """Relocate a verified cloud kit, seal it, then publish its new manifest atomically.

    The original CI ZIP and measurement-kit-build.json remain the recovery input;
    if any signature fails, build.json is unchanged and the kit must be re-extracted.
    """
    sys.path.insert(0, str(ROOT / "scripts"))
    release = importlib.import_module("public-release")
    require = release.require
    manifest_path = kit / "build.json"
    require(kit == kit.resolve(strict=True) and manifest_path == manifest_path.resolve(strict=True)
            and manifest_path.is_file(), "Measurement kit or manifest is redirected")
    raw = manifest_path.read_bytes()
    require(hashlib.sha256(raw).hexdigest() == manifest_sha256, "Cloud kit manifest differs from the input receipt")
    manifest = json.loads(raw)
    source = release.source_state()
    require(source == (manifest.get("sourceRevision"), "clean") and manifest.get("sourceState") == "clean",
            "Re-sign from the exact clean source used to build the kit")
    require(manifest.get("schema") == 1 and set(manifest.get("apps", {})) == set(KIT_IDENTIFIERS)
            and re.fullmatch(r"[a-f0-9]{64}", manifest.get("archiveSHA256", "")),
            "Expected the complete six-tool measurement kit")
    targets = []
    for name, identifier in KIT_IDENTIFIERS.items():
        # Runner paths are historical metadata; never use them as signing targets.
        app = name in ("FixtureA", "FixtureB", "Controller")
        bundle = kit / (name + ".app" if app else name)
        executable = bundle / "Contents/MacOS" / name if app else bundle
        row = manifest["apps"][name]
        require(bundle == bundle.resolve(strict=True) and executable == executable.resolve(strict=True)
                and executable.is_file() and row.get("bundle") == identifier
                and row.get("sha256") == release.sha(executable), "Cloud kit bytes changed: " + name)
        if app:
            info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
            require(info.get("CFBundleIdentifier") == identifier and info.get("CFBundleExecutable") == name,
                    "Cloud fixture bundle identity changed: " + name)
        release.bundle_signature(bundle, identifier, distribution=False)
        targets.append((name, identifier, bundle, executable, app))
    require(identity != "-", "Re-signing requires the authorized Developer ID identity")
    seal, distribution = release.signer(identity)
    require(distribution, "Measurement kit signer did not select Developer ID")
    for name, identifier, bundle, executable, app in targets:
        seal(bundle, identifier)
        release.bundle_signature(bundle, identifier, distribution=True)
        row = manifest["apps"][name]
        row.update(executable=str(executable), sha256=release.sha(executable))
        if app:
            row["app"] = str(bundle)
    require(release.source_state() == source, "Source changed while signing the measurement kit")
    manifest["signing"] = "DEVELOPER_ID"
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=kit, prefix=".build-", suffix=".json", delete=False) as output:
            temporary = Path(output.name)
            json.dump(manifest, output, indent=2)
            output.write("\n")
        os.replace(temporary, manifest_path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return {"signing": "DEVELOPER_ID", "sourceRevision": source[0], "buildManifest": str(manifest_path),
            "buildManifestSHA256": release.sha(manifest_path), "archiveSHA256": manifest["archiveSHA256"]}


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
    p.add_argument("--resign", action="store_true", help="relocate and Developer ID sign an existing complete kit; do not compile")
    p.add_argument("--identity", help="Developer ID SHA-1 or installed-product (re-signing only)")
    p.add_argument("--manifest-sha256", help="original measurementKit.buildManifestSHA256 from the CI input receipt")
    p.add_argument("path", type=Path)
    p.add_argument("output", type=Path, nargs="?")
    a = p.parse_args()
    if a.resign:
        if a.workspace_only or a.signed_measurement or a.output is not None or not a.manifest_sha256:
            p.error("use --resign --manifest-sha256 <original digest> [--identity <identity>] <kit>")
        print(json.dumps(resign(a.path.resolve(strict=True), a.manifest_sha256, a.identity or "installed-product"), indent=2))
    elif a.identity is not None or a.manifest_sha256 is not None:
        p.error("--identity and --manifest-sha256 apply only to --resign")
    elif a.workspace_only and a.output is None and not a.signed_measurement:
        print(json.dumps(build_workspace(a.path.resolve(), lambda command: subprocess.run(command, check=True)), indent=2))
    elif not a.workspace_only and a.output is not None:
        print(json.dumps(build(a.path.resolve(strict=True), a.output.resolve(), signed_measurement=a.signed_measurement), indent=2))
    else:
        p.error("use <archive> <output> or --workspace-only <output>")
