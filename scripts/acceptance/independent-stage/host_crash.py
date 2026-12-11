"""Crash the disposable Host, then verify recovery and real R4 reuse of its unchanged profile."""
import hashlib
import json
import math
from pathlib import Path
import subprocess
import time

from evaluate import full_singleton_series, lifecycle_baseline_verified
from mixed_measurement import measurement_home_layout
from physical_gestures import quiet_authority
from profile_return import digest, installed_worker_binding, profile_return, worker_returns


def atomic(path, value):
    temporary = path.with_suffix(".next")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")
    temporary.replace(path)


def readback_configuration(engine, checkpoint, executable, mode, worker=None):
    enrolled = engine.get("enrolledWindows", [])
    inventory = engine.get("originalSpaceInventory", [])
    topology = engine.get("originalManagedDesktopTopology")
    if len(enrolled) != 3 or not inventory or not engine.get("ordinaryHome"):
        raise ValueError("originalForeignBaselineMissing")
    if mode == "home" and (not isinstance(topology, list) or not topology):
        raise ValueError("originalManagedDesktopTopologyMissing")
    rows = checkpoint.get("observations", [{}])[-1].get("windows", [])
    by_number = {row["number"]: row for row in rows}
    if mode == "held" and (len(by_number) != 3 or set(by_number) != {row["number"] for row in enrolled}):
        raise ValueError("crashCheckpointWindowMismatch")
    windows = []
    for original in enrolled:
        target = {key: original[key] for key in ("pid", "birth", "number", "executable", "frame")}
        target["home"] = engine["ordinaryHome"]
        target["expectedSpace"] = engine["ordinaryHome"] if mode == "home" else by_number[target["number"]]["space"]
        target["expectedOnScreen"] = True if mode == "home" else by_number[target["number"]]["onScreen"]
        windows.append(target)
    return {"schema": 1, "nonce": engine["nonce"], "mode": mode, "seconds": 20 if mode == "home" else 3,
            "originalSpaceInventory": inventory, "windows": windows,
            **({"originalManagedDesktopTopology": topology} if topology is not None else {}),
            **({"host": {"pid": checkpoint["hostPID"], "birth": checkpoint["hostBirth"],
                         "executable": str(executable)}} if mode == "held" else {}),
            **({"worker": worker} if worker is not None else {})}


def observe_foreign_baseline(controller, config, directory, env):
    """The existing Controller takes two read-only home snapshots; no fixture write or new owner."""
    directory.mkdir(mode=0o700)
    request = dict(config, output=str(directory), engineScenario="productLifecycleBaseline")
    path = directory / "config.json"
    atomic(path, request)
    with (directory / "controller.log").open("x") as log:
        subprocess.run([controller, path], env=env, stdout=log, stderr=log, check=True, timeout=35)
    observed = json.loads((directory / "engine-result.json").read_bytes())
    if not lifecycle_baseline_verified(observed, request):
        raise ValueError("returnedForeignBaselineUnconfirmed")
    return observed


