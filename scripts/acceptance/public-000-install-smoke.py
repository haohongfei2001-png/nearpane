#!/usr/bin/env python3
"""Install one fixed, notarized engineering DMG on a fresh macOS Actions runner.

This never signs, publishes, changes TCC, deletes quarantine, force-quits, or uses
an application fixture/home override. The sole permitted UI action is one exact
Apple standard first-open confirmation after full candidate identity validation.
"""
import argparse
from contextlib import closing
import datetime
import errno
import fcntl
import hashlib
import importlib
import importlib.util
import json
import os
import platform
from pathlib import Path
import plistlib
import pwd
import re
import select
import shutil
import stat
import subprocess
import sys
import time
import uuid

# Also loaded by path from private-upgrade-smoke, where the acceptance
# directory is not on sys.path. Resolve the sibling from this checkout.
_draft_spec = importlib.util.spec_from_file_location(
    "r4_install_draft", Path(__file__).resolve().with_name("r4_install_draft.py"))
_draft = importlib.util.module_from_spec(_draft_spec)
_draft_spec.loader.exec_module(_draft)
committed_package, install_assets = _draft.committed_package, _draft.install_assets

REPOSITORY = "haohongfei2001-png/nearpane"
HOST = "com.holdsnow.nearpane.alpha"
TEAM = "ZB9D4T66QB"
LYRICS = "com.holdsnow.nearpane.lyrictile"
RIFTLET = "com.holdsnow.nearpane.riftlet"
SPACES = "com.holdsnow.nearpane.desktop"
R4_FEED = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-beta-updates/appcast.xml"
NOTEBOOK = "com.holdsnow.nearpane.memo"
FILES = "com.holdsnow.nearpane.files"
TASKS = "com.holdsnow.nearpane.tasks"
SCRIPTS = Path(__file__).resolve().parent
RELEASE_IDENTITY = plistlib.loads((SCRIPTS.parents[1] / "Resources/Info.plist").read_bytes())
VERSION = RELEASE_IDENTITY["CFBundleShortVersionString"]
BUILD = str(RELEASE_IDENTITY["CFBundleVersion"])


class Blocked(Exception):
    pass


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for part in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(part)
    return value.hexdigest()


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def r4_mode(args):
    return getattr(args, "mode", "installation-smoke") == "r4-installation-smoke"


def fixed_draft_asset(release, args, package=None):
    if r4_mode(args):
        asset, _ = install_assets(release, package, source=args.expected_source, release_id=args.release_id,
                                  dmg_id=args.asset_id, spaces_id=args.spaces_asset_id)
        require(asset["digest"] == "sha256:" + args.sha256, "DMG digest differs from the explicit input")
        return asset
    require(release["draft"] is True and release["prerelease"] is True and release["published_at"] is None,
            "Only an unpublished engineering draft may be used")
    version, build = VERSION, BUILD
    require(release["target_commitish"] == args.expected_source, "Draft source mismatch")
    require(release["tag_name"].startswith("nearpane-engineering-" + version + "-"), "Draft tag mismatch")
    matches = [item for item in release["assets"] if item["id"] == args.asset_id]
    require(len(matches) == 1, "Fixed asset ID is not in this draft")
    asset = matches[0]
    require(asset["name"] == f"Nearpane-{version}-{build}-arm64.dmg" and
            asset["state"] == "uploaded" and type(asset["size"]) is int and 0 < asset["size"] <= 512 * 1024 * 1024,
            "Expected the current release's final arm64 DMG, never an unnotarized artifact")
    require(not asset.get("digest") or asset.get("digest") == "sha256:" + args.sha256,
            "Server asset digest differs from the explicit input")
    return asset


