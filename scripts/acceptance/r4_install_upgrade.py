#!/usr/bin/env python3
"""Observe the notarized R4 installation in a controlled account's normal location."""
import argparse
from contextlib import closing, contextmanager, nullcontext
import errno
import fcntl
import hashlib
import importlib
import json
import os
from pathlib import Path
import re
import select
import shutil
import sqlite3
import stat
import subprocess
import sys
import threading
import tempfile
import time
import traceback
import uuid
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
SCRIPTS = HERE.parent
ROOT = SCRIPTS.parent
APP = Path("/Applications/Nearpane.app")
HOST = "com.holdsnow.nearpane.alpha"
TEAM = "ZB9D4T66QB"
FEED = "https://nearpane.com/updates/nearpane/appcast.xml"
BETA_FEED = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-beta-updates/appcast.xml"
MUSIC = "com.holdsnow.nearpane.lyrictile"
TRAY = "com.holdsnow.nearpane.riftlet"
SPACES = "com.holdsnow.nearpane.desktop"
PUBLIC_105_GO = "1c7adc6df68d8c43930ef944163c022d1bcb3d9c"
PUBLIC_105_IDENTITY = (
    "0.0.1", 105, "530027fb992a1f756993a199c39c6441d1095805",
    "ddddfc3311127ca6273405c9b708b31744b26ba845b46221084fdca122110c40",
    "8018ff174642713a0049398d5541efe1e75c41e7",
)
PUBLIC_101 = "abd5668f918bfed8739ddf7bfd3831e53c36a609"
HEX = r"[a-f0-9]{64}"
INSTALLER_SOURCES = {"dmg": "finalStapledDMG", "zip": "finalSignedZIP"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encoded(value):
    return json.dumps(value, separators=(",", ":"), sort_keys=True).encode()


def document(path):
    return json.loads(path.read_bytes())


def regular(path):
    require(path == path.resolve(strict=True) and stat.S_ISREG(path.lstat().st_mode)
            and path.stat().st_nlink == 1, "Missing, redirected or multiply linked file")
    return path


def directory(path):
    require(path == path.resolve(strict=True) and path.is_dir() and path.stat().st_uid == os.getuid(),
            "Expected an original directory of the current account")
    return path


def inode(path):
    node = path.stat()
    return [node.st_dev, node.st_ino]


def artifact_hash(path):
    with regular(path).open("rb") as source:
        value = hashlib.sha256()
        for part in iter(lambda: source.read(1024 * 1024), b""):
            value.update(part)
        return value.hexdigest()


def dump(path, data):
    with path.open("x") as out:
        os.fchmod(out.fileno(), 0o600)
        json.dump(data, out, sort_keys=True, indent=2)
        out.write("\n")


def cmd(*args, timeout=90):
    result = subprocess.run(list(map(str, args)), capture_output=True, timeout=timeout)
    require(result.returncode == 0, f"{Path(args[0]).name} failed ({result.returncode})")
    return result.stdout


@contextmanager
def profile_lock(root):
    path = regular(root / "writer.lock")
    with path.open("rb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(inode(path) == [os.fstat(lock.fileno()).st_dev, os.fstat(lock.fileno()).st_ino], "Writer changed")
        yield


def database_content(path):
    # Move the DB and its committed WAL into private scratch. SQLite never opens
    # the user's database or writes its shared-memory file.
    with tempfile.TemporaryDirectory(prefix="nearpane-install-db-") as scratch:
        copy = Path(scratch) / "data.sqlite"
        shutil.copyfile(regular(path), copy)
        for suffix in ("-journal", "-wal"):
            companion = path.with_name(path.name + suffix)
            if os.path.lexists(companion):
                shutil.copyfile(regular(companion), copy.with_name(copy.name + suffix))
        with closing(sqlite3.connect(copy)) as db:
            require(db.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
                    and not db.execute("PRAGMA foreign_key_check").fetchall(), "Original database integrity failed")
            result = hashlib.sha256()
            result.update(encoded(db.execute("PRAGMA user_version").fetchone()))
            for line in db.iterdump():
                result.update(encoded(line))
            return result.hexdigest()


def data_file_kind(name):
    # Emit only reviewed product paths or categories; filenames of user items remain private.
    if name in {"profile.version", "Nearpane/Lyrics/index-v1.json", "Riftlet/queue.sqlite", "Riftlet/instance.lock",
                "Nearpane/stage-visibility-v1.json", "Nearpane/sidebar-notebook.json", "Nearpane/clock-time-zone.v1.json"}:
        return name
    for prefix in ("Nearpane/Lyrics/Bindings/", "Nearpane/Lyrics/Automatic/", "Riftlet/media/"):
        if name.startswith(prefix):
            return prefix + "*"
    return "other " + (Path(name).suffix if Path(name).suffix in {".sqlite", ".json", ".lock"} else "file")


def user_data(generation, salt, readings=None):
    files = []
    personal_files = []
    def scan(folder):
        for entry in sorted(directory(folder).iterdir()):
            name = entry.relative_to(generation).as_posix()
            if name in {"Nearpane/Modules", "Nearpane/host-configuration.json"}:
                continue
            require(not entry.is_symlink(), "Profile data has a redirected entry")
            if entry.is_dir():
                scan(entry)
            elif name.endswith((".sqlite-shm", ".sqlite-wal", ".sqlite-journal")):
                regular(entry)
                regular(entry.with_name(entry.name.rsplit("-", 1)[0]))
            else:
                content = database_content(entry) if name.endswith(".sqlite") else artifact_hash(entry)
                entry_digest = digest(encoded([salt, name, content]))
                files.append(entry_digest)
                if readings is not None:
                    key = digest(encoded([salt, name]))
                    row = {"kind": data_file_kind(name), "digest": entry_digest}
                    if name.endswith(".json") and entry.stat().st_size <= 4 * 1024 * 1024:
                        try:
                            row["jsonValueDigest"] = digest(encoded([salt, name, document(entry)]))
                        except (ValueError, UnicodeDecodeError):
                            pass
                    readings[key] = row
                if entry.stat().st_size and (name.startswith("Riftlet/media/") or name.startswith("Nearpane/Lyrics/Bindings/")):
                    personal_files.append(entry_digest)
    scan(generation)
    return {"count": len(files), "digest": digest(encoded(sorted(files))), "personalFiles": len(personal_files)}


def catalog_for(app):
    return {r["id"]: r for r in document(app / "Contents/Resources/OfficialModules.json")["modules"]}


def module_state(root, catalog, release):
    tombstones = []
    installed = {}
    if os.path.lexists(root):
        directory(root)
        for marker in root.glob("*.removed"):
            mid = marker.name.removesuffix(".removed")
            require(mid in catalog and regular(marker).read_bytes() == b"removed\n", "Invalid module removal marker")
            tombstones.append(mid)
    containers = root / "Installed"
    if os.path.lexists(containers):
        for container in directory(containers).iterdir():
            mid = directory(container).name
            require(mid in catalog and mid not in tombstones, "Unknown or resurrected installed module")
            item = catalog[mid]
            rec = document(regular(container / "install-receipt.json"))
            require((rec["format"], rec["id"], rec["version"], rec["archiveSHA256"])
                    == (1, mid, item["version"], item["sha256"]), "Installed module receipt differs from signed catalog")
            bundle = directory(container / item["bundleName"])
            release.bundle_signature(bundle, item["bundleIdentifier"], distribution=True)
            require(release.info(bundle)["CFBundleShortVersionString"] == item["version"], "Installed module version differs")
            signed = {"archive": item["sha256"], "bundleTree": release.inventory_digest(bundle)}
            if mid == SPACES:
                worker = regular(bundle / "Contents/Helpers/NearpaneSpacesEngine")
                release.bundle_signature(worker, release.WORKER_ID, distribution=True)
                signed["worker"] = artifact_hash(worker)
                require(signed["worker"] == release.info(bundle)["NearpaneSpacesEngineSHA256"] and
                        release.info(bundle)["NearpaneStageEngineABI"] == 1, "Installed worker ABI or hash differs")
            installed[mid] = signed
    return {"installed": installed, "removed": sorted(tombstones)}


def active_root(root):
    directory(root)
    require(not os.path.lexists(root / "transaction.json"), "An original profile transaction is pending")
    index = document(regular(root / "profile-index.json"))
    active = index["active"]
    require(index["format"] == 1 and str(uuid.UUID(active)) == active and isinstance(index["imports"], dict),
            "Invalid original profile index")
    generation = directory(root / "generations" / active)
    require(regular(generation / "profile.version").read_bytes() == b"Nearpane P5.3\n", "Unknown profile marker")
    return index, generation


def profile(root, catalog, release, prefs, salt):
    with profile_lock(root):
        index, generation = active_root(root)
        config = document(regular(generation / "Nearpane/host-configuration.json"))
        modules = config.pop("modules")
        require(isinstance(modules, list) and len({row["id"] for row in modules}) == len(modules)
                and all(type(row["enabled"]) is bool and type(row["pinned"]) is bool for row in modules)
                and set(catalog) <= {row["id"] for row in modules}, "Incomplete or duplicate original module preference")
        readings = {}
        data = user_data(generation, salt, readings)
        return {"root": inode(root), "generation": inode(generation), "active": index["active"],
                "index": digest(encoded(index)), "generations": sorted(p.name for p in directory(root / "generations").iterdir()),
                "config": digest(encoded(config)), "modules": modules, "moduleState": module_state(generation / "Nearpane/Modules", catalog, release),
                "data": data, "dataFiles": readings, "preferences": prefs}


EMPTY_BOUNDARY_JOURNALS = (b'{"format":1,"windows":[]}', b'{"windows":[],"format":1}')
BOUNDARY_JOURNAL = "Nearpane/PublicBoundary/recovery.json"


def empty_journal_reordering(before, after, salt):
    # The stopped Host persists this format-1 journal with JSONEncoder.
    # Admit only the two exact serializations of zero outstanding windows.
    if not salt:
        return False
    a, b = before["data"], after["data"]
    if a["count"] != b["count"] or a["personalFiles"] != b["personalFiles"]:
        return False

    def entry(name, content):
        return digest(encoded([salt, name, digest(content)]))

    variants = {entry(BOUNDARY_JOURNAL, raw) for raw in EMPTY_BOUNDARY_JOURNALS}
    key = digest(encoded([salt, BOUNDARY_JOURNAL]))
    left, right = before.get("dataFiles"), after.get("dataFiles")
    if left is None and right is None:
        # Older four-file public fixture receipts retained their complete aggregate.
        # Reconstruct every committed byte of both possible inventories.
        fixed = [entry("profile.version", b"Nearpane P5.3\n"), entry("Riftlet/instance.lock", b""),
                 entry("Nearpane/PublicBoundary/owner.lock", b"")]
        totals = {digest(encoded(sorted([*fixed, journal]))) for journal in variants}
        return a["count"] == 4 and a["personalFiles"] == 0 and {a["digest"], b["digest"]} == totals
    if not isinstance(left, dict) or not isinstance(right, dict) or left.keys() != right.keys() or key not in left:
        return False
    for inventory, data in ((left,a),(right,b)):
        values = sorted(row["digest"] for row in inventory.values())
        if len(values) != data["count"] or digest(encoded(values)) != data["digest"]:
            return False
    return ({left[key]["digest"], right[key]["digest"]} == variants and
            all(left[k]["digest"] == right[k]["digest"] for k in left if k != key))


def continuity(before, after, salt=None):
    for key in ("root", "generation", "active", "index", "generations", "config", "preferences"):
        require(before[key] == after[key], "Original profile changed: " + key)
    require(before["data"] == after["data"] or empty_journal_reordering(before, after, salt),
            "Original profile changed: data")
    ids = {row["id"] for row in before["modules"]}
    require(before["modules"] == [row for row in after["modules"] if row["id"] in ids], "Module order or enablement changed")
    extra = [row for row in after["modules"] if row["id"] not in ids]
    require([row["id"] for row in extra] in ([], [SPACES]) and not any(row["enabled"] for row in extra),
            "Unexpected enabled successor module")
    old, new = before["moduleState"], after["moduleState"]
    require(old["removed"] == new["removed"] and set(old["installed"]) == set(new["installed"]),
            "Original install or deletion state changed")


def signed_app(app, release):
    require(app.resolve(strict=True) == app, "Unexpected installation path")
    metadata = release.info(app)
    require(metadata["CFBundleIdentifier"] == HOST and metadata["NearpaneSourceState"] == "clean"
            and re.fullmatch(r"[a-f0-9]{40}", metadata["NearpaneSourceRevision"])
            and metadata["NearpaneReleasePreset"] == metadata["CFBundleShortVersionString"]
            and metadata["CFBundleExecutable"] == "NearpaneHost", "Wrong product, preset or source identity")
    release.signing.gate.update_runtime.validate_configuration(metadata)
    release.bundle_signature(app, HOST, distribution=True)
    cmd("xcrun", "stapler", "validate", app)
    cmd("/usr/sbin/spctl", "--assess", "--type", "execute", app)
    return {"source": metadata["NearpaneSourceRevision"], "version": metadata["CFBundleShortVersionString"],
            "build": int(metadata["CFBundleVersion"]), "host": release.sha(app / "Contents/MacOS/NearpaneHost"),
            "cdhash": release.arm64_cdhash(app), "tree": release.inventory_digest(app),
            "catalogSHA256": release.sha(app / "Contents/Resources/OfficialModules.json"),
            "feed": metadata["SUFeedURL"], "publicKey": metadata["SUPublicEDKey"], "team": TEAM, "id": HOST}


@contextmanager
def mounted(dmg):
    with tempfile.TemporaryDirectory(prefix="nearpane-install-volume-") as folder:
        cmd("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", folder, dmg)
        try:
            yield Path(folder).resolve() / "Nearpane.app"
        finally:
            cmd("/usr/bin/hdiutil", "detach", folder)


def public_module_seals(output, release):
    seals = {}
    for mid, item in catalog_for(output / "Nearpane.app").items():
        archive = regular(output / item["archiveName"])
        require(artifact_hash(archive) == item["sha256"] and archive.stat().st_size == item["byteCount"],
                "Wrong official module archive")
        release.verify_module_archive_paths(archive, item["bundleName"])
        with tempfile.TemporaryDirectory() as folder:
            cmd("/usr/bin/ditto", "-x", "-k", archive, folder)
            bundle = Path(folder) / item["bundleName"]
            release.bundle_signature(bundle, item["bundleIdentifier"], distribution=True)
            seal = {"archive": item["sha256"], "bundleTree": release.inventory_digest(bundle)}
            if mid == SPACES:
                worker = bundle / "Contents/Helpers/NearpaneSpacesEngine"
                release.bundle_signature(worker, release.WORKER_ID, distribution=True)
                seal["worker"] = release.sha(worker)
            seals[mid] = seal
    return seals


def compare_installed_modules(state, subject):
    for mid, installed in state["installed"].items():
        require(subject["modules"].get(mid) == installed, "Installed module tree does not match the original distribution archive")


def candidate(output, release, *, installer="dmg"):
    require(installer in INSTALLER_SOURCES, "Unknown installation source")
    release.qualification_subject(output)
    app = output / "Nearpane.app"
    package = document(output / "package-verification.json")
    require(release.verify_app(app, distribution=True) == package["app"], "R4 package receipt differs")
    identity = signed_app(app, release)
    name = f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.dmg"
    dmg = regular(output / name)
    credit = package["artifacts"][name]
    require(artifact_hash(dmg) == credit["sha256"] and dmg.stat().st_size == credit["byteCount"], "Wrong final DMG")
    archive = {}
    if installer == "dmg":
        cmd("xcrun", "stapler", "validate", dmg)
        cmd("/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature", dmg)
        release.inspect_installer(dmg, app)
    else:
        zipped = regular(output / f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip")
        seal = package["artifacts"][zipped.name]
        require(artifact_hash(zipped) == seal["sha256"] and zipped.stat().st_size == seal["byteCount"], "Wrong final ZIP")
        importlib.import_module("prepare-update-appcast").verify_host_archive(zipped, app)
        archive["zipSHA256"] = seal["sha256"]
    modules = public_module_seals(output, release)
    require(modules[SPACES]["worker"] == package["app"]["spacesWorkerSHA256"], "Signed worker differs from Host pin")
    return dict(identity=identity, dmgSHA256=credit["sha256"], workerSHA256=package["app"]["spacesWorkerSHA256"], modules=modules, **archive)


def predecessor(dmg, output, release):
    inventory = document(output / "Nearpane.app/Contents/Resources/Release/R4ReleaseInventory.json")
    current = [r for r in inventory["sources"] if r["source"] == "publicWebsite"]
    require(len(current) == 1, "Missing sealed public predecessor release")
    expected = {}
    for rev in {PUBLIC_101, PUBLIC_105_GO, current[0]["revision"]}:
        raw = cmd("git", "-C", ROOT, "show", rev + ":website/release.json")
        if rev == current[0]["revision"]:
            require(digest(raw) == current[0]["sha256"], "Wrong sealed GO manifest")
        go = json.loads(raw)
        require(go["product"] == "Nearpane" and go["status"] == "GO"
                and release.release_versions.supported_predecessor(go["version"], go["build"])
                and go["build"] < release.BUILD, "Wrong predecessor GO")
        expected[go["download"]["sha256"]] = go
    go = expected.get(artifact_hash(dmg))
    require(go and dmg.stat().st_size == go["download"]["bytes"], "DMG differs from a published predecessor")
    cmd("xcrun", "stapler", "validate", dmg)
    cmd("/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature", dmg)
    with mounted(dmg) as original:
        prior = signed_app(original, release)
    require((prior["version"], prior["build"], prior["source"]) == (go["version"], go["build"], go["sourceCommit"])
            and signed_app(APP, release) == prior, "Standard installation differs from originally published package")
    if go["build"] != 101:
        _, pin = release.read_predecessor(APP)
        require(pin == release.info(output / "Nearpane.app")["NearpaneR4Predecessor"], "Unsealed module migration source")
    return prior


def predecessor_zip(archive, output, release, system):
    """Use the sealed, already published feed, even after the successor is public."""
    prior = signed_app(APP, release)
    _, pin = release.read_predecessor(APP)
    require(prior["build"] < release.BUILD and pin == release.info(output / "Nearpane.app")["NearpaneR4Predecessor"],
            "Unsealed module migration source")
    inventory = document(output / "Nearpane.app/Contents/Resources/Release/R4ReleaseInventory.json")
    originals = {}
    for kind, path in (("publicWebsite", "website/release.json"), ("publicFeed", "website/updates/nearpane/appcast.xml")):
        rows = [r for r in inventory["sources"] if r["source"] == kind
                and (r["version"], r["build"]) == (prior["version"], prior["build"])]
        require(len(rows) == 1 and rows[0]["path"] == path, "Missing sealed public predecessor source")
        raw = cmd("git", "-C", ROOT, "show", rows[0]["revision"] + ":" + path)
        require(digest(raw) == rows[0]["sha256"], "Changed sealed public predecessor source")
        originals[kind] = raw
    manifest = json.loads(originals["publicWebsite"])
    download = manifest["download"]
    release.release_versions.checked_website_download(manifest, (prior["version"], prior["build"]), prior["source"],
                                                      dict(sha256=download["sha256"], byteCount=download["bytes"]))
    appcast = importlib.import_module("prepare-update-appcast")
    name = f"Nearpane-{prior['version']}-{prior['build']}-arm64.zip"
    url = f"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v{prior['version']}/{name}"
    with tempfile.TemporaryDirectory() as temp:
        feed = Path(temp) / "appcast.xml"
        feed.write_bytes(originals["publicFeed"])
        items = [item for item in appcast.parse_feed(feed).findall("item")
                 if (item.findtext(appcast.NS + "shortVersionString"), item.findtext(appcast.NS + "version"))
                 == (prior["version"], str(prior["build"]))]
        require(len(items) == 1 and len(items[0].findall("enclosure")) == 1, "Missing original public ZIP enclosure")
        enclosure = items[0].find("enclosure")
        signature = enclosure.get(appcast.NS + "edSignature", "")
        require(archive.name == name and enclosure.get("url") == url
                and enclosure.get("length") == str(archive.stat().st_size)
                and re.fullmatch(r"[A-Za-z0-9+/]{86}==", signature), "Wrong original public ZIP")
        feed_signature, body = signed_feed_parts(originals["publicFeed"])
        signed = Path(temp) / "signed-content"
        signed.write_bytes(body)
        cmd(system, "--verify-ed25519", prior["publicKey"], feed_signature, signed)
        cmd(system, "--verify-ed25519", prior["publicKey"], signature, archive)
    appcast.verify_host_archive(archive, APP)
    return prior, dict(url=url, sha256=artifact_hash(archive), byteCount=archive.stat().st_size,
                       feedSHA256=digest(originals["publicFeed"]))


def run_json(*args):
    return json.loads(cmd(*args))


class Session:
    def __init__(self, tools):
        self.tools = tools
        for target, source in (("system", "r4-install-readback.swift"), ("session", "public-000-session.swift"),
                               ("observer", "public-000-install-observe.swift"), ("ui", "public-000-ui.swift")):
            cmd("xcrun", "swiftc", "-parse-as-library", HERE / source, "-o", tools / target, timeout=120)
        self.root = Path(self.state()["support"]) / "Nearpane Alpha Profiles"
        require(self.root == Path.home() / "Library/Application Support/Nearpane Alpha Profiles",
                "Unexpected current-user profile directory")

    def state(self):
        return run_json(self.tools / "system")

    def live(self, signed):
        hosts = self.state()["hosts"]
        require(len(hosts) == 1 and hosts[0]["path"] == str(APP) and hosts[0]["finished"], "Single finished standard Host required")
        target = run_json(self.tools / "session", "inspect", hosts[0]["pid"])["target"]
        require(target["bundlePath"] == str(APP) and target["executablePath"] == str(APP / "Contents/MacOS/NearpaneHost")
                and target["bundleID"] == HOST and target["uid"] == os.getuid() and target["liveSignatureValid"] is True
                and target["liveCDHash"] == signed["cdhash"], "Runtime differs from original installed signature")
        path = regular(self.root / "writer.lock")
        with path.open("rb") as fd:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError as e:
                if e.errno not in (errno.EAGAIN, errno.EACCES):
                    raise
            else:
                raise ValueError("Live process lacks the original profile writer")
        # Darwin lsof does not report BSD flock in its lock-mode field.
        # Attribute the contention only when this PID is the file's sole holder.
        holders = cmd("/usr/sbin/lsof", "-nP", "-t", path).decode().splitlines()
        require(set(holders) == {str(target["pid"])} and
                run_json(self.tools / "session", "inspect", target["pid"])["target"] == target,
                "Profile contention cannot be attributed to the original Host")
        return target

    def start(self, signed):
        require(not self.state()["hosts"], "Another Host is already running")
        cmd("/usr/bin/open", APP, timeout=45)
        return until(lambda: self.live(signed), 50)

    def quit(self, signed, target):
        require(self.live(signed) == target, "Original process changed before quit")
        flags = 0x80000000 | 0x04000000  # NOTE_EXIT | NOTE_EXITSTATUS
        with closing(select.kqueue()) as queue:
            queue.control([select.kevent(target["pid"], filter=select.KQ_FILTER_PROC,
                          flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=flags)], 0, 0)
            ack = run_json(self.tools / "session", "terminate", *(target[k] for k in
                ("pid", "birthSeconds", "birthMicros", "bundleID", "bundlePath", "liveCDHash")))
            require(ack.get("issued") is True and ack.get("accepted") is True, "Original Host refused normal quit")
            events = queue.control([], 1, 45)
            require(len(events) == 1 and events[0].ident == target["pid"] and events[0].filter == select.KQ_FILTER_PROC
                    and not events[0].flags & select.KQ_EV_ERROR and events[0].fflags & flags == flags
                    and events[0].data == 0, "No normal kernel exit for the original Host")
        return {"pid": target["pid"], "birthSeconds": target["birthSeconds"], "birthMicros": target["birthMicros"],
                "normalRequestAccepted": True, "kernelWaitStatus": events[0].data}

    def snapshot(self, catalog, release, salt):
        before = self.state()
        require(not before["hosts"], "Quit the original Host normally before taking the stopped snapshot")
        result = profile(self.root, catalog, release, before["preferences"], salt)
        require(self.state() == before, "Product state changed during readback")
        return result

    def ui(self, target, window, operation, *args):
        command = [self.tools / "ui", target["pid"], HOST, APP, operation, window, *args]
        result = subprocess.run(list(map(str, command)), capture_output=True, timeout=90)
        if result.returncode == 2 and result.stdout:
            refusal = json.loads(result.stdout)
            reason = refusal.get("reason", "")
            if refusal.get("issued") is False and re.fullmatch("[A-Za-z]{1,80}", reason):
                raise ValueError("Original UI refused: " + reason)
        require(result.returncode == 0, f"ui failed ({result.returncode})")
        entry = json.loads(result.stdout)
        require(entry["ok"] is True and entry["pid"] == target["pid"] and entry["bundlePath"] == str(APP)
                and entry["processBirth"] == target["birthSeconds"] * 1_000_000 + target["birthMicros"]
                and entry["windowID"] == window, "Wrong original management window or process")
        return entry


def until(read, seconds):
    deadline = time.monotonic() + seconds
    while True:
        try:
            result = read()
            if result:
                return result
        except (FileNotFoundError, ValueError):
            if time.monotonic() >= deadline:
                raise
        require(time.monotonic() < deadline, "Timed out waiting for an original observation")
        time.sleep(0.15)


def host_child(release, private_binding=None):
    # Engineering lower-build controls are a separate Sparkle exercise. They can
    # never satisfy an original public baseline or change the target's signed feed.
    require(isinstance(private_binding, dict), "The original private predecessor plan is required")
    metadata = release.info(APP)
    channel = release.signing.gate.update_runtime.load_channel_config()
    require(metadata["CFBundleIdentifier"] == HOST and metadata["CFBundleExecutable"] == "NearpaneHost"
            and metadata["SUPublicEDKey"] == channel["ed25519PublicKey"] and
            all(metadata.get(k) is True for k in ("SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction"))
            and type(metadata.get("SUSignedFeedFailureExpirationInterval")) is int and metadata["SUSignedFeedFailureExpirationInterval"] == 0
            and 0 < int(metadata["CFBundleVersion"]) < release.BUILD, "Invalid lower-build Sparkle source")
    url = urlsplit(metadata["SUFeedURL"])
    require(url.scheme == "https" and url.hostname and not (url.username or url.password or url.fragment)
            and (not url.query or (private_binding and url.hostname == "release-assets.githubusercontent.com"
                                   and digest(metadata["SUFeedURL"].encode()) == private_binding["feedURLSHA256"]))
            and metadata["SUFeedURL"] != FEED, "Expected a separate anonymous signed engineering HTTPS feed")
    release.bundle_signature(APP, HOST, distribution=True)
    cmd("xcrun", "stapler", "validate", APP)
    cmd("/usr/sbin/spctl", "--assess", "--type", "execute", APP)
    result = {"cdhash": release.arm64_cdhash(APP), "host": release.sha(APP / "Contents/MacOS/NearpaneHost"),
            "version": metadata["CFBundleShortVersionString"], "source": metadata["NearpaneSourceRevision"],
            "catalogSHA256": release.sha(APP / "Contents/Resources/OfficialModules.json"),
            "build": int(metadata["CFBundleVersion"]), "tree": release.inventory_digest(APP), "feed": "signedEngineeringHTTPS", "feedDigest": digest(metadata["SUFeedURL"].encode()),
            "publicKey": metadata["SUPublicEDKey"], "team": TEAM, "id": HOST}
    if private_binding is not None:
        prior = private_binding["predecessor"]
        require(metadata.get("NearpaneEngineeringFixture") is True
                and metadata.get("NearpaneSourceState") == "engineering-private-update"
                and metadata.get("NearpaneEngineeringParentSourceRevision") == prior["source"]
                and all(result[key] == prior[key] for key in ("version", "build", "source", "catalogSHA256", "team", "id", "publicKey"))
                and result["host"] == private_binding["host"] and result["tree"] == private_binding["tree"]
                and result["feedDigest"] == private_binding["feedURLSHA256"], "Wrong enrolled engineering Host")
        result["privateMeasurement"] = private_binding
    return result


def signed_feed_parts(raw):
    matches = list(re.finditer(rb"<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/]{86}==)\nlength: ([1-9][0-9]*)\n-->\n?\Z", raw))
    require(len(matches) == 1 and raw.count(b"<!-- sparkle-signatures:") == 1, "Invalid Sparkle signature trailer")
    m = matches[0]
    require(int(m[2]) == m.start(), "Sparkle signed length differs")
    return m[1].decode(), raw[:m.start()]


def ready_feed(session, target, args, baseline, release):
    import urllib.parse
    import urllib.request
    appcast = importlib.import_module("prepare-update-appcast")
    feed = release.info(APP)["SUFeedURL"]
    require(feed == FEED if baseline["feed"] == FEED else digest(feed.encode()) == baseline["feedDigest"],
            "Ready Host points at a different feed")
    try:
        with urllib.request.urlopen(feed, timeout=30) as response:
            require(response.status == 200 and response.url == feed, "Signed predecessor feed redirected")
            raw = response.read(1_000_001)
    except OSError:
        raise ValueError("Could not read the original signed predecessor feed") from None
    require(len(raw) <= 1_000_000, "Unexpected appcast size")
    zip_path = regular(args.candidate / f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip")
    recorded = document(args.candidate / "package-verification.json")["artifacts"][zip_path.name]
    require(artifact_hash(zip_path) == recorded["sha256"] and zip_path.stat().st_size == recorded["byteCount"], "Wrong update ZIP")
    appcast.verify_host_archive(zip_path, args.candidate / "Nearpane.app")
    with tempfile.TemporaryDirectory() as temp:
        feed_file = Path(temp) / "appcast.xml"
        feed_file.write_bytes(raw)
        url, = [i.get("url", "") for i in appcast.parse_feed(feed_file).findall("item/enclosure")]
        parsed = urllib.parse.urlsplit(url)
        require(parsed.scheme == "https" and parsed.hostname and parsed.username is None and parsed.password is None,
                "Invalid signed enclosure origin")
        if (binding := baseline.get("privateMeasurement")) is not None:
            require(digest(url.encode()) == binding["enclosureURLSHA256"] and digest(raw) == binding["feedSHA256"]
                    and recorded["sha256"] == binding["archiveSHA256"], "Different original private feed or enclosure")
        signature = appcast.validate_feed(feed_file, dict(url=url, byteCount=recorded["byteCount"]))
        # Sparkle signs the exact byte prefix before its trailing signature comment.
        public = baseline["publicKey"]
        feed_signature, feed_body = signed_feed_parts(raw)
        body = Path(temp) / "signed-content"
        body.write_bytes(feed_body)
        cmd(session.tools / "system", "--verify-ed25519", public, feed_signature, body)
        cmd(session.tools / "system", "--verify-ed25519", public, signature, zip_path)
    ui = session.ui(target, args.window, "tree")
    values = ui["nodes"]
    statuses = [r for r in values if r["identifier"] == "np.update.status"]
    ready = f"Nearpane {release.VERSION}（{release.BUILD}） 已准备好，将在正常退出时自动安装。也可选择现在安装并重新打开。"
    require(len(statuses) == 1 and ready in [statuses[0].get(k) for k in ("title", "description", "value")] and
            any(r["identifier"] == "np.update.install-now" and r.get("enabled") is True for r in values),
            "Original Sparkle Host has no matching ready-to-install state")
    require(session.live(baseline) == target, "Ready update no longer belongs to the original Host")
    return {"feedSHA256": digest(raw), "archiveSHA256": recorded["sha256"], "publicKey": public,
            "feedSignatureVerified": True, "archiveSignatureVerified": True, "feedEndpoint": "fixedPublic" if feed == FEED else "signedEngineeringHTTPS",
            "readyVersion": release.VERSION, "readyBuild": release.BUILD, "readyHostCDHash": target["liveCDHash"],
            "readyWindow": args.window, "readyStatusAndInstallControl": True}


def cycle_modules(session, args, release, subject, before):
    identity = subject["identity"]
    require(signed_app(APP, release) == identity, "Wrong installed app for module cycle")
    target = session.live(identity)
    _, gen = active_root(session.root)
    require(inode(gen) == before["generation"], "Changed module cycle generation")
    root = gen / "Nearpane/Modules"
    cat = catalog_for(APP)
    item = cat[SPACES]
    read = lambda: module_state(root, cat, release)
    initial = read()
    require(SPACES not in initial["installed"], "Spaces must start uninstalled")
    # The real store moves the successful HTTP download to an owned temporary
    # nearpane-module-UUID.zip. Hold the FD before the store unlinks the file.
    temp = Path(cmd("/usr/bin/getconf", "DARWIN_USER_TEMP_DIR").decode().strip()).resolve()
    prior = {p.name for p in temp.glob("nearpane-module-*.zip")}
    observed, stop = [], threading.Event()
    def watch():
        while not stop.is_set():
            for path in temp.glob("nearpane-module-*.zip"):
                if path.name in prior or not re.fullmatch(r"nearpane-module-[0-9A-Fa-f-]{36}\.zip", path.name):
                    continue
                try:
                    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as stream:
                        node = os.fstat(stream.fileno())
                        if stat.S_ISREG(node.st_mode) and node.st_uid == os.getuid() and node.st_size == item["byteCount"]:
                            value = hashlib.sha256(stream.read()).hexdigest()
                            if value == item["sha256"]:
                                observed.append(value)
                                return
                except FileNotFoundError:
                    continue
            stop.wait(0.015)
    watch_thread = threading.Thread(target=watch)
    watch_thread.start()
    try:
        install = session.ui(target, args.window, "press", "module-download-" + SPACES)
        def installed():
            state = read()
            return state if SPACES in state["installed"] else None
        loaded = until(installed, 185)
        until(lambda: observed == [item["sha256"]], 2)
    finally:
        stop.set()
        watch_thread.join()
    require(session.live(identity) == target and loaded["installed"][SPACES]["worker"] == subject["workerSHA256"],
            "Wrong loaded Host or worker")
    require(loaded["installed"].keys() == (set(initial["installed"]) | {SPACES}), "Original modules changed during download")
    remove = session.ui(target, args.window, "press", "module-delete-" + SPACES)
    def removed():
        state = read()
        return state if SPACES not in state["installed"] and SPACES in state["removed"] else None
    final = until(removed, 30)
    require(final["installed"] == initial["installed"] and set(final["removed"]) == set(initial["removed"]) | {SPACES}
            and session.live(identity) == target, "Module removal affected another module or Host")
    return {"kind": "spacesModuleCycle", "candidate": subject, "target": target, "generation": inode(gen),
            "initial": initial, "installed": loaded, "deleted": final, "downloadSHA256": observed[0],
            "url": item["url"], "pressDownload": {k: install[k] for k in ("identifier","axError","issued","actionUptime")},
            "pressDelete": {k: remove[k] for k in ("identifier","axError","issued","actionUptime")}}


@contextmanager
def installer_contents(archive, app, installer):
    if installer == "dmg":
        with mounted(archive) as readback:
            yield readback
    else:
        require(installer == "zip", "Unknown installation source")
        importlib.import_module("prepare-update-appcast").verify_host_archive(archive, app)
        with tempfile.TemporaryDirectory(prefix="nearpane-install-zip-") as folder:
            cmd("/usr/bin/ditto", "-x", "-k", archive, folder, timeout=180)
            yield Path(folder).resolve() / "Nearpane.app"


def install_package(session, output, package, base, release):
    from importlib import import_module
    publisher = import_module("publish-candidate")
    clean = base["kind"] == "clean"
    require(base["kind"] in ("clean","upgrade") and not (output / "install-intent.json").exists(),
            "Direct install requires a fresh clean/upgrade run")
    require(APP.parent.resolve(strict=True) == APP.parent and not session.state()["hosts"], "Host or installation path changed")
    identity = base["candidate"]["identity"]
    installer = base.get("installer", "dmg")
    require(installer in INSTALLER_SOURCES, "Unknown installation source")
    archive = regular(package / f"Nearpane-{identity['version']}-{identity['build']}-arm64.{installer}")
    source = INSTALLER_SOURCES[installer]
    artifact = {}
    if installer == "zip":
        artifact["archive"] = dict(name=archive.name, sha256=artifact_hash(archive), byteCount=archive.stat().st_size)
        require(artifact["archive"]["sha256"] == base["candidate"]["zipSHA256"], "Installation ZIP changed")
    directory_fd = os.open(APP.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(directory_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if clean:
            require(not os.path.lexists(APP) and not os.path.lexists(session.root), "Clean destination already contains product data")
        else:
            require(signed_app(APP, release) == base["prior"], "Predecessor changed since observation")
            require(session.snapshot(catalog_for(APP), release, base["run"]) == base["before"], "Original data changed before install")
        original = None if clean else inode(APP)
        stage = Path(tempfile.mkdtemp(prefix=".nearpane-r4-install.", dir=APP.parent))
        staged = stage / "Nearpane.app"
        with installer_contents(archive, package / "Nearpane.app", installer) as readback:
            require(signed_app(readback, release) == identity, "Installer App differs")
            cmd("/usr/bin/ditto", "--rsrc", "--extattr", "--acl", readback, staged, timeout=180)
        require(signed_app(staged, release) == identity, "Destination stage differs from final installer")
        incoming = inode(staged)
        if not clean:
            release.signing.check_continuity(APP, staged)
        with nullcontext() if clean else profile_lock(session.root):
            publisher.require_stopped(APP, staged)
            require(not session.state()["hosts"] and (not os.path.lexists(APP) if clean else inode(APP) == original)
                    and inode(staged) == incoming, "Destination changed just before installation")
            intent = {"source": source, "oldDirectory": original, "newDirectory": incoming,
                      "candidate": base["candidate"], "stage": str(stage), "run": base["run"], **artifact}
            dump(output / "install-intent.json", intent)
            publisher.rename(staged, APP, 4 if clean else 2)  # Darwin RENAME_EXCL or RENAME_SWAP.
            os.fsync(directory_fd)
            require(inode(APP) == incoming and (not os.path.lexists(staged) if clean else inode(staged) == original)
                    and signed_app(APP, release) == identity, "Installation readback failed; the original stage is retained")
        if clean:
            stage.rmdir()  # Only the newly created empty directory.
        else:
            require(signed_app(staged, release) == base["prior"], "Preserved predecessor changed")
        dump(output / f"install-{installer}.json", dict(intent, installedExactTree=True, originalRetained=not clean))
    finally:
        os.close(directory_fd)


def install_dmg(session, output, package, base, release):
    require(base.get("installer", "dmg") == "dmg", "Original session selected a different installation source")
    install_package(session, output, package, base, release)


def compare_target(subject, package):
    identity = subject["identity"]
    app = package["app"]
    require(identity["id"] == HOST and identity["team"] == TEAM and identity["feed"] == BETA_FEED
            and identity["source"] == package["sourceRevision"] and identity["version"] == package["version"]
            and identity["build"] == package["build"] and identity["host"] == app["executableSHA256"]
            and identity["tree"] == app["bundleTreeSHA256"] and identity["cdhash"] == app["hostCDHash"]
            and subject["workerSHA256"] == app["spacesWorkerSHA256"], "Installation observation belongs to another R4 candidate")
    dmg = f"Nearpane-{package['version']}-{package['build']}-arm64.dmg"
    require(subject["dmgSHA256"] == package["artifacts"][dmg]["sha256"], "Wrong installation image")
    if "zipSHA256" in subject:
        archive = f"Nearpane-{package['version']}-{package['build']}-arm64.zip"
        require(subject["zipSHA256"] == package["artifacts"][archive]["sha256"], "Wrong installation ZIP")


def verify_installation_source(delivery, subject, package, installer):
    require(installer in INSTALLER_SOURCES and delivery["source"] == INSTALLER_SOURCES[installer],
            "Different installation source")
    if installer == "zip":
        name = f"Nearpane-{package['version']}-{package['build']}-arm64.zip"
        seal = package["artifacts"][name]
        require(subject.get("zipSHA256") == seal["sha256"]
                and delivery.get("archive") == dict(name=name, sha256=seal["sha256"], byteCount=seal["byteCount"]),
                "Missing exact signed ZIP installation source")


def verify_run(run, package, *, sparkle):
    require(run["kind"] in (("sparkle-public", "sparkle-engineering") if sparkle else ("upgrade",))
            and run["canonicalInstallation"] == str(APP) and run["status"] == "PASS"
            and run["before"]["generation"] == run["after"]["generation"], "Missing real original data upgrade")
    compare_target(run["candidate"], package)
    for snapshot in (run["after"], run["restart"]):
        compare_installed_modules(snapshot["moduleState"], run["candidate"])
    expected = run["candidate"]["identity"]
    for phase in run["cycles"]:
        live = phase["live"]
        exit_ = phase["exit"]
        require(live["bundleID"] == HOST and live["bundlePath"] == str(APP) and live["executablePath"] == str(APP / "Contents/MacOS/NearpaneHost")
                and live["liveSignatureValid"] is True and live["liveCDHash"] == expected["cdhash"]
                and exit_["normalRequestAccepted"] is True and type(exit_["kernelWaitStatus"]) is int and exit_["kernelWaitStatus"] == 0
                and all(live[k] == exit_[k] for k in ("pid","birthSeconds","birthMicros")), "Missing bound launch/quit")
    require(len(run["cycles"]) == 2 and run["cycles"][0]["live"] != run["cycles"][1]["live"], "Missing normal reopened Host")
    continuity(run["before"], run["after"], run["run"])
    continuity(run["after"], run["restart"], run["run"])
    prior = run["prior"]
    require(prior["build"] < expected["build"] and prior["publicKey"] == expected["publicKey"]
            and prior["host"] != expected["host"] and prior["team"] == TEAM and prior["id"] == HOST, "Invalid predecessor")
    if not sparkle:
        delivery = run["installation"]
        installer = run.get("installer", "dmg")
        verify_installation_source(delivery, run["candidate"], package, installer)
        require(delivery["candidate"] == run["candidate"]
                and delivery["run"] == run["run"] and delivery["oldDirectory"] != delivery["newDirectory"]
                and delivery["installedExactTree"] is True and delivery["originalRetained"] is True,
                "Missing original same-volume installation and predecessor retention")
        require(prior["feed"] == FEED, "Original public feed changed")
        if (prior["version"], prior["build"]) != ("0.0.0", 101):
            verify_published_predecessor(prior, package)
        return
    sf = run["sparkle"]
    old, end = sf["oldLive"], sf["oldQuit"]
    require(old["liveSignatureValid"] is True and old["liveCDHash"] == prior["cdhash"] == sf["readyHostCDHash"]
            and old["bundlePath"] == str(APP) and old["bundleID"] == HOST and
            all(old[k] == end[k] for k in ("pid", "birthSeconds", "birthMicros"))
            and end["normalRequestAccepted"] is True and type(end["kernelWaitStatus"]) is int and end["kernelWaitStatus"] == 0
            and sf["feedSignatureVerified"] is True and sf["archiveSignatureVerified"] is True and sf["readyStatusAndInstallControl"] is True
            and sf["publicKey"] == expected["publicKey"] and (sf["readyVersion"], sf["readyBuild"]) == (expected["version"],expected["build"])
            and re.fullmatch(HEX, sf["feedSHA256"]) and sf["archiveSHA256"] == package["artifacts"][
                f"Nearpane-{expected['version']}-{expected['build']}-arm64.zip"]["sha256"]
            and sf["feedEndpoint"] == ("fixedPublic" if run["kind"] == "sparkle-public" else "signedEngineeringHTTPS"),
            "Missing actual signed Sparkle preparation, original process exit or matching update archive")
    binding = prior.get("privateMeasurement")
    require(run["kind"] != "sparkle-engineering" or isinstance(binding, dict), "Missing original private predecessor plan")
    if binding is not None:
        verify_published_predecessor(binding["predecessor"], package)
        require(run["kind"] == "sparkle-engineering" and binding["source"] == expected["source"]
                and all(prior[key] == binding["predecessor"][key] for key in
                        ("version", "build", "source", "catalogSHA256", "team", "id", "publicKey"))
                and binding["host"] == prior["host"] and binding["tree"] == prior["tree"]
                and binding["feedURLSHA256"] == prior["feedDigest"] and binding["feedSHA256"] == sf["feedSHA256"]
                and binding["archiveSHA256"] == sf["archiveSHA256"], "Unrelated private Sparkle measurement")



def verify_public_105(prior):
    """Verify an explicitly requested historical 105 observation."""
    require(tuple(prior[key] for key in ("version", "build", "source", "host", "cdhash")) == PUBLIC_105_IDENTITY,
            "Missing the actual published 105 predecessor upgrade")


def verify_published_predecessor(prior, package):
    # The candidate seals the actual current donor. Comparing that seal avoids
    # keeping a stale 105-only upgrade gate after the public track advances.
    pin = package.get("app", {}).get("predecessor", {})
    require(isinstance(pin, dict) and set(pin) == {"version", "build", "sourceRevision", "catalogSHA256"}
            and type(pin["build"]) is int and 101 < pin["build"] < package["build"]
            and (prior.get("version"), prior.get("build"), prior.get("source"), prior.get("catalogSHA256")) ==
                (pin["version"], pin["build"], pin["sourceRevision"], pin["catalogSHA256"]),
            "Missing the original signed current predecessor upgrade")


def verify_module_upgrade(name, data, root, paths, package, verify_installed_worker):
    require(name == "r4_module_install_delete_and_101_upgrade", "Wrong R4 gate")
    def evidence(ref):
        require(ref in paths and Path(ref).is_relative_to(".") and ".." not in Path(ref).parts, "Unhashed evidence path")
        return document(regular(root.resolve(strict=True) / ref))
    def raw(fact):
        return evidence(data["observations"][fact]["raw"])
    baseline = raw("signed101Baseline")
    verify_run(baseline, package, sparkle=False)
    require((baseline["prior"]["version"], baseline["prior"]["build"], baseline["prior"]["source"],
             baseline["prior"]["host"], baseline["prior"]["cdhash"]) == ("0.0.0",101,"51e81b81f07c683ff26b2f68cb7abdf07932e38e",
             "7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b","129c071964a6c3f9e5f78d0f841c47c497b71b05"),
            "Missing the released 101 baseline")
    # The original profile schema and the current sealed donor are separate
    # migration paths; an obsolete intermediate release cannot stand in for it.
    extra = evidence(data.get("publishedPredecessorUpgrade", ""))
    verify_run(extra, package, sparkle=False)
    verify_published_predecessor(extra["prior"], package)
    require(extra["run"] != baseline["run"], "Expected independent original and current profile upgrades")
    for fact in ("sameProfile","moduleOrderAndEnablement","deletedStaysDeleted"):
        require(raw(fact) == baseline, "Original 101 upgrade observations refer to different runs")
    old = baseline["before"]
    require(type(old["data"]["personalFiles"]) is int and old["data"]["personalFiles"] > 0, "Missing pre-existing controlled user content")
    require(old["moduleState"]["removed"] and old["moduleState"]["installed"], "Real prior install and deletion are both required")
    mod = raw("realDownloadAndDelete")
    compare_target(mod["candidate"], package)
    require(mod["kind"] == "spacesModuleCycle" and mod["generation"] == old["generation"]
            and mod["target"]["liveCDHash"] == package["app"]["hostCDHash"] and mod["target"]["bundlePath"] == str(APP)
            and mod["target"]["liveSignatureValid"] is True and mod["target"]["bundleID"] == HOST, "Wrong module Host/profile")
    compare_installed_modules(mod["installed"], mod["candidate"])
    installed = mod["installed"]["installed"]
    start = mod["initial"]
    end = mod["deleted"]
    require(start == baseline["restart"]["moduleState"] and SPACES not in start["installed"]
            and {k:v for k,v in installed.items() if k != SPACES} == start["installed"]
            and end["installed"] == start["installed"] and set(end["removed"]) == set(start["removed"]) | {SPACES}
            and mod["pressDownload"]["identifier"] == "module-download-" + SPACES and mod["pressDelete"]["identifier"] == "module-delete-" + SPACES
            and all(mod[k]["issued"] is True and type(mod[k]["axError"]) is int and mod[k]["axError"] == 0 for k in ("pressDownload","pressDelete"))
            and 0 < mod["pressDownload"]["actionUptime"] < mod["pressDelete"]["actionUptime"]
            and installed[SPACES]["worker"] == package["app"]["spacesWorkerSHA256"]
            and installed[SPACES]["archive"] == mod["downloadSHA256"], "Missing normal Spaces download, verification or deletion")
    archive = f"Nearpane-{package['version']}-{package['build']}-spaces.zip"
    require(mod["downloadSHA256"] == package["artifacts"][archive]["sha256"] and mod["url"] ==
            f"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-{package['version']}-{package['build']}/{archive}",
            "Real module download differs from released catalog")
    continuity(dict(baseline["restart"], moduleState=end), mod["after"], baseline["run"])
    quit_ = mod["normalExit"]
    require(quit_["normalRequestAccepted"] is True and quit_["kernelWaitStatus"] == 0 and
            all(quit_[k] == mod["target"][k] for k in ("pid", "birthSeconds", "birthMicros")), "Module Host did not exit normally")
    verify_installed_worker(raw("appAndWorkerHashes"), package)
    verify_run(raw("signedSparkleUpgrade"), package, sparkle=True)


def candidate_release_module(source, output):
    # The observer can advance independently of the actual signed product.
    # Import its original packager only after validating both Git identities.
    source = source.resolve(strict=True)
    rev = document(output / "package-verification.json")["sourceRevision"]
    require(re.fullmatch("[0-9a-f]{40}", rev), "Missing frozen product revision")
    require(cmd("git", "-C", ROOT, "rev-parse", "--verify", rev + "^{commit}").decode().strip() == rev
            and cmd("git", "-C", source, "rev-parse", "--show-toplevel").decode().strip() == str(source)
            and cmd("git", "-C", source, "rev-parse", "HEAD").decode().strip() == rev
            and not cmd("git", "-C", source, "status", "--porcelain", "--untracked-files=all").strip(),
            "Select the exact clean original candidate checkout")
    sys.path.insert(0, str(source / "scripts"))
    release = importlib.import_module("public-release")
    require(release.ROOT == source, "Loaded a packager from another checkout")
    return release


def failure_observation(phase, error):
    # Only our explicit observation guards can supply public reason text. For
    # library errors retain the original verifier call sites without user data,
    # subprocess output, private URLs or exception messages.
    frames = list(traceback.walk_tb(error.__traceback__))
    sites = [{"function": frame.f_code.co_name, "line": line} for frame, line in frames
             if frame.f_code.co_filename == __file__]
    raised_here = bool(frames) and frames[-1][0].f_code.co_filename == __file__
    detail = str(error) if raised_here and type(error) is ValueError else "System operation did not complete"
    return {"phase": phase, "status": "HOLD", "error": type(error).__name__, "reason": detail,
            "observerSites": sites}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("begin", "install-dmg", "install-zip", "installed", "sparkle-ready", "modules"))
    parser.add_argument("--kind", choices=("clean", "upgrade", "sparkle-public", "sparkle-engineering"))
    parser.add_argument("--candidate", required=True, type=Path, help="Final R4 packaging output")
    parser.add_argument("--evidence", required=True, type=Path, help="Fresh private directory for begin; the same path for later steps")
    parser.add_argument("--installer", choices=("dmg", "zip"), help="Candidate input at begin; defaults to DMG, or ZIP with --prior-zip")
    prior = parser.add_mutually_exclusive_group()
    prior.add_argument("--prior-dmg", type=Path, help="Original public DMG for upgrade or sparkle-public")
    prior.add_argument("--prior-zip", type=Path, help="Original public ZIP for the sealed current predecessor")
    parser.add_argument("--candidate-source", type=Path, default=ROOT, help="Clean original R4 product checkout")
    parser.add_argument("--engineering-plan", type=Path, help="Original private R4 Sparkle measurement plan at begin")
    parser.add_argument("--engineering-host-sha256", help="Reviewed lower-build engineering executable, only for the separate Sparkle lane")
    parser.add_argument("--window", type=int, help="Real visible module management or ready update window")
    parser.add_argument("--hosted-management", action="store_true", help="Observe the existing ordinary Host on the hosted 105 upgrade")
    args = parser.parse_args()
    if args.hosted_management:
        from r4_hosted_ordinary import observe, require_hosted
        require_hosted()
        require(args.phase == "installed", "Only the original installed cycle can be observed")
    require(os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "Set NEARPANE_PUBLIC_PRESET=spaces-r4")
    args.candidate = args.candidate.resolve(strict=True)
    release = candidate_release_module(args.candidate_source, args.candidate)
    output = args.evidence.absolute()
    require(output.resolve() == output and not output.is_relative_to(ROOT) and not output.is_relative_to(args.candidate),
            "Use a separate canonical evidence directory")
    if args.phase == "begin":
        require(args.kind is not None, "Select the actual install or upgrade baseline")
        output.mkdir(mode=0o700)
    else:
        require(args.kind is None and args.prior_dmg is None and args.prior_zip is None and args.installer is None
                and args.engineering_host_sha256 is None and args.engineering_plan is None, "Continue the original recorded session")
    require(directory(output).stat().st_mode & 0o077 == 0, "Evidence must be owner-only")
    stamp = str(time.time_ns())
    with (output / ".observer.lock").open("a") as lock, tempfile.TemporaryDirectory(prefix="nearpane-r4-install-tools-") as temp:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            base = None if args.phase == "begin" else document(regular(output / "before.json"))
            installer = (args.installer or ("zip" if args.prior_zip else "dmg")) if base is None else base.get("installer", "dmg")
            require(installer != "zip" or args.prior_dmg is None, "ZIP installation requires the original public ZIP baseline")
            subject = candidate(args.candidate, release, installer=installer)
            session = Session(Path(temp))
            if args.phase == "begin":
                base = {"schema":1, "kind":args.kind, "candidate": subject, "canonicalInstallation": str(APP),
                        "run": str(uuid.uuid4()), "uid": os.getuid(), "prior": None, "before": None, "installer": installer}
                require(not session.state()["hosts"], "Begin with the predecessor normally exited")
                if args.kind == "clean":
                    require(not os.path.lexists(APP) and not os.path.lexists(session.root) and
                            run_json(session.tools / "observer", "preflight")["cleanProductState"] is True,
                            "Clean installation requires an empty normal account and installation")
                else:
                    if args.kind == "sparkle-engineering":
                        require(args.engineering_plan is not None, "The original private predecessor plan is required")
                        from r4_private_update import measurement_binding
                        binding = measurement_binding(args.engineering_plan.absolute(),args.candidate,release)
                        base["prior"] = host_child(release,binding)
                        require(base["prior"]["host"] == args.engineering_host_sha256 and base["prior"]["feed"] != FEED,
                                "Expected explicitly reviewed independent engineering feed Host")
                    else:
                        require(args.prior_dmg is not None or args.prior_zip is not None, "The original public DMG or ZIP is required")
                        if args.prior_zip is not None:
                            base["prior"], base["priorZIP"] = predecessor_zip(regular(args.prior_zip.absolute()), args.candidate,
                                                                            release, session.tools / "system")
                        else:
                            base["prior"] = predecessor(regular(args.prior_dmg.absolute()), args.candidate, release)
                        release.signing.check_continuity(APP, args.candidate / "Nearpane.app")
                    base["before"] = session.snapshot(catalog_for(APP), release, base["run"])
                dump(output / "before.json", base)
            else:
                require(base["candidate"] == subject and base["uid"] == os.getuid(), "Candidate or account changed between phases")
                kind = base["kind"]
                if args.phase in ("install-dmg", "install-zip"):
                    require(args.phase == "install-" + installer, "Original session selected a different installation source")
                    install_package(session, output, args.candidate, base, release)
                elif args.phase == "sparkle-ready":
                    require(kind.startswith("sparkle-") and args.window and not (output / "sparkle-ready.json").exists(),
                            "Recorded Sparkle session and its real ready window required")
                    prior = base["prior"]
                    actual = host_child(release,prior.get("privateMeasurement")) if kind == "sparkle-engineering" else signed_app(APP, release)
                    require(prior == actual, "Original Sparkle predecessor changed")
                    live = session.live(prior)
                    ready = ready_feed(session, live, args, prior, release)
                    dump(output / "ready-before-quit.json", ready)
                    ready.update(oldLive=live, oldQuit=session.quit(prior, live))
                    # Seal the result only when the updater itself replaces the standard bundle after normal quit.
                    def replaced():
                        return APP.is_dir() and release.sha(APP / "Contents/MacOS/NearpaneHost") == subject["identity"]["host"]
                    until(replaced, 90)
                    require(signed_app(APP, release) == subject["identity"], "Sparkle replacement differs from measured package")
                    dump(output / "sparkle-ready.json", ready)
                elif args.phase == "installed":
                    require(not (output / "installed.json").exists(), "Installation already observed")
                    sparkle = document(regular(output / "sparkle-ready.json")) if kind.startswith("sparkle-") else None
                    install = None if sparkle else document(regular(output / f"install-{installer}.json"))
                    if install is not None:
                        require(install["run"] == base["run"] and install["candidate"] == subject and
                                install["installedExactTree"] is True and inode(APP) == install["newDirectory"],
                                "Wrong installed copy or source session")
                        verify_installation_source(install, subject, document(args.candidate / "package-verification.json"), installer)
                    expected = subject["identity"]
                    require(signed_app(APP, release) == expected, "Canonical installation differs from the exact R4 candidate")
                    cat = catalog_for(APP)
                    if base["before"] is not None:
                        require(inode(session.root) == base["before"]["root"] and inode(active_root(session.root)[1]) == base["before"]["generation"],
                                "Original data root or active generation was replaced before relaunch")
                    elif not session.state()["hosts"]:
                        require(not os.path.lexists(session.root), "Clean run found a profile before its first launch")
                    if args.hosted_management:
                        require(kind=="upgrade" and base["prior"]["build"]==105, "Observe the original public 105 upgrade")
                    cycles, profiles = [], []
                    for index in range(2):
                        if index == 0 and session.state()["hosts"] and kind.startswith("sparkle-"):
                            target = session.live(expected)
                        else:
                            target = session.start(expected)
                        try:
                            if index == 0 and kind == "clean":
                                def initialized():
                                    _, gen = active_root(session.root)
                                    return MUSIC in module_state(gen / "Nearpane/Modules", cat, release)["installed"]
                                until(initialized, 45)
                            if index == 0 and base["before"]:
                                wanted = base["before"]["moduleState"]
                                def migrated():
                                    _, gen = active_root(session.root)
                                    state = module_state(gen / "Nearpane/Modules", cat, release)
                                    return state["installed"].keys() == wanted["installed"].keys() and state["removed"] == wanted["removed"]
                                until(migrated, 45)
                            if index == 1 and args.hosted_management:
                                try:
                                    observe(session, target, args, base, output/"ordinary")
                                except Exception as error:
                                    dump(output/"ordinary-failure.json", dict(phase="supplement",reason=str(error)))
                        finally:
                            stopped = session.quit(expected, target)
                            cycles.append({"live":target, "exit":stopped})
                            dump(output / f"cycle-{index+1}-{stamp}.json", cycles[-1])
                        profiles.append(session.snapshot(cat, release, base["run"]))
                        dump(output / f"stopped-profile-{index+1}-{stamp}.json", profiles[-1])
                    for observed in profiles:
                        compare_installed_modules(observed["moduleState"], subject)
                    continuity(profiles[0], profiles[1], base["run"])
                    if base["before"]:
                        continuity(base["before"], profiles[0], base["run"])
                    else:
                        first = profiles[0]
                        require(set(first["moduleState"]["installed"]) == {MUSIC} and first["moduleState"]["removed"] == []
                                and {r["id"] for r in first["modules"] if r["enabled"]} == {MUSIC}, "Unexpected R4 clean install")
                    completed = dict(base, status="PASS", cycles=cycles, after=profiles[0], restart=profiles[1], sparkle=sparkle, installation=install)
                    if base["before"]:
                        verify_run(completed, document(args.candidate / "package-verification.json"), sparkle=sparkle is not None)
                    dump(output / "installed.json", completed)
                else:
                    installed = document(regular(output / "installed.json"))
                    require(kind == "upgrade" and args.window and not (output / "module-cycle.json").exists(), "Complete the original upgrade before its module cycle")
                    cycle = cycle_modules(session, args, release, subject, installed["restart"])
                    cycle["normalExit"] = session.quit(subject["identity"], cycle["target"])
                    cycle["after"] = session.snapshot(catalog_for(APP), release, base["run"])
                    original = installed["restart"]
                    desired = dict(original, moduleState=cycle["deleted"])
                    continuity(desired, cycle["after"], base["run"])
                    dump(output / "module-cycle.json", cycle)
        except Exception as error:
            dump(output / f"failure-{stamp}.json", failure_observation(args.phase, error))
            raise


if __name__ == "__main__":
    main()
