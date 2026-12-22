"""Capture normal sidebar control actions, or replay exact indexed originals at release time."""
import argparse
import hashlib
import hmac
import json
import os
from pathlib import Path
import plistlib
import re
import sqlite3
import subprocess
import tempfile
import uuid

HERE = Path(__file__).resolve().parent
OLD = HERE / "acceptance/independent-stage"
IDS = {"com.holdsnow.nearpane.lyrictile", "com.holdsnow.nearpane.riftlet", "com.holdsnow.nearpane.desktop"}
HOST = "com.holdsnow.nearpane.alpha"
WORKSPACE = "com.holdsnow.nearpane.independent-stage-candidate"
CANON = "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"
FILES = "com.holdsnow.nearpane.files"


def require(ok, reason):
    if not ok:
        raise ValueError("sidebar controls: " + reason)


def norm(value):
    return str(uuid.UUID(value))


def json_data(path):
    return json.loads(path.read_bytes())


def sha(path):
    with path.open("rb") as stream:
        h = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
        return h.hexdigest()


def indexed(root, paths, ref):
    name = Path(ref)
    require(ref in paths and not name.is_absolute() and ".." not in name.parts, "unindexed raw attachment")
    path = root.resolve(strict=True) / name
    require(path == path.resolve(strict=True) and path.is_file(), "redirected raw attachment")
    return path


def canonical(path):
    require(path == path.resolve(strict=True) and path.stat().st_uid == os.getuid(), "foreign profile or redirected path")
    return path


def note_state(profile, salt):
    path = canonical(profile / "sidebar-notebook.json")
    require(path.stat().st_size <= 32 * 1024 * 1024, "unexpected notebook")
    data = json_data(path)
    rows = data["records"]
    ids = [norm(r["id"]) for r in rows]
    require(data["schemaVersion"] == 2 and len(ids) == len(set(ids)), "invalid notebook records")
    active = data.get("activeRecordID")
    current = next((r for r in rows if r["id"] == active and r["kind"] == "note"), None)
    require(active is None or current is not None, "invalid active notebook record")
    encoded = json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()
    return {"active": norm(active) if active else None, "nonempty": bool(current and current["body"].strip()),
            "records": ids, "recordsMAC": hmac.new(salt, encoded, hashlib.sha256).hexdigest()}


def tray_state(profile):
    # The independent file board retains the original Riftlet/files directory.
    # The sibling screenshot database proves no screenshot seed was substituted.
    root = canonical(profile.parent / "Riftlet")
    files = []
    for folder in sorted(canonical(root / "files").iterdir()):
        require(canonical(folder).is_dir() and str(uuid.UUID(folder.name)) == folder.name.lower(), "invalid file import ID")
        entries = list(folder.iterdir())
        require(len(entries) == 1 and canonical(entries[0]).is_file() and entries[0].stat().st_nlink == 1, "invalid file import")
        files.append({"id": norm(folder.name), "bytes": entries[0].stat().st_size})
    db = root / "queue.sqlite"
    if os.path.lexists(db):
        canonical(db)
        for suffix in ("-wal","-shm","-journal"):
            companion = db.with_name(db.name + suffix)
            if os.path.lexists(companion):
                canonical(companion)
        uri = db.as_uri() + "?mode=ro"
        conn = sqlite3.connect(uri, uri=True, timeout=1)
        try:
            count, = conn.execute("select count(*) from assets").fetchone()
        finally:
            conn.close()
        status = "readOnlySQLite"
    else:
        require(not any(os.path.lexists(root/("queue.sqlite" + s)) for s in ("-wal","-shm","-journal")), "orphaned screenshot queue")
        status, count = "absentWithNoSidecars", 0
    require(count == 0 and len(files) > 2, "expected real imported files and no screenshots")
    return {"files": files, "screenshotCount": count, "database": status}


def file_board_state(profile):
    return dict(tray_state(profile), moduleID=FILES)