def returned_phase_baseline(original, product, observed):
    """Advance only system inventory and the real returned layout, preserving the initial originals."""
    expected = measurement_home_layout(readback_configuration(original, {}, "", "home"), product)
    topology = original.get("originalManagedDesktopTopology")
    if (expected is None or not topology or observed.get("nonce") != original["nonce"]
            or observed.get("ordinaryHome") != original["ordinaryHome"]
            or observed.get("originalManagedDesktopTopology") != topology):
        raise ValueError("returnedManagedTopologyOrLayoutChanged")
    samples = observed.get("baselineFinalObservations", [])
    if len(samples) != 2 or any(sample.get("originalManagedTopologyRestored") is not True
            or sample.get("managedBefore") != topology or sample.get("managedAfter") != topology for sample in samples):
        raise ValueError("returnedManagedTopologyNotDoubleRead")
    identity = lambda row: (row["pid"], row["birth"], row["number"], row["executable"])
    wanted = {identity(row): row for row in expected["windows"]}
    actual = observed.get("enrolledWindows", [])
    if len(actual) != len(wanted) or {identity(row) for row in actual} != set(wanted):
        raise ValueError("returnedOriginalWindowIdentityChanged")
    for row in actual:
        frame, before = row["frame"], wanted[identity(row)]["frame"]
        if len(frame) != 4 or any(type(v) not in (int, float) or not math.isfinite(v) or abs(v-b) > 1
                                 for v, b in zip(frame, before)):
            raise ValueError("returnedCurrentLayoutChanged")
    # The Host's return flag alone is insufficient. Retain and compare its
    # actual pair with the independent Controller's pair before adopting it.
    returned = product.get("shutdownReturnReadback", {})
    pair = returned.get("observations", [])
    if returned.get("confirmed") is not True or len(pair) != 2:
        raise ValueError("normalProductReturnNotDoubleRead")
    by_window = {(row["pid"], row["number"]): row for row in expected["windows"]}
    for sample in pair:
        rows = sample.get("windows", [])
        if len(rows) != len(by_window) or {(r["pid"], r["number"]) for r in rows} != set(by_window):
            raise ValueError("normalProductReturnIdentityChanged")
        for row in rows:
            target = by_window[(row["pid"], row["number"])]
            if (any(row.get(k) is not True for k in ("frameRequired", "framePreserved", "homeRequired", "visibilityMatched", "onScreen"))
                    or row.get("home") != target["home"] or row.get("space") != target["home"]
                    or len(row.get("frame", [])) != 4 or any(type(v) not in (int, float) or not math.isfinite(v)
                        or abs(v-b) > 1 for v, b in zip(row["frame"], target["frame"]))):
                raise ValueError("normalProductPhysicalReturnChanged")
    return observed


def retained_profile(profile, checkpoint, executable, directory):
    """Read and preserve the real journal/owner; never clear or rewrite a ledger."""
    files = list(profile.rglob("stage-visibility-v1.json"))
    if len(files) != 1 or files[0].is_symlink() or not files[0].resolve().is_relative_to(profile.resolve()):
        raise ValueError("crashedHostLedgerAmbiguous")
    ledger_path = files[0]
    settings = ledger_path.parent / "host-configuration.json"
    if settings.is_symlink() or not settings.is_file():
        raise ValueError("originalHostConfigurationUnavailable")
    content = ledger_path.read_bytes()
    ledger = json.loads(content)
    owner = ledger.get("owner")
    if not isinstance(owner, dict) or not ledger.get("owned"):
        raise ValueError("crashedHostRetainedOwnerMissing")
    expected_host = {"pid": checkpoint["hostPID"], "birth": checkpoint["hostBirth"],
                     "executable": str(Path(executable).resolve())}
    bundled_worker = Path(executable).resolve().parent.parent / "Helpers/NearpaneSpacesEngine"
    matches = []
    for path in profile.rglob("spaces-lifecycle-*.json"):
        if path.is_symlink() or not path.resolve().is_relative_to(profile.resolve()):
            continue
        data = path.read_bytes()
        value = json.loads(data)
        if value.get("owner") != owner or value.get("host") != expected_host:
            continue
        binding = installed_worker_binding(value, path.parent)
        worker = value.get("worker", {})
        path_matches = (binding["measuredWorkerSHA256"] == binding["installedWorkerSHA256"] if binding
                        else worker.get("executable") == str(bundled_worker))
        if (type(worker.get("pid")) is int and worker["pid"] > 1
                and type(worker.get("birth")) is int and worker["birth"] > 0
                and path_matches):
            matches.append((path, data, worker))
    if len(matches) != 1:
        raise ValueError("crashedHostWorkerLifecycleUnconfirmed")
    lifecycle_path, lifecycle, worker = matches[0]
    with (directory / "ledger-before-crash.json").open("xb") as saved:
        saved.write(content)
    with (directory / "worker-before-crash.json").open("xb") as saved:
        saved.write(lifecycle)
    return ledger_path, content, worker, {"host": expected_host, "directoryIdentity": profile_identity(profile),
        "ledger": str(ledger_path.relative_to(profile)),
        "ledgerSHA256": hashlib.sha256(content).hexdigest(), "hostConfigurationSHA256": digest(settings),
        "workerLifecycle": str(lifecycle_path.relative_to(profile)),
        "workerLifecycleSHA256": hashlib.sha256(lifecycle).hexdigest()}


