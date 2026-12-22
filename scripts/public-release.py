#!/usr/bin/env python3
"""Package the versioned two-module public preset using the existing native build and signing tools.

This entry never installs an app, edits a keychain, publishes a Release, or treats
an engineering package as a public release. Notarization is a separate operation.
"""
import argparse
import base64
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path, PurePosixPath
import posixpath
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
import urllib.parse
import urllib.request
import uuid

import candidate_signing as signing
import r4_release_versions as release_versions
import r4_measurement_tools
import r4_notary
from r4_lifecycle_gate import supported_system_build, verify_lifecycle
import dot_bundle
from domain_resources import source_receipt, verify_resources

ROOT = Path(__file__).resolve().parents[1]
TEAM = signing.gate.PRODUCT_SIGNING_TEAM
RELEASE_IDENTITY = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
VERSION = RELEASE_IDENTITY["CFBundleShortVersionString"]
BUILD = int(RELEASE_IDENTITY["CFBundleVersion"])
PRESET = os.environ.get("NEARPANE_PUBLIC_PRESET", "first-release")
if PRESET not in ("first-release", "spaces-r4"):
    raise ValueError("Unsupported Nearpane release preset")
R4 = PRESET == "spaces-r4"
if R4:
    VERSION, BUILD = release_versions.reviewed_preset(ROOT)
TAG = "nearpane-v" + VERSION
MODULE_TAG = f"nearpane-modules-{VERSION}-{BUILD}"
HOST_ID = "com.holdsnow.nearpane.alpha"
DOWNLOAD_BASE = "https://github.com/haohongfei2001-png/nearpane/releases/download/" + MODULE_TAG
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
    "continuous_notebook_input_and_recovery",
    "application_automatic_update",
)
FORBIDDEN_HELPERS = ("NearpaneSpacesEngine", "NearpaneSpaceAction", "NearpaneCornerGuardian",
                     "NearpaneFrameController.app", "NearpaneFixtureWindows.app")
if R4:
    MODULES += (("spaces", "com.holdsnow.nearpane.desktop", "Spaces.nearmodule", False),)
    FORBIDDEN_HELPERS = ("NearpaneSpacesEngine", "NearpaneFrameController.app", "NearpaneFixtureWindows.app")
R4_HOST_HELPERS = (("NearpaneSpaceAction", "NearpaneSpaceAction"),
                   ("NearpaneCornerGuardian", "com.holdsnow.nearpane.alpha.corner-guardian"))
R4_FIXTURE_KEYS = {
    "NearpaneIndependentStageAcceptance", "NearpaneIndependentStageWorkspace", "NearpaneReadOnlyGuardianProtocol",
    "NearpaneVisibleFixtureRecoveryProtocol", "NearpaneAbruptFixtureExitProtocol", "NearpaneFixtureVisualWitnessProtocol",
}
R4_SIDECAR = f"Nearpane-{VERSION}-{BUILD}-r4-evidence.json"
R4_SIDECAR_LIMIT = 98_304
R4_PIN_KEY = "NearpaneR4QualificationPin"
WORKER_ID = "com.holdsnow.nearpane.spaces-engine"
R4_QUALIFICATION = {
    "r4_last_window_yellow_and_safe_input": ("nativeYellow", "hiddenInputIsolated", "sameMemberRestored", "windowsReturned"),
    "r4_exact_focus_and_native_groups": ("singleton", "paired", "exactMemberFocus", "geometryAndOrder", "nativeMutualExclusion"),
    "r4_selection_timing_and_rapid_inputs": ("feedbackFrame", "targetGroupAvailable", "physicalConfirmation", "finalC",
        "supersededTask", "olderCompletionKeptNewPending", "queuedInput", "takeoverCleanup"),
    "r4_same_profile_crash_recovery_and_lifecycle": ("originalHostExited", "originalWorkerReturned", "sameLedgerRestart",
        "arrivalBeforeNextClick", "newWindowClosed", "fixtureExited", "walLeasesGuardian", "createdSpaceCleanup"),
    "r4_sidebar_pressure_and_native_gestures": ("fourEdges", "twoAndThreeGroups", "visibleHeldDisjoint", "zeroThreeEightZero",
        "fileOnlyTrayAndOverflow"),
    "r4_module_install_delete_and_101_upgrade": ("signed101Baseline", "sameProfile", "moduleOrderAndEnablement",
        "deletedStaysDeleted", "realDownloadAndDelete", "appAndWorkerHashes"),
}
if R4:
    REQUIRED_CHECKS = tuple("beta_download_readback" if name == "website_download_readback" else name
                            for name in REQUIRED_CHECKS) + tuple(R4_QUALIFICATION)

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
# Public release 462330008 already owns all three resource byte streams. A new
# Host may use these compatible modules; its source revision is independent of
# the modules' original signed build provenance. Never regenerate this tag.
PUBLISHED_MODULES_101 = {
    "hostBuild": 101, "moduleTag": "nearpane-modules-0.0.0-101",
    "sourceRevision": "7f1a3166a0b5c5536fc07c0d0c6be726f16a2822",
    "hostExecutableSHA256": "725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1",
    "hostBundleTreeSHA256": "73287f6890cc5c5c7043b16ee106ccaaca9b2cf7fe5d9dc3b44dbc2314f1768d",
    "catalogSHA256": "b1568b364a89f15e28dcd2edf5095c0a66d31fc3ce29f3133e1c1545cf12db35",
    "modules": {
        "com.holdsnow.nearpane.lyrictile": {
            "sha256": "74195f9e60d41a992971257e9701fadec95ee5c80b5a9db36b238b92613af53a", "byteCount": 66051},
        "com.holdsnow.nearpane.riftlet": {
            "sha256": "03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81", "byteCount": 284533},
    },
    "lyricsNotaryID": "059bb9fd-c47c-4b13-9685-0af9b5ecb39b",
}

# Release 466183873: the automatic-update 107 Host and its published resources.
PUBLISHED_MODULES_BY_TAG = {
    PUBLISHED_MODULES_101["moduleTag"]: PUBLISHED_MODULES_101,
    "nearpane-modules-0.0.2-107": {
        "hostBuild": 107, "moduleTag": "nearpane-modules-0.0.2-107",
        "sourceRevision": "67dbc199de948c3a7a1b02cb0b0223470856b3ef",
        "hostExecutableSHA256": "ae849b926aa89d0cd544814011d81a2814dd6f7d35b74ee0c6eeddaf0d8d7416",
        "hostBundleTreeSHA256": "435d811b5a57fec586cdb59628a134325d5f58ee10558a3d9ede7baf33d9080c",
        "catalogSHA256": "e5b57231745914aa3d68062dfec9ba0876530041d8941681a6630a6877e47311",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "b872aa0a06b1241464ee82ac8647b101ba0373aef018497b25905502da2c4756", "byteCount": 66064},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "2f4da6c07785fa8da0b0d15ae32eb18fb26fd291f88d4ca89ebe63f6c4c2ef11", "byteCount": 284530},
        },
        "lyricsNotaryID": "2c556cdf-0826-4aec-b657-7d3c6554547d",
    },
    # Release 469220832: immutable 113 modules, published separately from the Host.
    "nearpane-modules-0.0.3-113": {
        "hostBuild": 113, "moduleTag": "nearpane-modules-0.0.3-113",
        "sourceRevision": "98e237e73bee50805647feb6b9cc5f423156fd2b",
        "hostExecutableSHA256": "611e07b156b1f08fb91c84184ee50eb1de1c28c459a6572032dc9637b9c6e416",
        "hostBundleTreeSHA256": "53c2be0f00fa2423b97c1e1dd01d37c62764a01e21d66683eae1e3066220442c",
        "catalogSHA256": "cd01b74dae87d49dee9fcb2c7cffd096431263e8b966aa216bc1cdc2a9cb050e",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "7f7905391b9ecba7d1c421fc60bccc4a296c3609c1f4092708481801e30996e3", "byteCount": 66053},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "3924d1ede69820000a7eecdc2816c9fb1e176dcc2d78d04bb73a55954e8dc6a5", "byteCount": 284535},
        },
        "lyricsNotaryID": "8ecf813d-30e8-4e2a-a61d-02bff9b4ae6f",
    },
    # Release 469686398: immutable 115 modules, published separately from the Host.
    "nearpane-modules-0.0.3-115": {
        "hostBuild": 115, "moduleTag": "nearpane-modules-0.0.3-115",
        "sourceRevision": "efac157cd5bff6b5e678029fa432ca58dce3d66f",
        "hostExecutableSHA256": "2e0939de73ff1091cccbf29662206231e8c948e30bb309aa9434d1a60aae7b9c",
        "hostBundleTreeSHA256": "acb86e25b3f466a78c4d824c8a08f472f5a0d699b139249e7e555fc3ec6b2951",
        "catalogSHA256": "559217d09b9ebfd677d39dbd798181df0dfb6d561155a5dae0c4e1d041170c05",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "4af921dc4286e0f15e83badf2a35a7e25c2c10698ebfa8af256524fdf30200d1", "byteCount": 66058},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "daa309f24649975132dfb73f047e83bca047549010cb8085c459b1d30b6cc0e4", "byteCount": 284539},
        },
        "lyricsNotaryID": "5b340921-07cf-49e8-9d53-fe574f127e9c",
    },
    # Release 469725329: immutable 116 modules, published separately from the Host.
    "nearpane-modules-0.0.3-116": {
        "hostBuild": 116, "moduleTag": "nearpane-modules-0.0.3-116",
        "sourceRevision": "bedc16bb39441a56de7fa99d34d69fa7bb242846",
        "hostExecutableSHA256": "3430c292c8ac242f18a64502da7b03de472a36c1a9edbf8d7d925e09144ad1cc",
        "hostBundleTreeSHA256": "829f0c8f4ec3b1472188366ff4da60d287ec06bc36f988614f43972edbda63b3",
        "catalogSHA256": "f42544626ebf5cf255f86758a5ab1116711cd3290fda3d819995bf1ba8c31bcb",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "78aa1155b1fca5e0a4c82241d2897b9ea040a71c5400310bfa1e7b8d197a902c", "byteCount": 66050},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "0d4072802a1a62f574b1a3cd194f1dc0caf286fb13cf0c8cb810ebf8b6f85f44", "byteCount": 284536},
        },
        "lyricsNotaryID": "e08faa1d-13b2-4d67-83c5-5dee234634f5",
    },
    # Release 470164452: immutable 118 modules, separate from the Host.
    "nearpane-modules-0.0.3-118": {
        "hostBuild": 118, "moduleTag": "nearpane-modules-0.0.3-118",
        "sourceRevision": "dd7af8c80f0278f2daf4580b30a38e4019abd6d2",
        "hostExecutableSHA256": "77a2eeae296a507e4facf37be3e16a0074e19d3a7667ca6c901e6e000832c620",
        "hostBundleTreeSHA256": "dac6ac3b39e043176f7051fce3e09932ad504bb3656d8ed92907e42d03118316",
        "catalogSHA256": "20ca4df3b3b1b006613300b07651f7f9ebe761aaab4faf07ec0f1aadfa89cfb5",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "9d61f8bf5143109fb7f8d99d58757e268de69281823bc33e90222357f9bfd157", "byteCount": 66065},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "aca00022c0b18541c9bd2e84691261bab70c081f08f6db61d91de782d0ec11b1", "byteCount": 284543},
        },
        "lyricsNotaryID": "7111a261-19dc-4484-949e-4305ff93381b",
    },
    # Immutable 129 modules from the original verified ef3ba873 signed candidate.
    "nearpane-modules-0.0.9-129": {
        "hostBuild": 129, "moduleTag": "nearpane-modules-0.0.9-129",
        "sourceRevision": "ef3ba8739587fe2cc17217132878a9bd9b20d6f9",
        "hostExecutableSHA256": "936d65b37c7966d72c776308822a8351d2de3cbe1ac0ea28a30251bbea0090f6",
        "hostBundleTreeSHA256": "9f60d14de5df34389e4a38d7e0e2cabc9f730e6b4e8dbf345f55f6a45c9f3c60",
        "catalogSHA256": "e8e24cfab140d7c33bb978f4708f8bc29bbab3f1c233f7e0f2f25ae3d978e894",
        "modules": {
            "com.holdsnow.nearpane.lyrictile": {
                "sha256": "0251ed632e49ca69929895343188043fb605aed8742b1b8dc6ce9ea4aa4daed3", "byteCount": 66053},
            "com.holdsnow.nearpane.riftlet": {
                "sha256": "6aba7ad8819d4a586bae8634888a84b120a8951cda8e78d138f0f8d482a6e55b", "byteCount": 284769},
        },
        "lyricsNotaryID": "2441ef18-4d04-4cb0-8aff-d973f45e1605",
    },
    # Release 476051224: immutable, independently read back 130 resources.
    'nearpane-modules-0.0.10-130': {'hostBuild': 130,
     'moduleTag': 'nearpane-modules-0.0.10-130',
     'sourceRevision': '0481d85844d4f463cc747de7622e0d68703e8582',
     'hostExecutableSHA256': '6991bd0734bd88c21731e049adc0a7391a01e68d3d7601d9ce5461a072d69271',
     'hostBundleTreeSHA256': 'ed867a3af616cf6408f61be890f7f86cb6c980072012ef099347cc8ff98fe85f',
     'catalogSHA256': 'c340cbaaecc82da3f5f6fc4d5c3e9334998a0157534a6fbb5dd3210e8c82e3f3',
     'modules': {'com.holdsnow.nearpane.lyrictile': {'sha256': '62d0001f9fcb21a8d9d19e59779a09bf081127c7bf33695ff3ecde8b7942e9b8',
                                                     'byteCount': 66051},
                 'com.holdsnow.nearpane.riftlet': {'sha256': '6050049b5cd0cd438c289587f99a7ba4a499c699adb6db6443cc83180f6d4a41',
                                                   'byteCount': 284765}},
     'lyricsNotaryID': 'fb5c5639-f81b-4bec-b812-bc40b3b3d4d9'},
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def cmd(*args):
    return signing.gate.cmd(*(str(arg) for arg in args))


