"""Replay the canonical full/crash/restart receipts before qualifying an installed Spaces worker."""
import errno
import hashlib
import json
import math
from pathlib import Path
import re
import uuid

from r4_cohort_evidence import verify_worker_grant


def require(ok, why):
    if not ok:
        raise ValueError("R4 lifecycle: " + why)


def supported_system_build(value):
    """The same Darwin family as StageEngineRuntimeSupport; actual worker ABI checks still apply."""
    return isinstance(value, str) and re.fullmatch(r"26[A-Z][0-9]+[a-z]?", value) is not None


def stamp(row, pid="pid", birth="birth"):
    values = row.get(pid), row.get(birth)
    require(all(type(v) is int for v in values) and values[0] > 1 and values[1] > 0, "missing process generation")
    return values


def twice(rows):
    require(isinstance(rows, list) and len(rows) == 2 and all(isinstance(r, dict) for r in rows)
            and all(type(r.get("uptime")) in (int, float) and math.isfinite(r["uptime"]) for r in rows)
            and 0 < rows[0]["uptime"] < rows[1]["uptime"], "two ordered physical samples required")
    return rows


def gone(read, error, observed, original):
    return (type(read) is int and ((read <= 0 and error == errno.ESRCH)
            or (read > 0 and type(observed) is int and observed > 0 and observed != original)))


def check_readback(raw, nonce, worker, mode, *, departed=None):
    require(raw.get("schema") == 1 and raw.get("nonce") == nonce and raw.get("mode") == mode
            and raw.get("status") == "INDEPENDENT_READBACK_PASS" and raw.get("windowWrites") == 0
            and raw.get("cleanup") is (mode == "home"), "independent Controller did not finish")
    observations = []
    for sample in twice(raw.get("observations")):
        witness = sample["worker"]
        inventory = sample.get("observedSpaceInventory")
        require(sample.get("verified") is True and sample.get("hostUnchanged") is True
                and type(witness.get("requested")) in (int, bool) and witness["requested"] == 1 and witness.get("verified") is True
                and stamp(witness) == stamp(worker) and isinstance(inventory, list) and inventory
                and all(type(v) is int and v > 0 for v in inventory) and len(set(inventory)) == len(inventory),
                "original worker or complete Space inventory unavailable")
        if mode == "held":
            require(witness.get("originalIdentityLive") is True and witness["observedBirth"] == worker["birth"],
                    "original worker was not alive at crash checkpoint")
        else:
            require(sample.get("originalInventoryRestored") is True and witness.get("originalIdentityGone") is True
                    and gone(witness["readBytes"], witness["readErrno"], witness["observedBirth"], worker["birth"]),
                    "worker generation or Space inventory failed to return")
        windows = {}
        for row in sample["windows"]:
            key = (*stamp(row), row["number"])
            require(type(key[2]) is int and key[2] > 0 and key not in windows and row.get("verified") is True,
                    "duplicate or unknown window identity")
            if key == departed:
                require(row.get("ownerGenerationExited") is True and row.get("completeCGWindowAbsence") is True
                        and gone(row["procReadBytes"], row["procReadErrno"], row["observedBirth"], key[1]),
                        "fixture generation exit lacks positive evidence")
                windows[key] = None
                continue
            frame, actual = row["expectedFrame"], row["observedFrame"]
            require(len(frame) == len(actual) == 4 and all(type(v) in (int, float) and math.isfinite(v)
                    for v in frame + actual) and all(abs(a-b) <= 1 for a,b in zip(frame, actual))
                    and row.get("identityMatches") is True and row.get("foreignProcess") is True
                    and row.get("geometryPreserved") is True and row.get("windowSpaceCount") == 1
                    and row.get("spaceContainsWindow") is True and row["windowSpace"] == row["expectedSpace"]
                    and row["windowSpace"] in inventory and type(row["expectedOnScreen"]) is bool
                    and row["onScreen"] == row["expectedOnScreen"] and (mode == "held" or row["expectedOnScreen"]),
                    "changed frame, membership or visibility of an original window")
            windows[key] = (tuple(frame), row["windowSpace"], row["expectedOnScreen"])
        require(len(windows) == 3 and len({k[2] for k in windows}) == 3 and len({k[:2] for k in windows}) == 2
                and (departed is None or departed in windows)
                and (mode != "held" or sum(w[2] for w in windows.values()) == 1), "incomplete original fixture roster")
        observations.append((inventory, windows))
    require(observations[0] == observations[1], "readback pair disagrees")
    return observations[0]