def independent_readback(controller, config, directory, name, env):
    request, receipt = directory / (name + "-config.json"), directory / (name + ".json")
    atomic(request, config)
    with (directory / (name + ".log")).open("x") as stdout, (directory / (name + ".stderr.log")).open("x") as stderr:
        process = subprocess.run([controller, "--readback", str(request), str(receipt)], env=env,
                                 stdout=stdout, stderr=stderr, timeout=30)
    if not receipt.is_file():
        return {"status": "UNKNOWN", "reason": "independentReadbackReceiptMissing", "exit": process.returncode}
    result = json.loads(receipt.read_text())
    if (process.returncode != 0 or result.get("nonce") != config["nonce"] or result.get("mode") != config["mode"]
            or result.get("windowWrites") != 0 or len(result.get("observations", [])) != 2):
        result["status"] = "UNKNOWN"
    if config["mode"] == "home":
        topology = config.get("originalManagedDesktopTopology")
        if not topology or any(row.get("originalManagedTopologyRestored") is not True
                or row.get("managedBefore") != topology or row.get("managedAfter") != topology
                for row in result.get("observations", [])):
            result["status"], result["cleanup"] = "UNKNOWN", False
    return result


def profile_matches(observed, expected):
    return isinstance(observed, str) and Path(observed).resolve() == Path(expected).resolve()


def profile_identity(profile):
    path = Path(profile)
    stamp = path.stat()
    return {"path": str(path.resolve()), "device": stamp.st_dev, "inode": stamp.st_ino}


def unstarted_restart_return(config, product, request):
    """A failed, unissued restart input may still have returned all original windows."""
    try:
        returned = product["shutdownReturnReadback"]
        pair = returned["observations"]
        originals = request["windows"]
        expected = {(row["pid"], row["number"]): row for row in originals}
        if (product.get("purpose") != "restartLifecycle" or product.get("nonce") != config["nonce"]
                or request.get("nonce") != config["nonce"] or request.get("mode") != "home"
                or product.get("qualificationGranted") is not False
                or not profile_matches(product.get("profile"), config["profile"])
                or type(product.get("hostPID")) is not int or product["hostPID"] <= 1
                or type(product.get("hostBirth")) is not int or product["hostBirth"] <= 0
                or type(product.get("actualR4Inputs")) is not int or product["actualR4Inputs"] != 0
                or (product.get("lastExternalR4Press") or {}).get("issued") is not False
                or product.get("cleanup") is not True or product.get("stageWindowShutdown", {}).get("released") is not True
                or returned.get("confirmed") is not True or len(pair) != 2
                or len(expected) != len(originals) or len(expected) != 3):
            return False
        last_end = 0
        for sample in pair:
            start, end = sample["readStart"], sample["readEnd"]
            rows = sample["windows"]
            if (any(type(v) not in (int, float) or not math.isfinite(v) for v in (start, end))
                    or start <= last_end or end < start or len(rows) != len(expected)
                    or {(r["pid"], r["number"]) for r in rows} != set(expected)):
                return False
            last_end = end
            for row in rows:
                original = expected[(row["pid"], row["number"])]
                if (any(row.get(k) is not True for k in ("frameRequired", "framePreserved", "homeRequired", "visibilityMatched", "onScreen"))
                        or row["home"] != original["home"] or row["space"] != original["home"]
                        or original["expectedSpace"] != original["home"] or original["expectedOnScreen"] is not True
                        or len(row["frame"]) != 4 or len(original["frame"]) != 4
                        or any(type(v) not in (int, float) or not math.isfinite(v)
                            or abs(v-b) > 1 for v, b in zip(row["frame"], original["frame"]))):
                    return False
        return True
    except (KeyError, TypeError, ValueError):
        return False