def verify_r4_worker_protocol(worker):
    # The exact binary exercises its installed-parent predicate with the release
    # tool's expected Host identity. This entry never opens a worker session.
    protocol = subprocess.run([worker, "--protocol-selftest", VERSION, str(BUILD)], capture_output=True,
                              text=True, timeout=10)
    lines = protocol.stdout.splitlines()
    require(protocol.returncode == 0 and len(lines) == 2 and lines[0].startswith("Spaces worker protocol: PASS")
            and lines[1] == f"Release host: {VERSION} ({BUILD})", "Spaces worker refused the exact R4 Host preset")
    return protocol.stdout.strip()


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
    if R4:
        dirty = cmd("git", "-C", ROOT, "status", "--porcelain", "--untracked-files=all").strip()
        return revision, "modified" if dirty else "clean"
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


def r4_timestamped_codesign(*args):
    path = Path(args[-1])
    profile = Path(args[args.index("--entitlements") + 1]) if "--entitlements" in args else None
    identifier = args[args.index("--identifier") + 1]

    def staging_identity():
        entry = path.lstat()
        if path.is_dir():
            content = file_inventory(path)
            if identifier == "com.holdsnow.nearpane.module.riftlet" and path.name == "Riftlet.nearmodule":
                # On a missing TSA response, codesign wrote just these files into
                # this resource-only module's own envelope before returning 1.
                for name in ("CodeDirectory", "CodeRequirements", "CodeResources"):
                    key = "Contents/_CodeSignature/" + name
                    if "sha256" in content.get(key, {}):
                        del content[key]
        else:
            content = sha(path)
        return path.resolve(strict=True), entry.st_dev, entry.st_ino, content, sha(profile) if profile else None

    original = staging_identity()
    missing = f"{path}: A timestamp was expected but was not found."
    replacing = f"{path}: replacing existing signature"
    for attempt, delay in enumerate((0, 1, 3), start=1):
        if delay:
            time.sleep(delay)
            require(staging_identity() == original, "R4 timestamp retry refused a changed signing input: " + str(path))
        try:
            cmd(*args)
        except subprocess.CalledProcessError as error:
            output = (error.stdout or "").strip()
            print(f"R4 codesign attempt {attempt} failed for {identifier}: {output}", file=sys.stderr, flush=True)
            if error.returncode != 1 or output.splitlines() not in ([missing], [replacing, missing]) or attempt == 3:
                raise
            continue
        if attempt > 1:
            bundle_signature(path, identifier, distribution=True)
            print(f"R4 codesign verified the timestamp for {identifier} on attempt {attempt}", file=sys.stderr, flush=True)
        return