def validate_app_identity(info, source, version=VERSION, build=BUILD):
    require((info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"])
            == (HOST, version, build), "App identity differs from the fixed asset")
    require(info.get("NearpaneSourceRevision") == source and
            info.get("NearpaneSourceState") == "clean" and info.get("NearpaneReleasePreset") == version,
            "App source/preset differs from the expected candidate")


def r4_catalog(catalog, frozen):
    rows = catalog["modules"]
    require(catalog.get("format") == 1 and catalog.get("hostBuild") == frozen["build"]
            and len(rows) == 3 and {r["id"] for r in rows} == {LYRICS, RIFTLET, SPACES}
            and all(r["preinstalled"] is (r["id"] == LYRICS) and r["teamID"] == TEAM for r in rows)
            and sorted(rows, key=lambda r: r["id"]) == sorted(frozen["modules"], key=lambda r: r["id"]),
            "Signed R4 catalog or preinstall set differs from frozen candidate")


def r4_artifact(package, args):
    name = f"Nearpane-{package['version']}-{package['build']}-arm64.dmg"
    require((package.get("sourceRevision"),
             package.get("sourceState"), package.get("signing")) ==
            (args.expected_source, "clean", "DEVELOPER_ID")
            and package["artifacts"][name]["sha256"] == args.sha256
            and type(package["artifacts"][name]["byteCount"]) is int and package["artifacts"][name]["byteCount"] > 0
            and type(package["app"]["stageEngineABI"]) is int and package["app"]["stageEngineABI"] == 1
            and package["installer"]["appStapled"] is True
            and all(re.fullmatch(r"[a-f0-9]{64}", package["app"][k]) for k in
                    ("bundleTreeSHA256", "executableSHA256", "spacesWorkerSHA256"))
            and re.fullmatch(r"[a-f0-9]{40}", package["app"]["hostCDHash"]),
            "Fixed original Developer ID R4 package evidence differs from the requested source or DMG")
    return package["artifacts"][name]


def validate_fresh_module_choices(modules, *, r4=False):
    # Notebook, files and tasks are independent embedded modules. Optional
    # screenshot/file/task boards and the R4 Spaces board start disabled.
    expected = {LYRICS, RIFTLET, NOTEBOOK, FILES, TASKS} | ({SPACES} if r4 else set())
    enabled = {LYRICS, NOTEBOOK}
    require(len(modules) == len(expected) and {entry["id"] for entry in modules} == expected,
            "Unexpected first-run module choices")
    require({entry["id"] for entry in modules if entry["enabled"]} == enabled,
            "Incorrect initial enabled modules")


class Smoke:
    def __init__(self, args):
        self.args = args
        self.output = args.output.absolute()
        require(not self.output.exists(), "Evidence output already exists")
        self.output.mkdir(parents=True, mode=0o700)
        self.work = Path(os.environ["RUNNER_TEMP"]).resolve() / ("nearpane-install-" + uuid.uuid4().hex)
        self.work.mkdir(mode=0o700)
        self.r4 = r4_mode(args)
        self.app = Path("/Applications/Nearpane.app") if self.r4 else self.work / "Applications/Nearpane.app"
        self.observer = self.work / "install-observe"
        self.session = self.work / "session"
        self.catalog = None
        self.support = None
        self.active_identity = None
        self.runtime_app = None
        self.version, self.build = (None, None) if self.r4 else (VERSION, BUILD)
        self.confirmation_attempted = False
        self.cdhash = None
        self.console_ready = False
        self.receipt = {"format": 1, "sourceRevision": args.expected_source, "decision": "HOLD",
            "version": self.version, "build": int(self.build) if self.build else None,
            "scope": "fresh_macos_install_first_launch_normal_exit_restart_and_data_paths_only",
            "repository": REPOSITORY, "startedAt": now(), "checks": {}, "status": "RUNNING",
            "browserDownloadTested": False, "businessAcceptanceTested": False,
            "notTested": ["real_music", "screenshots", "browser_attachment", "permission_denial_and_reauthorization", "website_download"],
            "homeOverrideUsed": False, "fixtureFlagsUsed": False, "tccModified": False,
            "quarantineRemoved": False, "forceTerminationUsed": False,
            "standardFirstOpenConfirmationAttempted": False,
            "workflowRun": os.environ.get("GITHUB_RUN_ID"), "runnerImage": os.environ.get("ImageVersion"),
            "driverRevision": os.environ.get("GITHUB_SHA"), "driverSHA256": digest(Path(__file__))}
        self.save()

    def save(self):
        self.write("installation-smoke.json", self.receipt)

    def write(self, name, data):
        (self.output / name).write_text(json.dumps(data, ensure_ascii=False, sort_keys=True, indent=2) + "\n")

    def run(self, label, arguments, *, timeout=30, required=True, log=True, stdout=None):
        args = [str(value) for value in arguments]
        environment = dict(os.environ)
        if args[0] != "gh":
            environment.pop("GH_TOKEN", None)
            environment.pop("GITHUB_TOKEN", None)
        result = subprocess.run(args, stdout=stdout if stdout is not None else subprocess.PIPE,
                                stderr=subprocess.PIPE, timeout=timeout, env=environment)
        if log and args[0] != "gh":
            with (self.output / "commands.log").open("a") as stream:
                stream.write(json.dumps({"at": now(), "step": label, "arguments": args,
                                        "exitCode": result.returncode}) + "\n")
                if result.stdout is not None:
                    stream.write(result.stdout.decode(errors="replace")[-24000:] + "\n")
                stream.write(result.stderr.decode(errors="replace")[-12000:] + "\n")
        if required and result.returncode:
            if args[0] == "gh":
                # Preserve only status codes from gh's stderr, never its response
                # body, credential-bearing diagnostics or authenticated URLs.
                statuses = list(dict.fromkeys(int(value) for value in re.findall(
                    rb"\bHTTP(?:/[0-9.]+)?[ \t]+([1-5][0-9]{2})(?![0-9])", result.stderr or b"")))
                self.write("github-access-blocked.json", {"step": label, "exitCode": result.returncode,
                    "repository": REPOSITORY, "httpStatus": statuses[-1] if statuses else None,
                    "observedHTTPStatuses": statuses, "checkedAt": now()})
                suffix = " (HTTP " + str(statuses[-1]) + ")" if statuses else " (HTTP status not reported)"
                raise Blocked("The fixed engineering draft/asset could not be read with the job's repository token" + suffix)
            raise ValueError(label + " failed; see the bounded command log")
        return result

    def api(self, endpoint):
        result = self.run("github_metadata", ["gh", "api", "repos/" + REPOSITORY + endpoint], log=False)
        return json.loads(result.stdout)

    def observe(self, label, *, preflight=False):
        arguments = [self.observer, "preflight"] if preflight else [self.observer, "state", self.runtime_app or self.app]
        result = json.loads(self.run(label, arguments, log=False).stdout)
        self.write(label + ".json", result)
        return result

    def build_observers(self):
        for source, target in [("public-000-install-observe.swift", self.observer),
                               ("public-000-session.swift", self.session)]:
            self.run("compile_" + target.name, ["xcrun", "swiftc", "-parse-as-library", SCRIPTS / source,
                                             "-o", target], timeout=120)

    def preflight(self):
        if self.r4:
            require(os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted" and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
                    and self.app.parent.resolve(strict=True) == self.app.parent and not os.path.lexists(self.app),
                    "R4 installation requires a fresh hosted runner and an absent canonical /Applications/Nearpane.app")
            frozen = self.args.frozen_source.resolve(strict=True)
            require(self.run("frozen_source_revision", ["git", "-C", frozen, "rev-parse", "HEAD"]).stdout.decode().strip() == self.args.expected_source
                    and not self.run("frozen_source_changes", ["git", "-C", frozen, "status", "--porcelain"]).stdout.strip(),
                    "R4 installation requires the exact clean source for the signed payload")
            sys.path.insert(0, str(SCRIPTS.parent))
            self.release = importlib.import_module("public-release")
            preset = self.release.release_versions.reviewed_preset(frozen)
            self.channel = json.loads((frozen / "Dependencies/nearpane-beta-update-channel.json").read_bytes())
            require(self.channel["feedURL"] == R4_FEED and self.channel["bundleIdentifier"] == HOST, "Frozen update channel differs")
            data = committed_package(SCRIPTS.parents[1], self.args.expected_source, preset)
            self.version, self.build = preset[0], str(preset[1])
            self.receipt.update(version=self.version, build=preset[1])
            self.package = json.loads(data)
            self.artifact = r4_artifact(self.package, self.args)
            self.receipt["packageReceiptSHA256"] = hashlib.sha256(data).hexdigest()
            self.receipt["installationMode"] = self.args.mode
        self.build_observers()
        observed = self.observe("fresh-runner", preflight=True)
        require(observed["osMajor"] in (26, 27) and platform.machine() == "arm64", "Expected an actual macOS 26 or 27 Apple silicon runner")
        require(Path(os.environ["HOME"]).resolve() == Path(observed["home"]).resolve(), "Runner home mismatch")
        if self.r4:
            require(Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() == Path(observed["home"]).resolve(),
                    "R4 requires the login account's original system home")
        require(observed["cleanProductState"] is True, "Runner already has product data, applications or GUI processes")
        # NSWorkspace omits non-GUI helpers. Read executable names only, not user
        # command lines, and retain only product matches in the evidence.
        listing = self.run("process_names", ["/bin/ps", "-axo", "pid=,comm="], log=False).stdout.decode()
        matches = [line.strip() for line in listing.splitlines()
                   if re.search(r"(?:^|/)(?:Nearpane\w*|LyricTile|Riftlet)(?:$|\.app/)", line, re.I)]
        self.write("fresh-product-processes.json", {"matches": matches})
        require(not matches, "Runner already has a product/helper process")
        self.support = Path(observed["applicationSupport"])
        require(self.support == Path(observed["home"]) / "Library/Application Support", "Unexpected normal user data root")
        self.receipt["checks"]["noPriorProductState"] = "PASS"
        self.receipt["home"] = observed["home"]
        self.receipt["applicationSupport"] = str(self.support)
        self.receipt["systemVersion"] = observed["systemVersion"]
        self.console_ready = observed["console"]["unlockedConsole"] is True and bool(observed["visibleFrames"])
        self.receipt["checks"]["usableWindowServerSession"] = "PASS" if self.console_ready else "BLOCKED"
        self.save()

    def acquire(self):
        release = self.api("/releases/" + str(self.args.release_id))
        asset = fixed_draft_asset(release, self.args, self.package if self.r4 else None)
        if self.r4:
            require(asset["size"] == self.artifact["byteCount"], "Draft DMG size differs from the notarized original")
            self.receipt["privateInstallAssets"] = [{k: row[k] for k in ("id", "name", "size", "digest")}
                                                   for row in release["assets"]]
        dmg = self.work / asset["name"]
        # gh follows the authenticated API redirect without exposing the token in
        # command arguments or passing it to an arbitrary caller-supplied URL.
        with dmg.open("xb") as target:
            self.run("download_fixed_draft_asset", ["gh", "api", "repos/" + REPOSITORY + "/releases/assets/" +
                     str(self.args.asset_id), "-H", "Accept: application/octet-stream"],
                     timeout=180, stdout=target, log=False)
        require(dmg.stat().st_size == asset["size"] and digest(dmg) == self.args.sha256, "Downloaded DMG bytes differ")
        quarantine = "0083;" + format(int(time.time()), "x") + ";NearpaneCI;" + str(uuid.uuid4()).upper()
        self.run("add_test_download_quarantine", ["/usr/bin/xattr", "-w", "com.apple.quarantine", quarantine, dmg])
        self.receipt["quarantine"] = {"source": "explicit_test_attribute_on_task_download_not_a_browser_download",
                                       "downloadValue": quarantine}
        self.receipt["download"] = {"releaseID": release["id"], "assetID": asset["id"],
            "name": asset["name"], "byteCount": asset["size"], "sha256": self.args.sha256,
            "serverDigest": asset.get("digest"), "draft": True, "tag": release["tag_name"]}
        self.receipt["checks"]["authenticatedFixedAssetBytes"] = "PASS"
        self.save()
        return dmg

    def signature(self, path, identifier):
        requirement = ('anchor apple generic and identifier "' + identifier + '" and '
                       'certificate leaf[subject.OU] = "' + TEAM + '" and '
                       'certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
        self.run("strict_Developer_ID", ["/usr/bin/codesign", "--verify", "--strict", "--deep", "-R=" + requirement, path])

    def install(self, dmg):
        assessment = self.run("Gatekeeper_status", ["/usr/sbin/spctl", "--status"], required=False)
        if assessment.returncode != 0 or "assessments enabled" not in (assessment.stdout + assessment.stderr).decode(errors="replace"):
            self.receipt["checks"]["GatekeeperEnabledOnRunner"] = "BLOCKED"
            self.save()
            raise Blocked("Gatekeeper assessments are disabled or cannot be verified on this runner; no security setting was changed")
        self.receipt["checks"]["GatekeeperEnabledOnRunner"] = "PASS"
        self.run("disk_image_integrity", ["/usr/bin/hdiutil", "verify", dmg], timeout=60)
        self.signature(dmg, HOST + ".installer")
        self.run("disk_image_staple", ["xcrun", "stapler", "validate", dmg])
        self.run("disk_image_Gatekeeper", ["/usr/sbin/spctl", "--assess", "--type", "open",
                                           "--context", "context:primary-signature", "-vvv", dmg])
        mount = self.work / "mount"
        mount.mkdir()
        self.run("mount_read_only", ["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen",
                                      "-mountpoint", mount, dmg], timeout=60)
        try:
            enclosed = mount / "Nearpane.app"
            require(enclosed.is_dir() and not enclosed.is_symlink(), "DMG has no regular Nearpane.app")
            self.signature(enclosed, HOST)
            self.run("enclosed_app_staple", ["xcrun", "stapler", "validate", enclosed])
            info = plistlib.loads((enclosed / "Contents/Info.plist").read_bytes())
            validate_app_identity(info, self.args.expected_source, self.version, self.build)
            if self.r4:
                require(self.release.inventory_digest(enclosed) == self.package["app"]["bundleTreeSHA256"]
                        and not os.path.lexists(self.app), "Enclosed R4 tree changed or an installation already exists")
                # mkdir is an exclusive reservation. ditto can never merge into an earlier installation.
                self.app.mkdir(mode=0o755)
            else:
                self.app.parent.mkdir(mode=0o700)
            self.run("copy_to_canonical_Applications" if self.r4 else "copy_to_task_owned_Applications",
                     ["/usr/bin/ditto", enclosed, self.app], timeout=60)
            require(digest(self.app / "Contents/MacOS/NearpaneHost") == digest(enclosed / "Contents/MacOS/NearpaneHost"),
                    "Installed executable changed")
        finally:
            self.run("detach_read_only_image", ["/usr/bin/hdiutil", "detach", mount], timeout=30)
        self.signature(self.app, HOST)
        architectures = self.run("installed_architectures", ["/usr/bin/lipo", "-archs", self.app / "Contents/MacOS/NearpaneHost"])
        require("arm64" in architectures.stdout.decode().split(), "Installed executable lacks an Apple silicon slice")
        display = self.run("installed_signature_identity", ["/usr/bin/codesign", "-dv", "--verbose=4", self.app])
        signature = (display.stdout + display.stderr).decode(errors="replace")
        hashes = re.findall(r"^CDHash=([a-f0-9]{40,64})$", signature, re.M)
        require(len(hashes) == 1, "Installed executable has no unique signing hash")
        self.cdhash = hashes[0]
        self.run("installed_app_staple", ["xcrun", "stapler", "validate", self.app])
        self.run("installed_app_Gatekeeper", ["/usr/sbin/spctl", "--assess", "--type", "execute", "-vvv", self.app])
        value = self.run("read_installed_quarantine", ["/usr/bin/xattr", "-p", "com.apple.quarantine", self.app], required=False)
        self.receipt["quarantine"]["installedAppValue"] = value.stdout.decode(errors="replace").strip() if value.returncode == 0 else None
        self.catalog = json.loads((self.app / "Contents/Resources/OfficialModules.json").read_bytes())
        if self.r4:
            self.verify_r4_install()
        else:
            require(self.catalog["hostBuild"] == int(self.build) and
                    {item["id"] for item in self.catalog["modules"]} == {LYRICS, RIFTLET}, "Unexpected signed module catalog")
        self.receipt["installedApp"] = str(self.app)
        self.receipt["executableSHA256"] = digest(self.app / "Contents/MacOS/NearpaneHost")
        self.receipt["installedCDHash"] = self.cdhash
        self.receipt["checks"]["DeveloperIDStapleGatekeeperAndInstalledSource"] = "PASS"
        self.save()

    def verify_r4_install(self):
        frozen = self.package["app"]
        info = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())
        validate_app_identity(info, self.args.expected_source, self.version, self.build)
        r4_catalog(self.catalog, self.package)
        helpers = self.app / "Contents/Helpers"
        resources = self.app / "Contents/Resources"
        music = next(r for r in self.catalog["modules"] if r["id"] == LYRICS)
        require(self.release.inventory_digest(self.app) == frozen["bundleTreeSHA256"]
                and digest(self.app / "Contents/MacOS/NearpaneHost") == frozen["executableSHA256"]
                and self.cdhash == frozen["hostCDHash"]
                and type(info.get("NearpaneStageEngineABI")) is int and info["NearpaneStageEngineABI"] == 1
                and info.get("NearpaneStageEngineSourceRevision") == self.args.expected_source
                and info.get("NearpaneStageEngineSourceState") == "clean"
                and info.get("NearpaneSpacesEngineSHA256") == frozen["spacesWorkerSHA256"]
                and not os.path.lexists(helpers / "NearpaneSpacesEngine")
                and info.get("SUFeedURL") == R4_FEED and info.get("SUPublicEDKey") == self.channel["ed25519PublicKey"]
                and [p.name for p in (resources / "BundledModules").iterdir()] == [music["archiveName"]]
                and digest(resources / "BundledModules" / music["archiveName"]) == music["sha256"],
                "Installed tree/Host, ABI, deferred worker pin, update identity or preinstalled payload differs")
        helpers_signed = {}
        for name, identifier in self.release.R4_HOST_HELPERS:
            path = helpers / name
            require(path.is_file() and not path.is_symlink() and digest(path) == info[name + "SHA256"], "R4 nested helper differs")
            self.signature(path, identifier)
            helpers_signed[name] = digest(path)
        self.receipt["installedR4"] = {"treeSHA256": frozen["bundleTreeSHA256"], "ABI": info["NearpaneStageEngineABI"],
            "spacesModuleWorkerSHA256": info["NearpaneSpacesEngineSHA256"], "workerBundledInHost": False,
            "catalogModuleIDs": sorted(r["id"] for r in self.catalog["modules"]), "bundledIDs": [LYRICS],
            "nestedHostHelpers": helpers_signed, "feed": R4_FEED, "canonicalPath": str(self.app)}
        self.receipt["checks"]["sameOriginalSignedR4Package"] = "PASS"

    def read_json(self, path):
        require(path.resolve() == path, "Profile metadata follows an unexpected alias/link")
        info = path.lstat()
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_size <= 1024 * 1024,
                "Unexpected profile metadata file")
        return json.loads(path.read_bytes())

    def profile(self):
        root = self.support / "Nearpane Alpha Profiles"
        require(root.resolve() == root, "Profile path unexpectedly contains an alias/link")
        index = self.read_json(root / "profile-index.json")
        active = index["active"]
        require(index["format"] == 1 and str(uuid.UUID(active)) == active, "Invalid active profile generation")
        generation = root / "generations" / active
        require((generation / "profile.version").read_bytes() == b"Nearpane P5.3\n", "Unexpected profile marker")
        config = self.read_json(generation / "Nearpane/host-configuration.json")
        modules = sorted(config["modules"], key=lambda value: value["id"])
        validate_fresh_module_choices(modules, r4=self.r4)
        installed = generation / "Nearpane/Modules/Installed"
        require({path.name for path in installed.iterdir()} == {LYRICS}, "Unexpected first-run installed modules")
        receipt = self.read_json(installed / LYRICS / "install-receipt.json")
        lyric = next(item for item in self.catalog["modules"] if item["id"] == LYRICS)
        require(receipt["id"] == LYRICS and receipt["archiveSHA256"] == lyric["sha256"] and
                receipt["version"] == lyric["version"], "Installed music receipt differs from the signed catalog")
        continuity = {}
        if self.r4:
            require(not os.path.lexists(root / "transaction.json") and generation.resolve(strict=True) == generation
                    and [p.name for p in (root / "generations").iterdir()] == [active], "Unexpected active profile generation")
            continuity = {"rootIdentity": [root.stat().st_dev, root.stat().st_ino],
                          "generationIdentity": [generation.stat().st_dev, generation.stat().st_ino],
                          "configurationSHA256": digest(generation / "Nearpane/host-configuration.json"),
                          "indexSHA256": digest(root / "profile-index.json")}
        return {**continuity, "root": str(root), "active": active, "moduleChoices": modules,
                "musicInstallReceiptSHA256": digest(installed / LYRICS / "install-receipt.json"),
                "musicArchiveSHA256": receipt["archiveSHA256"], "generationCount": len(list((root / "generations").iterdir()))}

    def writer_held(self):
        path = self.support / "Nearpane Alpha Profiles/writer.lock"
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError as error:
                if error.errno in (errno.EACCES, errno.EAGAIN):
                    return True
                raise
            fcntl.flock(fd, fcntl.LOCK_UN)
            return False
        finally:
            os.close(fd)


    def launch_diagnostics(self, label, started, reason, process=None):
        """Read-only failure evidence; never accepts prompts or changes policy."""
        evidence = {"observedAt": now(), "reason": reason, "openPID": process.pid if process else None,
                    "openExitCodeAtObservation": process.poll() if process else None, "commands": [],
                    "matchingCrashReports": [], "securitySettingsChanged": False}
        environment = dict(os.environ)
        environment.pop("GH_TOKEN", None)
        environment.pop("GITHUB_TOKEN", None)
        try:
            evidence["applicationState"] = self.observe(label + "-failure-state")
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            evidence["applicationStateError"] = str(error)
        predicate = ('process == "NearpaneHost" OR process == "CoreServicesUIAgent" OR '
                     '((process == "syspolicyd" OR process == "amfid" OR process == "lsd") AND '
                     '(eventMessage CONTAINS[c] "Nearpane" OR eventMessage CONTAINS[c] "com.holdsnow.nearpane"))')
        probes = [
            ("processes", ["/bin/ps", "-axo", "pid=,ppid=,lstart=,stat=,comm="], 10),
            ("desktop", ["/usr/sbin/screencapture", "-x", str(self.output / (label + "-desktop.png"))], 10),
            ("launch-system-log", ["/usr/bin/log", "show", "--last", "90s", "--style", "compact",
                                   "--info", "--predicate", predicate], 15),
        ]
        for name, arguments, timeout in probes:
            item = {"name": name, "arguments": arguments}
            try:
                with (self.output / (label + "-" + name + ".stdout")).open("wb") as out, \
                     (self.output / (label + "-" + name + ".stderr")).open("wb") as err:
                    result = subprocess.run(arguments, stdout=out, stderr=err, timeout=timeout, env=environment)
                item["exitCode"] = result.returncode
            except (OSError, subprocess.SubprocessError) as error:
                item["error"] = str(error)
            evidence["commands"].append(item)
        for directory in [Path.home() / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports")]:
            try:
                candidates = list(directory.glob("Nearpane*"))
                for path in candidates:
                    info = path.lstat()
                    if not stat.S_ISREG(info.st_mode) or info.st_mtime < started:
                        continue
                    item = {"path": str(path), "byteCount": info.st_size, "modifiedAt": info.st_mtime}
                    if info.st_size <= 8 * 1024 * 1024:
                        target = self.output / (label + "-crash-" + str(len(evidence["matchingCrashReports"])) + "-" + path.name)
                        shutil.copyfile(path, target)
                        item.update(evidence=target.name, sha256=digest(target))
                    else:
                        item["notCopied"] = "Exceeds bounded diagnostic size"
                    evidence["matchingCrashReports"].append(item)
            except OSError as error:
                evidence.setdefault("crashReportReadErrors", []).append(str(error))
        self.write(label + "-launch-diagnostics.json", evidence)

    def copy_arguments(self, command, target):
        return [self.session, command, target["pid"], target["birthSeconds"], target["birthMicros"],
                target["bundleID"], target["bundlePath"], target["liveCDHash"], self.app,
                self.args.expected_source, self.receipt["executableSHA256"], self.build, self.version] + (["r4-installation-smoke"] if r4_mode(self.args) else [])

    def bind_runtime_copy(self, label, observed):
        # A matching bundle ID is only a discovery hint. The native helper must
        # prove the live generation, original + runtime full seals/source/bytes,
        # and an exact installed or per-user AppTranslocation path before binding.
        products = observed["productProcesses"]
        if not products:
            return False
        require(len(products) == 1 and products[0]["bundleID"] == HOST,
                "Unexpected or ambiguous product process during installation")
        result = self.run(label + "-identity", [self.session, "inspect", products[0]["pid"]], required=False, log=False)
        identity = json.loads(result.stdout)
        self.write(label + "-identity.json", identity)
        if identity.get("ok") is not True:
            raise Blocked("The pending application's exact native identity could not be verified")
        target = identity["target"]
        require(target["liveCDHash"] == self.cdhash, "Pending process signing hash differs from the installed candidate")
        result = self.run(label + "-copy", self.copy_arguments("inspect-installation-copy", target), required=False, log=False)
        proof = json.loads(result.stdout)
        self.write(label + "-copy.json", proof)
        if proof.get("ok") is not True:
            raise Blocked("The runtime installation/translocation copy could not be verified: " + str(proof.get("reason", "unknown")))
        copy = proof["installationCopy"]
        require(copy["installedPath"] == str(self.app.resolve()) and copy["cdHash"] == self.cdhash and
                copy["sourceRevision"] == self.args.expected_source and
                copy["version"] == self.version and copy["build"] == self.build and
                copy["hostSHA256"] == self.receipt["executableSHA256"] and copy["fullResourceSealValidated"] is True,
                "Native copy proof differs from the fixed installation")
        require(Path(target["bundlePath"]).resolve() == Path(copy["runtimePath"]), "Native runtime proof path mismatch")
        require(self.active_identity is None or self.active_identity == target,
                "Application generation changed during installation")
        self.runtime_app = Path(copy["runtimePath"])
        self.active_identity = target
        self.receipt.setdefault("runtimeCopies", []).append({"at": now(), **copy, "pid": target["pid"],
            "birthSeconds": target["birthSeconds"], "birthMicros": target["birthMicros"]})
        self.save()
        return True

    def confirm_standard_open(self, label):
        if self.confirmation_attempted or label != "first-launch":
            raise Blocked("No repeated or restart system-confirmation action is permitted")
        observed = self.observe(label + "-before-standard-confirmation")
        if observed.get("accessibilityGranted") is not True:
            raise Blocked("Existing Accessibility permission is unavailable; no permission was requested")
        if not self.bind_runtime_copy(label + "-pending", observed):
            raise Blocked("No exact pending candidate was observed for standard first-open confirmation")
        screen = self.run(label + "-before-standard-confirmation-screen", ["/usr/sbin/screencapture", "-x",
            self.output / (label + "-before-standard-confirmation.png")], required=False, timeout=10)
        if screen.returncode != 0:
            raise Blocked("The fresh-runner confirmation screenshot was unavailable; no input was issued")
        # Commit the one-attempt state before invoking a helper whose outcome
        # might be interrupted. No exception, timeout or refusal permits retry.
        self.confirmation_attempted = True
        self.receipt["standardFirstOpenConfirmationAttempted"] = True
        self.save()
        result = self.run(label + "-standard-confirmation", self.copy_arguments("confirm-first-open", self.active_identity),
                          timeout=30, required=False, log=False)
        confirmation = json.loads(result.stdout)
        self.write(label + "-standard-confirmation.json", confirmation)
        self.observe(label + "-after-standard-confirmation")
        # This screenshot is only on a fresh disposable runner; never on a user's
        # existing desktop. An AX action result is not an application launch PASS.
        self.run(label + "-after-standard-confirmation-screen", ["/usr/sbin/screencapture", "-x",
                 self.output / (label + "-after-standard-confirmation.png")], required=False, timeout=10)
        if confirmation.get("issued") is not True or confirmation.get("accepted") is not True or confirmation.get("ok") is not True:
            raise Blocked("The one exact Apple standard first-open confirmation was unavailable/refused: " +
                          str(confirmation.get("reason", "AX request not accepted")))
        self.receipt["checks"]["exactStandardAppleFirstOpenConfirmationRequest"] = "ACCEPTED_OBSERVE_LAUNCH_SEPARATELY"
        self.save()

    def normal_open(self, label):
        # Wait on the open utility itself. A GUI descendant retaining an inherited
        # pipe must not make communicate() look like an open-process timeout.
        arguments = ["/usr/bin/open", str(self.app)]
        started = time.time()
        environment = dict(os.environ)
        environment.pop("GH_TOKEN", None)
        environment.pop("GITHUB_TOKEN", None)
        record = {"requestedAt": now(), "arguments": arguments, "timeoutSeconds": 30,
                  "stdout": label + "-open.stdout", "stderr": label + "-open.stderr"}
        self.write(label + "-open-request.json", record)
        with (self.output / record["stdout"]).open("xb") as out, \
             (self.output / record["stderr"]).open("xb") as err:
            process = subprocess.Popen(arguments, stdout=out, stderr=err, env=environment)
            record["pid"] = process.pid
            self.write(label + "-open-request.json", record)
            try:
                code = process.wait(timeout=30)
            except subprocess.TimeoutExpired:
                record.update(status="TIMEOUT", finishedAt=now(), exitCode=process.poll())
                self.write(label + "-open-request.json", record)
                self.write(label + "-open-initial-timeout.json", dict(record))
                self.launch_diagnostics(label, started, "Normal open process exceeded 30 seconds", process)
                if process.poll() is None:
                    self.confirm_standard_open(label)
                # Continue the SAME launcher after the single permitted standard
                # Open action. Never send a second open, kill a process or change
                # quarantine/Gatekeeper/TCC to make a pending launch pass.
                record["initialWaitTimedOut"] = True
                record["standardConfirmationAttempted"] = self.confirmation_attempted
                try:
                    code = process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    record.update(status="TIMEOUT_AFTER_CONFIRMATION", finishedAt=now(), exitCode=process.poll())
                    self.write(label + "-open-request.json", record)
                    self.launch_diagnostics(label + "-after-confirmation", started, "Same normal open remained pending after confirmation", process)
                    raise Blocked("The same normal open remained pending; no repeated input or launch was issued")
        record.update(status="RETURNED", finishedAt=now(), exitCode=code,
                      elapsedSeconds=time.time() - started)
        self.write(label + "-open-request.json", record)
        if code:
            self.launch_diagnostics(label, started, "Normal open returned a nonzero exit code", process)
        require(code == 0, "Normal open failed; see the exact utility stdout/stderr")
        return started

    def launch(self, label, *, require_window):
        self.runtime_app = None
        before = self.observe(label + "-before")
        require(not before["productProcesses"], "A product process is already running before launch")
        launch_started = self.normal_open(label)
        return self.observe_launch(label, require_window=require_window, launch_started=launch_started)

    def observe_launch(self, label, *, require_window, launch_started):
        # Observation only. In particular, a Sparkle-owned relaunch must
        # never be made to pass by issuing another open request here.
        deadline = time.monotonic() + 60
        last_issue = "App process not yet observed"
        while time.monotonic() < deadline:
            observed = self.observe(label + "-observation")
            if self.runtime_app is None and observed["productProcesses"]:
                self.bind_runtime_copy(label + "-runtime", observed)
                observed = self.observe(label + "-bound-observation")
            pids = observed["matchingPIDs"]
            if len(pids) == 1:
                try:
                    identity = json.loads(self.run(label + "-identity", [self.session, "inspect", pids[0]], required=False, log=False).stdout)
                    self.write(label + "-identity.json", identity)
                    require(identity.get("ok") is True, "Live process identity is not yet available")
                    target = identity["target"]
                    require(self.runtime_app is not None and target["bundleID"] == HOST and
                            Path(target["bundlePath"]).resolve() == self.runtime_app and
                            target["liveCDHash"] == self.cdhash, "Live application differs from installed candidate")
                    require(self.active_identity is None or self.active_identity == target,
                            "The application process changed before launch completed")
                    self.active_identity = target
                    profile = self.profile()
                    require(self.writer_held(), "Live app has no exclusive profile writer")
                    native_windows = [window for window in observed["windows"] if window["layer"] == 0 and
                                    window["bounds"]["width"] >= 500 and window["bounds"]["height"] >= 320]
                    if require_window:
                        require(observed["windowServerReadable"] and native_windows, "First launch has no usable owned native window; a system prompt may require a person")
                    require(any(item["pid"] == target["pid"] and item["finishedLaunching"] for item in observed["productProcesses"]), "Launch is not complete")
                    self.write(label + "-profile.json", profile)
                    return profile
                except (ValueError, KeyError, OSError) as error:
                    last_issue = str(error)
            elif len(pids) > 1:
                raise ValueError("More than one matching application instance")
            time.sleep(2)
        self.launch_diagnostics(label, launch_started, last_issue)
        raise Blocked(label + " did not reach an observable normal app window/profile: " + last_issue)

    def observe_clean_exit(self, label, request_exit):
        target = self.active_identity
        require(target is not None, "No verified owned process to observe")
        # Reuse the native exit-status contract in window-engine/host/observe-scope.py.
        # Darwin sys/event.h permits NOTE_EXITSTATUS for a child or a same-user
        # process we could signal. This observes the kernel; it sends no signal.
        exit_flags = 0x80000000 | 0x04000000  # NOTE_EXIT | NOTE_EXITSTATUS
        with closing(select.kqueue()) as queue:
            try:
                queue.control([select.kevent(target["pid"], filter=select.KQ_FILTER_PROC,
                    flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=exit_flags)], 0, 0)
            except OSError as error:
                raise Blocked("Could not arm exact-process kernel exit observation: " + str(error.errno))
            # Arm before the sole requested action, whether it is ordinary
            # Quit or Sparkle's own Install and Relaunch control.
            request_exit(target)
            events = queue.control([], 1, 45)
            if len(events) != 1:
                raise Blocked("No exact-process kernel exit status arrived; no force quit was issued")
            event = events[0]
            self.write(label + "-kernel.json", {"pid": event.ident, "filter": event.filter,
                "flags": event.flags, "fflags": event.fflags, "waitStatus": event.data, "observedAt": now()})
            if (event.ident != target["pid"] or event.filter != select.KQ_FILTER_PROC or
                    event.flags & select.KQ_EV_ERROR or event.fflags & exit_flags != exit_flags or
                    not 0 <= event.data <= 0xffff):
                raise Blocked("Kernel event did not supply the expected process exit status")
            require(event.data == 0, "Application exited abnormally after the requested action")

    def terminate(self, label):
        def request_exit(target):
            # The helper rechecks PID, birth, path and live CDHash after the
            # watcher is armed, immediately before its one normal quit request.
            result = self.run(label, [self.session, "terminate", target["pid"], target["birthSeconds"],
                target["birthMicros"], target["bundleID"], target["bundlePath"], target["liveCDHash"]], required=False, log=False)
            response = json.loads(result.stdout)
            self.write(label + ".json", response)
            if not response.get("issued") or not response.get("accepted"):
                raise Blocked("The sole normal termination request was refused; no retry or force quit")
        self.observe_clean_exit(label, request_exit)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            observed = self.observe(label + "-after")
            if not observed["productProcesses"] and not self.writer_held():
                self.active_identity = None
                return
            time.sleep(0.5)
        raise ValueError("Product/helper or profile writer remains after the successful kernel exit")

    def execute(self):
        self.preflight()
        self.install(self.acquire())
        if not self.console_ready:
            raise Blocked("Package installation verified, but the fresh runner has no unlocked usable WindowServer session")
        first = self.launch("first-launch", require_window=True)
        lyric = next(item for item in self.catalog["modules"] if item["id"] == LYRICS)
        self.signature(Path(first["root"]) / "generations" / first["active"] /
                       "Nearpane/Modules/Installed" / LYRICS / lyric["bundleName"], lyric["bundleIdentifier"])
        self.receipt["checks"]["normalFirstLaunchAndBundledMusicInstallation"] = "PASS"
        self.save()
        self.terminate("first-normal-exit")
        self.receipt["checks"]["firstNormalExitAndWriterRelease"] = "PASS"
        self.save()
        # With no song and no optional module, a successful restart can be
        # menu-bar-only. Never manufacture an empty card or demand a main window.
        second = self.launch("restart", require_window=False)
        require(second == first, "Restart changed profile generation or installed/enabled module state")
        self.receipt["checks"]["restartProfileAndModulePersistence"] = "PASS"
        self.terminate("restart-normal-exit")
        self.receipt["checks"]["restartNormalExitAndWriterRelease"] = "PASS"
        if self.r4:
            probe = json.loads(self.run("installed_R4_ABI", [self.app / "Contents/MacOS/NearpaneHost", "--verify-stage-window-engine"], timeout=15).stdout)
            expected = self.package["app"]["signedHostABIProbe"]
            require(probe == expected and probe.get("abi") == 1 and probe.get("closed") is True
                    and len(probe["engines"]) == 2 and {r["backend"] for r in probe["engines"]
                    if r.get("unqualifiedWriteRefused") is True} == {"corner", "spaces"}, "Original ABI probe was not reproduced")
            self.receipt["installedR4"]["signedHostABIProbe"] = probe
            require(self.profile() == second and not self.writer_held(), "ABI verification changed the original profile")
            self.receipt["checks"]["installedABIAndOriginalProfileAfterExit"] = "PASS"
        self.receipt["status"] = "PASS_CLEAN_INSTALL_START_RESTART"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=("installation-smoke", "r4-installation-smoke"), default="installation-smoke")
    parser.add_argument("--frozen-source", type=Path, help="exact clean source checkout of the R4 signed payload")
    parser.add_argument("--release-id", type=int, required=True)
    parser.add_argument("--asset-id", type=int, required=True)
    parser.add_argument("--spaces-asset-id", type=int, help="Fixed sibling module in a two-asset R4 install draft")
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--expected-source", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    require(sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true" and
            os.environ.get("RUNNER_OS") == "macOS" and os.environ.get("GITHUB_REPOSITORY") == REPOSITORY,
            "This entry is restricted to this repository's fresh macOS Actions runner")
    require(not r4_mode(args) or (args.frozen_source is not None and args.release_id != 462419585),
            "R4 requires its dedicated install draft and original clean source checkout")
    require(args.release_id > 0 and args.asset_id > 0 and re.fullmatch(r"[0-9a-f]{64}", args.sha256) and
            re.fullmatch(r"[0-9a-f]{40}", args.expected_source), "Invalid fixed artifact/source inputs")
    require(not os.environ.get("CFFIXED_USER_HOME") and
            not any(key.startswith("NEARPANE_") for key in os.environ), "Application home/fixture environment override present")
    require(shutil.which("gh") is not None, "Existing GitHub CLI is required")
    require(args.spaces_asset_id is None or r4_mode(args), "Spaces asset is specific to the R4 installation")
    smoke = Smoke(args)
    status = 1
    try:
        smoke.execute()
        status = 0
    except Blocked as error:
        smoke.receipt.update(status="BLOCKED", reason=str(error))
        status = 2
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        smoke.receipt.update(status="FAIL", reason=str(error))
    finally:
        smoke.receipt["finishedAt"] = now()
        smoke.receipt["activeOwnedProcessAtFinish"] = smoke.active_identity
        smoke.receipt["automaticCleanupOfApplicationOrData"] = False
        smoke.save()
        print(json.dumps({"status": smoke.receipt["status"], "decision": "HOLD",
                          "receipt": str(smoke.output / "installation-smoke.json")}, ensure_ascii=False))
    return status


if __name__ == "__main__":
    sys.exit(main())