def completed_profile(config, product, executable, *, allow_no_host_worker=False):
    profile = Path(config["profile"])
    directory = profile.parent
    proof = profile_return(directory, [profile])
    host_workers = [w for w in proof["workers"] if (w["hostPID"], w["hostBirth"], w["hostExecutable"]) ==
                    (product.get("hostPID"), product.get("hostBirth"), str(Path(executable).resolve()))]
    if len(proof["ledgers"]) != 1 or (not host_workers and not allow_no_host_worker) or profile.is_symlink():
        proof["failures"].append("originalProfileLedgerOrWorkerMissing")
    proof["confirmed"] = not proof["failures"]
    support = (directory.resolve() / proof["ledgers"][0]["path"]).parent if len(proof["ledgers"]) == 1 else None
    settings = support / "host-configuration.json" if support else None
    if settings and settings.is_file() and not settings.is_symlink():
        proof["hostConfigurationSHA256"] = digest(settings)
    else:
        proof["confirmed"] = False
        proof["failures"].append("originalHostConfigurationMissing")
    proof["enrolledProfile"] = str(config["profile"])
    proof["profile"] = str(profile.resolve())
    if profile.is_dir():
        proof["directoryIdentity"] = profile_identity(profile)
    proof["matchingHostWorkers"] = host_workers
    if any(w.get("lifecycleSchema") == 2 for w in host_workers):
        authority = quiet_authority(support) if support else None
        proof["authorityAfterReturn"] = authority
        if not authority or authority["wal"] != "released":
            proof["confirmed"] = False
            proof["failures"].append("installedWorkerAuthorityReturnUnconfirmed")
    return proof


def confirm_home_and_workers(controller, request, proof, directory, name, env, *, allow_no_host_worker=False):
    """Read original managed desktops and windows, plus each exact Host worker's exit."""
    if not proof["confirmed"]:
        return False
    if "authorityAfterReturn" in proof:
        ledger = Path(proof["profile"]).parent / proof["ledgers"][0]["path"]
        data = ledger.read_bytes()
        if hashlib.sha256(data).hexdigest() != proof["ledgers"][0]["sha256"]:
            return False
        with (directory / (name + "-released-wal.json")).open("xb") as saved:
            saved.write(data)
    workers = proof["matchingHostWorkers"]
    if not workers and allow_no_host_worker:
        # No restart input was issued and no new worker was created. Still take
        # the independent final window/Space reads and kernel exit check for the
        # exact original crashed worker whose journal was just verified.
        original = request.get("worker", {})
        workers = [row for row in proof["workers"] if
                   (row["pid"], row["birth"], row["workerExecutable"]) ==
                   (original.get("pid"), original.get("birth"), original.get("executable"))]
        if len(workers) != 1:
            return False
    reads = []
    proof["physicalReadbacks"] = []
    for index, row in enumerate(workers):
        worker = {"pid": row["pid"], "birth": row["birth"], "executable": row["workerExecutable"]}
        if not worker["executable"]:
            return False
        current = independent_readback(controller, dict(request, worker=worker), directory, f"{name}-{index}", env)
        proof["physicalReadbacks"].append(current)
        reads.append(current.get("status") == "INDEPENDENT_READBACK_PASS" and current.get("cleanup") is True)
    return bool(reads) and all(reads)


def full_product_handoff(product, process, config):
    returned = product.get("shutdownReturnReadback") or {}
    return (process.get("exit") == 0 and product.get("status") == "PRODUCT_R4_PASS"
            and product.get("nonce") == config["nonce"] and product.get("purpose") == "product"
            and product.get("productScenario") == "full" and product.get("qualificationGranted") is False
            and profile_matches(product.get("profile"), config["profile"])
            and type(product.get("hostPID")) is int and product["hostPID"] > 1
            and type(product.get("hostBirth")) is int and product["hostBirth"] > 0
            and full_singleton_series(product, config) and product.get("foreignWindowReadback") is True
            and product.get("yellowButtonRouting") == "PASS" and product.get("groupMergeSplit") == "PASS"
            and product.get("cleanup") is True and (product.get("stageWindowShutdown") or {}).get("released") is True
            and returned.get("confirmed") is True and len(returned.get("observations", [])) == 2)


def launch_phase(executable, config, config_file, env, stdout, stderr, signed_launcher):
    if signed_launcher is not None:
        return signed_launcher(config, stdout, stderr)
    child = subprocess.Popen([str(executable), "--independent-spaces-candidate", "--independent-stage-acceptance",
                              str(config_file)], env=env, stdout=stdout, stderr=stderr, start_new_session=True)
    return child, Path(config["output"])