def signer(identity):
    distribution = identity != "-"
    if distribution:
        listing = cmd("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
        if identity == "installed-product":
            identity = signing.product_fingerprint(listing)
        require(signing.require_developer_team(identity, listing) == TEAM,
                "The selected Developer ID certificate belongs to another team")

    def seal(path, identifier, entitlements=None):
        # Match build-app.sh for the developer Host. The ad-hoc Host and
        # embedded Sparkle have no signing team, so a hardened ad-hoc Host
        # aborts in dyld before it can even verify the bundled resources.
        # Preserve the existing options on every distribution seal and on
        # all helpers. Do not add any exception to the Host entitlements.
        runtime = ["--options", "runtime"] if distribution or identifier != HOST_ID else (["--options", "0"] if R4 else [])
        args = ["/usr/bin/codesign", "--force", "--sign", identity,
                "--timestamp" if distribution else "--timestamp=none", *runtime,
                "--identifier", identifier]
        sign = r4_timestamped_codesign if R4 and distribution else cmd
        if entitlements is None:
            sign(*args, path)
        else:
            with tempfile.NamedTemporaryFile(suffix=".entitlements") as profile:
                profile.write(plistlib.dumps(entitlements)); profile.flush()
                sign(*args, "--entitlements", profile.name, path)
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


def host_architectures(app, *, distribution):
    architectures = sorted(set(cmd("/usr/bin/lipo", "-archs", app / "Contents/MacOS/NearpaneHost").strip().split()))
    require(architectures and set(architectures) <= {"arm64", "x86_64"}, "Unsupported Host architecture")
    if distribution:
        require("arm64" in architectures, "The public distribution requires an Apple silicon Host")
    return architectures


def archive_architecture(architectures):
    return "-".join(sorted(architectures))


def signed_binary_inventory(bundle, *, distribution, required_architectures=("arm64",)):
    required = set(required_architectures)
    require(bool(required), "Missing required Host architectures")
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
        require(required <= set(architectures),
                "Missing Host architecture slices " + ", ".join(sorted(required - set(architectures))) + ": " + str(path))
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


def verify_module_archive_paths(archive, bundle_name):
    """Permit framework links only when their fully resolved target stays inside."""
    with zipfile.ZipFile(archive) as zipped:
        entries = zipped.infolist()
        names = [entry.filename.rstrip("/") for entry in entries]
        require(names and len(names) == len(set(names)), "Empty or duplicate module archive entries")
        links = {}
        for entry, name in zip(entries, names):
            parts = name.split("/")
            kind = (entry.external_attr >> 16) & 0o170000
            require(parts[0] == bundle_name and not any(p in ("", ".", "..", "__MACOSX") for p in parts)
                    and "\\" not in name and kind in (0, 0o040000, 0o100000, 0o120000),
                    "Unsafe published module archive entry: " + entry.filename)
            if kind == 0o120000:
                target = zipped.read(entry).decode("utf-8")
                require(target and not target.startswith("/") and "\\" not in target,
                        "Unsafe published module link")
                links[name] = target
        for name in names:
            resolved = name
            visited = set()
            while True:
                parts = resolved.split("/")
                link = next(("/".join(parts[:n]) for n in range(1, len(parts) + 1)
                             if "/".join(parts[:n]) in links), None)
                if link is None:
                    break
                require(link not in visited, "Cyclic published module link")
                visited.add(link)
                resolved = posixpath.normpath(posixpath.join(posixpath.dirname(link), links[link],
                                                            resolved[len(link):].lstrip("/")))
                require(resolved == bundle_name or resolved.startswith(bundle_name + "/"),
                        "Published module link leaves its bundle")
            require(resolved in names, "Dangling published module link")
        require(zipped.testzip() is None, "Published module archive CRC failure")


def published_modules_pin():
    pin = PUBLISHED_MODULES_BY_TAG.get(MODULE_TAG)
    if pin is not None:
        require((BUILD, MODULE_TAG) == (pin["hostBuild"], pin["moduleTag"]),
                "Frozen modules belong to a different host build/tag")
    return pin


def validate_published_modules(catalog, metadata, verification):
    pin = published_modules_pin()
    require(pin is not None, "No frozen modules are registered for this build/tag")
    validate_catalog(catalog)
    require(metadata.get("NearpaneSourceRevision") == pin["sourceRevision"] and
            verification.get("executableSHA256") == pin["hostExecutableSHA256"] and
            verification.get("bundleTreeSHA256") == pin["hostBundleTreeSHA256"],
            "Module reuse requires the exact original signed source Host")
    for item in catalog["modules"]:
        require(all(item.get(key) == value for key, value in pin["modules"][item["id"]].items()),
                "The original catalog no longer matches the published module bytes")


def compare_music_payloads(staged, published):
    # The native helper is rebuilt/ad-hoc signed in the development App. Its
    # published Developer ID bytes must be retained. Compare every other payload
    # byte plus upstream provenance, framework metadata, headers and links.
    def payload(root):
        return {path: entry for path, entry in file_inventory(root).items()
                if "_CodeSignature" not in PurePosixPath(path).parts and
                path != "MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter"}
    require(payload(staged) == payload(published), "Current music helper inputs differ from the published module")


def reuse_published_modules(candidate, app, output, lock):
    pin = published_modules_pin()
    require(pin is not None, "No frozen modules are registered for this build/tag")
    original_app = candidate / "Nearpane.app"
    require(original_app.is_dir() and not original_app.is_symlink(), "Reuse needs the original signed Nearpane.app")
    metadata = info(original_app)
    require((metadata.get("CFBundleIdentifier"), metadata.get("CFBundleShortVersionString"), metadata.get("CFBundleVersion"))
            == (HOST_ID, VERSION, str(BUILD)), "Incorrect original module Host identity")
    if MODULE_TAG == PUBLISHED_MODULES_101["moduleTag"]:
        # The 101 source Host predates automatic updates.
        bundle_signature(original_app, HOST_ID, distribution=True)
        signed_binary_inventory(original_app, distribution=True)
        verification = {"executableSHA256": sha(original_app / "Contents/MacOS/NearpaneHost"),
                        "bundleTreeSHA256": inventory_digest(original_app)}
    else:
        verification = verify_app(original_app, distribution=True)
    catalog_path = original_app / "Contents/Resources/OfficialModules.json"
    require(sha(catalog_path) == pin["catalogSHA256"] and
            sha(candidate / "OfficialModules.json") == pin["catalogSHA256"], "Published catalog bytes changed")
    catalog = json.loads(catalog_path.read_bytes())
    validate_published_modules(catalog, metadata, verification)
    cmd("/usr/bin/xcrun", "stapler", "validate", original_app)
    notary = json.loads((candidate / "notary/lyrics.json").read_bytes())
    require(notary.get("id") == pin["lyricsNotaryID"] and notary.get("status") == "Accepted" and
            notary.get("archiveSHA256") == pin["modules"]["com.holdsnow.nearpane.lyrictile"]["sha256"],
            "Published music notarization receipt is missing or changed")
    resources = app / "Contents/Resources"
    modules = output / "modules"
    modules.mkdir()
    for item in catalog["modules"]:
        archive = candidate / item["archiveName"]
        require(archive.is_file() and not archive.is_symlink() and sha(archive) == item["sha256"] and
                archive.stat().st_size == item["byteCount"], "Published module archive bytes changed")
        verify_module_archive_paths(archive, item["bundleName"])
        cmd("/usr/bin/ditto", "-x", "-k", archive, modules)
        bundle = modules / item["bundleName"]
        bundle_signature(bundle, item["bundleIdentifier"], distribution=True)
        target = bundle / "Contents/Resources"
        if item["preinstalled"]:
            signed_binary_inventory(bundle, distribution=True)
            compare_music_payloads(resources / "MediaRemote", target / "MediaRemote")
            qualification = resources / "PlaybackClockQualification.json"
            frozen_qualification = target / qualification.name
            require(qualification.exists() == frozen_qualification.exists() and
                    (not qualification.exists() or qualification.read_bytes() == frozen_qualification.read_bytes()),
                    "Music qualification payload changed since the published module")
            shutil.rmtree(resources / "MediaRemote")
            if qualification.exists(): qualification.unlink()
        else:
            resource_payload_inventory(bundle)
            verify_resources(target, "riftlet", lock["domains"]["riftlet"])
            require(file_inventory(resources / "Riftlet_RiftletAdapters.bundle") ==
                    file_inventory(target / "Riftlet_RiftletAdapters.bundle"), "Current Riftlet adapters changed")
            require(file_inventory(resources / "Upstream/riftlet") == file_inventory(target / "Upstream/riftlet"),
                    "Current Riftlet provenance changed")
            shutil.rmtree(resources / "Riftlet_RiftletAdapters.bundle")
        destination = output / item["archiveName"]
        require(not destination.exists(), "Refusing to replace a published module copy")
        shutil.copyfile(archive, destination)
        require(sha(destination) == item["sha256"], "Module copy changed bytes")
    for destination in (resources / "OfficialModules.json", output / "OfficialModules.json"):
        require(not destination.exists(), "Refusing to replace a staged module catalog")
        shutil.copyfile(catalog_path, destination)
    (resources / "BundledModules").mkdir()
    for item in catalog["modules"]:
        if item["preinstalled"]:
            shutil.copyfile(output / item["archiveName"], resources / "BundledModules" / item["archiveName"])
    write_json(output / "module-reuse.json", {"format": 2, "moduleTag": MODULE_TAG,
        "publishedSourceRevision": pin["sourceRevision"], "catalogSHA256": pin["catalogSHA256"],
        "modules": catalog["modules"], "sourceHostSeal": "PASS", "moduleDeveloperIDSeals": "PASS",
        "currentPayloadInputs": "PASS", "archiveCopy": "PASS_EXACT_BYTES", "resigned": False,
        "musicNotarization": {"id": notary["id"], "status": "Accepted", "archiveSHA256": notary["archiveSHA256"]}})
    return catalog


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


def make_modules(app, output, seal, distribution, reuse_riftlet_from=None, reuse_modules_from=None):
    resources = app / "Contents/Resources"
    lock = json.loads((ROOT / "Dependencies/domains.lock.json").read_bytes())
    verify_resources(resources, "riftlet", lock["domains"]["riftlet"])
    if reuse_modules_from is not None:
        return reuse_published_modules(reuse_modules_from, app, output, lock)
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
        elif slug == "spaces":
            # The downloadable module owns the executable which manages hidden Spaces.
            # The Host pins its post-signature bytes and keeps its own safety helpers.
            worker = bundle / "Contents/Helpers/NearpaneSpacesEngine"
            worker.parent.mkdir()
            original = app / "Contents/Helpers" / worker.name
            metadata = info(app)
            require(type(metadata.get("NearpaneStageEngineABI")) is int and metadata["NearpaneStageEngineABI"] == 1
                    and original.is_file() and not original.is_symlink() and
                    sha(original) == metadata.get("NearpaneSpacesEngineSHA256"), "Missing exact ABI-1 Spaces worker")
            bundle_signature(original, WORKER_ID, distribution=False)
            shutil.move(original, worker)
            seal(worker, WORKER_ID)
            bundle_signature(worker, WORKER_ID, distribution=distribution)
            verify_r4_worker_protocol(worker)
            digest = sha(worker)
            manifest = info(bundle)
            manifest.update(NearpaneStageEngineABI=1, NearpaneSpacesEngineSHA256=digest)
            write_plist(bundle / "Contents/Info.plist", manifest)
            metadata["NearpaneSpacesEngineSHA256"] = digest
            write_plist(app / "Contents/Info.plist", metadata)
            shutil.move(resources / "NativeSpaceActions", target / "NativeSpaceActions")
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
    if R4:
        # Used exclusively to upgrade an already-installed, verified 101 Riftlet
        # offline. Fresh optional installations still use the signed download.
        migration = resources / "UpgradeModules"
        migration.mkdir()
        name = next(i["archiveName"] for i in catalog["modules"] if i["id"] == "com.holdsnow.nearpane.riftlet")
        shutil.copyfile(output / name, migration / name)
    return catalog


def validate_pin(pin):
    require(isinstance(pin, dict) and set(pin) == {"evidenceID", "publicKeyDER"}
            and all(isinstance(value, str) for value in pin.values()), "Expected only the R4 public key and evidence ID")
    evidence_id = uuid.UUID(pin["evidenceID"])
    require(evidence_id.int and pin["evidenceID"].lower() == str(evidence_id), "Invalid preallocated R4 evidence ID")
    key = base64.b64decode(pin["publicKeyDER"], validate=True)
    # Canonical X9.62 named curve P-256 SPKI. The Swift verifier uses this exact byte representation.
    prefix = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004")
    require(len(key) == 91 and key.startswith(prefix), "Expected an independent uncompressed P-256 SPKI public key")
    checked = subprocess.run(["/usr/bin/openssl", "ec", "-pubin", "-inform", "DER", "-pubout", "-outform", "DER"],
                             input=key, capture_output=True)
    require(checked.returncode == 0 and checked.stdout == key, "Invalid P-256 public point")
    return {"evidenceID": str(evidence_id).upper(), "publicKeyDER": base64.b64encode(key).decode("ascii")}


def arm64_cdhash(path):
    detail = cmd("/usr/bin/codesign", "-d", "--verbose=4", "--arch", "arm64", path)
    match = re.search(r"^CDHash=([a-f0-9]{40})$", detail, re.MULTILINE)
    require(match is not None, "Missing canonical arm64 CDHash")
    return match[1]


def qualification_subject(output):
    require(R4, "R4 evidence requires the successor preset")
    app = output / "Nearpane.app"
    package = json.loads((output / "package-verification.json").read_bytes())
    require(package.get("signing") == "DEVELOPER_ID" and package.get("sourceState") == "clean"
            and package.get("version") == VERSION and package.get("build") == BUILD
            and package.get("notarization") == "ACCEPTED_APP_MODULE_AND_DMG" and package.get("gatekeeper") == "PASS",
            "R4 evidence requires the same final signed, stapled and assessed candidate")
    require(source_state() == (package["sourceRevision"], "clean"), "Run the qualification tool from the exact clean candidate source")
    metadata = info(app)
    pin = validate_pin(metadata.get(R4_PIN_KEY))
    require(metadata.get("NearpaneSourceRevision") == package["sourceRevision"] and
            sha(app / "Contents/MacOS/NearpaneHost") == package["app"]["executableSHA256"] and
            inventory_digest(app) == package["app"]["bundleTreeSHA256"] and
            metadata.get("NearpaneSpacesEngineSHA256") == package["app"]["spacesWorkerSHA256"],
            "Evidence candidate differs from the sealed package")
    bundle_signature(app, HOST_ID, distribution=True)
    return {"evidenceID": pin["evidenceID"], "hostCDHash": arm64_cdhash(app), "workerSHA256": metadata["NearpaneSpacesEngineSHA256"]}


def qualification_operation(output, operation, *args):
    subject = qualification_subject(output)
    app = output / "Nearpane.app"
    package = json.loads((output / "package-verification.json").read_bytes())
    if tool := package.get("qualificationTool"):
        verifier = output / "tools/NearpaneQualificationTool"
        require(tool.get("file") == "tools/NearpaneQualificationTool"
                and tool.get("sourceRevision") == package["sourceRevision"]
                and verifier == verifier.resolve(strict=True) and verifier.is_file()
                and verifier.stat().st_size == tool.get("byteCount") and sha(verifier) == tool.get("sha256"),
                "Cloud qualification tool differs from the candidate's original native input")
        subprocess.run([verifier, operation, app / "Contents/Info.plist", subject["hostCDHash"], *args], check=True, cwd=ROOT)
    else:
        # Keep archived candidates usable; new CI inputs carry this already built tool.
        with tempfile.TemporaryDirectory(prefix="nearpane-r4-verifier-") as directory:
            verifier = Path(directory) / "NearpaneQualificationTool"
            r4_measurement_tools.build(ROOT, verifier.name, verifier)
            subprocess.run([verifier, operation, app / "Contents/Info.plist", subject["hostCDHash"], *args], check=True, cwd=ROOT)
    return subject


def verify_r4_host_abi(app):
    host = subprocess.run([app / "Contents/MacOS/NearpaneHost", "--verify-stage-window-engine"],
                          capture_output=True, text=True, timeout=15)
    require(host.returncode == 0, f"Signed R4 Host ABI probe exited {host.returncode}: {host.stderr.strip()[:2048]}")
    host_probe = json.loads(host.stdout)
    checks = host_probe.get("engines")
    require(host_probe.get("abi") == 1 and host_probe.get("closed") is True
            and isinstance(checks, list) and len(checks) == 2
            and {entry.get("backend") for entry in checks if isinstance(entry, dict)
                 and entry.get("unqualifiedWriteRefused") is True} == {"corner", "spaces"},
            "Signed Host ABI or unqualified refusal was not confirmed")
    return host_probe


def stage_qualification_fixture(output, profile):
    """Stage the sealed candidate's Spaces archive for an independent physical fixture."""
    require(profile.is_absolute() and profile == profile.resolve() and not profile.exists()
            and profile.parent.is_dir() and not profile.is_relative_to(output)
            and not profile.is_relative_to(ROOT), "Choose a fresh external qualification profile")
    app = output / "Nearpane.app"
    archive = output / f"Nearpane-{VERSION}-{BUILD}-spaces.zip"
    result = qualification_operation(output, "stage", archive, profile)
    worker = profile / "Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"
    require(sha(worker) == result["workerSHA256"], "Staged worker differs from the sealed Host")
    bundle_signature(worker, "com.holdsnow.nearpane.spaces-engine", distribution=True)
    protocol = verify_r4_worker_protocol(worker)
    host_probe = verify_r4_host_abi(app)
    result.update(status="FIXTURE_STAGED", qualificationGranted=False, hostWorkerSession="NOT_RUN",
                  candidateProfile=str(profile), moduleArchiveSHA256=sha(archive), workerCDHash=arm64_cdhash(worker),
                  signedHostABIProbe=host_probe, installedWorkerProtocol=protocol)
    write_json(profile / "qualification-stage.json", result)
    return result


class QualificationRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        parsed = urllib.parse.urlsplit(newurl)
        require(parsed.scheme == "https" and parsed.hostname in {"github.com", "release-assets.githubusercontent.com",
                "objects.githubusercontent.com"}, "Qualification readback left the public GitHub release")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def qualification_gate(output, *, prepublish):
    asset = output / R4_SIDECAR
    require(asset.is_file() and not asset.is_symlink() and 0 < asset.stat().st_size <= R4_SIDECAR_LIMIT,
            "Missing detached R4 physical qualification")
    result = qualification_operation(output, "verify", asset)
    url = DOWNLOAD_BASE + "/" + R4_SIDECAR
    data = asset.read_bytes()
    if not prepublish:
        with urllib.request.build_opener(QualificationRedirect).open(url, timeout=60) as response:
            require(response.status == 200 and response.read(R4_SIDECAR_LIMIT + 1) == data,
                    "Anonymous qualification readback differs from the measured detached evidence")
    return {**result, "assetName": R4_SIDECAR, "url": url, "sha256": hashlib.sha256(data).hexdigest(),
            "byteCount": len(data), "publicReadback": "NOT_RUN" if prepublish else "PASS"}


def previous_catalog(raw, version, build):
    require(release_versions.supported_predecessor(version, build) and build < BUILD,
            "Invalid predecessor release identity or non-increasing Host build")
    require(0 < len(raw) <= 65536, "Unexpected predecessor catalog size")
    catalog = json.loads(raw)
    require(isinstance(catalog, dict) and catalog.get("format") == 1 and type(catalog.get("hostBuild")) is int and catalog["hostBuild"] == build,
            "Expected the original predecessor catalog")
    members = catalog.get("modules")
    require(isinstance(members, list) and len(members) == 2, "Expected the two predecessor modules")
    for slug, identifier, bundle, bundled in MODULES[:2]:
        matches = [row for row in members if isinstance(row, dict) and row.get("id") == identifier]
        require(len(matches) == 1, "Missing or duplicate predecessor module")
        item = matches[0]
        name = f"Nearpane-{version}-{build}-{slug}.zip"
        require(item.get("teamID") == TEAM and item.get("version") == version
                and item.get("bundleIdentifier") == "com.holdsnow.nearpane.module." + slug
                and item.get("bundleName") == bundle and item.get("preinstalled") is bundled
                and item.get("minimumHostBuild") == item.get("maximumHostBuild") == build
                and item.get("archiveName") == name and item.get("url") ==
                f"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-{version}-{build}/" + name
                and type(item.get("byteCount")) is int and 0 < item["byteCount"] <= 128 * 1024 * 1024
                and re.fullmatch(r"[a-f0-9]{64}", item.get("sha256", "")), "Invalid predecessor module seal")


def read_predecessor(app):
    require(app.is_dir() and not app.is_symlink(), "Expected the original signed predecessor Nearpane.app")
    bundle_signature(app, HOST_ID, distribution=True)
    cmd("xcrun", "stapler", "validate", app)
    prior = info(app)
    require(prior.get("CFBundleIdentifier") == HOST_ID and re.fullmatch(r"[1-9]\d*", prior.get("CFBundleVersion", ""))
            and prior.get("NearpaneReleasePreset") == prior.get("CFBundleShortVersionString")
            and release_versions.supported_predecessor(prior.get("CFBundleShortVersionString"), int(prior["CFBundleVersion"]))
            and prior.get("NearpaneSourceState") == "clean" and re.fullmatch(r"[a-f0-9]{40}", prior.get("NearpaneSourceRevision", "")), "Incorrect predecessor Host")
    catalog = app / "Contents/Resources/OfficialModules.json"
    require(catalog.is_file() and catalog.resolve() == catalog and catalog.stat().st_size <= 65536,
            "Missing or redirected predecessor catalog")
    raw = catalog.read_bytes()
    version, build = prior["CFBundleShortVersionString"], int(prior["CFBundleVersion"])
    previous_catalog(raw, version, build)
    bundle_signature(app, HOST_ID, distribution=True)
    require(catalog.read_bytes() == raw, "Predecessor changed during verification")
    return raw, {"version": version, "build": build, "sourceRevision": prior["NearpaneSourceRevision"],
                 "catalogSHA256": hashlib.sha256(raw).hexdigest()}


def native_qualification_tool(receipt_path, revision):
    receipt_path = receipt_path.resolve(strict=True)
    receipt = json.loads(receipt_path.read_bytes())
    tool = receipt.get("qualificationTool", {})
    source = receipt_path.parent / "NearpaneQualificationTool"
    require(R4 and receipt.get("format") == 1 and receipt.get("scope") == "native_build_input_not_distribution"
            and (receipt.get("version"), receipt.get("build"), receipt.get("channel")) == (VERSION, BUILD, "beta")
            and receipt.get("sourceRevision") == revision and receipt.get("sourceState") == "clean"
            and tool.get("file") == source.name and source == source.resolve(strict=True) and source.is_file()
            and source.stat().st_size == tool.get("byteCount") and sha(source) == tool.get("sha256"),
            "Expected the same-source qualification tool from the original CI native-input receipt")
    cmd("/usr/bin/codesign", "--verify", "--strict", source)
    return source, dict(tool, file="tools/NearpaneQualificationTool", sourceRevision=revision)


def build_distribution_dot(app, identity):
    subprocess.run([sys.executable, "-B", ROOT / "scripts/dot-chromium/build.py", "--distribution", app],
                   env=dict(os.environ, NEARPANE_SIGN_IDENTITY=identity), check=True)


def usage_eligible(distribution, state):
    # Shipping alone must never enable collection. Require an explicit, reviewed
    # deployment receipt for this build and the endpoint compiled into the client.
    usage = ROOT / "services/usage/verified.json"
    return distribution and state == "clean" and usage.is_file() and json.loads(usage.read_text()) == {
        "build": BUILD, "endpoint": "https://nearpane-usage.haohongfei2001.workers.dev/v1/daily"
    }


def prepare(source, output, identity, reuse_riftlet_from=None, reuse_modules_from=None, qualification_pin=None, upgrade_from=None,
            native_input_receipt=None):
    require(sys.platform == "darwin", "Native public packaging requires macOS")
    require("NearpaneReleasePreset" not in RELEASE_IDENTITY,
            "The development Info.plist must not activate the public preset")
    for name in ("PRIVACY.md", "INSTALL.md"):
        require((ROOT / "docs/release" / VERSION / name).is_file(), "Missing release document: " + name)
    require(source.name == "Nearpane.app" and source.is_dir() and not source.is_symlink(), "Expected a native Nearpane.app")
    require(not output.exists(), "Output already exists; preserve it and choose a new candidate directory")
    require(not qualification_pin or R4, "A qualification authority belongs only to the Spaces successor preset")
    require(upgrade_from is None or R4, "A predecessor upgrade source belongs only to the R4 successor")
    prior_catalog, prior_pin = read_predecessor(upgrade_from) if upgrade_from else (None, None)
    release_inventory = None
    qualification_pin_data = None
    if R4:
        require(identity == "-" or qualification_pin, "Developer ID R4 requires an independent qualification public key and preallocated evidence ID")
        if qualification_pin:
            require(qualification_pin.is_file() and qualification_pin.stat().st_size <= 4096, "Invalid R4 pin file")
            qualification_pin_data = validate_pin(json.loads(qualification_pin.read_bytes()))
    require(not (reuse_riftlet_from and reuse_modules_from), "Choose only one module reuse input")
    published_module_pin = published_modules_pin()
    require(reuse_modules_from is None or published_module_pin is not None,
            "Frozen modules belong to a different host build/tag")
    require(identity == "-" or published_module_pin is None or reuse_modules_from is not None,
            "Published modules require --reuse-modules-from with the original signed candidate")
    require(reuse_riftlet_from is None or requires_published_riftlet(),
            "No frozen Riftlet resource is registered for this build/tag; another tag's seal cannot be reused")
    require(identity == "-" or not requires_published_riftlet() or reuse_riftlet_from is not None or reuse_modules_from is not None,
            "This resource tag is frozen; Developer ID builds require --reuse-riftlet-from with its original signed candidate")
    revision, state = source_state()
    qualification_tool = native_qualification_tool(native_input_receipt, revision) if native_input_receipt else None
    if identity == "installed-product":
        identity = signing.product_fingerprint(cmd("/usr/bin/security", "find-identity", "-v", "-p", "codesigning"))
    seal, distribution = signer(identity)
    require(not distribution or state == "clean", "Distribution signing requires an unchanged, committed source tree")
    if R4 and distribution:
        release_inventory = release_versions.freeze_inventory(ROOT, (VERSION, BUILD))
        release_versions.verify_predecessor(release_inventory, prior_pin)

    output.mkdir(parents=True, mode=0o700)
    if qualification_tool:
        original_tool, tool_record = qualification_tool
        tool_path = output / tool_record["file"]
        tool_path.parent.mkdir(mode=0o700)
        shutil.copyfile(original_tool, tool_path)
        tool_path.chmod(0o700)
    app = output / "Nearpane.app"
    cmd("/usr/bin/ditto", "--norsrc", "--noextattr", source, app)
    original = info(app)
    require(original.get("NearpaneStageEngineSourceRevision") == revision and
            original.get("NearpaneStageEngineSourceState") == state, "Native input was built from a different source state")
    if R4:
        require(R4_PIN_KEY not in original, "A native input must not preselect the R4 qualification authority")
        require(not R4_FIXTURE_KEYS.intersection(original), "R4 packaging refuses fixture or diagnostic workspaces")
    resources, helpers = app / "Contents/Resources", app / "Contents/Helpers"
    # Never publish an input that lost the dot panel or contains the test build.
    dot_bundle.verify(app)
    if distribution:
        # Rebuild from the pinned runtime before sealing the outer application.
        # The helper owns its JIT entitlement and timestamp, not the Swift Host.
        build_distribution_dot(app, identity)
    # These are host-owned migration and basic boundary helpers, not a downloadable Riftlet dependency.
    (resources / "Profile").mkdir()
    for name in ("profile-migration.py", "profile_domains.py"):
        shutil.copyfile(ROOT / "scripts" / name, resources / "Profile" / name)
    (resources / "WorkRect").mkdir()
    shutil.copyfile(ROOT / "scripts/window-management.py", resources / "WorkRect/window-management.py")
    cmd(sys.executable, ROOT / "scripts/build-helper-runtime.py", app)
    catalog = make_modules(app, output, seal, distribution, reuse_riftlet_from, reuse_modules_from)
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
        if R4 and key in ("NearpaneStageEngineABI", "NearpaneSpacesEngineSHA256", "NearpaneSpaceActionSHA256",
                          "NearpaneCornerGuardianSHA256"):
            continue
        if key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription",
            "NSServices", "NearpaneStageEngineABI", "NearpaneSpacesEngineSHA256", "NearpaneSpaceActionSHA256",
            "NearpaneCornerGuardianSHA256", "NearpaneNativeAcceptanceSchema", "NearpaneP0DiagnosticPublicKey"):
            metadata.pop(key)
    metadata.pop("NearpaneUsageChannel", None)
    if usage_eligible(distribution, state):
        metadata["NearpaneUsageChannel"] = "stable"
    metadata.update({"CFBundleIdentifier": HOST_ID, "CFBundleName": "Nearpane", "CFBundleDisplayName": "Nearpane",
        "CFBundleShortVersionString": VERSION, "CFBundleVersion": str(BUILD), "LSMinimumSystemVersion": "26.0",
        "LSMultipleInstancesProhibited": True, "NearpaneReleasePreset": VERSION,
        "NearpaneSourceRevision": revision, "NearpaneSourceState": state,
        "NSAppleEventsUsageDescription": "音乐板在你连接播放器时读取歌曲和播放状态，并执行你选择的播放控制。截图板在你点击附加时访问浏览器草稿，不发送消息。"})
    # A development build must already contain the reviewed production channel;
    # packaging validates it instead of silently repairing a different feed/key.
    signing.gate.update_runtime.validate_configuration(metadata,
        signing.gate.update_runtime.load_channel_config(beta=R4))
    require(not {"NearpaneR4Predecessor", "NearpaneR4Prior102CatalogSHA256"}.intersection(original), "Unexpected predecessor pin in native input")
    if prior_catalog:
        (resources / "UpgradeModules/PredecessorOfficialModules.json").write_bytes(prior_catalog)
        metadata["NearpaneR4Predecessor"] = prior_pin
    if qualification_pin_data:
        metadata[R4_PIN_KEY] = qualification_pin_data
    write_plist(app / "Contents/Info.plist", metadata)
    (resources / "Release").mkdir()
    if release_inventory:
        write_json(resources / "Release/R4ReleaseInventory.json", release_inventory)
    for name in ("PRIVACY.md", "INSTALL.md"):
        shutil.copyfile(ROOT / "docs/release" / VERSION / name, resources / "Release" / name)
    shutil.copyfile(ROOT / "THIRD-PARTY-NOTICES.md", resources / "Release/THIRD-PARTY-NOTICES.md")
    for name, identifier in (("NearpaneDesktopReader", "NearpaneDesktopReader"),
                              ("NearpaneOrdinaryWindowController", "NearpaneOrdinaryWindowController"),
                              ("NearpaneAutomation", "com.holdsnow.nearpane.automation")):
        seal(helpers / name, identifier)
        if name == "NearpaneAutomation": metadata["NearpaneAutomationSHA256"]["Helpers/" + name] = sha(helpers / name)
        else: metadata[name + "SHA256"] = sha(helpers / name)
    write_plist(app / "Contents/Info.plist", metadata)
    if R4:
        for name, identifier in R4_HOST_HELPERS:
            path = helpers / name
            require(path.is_file() and not path.is_symlink() and sha(path) == metadata.get(name + "SHA256"),
                    "R4 helper differs from the source bundle: " + name)
            # SpaceAction is an unchanged SwiftPM linker-signed input and can
            # legitimately carry its UUID-suffixed identifier before sealing.
            # The native Guardian, in contrast, is explicitly identified at build.
            if name == "NearpaneSpaceAction":
                cmd("/usr/bin/codesign", "--verify", "--strict", path)
            else:
                bundle_signature(path, identifier, distribution=False)
            seal(path, identifier)
            metadata[name + "SHA256"] = sha(path)
        write_plist(app / "Contents/Info.plist", metadata)
    # Seal the pinned updater services before the enclosing automatic-update Host.
    for relative, identifier in signing.gate.update_runtime.COMPONENTS:
        seal(app / relative, identifier)
    require(not (R4 and distribution) or (qualification_pin_data is not None
            and info(app).get(R4_PIN_KEY) == qualification_pin_data),
            "R4 qualification public key changed or disappeared before Host signing")
    seal(app, HOST_ID, PUBLIC_ENTITLEMENTS)
    verification = verify_app(app, distribution=distribution)
    # Re-run the Host's strict public-resource check only after the signed
    # catalog and bundled music archive have been assembled into the final App.
    cmd(app / "Contents/MacOS/NearpaneHost", "--verify-bundled-resources")
    require(source_state() == (revision, state), "Source changed while creating the candidate")
    architecture = archive_architecture(verification["architectures"])
    archive = output / f"Nearpane-{VERSION}-{BUILD}-{architecture}.zip"
    archive_bundle(app, archive)
    report = {"format": 1, "decision": "HOLD", "version": VERSION, "build": BUILD,
        "tag": TAG, "moduleTag": MODULE_TAG, "sourceRevision": revision, "sourceState": state, "app": verification,
        "signing": "DEVELOPER_ID" if distribution else "ADHOC_ENGINEERING_ONLY",
        "notarization": "NOT_RUN", "gatekeeper": "NOT_RUN", "realProductAcceptance": "NOT_RUN",
        "modules": catalog["modules"], "artifacts": {archive.name: {"sha256": sha(archive), "byteCount": archive.stat().st_size}}}
    if qualification_tool:
        report["qualificationTool"] = qualification_tool[1]
    if reuse_riftlet_from is not None or reuse_modules_from is not None:
        report["moduleReuse"] = json.loads((output / "module-reuse.json").read_bytes())
    write_json(output / "package-verification.json", report)
    write_json(output / "acceptance-template.json", {"format": 1, "sourceRevision": revision,
        "executableSHA256": verification["executableSHA256"],
        **({"bundleTreeSHA256": None, "spacesWorkerSHA256": verification["spacesWorkerSHA256"],
            "r4Environment": {}} if R4 else {}),
        "checks": {name: {"status": "NOT_RUN", "evidence": []} for name in REQUIRED_CHECKS}})
    checksum_files(output)
    return report