def file_control_ids(raw):
    """Keep original combined-tray receipts confined to their old schema."""
    action = raw.get("action",{})
    if raw.get("schema") == 2:
        require(action.get("schema") == 2 and action.get("moduleID") == FILES
                and action.get("fileControlPrefix") == "file-board-item-" and "tray" not in raw
                and raw.get("fileBoard",{}).get("moduleID") == FILES, "independent file board scope missing")
        state, prefix = raw["fileBoard"], "file-board-item-"
    else:
        require(raw.get("schema") == action.get("schema") == 1 and "fileBoard" not in raw,
                "unknown or mixed file evidence schema")
        state, prefix = raw["tray"], "tray-saved-file-"
    ids = {prefix + norm(row["id"]) for row in state["files"]}
    require(len(ids) == len(state["files"]), "duplicate file controls")
    return ids


def check_capture(case, raw):
    action = raw["action"]
    require(raw["case"] == action["case"] == case and norm(raw["nonce"]) == norm(action["nonce"]) and
            raw["workerNonce"] != "" and 0 < action["start"] < action["end"] and action["window"] > 0,
            "wrong normal action/session")
    if case == "workspace-note":
        before, after = raw["before"], raw["after"]
        require(before["nonempty"] is True and before["active"] in before["records"] and after["active"] is None
                and before["records"] == after["records"] and before["recordsMAC"] == after["recordsMAC"]
                and re.fullmatch(r"[a-f0-9]{64}", after["recordsMAC"]) and action["action"] == "结束当前记录"
                and action["editor"] == "quick-notes-editor" and action["returnedControl"] == "quick-notes-start"
                and action["start"] <= action["showMenu"] <= action["press"] < action["end"] and action["axError"] == 0,
                "explicit End did not preserve the same note and return the original board")
    elif case == "workspace-copy":
        require(action["captureState"] == "paused" and norm(action["line"]) and action["copyControl"] == "voice-copy"
                and action["clipboardAfter"] > action["clipboardBefore"] >= 0 and action["axError"] == 0
                and action["newStringEqualsOriginalSingleAXLine"] is True and action["start"] <= action["press"] < action["end"],
                "missing real copy from the original paused line")
    elif case == "release-preset":
        require(action["managementControl"] == "module-management" and set(action["managedModuleIDs"]) == IDS
                and set(raw["catalogIDs"]) == IDS, "wrong public module roster")
    elif case == "release-files":
        control_ids = file_control_ids(raw)
        tray = raw["fileBoard"] if raw["schema"] == 2 else raw["tray"]
        require(tray == raw["after"] and len(tray["files"]) > 2 and tray["screenshotCount"] == 0
                and tray["database"] in ("readOnlySQLite","absentWithNoSidecars") and
                action["screenshotCells"] == action["voiceControls"] == action["noteControls"] == 0, "wrong actual release content")
        prefix = "file-board-item-" if raw["schema"] == 2 else "tray-saved-file-"
        ids = {key.removeprefix(prefix) for key in control_ids}
        require(len(ids) == len(tray["files"]) and action["fileCells"] and
                all(norm(r["id"]) in ids and min(r["frame"][2:]) > 0 for r in action["fileCells"]) and
                any(r["fullyVisible"] is True for r in action["fileCells"]), "original file cells missing")


def readable_sample(sample, action):
    require(sample["event"] == "sidebarControlRead" and norm(sample["nonce"]) == norm(action["nonce"])
            and all(sample[k] == action[k] for k in ("hostPID","hostBirth","hostCDHash","hostExecutable"))
            and sample["start"] <= sample["end"] <= action["start"], "different paused voice observation")
    controls = [r for r in sample["controls"] if r["panel"] == action["window"]]
    text = [r for r in controls if r["identifier"].lower() == "voice-transcript-" + norm(action["line"])]
    toggle = [r for r in controls if r["identifier"] == "voice-capture-toggle"]
    require(len(text) == len(toggle) == 1 and toggle[0]["captureState"] == "paused" and
            text[0].get("positiveVisibleTextRange") is True and type(text[0].get("readableFontPoints")) in (int,float)
            and 0 < text[0]["readableFontPoints"] < 512, "original visible transcript glyph or actual font unavailable")