def check_events(life):
    events = life["events"]
    def event(phase):
        found = [e for e in events if e.get("phase") == phase]
        require(len(found) == 1, "missing or duplicate " + phase)
        return found[0]
    arrival, bound = event("lifecycleAutomaticArrival"), event("lifecycleArrivalBoundBeforeNextInput")
    closed, exited = event("lifecycleWindowClosed"), event("lifecycleApplicationExited")
    require(arrival["commandAcknowledged"] is True and arrival["status"] == "PASS" and arrival["laterR4InputsIssued"] is False
            and arrival["window"] == bound["window"] == closed["window"] and uuid.UUID(bound["group"]).int > 0
            and 0 < arrival["uptime"] < bound["uptime"] < closed["uptime"] < exited["uptime"], "arrival or ordering unconfirmed")
    created = (*stamp(bound), bound["window"])
    for row in twice(arrival["observations"]):
        focus = row["focus"]
        require(focus.get("required") is True and focus.get("verified") is True and focus.get("frontUnchanged") is True
                and focus["expectedPID"] == focus["frontPIDBefore"] == focus["frontPID"] == created[0]
                and focus["focusedWindow"] == focus["expectedWindow"] == created[2]
                and focus.get("focusedElementTypeConfirmed") is True and all(focus[k] == 0 for k in
                ("rootTimeoutSetError", "focusedWindowRead", "focusedTimeoutSetError")), "new window never received actual focus")
    for row in twice(closed["observations"]):
        require(closed["commandAcknowledged"] is True and (*stamp(row), row["number"]) == created
                and row.get("cgPresence") == 0 and row.get("axWindowsRead") == 0 and row.get("axWindowsComplete") is True
                and row.get("ownerUnchangedAfterAX") is True and row.get("axWindowAbsentInCompleteRead") is True
                and created[2] not in row["axWindowNumbers"] and row.get("originalOwnerGenerationExited") is False,
                "AX error or unrelated window used as closure")
    exited_rows = twice(exited["observations"])
    departed = (*stamp(exited), exited_rows[0]["number"])
    for row in exited_rows:
        require(exited["commandAcknowledged"] is True and (*stamp(row), row["number"]) == departed
                and row.get("cgPresence") == 0 and row.get("originalOwnerGenerationExited") is True
                and row.get("axAbsenceBasis") == "originalOwnerGenerationExited", "original fixture exit unconfirmed")
    return created, departed


def archived_path(root, paths, name, digest):
    require(Path(name).name == name and isinstance(digest, str) and re.fullmatch("[0-9a-f]{64}", digest),
            "invalid receipt identity")
    for relative in paths:
        if Path(relative).name != name:
            continue
        path = root / relative
        sha = hashlib.sha256()
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                sha.update(block)
        if sha.hexdigest() == digest:
            return path
    raise ValueError("R4 lifecycle: original indexed receipt missing: " + name)


def verify_worker_archive(worker, paths, root, package, verify_installed_worker, *, grant_paths=None, nonce=None, phase=None, windows=None):
    """Verify original sealed association and terminal bytes without replaying archived absolute paths."""
    verify_installed_worker(worker, package)
    lifecycle_name = Path(worker["path"]).name
    raw = json.loads(archived_path(root, paths, lifecycle_name, worker["sha256"]).read_bytes())
    grant_nonce = nonce
    nonce = str(uuid.UUID(worker["nonce"]))
    expected_diagnostic = "spaces-worker-" + nonce + ".jsonl"
    owner = raw["owner"]
    generation = str(uuid.UUID(owner["generation"]))
    env = owner["environment"]
    require(lifecycle_name == "spaces-lifecycle-" + generation + ".json" and raw["schema"] == 2
            and owner["backend"] == "spaces" and uuid.UUID(raw["bootID"]).int > 0
            and uuid.UUID(raw["bootID"]) == uuid.UUID(worker["bootID"]) and str(uuid.UUID(raw["nonce"])) == nonce
            and raw["installedWorkerSHA256"] == worker["measuredWorkerSHA256"]
            and env["engineRevision"] == worker["sourceRevision"] and env["hostCDHash"].lower() == worker["hostCDHash"]
            and raw["diagnostic"] == Path(worker["diagnostic"]).name == expected_diagnostic
            and stamp(raw["host"]) == stamp(worker, "hostPID", "hostBirth") and raw["host"]["executable"] == worker["hostExecutable"]
            and stamp(raw["worker"]) == stamp(worker) and raw["worker"]["executable"] == worker["workerExecutable"],
            "worker lifecycle does not match the measured installed worker and Host")
    diagnostic = archived_path(root, paths, expected_diagnostic, worker["diagnosticSHA256"])
    with diagnostic.open("rb") as stream:
        stream.seek(max(0, diagnostic.stat().st_size - 65536))
        tail = stream.read()
    require(tail.endswith(b"\n"), "incomplete original worker terminal")
    row = json.loads(tail.splitlines()[-1])
    require(row["event"] == "spacesWorker" and row["phase"] in ("closed", "released")
            and str(uuid.UUID(row["lifecycleNonce"])) == nonce and stamp(row) == stamp(worker)
            and stamp(row, "parentPID", "parentBirth") == stamp(raw["host"])
            and all(type(row[k]) is int and row[k] == 0 for k in ("transport", "status", "owned"))
            and type(row["flags"]) is int and not row["flags"] & 128
            and row["engineDestroyed"] is True and row["pendingDrained"] is True, "original worker did not release")
    verify_worker_grant(worker, raw, paths if grant_paths is None else grant_paths, root, package,
                        nonce=grant_nonce, phase=phase, windows=windows)
    return raw