def restart_same_profile(executable, controller, config, engine, checkpoint, worker,
                         ledger_path, original_ledger, directory, env, fixtures, signed_launcher=None):
    child = None
    product = {}
    result = {"schema": 1, "status": "UNKNOWN", "started": False, "cleanup": False,
              "reason": "unchangedOriginalLedgerRequired"}
    try:
        retained = ledger_path.read_bytes()
        result["ledgerBeforeRestartSHA256"] = hashlib.sha256(retained).hexdigest()
        result["originalLedgerUnchanged"] = retained == original_ledger
        if retained != original_ledger:
            raise ValueError("oldLedgerChangedBeforeRestart")
        original_receipt = directory / "product-result.json"
        if original_receipt.is_file():
            original_receipt.rename(directory / "product-result-before-restart.json")
        config = dict(config, purpose="restartLifecycle")
        restart_config = directory / "restart-config.json"
        atomic(restart_config, config)
        with (directory / "restart.log").open("x") as stdout, (directory / "restart.stderr.log").open("x") as stderr:
            child, phase_output = launch_phase(executable, config, restart_config, env, stdout, stderr, signed_launcher)
            result.update(started=True, hostPID=child.pid, profile=config["profile"])
            deadline = time.monotonic() + 190
            while child.poll() is None and time.monotonic() < deadline:
                # Reap only our two fixture children. The Host independently
                # requires positive generation loss and complete CG absence.
                for fixture in fixtures:
                    fixture.poll()
                time.sleep(.05)
            if child.poll() is None:
                raise subprocess.TimeoutExpired(child.args, 190)
            result["hostExit"] = child.returncode
        receipt = phase_output / "product-result.json"
        product = json.loads(receipt.read_text()) if receipt.is_file() else {}
        if receipt.is_file():
            with (directory / "restart-product-result.json").open("xb") as saved:
                saved.write(receipt.read_bytes())
        if (product.get("purpose") != "restartLifecycle" or product.get("nonce") != config["nonce"]
                or product.get("hostPID") != child.pid or product.get("qualificationGranted") is not False
                or not profile_matches(product.get("profile"), config["profile"])):
            raise ValueError("restartedHostReceiptIdentityUnconfirmed")
        selection = product.get("sameProfileSelection") or {}
        selected = (selection.get("status") == "PASS" and selection.get("hostPID") == child.pid
                    and selection.get("hostBirth") == product.get("hostBirth") and product.get("hostBirth", 0) > 0
                    and selection.get("inputs", 0) > 0)
        result.update(productStatus=product.get("status"), productReason=product.get("reason"),
                      sameProfileSelection="PASS" if selected else "UNKNOWN", actualR4Inputs=product.get("actualR4Inputs", 0))
        if selected and product.get("status") == "PRODUCT_LIFECYCLE_PASS" and child.returncode == 0:
            result.update(status="PASS", reason="sameRestartedHostSelectedAndRanLifecycle")
        else:
            result["reason"] = "sameRestartedHostSelectionOrLifecycleUnconfirmed"
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        result.update(status="UNKNOWN", reason=type(error).__name__ + ": " + str(error))
    finally:
        if child is not None and child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=10)
            except subprocess.TimeoutExpired:
                result.update(status="UNKNOWN", reason="restartedDisposableHostStillRunning")
        try:
            request = readback_configuration(engine, checkpoint, executable, "home", worker)
            single = next(f for f in config["fixtures"] if len(f["windows"]) == 1)
            matches = [p for p in fixtures if p.pid == single["pid"]]
            acknowledged_exit = any(event.get("phase") == "lifecycleApplicationExited"
                                    and event.get("commandAcknowledged") is True
                                    and event.get("pid") == single["pid"] and event.get("birth") == single["birth"]
                                    and len(event.get("observations", [])) == 2
                                    for event in product.get("events", []))
            if len(matches) == 1 and matches[0].poll() == 0 and acknowledged_exit:
                request["exitedWindow"] = single["windows"][0]["number"]
            elif result["status"] == "PASS":
                result.update(status="UNKNOWN", reason="directFixtureExitUnconfirmed")
            unstarted = (child is not None and child.poll() is not None and product.get("hostPID") == child.pid
                         and unstarted_restart_return(config, product, request))
            persisted = completed_profile(config, product, executable, allow_no_host_worker=unstarted)
            observed = confirm_home_and_workers(controller, request, persisted, directory, "after-restart", env,
                                                allow_no_host_worker=unstarted)
            clean = child is not None and child.poll() is not None and observed and product.get("cleanup") is True
            result.update(afterReadback="INDEPENDENT_READBACK_PASS" if observed else "UNKNOWN",
                          profileReturn=persisted, cleanup=clean)
            if not clean:
                result.update(status="UNKNOWN", reason="restartFinalPhysicalOrJournalReturnUnconfirmed")
        except (OSError, ValueError, KeyError, StopIteration, subprocess.SubprocessError) as error:
            result.update(status="UNKNOWN", reason="restartFinalReadback: " + str(error), cleanup=False)
        atomic(directory / "restart-result.json", result)
    return result