def workspace_pressure(packet, root, paths, package):
    # This existing full Debug Host uses the signed inventory reader with real
    # document-window fixtures. It does not launch the hidden-Space worker.
    names = ("runner","native","copy","toggle")
    originals = [indexed(root,paths,packet[k]) for k in names]
    runner_path, native_path, copy_path, toggle_path = originals
    require(native_path == runner_path.parent/"native/sidebar-pressure.json" and
            copy_path == native_path.with_name("ax-voice-copy.json") and toggle_path == native_path.with_name("ax-voice-capture-toggle.json"),
            "mixed engineering runner directories")
    runner, native, copy, toggle = map(json_data, originals)
    sig, doc = runner["candidateSigning"], runner["documentsChild"]
    require(runner["status"] == native["status"] == sig["status"] == "PASS" and
            norm(runner["session"]) == norm(packet["nonce"]) and runner["sourceCommit"] == runner["captureCheckout"] == package["sourceRevision"]
            and all(re.fullmatch(r"[a-f0-9]{64}", runner[k]) for k in ("donorHostSHA256","fixtureExecutableSHA256"))
            and sig["helperBytesPreserved"] and sig["strictDeepVerificationPassed"] and sig["strictDeepVerificationExit"] == 0
            and sig["helpersBeforeSHA256"] == sig["helpersAfterSHA256"]
            and len({sig[k] for k in ("readerExpectedBeforeSHA256","readerActualBeforeSHA256",
                                      "readerExpectedAfterSHA256","readerActualAfterSHA256")}) == 1
            and doc["reaped"] and doc["pid"] > 1 and runner["sceneCount"] == len(native["scenes"]) == 4
            and runner["fullDesktopCaptured"] is False and native["systemHID"] is False, "wrong engineering pressure Host or source")
    require(all(s["nativeWindows"]["pid"] == doc["pid"] for s in native["scenes"]) and
            len({s["nativeWindows"]["birth"] for s in native["scenes"]}) == 1, "wrong original document process")
    for row, key in ((copy, "voice-copy"), (toggle, "voice-capture-toggle")):
        require(row["identifier"] == key and len(row["matchingNodes"]) == 1 and row["actionDispatched"] is True
                and row["windowVisible"] and row["targetWindowScoped"] and not row["truncated"]
                and row["windowNumber"] == copy["windowNumber"] > 0, "wrong original controls")
    return native