def verify_lifecycle(facts, root, paths, package, verify_worker):
    def raw(fact):
        return json.loads((root / facts[fact]["raw"]).read_bytes())
    full, crash, after = (raw(k) for k in ("walLeasesGuardian", "originalHostExited", "originalWorkerReturned"))
    restart, life, last = (raw(k) for k in ("sameLedgerRestart", "arrivalBeforeNextClick", "createdSpaceCleanup"))
    require(all(raw(k) == life for k in ("newWindowClosed", "fixtureExited"))
            and full["hostCrashReceipt"] == crash and crash["restartReceipt"] == restart and full["lifecycleReceipt"] == life,
            "mixed evidence from different runs")
    nonce = full["nonce"]
    require(uuid.UUID(nonce).int > 0 and life["nonce"] == nonce
            and (full["purpose"], full["productScenario"], full["status"]) == ("product", "full", "PRODUCT_R4_PASS")
            and (life["purpose"], life["status"]) == ("restartLifecycle", "PRODUCT_LIFECYCLE_PASS")
            and full["yellowButtonRouting"] == full["groupMergeSplit"] == full["hostCrashRecovery"] == full["sameProfileRestart"] == "PASS"
            and all(p.get("cleanup") is True and p.get("foreignWindowReadback") is True and p["actualR4Inputs"] > 0
                    and p["stageWindowShutdown"]["released"] is True and p["shutdownReturnReadback"]["confirmed"] is True
                    and len(p["shutdownReturnReadback"]["observations"]) == 2 for p in (full, life))
            and all(life[k] == full[k] == "PASS" for k in ("newWindowLifecycle", "windowCloseLifecycle", "applicationExitLifecycle"))
            and all(life[k] == "PASS" for k in ("lifecycleAutomaticArrival", "lifecycleNewCardSwitch"))
            and full["lifecycleProcess"]["exit"] == 0, "full product flow and lifecycle did not finish")
    retained, prior, final = crash["retainedProfile"], crash["normalProfileReturn"], restart["profileReturn"]
    path = retained["directoryIdentity"]
    require(crash["status"] == restart["status"] == crash["crashRecovery"]["status"] == "PASS"
            and all(p["cleanup"] is True for p in (crash, restart, crash["crashRecovery"]))
            and crash["hostKilled"] is True and crash["hostExit"] == -9 and crash["helperSignalSent"] is False
            and crash["actualR4Inputs"] > 0 and restart["started"] is True and restart["hostExit"] == 0
            and restart["sameProfileSelection"] == "PASS" and restart["actualR4Inputs"] > 0
            and restart["originalLedgerUnchanged"] is True and re.fullmatch("[0-9a-f]{64}", retained["ledgerSHA256"])
            and restart["ledgerBeforeRestartSHA256"] == retained["ledgerSHA256"]
            and path == prior["directoryIdentity"] == final["directoryIdentity"] and path["inode"] > 0 and path["device"] > 0
            and Path(path["path"]).is_absolute() and all(Path(p["profile"]) == Path(path["path"]) for p in (prior, final))
            and all(p["profile"] == full["profile"] for p in (life, restart))
            and all(p["enrolledProfile"] == full["profile"] for p in (prior, final))
            and prior["hostConfigurationSHA256"] == retained["hostConfigurationSHA256"] == final["hostConfigurationSHA256"],
            "fresh profile, altered ledger, or incomplete original Host recovery")
    normal_host, crash_host, restart_host = stamp(full, "hostPID", "hostBirth"), stamp(retained["host"]), stamp(life, "hostPID", "hostBirth")
    selected = life["sameProfileSelection"]
    require(len({normal_host, crash_host, restart_host}) == 3 and restart_host[0] == restart["hostPID"]
            and stamp(selected, "hostPID", "hostBirth") == restart_host and selected["inputs"] > 0 and selected["status"] == "PASS",
            "unrelated Host or restart selection")
    terminal = crash["crashedWorkerTerminal"]
    require(terminal["confirmed"] is True and terminal["errors"] == [] and len(terminal["workers"]) == 1, "crash terminal unavailable")
    original = terminal["workers"][0]
    inventory, windows = check_readback(after, nonce, original, "home")
    original_lifecycle = verify_worker_archive(original, paths, root, package, verify_worker, nonce=nonce, phase="hostCrash", windows=windows)
    ledger = json.loads(archived_path(root, paths, "ledger-before-crash.json", retained["ledgerSHA256"]).read_bytes())
    require(ledger["owner"] == original_lifecycle["owner"] and isinstance(ledger["owned"], list) and ledger["owned"],
            "crash ledger has no original worker ownership")
    boot = uuid.UUID(original["bootID"])
    require(boot.int > 0 and stamp(original, "hostPID", "hostBirth") == crash_host and original["sha256"] == retained["workerLifecycleSHA256"],
            "different worker returned after crash")
    held_inventory, held = check_readback(crash["heldPhysicalReadback"], nonce, original, "held")
    held_times = crash["heldPhysicalReadback"]["observations"]
    require(held_times[-1]["uptime"] < after["observations"][0]["uptime"] < life["events"][-1]["uptime"],
            "crash samples out of order")
    require(set(held) == set(windows) and set(inventory) < set(held_inventory) and len({v[1] for v in windows.values()}) == 1
            and all(held[k][0] == w[0] and (held[k][1] == w[1] if held[k][2] else held[k][1] not in inventory)
                    for k,w in windows.items()), "held checkpoint is not the original three windows")
    parked = {}
    for lease in ledger["owned"]:
        before, hidden = lease["original"], lease["hidden"]
        window = hidden["window"]
        key = (*stamp(window), window["number"])
        require(lease["owner"] == original_lifecycle["owner"] and before["window"] == window
                and before["lifetime"] == hidden["lifetime"] and uuid.UUID(hidden["lifetime"]).int > 0
                and hidden["visibility"] == "stageSpace" and key not in parked, "crash WAL contains an unrelated lease")
        parked[key] = hidden["hiddenSpaceID"]
    require(parked == {key: value[1] for key,value in held.items() if not value[2]}, "WAL leases differ from held windows")
    created, departed = check_events(life)
    require(created not in windows and created[:2] in {k[:2] for k in windows} and departed in windows,
            "restarted fixtures differ from initial enrollment")
    for proof, host, exited in ((prior, normal_host, None), (final, restart_host, departed)):
        authority = proof["authorityAfterReturn"]
        workers, reads = proof["matchingHostWorkers"], proof["physicalReadbacks"]
        require(proof["confirmed"] is True and proof["failures"] == [] and authority["wal"] == "released"
                and len(proof["ledgers"]) == 1 and authority["files"]["stage-visibility-v1.json"]["sha256"] == proof["ledgers"][0]["sha256"]
                and authority["terminalWorkers"] == len(proof["workers"]) and len(workers) == len(reads) > 0
                and (not exited or last in reads), "WAL, Guardian, worker or final readbacks incomplete")
        wal_name = "after-restart-released-wal.json" if exited else "after-normal-released-wal.json"
        wal = json.loads(archived_path(root, paths, wal_name, proof["ledgers"][0]["sha256"]).read_bytes())
        require(wal["version"] == 1 and wal["owned"] == [] and all(wal.get(k) is None for k in ("owner", "pending"))
                and all(wal.get(k) in (None, []) for k in ("activeScopes", "releases")), "unreturned WAL or active scope")
        for worker, read in zip(workers, reads):
            verify_worker_archive(worker, paths, root, package, verify_worker, nonce=nonce,
                                  phase="restartLifecycle" if exited else "product", windows=windows)
            require(uuid.UUID(worker["bootID"]) == boot and stamp(worker, "hostPID", "hostBirth") == host
                    and worker in proof["workers"]
                    and all(authority["files"][Path(worker[field]).name]["sha256"] == worker[digest]
                            for field,digest in (("path","sha256"),("diagnostic","diagnosticSHA256"))),
                    "worker not bound to returned profile")
            require((read["observations"][0]["uptime"] > life["events"][-1]["uptime"] if exited
                     else read["observations"][-1]["uptime"] < held_times[0]["uptime"]), "phase readback out of order")
            spaces, returned = check_readback(read, nonce, worker, "home", departed=exited)
            require(spaces == inventory and returned == {k: None if k == exited else v for k,v in windows.items()},
                    "original windows or Space inventory changed at return")