def run_host_crash(executable, controller, original_config, engine, directory, env, original_product, fixtures, signed_launcher=None):
    """Normal product acceptance and complete restore must have succeeded first."""
    directory.mkdir(mode=0o700)
    config = dict(original_config, output=str(directory), purpose="hostCrash")
    atomic(directory / "config.json", config)
    result = {"schema": 1, "status": "BLOCKED", "reason": "realR4HeldCheckpointNotReady", "hostKilled": False,
              "beforeReadback": "NOT_RUN", "afterReadback": "NOT_RUN", "helperSignalSent": False,
              "sameProfileRestart": "NOT_RUN",
              "cleanup": False, "qualificationGranted": False}
    child = None
    phase_output = directory
    try:
        prior = completed_profile(config, original_product, executable)
        result["normalProfileReturn"] = prior
        if not prior["confirmed"]:
            raise ValueError("normalProductJournalOrWorkerReturnUnconfirmed")
        # RELEASE/destroy cannot finish with a live slot: Rust cleanup checks
        # the complete physical inventory after destroying each owned Space,
        # including empty slots. Verify every exact worker's terminal and exit
        # before carrying the returned system baseline into the next owner.
        observed = observe_foreign_baseline(controller, config, directory / "normal-return-baseline", env)
        returned = returned_phase_baseline(engine, original_product, observed)
        result["initialBaseline"] = engine
        result["normalReturnBaseline"] = returned
        if not confirm_home_and_workers(controller, readback_configuration(returned, {}, executable, "home"), prior,
                                        directory, "after-normal", env):
            raise ValueError("normalProductOriginalSpacesOrPhysicalReturnUnconfirmed")
        engine = returned
        if signed_launcher is not None:
            signed_launcher.adopt_returned_baseline(engine)
        with (directory / "host.log").open("x") as stdout, (directory / "host.stderr.log").open("x") as stderr:
            child, phase_output = launch_phase(executable, config, directory / "config.json", env, stdout, stderr, signed_launcher)
            ready_path = phase_output / "host-crash-ready.json"
            deadline = time.monotonic() + 50
            checkpoint = None
            while time.monotonic() < deadline and child.poll() is None:
                if ready_path.is_file():
                    value = json.loads(ready_path.read_text())
                    if (value.get("hostPID") == child.pid and value.get("hostBirth", 0) > 0
                            and value.get("nonce", "").lower() == config["nonce"].lower()
                            and value.get("actualR4Inputs", 0) > 0):
                        checkpoint = value
                        break
                time.sleep(.05)
            if checkpoint is not None:
                ledger_path, retained, worker, profile = retained_profile(Path(config["profile"]), checkpoint, executable, directory)
                result["retainedProfile"] = profile
                before = independent_readback(controller, readback_configuration(engine, checkpoint, executable, "held", worker),
                                              directory, "before-crash", env)
                result["heldPhysicalReadback"] = before
                result["beforeReadback"] = before.get("status", "UNKNOWN")
                if before.get("status") == "INDEPENDENT_READBACK_PASS" and child.poll() is None:
                    # This Popen is the direct, still-live child created immediately above.
                    # No PID from a file, process scan, daily Host or worker is signalled.
                    child.kill()
                    code = child.wait(timeout=5)
                    result.update(hostKilled=code == -9, hostExit=code, actualR4Inputs=checkpoint["actualR4Inputs"])
                    after = independent_readback(controller, readback_configuration(engine, checkpoint, executable, "home", worker),
                                                 directory, "after-crash", env)
                    result["afterReadback"] = after.get("status", "UNKNOWN")
                    restored = code == -9 and after.get("status") == "INDEPENDENT_READBACK_PASS" and after.get("cleanup") is True
                    result.update(status="PASS" if restored else "UNKNOWN", cleanup=restored,
                                  reason="workerReturnedExactForeignWindows" if restored else "workerRestorationUnconfirmed")
                    result["crashRecovery"] = {"status": result["status"], "reason": result["reason"], "cleanup": restored}
                    if restored:
                        lifecycle_path = Path(config["profile"]) / profile["workerLifecycle"]
                        errors, terminals = worker_returns(Path(config["profile"]), [lifecycle_path])
                        result["crashedWorkerTerminal"] = {"confirmed": not errors, "errors": errors, "workers": terminals}
                        if errors or not terminals:
                            result.update(status="UNKNOWN", cleanup=False, reason="crashedWorkerTerminalNotConfirmed")
                            result["crashRecovery"] = {"status": "UNKNOWN", "cleanup": False, "reason": result["reason"]}
                            raise ValueError("crashedWorkerTerminalNotConfirmed")
                        if (profile_identity(config["profile"]) != prior["directoryIdentity"] or
                                digest(ledger_path.parent / "host-configuration.json") != profile["hostConfigurationSHA256"]):
                            raise ValueError("originalProfileDirectoryOrHostConfigurationChanged")
                        restart = restart_same_profile(executable, controller, config, engine, checkpoint, worker,
                                                       ledger_path, retained, directory, env, fixtures, signed_launcher)
                        if profile_identity(config["profile"]) != prior["directoryIdentity"]:
                            restart.update(status="UNKNOWN", cleanup=False, reason="originalProfileDirectoryChanged")
                        result["sameProfileRestart"] = restart.get("sameProfileSelection", "UNKNOWN")
                        result["restartReceipt"] = restart
                        result.update(status="PASS" if restart["status"] == "PASS" else "UNKNOWN", cleanup=restart["cleanup"],
                                      reason="crashReturnAndSameProfileR4RestartConfirmed" if restart["status"] == "PASS"
                                      else "sameProfileRestartUnconfirmed")
                else:
                    result.update(status="UNKNOWN", reason="independentHeldCheckpointUnconfirmed")
            # If the checkpoint was blocked, let the bounded in-app path return its
            # own windows. A timeout is a failure, never permission to kill a worker.
            if child.poll() is None:
                try:
                    child.wait(timeout=45)
                except subprocess.TimeoutExpired:
                    child.terminate()
                    child.wait(timeout=10)
                    result.update(status="UNKNOWN", reason="disposableHostGracefulExitTimedOut")
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        result.update(status="UNKNOWN", reason=type(error).__name__ + ": " + str(error))
    finally:
        if child is not None and child.poll() is None:
            # Only this isolated test Host can receive the termination signal.
            # Its pipe closes; its original worker remains responsible for release.
            child.terminate()
            try:
                child.wait(timeout=10)
            except subprocess.TimeoutExpired:
                result.update(status="UNKNOWN", reason="disposableHostStillRunning")
        normal = phase_output / "product-result.json"
        if not result["hostKilled"] and child is not None and normal.is_file():
            try:
                stopped = json.loads(normal.read_text())
                own = (stopped.get("hostPID") == child.pid and child.poll() is not None
                       and stopped.get("purpose") == "hostCrash" and stopped.get("nonce") == config["nonce"]
                       and profile_matches(stopped.get("profile"), config["profile"]) and stopped.get("cleanup") is True)
                proof = completed_profile(config, stopped, executable)
                result["abortedCrashProfileReturn"] = proof
                result["cleanup"] = own and confirm_home_and_workers(
                    controller, readback_configuration(engine, {}, executable, "home"), proof, directory, "after-abort", env)
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                result.update(cleanup=False, cleanupError=str(error))
        result["workerDiagnostics"] = [str(p.relative_to(Path(config["profile"]))) for p in Path(config["profile"]).rglob("spaces-worker-*.jsonl")]
        atomic(directory / "host-crash-result.json", result)
    return result