def verify_controls(case, packet, root, paths, package, verify_installed_worker):
    if packet.get("kind") == "ordinaryManagement.v1":
        require(case == "release-preset", "ordinary management cannot stand in for a worker or a file panel")
        from r4_management_evidence import verify_management
        return verify_management(packet,root,paths,package)
    if case == "workspace-pressure":
        return workspace_pressure(packet, root, paths, package)
    from r4_lifecycle_gate import archived_path, verify_worker_archive
    raw = json_data(indexed(root, paths, packet["control"]))
    worker = packet["worker"]
    require(raw.get("status") == "PASS", "control observation incomplete")
    action, host = raw["action"], raw["host"]
    require(norm(raw["nonce"]) == norm(packet["nonce"]) and norm(raw["workerNonce"]) == norm(worker["nonce"])
            and host["source"] == package["sourceRevision"] and
            (action["hostPID"],action["hostBirth"],action["hostExecutable"]) == (worker["hostPID"],worker["hostBirth"],worker["hostExecutable"])
            and (action["workerPID"],action["workerBirth"]) == (worker["pid"],worker["birth"])
            and action["hostCDHash"] == host["cdhash"], "wrong enrolled original Host, worker or nonce")
    if case.startswith("release-"):
        lifecycle = verify_worker_archive(worker, paths, root, package, verify_installed_worker)
        require(host["bundle"] == HOST and host["exeSHA256"] == package["app"]["executableSHA256"] and
                host["cdhash"] == package["app"]["hostCDHash"] and raw["workerSHA256"] == package["app"]["spacesWorkerSHA256"] and
                host["version"] == package["version"] and host["build"] == package["build"],
                "wrong release identity")
    else:
        require(case in ("workspace-note","workspace-copy") and host["bundle"] == WORKSPACE and
                worker.get("lifecycleSchema",1) == 1 and worker["ownerVisibilityReturned"] is True, "wrong full workspace lane")
        lifecycle = json_data(archived_path(root,paths,Path(worker["path"]).name,worker["sha256"]))
        diagnostic = archived_path(root,paths,"spaces-worker-" + norm(worker["nonce"]) + ".jsonl",worker["diagnosticSHA256"])
        with diagnostic.open("rb") as stream:
            stream.seek(max(0,diagnostic.stat().st_size-65536))
            last = json.loads(stream.read().splitlines()[-1])
        require(lifecycle["schema"] == 1 and norm(lifecycle["nonce"]) == norm(worker["nonce"])
                and lifecycle["host"]["pid"] == action["hostPID"] and lifecycle["host"]["birth"] == action["hostBirth"]
                and lifecycle["host"]["executable"] == action["hostExecutable"]
                and lifecycle["worker"]["pid"] == action["workerPID"] and lifecycle["worker"]["birth"] == action["workerBirth"]
                and last["event"] == "spacesWorker" and last["phase"] in ("closed","released") and last["owned"] == last["status"] == last["transport"] == 0
                and last["engineDestroyed"] is True and last["pendingDrained"] is True and not last["flags"] & 128
                and norm(last["lifecycleNonce"]) == norm(worker["nonce"]) and last["pid"] == action["workerPID"]
                and last["birth"] == action["workerBirth"] and last["parentPID"] == action["hostPID"] and last["parentBirth"] == action["hostBirth"],
                "different engineering lifecycle or missing worker return")
    env = lifecycle["owner"]["environment"]
    require(norm(raw["generation"]) == norm(lifecycle["owner"]["generation"]) and lifecycle["owner"]["backend"] == "spaces"
            and env["engineRevision"] == host["source"] and env["hostCDHash"].lower() == host["cdhash"].lower(),
            "different original generation or source")
    check_capture(case, raw)
    if case == "workspace-copy":
        readable_sample(json_data(indexed(root,paths,packet["readable"])),action)
    return raw


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("case",choices=("workspace-note","workspace-copy","release-preset","release-files"))
    p.add_argument("--enrollment",required=True,type=Path,help="Original physical observer's ENROLLED JSON or samples.jsonl")
    p.add_argument("--lifecycle",required=True,type=Path,help="Current worker's original spaces-lifecycle-UUID.json")
    p.add_argument("--window",required=True,type=int,help="Original visible management window or sidebar panel")
    p.add_argument("--readable-sample",type=Path,help="workspace-copy requires the original preceding sidebar-controls AX glyph/font sample")
    p.add_argument("--output",required=True,type=Path)
    args = p.parse_args()
    require(not os.path.lexists(args.output), "new output required")
    lifecycle_path = canonical(args.lifecycle.absolute())
    profile = canonical(lifecycle_path.parent)
    record = json_data(lifecycle_path)
    owner = record["owner"]
    require(lifecycle_path.name == "spaces-lifecycle-" + norm(owner["generation"]) + ".json" and owner["backend"] == "spaces",
            "unknown original worker generation")
    with canonical(args.enrollment.absolute()).open() as stream:
        enrolled = json.loads(stream.readline())
    host, worker = record["host"], record["worker"]
    nonce = norm(enrolled["nonce"])
    require(enrolled["status"] == "ENROLLED" and enrolled["pid"] == host["pid"] and enrolled["birth"] == host["birth"]
            and enrolled["cdhash"].lower() == owner["environment"]["hostCDHash"].lower(), "foreign observer enrollment")
    exe = Path(host["executable"])
    app = exe.parents[2]
    require(exe == exe.resolve(strict=True) and exe == app/"Contents/MacOS/NearpaneHost", "exact original Host executable required")
    meta = plistlib.loads((app/"Contents/Info.plist").read_bytes())
    sign = ["/usr/bin/codesign","--verify","--deep","--strict"]
    source = owner["environment"]["engineRevision"]
    require(re.fullmatch(r"[a-f0-9]{40}",source) and meta["NearpaneStageEngineSourceRevision"] == source
            and meta["NearpaneStageEngineSourceState"] == "clean", "unfrozen original Host")
    if args.case.startswith("release-"):
        require(str(exe) == CANON and meta["CFBundleIdentifier"] == HOST and record["schema"] == 2 and
                meta["NearpaneReleasePreset"] == meta["CFBundleShortVersionString"], "public release installation required")
        sign += ['-R=anchor apple generic and identifier "' + HOST + '" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists']
        from importlib.util import spec_from_file_location,module_from_spec
        spec = spec_from_file_location("profile_return",OLD/"profile_return.py")
        helper = module_from_spec(spec)
        spec.loader.exec_module(helper)
        pin = helper.installed_worker_binding(record,profile)
        require(pin["measuredWorkerSHA256"] == pin["installedWorkerSHA256"], "changed release worker")
    else:
        require(meta["CFBundleIdentifier"] == WORKSPACE and meta["NearpaneIndependentStageWorkspace"] == 1 and
                not meta.get("NearpaneIndependentStageAcceptance") and record["schema"] == 1 and
                Path(worker["executable"]).resolve(strict=True) == app/"Contents/Helpers/NearpaneSpacesEngine",
                "normal full workspace and its own worker required")
    subprocess.run([*sign,app],check=True,capture_output=True)
    row = {"schema":1,"case":args.case,"nonce":nonce,"generation":norm(owner["generation"]), "workerNonce":norm(record["nonce"]),
           "workerSHA256":sha(Path(worker["executable"])),"host":{"bundle":meta["CFBundleIdentifier"],"source":source,
           "version":meta["CFBundleShortVersionString"],"build":int(meta["CFBundleVersion"]),"cdhash":enrolled["cdhash"],
           "exeSHA256":sha(exe)}}
    def live_owner():
        wal = json_data(canonical(profile/"stage-visibility-v1.json"))
        require(wal["owner"] == owner and not wal.get("pending") and not wal.get("releases"), "unknown or changing original owner")
    if args.case == "workspace-copy":
        require(args.readable_sample is not None, "need the original sidebar-controls read for this same paused line")
        observed_voice = json_data(canonical(args.readable_sample.absolute()))
        require(observed_voice["event"] == "sidebarControlRead" and norm(observed_voice["nonce"]) == nonce, "wrong original sampled voice")
    live_owner()
    salt = os.urandom(32)
    if args.case == "workspace-note":
        row["before"] = note_state(profile,salt)
        require(row["before"]["nonempty"], "prepare one nonempty controlled active note on the original board")
    if args.case == "release-files":
        row["schema"] = 2
        row["fileBoard"] = file_board_state(profile)
    if args.case == "release-preset":
        row["catalogIDs"] = sorted(m["id"] for m in json_data(app/"Contents/Resources/OfficialModules.json")["modules"])
    try:
        with tempfile.TemporaryDirectory() as temp:
            observer = Path(temp)/"controls"
            subprocess.run(["xcrun","swiftc","-parse-as-library",OLD/"r4-sidebar-controls.swift","-o",observer],check=True)
            result = subprocess.run([observer,args.case,str(host["pid"]),str(host["birth"]),str(exe),enrolled["cdhash"],
                str(args.window),nonce,str(worker["pid"]),str(worker["birth"])],capture_output=True,timeout=25)
            require(result.returncode == 0,"native observer failed: " + result.stderr.decode(errors="replace")[:90])
            row["action"] = json.loads(result.stdout)
        live_owner()
        if args.case == "workspace-note":
            row["after"] = note_state(profile,salt)
        if args.case == "release-files":
            row["after"] = file_board_state(profile)
        check_capture(args.case,row)
        if args.case == "workspace-copy":
            readable_sample(observed_voice,row["action"])
        row["status"] = "PASS"
    except (ValueError, OSError, KeyError, subprocess.SubprocessError) as error:
        row["status"] = "HOLD"
        row["reason"] = str(error) if isinstance(error, ValueError) and str(error).startswith("sidebar controls:") else type(error).__name__
        write(args.output,row)
        raise
    write(args.output,row)


def write(path,row):
    with path.open("x") as out:
        os.fchmod(out.fileno(),0o600)
        json.dump(row,out,sort_keys=True)
        out.write("\n")


if __name__ == "__main__":
    main()
