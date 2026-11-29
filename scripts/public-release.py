#!/usr/bin/env python3
"""Package the 0.0.0 public preset using the existing native build and signing tools.

This entry never installs an app, edits a keychain, publishes a Release, or treats
an engineering package as a public release. Notarization is a separate operation.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

import candidate_signing as signing
from domain_resources import source_receipt, verify_resources

ROOT = Path(__file__).resolve().parents[1]
TEAM = signing.gate.PRODUCT_SIGNING_TEAM
RELEASE_IDENTITY = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
VERSION = RELEASE_IDENTITY["CFBundleShortVersionString"]
BUILD = int(RELEASE_IDENTITY["CFBundleVersion"])
TAG = "nearpane-v" + VERSION
MODULE_TAG = f"nearpane-modules-{VERSION}-{BUILD}"
HOST_ID = "com.holdsnow.nearpane.alpha"
DOWNLOAD_BASE = "https://github.com/haohongfei2001-png/nearpane/releases/download/" + MODULE_TAG
MANUAL_UPDATE = "https://nearpane.com/#download"
MODULES = (
    ("lyrics", "com.holdsnow.nearpane.lyrictile", "LyricTile.nearmodule", True),
    ("riftlet", "com.holdsnow.nearpane.riftlet", "Riftlet.nearmodule", False),
)
REQUIRED_CHECKS = (
    "clean_install", "first_launch_no_unrelated_permissions", "real_music_playback",
    "real_music_pause_resume_seek_switch_exit", "real_artwork_and_lyrics",
    "riftlet_download_install", "system_screenshot_collection", "real_browser_attachment",
    "multiple_attachments_and_drag", "permission_deny_reauthorize_recover",
    "module_disable_delete_reinstall", "combined_modules", "four_edges_light_dark",
    "restart_and_data_preservation", "host_avoidance_disable_and_exit_restore",
    "no_unreleased_services_and_resource_health", "website_download_readback",
)
FORBIDDEN_HELPERS = ("NearpaneSpacesEngine", "NearpaneSpaceAction", "NearpaneCornerGuardian",
                     "NearpaneFrameController.app", "NearpaneFixtureWindows.app")
PUBLIC_ENTITLEMENTS = {"com.apple.security.automation.apple-events": True}
# Public resource release 462167680. These bytes have already been downloaded
# anonymously and verified; a rebuild at the same URL must reuse this exact seal.
PUBLISHED_RIFTLET = {
    "hostBuild": 100, "moduleTag": "nearpane-modules-0.0.0-100",
    "sourceRevision": "5df2029d0c7882cf87e8d8734d2b174609906e34",
    "hostExecutableSHA256": "c5df1181887b3b1eeb8a392e3b5ca0ce63601a2eea1fa310e8f539823b5a3f15",
    "sha256": "0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792",
    "byteCount": 284535,
}
# Append a new tag only after its original signed candidate and exact archive
# bytes have been verified, and before publishing that resource. Never replace
# a historical pin or infer a new one from the current build number.
PUBLISHED_RIFTLET_BY_TAG = {
    PUBLISHED_RIFTLET["moduleTag"]: PUBLISHED_RIFTLET,
    # Published build-101 bytes from the sole final candidate (Release 462330008).
    # The retired b0f2deb engineering package was not the published resource seal.
    "nearpane-modules-0.0.0-101": {
        "hostBuild": 101, "moduleTag": "nearpane-modules-0.0.0-101",
        "sourceRevision": "7f1a3166a0b5c5536fc07c0d0c6be726f16a2822",
        "hostExecutableSHA256": "725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1",
        "sha256": "03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81",
        "byteCount": 284533,
    },
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def cmd(*args):
    return signing.gate.cmd(*(str(arg) for arg in args))


def sha(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + "\n")


def write_plist(path, value):
    path.write_bytes(plistlib.dumps(value, sort_keys=False))


def info(path):
    return plistlib.loads((path / "Contents/Info.plist").read_bytes())


def source_state():
    revision = cmd("git", "-C", ROOT, "rev-parse", "HEAD").strip()
    dirty = cmd("git", "-C", ROOT, "status", "--porcelain", "--untracked-files=all", "--",
                "Package.swift", "Sources", "Products/LyricTile", "Engine", "Resources",
                "Dependencies", "scripts", "docs/release").strip()
    return revision, "modified" if dirty else "clean"


def file_inventory(root):
    inventory = {}
    for file in sorted(root.rglob("*")):
        relative = file.relative_to(root).as_posix()
        if file.is_symlink():
            require(root.resolve() in file.resolve(strict=True).parents,
                    "A packaged symlink leaves its bundle: " + relative)
            inventory[relative] = {"symlink": os.readlink(file)}
        elif file.is_file():
            inventory[relative] = {"sha256": sha(file), "byteCount": file.stat().st_size}
    return inventory


def inventory_digest(root):
    return hashlib.sha256(json.dumps(file_inventory(root), sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def archive_bundle(bundle, archive, *, module=False):
    require(not archive.exists(), "Refusing to replace an existing archive: " + str(archive))
    metadata = ["--norsrc", "--noextattr", "--noacl"] if module else ["--sequesterRsrc"]
    cmd("/usr/bin/ditto", "-c", "-k", "--keepParent", *metadata, bundle, archive)


def signer(identity):
    distribution = identity != "-"
    if distribution:
        listing = cmd("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
        if identity == "installed-product":
            identity = signing.product_fingerprint(listing)
        require(signing.require_developer_team(identity, listing) == TEAM,
                "The selected Developer ID certificate belongs to another team")

    def seal(path, identifier, entitlements=None):
        args = ["/usr/bin/codesign", "--force", "--sign", identity,
                "--timestamp" if distribution else "--timestamp=none", "--options", "runtime",
                "--identifier", identifier]
        if entitlements is None:
            cmd(*args, path)
        else:
            with tempfile.NamedTemporaryFile(suffix=".entitlements") as profile:
                profile.write(plistlib.dumps(entitlements)); profile.flush()
                cmd(*args, "--entitlements", profile.name, path)
        cmd("/usr/bin/codesign", "--verify", "--strict", path)
    return seal, distribution


def bundle_signature(bundle, identifier, *, distribution):
    cmd("/usr/bin/codesign", "--verify", "--strict", "--deep", bundle)
    display = cmd("/usr/bin/codesign", "-dv", "--verbose=4", bundle)
    require("Identifier=" + identifier in display.splitlines(), "Bundle signing identifier differs")
    if distribution:
        requirement = ('anchor apple generic and identifier "' + identifier + '" and '
                       'certificate leaf[subject.OU] = "' + TEAM + '" and '
                       'certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
        cmd("/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement, bundle)
        require("Authority=Developer ID Application:" in display and "Timestamp=" in display
                and "runtime" in display, "Distribution seal needs Developer ID, hardened runtime and timestamp")
    return display


def signed_binary_inventory(bundle, *, distribution):
    result = {}
    for path in sorted(bundle.rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as stream:
            macho = stream.read(4) in signing.gate.MAGICS
        if not macho:
            continue
        cmd("/usr/bin/codesign", "--verify", "--strict", path)
        display = cmd("/usr/bin/codesign", "-dv", "--verbose=4", path)
        architectures = cmd("/usr/bin/lipo", "-archs", path).strip().split()
        require("arm64" in architectures, "Missing Apple silicon slice: " + str(path))
        if distribution:
            require("TeamIdentifier=" + TEAM in display.splitlines() and "Timestamp=" in display
                    and "runtime" in display, "A nested binary lacks its distribution identity: " + str(path))
        result[path.relative_to(bundle).as_posix()] = {"sha256": sha(path), "architectures": architectures}
    require(bool(result), "Missing native executable inventory")
    return result


def published_riftlet_pin():
    pin = PUBLISHED_RIFTLET_BY_TAG.get(MODULE_TAG)
    if pin is not None:
        require(pin["hostBuild"] == BUILD and pin["moduleTag"] == MODULE_TAG,
                "Published Riftlet pin belongs to a different host build/tag")
    return pin


def requires_published_riftlet():
    return published_riftlet_pin() is not None


def published_riftlet_item(catalog, host_metadata, host_verification):
    validate_catalog(catalog)
    pin = published_riftlet_pin()
    require(pin is not None, "Published Riftlet reuse belongs to a different host build/tag")
    require(host_metadata.get("NearpaneSourceRevision") == pin["sourceRevision"] and
            host_verification.get("executableSHA256") == pin["hostExecutableSHA256"],
            "Reuse requires the original published resource candidate's signed Host")
    item = next(item for item in catalog["modules"] if item["id"] == "com.holdsnow.nearpane.riftlet")
    require(item["sha256"] == pin["sha256"] and
            item["byteCount"] == pin["byteCount"],
            "The sealed catalog does not pin the published Riftlet archive")
    return item


def resource_payload_inventory(bundle):
    """Compare codeless payload bytes, excluding only code-signature envelopes."""
    inventory = file_inventory(bundle)
    require(not any("symlink" in entry for entry in inventory.values()),
            "Published Riftlet resource reuse does not accept symlinks")
    for path in bundle.rglob("*"):
        if not path.is_file():
            continue
        with path.open("rb") as stream:
            require(stream.read(4) not in signing.gate.MAGICS, "Riftlet resource payload contains native code")
        if path.name == "Info.plist":
            require(not plistlib.loads(path.read_bytes()).get("CFBundleExecutable"),
                    "Riftlet resource payload declares an executable")
    return {path: entry for path, entry in inventory.items() if "_CodeSignature" not in PurePosixPath(path).parts}


def compare_resource_payloads(expected, published):
    current, frozen = resource_payload_inventory(expected), resource_payload_inventory(published)
    differences = sorted(path for path in current.keys() | frozen.keys() if current.get(path) != frozen.get(path))
    require(not differences, "Published Riftlet differs from the current staged payload: " + ", ".join(differences[:8]))
    return hashlib.sha256(json.dumps(current, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def verify_resource_archive_paths(archive, bundle_name):
    with zipfile.ZipFile(archive) as zipped:
        names = zipped.namelist()
        require(names and len(names) == len(set(names)), "Empty or duplicate module archive entries")
        for entry in zipped.infolist():
            parts = PurePosixPath(entry.filename).parts
            require(parts and parts[0] == bundle_name and ".." not in parts and "__MACOSX" not in parts
                    and "\\" not in entry.filename and ((entry.external_attr >> 16) & 0o170000) != 0o120000,
                    "Unsafe published module archive entry: " + entry.filename)
        require(zipped.testzip() is None, "Published module archive CRC failure")


def reuse_published_riftlet(candidate, staged_bundle, output, lock):
    pin = published_riftlet_pin()
    require(pin is not None, "Published Riftlet reuse belongs to a different host build/tag")
    original_app = candidate / "Nearpane.app"
    require(original_app.is_dir() and not original_app.is_symlink(), "Reuse needs the original signed Nearpane.app")
    original_verification = verify_app(original_app, distribution=True)
    original_catalog = json.loads((original_app / "Contents/Resources/OfficialModules.json").read_bytes())
    item = published_riftlet_item(original_catalog, info(original_app), original_verification)
    archive = candidate / item["archiveName"]
    require(archive.is_file() and not archive.is_symlink() and sha(archive) == item["sha256"]
            and archive.stat().st_size == item["byteCount"], "Published Riftlet archive bytes changed")
    verify_resource_archive_paths(archive, item["bundleName"])
    with tempfile.TemporaryDirectory(prefix="reuse-published-riftlet-", dir=output.parent) as directory:
        temporary = Path(directory)
        cmd("/usr/bin/ditto", "-x", "-k", archive, temporary)
        frozen = temporary / item["bundleName"]
        bundle_signature(frozen, item["bundleIdentifier"], distribution=True)
        verify_resources(frozen / "Contents/Resources", "riftlet", lock["domains"]["riftlet"])
        payload_digest = compare_resource_payloads(staged_bundle, frozen)
        # Replace only this newly constructed staging directory. The source App,
        # published archive, signature envelopes and catalog item are never edited.
        shutil.rmtree(staged_bundle)
        shutil.copytree(frozen, staged_bundle)
    destination = output / item["archiveName"]
    require(not destination.exists(), "Refusing to replace a module archive")
    shutil.copyfile(archive, destination)
    require(sha(destination) == item["sha256"] and destination.stat().st_size == item["byteCount"],
            "Copied published archive differs")
    bundle_signature(staged_bundle, item["bundleIdentifier"], distribution=True)
    write_json(output / "module-reuse.json", {"format": 1, "moduleID": item["id"],
        "publishedSourceRevision": pin["sourceRevision"], "publishedURL": item["url"],
        "archiveName": item["archiveName"], "sha256": item["sha256"], "byteCount": item["byteCount"],
        "sourceHostSeal": "PASS", "moduleDeveloperIDSeal": "PASS", "currentUpstreamLock": "PASS",
        "currentStagePayload": "PASS_EXACT_BYTES_EXCLUDING_ONLY_CODE_SIGNATURES",
        "payloadTreeSHA256": payload_digest, "archiveCopy": "PASS_EXACT_BYTES", "resigned": False})
    return item


def make_modules(app, output, seal, distribution, reuse_riftlet_from=None):
    resources = app / "Contents/Resources"
    lock = json.loads((ROOT / "Dependencies/domains.lock.json").read_bytes())
    verify_resources(resources, "riftlet", lock["domains"]["riftlet"])
    catalog = {"format": 1, "hostBuild": BUILD, "modules": []}
    modules = output / "modules"
    modules.mkdir()
    for slug, module_id, name, preinstalled in MODULES:
        bundle = modules / name
        target = bundle / "Contents/Resources"
        target.mkdir(parents=True)
        identifier = "com.holdsnow.nearpane.module." + slug
        write_plist(bundle / "Contents/Info.plist", {
            "CFBundleIdentifier": identifier, "CFBundleName": name.removesuffix(".nearmodule"),
            "CFBundlePackageType": "BNDL", "CFBundleShortVersionString": VERSION,
            "CFBundleVersion": str(BUILD), "NearpaneModuleID": module_id,
            "NearpaneMinimumHostBuild": BUILD, "NearpaneMaximumHostBuild": BUILD,
            "LSMinimumSystemVersion": "26.0",
        })
        if slug == "lyrics":
            shutil.move(resources / "MediaRemote", target / "MediaRemote")
            qualification = resources / "PlaybackClockQualification.json"
            if qualification.exists():
                shutil.move(qualification, target / qualification.name)
            write_json(target / "players.json", {"format": 1, "verification": "not_an_acceptance_receipt",
                "players": ["com.apple.Music", "com.spotify.client", "com.tencent.QQMusic", "com.netease.163music"]})
            seal(target / "MediaRemote/MediaRemoteAdapter.framework", "com.holdsnow.lyrictile.MediaRemoteAdapter")
        else:
            shutil.move(resources / "Riftlet_RiftletAdapters.bundle", target / "Riftlet_RiftletAdapters.bundle")
            shutil.copytree(resources / "Upstream/riftlet", target / "Upstream/riftlet")
            if reuse_riftlet_from is not None:
                catalog["modules"].append(reuse_published_riftlet(reuse_riftlet_from, bundle, output, lock))
                continue
        seal(bundle, identifier)
        bundle_signature(bundle, identifier, distribution=distribution)
        archive_name = f"Nearpane-{VERSION}-{BUILD}-{slug}.zip"
        archive = output / archive_name
        archive_bundle(bundle, archive, module=True)
        catalog["modules"].append({"id": module_id, "version": VERSION, "bundleName": name,
            "bundleIdentifier": identifier, "archiveName": archive_name, "sha256": sha(archive),
            "byteCount": archive.stat().st_size, "url": DOWNLOAD_BASE + "/" + archive_name,
            "teamID": TEAM, "minimumHostBuild": BUILD, "maximumHostBuild": BUILD,
            "preinstalled": preinstalled})
    write_json(resources / "OfficialModules.json", catalog)
    write_json(output / "OfficialModules.json", catalog)
    (resources / "BundledModules").mkdir()
    for item in catalog["modules"]:
        if item["preinstalled"]:
            shutil.copyfile(output / item["archiveName"], resources / "BundledModules" / item["archiveName"])
    return catalog


def prepare(source, output, identity, reuse_riftlet_from=None):
    require(sys.platform == "darwin", "Native public packaging requires macOS")
    require(source.name == "Nearpane.app" and source.is_dir() and not source.is_symlink(), "Expected a native Nearpane.app")
    require(not output.exists(), "Output already exists; preserve it and choose a new candidate directory")
    require(reuse_riftlet_from is None or requires_published_riftlet(),
            "No frozen Riftlet resource is registered for this build/tag; another tag's seal cannot be reused")
    require(identity == "-" or not requires_published_riftlet() or reuse_riftlet_from is not None,
            "This resource tag is frozen; Developer ID builds require --reuse-riftlet-from with its original signed candidate")
    revision, state = source_state()
    seal, distribution = signer(identity)
    require(not distribution or state == "clean", "Distribution signing requires an unchanged, committed source tree")
    output.mkdir(parents=True, mode=0o700)
    app = output / "Nearpane.app"
    cmd("/usr/bin/ditto", "--norsrc", "--noextattr", source, app)
    original = info(app)
    require(original.get("NearpaneStageEngineSourceRevision") == revision and
            original.get("NearpaneStageEngineSourceState") == state, "Native input was built from a different source state")
    resources, helpers = app / "Contents/Resources", app / "Contents/Helpers"
    # These are host-owned migration and basic boundary helpers, not a downloadable Riftlet dependency.
    (resources / "Profile").mkdir()
    for name in ("profile-migration.py", "profile_domains.py"):
        shutil.copyfile(ROOT / "scripts" / name, resources / "Profile" / name)
    (resources / "WorkRect").mkdir()
    shutil.copyfile(ROOT / "scripts/window-management.py", resources / "WorkRect/window-management.py")
    cmd(sys.executable, ROOT / "scripts/build-helper-runtime.py", app)
    catalog = make_modules(app, output, seal, distribution, reuse_riftlet_from)
    for relative in ("Nearpane_SaytileKit.bundle", "LocalASR", "ConnectionSample.pcm", "NativeSpaceActions"):
        path = resources / relative
        if path.is_symlink() or path.is_file(): path.unlink()
        elif path.is_dir(): shutil.rmtree(path)
    for name in FORBIDDEN_HELPERS:
        path = helpers / name
        if path.is_dir(): shutil.rmtree(path)
        elif path.exists(): path.unlink()
    metadata = info(app)
    for key in list(metadata):
        if key.startswith("SU") or key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription",
            "NSServices", "NearpaneStageEngineABI", "NearpaneSpacesEngineSHA256", "NearpaneSpaceActionSHA256",
            "NearpaneCornerGuardianSHA256", "NearpaneNativeAcceptanceSchema", "NearpaneP0DiagnosticPublicKey"):
            metadata.pop(key)
    metadata.update({"CFBundleIdentifier": HOST_ID, "CFBundleName": "Nearpane", "CFBundleDisplayName": "Nearpane",
        "CFBundleShortVersionString": VERSION, "CFBundleVersion": str(BUILD), "LSMinimumSystemVersion": "26.0",
        "LSMultipleInstancesProhibited": True, "NearpaneReleasePreset": VERSION,
        "NearpaneUpdateMode": "manual", "NearpaneManualUpdateURL": MANUAL_UPDATE,
        "NearpaneSourceRevision": revision, "NearpaneSourceState": state,
        "NSAppleEventsUsageDescription": "音乐板在你连接播放器时读取歌曲和播放状态，并执行你选择的播放控制。截图与文件板在你点击附加时访问浏览器草稿，不发送消息。"})
    write_plist(app / "Contents/Info.plist", metadata)
    (resources / "Release").mkdir()
    for name in ("PRIVACY.md", "INSTALL.md"):
        shutil.copyfile(ROOT / "docs/release/0.0.0" / name, resources / "Release" / name)
    shutil.copyfile(ROOT / "THIRD-PARTY-NOTICES.md", resources / "Release/THIRD-PARTY-NOTICES.md")
    for name, identifier in (("NearpaneDesktopReader", "NearpaneDesktopReader"),
                              ("NearpaneOrdinaryWindowController", "NearpaneOrdinaryWindowController"),
                              ("NearpaneAutomation", "com.holdsnow.nearpane.automation")):
        seal(helpers / name, identifier)
        if name == "NearpaneAutomation": metadata["NearpaneAutomationSHA256"]["Helpers/" + name] = sha(helpers / name)
        else: metadata[name + "SHA256"] = sha(helpers / name)
    write_plist(app / "Contents/Info.plist", metadata)
    # Sparkle is linked shared infrastructure; its network entry is disabled for this release.
    for relative, identifier in signing.gate.update_runtime.COMPONENTS:
        seal(app / relative, identifier)
    seal(app, HOST_ID, PUBLIC_ENTITLEMENTS)
    verification = verify_app(app, distribution=distribution)
    require(source_state() == (revision, state), "Source changed while creating the candidate")
    archive = output / f"Nearpane-{VERSION}-{BUILD}-arm64.zip"
    archive_bundle(app, archive)
    report = {"format": 1, "decision": "HOLD", "version": VERSION, "build": BUILD,
        "tag": TAG, "moduleTag": MODULE_TAG, "sourceRevision": revision, "sourceState": state, "app": verification,
        "signing": "DEVELOPER_ID" if distribution else "ADHOC_ENGINEERING_ONLY",
        "notarization": "NOT_RUN", "gatekeeper": "NOT_RUN", "realProductAcceptance": "NOT_RUN",
        "modules": catalog["modules"], "artifacts": {archive.name: {"sha256": sha(archive), "byteCount": archive.stat().st_size}}}
    if reuse_riftlet_from is not None:
        report["moduleReuse"] = json.loads((output / "module-reuse.json").read_bytes())
    write_json(output / "package-verification.json", report)
    write_json(output / "acceptance-template.json", {"format": 1, "sourceRevision": revision,
        "executableSHA256": verification["executableSHA256"],
        "checks": {name: {"status": "NOT_RUN", "evidence": []} for name in REQUIRED_CHECKS}})
    checksum_files(output)
    return report


def verify_app(app, *, distribution):
    metadata = info(app)
    require((metadata.get("CFBundleIdentifier"), metadata.get("CFBundleShortVersionString"), metadata.get("CFBundleVersion"))
            == (HOST_ID, VERSION, str(BUILD)), "Incorrect public application identity")
    require(metadata.get("NearpaneReleasePreset") == VERSION and metadata.get("NearpaneUpdateMode") == "manual"
            and metadata.get("NearpaneManualUpdateURL") == MANUAL_UPDATE, "Incorrect public preset or update channel")
    require(not any(key.startswith("SU") for key in metadata), "Public manual updates must not retain a Sparkle feed")
    require(not any(key in metadata for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSServices")),
            "Unreleased permissions or Services remain in the public application")
    resources = app / "Contents/Resources"
    require(not any((app / "Contents/Helpers" / name).exists() for name in FORBIDDEN_HELPERS), "Unreleased helper is present")
    require(not any((resources / name).exists() for name in
                   ("Nearpane_SaytileKit.bundle", "LocalASR", "ConnectionSample.pcm", "MediaRemote", "Riftlet_RiftletAdapters.bundle")),
            "A module payload remains embedded outside the official module manager")
    catalog = json.loads((resources / "OfficialModules.json").read_bytes())
    validate_catalog(catalog)
    expected = {item["archiveName"] for item in catalog["modules"] if item["preinstalled"]}
    require({p.name for p in (resources / "BundledModules").iterdir()} == expected, "Incorrect preinstalled module archive inventory")
    for item in catalog["modules"]:
        if item["preinstalled"]:
            path = resources / "BundledModules" / item["archiveName"]
            require(sha(path) == item["sha256"] and path.stat().st_size == item["byteCount"], "Bundled module differs from the signed catalog")
    bundle_signature(app, HOST_ID, distribution=distribution)
    signed = signing.gate.entitlements(app)
    require(signed == PUBLIC_ENTITLEMENTS, "Public Host entitlements differ from the first-release permission scope")
    binaries = signed_binary_inventory(app, distribution=distribution)
    signing.gate.app_icon.verify(app)
    return {"bundleIdentifier": HOST_ID, "version": VERSION, "build": BUILD,
            "executableSHA256": sha(app / "Contents/MacOS/NearpaneHost"), "bundleTreeSHA256": inventory_digest(app),
            "binaries": binaries, "scope": "package_integrity_not_product_acceptance"}


def validate_catalog(catalog):
    require(catalog.get("format") == 1 and catalog.get("hostBuild") == BUILD, "Incorrect official catalog format/build")
    entries = catalog.get("modules", [])
    require(len(entries) == 2 and {e.get("id") for e in entries} == {m[1] for m in MODULES}, "Incorrect official module scope")
    for slug, module_id, bundle_name, preinstalled in MODULES:
        e = next(item for item in entries if item["id"] == module_id)
        archive = f"Nearpane-{VERSION}-{BUILD}-{slug}.zip"
        require(e.get("bundleName") == bundle_name and e.get("archiveName") == archive and
                e.get("bundleIdentifier") == "com.holdsnow.nearpane.module." + slug and
                e.get("version") == VERSION and e.get("teamID") == TEAM and
                e.get("minimumHostBuild") == BUILD and e.get("maximumHostBuild") == BUILD and
                e.get("preinstalled") is preinstalled and e.get("url") == DOWNLOAD_BASE + "/" + archive,
                "Official module metadata changed")
        require(re.fullmatch(r"[a-f0-9]{64}", e.get("sha256", "")) and
                type(e.get("byteCount")) is int and 0 < e["byteCount"] < 150_000_000,
                "Invalid module size or digest")


def checksum_files(output):
    paths = sorted(p for p in output.iterdir() if p.is_file() and p.suffix in (".zip", ".dmg"))
    (output / "SHA256SUMS").write_text("".join(sha(p) + "  " + p.name + "\n" for p in paths))


def make_dmg(output, identity):
    app = output / "Nearpane.app"
    report = json.loads((output / "package-verification.json").read_bytes())
    distribution = report["signing"] == "DEVELOPER_ID"
    require(distribution == (identity != "-"), "DMG signing mode differs from the App")
    verify_app(app, distribution=distribution)
    app_stapled = distribution and subprocess.run(
        ["/usr/bin/xcrun", "stapler", "validate", str(app)], stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True).returncode == 0
    suffix = "-unnotarized" if distribution and not app_stapled else ""
    dmg = output / f"Nearpane-{VERSION}-{BUILD}-arm64{suffix}.dmg"
    require(not dmg.exists(), "DMG already exists; do not replace frozen candidate bytes")
    with tempfile.TemporaryDirectory(prefix="nearpane-dmg-") as work:
        stage = Path(work)
        cmd("/usr/bin/ditto", app, stage / "Nearpane.app")
        os.symlink("/Applications", stage / "Applications")
        shutil.copyfile(ROOT / "docs/release/0.0.0/INSTALL.md", stage / "安装说明.txt")
        cmd("/usr/bin/hdiutil", "create", "-volname", "Nearpane " + VERSION, "-srcfolder", stage,
            "-format", "UDZO", "-ov", dmg)
    seal, _ = signer(identity)
    if distribution:
        # codesign's disk-image format supports the same Developer ID identity.
        seal(dmg, HOST_ID + ".installer")
    report["installer"] = {"name": dmg.name, "appStapled": app_stapled,
                           "scope": "candidate_container_not_product_acceptance"}
    report["artifacts"][dmg.name] = {"sha256": sha(dmg), "byteCount": dmg.stat().st_size}
    write_json(output / "package-verification.json", report)
    checksum_files(output)
    return report


def notarize(output, profile, identity):
    report = json.loads((output / "package-verification.json").read_bytes())
    require(report["signing"] == "DEVELOPER_ID" and report["sourceState"] == "clean", "Only a frozen Developer ID package can be notarized")
    app = output / "Nearpane.app"
    verified = verify_app(app, distribution=True)
    require(verified["executableSHA256"] == report["app"]["executableSHA256"], "Candidate code changed before notarization")
    receipts = output / "notary"
    receipts.mkdir(exist_ok=True)
    # LyricTile contains a native framework; Riftlet's signed resource-only bundle
    # contains no separately executable native code and has no staple target.
    app_archive = output / f"Nearpane-{VERSION}-{BUILD}-arm64.zip"
    pre_staple = output / (app_archive.name + ".pre-staple")
    submissions = [(output / f"Nearpane-{VERSION}-{BUILD}-lyrics.zip", "lyrics"),
                   (pre_staple if pre_staple.exists() else app_archive, "app")]
    for archive, receipt_name in submissions:
        record = receipts / (receipt_name + ".json")
        if record.exists():
            data = json.loads(record.read_bytes())
            require(data.get("archiveSHA256") == sha(archive), "Recorded notary submission does not match candidate bytes")
            result = json.loads(cmd("/usr/bin/xcrun", "notarytool", "info", data["id"], "--keychain-profile", profile, "--output-format", "json"))
        else:
            result = json.loads(cmd("/usr/bin/xcrun", "notarytool", "submit", archive, "--keychain-profile", profile, "--wait", "--output-format", "json"))
        result["archiveSHA256"] = sha(archive)
        write_json(record, result)
        require(result.get("status") == "Accepted", "Apple did not accept notarization: " + archive.name)
    cmd("/usr/bin/xcrun", "stapler", "staple", app)
    cmd("/usr/bin/xcrun", "stapler", "validate", app)
    gatekeeper = cmd("/usr/sbin/spctl", "--assess", "--type", "execute", "--verbose=4", app)
    (receipts / "app-gatekeeper.txt").write_text(gatekeeper)
    require("accepted" in gatekeeper and "Notarized Developer ID" in gatekeeper, "Gatekeeper did not accept the notarized App")
    if not pre_staple.exists():
        app_archive.rename(pre_staple)
    if not app_archive.exists():
        archive_bundle(app, app_archive)
    # The final DMG contains the stapled App, then receives its own ticket.
    # Resume an existing accepted submission rather than uploading duplicate bytes.
    engineering_dmg = output / f"Nearpane-{VERSION}-{BUILD}-arm64-unnotarized.dmg"
    if engineering_dmg.exists():
        preserved = output / "engineering" / engineering_dmg.name
        preserved.parent.mkdir(exist_ok=True)
        require(not preserved.exists(), "An earlier unnotarized installer already exists in engineering evidence")
        engineering_dmg.rename(preserved)
    dmg = output / f"Nearpane-{VERSION}-{BUILD}-arm64.dmg"
    if not dmg.exists():
        make_dmg(output, identity)
    installer_receipt = receipts / "installer.json"
    if installer_receipt.exists():
        saved = json.loads(installer_receipt.read_bytes())
        require(sha(dmg) in {saved.get("archiveSHA256"), saved.get("stapledSHA256")},
                "Installer bytes differ from the recorded submission")
        response = json.loads(cmd("/usr/bin/xcrun", "notarytool", "info", saved["id"], "--keychain-profile", profile, "--output-format", "json"))
        response["archiveSHA256"] = saved["archiveSHA256"]
    else:
        response = json.loads(cmd("/usr/bin/xcrun", "notarytool", "submit", dmg, "--keychain-profile", profile, "--wait", "--output-format", "json"))
        response["archiveSHA256"] = sha(dmg)
    write_json(installer_receipt, response)
    require(response.get("status") == "Accepted", "Apple did not accept the installer")
    cmd("/usr/bin/xcrun", "stapler", "staple", dmg)
    cmd("/usr/bin/xcrun", "stapler", "validate", dmg)
    response["stapledSHA256"] = sha(dmg)
    write_json(installer_receipt, response)
    installer_gate = cmd("/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "--verbose=4", dmg)
    (receipts / "installer-gatekeeper.txt").write_text(installer_gate)
    require("accepted" in installer_gate and "Notarized Developer ID" in installer_gate,
            "Gatekeeper did not accept the notarized installer")
    inspect_installer(dmg, app)
    report = json.loads((output / "package-verification.json").read_bytes())
    report.update(notarization="ACCEPTED_APP_MODULE_AND_DMG", gatekeeper="PASS", decision="HOLD")
    report["app"] = verify_app(app, distribution=True)
    report["artifacts"] = {p.name: {"sha256": sha(p), "byteCount": p.stat().st_size}
                           for p in output.iterdir() if p.is_file() and p.suffix in (".zip", ".dmg")}
    write_json(output / "package-verification.json", report)
    checksum_files(output)
    return report


def inspect_installer(dmg, expected_app):
    """Read back the distribution container without installing or opening the app."""
    with tempfile.TemporaryDirectory(prefix="nearpane-installer-readback-") as folder:
        mount = Path(folder) / "volume"
        mount.mkdir()
        cmd("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, dmg)
        try:
            installed = mount / "Nearpane.app"
            require((mount / "Applications").is_symlink() and os.readlink(mount / "Applications") == "/Applications",
                    "Installer lacks the Applications drag target")
            require(file_inventory(installed) == file_inventory(expected_app),
                    "Installer app differs from the final signed and stapled candidate")
            verify_app(installed, distribution=True)
            cmd("/usr/bin/xcrun", "stapler", "validate", installed)
        finally:
            cmd("/usr/bin/hdiutil", "detach", mount)


def validate_acceptance(receipt, package, evidence_root, *, prepublish=False):
    require(receipt.get("format") == 1 and receipt.get("sourceRevision") == package["sourceRevision"] and
            receipt.get("executableSHA256") == package["app"]["executableSHA256"], "Acceptance belongs to different candidate code")
    checks = receipt.get("checks", {})
    require(set(checks) == set(REQUIRED_CHECKS), "Acceptance checklist is incomplete or contains unknown gates")
    for name in REQUIRED_CHECKS:
        check = checks[name]
        if prepublish and name == "website_download_readback" and check.get("status") == "NOT_RUN":
            continue
        require(check.get("status") == "PASS" and check.get("evidence"), "Acceptance is incomplete: " + name)
        for evidence in check["evidence"]:
            relative = Path(evidence.get("path", ""))
            require(not relative.is_absolute() and ".." not in relative.parts and relative.parts, "Invalid evidence path")
            path = evidence_root / relative
            require(path.is_file() and not path.is_symlink() and evidence_root.resolve() in path.resolve().parents
                    and sha(path) == evidence.get("sha256"), "Evidence missing or changed: " + str(relative))


def final_gate(output, acceptance, *, prepublish=False):
    report = json.loads((output / "package-verification.json").read_bytes())
    require(report.get("signing") == "DEVELOPER_ID" and report.get("sourceState") == "clean" and
            report.get("notarization") == "ACCEPTED_APP_MODULE_AND_DMG" and report.get("gatekeeper") == "PASS",
            "Signing, notarization and Gatekeeper must pass before a public GO")
    verified = verify_app(output / "Nearpane.app", distribution=True)
    require(verified == report["app"], "Packaged App differs from the verified candidate")
    for name, expected in report["artifacts"].items():
        path = output / name
        require(path.is_file() and sha(path) == expected["sha256"] and path.stat().st_size == expected["byteCount"],
                "A final downloadable artifact changed: " + name)
    receipt = json.loads(acceptance.read_bytes())
    validate_acceptance(receipt, report, acceptance.parent, prepublish=prepublish)
    report.update(decision="READY_FOR_PUBLIC_READBACK" if prepublish else "GO",
                  realProductAcceptance="PASS", acceptanceSHA256=sha(acceptance))
    write_json(output / ("release-readiness.json" if prepublish else "release-verification.json"), report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    build = sub.add_parser("prepare")
    build.add_argument("app", type=Path); build.add_argument("output", type=Path)
    build.add_argument("--identity", default="-", help="Developer ID SHA-1, installed-product, or - for engineering only")
    build.add_argument("--reuse-riftlet-from", type=Path,
                       help="Original signed candidate directory containing the frozen Riftlet ZIP for the current module tag")
    dmg = sub.add_parser("dmg"); dmg.add_argument("output", type=Path); dmg.add_argument("--identity", default="-")
    verify = sub.add_parser("verify"); verify.add_argument("app", type=Path); verify.add_argument("--distribution", action="store_true")
    notary = sub.add_parser("notarize"); notary.add_argument("output", type=Path)
    notary.add_argument("--keychain-profile", required=True); notary.add_argument("--identity", default="installed-product")
    gate = sub.add_parser("gate"); gate.add_argument("output", type=Path); gate.add_argument("--acceptance", type=Path, required=True)
    gate.add_argument("--prepublish", action="store_true", help="Permit only the final website download readback to remain NOT_RUN; never returns GO")
    args = parser.parse_args()
    if args.operation == "prepare": result = prepare(args.app.resolve(), args.output.absolute(), args.identity,
        args.reuse_riftlet_from.resolve() if args.reuse_riftlet_from else None)
    elif args.operation == "dmg": result = make_dmg(args.output.resolve(), args.identity)
    elif args.operation == "verify": result = verify_app(args.app.resolve(), distribution=args.distribution)
    elif args.operation == "notarize": result = notarize(args.output.resolve(), args.keychain_profile, args.identity)
    else: result = final_gate(args.output.resolve(), args.acceptance.resolve(), prepublish=args.prepublish)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit("Public release: " + str(error))