def verify_app(app, *, distribution):
    metadata = info(app)
    require((metadata.get("CFBundleIdentifier"), metadata.get("CFBundleShortVersionString"), metadata.get("CFBundleVersion"))
            == (HOST_ID, VERSION, str(BUILD)), "Incorrect public application identity")
    require(metadata.get("NearpaneReleasePreset") == VERSION, "Incorrect public preset")
    require(all(metadata.get(key) == RELEASE_IDENTITY[key]
                for key in ("CFBundleDevelopmentRegion", "CFBundleLocalizations")),
            "Public application languages differ from the native Host")
    signing.gate.update_runtime.validate_configuration(metadata,
        signing.gate.update_runtime.load_channel_config(beta=R4))
    signing.gate.update_runtime.validate_layout(app)
    require(not any(key in metadata for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSServices")),
            "Unreleased permissions or Services remain in the public application")
    resources = app / "Contents/Resources"
    # The verified Riftlet adapter belongs in the screenshot package alone.
    require("NSDownloadsFolderUsageDescription" not in metadata and
            not os.path.lexists(resources / "SharedAttachments"),
            "Retired file board permission or attachment runtime remains in the public Host")
    require(not any((app / "Contents/Helpers" / name).exists() for name in FORBIDDEN_HELPERS), "Unreleased helper is present")
    require(not any((resources / name).exists() for name in
                   ("Nearpane_SaytileKit.bundle", "LocalASR", "ConnectionSample.pcm", "MediaRemote", "Riftlet_RiftletAdapters.bundle")),
            "A module payload remains embedded outside the official module manager")
    catalog = json.loads((resources / "OfficialModules.json").read_bytes())
    validate_catalog(catalog)
    pin = published_modules_pin()
    if distribution and pin is not None:
        require(sha(resources / "OfficialModules.json") == pin["catalogSHA256"],
                "The published module catalog cannot be regenerated")
    expected = {item["archiveName"] for item in catalog["modules"] if item["preinstalled"]}
    require({p.name for p in (resources / "BundledModules").iterdir()} == expected, "Incorrect preinstalled module archive inventory")
    for item in catalog["modules"]:
        if item["preinstalled"]:
            path = resources / "BundledModules" / item["archiveName"]
            require(sha(path) == item["sha256"] and path.stat().st_size == item["byteCount"], "Bundled module differs from the signed catalog")
    stage = {}
    if R4:
        require(not R4_FIXTURE_KEYS.intersection(metadata), "R4 public package contains diagnostic-only modes")
        require(type(metadata.get("NearpaneStageEngineABI")) is int and metadata["NearpaneStageEngineABI"] == 1
                and re.fullmatch(r"[a-f0-9]{64}", metadata.get("NearpaneSpacesEngineSHA256", "")),
                "Missing ABI-1 R4 worker fingerprint")
        require(metadata.get("NearpaneStageEngineSourceRevision") == metadata.get("NearpaneSourceRevision") and
                metadata.get("NearpaneStageEngineSourceState") == metadata.get("NearpaneSourceState"),
                "R4 engine provenance differs from the Host")
        for name, identifier in R4_HOST_HELPERS:
            path = app / "Contents/Helpers" / name
            require(path.is_file() and not path.is_symlink() and sha(path) == metadata.get(name + "SHA256"),
                    "R4 helper fingerprint differs: " + name)
            bundle_signature(path, identifier, distribution=distribution)
        old = next(i for i in catalog["modules"] if i["id"] == "com.holdsnow.nearpane.riftlet")
        migration = resources / "UpgradeModules"
        expected_migration = {old["archiveName"]}
        if "NearpaneR4Predecessor" in metadata:
            prior = metadata["NearpaneR4Predecessor"]
            require(isinstance(prior, dict) and set(prior) == {"version", "build", "sourceRevision", "catalogSHA256"}
                    and re.fullmatch(r"[a-f0-9]{40}", prior["sourceRevision"]), "Invalid predecessor release binding")
            prior_file = migration / "PredecessorOfficialModules.json"
            require(prior_file.is_file() and not prior_file.is_symlink() and prior_file.stat().st_size <= 65536
                    and sha(prior_file) == prior["catalogSHA256"], "Predecessor catalog changed")
            previous_catalog(prior_file.read_bytes(), prior["version"], prior["build"])
            expected_migration.add(prior_file.name)
        require({p.name for p in migration.iterdir()} == expected_migration and
                sha(migration / old["archiveName"]) == old["sha256"], "Offline Riftlet migration payload differs")
        stage = {"stageEngineABI": 1, "spacesWorkerSHA256": metadata["NearpaneSpacesEngineSHA256"]}
        if "NearpaneR4Predecessor" in metadata:
            stage["predecessor"] = metadata["NearpaneR4Predecessor"]
        if distribution:
            path = resources / "Release/R4ReleaseInventory.json"
            require(path.is_file() and not path.is_symlink() and path.stat().st_size <= 65536, "Missing signed R4 release freeze inventory")
            release_versions.validate_inventory(json.loads(path.read_bytes()), (VERSION, BUILD), release_versions.tracks(ROOT))
            stage["releaseInventorySHA256"] = sha(path)
        if distribution or R4_PIN_KEY in metadata:
            pin = validate_pin(metadata.get(R4_PIN_KEY))
            stage["qualificationEvidenceID"] = pin["evidenceID"]
            stage["qualificationPublicKeyDER"] = pin["publicKeyDER"]
            stage["qualificationPublicKeySHA256"] = hashlib.sha256(base64.b64decode(pin["publicKeyDER"])).hexdigest()
    bundle_signature(app, HOST_ID, distribution=distribution)
    signed = signing.gate.entitlements(app)
    require(signed == PUBLIC_ENTITLEMENTS, "Public Host entitlements differ from the first-release permission scope")
    component = dot_bundle.verify(app)
    bundle_signature(component, dot_bundle.BUNDLE_ID, distribution=distribution)
    architectures = host_architectures(app, distribution=distribution)
    binaries = signed_binary_inventory(app, distribution=distribution, required_architectures=architectures)
    signing.gate.app_icon.verify(app)
    if R4 and distribution:
        stage["signedHostABIProbe"] = verify_r4_host_abi(app)
        stage["hostCDHash"] = arm64_cdhash(app)
    return {"bundleIdentifier": HOST_ID, "version": VERSION, "build": BUILD,
            "executableSHA256": sha(app / "Contents/MacOS/NearpaneHost"), "bundleTreeSHA256": inventory_digest(app),
            "architectures": architectures, "binaries": binaries, **stage, "scope": "package_integrity_not_product_acceptance"}


def validate_catalog(catalog):
    require(catalog.get("format") == 1 and catalog.get("hostBuild") == BUILD, "Incorrect official catalog format/build")
    entries = catalog.get("modules", [])
    require(len(entries) == len(MODULES) and {e.get("id") for e in entries} == {m[1] for m in MODULES}, "Incorrect official module scope")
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
    verified = verify_app(app, distribution=distribution)
    architecture = archive_architecture(verified["architectures"])
    app_stapled = distribution and subprocess.run(
        ["/usr/bin/xcrun", "stapler", "validate", str(app)], stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True).returncode == 0
    suffix = "-unnotarized" if distribution and not app_stapled else ""
    dmg = output / f"Nearpane-{VERSION}-{BUILD}-{architecture}{suffix}.dmg"
    require(not dmg.exists(), "DMG already exists; do not replace frozen candidate bytes")
    with tempfile.TemporaryDirectory(prefix="nearpane-dmg-") as work:
        stage = Path(work)
        cmd("/usr/bin/ditto", app, stage / "Nearpane.app")
        os.symlink("/Applications", stage / "Applications")
        shutil.copyfile(ROOT / "docs/release" / VERSION / "INSTALL.md", stage / "安装说明.txt")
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
    if R4:
        with r4_notary.exclusive(output):
            return notarize_candidate(output, profile, identity)
    return notarize_candidate(output, profile, identity)


def notarize_candidate(output, profile, identity):
    report = json.loads((output / "package-verification.json").read_bytes())
    require(report["signing"] == "DEVELOPER_ID" and report["sourceState"] == "clean", "Only a frozen Developer ID package can be notarized")
    app = output / "Nearpane.app"
    verified = verify_app(app, distribution=True)
    architecture = archive_architecture(verified["architectures"])
    require(verified["executableSHA256"] == report["app"]["executableSHA256"], "Candidate code changed before notarization")
    receipts = output / "notary"
    receipts.mkdir(exist_ok=True)
    # LyricTile contains a native framework; Riftlet's signed resource-only bundle
    # contains no separately executable native code and has no staple target.
    app_archive = output / f"Nearpane-{VERSION}-{BUILD}-{architecture}.zip"
    pre_staple = output / (app_archive.name + ".pre-staple")
    submissions = [(output / f"Nearpane-{VERSION}-{BUILD}-lyrics.zip", "lyrics"),
                   (pre_staple if pre_staple.exists() else app_archive, "app")]
    if R4:
        submissions.insert(1, (output / f"Nearpane-{VERSION}-{BUILD}-spaces.zip", "spaces"))
    for archive, receipt_name in submissions:
        record = receipts / (receipt_name + ".json")
        if R4:
            r4_notary.submission(archive, record, profile, sha, cmd, report["sourceRevision"])
            continue
        if receipt_name == "lyrics" and not record.exists() and report.get("moduleReuse", {}).get("format") == 2:
            reused = report["moduleReuse"]
            prior = reused.get("musicNotarization", {})
            pin = published_modules_pin()
            require(pin is not None and reused.get("moduleTag") == MODULE_TAG and
                    reused.get("publishedSourceRevision") == pin["sourceRevision"] and
                    prior.get("id") == pin["lyricsNotaryID"] and prior.get("status") == "Accepted" and
                    prior.get("archiveSHA256") == pin["modules"]["com.holdsnow.nearpane.lyrictile"]["sha256"]
                    == sha(archive), "Reused music notarization does not bind the frozen module bytes")
            write_json(record, dict(prior, reusedPublishedModule=True))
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
        if R4:
            with tempfile.TemporaryDirectory(dir=receipts) as stage:
                complete_zip = Path(stage) / app_archive.name
                archive_bundle(app, complete_zip)
                os.replace(complete_zip, app_archive)
        else:
            archive_bundle(app, app_archive)
    # The final DMG contains the stapled App, then receives its own ticket.
    # Resume an existing accepted submission rather than uploading duplicate bytes.
    engineering_dmg = output / f"Nearpane-{VERSION}-{BUILD}-{architecture}-unnotarized.dmg"
    if engineering_dmg.exists():
        preserved = output / "engineering" / engineering_dmg.name
        preserved.parent.mkdir(exist_ok=True)
        require(not preserved.exists(), "An earlier unnotarized installer already exists in engineering evidence")
        engineering_dmg.rename(preserved)
    dmg = output / f"Nearpane-{VERSION}-{BUILD}-{architecture}.dmg"
    if not dmg.exists():
        make_dmg(output, identity)
    installer_receipt = receipts / "installer.json"
    if R4:
        response = r4_notary.submission(dmg, installer_receipt, profile, sha, cmd, report["sourceRevision"])
    elif installer_receipt.exists():
        saved = json.loads(installer_receipt.read_bytes())
        require(sha(dmg) in {saved.get("archiveSHA256"), saved.get("stapledSHA256")},
                "Installer bytes differ from the recorded submission")
        response = json.loads(cmd("/usr/bin/xcrun", "notarytool", "info", saved["id"], "--keychain-profile", profile, "--output-format", "json"))
        response["archiveSHA256"] = saved["archiveSHA256"]
    else:
        response = json.loads(cmd("/usr/bin/xcrun", "notarytool", "submit", dmg, "--keychain-profile", profile, "--wait", "--output-format", "json"))
        response["archiveSHA256"] = sha(dmg)
    if R4:
        if response.get("stapledSHA256") != sha(dmg):
            # Persist both identities before replacing the installer. Either file
            # can then be reconciled after an interruption without a second upload.
            with tempfile.TemporaryDirectory(dir=receipts) as stage:
                stapled = Path(stage) / dmg.name
                shutil.copyfile(dmg, stapled)
                cmd("/usr/bin/xcrun", "stapler", "staple", stapled)
                cmd("/usr/bin/xcrun", "stapler", "validate", stapled)
                response["stapledSHA256"] = sha(stapled)
                r4_notary.save(installer_receipt, response)
                os.replace(stapled, dmg)
    else:
        write_json(installer_receipt, response)
        require(response.get("status") == "Accepted", "Apple did not accept the installer")
        cmd("/usr/bin/xcrun", "stapler", "staple", dmg)
    cmd("/usr/bin/xcrun", "stapler", "validate", dmg)
    response["stapledSHA256"] = sha(dmg)
    if not R4:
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
            if R4:
                require((mount / "安装说明.txt").read_bytes() == (installed / "Contents/Resources/Release/INSTALL.md").read_bytes(),
                        "Installer instructions differ from the signed R4 release")
            verify_app(installed, distribution=True)
            cmd("/usr/bin/xcrun", "stapler", "validate", installed)
        finally:
            cmd("/usr/bin/hdiutil", "detach", mount)


def verify_installed_worker(worker, package, *, host_executable=None):
    app = package["app"]
    host = worker.get("hostExecutable") if isinstance(worker, dict) else None
    path = PurePosixPath(host) if isinstance(host, str) else PurePosixPath()
    require(isinstance(worker, dict) and worker.get("lifecycleSchema") == 2
            and path.is_absolute() and str(path) == host and ".." not in path.parts and len(path.parts) >= 5
            and path.parts[-3:] == ("Contents", "MacOS", "NearpaneHost")
            and path.parents[2].suffix.lower() == ".app"
            and (host_executable is None or host == str(host_executable))
            and isinstance(worker.get("workerExecutable"), str) and worker["workerExecutable"].startswith("/")
            and worker["workerExecutable"].endswith("/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine")
            and worker.get("sourceRevision") == package["sourceRevision"]
            and worker.get("hostCDHash") == app["hostCDHash"]
            and worker.get("installedWorkerSHA256") == worker.get("measuredWorkerSHA256") == app["spacesWorkerSHA256"]
            and worker.get("ownerVisibilityReturned") is True,
            "Missing original installed worker, measured executable or visibility return")


def verify_physical_gestures(raw, package, root=None, paths=None, *, host_executable=None):
    def verify_worker(worker, package):
        verify_installed_worker(worker, package, host_executable=host_executable)
    host = raw.get("host", {})
    platform = raw.get("platform", {})
    permissions = raw.get("hostCurrentPermissions", {})
    returned = raw.get("return", {})
    workers = returned.get("ledgerAndWorkers", {}).get("workers")
    require(isinstance(workers, list) and workers and all(isinstance(w, dict)
            and type(w.get("hostPID")) is int and w["hostPID"] > 1 and w["hostPID"] == raw.get("hostPID")
            and type(w.get("hostBirth")) is int and w["hostBirth"] > 0 and w["hostBirth"] == raw.get("hostBirth")
            and w.get("ownerVisibilityReturned") is True for w in workers), "Missing original worker visibility return")
    for worker in workers:
        verify_worker(worker, package)
        if worker["workerExecutable"].startswith("/private/tmp/nearpane-r4-product."):
            from r4_lifecycle_gate import verify_worker_archive
            require(root is not None and paths, "Signed gesture session lacks indexed original worker and cohort")
            require(raw.get("hostExit") == 0 and raw.get("profileIdentityUnchanged") is True
                    and len(raw.get("returnedDesktops", [])) == 2 and len(raw.get("fixtureExit", [])) == 2
                    and all(x.get("exit") == 0 and x.get("command") == "ownedWindowQuit" for x in raw["fixtureExit"]),
                    "Signed gesture observation lacks the original Host, fixture and desktop returns")
            record = verify_worker_archive(worker, paths, root, package, verify_worker, nonce=raw["fixtureNonce"], phase="product")
            measured = record["owner"]["environment"]
            require((measured["hardware"], measured["osBuild"], measured["sipEnabled"]) ==
                    (platform.get("model"), platform.get("build"), True),
                    "Physical gesture platform differs from its original worker environment")
    require(host.get("cdhash") == package["app"]["hostCDHash"], "Gesture observer did not measure the signed Host CDHash")
    paired = raw.get("physicalContactSource") == "operatorAfterBothNativeRoundTrips"
    require(raw.get("status") == "PASS" and (paired or raw.get("physicalContactSource") == "operatorAfterEachRoundTrip")
            and type(raw.get("syntheticInputs")) is int and raw["syntheticInputs"] == 0
            and type(raw.get("systemPreferenceWrites")) is int and raw["systemPreferenceWrites"] == 0
            and raw.get("preferencesUnchanged") is True and permissions.get("screenCapture") is True
            and permissions.get("accessibility") is True and returned.get("physicalTwice") is True
            and host.get("bundle") == HOST_ID and host.get("team") == TEAM
            and host.get("source") == package["sourceRevision"] and host.get("sha256") == package["app"]["executableSHA256"]
            and (host.get("version"), host.get("build")) == (VERSION, str(BUILD))
            and isinstance(platform.get("model"), str) and bool(platform["model"].strip())
            and supported_system_build(platform.get("build"))
            and re.fullmatch(r"27(?:\.[0-9]+){0,2}", platform.get("os", "")) is not None
            and package["app"].get("stageEngineABI") == 1
            and platform.get("SIP") == "System Integrity Protection status: enabled.",
            "A signed candidate needs physical trackpad, original permissions and actual worker return receipts")
    # Retain replay of the original desktop/sidebar observations from earlier candidates.
    actions = ("desktopSwitch", "missionControl") if paired else ("desktopSwitch", "missionControl", "appExpose")
    origins = ("sidebar",) if paired else ("desktop", "sidebar")
    cases, plan, operator = raw.get("cases", {}), raw.get("plan", {}), raw.get("operatorSettings", {})
    require(set(cases) == {f"{origin}/{action}" for origin in origins for action in actions}
            and set(plan) == set(operator) == set(actions) and "three" in operator.values(),
            "Missing original three-finger trackpad settings or required start regions")
    for key, case in cases.items():
        action = key.split("/")[1]
        if plan[action] == "DISABLED_BY_OPERATOR":
            require(not paired and operator[action] == "off" and case.get("status") == "DISABLED_BY_OPERATOR",
                    "Disabled gesture differs from the original operator setting")
            continue
        require(operator[action] in ("three", "four") and plan[action] == operator[action].upper()
                and case.get("status") == "PASS" and case.get("operatorConfirmed") is True,
                "Missing physical operator confirmation: " + key)
        witness = case.get("witness", {})
        times = [witness.get(k) for k in ("origin", "systemTransition", "windowsReturned", "selectionAndFocusRestored")]
        require(all(type(v) in (float, int) and math.isfinite(v) and v > 0 for v in times)
                and times[0] < times[1] <= times[2] < times[3],
                "Incomplete native transition, window return or selected focus: " + key)


def verify_r4_proof(name, check, root, package, *, host_executable=None):
    def verify_worker(worker, package):
        verify_installed_worker(worker, package, host_executable=host_executable)
    # The qualifier writes one indexed observation per scenario. Each result
    # refers to retained raw data; an unrelated file or a package-only PASS
    # cannot stand in for a measured product outcome.
    paths = {entry["path"] for entry in check["evidence"]}
    proof = check.get("observation")
    require(isinstance(proof, str) and proof in paths, "Missing R4 observation packet: " + name)
    data = json.loads((root / proof).read_bytes())
    require(data.get("schema") == 1 and data.get("scenario") == name and
            data.get("sourceRevision") == package["sourceRevision"] and
            data.get("executableSHA256") == package["app"]["executableSHA256"] and
            data.get("spacesWorkerSHA256") == package["app"]["spacesWorkerSHA256"] and
            data.get("physicalConsole") is True and data.get("cleanup") is True,
            "R4 observation belongs to another candidate or lacks clean physical completion: " + name)
    facts = data.get("observations", {})
    optional = {"nativeThreeFingerGesture"} if name == "r4_sidebar_pressure_and_native_gestures" else set()
    require(set(R4_QUALIFICATION[name]) <= set(facts) <= set(R4_QUALIFICATION[name]) | optional,
            "Incomplete R4 observations: " + name)
    for fact, observation in facts.items():
        trace = observation.get("raw")
        require(observation.get("status") == "PASS" and isinstance(trace, str) and trace != proof and trace in paths,
                "Missing bound raw R4 evidence: " + fact)
    try:
        if name == "r4_same_profile_crash_recovery_and_lifecycle":
            verify_lifecycle(facts, root, paths, package, verify_worker)
        elif name in ("r4_last_window_yellow_and_safe_input", "r4_selection_timing_and_rapid_inputs"):
            from r4_native_runtime_evidence import verify_runtime_evidence
            verify_runtime_evidence(name, data, root, paths, package, verify_worker)
        elif name in ("r4_sidebar_pressure_and_native_gestures", "r4_exact_focus_and_native_groups"):
            from r4_sidebar_evidence import verify_sidebar_groups
            verify_sidebar_groups(name, data, root, paths, package, verify_worker)
            if name == "r4_sidebar_pressure_and_native_gestures" and "nativeThreeFingerGesture" in facts:
                gesture = root / facts["nativeThreeFingerGesture"]["raw"]
                verify_physical_gestures(json.loads(gesture.read_bytes()), package, root, paths, host_executable=host_executable)
        elif name == "r4_module_install_delete_and_101_upgrade":
            from acceptance.r4_install_upgrade import verify_module_upgrade
            verify_module_upgrade(name, data, root, paths, package, verify_worker)
        else:
            raise ValueError("Missing raw R4 evidence verifier: " + name)
    except (KeyError, IndexError, TypeError, AttributeError, OSError) as error:
        raise ValueError("Incomplete original R4 evidence for " + name + ": " + str(error)) from error


def validate_acceptance(receipt, package, evidence_root, *, prepublish=False):
    require(receipt.get("format") == 1 and receipt.get("sourceRevision") == package["sourceRevision"] and
            receipt.get("executableSHA256") == package["app"]["executableSHA256"], "Acceptance belongs to different candidate code")
    if R4:
        require(receipt.get("bundleTreeSHA256") == package["app"]["bundleTreeSHA256"] and
                receipt.get("spacesWorkerSHA256") == package["app"]["spacesWorkerSHA256"],
                "R4 qualification must bind the stapled Host and its exact installed worker")
        target = receipt.get("r4Environment", {})
        require(isinstance(target.get("model"), str) and bool(target["model"].strip())
                and supported_system_build(target.get("kernelBuild")) and package["app"].get("stageEngineABI") == 1
                and target.get("sipEnabled") is True and target.get("physicalConsole") is True
                and bool(package["app"].get("hostCDHash")) and bool(package["app"].get("qualificationEvidenceID"))
                and target.get("hostCDHash") == package["app"].get("hostCDHash")
                and target.get("evidenceID") == package["app"].get("qualificationEvidenceID"),
                "R4 physical environment, supported ABI and measured candidate identity are required")
    checks = receipt.get("checks", {})
    require(set(checks) == set(REQUIRED_CHECKS), "Acceptance checklist is incomplete or contains unknown gates")
    accepted_limitations = []
    for name in REQUIRED_CHECKS:
        check = checks[name]
        limitation = None
        if "acceptedLimitation" in check:
            decision = check["acceptedLimitation"]
            # An unfinished subjective confirmation may receive a recorded release
            # decision. A known behavior failure must remain FAIL, never PARTIAL.
            require(name == "system_screenshot_collection" and check.get("status") == "PARTIAL" and
                    isinstance(decision, dict) and decision.get("scope") == "physical_trackpad_subjective_feel" and
                    all(isinstance(decision.get(key), str) and decision[key].strip()
                        for key in ("rationale", "decidedBy")),
                    "Unsupported or incomplete accepted limitation: " + name)
            limitation = {"check": name, "status": "PARTIAL",
                          **{key: decision[key] for key in ("scope", "rationale", "decidedBy")}}
        if prepublish and name in ("website_download_readback", "beta_download_readback") and check.get("status") == "NOT_RUN":
            continue
        require((check.get("status") == "PASS" or limitation is not None) and check.get("evidence"),
                "Acceptance is incomplete: " + name)
        for evidence in check["evidence"]:
            relative = Path(evidence.get("path", ""))
            require(not relative.is_absolute() and ".." not in relative.parts and relative.parts, "Invalid evidence path")
            path = evidence_root / relative
            require(path.is_file() and not path.is_symlink() and evidence_root.resolve() in path.resolve().parents
                    and sha(path) == evidence.get("sha256"), "Evidence missing or changed: " + str(relative))
        if R4 and name in R4_QUALIFICATION:
            verify_r4_proof(name, check, evidence_root, package)
        if limitation is not None:
            accepted_limitations.append(limitation)
    return accepted_limitations


def verify_r4_module_set(output, report):
    catalog = json.loads((output / "OfficialModules.json").read_bytes())
    validate_catalog(catalog)
    require(catalog == json.loads((output / "Nearpane.app/Contents/Resources/OfficialModules.json").read_bytes()),
            "R4 public module catalog differs from the Host")
    for module in catalog["modules"]:
        archive = output / module["archiveName"]
        require(archive.is_file() and sha(archive) == module["sha256"] and archive.stat().st_size == module["byteCount"],
                "R4 public module archive differs from Host catalog")
        if module["id"] == "com.holdsnow.nearpane.desktop":
            verify_module_archive_paths(archive, module["bundleName"])
            with tempfile.TemporaryDirectory(prefix="nearpane-r4-worker-") as directory:
                cmd("/usr/bin/ditto", "-x", "-k", archive, directory)
                bundle = Path(directory) / module["bundleName"]
                worker = bundle / "Contents/Helpers/NearpaneSpacesEngine"
                bundle_signature(bundle, module["bundleIdentifier"], distribution=True)
                bundle_signature(worker, WORKER_ID, distribution=True)
                require(info(bundle).get("NearpaneStageEngineABI") == 1 and
                        sha(worker) == info(bundle).get("NearpaneSpacesEngineSHA256") == report["app"]["spacesWorkerSHA256"],
                        "Published Spaces worker disagrees with its signed module or Host")
                verify_r4_worker_protocol(worker)


def r4_module_assets(report, qualification):
    names = [f"Nearpane-{VERSION}-{BUILD}-{slug}.zip" for slug, *_ in MODULES]
    require(R4 and report.get("tag") == TAG and report.get("moduleTag") == MODULE_TAG
            and qualification.get("assetName") == R4_SIDECAR and qualification.get("url") == DOWNLOAD_BASE + "/" + R4_SIDECAR,
            "Wrong R4 module distribution identity")
    return {**{name: report["artifacts"][name] for name in names},
            R4_SIDECAR: {k: qualification[k] for k in ("sha256", "byteCount")}}


def r4_module_plan(output, *, public_readback):
    from r4_public_assets import readback
    qualification = qualification_gate(output, prepublish=True)
    report = json.loads((output / "package-verification.json").read_bytes())
    app = output / "Nearpane.app"
    require(verify_app(app, distribution=True) == report["app"], "Frozen R4 Host verification changed")
    live = release_versions.release_inventory(ROOT, (VERSION, BUILD))
    release_versions.verify_predecessor(live, info(app).get("NearpaneR4Predecessor"),
                                        measured_revision=report["sourceRevision"])
    verify_r4_module_set(output, report)
    assets = r4_module_assets(report, qualification)
    for name, item in assets.items():
        path = output / name
        require(path.is_file() and not path.is_symlink() and path.stat().st_size == item["byteCount"]
                and sha(path) == item["sha256"], "Module publication input differs from frozen bytes: " + name)
    plan = {"scope": "R4_MODULE_ASSETS_ONLY", "moduleTag": MODULE_TAG,
            "sourceRevision": report["sourceRevision"], "assets": assets, "hostDecision": "NOT_RUN"}
    if public_readback:
        plan["publicRelease"] = readback(MODULE_TAG, report["sourceRevision"], assets, prerelease=True)
    return plan


def final_gate(output, acceptance, *, prepublish=False):
    report = json.loads((output / "package-verification.json").read_bytes())
    if R4:
        require((report.get("version"), report.get("build"), report.get("tag"), report.get("moduleTag")) ==
                (VERSION, BUILD, TAG, MODULE_TAG), "R4 candidate report has the wrong release identity")
        require(info(output / "Nearpane.app").get("NearpaneSourceRevision") == report.get("sourceRevision"),
                "R4 candidate source revision differs from its signed Host")
    require(report.get("signing") == "DEVELOPER_ID" and report.get("sourceState") == "clean" and
            report.get("notarization") == "ACCEPTED_APP_MODULE_AND_DMG" and report.get("gatekeeper") == "PASS",
            "Signing, notarization and Gatekeeper must pass before a public GO")
    verified = verify_app(output / "Nearpane.app", distribution=True)
    require(verified == report["app"], "Packaged App differs from the verified candidate")
    if R4:
        # Beta keeps the existing Stable website and feed as predecessor inputs.
        # Its own signed artifacts are read back from the independent Beta tag.
        live_inventory = release_versions.release_inventory(ROOT, (VERSION, BUILD))
        release_versions.verify_predecessor(live_inventory, info(output / "Nearpane.app").get("NearpaneR4Predecessor"),
                                            measured_revision=report["sourceRevision"])
        report["r4CurrentReleaseTracks"] = live_inventory
        allowed = {f"Nearpane-{VERSION}-{BUILD}-arm64.{ext}" for ext in ("dmg", "zip")}
        allowed.update(f"Nearpane-{VERSION}-{BUILD}-{slug}.zip" for slug, *_ in MODULES)
        require(set(report["artifacts"]) == allowed, "R4 public asset inventory differs from the five named artifacts")
    for name, expected in report["artifacts"].items():
        path = output / name
        require(path.is_file() and sha(path) == expected["sha256"] and path.stat().st_size == expected["byteCount"],
                "A final downloadable artifact changed: " + name)
    receipt = json.loads(acceptance.read_bytes())
    limitations = validate_acceptance(receipt, report, acceptance.parent, prepublish=prepublish)
    if R4:
        verify_r4_module_set(output,report)
        from r4_public_assets import readback
        report["r4Qualification"] = qualification_gate(output, prepublish=True)
        report["publicModuleRelease"] = readback(MODULE_TAG, report["sourceRevision"],
            r4_module_assets(report, report["r4Qualification"]), prerelease=True)
        report["r4Qualification"]["publicReadback"] = report["publicModuleRelease"]["assets"][R4_SIDECAR]["anonymousReadback"]
        if not prepublish:
            host_names = [f"Nearpane-{VERSION}-{BUILD}-arm64.{ext}" for ext in ("zip", "dmg")]
            report["publicHostRelease"] = readback(TAG, report["sourceRevision"],
                {name: report["artifacts"][name] for name in host_names}, prerelease=True)
        report["publication"] = {"channel": "beta", "prerelease": True, "makeLatest": False,
            "feedURL": signing.gate.update_runtime.BETA_FEED_URL}
        require(receipt["r4Environment"].get("hostCDHash") == report["r4Qualification"]["hostCDHash"] and
                receipt["r4Environment"].get("evidenceID") == report["r4Qualification"]["evidenceID"],
                "Physical release acceptance and signed qualification must identify the same measured Host and evidence")
    report.update(decision="READY_FOR_PUBLIC_READBACK" if prepublish else "GO",
                  realProductAcceptance="ACCEPTED_WITH_LIMITATION" if limitations else "PASS",
                  acceptanceSHA256=sha(acceptance))
    if limitations:
        report["acceptedLimitations"] = limitations
    else:
        report.pop("acceptedLimitations", None)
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
    build.add_argument("--reuse-modules-from", type=Path,
                       help="Original signed candidate for this module tag; reuse both published ZIPs and the catalog byte-for-byte")
    build.add_argument("--upgrade-from", type=Path, help="R4 only: signed, stapled predecessor Nearpane.app with its original module catalog")
    build.add_argument("--qualification-pin", type=Path, help="R4 only: independent physical authority public DER and preallocated evidence ID JSON")
    build.add_argument("--native-input-receipt", type=Path, help="R4 CI native-input.json; reuse its same-source qualification tool without compiling")
    if R4:
        modules = sub.add_parser("module-assets", help="Verify the four frozen module-tag files before normal network installation")
        modules.add_argument("output", type=Path)
        modules.add_argument("--public-readback", action="store_true", help="Check the exact public tag and all four downloads")
        stage = sub.add_parser("qualification-stage", help="Stage the signed Spaces module in a fresh private fixture profile")
        stage.add_argument("output", type=Path)
        stage.add_argument("--profile", type=Path, required=True, help="Fresh profile outside the candidate and source")
        payload = sub.add_parser("qualification-payload")
        payload.add_argument("output", type=Path)
        payload.add_argument("--measurement", type=Path, required=True)
        payload.add_argument("--out", type=Path, required=True)
        envelope = sub.add_parser("qualification-envelope")
        envelope.add_argument("output", type=Path)
        envelope.add_argument("--payload", type=Path, required=True)
        envelope.add_argument("--signature", type=Path, required=True)
    dmg = sub.add_parser("dmg"); dmg.add_argument("output", type=Path); dmg.add_argument("--identity", default="-")
    verify = sub.add_parser("verify"); verify.add_argument("app", type=Path); verify.add_argument("--distribution", action="store_true")
    notary = sub.add_parser("notarize"); notary.add_argument("output", type=Path)
    notary.add_argument("--keychain-profile", required=True); notary.add_argument("--identity", default="installed-product")
    gate = sub.add_parser("gate"); gate.add_argument("output", type=Path); gate.add_argument("--acceptance", type=Path, required=True)
    gate.add_argument("--prepublish", action="store_true",
                      help="Permit only the final website download readback to remain NOT_RUN; "
                           "keep any supported PARTIAL decision explicit; never returns GO")
    args = parser.parse_args()
    if args.operation == "prepare": result = prepare(args.app.resolve(), args.output.absolute(), args.identity,
        args.reuse_riftlet_from.resolve() if args.reuse_riftlet_from else None,
        args.reuse_modules_from.resolve() if args.reuse_modules_from else None, args.qualification_pin,
        args.upgrade_from.absolute() if args.upgrade_from else None, args.native_input_receipt)
    elif args.operation == "module-assets":
        result = r4_module_plan(args.output.resolve(), public_readback=args.public_readback)
    elif args.operation == "qualification-stage":
        result = stage_qualification_fixture(args.output.resolve(), args.profile.absolute())
    elif args.operation == "qualification-payload":
        result = qualification_operation(args.output.resolve(), "payload", args.measurement.resolve(), args.out.absolute())
    elif args.operation == "qualification-envelope":
        result = qualification_operation(args.output.resolve(), "envelope", args.payload.resolve(), args.signature.resolve(),
                                         args.output.resolve() / R4_SIDECAR)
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
