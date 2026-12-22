#!/usr/bin/env python3
"""One entry for source checks, cross-process Spaces trials and isolated R4 acceptance.

Nothing installs, stops or replaces the daily Nearpane. Runtime writes are confined
to two freshly launched fixture apps. Receipts preserve NOT_RUN/BLOCKED explicitly.
"""
import argparse
from contextlib import ExitStack
import json
import math
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import time
import uuid
import xml.etree.ElementTree as ET

import feedback_capture
from build import build, ROOT
from evaluate import full_run_passed, split_inventory_records, split_inventory_status, split_navigation_status, host_split_observed, lifecycle_baseline_verified, original_windows_returned, LIFECYCLE_CHECKS, SYSTEM_CHECKS, attach_lifecycle, evaluate
from host_crash import completed_profile, confirm_home_and_workers, full_product_handoff, independent_readback, profile_matches, readback_configuration, run_host_crash
from mixed_measurement import measurement_home_layout, summarize_mixed
from natural_sibling import ticket_proof, worker_focus_proof
from last_visible_yellow import ticket_proof as last_visible_ticket
from rapid_takeover import cursor_inspection_request, first_window_change_proof, native_fullscreen_control, native_write_proof, takeover_proof
from profile_return import profile_return
from package import package
from selection_timing import number, read_navigation_trace, summarize as summarize_selection_timing

HERE = Path(__file__).resolve().parent
TRACE_VARIABLES = ("NP_SPACES_TOPOLOGY_TRACE", "NP_SPACES_LAUNCH_TRACE")
HOST_SAMPLE_REASONS = {
    "host-startup-main-thread": "hostExitedBeforeStartupSample",
    "host-main-thread": "successfulR4PressNotObserved",
    "host-selection-preparation-main-thread": "groupSelectionJobNotObserved",
    "host-read-queue-main-thread": "noObservedR4ReadQueueDelay",
}


def select_toolchain(env):
    """Reuse an installed Cargo; a linked worktree may share its checkout's toolchain."""
    found = shutil.which("cargo", path=env.get("PATH", ""))
    if found:
        return {"status": "AVAILABLE", "cargo": found, "source": "PATH"}
    candidates = [(ROOT / "build/window-engine/toolchain/portable/bin", "repository"),
                  (Path.home() / ".cargo/bin", "user")]
    try:
        common = Path(subprocess.check_output(
            ["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], cwd=ROOT, text=True).strip())
        # Only the actual common Git directory establishes this relationship.
        # Do not search unrelated checkouts or change an installed toolchain.
        if common.name == ".git" and common.parent != ROOT:
            candidates.append((common.parent / "build/window-engine/toolchain/portable/bin", "commonCheckout"))
    except (OSError, subprocess.SubprocessError):
        pass
    for directory, source in candidates:
        cargo = directory / "cargo"
        if cargo.is_file() and os.access(cargo, os.X_OK):
            env["PATH"] = str(directory) + os.pathsep + env.get("PATH", "")
            return {"status": "AVAILABLE", "cargo": str(cargo), "source": source}
    return {"status": "BLOCKED", "reason": "installedCargoUnavailable", "cargo": None}


def atomic(path, value):
    pending = path.with_suffix(".next")
    pending.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")
    pending.replace(path)


def json_object(path):
    try:
        if not 0 < path.stat().st_size <= 262144:
            return None
        value = json.loads(path.read_text())
        return value if isinstance(value, dict) else None
    except (OSError, ValueError):
        return None


def positive_time(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0


def confirmed_r4_press(directory, host_pid, request_observed):
    """A result path exists before discovery. Only a complete successful receipt is input evidence."""
    configuration = json_object(directory / "config.json")
    if not configuration or not isinstance(configuration.get("nonce"), str) or not configuration["nonce"]:
        return None
    confirmed = []
    for path in directory.glob("r4-press-*.request.json"):
        observed = request_observed.setdefault(path.name, time.monotonic())
        request = json_object(path)
        if not request or request.get("schema") != 1 or request.get("nonce") != configuration.get("nonce"):
            continue
        host = request.get("host")
        result_path = path.with_name(path.name.replace(".request.json", ".result.json"))
        destination = request.get("result")
        if not isinstance(host, dict) or host.get("pid") != host_pid or not isinstance(destination, str) or Path(destination).resolve() != result_path.resolve():
            continue
        result = json_object(result_path)
        if not result or result.get("schema") != 1 or result.get("nonce") != request["nonce"]:
            continue
        if result.get("status") != "ISSUED" or result.get("issued") is not True or type(result.get("axError")) is not int or result["axError"] != 0:
            continue
        pressed, returned = result.get("inputUptime"), result.get("uptime")
        if not positive_time(pressed) or not positive_time(returned) or returned < pressed:
            continue
        confirmed.append({"requestFile": path.name, "receiptFile": result_path.name, "nonce": request["nonce"],
                          "requestObservedMonotonic": observed, "actualPressUptime": pressed, "pressReceiptUptime": returned,
                          "receiptObservedMonotonic": time.monotonic()})
    return min(confirmed, key=lambda value: value["actualPressUptime"]) if confirmed else None


def selection_preparation_start(reader, partial, on_event=None):
    """Consume complete Host lines once, including task events after the first selection."""
    lines = (partial + reader.read()).split("\n")
    partial = lines.pop()
    selected = None
    for line in lines:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict) or event.get("event") != "independentStageProduct":
            continue
        if on_event is not None:
            on_event(event)
        if selected is None and event.get("phase") == "group-job-start" and positive_time(event.get("uptime")):
            selected = {"selectionStartUptime": event["uptime"], "selectionObservedMonotonic": time.monotonic(),
                        "selectionWindow": event.get("window"), "selectionCurrentAtEntry": event.get("current")}
    return partial, selected


def observe_directory_task(event, pending):
    phase, session, revision = event.get("phase"), event.get("readSession"), event.get("requestRevision")
    if not isinstance(session, str) or not session or type(revision) is not int or revision <= 0:
        return
    key = (session, revision)
    if phase == "desktop-read-task-created" and event.get("dispatching") is True and positive_time(event.get("taskCreatedUptime")):
        pending.setdefault(key, {"readSession": session, "requestRevision": revision,
                                 "taskCreatedUptime": event["taskCreatedUptime"],
                                 "taskCreatedObservedMonotonic": time.monotonic(),
                                 "creatorPriority": event.get("creatorPriority")})
    elif phase == "desktop-read-task-started" and positive_time(event.get("taskStartedUptime")):
        task = pending.get(key)
        if task is not None and event["taskStartedUptime"] >= task["taskCreatedUptime"]:
            pending.pop(key)
            # A report retains this dictionary after a late sampler starts, so
            # the eventual start remains evidence of the same task's queue wait.
            task.update(taskStartedUptime=event["taskStartedUptime"], taskStartedObservedMonotonic=time.monotonic(),
                        taskStartPriority=event.get("taskPriority"),
                        taskQueueMS=(event["taskStartedUptime"] - task["taskCreatedUptime"]) * 1000)


def delayed_directory_task(pending, now):
    delayed = [task for task in pending.values() if now - task["taskCreatedObservedMonotonic"] >= .25]
    if not delayed:
        return None
    task = min(delayed, key=lambda value: value["taskCreatedObservedMonotonic"])
    task.setdefault("queueDelayObservedMonotonic", now)
    task["pendingForObservedMS"] = (now - task["taskCreatedObservedMonotonic"]) * 1000
    return task


def observe_capture_markers(reader, partial, report):
    """These are marker observation times, never inferred capture-end times."""
    lines = (partial + reader.read()).split("\n")
    partial = lines.pop()
    for line in lines:
        if line.startswith("Sampling process "):
            report.setdefault("captureStartObservedMonotonic", time.monotonic())
        elif line.strip() == "Sampling completed, processing symbols...":
            report.setdefault("captureCompletionObservedMonotonic", time.monotonic())
    return partial


def footprint_sample(raw, pid, birth, parent, index, started, ended, children=False):
    fields = raw.split()
    if len(fields) != (9 if children else 7) or not all(value.isdigit() for value in fields):
        raise ValueError("unexpected kernel footprint columns")
    actual_pid, actual_parent, seconds, micros, footprint, user, system = map(int, fields[:7])
    if (actual_pid != pid or actual_parent != parent or micros >= 1_000_000
            or seconds * 1_000_000 + micros != birth or footprint <= 0
            or not number(started) or not number(ended) or ended < started):
        raise ValueError("kernel resource sample changed original Host identity or interval")
    row = dict(index=index, readStart=started, readEnd=ended, pid=actual_pid, parentPID=actual_parent,
               birthSec=seconds, birthUsec=micros, physicalFootprint=footprint, cpuUserNs=user, cpuSystemNs=system)
    if children:
        row.update(reapedChildUserNs=int(fields[7]), reapedChildSystemNs=int(fields[8]))
    return row


def summarize_footprint(rows):
    if len(rows) != 61 or [row["index"] for row in rows] != list(range(61)):
        raise ValueError("observed-idle requires all 61 original samples")
    for before, after in zip(rows, rows[1:]):
        cpu_keys = ("cpuUserNs", "cpuSystemNs", "reapedChildUserNs", "reapedChildSystemNs") if "reapedChildUserNs" in before else ("cpuUserNs", "cpuSystemNs")
        if (after["readStart"] <= before["readEnd"]
                or any(after.get(key, -1) < before[key] for key in cpu_keys)
                or any(before[key] != after[key] for key in ("pid", "parentPID", "birthSec", "birthUsec"))):
            raise ValueError("resource counters, sample order or Host generation changed")
    elapsed = rows[-1]["readEnd"] - rows[0]["readEnd"]
    if elapsed < 60:
        raise ValueError("resource interval shorter than 60 seconds")
    user = rows[-1]["cpuUserNs"] - rows[0]["cpuUserNs"]
    system = rows[-1]["cpuSystemNs"] - rows[0]["cpuSystemNs"]
    result = dict(samples=len(rows), elapsedSeconds=elapsed, cpuUserDeltaNs=user, cpuSystemDeltaNs=system,
                cpuTotalDeltaNs=user + system, oneCoreCPUPercent=100 * (user + system) / (elapsed * 1_000_000_000),
                firstReadStart=rows[0]["readStart"], lastReadEnd=rows[-1]["readEnd"],
                openingPhysicalFootprint=rows[0]["physicalFootprint"], closingPhysicalFootprint=rows[-1]["physicalFootprint"],
                minimumPhysicalFootprint=min(row["physicalFootprint"] for row in rows),
                peakPhysicalFootprint=max(row["physicalFootprint"] for row in rows))
    if "reapedChildUserNs" in rows[0]:
        child_user = rows[-1]["reapedChildUserNs"] - rows[0]["reapedChildUserNs"]
        child_system = rows[-1]["reapedChildSystemNs"] - rows[0]["reapedChildSystemNs"]
        result.update(reapedChildUserDeltaNs=child_user, reapedChildSystemDeltaNs=child_system,
                      reapedChildOneCoreCPUPercent=100 * (child_user + child_system) / (elapsed * 1_000_000_000))
    return result


def idle_spaces_worker(folder, executable, ready):
    """Reuse the current WAL's one immutable worker association; never enumerate other processes."""
    support = folder / "profile/Nearpane"
    ledger = json_object(support / "stage-visibility-v1.json") or {}
    owner = ledger.get("owner") or {}
    try:
        generation = str(uuid.UUID(owner["generation"]))
        path = support / ("spaces-lifecycle-" + generation + ".json")
        record = json_object(path) or {}
        host, worker = record.get("host") or {}, record.get("worker") or {}
        if (not isinstance(host, dict) or not isinstance(worker, dict)
                or owner.get("backend") != "spaces" or record.get("owner") != owner
                or host.get("pid") != ready["hostPID"] or host.get("birth") != ready["hostBirth"]
                or host.get("executable") != str(Path(executable).resolve())
                or any(type(worker.get(key)) is not int or worker[key] <= 0 for key in ("pid", "birth"))
                or worker["pid"] == ready["hostPID"]):
            raise ValueError("current worker association did not match original Host")
        return dict(role="SpacesWorker", pid=worker["pid"], birth=worker["birth"], parentPID=ready["hostPID"],
                    lifecycle=str(path.relative_to(folder)), originalLifecycle=record), None
    except (KeyError, ValueError, TypeError):
        return None, "current Spaces worker association unavailable; Host-only sampling"


def sample_observed_idle(tool, running, executable, folder, nonce, ready):
    rows, worker_rows = [], []
    result = dict(status="INCOMPLETE", scope="observed-idle; normal Host observers and fixture processes remain active",
                  pureIdle=False, qualificationGranted=False, requestedSeconds=60, requestedHz=1,
                  hostPID=running.pid, ready=ready, raw="host-footprint.log", samplesFile="host-footprint.jsonl",
                  metricOwner="Host", excludedCosts=["unreapedOtherHelpers", "shortLivedChildMemory", "WindowServer"],
                  childCPUScope="Cumulative CPU of children reaped during the interval; may include their earlier lifetime CPU and excludes children still live at the end",
                  wholeApplicationEnergyValidated=False)
    try:
        birth, started = ready.get("hostBirth"), ready.get("startedUptime")
        if (ready.get("status") != "READY" or ready.get("nonce") != nonce or ready.get("hostPID") != running.pid
                or type(birth) is not int or birth <= 0 or not number(started) or ready.get("reservedSeconds") != 65
                or ready.get("pureIdle") is not False or ready.get("qualificationGranted") is not False):
            raise ValueError("original mixed Host did not begin the observed-idle interval")
        result["hostBirth"] = birth
        worker, omission = idle_spaces_worker(folder, executable, ready)
        result["coveredProcesses"] = [dict(role="Host", pid=running.pid, birth=birth, parentPID=os.getpid())]
        if worker:
            result["coveredProcesses"].append(worker)
        else:
            result["spacesWorkerOmission"] = omission
        pids = [str(process["pid"]) for process in result["coveredProcesses"]]
        with (folder / "host-footprint.log").open("xb") as raw, (folder / "host-footprint.stderr.log").open("xb") as errors, \
                (folder / "host-footprint.jsonl").open("x") as journal:
            for index in range(61):
                # Schedule from the first completed read, so the last sample is
                # at least 60s later without accumulating one subprocess delay per tick.
                if rows:
                    time.sleep(max(0, rows[0]["readEnd"] + index - time.monotonic()))
                if running.poll() is not None or time.monotonic() + 1.5 >= started + 65:
                    raise ValueError("original Host exited or observed-idle interval ended")
                began = time.monotonic()
                read = subprocess.run([str(tool), "--children", *pids], capture_output=True, timeout=1.5)
                ended = time.monotonic()
                raw.write(read.stdout); raw.flush()
                errors.write(read.stderr); errors.flush()
                if read.returncode != 0:
                    raise ValueError("kernel footprint reader failed")
                lines = read.stdout.splitlines()
                if len(lines) != len(pids):
                    raise ValueError("kernel reader did not return exactly the original covered processes")
                row = footprint_sample(lines[0], running.pid, birth, os.getpid(), index, began, ended, children=True)
                if began < started:
                    raise ValueError("resource read preceded original Host idle interval")
                rows.append(row)
                observation = dict(row)
                if worker:
                    worker_row = footprint_sample(lines[1], worker["pid"], worker["birth"], running.pid, index, began, ended, children=True)
                    worker_rows.append(worker_row)
                    observation["spacesWorker"] = worker_row
                journal.write(json.dumps(observation) + "\n"); journal.flush()
        result.update(summarize_footprint(rows), status="SAMPLES_RECORDED")
        result["coveredCPUAccountingPercent"] = result["oneCoreCPUPercent"] + result["reapedChildOneCoreCPUPercent"]
        if worker_rows:
            result["spacesWorker"] = summarize_footprint(worker_rows)
            # This exact worker remains a live child at both kernel boundaries,
            # so its own CPU is not also in the Host's reaped-child counters.
            result["coveredCPUAccountingPercent"] += result["spacesWorker"]["oneCoreCPUPercent"]
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        result["reason"] = str(error)
    result["samples"] = len(rows)
    result["spacesWorkerSamples"] = len(worker_rows)
    atomic(folder / "resource-idle-summary.json", result)
    return result


def finish_observed_idle(sampled, product):
    result = dict(sampled or {"status": "NOT_RUN", "reason": "mixedSettlementNotReached"})
    ready, interval = result.get("ready") or {}, product.get("observedIdle") or {}
    if result["status"] == "SAMPLES_RECORDED":
        same = (interval.get("status") == "INTERVAL_COMPLETE" and interval.get("sameAcceptedInput") is True
                and all(interval.get(key) == ready.get(key) for key in
                        ("nonce", "hostPID", "hostBirth", "selection", "ownershipEpoch", "actualR4Inputs", "startedUptime"))
                and product.get("nonce") == ready.get("nonce") and product.get("hostPID") == ready.get("hostPID")
                and product.get("hostBirth") == ready.get("hostBirth")
                and number(interval.get("endedUptime")) and interval["endedUptime"] >= result["lastReadEnd"]
                and result["firstReadStart"] >= ready["startedUptime"])
        result.update(status="OBSERVED" if same else "INCOMPLETE", hostInterval=interval)
        if not same:
            result["reason"] = "original Host or its accepted input changed during sampling"
    return result


def execute(command, out, name, env, timeout=900, reap_children=(), sample_host=None, feedback_observer=None, idle_resources=None):
    with ExitStack() as sampling_files, (out / (name + ".log")).open("x") as stdout, (out / (name + ".stderr.log")).open("x") as stderr:
        samplers, sampler_readers, pending_tasks = {}, {}, {}
        sample_reports = {stem: {"status": "NOT_RUN", "reason": reason, "diagnosticOnly": True}
                          for stem, reason in HOST_SAMPLE_REASONS.items()}
        request_observed = {}
        actual_press = selection_start = None
        log_partial = ""
        late_sample_attempted = False
        resource_report = None
        trace_reader = sampling_files.enter_context((out / (name + ".stderr.log")).open(errors="replace")) if sample_host is not None else None

        def update_capture(stem):
            if "captureCompletionObservedMonotonic" not in sample_reports[stem]:
                reader, partial = sampler_readers[stem]
                sampler_readers[stem] = (reader, observe_capture_markers(reader, partial, sample_reports[stem]))

        def launch_sample(stem, trigger, duration, evidence, share=True, observed_at=None):
            started = time.monotonic()
            report = {"status": "STARTED", "pid": running.pid, "diagnosticOnly": True,
                      "durationSeconds": duration, "intervalMilliseconds": 10, "trigger": trigger,
                      "triggerObservedMonotonic": started if observed_at is None else observed_at,
                      "sampleFile": stem + ".sample.txt", "sampleLaunchMonotonic": started,
                      "startedAfterHostSeconds": started - host_started, **evidence}
            sample_reports[stem] = report
            if share and duration == 3:
                shared = next((owner for owner, sampler in samplers.items()
                               if sample_reports[owner]["durationSeconds"] == 3 and sampler.poll() is None
                               and "captureCompletionObservedMonotonic" not in sample_reports[owner]), None)
                if shared is not None:
                    # Share the active capture, not a live process that has
                    # already moved on to processing symbols.
                    owner_report = sample_reports[shared]
                    report.update(status="SHARED", sharedWith=shared, sampleFile=owner_report["sampleFile"],
                                  sampleLaunchMonotonic=owner_report["sampleLaunchMonotonic"],
                                  startedAfterHostSeconds=owner_report["startedAfterHostSeconds"])
                    return
            try:
                sample_log = sampling_files.enter_context((sample_host / (stem + "-sample.log")).open("x"))
                error_path = sample_host / (stem + "-sample.stderr.log")
                sample_error = sampling_files.enter_context(error_path.open("x"))
                sampler_readers[stem] = (sampling_files.enter_context(error_path.open(errors="replace")), "")
                samplers[stem] = subprocess.Popen(["/usr/bin/sample", str(running.pid), str(duration), "10", "-file",
                                                  str(sample_host / (stem + ".sample.txt"))],
                                                 stdout=sample_log, stderr=sample_error)
            except OSError as error:
                report.update(status="BLOCKED", reason=type(error).__name__ + ": " + str(error))

        try:
            if reap_children or sample_host is not None or feedback_observer is not None or idle_resources is not None:
                # The lifecycle Host must observe a positively exited fixture
                # generation. Reap only these direct children so a zombie cannot
                # masquerade as a still-live AX owner while the Host is running.
                with subprocess.Popen([str(x) for x in command], cwd=ROOT, env=env, stdout=stdout, stderr=stderr) as running:
                    if feedback_observer is not None:
                        feedback_capture.start(sampling_files, feedback_observer, running.pid, Path(command[-1]).parent)
                    host_started = time.monotonic()
                    deadline = host_started + timeout
                    while running.poll() is None and time.monotonic() < deadline:
                        for child in reap_children:
                            child.poll()
                        if idle_resources is not None and resource_report is None:
                            tool, folder, nonce = idle_resources
                            ready = json_object(folder / "resource-idle-ready.json")
                            if ready is not None:
                                resource_report = sample_observed_idle(tool, running, command[0], folder, nonce, ready)
                        if sample_host is not None:
                            if actual_press is None:
                                actual_press = confirmed_r4_press(sample_host, running.pid, request_observed)
                            log_partial, next_selection = selection_preparation_start(
                                trace_reader, log_partial, lambda event: observe_directory_task(event, pending_tasks))
                            if selection_start is None:
                                selection_start = next_selection
                            for stem in samplers:
                                update_capture(stem)
                            # The controller creates its result file before looking
                            # for a button. Request discovery is not actual input.
                            # Job-start evidence can arrive before the press receipt;
                            # sample it immediately without gating the Host.
                            triggers = (
                                ("host-startup-main-thread", "startup", 1, {} if time.monotonic() - host_started >= .5 else None),
                                ("host-main-thread", "firstConfirmedExternalAXPress", 3, actual_press),
                                ("host-selection-preparation-main-thread", "firstGroupSelectionJob", 3, selection_start),
                            )
                            for stem, trigger, duration, evidence in triggers:
                                if evidence is None or sample_reports[stem]["status"] != "NOT_RUN":
                                    continue
                                launch_sample(stem, trigger, duration, evidence)
                            if actual_press is not None and not late_sample_attempted:
                                queued = delayed_directory_task(pending_tasks, time.monotonic())
                                stem = "host-read-queue-main-thread"
                                if queued is not None:
                                    capturing = [owner for owner, sampler in samplers.items()
                                                 if sampler.poll() is None
                                                 and "captureCompletionObservedMonotonic" not in sample_reports[owner]]
                                    sample_reports[stem] = {"status": "WAITING", "diagnosticOnly": True,
                                                            "reason": "existingCaptureStillRunning", "queueObservation": queued,
                                                            "waitingForCaptures": capturing}
                                    if not capturing:
                                        late_sample_attempted = True
                                        launch_sample(stem, "directoryReadQueuedAtLeast250MS", 3,
                                                      {**actual_press, "queueObservation": queued}, share=False,
                                                      observed_at=queued["queueDelayObservedMonotonic"])
                                elif sample_reports[stem]["status"] == "WAITING":
                                    sample_reports[stem].update(status="NOT_RUN", reason="queuedReadStartedBeforeAdditionalSample")
                        time.sleep(.05)
                    if running.poll() is None:
                        running.kill()
                        running.wait()
                        raise subprocess.TimeoutExpired(command, timeout)
                    code = running.returncode
            else:
                run = subprocess.run([str(x) for x in command], cwd=ROOT, env=env, stdout=stdout, stderr=stderr, timeout=timeout)
                code = run.returncode
            report = {"status": "PASS" if code == 0 else "FAIL", "exit": code}
        except subprocess.TimeoutExpired:
            report = {"status": "UNKNOWN", "reason": "timeout"}
        except FileNotFoundError as error:
            stderr.write(str(error) + "\n")
            report = {"status": "BLOCKED", "reason": "requiredExecutableUnavailable", "executable": str(command[0])}
        finally:
            if trace_reader is not None:
                # Collect terminal start events written after the final live poll;
                # the exited Host never triggers another sampling process here.
                log_partial, final_selection = selection_preparation_start(
                    trace_reader, log_partial, lambda event: observe_directory_task(event, pending_tasks))
                if selection_start is None:
                    selection_start = final_selection
            for stem, sampler in samplers.items():
                sample_report = sample_reports[stem]
                try:
                    sampler.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    sample_report["reason"] = "samplerDeadline"
                    sampler.terminate()
                    try:
                        sampler.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        sampler.kill()
                        try:
                            sampler.wait(timeout=2)
                        except subprocess.TimeoutExpired:
                            sample_report["reason"] = "samplerReapUnavailable"
                sample_report.update(status="COMPLETE" if sampler.returncode == 0 else "INCOMPLETE", exit=sampler.returncode,
                                     reapedMonotonic=time.monotonic())
                update_capture(stem)
                # Only physical subprocesses are waited for. Logical reports
                # reference the same file and final process receipt explicitly.
                for shared_report in sample_reports.values():
                    if shared_report.get("sharedWith") == stem:
                        shared_report.update({key: sample_report[key] for key in ("status", "exit", "reapedMonotonic", "reason",
                                              "captureStartObservedMonotonic", "captureCompletionObservedMonotonic")
                                              if key in sample_report})
            if sample_host is not None:
                late_report = sample_reports["host-read-queue-main-thread"]
                if late_report["status"] == "WAITING":
                    reason = ("queuedReadStartedBeforeAdditionalSample" if "taskStartedUptime" in late_report["queueObservation"]
                              else "hostExitedBeforeAdditionalQueueSample")
                    late_report.update(status="NOT_RUN", reason=reason)
                if actual_press is not None and selection_start is not None and actual_press["actualPressUptime"] <= selection_start["selectionStartUptime"]:
                    sample_reports["host-selection-preparation-main-thread"].update(actual_press)
                for stem, sample_report in sample_reports.items():
                    atomic(sample_host / (stem + "-sample.json"), sample_report)
    if idle_resources is not None:
        report["observedIdleResources"] = resource_report
    report.update(log=name + ".log", stderr=name + ".stderr.log")
    atomic(out / (name + ".json"), report)
    print(name, report["status"], flush=True)
    if report["status"] != "PASS" and name in ("rust", "swift", "build-engine", "build-product", "build-spaces-worker"):
        # Expose a short useful CI failure while retaining the complete original logs.
        for suffix in (".stderr.log", ".log"):
            lines = (out / (name + suffix)).read_text(errors="replace").splitlines()
            relevant = list(dict.fromkeys(line for line in lines if re.search(r"error(?:\[|:)|fatal:|\bfailed\b", line, re.IGNORECASE)))
            if relevant:
                print("\n".join(relevant[:30]), flush=True)
    return report


def source_checks(out, env):
    out.mkdir()
    env = dict(env, NEARPANE_FOUNDATION_ONLY="1")
    checks = {}
    identity_test = out / "r4-file-identity-selftest"
    checks["r4FileIdentityBuild"] = execute(["xcrun", "clang", "-std=gnu11", "-O1", "-Wall", "-Wextra", "-Werror",
        HERE / "r4-file-identity-selftest.c", "-o", identity_test], out, "r4-file-identity-build", env, 30)
    if checks["r4FileIdentityBuild"]["status"] == "PASS":
        checks["r4FileIdentity"] = execute([identity_test], out, "r4-file-identity", env, 30)
    readback_test = out / "launch-readback-selftest"
    checks["launchReadbackBuild"] = execute(["xcrun", "clang", "-std=c11", "-O1", "-Wall", "-Wextra", "-Werror",
        HERE / "launch-readback-selftest.c", "-o", readback_test], out, "launch-readback-build", env, 30)
    if checks["launchReadbackBuild"]["status"] == "PASS":
        checks["launchReadback"] = execute([readback_test], out, "launch-readback", env, 30)
    binding_test = out / "binding-attributes-selftest"
    checks["bindingAttributesBuild"] = execute(["xcrun", "clang", "-std=gnu11", "-O1", "-Wall", "-Wextra", "-Werror",
        HERE / "binding-attributes-selftest.c", "-framework", "ApplicationServices", "-framework", "CoreFoundation",
        "-o", binding_test], out, "binding-attributes-build", env, 30)
    if checks["bindingAttributesBuild"]["status"] == "PASS":
        checks["bindingAttributes"] = execute([binding_test], out, "binding-attributes", env, 30)
    departure_test = out / "departure-identity-selftest"
    checks["departureIdentityBuild"] = execute(["xcrun", "clang", "-std=gnu11", "-O1", "-Wall", "-Wextra", "-Werror",
        HERE / "departure-identity-selftest.c", "-framework", "CoreGraphics", "-framework", "CoreFoundation",
        "-o", departure_test], out, "departure-identity-build", env, 30)
    if checks["departureIdentityBuild"]["status"] == "PASS":
        checks["departureIdentity"] = execute([departure_test], out, "departure-identity", env, 30)
    visible_test = out / "visible-descriptions-selftest"
    checks["visibleDescriptionsBuild"] = execute(["xcrun", "clang", "-std=gnu11", "-O1", "-Wall", "-Wextra", "-Werror",
        "-I", ROOT / "Sources/CReadOnlySpaces/include", HERE / "visible-descriptions-selftest.c",
        "-framework", "ApplicationServices", "-framework", "CoreFoundation", "-o", visible_test],
        out, "visible-descriptions-build", env, 30)
    if checks["visibleDescriptionsBuild"]["status"] == "PASS":
        checks["visibleDescriptions"] = execute([visible_test], out, "visible-descriptions", env, 30)
    minimized_test = out / "minimized-surface-selftest"
    checks["minimizedSurfaceBuild"] = execute(["xcrun", "clang", "-std=gnu11", "-O1", "-Wall", "-Wextra", "-Werror",
        HERE / "minimized-surface-selftest.c", "-o", minimized_test], out, "minimized-surface-build", env, 30)
    if checks["minimizedSurfaceBuild"]["status"] == "PASS":
        checks["minimizedSurface"] = execute([minimized_test], out, "minimized-surface", env, 30)
    checks["rust"] = execute(["cargo", "test", "--manifest-path", ROOT / "Engine/nearpane-window-engine/Cargo.toml",
        "--locked", "--offline", "--no-default-features", "--features", "corner,spaces,isolated-fixtures"], out, "rust", env)
    archive_build = execute(["bash", "scripts/build-window-engine.sh"], out, "build-engine", env)
    checks["spacesWorkerBuild"] = archive_build
    if archive_build["status"] == "PASS":
        archive = Path((out / "build-engine.log").read_text().splitlines()[-1])
        worker = out / "NearpaneSpacesEngine"
        checks["spacesWorkerBuild"] = execute(["bash", "Engine/nearpane-window-engine/build-spaces-worker.sh", worker, archive],
                                              out, "build-spaces-worker", env)
        if checks["spacesWorkerBuild"]["status"] == "PASS":
            checks["spacesWorkerProtocol"] = execute([worker, "--protocol-selftest"], out, "spaces-worker-protocol", env, 30)
        try:
            with (out / "probe-build.log").open("x") as stdout, (out / "probe-build.stderr.log").open("x") as stderr:
                # Compile every acceptance executable without launching its windows
                # or system actions. Only Controller's read-only context runs here.
                probe = build(archive, out / "controller-kit",
                              stdout=stdout, stderr=stderr)["Controller"]["executable"]
            checks["readOnlyContext"] = execute([probe, "--inspect-context", out / "windowserver-context.json"],
                                                out, "read-only-context", dict(env, NP_SPACES_TOPOLOGY_TRACE="1"), 30)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            checks["readOnlyContext"] = {"status": "FAIL", "reason": type(error).__name__ + ": " + str(error)}
    # The filtered run uses real Core/Host/UI code. It does not grant WindowServer qualification.
    pattern = "|".join(("IndependentStage", "StageGroup", "StageWindow", "StageHost", "EngineABI",
                        "NativeMinimize", "AppleStageMinimize", "OrdinaryDesktopMembership", "StageCreationFocus", "StagePhysicalReadBatch",
                        "SpaceInventory", "OverviewWindowOrderTests", "OverviewOwnerLookupRetryTests", "OverviewRoleSchedulingTests",
                        "SpacesWorkerLifecycleTests", "NativeSidebarNavigationTests",
                        "DesktopPreviewContinuityTests", "DesktopReaderFrameTests", "DesktopOverviewReaderTests",
                        "MissionControlReaderSchedulingTests", "SystemWindowDispatchTests"))
    checks["swift"] = execute(["bash", "scripts/test.sh", "--jobs", "4", "--no-parallel", "--filter", pattern,
                                "--xunit-output", out / "swift.xml"], out, "swift", env, 1200)
    if checks["swift"]["status"] == "PASS":
        try:
            cases = ET.parse(out / "swift.xml").findall(".//testcase")
            passed = [c for c in cases if all(c.find(tag) is None for tag in ("skipped", "failure", "error"))]
            if not passed:
                raise ValueError("noCompletedSwiftCases")
            checks["swift"].update(passed=len(passed), skipped=len(cases)-len(passed))
        except (OSError, ValueError, ET.ParseError) as error:
            checks["swift"].update(status="FAIL", reason=str(error))
    if checks["rust"]["status"] == "PASS":
        counts = re.findall(r"test result: ok\. (\d+) passed; 0 failed;", (out / "rust.log").read_text())
        count = sum(map(int, counts))
        checks["rust"].update(passed=count)
        if not count:
            checks["rust"].update(status="FAIL", reason="noCompletedRustCases")
    checks["evidence"] = execute(["python3", "-B", "-m", "unittest", "discover", "-s", HERE, "-p", "test_*.py"],
                                  out, "evidence", env, 30)
    checks["nativeDiagnostic"] = execute(["python3", "-B", "-m", "unittest", "discover", "-s",
        ROOT / "tools/native-stage-decoupling", "-p", "test_*.py"], out, "native-diagnostic", env, 30)
    result = {"schema": 1, "status": "PASS" if all(x["status"] == "PASS" for x in checks.values()) else "FAIL",
              "checks": checks, "windowServer": "READ_ONLY_CONTEXT", "foreignWindowDispatch": "NOT_RUN", "productR4": "NOT_RUN"}
    atomic(out / "summary.json", result)
    return result


def candidate_copy(source, output, revision):
    return package(source, output / "NearpaneIndependentStage.app", revision, mode="acceptance")


def build_candidate(out, env, revision):
    out.mkdir()
    result = execute(["bash", "scripts/build-app.sh", "release"], out, "build-product",
                     dict(env, NEARPANE_FOUNDATION_ONLY="0"), 1800)
    if result["status"] != "PASS":
        return result, None
    run_id = env.get("NEARPANE_RUN_ID", "")
    products = ROOT / "build" / ("standalone." + run_id) / "products" if run_id else ROOT / "build"
    source = products / "release/Nearpane.app"
    workspace = out / "NearpaneIndependentStage.app"
    try:
        if not (source / "Contents/MacOS/NearpaneHost").is_file():
            raise FileNotFoundError("completeReleaseBundleMissing")
        executable = package(source, workspace, revision, mode="workspace")
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        result.update(status="FAIL", reason=type(error).__name__ + ": " + str(error))
        return result, None
    result.update(completeApp=str(source), workspaceCandidate=str(workspace), executable=str(executable),
                  signature="codesign --verify --strict --deep", launched=False)
    atomic(out / "candidate.json", result)
    return result, source


def wait_fixture(directory, process, nonce, count):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline and process.poll() is None:
        try:
            value = json.loads((directory / "state.json").read_text())
            if (value.get("nonce") == nonce and value.get("pid") == process.pid
                    and len(value.get("windows", [])) == count and all(w.get("number", 0) > 0 for w in value["windows"])):
                return value
        except (OSError, ValueError):
            pass
        time.sleep(.05)
    raise RuntimeError("fixtureWindowsNotReady")


def close_fixture(directory, process, nonce):
    if process.poll() is not None:
        return {"exit": process.returncode, "command": "alreadyExited"}
    try:
        state = json.loads((directory / "state.json").read_text())
        atomic(directory / "command.json", {"nonce": nonce, "index": 0, "action": "quit",
                                             "sequence": state.get("commandSequence", 0) + 1})
        process.wait(timeout=4)
        return {"exit": process.returncode, "command": "ownedWindowQuit"}
    except (OSError, ValueError, subprocess.TimeoutExpired):
        # This object is the direct child created above; no arbitrary PID is accepted.
        process.terminate()
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=2)
        return {"exit": process.returncode, "command": "directChildTermination"}


class PreflightBlocked(RuntimeError):
    pass


def ci_workspace(apps, out, env, operation, suffix="", argument=None):
    name = "ci-workspace-" + operation + suffix
    process = execute([apps["CIWorkspace"]["executable"], operation, argument or out / "ci-workspace-state.json"],
                      out, name, env, 75)
    try:
        receipt = json.loads((out / (name + ".log")).read_text())
        if not isinstance(receipt, dict):
            raise ValueError("objectReceiptRequired")
    except (OSError, ValueError):
        receipt = {"status": "UNKNOWN", "reason": "ciWorkspaceReceiptUnavailable"}
    receipt["process"] = process
    atomic(out / (name + "-receipt.json"), receipt)
    return receipt


def sampled_owner_surfaces(focus, enrolled):
    """Cross-reference only the two fixture owners. An unbound CG row remains unknown."""
    expected = {}
    for window in enrolled:
        key = (window.get("pid"), window.get("birth"))
        expected.setdefault(key, set()).add(window.get("number"))
    def complete_inventory(catalog):
        count = catalog.get("openingCount")
        return (catalog.get("complete") is True and type(count) is int and count > 0
                and count == catalog.get("describedCount") == catalog.get("closingCount"))
    trial = focus.get("applicationHide", {})
    stages = [("visible", focus.get("originalOwnerSurfaces", []))]
    for key in ("before", "afterHide", "afterExternalUnhide"):
        stages.extend((key, sample.get("ownerSurfaces", [])) for sample in trial.get(key, []))
    stages.extend((("afterOriginalTicket", trial.get("afterTicketOwnerSurfaces", [])),
                   ("returned", focus.get("returnedOwnerSurfaces", []))))
    samples = []
    for phase, owners in stages:
        evidence = []
        for owner in owners:
            facts = []
            local = {row["number"]: row for row in (owner.get("fixture") or {}).get("surfaces", [])}
            for row in owner.get("external", {}).get("surfaces", []):
                number = row["number"]
                matches = [item for item in owner.get("axWindows", []) if item.get("number") == number
                           and item.get("valid") is True and item.get("numberRead") == 0]
                app_kit = local.get(number, {}).get("appKit")
                is_document = number in owner.get("documents", [])
                facts.append(dict(number=number, document=is_document, axOccurrences=len(matches),
                    appKitClass=app_kit.get("class") if isinstance(app_kit, dict) else None,
                    classification="enrolledDocument" if is_document else
                        "appKitWindow" if isinstance(app_kit, dict) else "AXWindow" if matches else "unboundCGSurface",
                    layer=row.get("layer"), frame=row.get("frame"), alpha=row.get("alpha"), listedOnscreen=row.get("listedOnscreen")))
            external = owner.get("external", {})
            internal = owner.get("fixture") or {}
            identity = (owner.get("pid"), owner.get("birth"))
            documents = set(owner.get("documents", []))
            numbers = {fact["number"] for fact in facts}
            complete = (owner.get("complete") is True and owner.get("fixtureBound") is True and owner.get("axWindowsRead") == 0
                        and complete_inventory(external) and complete_inventory(internal) and numbers == set(local)
                        and len(numbers) == len(facts) == len(internal.get("surfaces", []))
                        and identity in expected and documents == expected[identity] and documents <= numbers)
            evidence.append(dict(complete=complete, pid=identity[0], birth=identity[1], hidden=owner.get("ownerHidden"), surfaces=facts))
        samples.append(dict(phase=phase, owners=evidence))
    complete = len(expected) == 2 and len(stages) == 9 and all(len(sample["owners"]) == 2
        and {(owner["pid"], owner["birth"]) for owner in sample["owners"]} == set(expected)
        and all(owner["complete"] and owner["surfaces"] for owner in sample["owners"]) for sample in samples)
    return dict(status="PAIRED_INVENTORIES_OBSERVED" if complete else "INCOMPLETE", samples=samples,
                grantsApplicationWrite=False)


def stable_owner_scope(samples):
    """Recompute the two complete external roster reads. Never grant an application write."""
    if not isinstance(samples, list) or len(samples) != 2:
        return None
    previous = None
    for row in samples:
        owner = row.get("owner", {})
        surface = owner.get("externalOwnerSurfaces", {})
        if not isinstance(surface, dict):
            return None
        size, count = surface.get("openingCount"), surface.get("ownerSurfaceCount")
        listed, status = surface.get("originalPresent"), surface.get("status")
        ax_count, ax_only = owner.get("ownerAXCount"), owner.get("singletonAXWindow")
        if (row.get("originalMinimizedAtHome") is not True or owner.get("axWindowsRead") != 0
                or type(size) is not int or size <= 0 or size != surface.get("descriptionCount")
                or size != surface.get("closingCount") or type(count) is not int or not 0 <= count <= size
                or type(listed) is not bool or (listed and count == 0)
                or type(status) is not int or status != int(listed and count == 1)
                or type(ax_count) is not int or ax_count < 0 or type(ax_only) is not bool or (ax_only and ax_count != 1)):
            return None
        scope = dict(surfaceStatus=status, ownerSurfaces=count, cgListsOriginal=listed, axWindowCount=ax_count, axOnlyOriginal=ax_only)
        if previous is not None and scope != previous:
            return None
        previous = scope
    return previous


def yellow_run_returned(engine, nonce, controller_exit, children, workspace):
    recorded_exit = {"YELLOW_FOCUS_OBSERVED": 0, "FAIL": 1, "UNKNOWN": 1}
    return bool(controller_exit is not None and recorded_exit.get(engine.get("status")) == controller_exit
                and engine.get("nonce") == nonce and engine.get("qualificationGranted") is False
                and engine.get("cleanup") is True and engine.get("checks", {}).get("cleanup", {}).get("status") == "PASS"
                and len(children) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in children)
                and workspace and workspace.get("status") == "READY" and workspace.get("cleanup") is True)


def original_action_endpoint_confirmed(trial):
    pair = trial.get("after", [])
    clocks = [trial.get(k) for k in ("originalDeadline", "start", "actionBoundaryEnded", "ended", "deadline")]
    if not (trial.get("observed") is True and trial.get("usedForRetirement") is False and trial.get("inputEvents") == 0
            and len(pair) == 2
            and all(number(t) for t in clocks) and clocks == sorted(clocks)
            and math.isclose(clocks[-1] - clocks[1], 3, abs_tol=.000001)
            and isinstance(trial.get("startingSpaces"), list) and trial["startingSpaces"] == trial.get("endingSpaces")):
        return False
    for sample in pair:
        if not (sample.get("known") is True and type(sample.get("exactDockTileCount")) is int
                and sample["exactDockTileCount"] in (0, 1)):
            return False
    beats = [sample.get("fixture", {}).get("uptime") for sample in pair]
    if not all(number(t) for t in beats) or not clocks[2] <= beats[0] < beats[1] <= clocks[3]:
        return False
    endpoint = trial.get("endpoint")
    zero = "originalRemainedMinimized"
    states = {zero: (True, False, False), "originalClearedOffscreenWithoutFocus": (False, False, False),
              "originalClearedVisibleWithFocus": (False, True, True), "originalClearedVisibleWithoutFocus": (False, True, False),
              "originalClearedOffscreenWithFocus": (False, False, True)}
    if endpoint not in states or pair[0]["exactDockTileCount"] != pair[1]["exactDockTileCount"]:
        return False
    mini, visible, focused = states[endpoint]
    for sample in pair:
        cg = sample.get("cgRead")
        if not (sample.get("originalAX", {}).get("minimized") is mini
                and sample.get("originalFocus" if focused else "noFocus") is True
                and ((cg == 0 and not visible) or (cg == 1 and sample.get("cgOnScreen") in (0, 1)
                     and bool(sample["cgOnScreen"]) == visible))):
            return False
    return True


def original_raise_observed(trial):
    actions = trial.get("originalActionNames", {})
    if not (original_action_endpoint_confirmed(trial) and trial.get("action") == "AXRaise" and actions.get("valid") is True
            and actions.get("code") == 0 and isinstance(actions.get("names"), list)):
        return False
    outcome, endpoint = trial.get("outcome"), trial.get("endpoint")
    zero = "originalRemainedMinimized"
    advertised = "AXRaise" in actions["names"]
    if actions.get("advertised") is not advertised:
        return False
    if not advertised:
        final = trial.get("finalActionNames", {})
        return (trial.get("attempts") == 0 and "actionCode" not in trial and endpoint == zero
                and final.get("valid") is True and final.get("advertised") is False
                and outcome == "originalWindowDidNotAdvertiseRaise")
    if trial.get("attempts") != 1:
        return False
    if outcome == "advertisedRaiseRejected":
        return trial.get("actionCode") in (-25206, -25208) and endpoint == zero
    return (outcome == "advertisedRaiseReturnedSuccess" and trial.get("actionCode") == 0
            and endpoint in (zero, "originalClearedOffscreenWithoutFocus", "originalClearedVisibleWithFocus",
                             "originalClearedVisibleWithoutFocus", "originalClearedOffscreenWithFocus"))


def original_dock_observed(trial):
    if not original_action_endpoint_confirmed(trial):
        return False
    bindings = [trial.get(k, {}) for k in ("firstBinding", "secondBinding")]
    status = bindings[0].get("status")
    if status != bindings[1].get("status") or status not in ("noStandaloneTile", "noExactPublicLink", "noAdvertisedPress", "ready"):
        return False
    for binding in bindings:
        if status == "noStandaloneTile":
            if binding.get("candidateCount") != 0:
                return False
            continue
        if not (trial.get("sameDockAXObject") is True and binding.get("candidateCount") == 1
                and binding.get("dockPIDRead") == 0 and binding.get("attributeNamesCode") == 0
                and binding.get("dockPID") == bindings[0].get("dockPID") and binding.get("dockBirth") == bindings[0].get("dockBirth")
                and type(binding.get("dockPID")) is int and binding["dockPID"] > 1
                and type(binding.get("dockBirth")) is int and binding["dockBirth"] > 0):
            return False
        links = binding.get("links", {})
        if set(links) != {"AXWindow", "AXTopLevelUIElement", "AXLinkedUIElements"} or not all(r.get("complete") is True for r in links.values()):
            return False
        exact = any(r.get("uniqueOriginal") is True and r.get("code") == 0 and r.get("equalOriginal") == 1
                    and r.get("nonmatching") == 0 and r.get("originalPID") == trial.get("pid")
                    and r.get("originalWindow") == trial.get("window") for r in links.values())
        actions = binding.get("actions", {})
        if actions.get("code") != 0 or actions.get("valid") is not True or not isinstance(actions.get("names"), list):
            return False
        if (status != "noExactPublicLink") != exact or (status == "ready" and "AXPress" not in actions["names"]):
            return False
        if status == "noAdvertisedPress" and "AXPress" in actions["names"]:
            return False
    if status != "ready":
        return (trial.get("attempts") == 0 and "actionCode" not in trial and trial.get("outcome") == status
                and trial.get("endpoint") == "originalRemainedMinimized")
    return (trial.get("attempts") == 1 and type(trial.get("actionCode")) is int
            and trial.get("outcome") == "originalEndpointAfterOneExactDockPressAttempt")


def home_hide_observed(trial, *, fresh_visible=False):
    parked = trial.get("expectedParking")
    if not (type(parked) is int and parked > 0 and trial.get("hideParking") == parked
            and trial.get("originalHome") != parked and trial.get("observed") is True
            and trial.get("ordinaryHideAttempts") == 1 and trial.get("visibleKeyObserved") is True
            and trial.get("originalReturnConfirmed") is True and trial.get("finalDistinctSamples", 0) >= 2
            and trial.get("productionQualification") is False and trial.get("inputUsedForRetirement") is False):
        return False
    if fresh_visible:
        source = trial.get("beforeFreshOrdinaryHide", [])
        if not (len(source) == 2 and trial.get("source") == "freshVisibleKeyNoYellow" and trial.get("nativeYellowAttempts") == 0
                and trial.get("clearAttempts") == 0 and trial.get("onscreenReappearance") is False and "clearCode" not in trial):
            return False
        for row in source:
            fixture = row.get("fixture", {})
            if not (row.get("known") is True and row.get("originalFocus") is True and row.get("cgOnScreen") in (True, 1)
                    and row.get("originalAX", {}).get("minimized") is False and row.get("exactDockTileCount") == 0
                    and fixture.get("key") is True and fixture.get("main") is True and fixture.get("windowCount") == 0
                    and fixture.get("appCount") == 0 and fixture.get("unassignedCount") == 0):
                return False
        beats = [row["fixture"].get("uptime") for row in source]
        if not all(number(v) for v in beats) or not beats[0] < beats[1]:
            return False
        checkpoint = "freshVisibleKeyConfirmed"
    else:
        if not (trial.get("clearAttempts") == 1 and trial.get("onscreenReappearance") is True
                and trial.get("productOutcome") == "visibleOriginalReappearedDuringYellowRetirement"):
            return False
        checkpoint = "clearEnded"
    clocks = [trial.get(k) for k in ("start", checkpoint, "hideBegan", "hideEnded", "readbackEnded", "lastInBudgetEnd", "deadline")]
    if not all(number(t) for t in clocks) or clocks != sorted(clocks) or not math.isclose(clocks[-1] - clocks[0], 3, abs_tol=.000001):
        return False
    if fresh_visible and not clocks[0] <= beats[0] < beats[1] <= clocks[1]:
        return False
    outcome = trial.get("outcome")
    key = trial.get("independentRouting") or {}
    if outcome == "sameFrontOwnerNoKeyAfterOrdinaryHide":
        return trial.get("keyboardExperiment") == "NOT_RUN" and not key
    # Older Objective-C captures box the C conjunction as the integer 1.
    # Require its underlying delivery count for either representation.
    flag = key.get("verified")
    if not (type(flag) in (int, bool) and flag == 1 and key.get("sent") is True
            and type(key.get("appDeliveries")) is int and key["appDeliveries"] == 1
            and number(key.get("timestamp")) and key["timestamp"] >= clocks[-1]):
        return False
    target = trial.get("target")
    if type(target) is not int or target <= 0:
        return False
    if outcome == "hiddenOriginalReceivedKeyAfterOrdinaryHide":
        return key.get("receiverWindows") == [target] and key.get("appUnassignedDeliveries") == 0
    positive = trial.get("visiblePositiveControl") or {}
    return (outcome == "originalOwnerReceivedKeyWithoutDocumentAfterOrdinaryHide" and key.get("receiverWindows") == []
            and key.get("appUnassignedDeliveries") == 1 and positive.get("verified") is True and positive.get("receiverWindows") == [target])


def retained_responder_observed(arm, baseline, seal, nonce, source):
    if (source not in ("originalMinimizedHome", "freshVisibleKeyNoYellow") or arm.get("source") != source
            or baseline.get("source") != source or seal.get("nonce") != nonce
            or not home_hide_observed(baseline, fresh_visible=source == "freshVisibleKeyNoYellow")):
        return False
    prior = seal.get("originalExperiment") or {}
    if (prior != {k: v for k, v in baseline.items() if k != "originalReturnConfirmed"}
            or prior.get("outcome") != "hiddenOriginalReceivedKeyAfterOrdinaryHide"):
        return False
    target = prior["target"]
    before = arm.get("before") or {}
    field = before.get("originalResponder") or {}
    if not (before.get("currentIsRetainedResponder") is True and before.get("containerIsOriginal") == 1
            and before.get("containingNumber") == target and field.get("role") == "AXTextField"
            and field.get("supportsFocused") is True and field.get("settable") is True and field.get("boolean") is True):
        return False
    routing = arm.get("afterWriteRouting") or {}
    rows = arm.get("after") or []
    if len(rows) != 2:
        return False
    samples = [r.get("sample") or {} for r in rows]
    times = [prior["independentRouting"]["timestamp"], seal.get("sealed"), arm.get("writeStart"),
             samples[0].get("end"), samples[1].get("end"), routing.get("timestamp")]
    if (not all(number(t) for t in times) or times != sorted(times) or samples[0]["end"] >= samples[1]["end"]
            or not number(arm.get("deadline")) or times[-1] >= arm["deadline"]
            or not all(s.get("complete") == 1 for s in samples)):
        return False
    if not (arm.get("observed") is True and arm.get("setAttempts") == 1 and type(arm.get("writeResult")) is int
            and arm.get("originalReturnConfirmed") is True and arm.get("usedForRetirement") is False
            and seal["sealed"] == arm.get("priorSealed") and routing.get("sent") is True
            and routing.get("verified") == 1 and routing.get("appDeliveries") == 1):
        return False
    if arm.get("outcome") == "hiddenOriginalStillReceivesAfterResponderWrite":
        return routing.get("receiverWindows") == [prior["target"]] and routing.get("appUnassignedDeliveries") == 0
    control = arm.get("returnedWindowPositive") or {}
    return (arm.get("outcome") == "originalAppReceivedWithoutWindowAfterResponderWrite"
            and routing.get("receiverWindows") == [] and routing.get("appUnassignedDeliveries") == 1
            and control.get("sent") is True and control.get("verified") == 1
            and control.get("receiverWindows") == [prior["target"]] and control.get("appDeliveries") == 1
            and control.get("appUnassignedDeliveries") == 0)


def parked_owner_observed(focus, sealed, nonce, *, fresh_visible=False):
    owner, baseline = focus.get("parkedOwner", {}), focus.get("homeThenHide", {})
    original = sealed.get("originalExperiment", {})
    if not home_hide_observed(baseline, fresh_visible=fresh_visible):
        return False
    if fresh_visible and baseline.get("outcome") == "sameFrontOwnerNoKeyAfterOrdinaryHide":
        return (not sealed and owner.get("ownerWrites") == 0 and owner.get("reason") == "freshOrdinaryHideAlreadyReleasedOriginalKey")
    if not (original.get("outcome") == "hiddenOriginalReceivedKeyAfterOrdinaryHide"
            and sealed.get("nonce") == nonce and original == {k: v for k, v in baseline.items() if k != "originalReturnConfirmed"}
            and owner.get("scope") == "originalDisposableOwnerNSWindowOnly" and owner.get("observed") is True
            and owner.get("usedForRetirement") is False and owner.get("inputEventsAfterSeal") == 0
            and owner.get("ownerWrites") == 1 and owner.get("distinctEndpointSamples", 0) >= 2
            and owner.get("countsUnchanged") is True and owner.get("originalReturnConfirmed") is True
            and owner.get("reorderAcknowledged") is True and owner.get("sealed") == sealed.get("sealed")
            and owner.get("originalDeadline") == original.get("deadline")
            and owner.get("originalKeyboardTimestamp") == original.get("independentRouting", {}).get("timestamp")
            and owner.get("window") == original.get("target") and owner.get("parked") == baseline.get("expectedParking")):
        return False
    times = [owner.get(k) for k in ("originalDeadline", "originalKeyboardTimestamp", "sealed", "start",
                                    "ownerActionBegan", "ownerAcknowledged", "ended", "deadline")]
    if not all(number(t) for t in times) or times != sorted(times) or not math.isclose(times[-1]-times[3], 3, abs_tol=.000001):
        return False
    lost = owner.get("outcome") == "parkedOwnerLostKeyWithHiddenMembershipAndFrame"
    removed = owner.get("outcome") == "parkedOwnerRemovedOriginalHiddenMembership"
    if not lost and not removed and owner.get("outcome") != "parkedOwnerRetainedKeyWithHiddenMembershipAndFrame":
        return False
    pair = owner.get("after", [])[-2:]
    if len(pair) != 2:
        return False
    beats = []
    for row in pair:
        sample = row.get("sample", {})
        app, front = sample.get("fixture"), sample.get("front")
        if not (isinstance(app, dict) and isinstance(front, dict) and app.get("number") == owner.get("window")
                and front.get("workspacePID") == owner.get("pid") and front.get("workspaceBirth") == owner.get("birth")):
            return False
        if removed:
            if not (row.get("windowSpaceCount") == 0 and row.get("parkedMatches") == 0 and row.get("parkedOccupantRead", -1) >= 0
                    and sample.get("originalReceiver", {}).get("verified") in (True, 1)
                    and front.get("known") is True and sample.get("homeCurrent") in (True, 1)):
                return False
        elif not (sample.get("complete") is True and row.get("windowSpace") == owner["parked"] and row.get("parkedMatches") == 1
                  and app.get("key") is (not lost) and app.get("main") is (not lost)
                  and front.get("confirmedAXNoValue" if lost else "sameOriginalAXObject") is True):
            return False
        beats.append(app.get("uptime"))
    return all(number(t) for t in beats) and times[5] < beats[0] < beats[1] <= times[6]


def record_cursor_occupants(product, engine, matched, worker_read, product_dir, apps, env):
    if len(matched) != 1 or not worker_read.is_file():
        return
    request = cursor_inspection_request(engine, matched[0], [
        json.loads(worker_read.read_bytes()), product["independentHomeAfterHost"]])
    if not request:
        return
    seed = product_dir / "cursor-occupants-request.json"
    atomic(seed, request)
    process = execute([apps["CIWorkspace"]["executable"], "inspect-rapid-cursor", seed],
                      product_dir, "cursor-occupants", env, 12)
    observed = feedback_capture.document(product_dir / "cursor-occupants.log")
    product["systemCursorObservation"] = dict(observed, process=process)
    atomic(product_dir / "cursor-occupants.json", product["systemCursorObservation"])


def measurement_fixture_layout(scenario, requested=None):
    # Existing native handoff receipts preserve original fixture frames. Keep
    # that separate compatibility exercise independent of first-use tiling.
    return requested or ("naturalSize" if scenario in ("nativeSplitHost", "nativeSplitCancel") else "automatic")


def runtime_checks(out, env, archive, host, iterations, revision, host_sampling=True, product_scenario="full",
                   trace_policy="diagnostic", yellow_focus=False, visible_receiver=False, owner_visibility=False, home_then_hide=False, original_raise=False, parked_owner=False, original_dock=False, fresh_parked_owner=False, application_hide=False, application_hide_visible=False, external_application_hide=False, application_hide_held_peer=False, owner_census=False, operator_workspace=None, product_lifecycle_baseline=False, frozen_product=None, canary_focus=None, native_split_pairs=None, split_kit=None, completed_splits=(), fixture_layout=None):
    fixture_layout = measurement_fixture_layout(product_scenario, fixture_layout)
    if fixture_layout not in ("automatic", "naturalSize") or (fixture_layout == "naturalSize" and
            product_scenario not in ("switching", "rapidSelection", "mixedSelection", "nativeSplitHost", "nativeSplitCancel")):
        raise ValueError("fixtureLayoutRequiresIsolatedSelectionMeasurement")
    if canary_focus is not None and (canary_focus not in ("normal", "receiver-delay") or host or operator_workspace
            or yellow_focus or env.get("GITHUB_ACTIONS") != "true" or env.get("RUNNER_ENVIRONMENT") != "github-hosted"
            or env.get("GITHUB_REPOSITORY") != "haohongfei2001-png/nearpane"):
        raise ValueError("dedicated hosted canary fixture required")
    if frozen_product is not None and (env.get("RUNNER_ENVIRONMENT") != "github-hosted" or
                                       not (product_lifecycle_baseline or product_scenario == "rapidTakeover")):
        raise ValueError("original acceptance donor requires the hosted lifecycle baseline or rapid takeover")
    if product_lifecycle_baseline and (not host or product_scenario != "full" or yellow_focus or operator_workspace is not None):
        raise ValueError("the read-only lifecycle baseline requires the full product Host")
    if product_scenario == "nativeSplitSeries":
        from native_split_series import run_series
        if (host or yellow_focus or operator_workspace or product_lifecycle_baseline or iterations != 1
                or env.get("GITHUB_ACTIONS") != "true" or env.get("RUNNER_ENVIRONMENT") != "github-hosted"
                or env.get("GITHUB_REPOSITORY") != "haohongfei2001-png/nearpane"
                or env.get("NEARPANE_HOSTED_PLATFORM_ONLY") == "1"):
            out.mkdir()
            blocked = {"nativeSplitSeries": "BLOCKED", "reason": "isolatedHostedSplitSeriesRequired", "qualificationGranted": False}
            atomic(out / "summary.json", blocked)
            return blocked
        def cohort(folder, pairs, apps, completed):
            return runtime_checks(folder, env, archive, None, 1, revision, product_scenario="nativeSplitControl",
                                  trace_policy=trace_policy, host_sampling=host_sampling, native_split_pairs=pairs, split_kit=apps, completed_splits=completed)
        return run_series(out, archive, revision, build, cohort, atomic)
    if product_scenario not in ("full", "nativeSplitHost", "nativeSplitCancel", "switching", "rapidSelection", "rapidTakeover", "mixedSelection", "naturalSibling", "lastVisibleYellow", "nativeFullscreenControl", "nativeSplitControl"):
        raise ValueError("unknownProductScenario")
    if trace_policy not in ("diagnostic", "production"):
        raise ValueError("unknownTracePolicy")
    observed_idle = env.get("NEARPANE_R4_OBSERVED_IDLE") == "1"
    if observed_idle and (product_scenario != "mixedSelection" or trace_policy != "production" or host_sampling
            or not host or operator_workspace is not None or yellow_focus
            or env.get("NEARPANE_R4_FEEDBACK_FRAMES") == "1" or env.get("NEARPANE_R4_FEEDBACK_SPACE_DIAGNOSTICS") == "1"):
        raise ValueError("observed idle requires the production mixed run without sampling or feedback capture")
    out.mkdir()
    env = dict(env)
    for name in TRACE_VARIABLES:
        if trace_policy == "diagnostic": env[name] = "1"
        else: env.pop(name, None)  # Presence enables several native traces, including a value of "0".
    trace_environment = {name: env[name] for name in TRACE_VARIABLES if name in env}
    sampling_policy = "enabled" if host_sampling else "disabledByRequest"
    hosted = env.get("GITHUB_ACTIONS") == "true" and env.get("GITHUB_REPOSITORY") == "haohongfei2001-png/nearpane"
    original_desktop_diagnostic = (hosted and env.get("RUNNER_ENVIRONMENT") != "self-hosted"
                                   and env.get("NEARPANE_HOSTED_PLATFORM_ONLY") == "1")
    operator_rapid = (operator_workspace is not None and getattr(operator_workspace, "scenario", None) == "rapidTakeover"
                      and product_scenario == "rapidTakeover")
    if operator_workspace is not None and (hosted or env.get("GITHUB_ACTIONS") == "true" or
            (product_scenario != "mixedSelection" and not operator_rapid) or not host or yellow_focus):
        raise ValueError("operatorWorkspaceRequiresPhysicalMixedRelease")
    native_control = product_scenario == "nativeFullscreenControl"
    split_control = product_scenario == "nativeSplitControl"
    cancel_split = product_scenario == "nativeSplitCancel"
    host_split = product_scenario == "nativeSplitHost" or cancel_split
    if host_split and (not host or iterations != 1 or not hosted or env.get("RUNNER_ENVIRONMENT") != "github-hosted"
                       or original_desktop_diagnostic or yellow_focus or operator_workspace is not None):
        result = {"status": "BLOCKED", "reason": "isolatedHostedSplitProductRequired",
                  "fixtureProcessesStarted": 0, "qualificationGranted": False}
        atomic(out / "summary.json", result)
        return result
    if (native_control or split_control) and (host or yellow_focus or not hosted or env.get("RUNNER_ENVIRONMENT") != "github-hosted" or original_desktop_diagnostic):
        result = {"status": "BLOCKED", "reason": "isolatedHostedNativeSplitRequired" if split_control else "isolatedHostedNativeFullscreenRequired",
                  "fixtureProcessesStarted": 0, "qualificationGranted": False}
        atomic(out / "summary.json", result)
        return result
    if product_scenario == "rapidTakeover" and ((not hosted or env.get("RUNNER_ENVIRONMENT") != "github-hosted") and not operator_rapid or not host
                                                or original_desktop_diagnostic or yellow_focus):
        result = {"schema": 1, "status": "BLOCKED", "reason": "hostedReleaseTakeoverFixtureRequired",
                  "fixtureProcessesStarted": 0, "qualificationGranted": False}
        atomic(out / "summary.json", result)
        return result
    if owner_census:
        if application_hide or external_application_hide or application_hide_visible or application_hide_held_peer:
            raise ValueError("read-only owner census must run on a separate fixture")
        application_hide = True
    if application_hide_held_peer and (not external_application_hide or application_hide_visible):
        raise ValueError("a hidden same-owner peer requires the external isolated arm without other visible receivers")
    if external_application_hide and not application_hide:
        raise ValueError("external application transport requires the isolated application hide arm")
    if application_hide_visible and not application_hide:
        raise ValueError("visible application control requires the isolated app hide arm")
    if application_hide and (not yellow_focus or any((fresh_parked_owner, original_dock, original_raise, parked_owner, home_then_hide, owner_visibility, visible_receiver))):
        raise ValueError("application hide requires its own hosted diagnostic")
    if fresh_parked_owner and (not yellow_focus or original_dock or original_raise or parked_owner or home_then_hide or owner_visibility or visible_receiver):
        raise ValueError("fresh parked owner requires its own hosted diagnostic")
    if original_dock and (not yellow_focus or original_raise or parked_owner or home_then_hide or owner_visibility or visible_receiver):
        raise ValueError("original Dock action requires its own hosted diagnostic")
    if parked_owner and (not yellow_focus or home_then_hide or original_raise or owner_visibility or visible_receiver):
        raise ValueError("parked owner requires its own hosted diagnostic")
    if original_raise and (not yellow_focus or home_then_hide or owner_visibility or visible_receiver):
        raise ValueError("AXRaise requires its own hosted diagnostic")
    if home_then_hide and (not yellow_focus or visible_receiver or owner_visibility):
        raise ValueError("home then hide requires its own hosted diagnostic")
    if owner_visibility and (not yellow_focus or visible_receiver):
        raise ValueError("owner visibility requires an isolated yellow arm")
    if visible_receiver and not yellow_focus:
        raise ValueError("Visible receiver requires the hosted yellow fixture")
    if yellow_focus and (host or not hosted or env.get("RUNNER_ENVIRONMENT") != "github-hosted" or original_desktop_diagnostic):
        result = {"schema": 1, "status": "BLOCKED", "reason": "isolatedHostedFocusDiagnosticRequired",
                  "fixtureProcessesStarted": 0, "qualificationGranted": False}
        atomic(out / "summary.json", result)
        return result
    try:
        if split_kit is None:
            with (out / "kit-build.log").open("x") as stdout, (out / "kit-build.stderr.log").open("x") as stderr:
                apps = build(archive, out / "kit", stdout=stdout, stderr=stderr)
        else:
            if not split_control or native_split_pairs not in (1, 2):
                raise ValueError("shared tools belong only to the isolated split series")
            apps = split_kit
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        result = {"schema": 1, "status": "FAIL", "phase": "runtimeToolsBuild",
                  "reason": type(error).__name__ + ": " + str(error),
                  "engine": "NOT_RUN", "R4ProductPath": "NOT_RUN", "platformForeignMechanism": "NOT_RUN",
                  "fixtureProcessesStarted": 0, "foreignWindowWrites": 0, "qualificationGranted": False,
                  "hostSampling": sampling_policy, "productScenario": product_scenario,
                  "tracePolicy": trace_policy, "traceEnvironment": trace_environment,
                  "buildLog": "kit-build.log", "buildStderr": "kit-build.stderr.log"}
        atomic(out / "summary.json", result)
        return result
    if frozen_product is not None:
        from lifecycle_donor import verify_kit
        frozen_product.verify(host)
        atomic(out / "external-helper.json", verify_kit(out / "kit", env["GITHUB_SHA"]))
    nonce = str(uuid.uuid4())
    config = {"schema": 1, "nonce": nonce, "output": str(out), "iterations": iterations, "fixtures": [], "productScenario": product_scenario,
              "systemHelper": apps["SplitViewHelper"]["executable"],
              "r4Controller": apps["Controller"]["executable"]}
    if fixture_layout != "automatic":
        config["fixtureLayout"] = fixture_layout
    children, cleanup = [], []
    engine = {"status": "NOT_RUN", "reason": "fixturePreparationIncomplete"}
    product = None
    platform_diagnostic = None
    workspace = {"status": "NOT_RUN", "reason": "notGitHubHostedAcceptance"}
    workspace_cleanup = None
    product_launch_attempted = False
    workspace_before_fixtures = None
    split_inventory_before = split_inventory_after = None
    short_baseline = fixture_layout == "naturalSize" or product_lifecycle_baseline or host_split or product_scenario in ("mixedSelection", "naturalSibling", "lastVisibleYellow", "rapidTakeover", "nativeFullscreenControl", "nativeSplitControl")
    env.pop("NEARPANE_SPLIT_CANCEL_FIXTURE", None)
    if cancel_split:
        env["NEARPANE_SPLIT_CANCEL_FIXTURE"] = nonce
        config["nativeSplitCancelFixture"] = nonce
    if host_split or product_scenario == "full":
        config["trackOriginalSplitMenus"] = True
        env["NEARPANE_SPLIT_TRACK_WINDOW_MENU"] = "1"
    if host_split:
        env["NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC"] = "1"
    elif product_scenario == "full":
        env.pop("NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC", None)
    if split_control:
        config["nativeSplitControl"] = True
        if native_split_pairs is not None:
            config["nativeSplitSeriesPairs"] = native_split_pairs
        env["NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC"] = "1"
    if native_control:
        config["nativeFullscreenControl"] = True
    if product_scenario in ("naturalSibling", "lastVisibleYellow") or native_control or split_control:
        env["NEARPANE_YELLOW_FOCUS_PROBE"] = "1"
    if canary_focus:
        config["engineScenario"] = "canaryFrontmost"
        env["NEARPANE_CANARY_FOCUS_MODE"] = canary_focus
    if short_baseline:
        config["engineScenario"] = "productLifecycleBaseline" if product_lifecycle_baseline or host_split else "mixedSelectionBaseline"
    if yellow_focus:
        config["engineScenario"] = "yellow-focus"
        config["hostedKeyboardProbe"] = True
        config["yellowHandoffExperiment"] = "visibleReceiver" if visible_receiver else "appFrontmost"
        env["NEARPANE_YELLOW_FOCUS_PROBE"] = "1"
        if application_hide:
            config["yellowHandoffExperiment"] = "applicationHideVisible" if application_hide_visible else "applicationHide"
            if owner_census:
                config["yellowHandoffExperiment"] = "ownerSurfaceCensus"
            config["externalApplicationHide"] = external_application_hide
            config["applicationHideHeldPeer"] = application_hide_held_peer
            if application_hide_held_peer:
                env["NEARPANE_YELLOW_HELD_PEER"] = "1"
            env["NEARPANE_YELLOW_APPLICATION_HIDE"] = "1"
        if original_dock:
            config["yellowHandoffExperiment"] = "originalDockRestore"
        if parked_owner or fresh_parked_owner:
            config["yellowHandoffExperiment"] = "freshParkedOwner" if fresh_parked_owner else "parkedOwner"
            env["NEARPANE_YELLOW_PARKED_OWNER"] = "1"
        if original_raise:
            config["yellowHandoffExperiment"] = "originalRaise"
        if home_then_hide:
            config["yellowHandoffExperiment"] = "homeThenHide"
            if env.get("NEARPANE_YELLOW_RETAINED_RESPONDER") == "1":
                source = env.get("NEARPANE_YELLOW_RESPONDER_SOURCE", "originalMinimizedHome")
                if source not in ("originalMinimizedHome", "freshVisibleKeyNoYellow"):
                    raise ValueError("unknown retained responder source")
                if source == "freshVisibleKeyNoYellow":
                    config["yellowHandoffExperiment"] = "freshVisibleResponder"
        if owner_visibility:
            config["yellowHandoffExperiment"] = "ownerVisibility"
            env["NEARPANE_YELLOW_OWNER_VISIBILITY"] = "1"
    if original_desktop_diagnostic:
        workspace = {"status": "NOT_RUN", "reason": "hostedPlatformMechanismUsesOriginalDesktop",
                     "desktopPreparationExecuted": False, "nativeDesktopInputs": 0, "workspaceUnchanged": True}
    second_loan_returned = False
    controller_exit = None
    controller_exited_normally = False
    phase = "fixturePreparation"
    with ExitStack() as files:
        try:
            if hosted and not original_desktop_diagnostic:
                phase = "ciWorkspacePreparation"
                if host_split:
                    split_inventory_before = ci_workspace(apps, out, env, "inspect-split-inventory", "-before", nonce)
                    if split_inventory_records(split_inventory_before, nonce) is None:
                        raise PreflightBlocked("originalAllSpaceInventoryUnavailable")
                workspace = ci_workspace(apps, out, env, "prepare")
                if workspace.get("status") != "READY":
                    # A system-UI preparation failure is not a failed platform
                    # experiment. First restore the native desktop, then create
                    # fresh controlled windows and let the unchanged production
                    # controller make its own current, physical admission read.
                    if yellow_focus or short_baseline:
                        raise PreflightBlocked("yellowFocusWorkspaceNotReady" if yellow_focus else "ordinaryWorkspaceNotReady")
                    if workspace.get("status") == "BLOCKED":
                        workspace_before_fixtures = ci_workspace(apps, out, env, "cleanup", "-before-fixtures")
                    if (not workspace_before_fixtures or workspace_before_fixtures.get("status") != "READY"
                            or workspace_before_fixtures.get("cleanup") is not True):
                        raise PreflightBlocked("ciWorkspace: " + workspace.get("reason", "ordinaryIdentityUnavailable"))
            if hosted and owner_census and env.get("NEARPANE_YELLOW_DOCUMENT_CONTROL") == "1":
                first = (workspace or {}).get("created") or {}
                if workspace.get("status") != "READY" or not first.get("uuid") or workspace.get("current") != first.get("id"):
                    raise PreflightBlocked("firstCreatedOrdinaryDesktopUnavailable")
                second_dir = out / "document-control-desktop"
                second_dir.mkdir(mode=0o700)
                second = ci_workspace(apps, second_dir, dict(env, NEARPANE_DOCUMENT_CONTROL_EXTRA_DESKTOP="1"), "prepare")
                created = second.get("created") or {}
                if (second.get("status") != "READY" or second.get("originalCurrent") != first["id"]
                        or not created.get("uuid") or second.get("current") != created.get("id") or created["id"] == first["id"]):
                    if not (second_dir / "ci-workspace-state.json").is_file():
                        raise PreflightBlocked("secondDesktopStateUnavailable")
                    returned = ci_workspace(apps, second_dir, env, "cleanup", "-before-independent-arms")
                    second_loan_returned = (returned.get("status") == "READY" and returned.get("cleanup") is True
                                            and returned.get("current") == first["id"])
                    if not second_loan_returned:
                        raise PreflightBlocked("secondDesktopReturnUnconfirmed")
                    config["documentControlDesktops"] = [first]
                else:
                    config["documentControlDesktops"] = [first, created]
            phase = "fixturePreparation"
            if operator_workspace is not None:
                operator_workspace.before_fixtures(nonce)
            for name, count, offset in (("FixtureA", 2, 0), ("FixtureB", 1, 560)):
                if operator_rapid:
                    operator_workspace.before_rapid_fixture()
                directory = out / name
                directory.mkdir(mode=0o700)
                stdout = files.enter_context((directory / "stdout.log").open("x"))
                stderr = files.enter_context((directory / "stderr.log").open("x"))
                child = subprocess.Popen([apps[name]["executable"], str(directory), nonce, str(count), str(offset)],
                                         env=env, stdout=stdout, stderr=stderr, start_new_session=True)
                children.append((directory, child))
                state = wait_fixture(directory, child, nonce, count)
                config["fixtures"].append({"directory": str(directory), "executable": apps[name]["executable"],
                                           "pid": state["pid"], "birth": state["birth"], "windows": state["windows"]})
            atomic(out / "config.json", config)
            phase = "engineController"
            if native_split_pairs is not None:
                from native_split_series import fresh_cohort
                fresh_cohort(config, workspace, completed_splits)
            result = execute([apps["Controller"]["executable"], out / "config.json"], out, "engine", env, 210 + iterations * 12)
            controller_exit = result.get("exit")
            controller_exited_normally = controller_exit == 0
            path = out / "engine-result.json"
            engine = json.loads(path.read_text()) if path.exists() else {"status": "UNKNOWN", "reason": "controllerTerminalReceiptMissing",
                                                                       "process": result, "cleanup": False}
            mixed = product_scenario == "mixedSelection"
            baseline_ok = (controller_exited_normally and engine.get("status") == "FOREIGN_BASELINE_OBSERVED"
                           and engine.get("nonce") == nonce
                           and all(type(engine.get(k)) is int and engine[k] == 0 for k in ("windowWrites", "setupAXWrites", "fixtureFocusCommands"))
                           and engine.get("cleanup") is True and engine.get("qualificationGranted") is False)
            if product_lifecycle_baseline or host_split:
                baseline_ok = baseline_ok and lifecycle_baseline_verified(engine,config)
            if (not short_baseline and not yellow_focus and not canary_focus and hosted and engine.get("status") == "BLOCKED" and engine.get("nonce") == nonce
                    and type(engine.get("windowWrites")) is int and engine["windowWrites"] == 0
                    and engine.get("cleanup") is True):
                # Separate mechanism evidence only: no invented ordinary UUID,
                # no replacement engine and no promotion of the primary receipt.
                phase = "platformDiagnostic"
                process = execute([apps["Controller"]["executable"], "--platform-only", out / "config.json"],
                                  out, "platform", env, 90)
                try:
                    platform_diagnostic = json.loads((out / "platform-result.json").read_text())
                    if not isinstance(platform_diagnostic, dict) or platform_diagnostic.get("nonce") != nonce:
                        raise ValueError("platformNonceMismatch")
                except (OSError, ValueError):
                    platform_diagnostic = {"status": "UNKNOWN", "reason": "platformTerminalReceiptUnavailable", "cleanup": False}
                platform_diagnostic["process"] = process
            # A raw/API success never runs an unverified product: first require complete restore.
            if (host and engine.get("cleanup") is True and (not short_baseline or baseline_ok)
                    and (platform_diagnostic is None or platform_diagnostic.get("cleanup") is True)):
                phase = "productCandidate"
                product_dir = out / "product"
                product_dir.mkdir(mode=0o700)
                product_config = dict(config, output=str(product_dir), profile=str(product_dir / "profile"),
                                      productScenario="nativeSplitHost" if cancel_split else product_scenario)
                if operator_rapid:
                    product_config["operatorRapid"] = operator_workspace.rapid_binding()
                atomic(product_dir / "config.json", product_config)
                if not host_sampling:
                    for stem in HOST_SAMPLE_REASONS:
                        atomic(product_dir / (stem + "-sample.json"),
                               {"status": "NOT_RUN", "reason": "diagnosticsDisabled", "diagnosticOnly": True})
                executable = frozen_product.verify(host) if frozen_product is not None else candidate_copy(host, product_dir, revision)
                product_env = dict(env, NEARPANE_SPACES_CANDIDATE_PIDS=",".join(str(p.pid) for _, p in children))
                feedback_observer = feedback_capture.prepare(product_dir, product_env)
                idle_resources = None
                if observed_idle:
                    tool = product_dir / "footprint"
                    built = execute(["xcrun", "clang", "-O2", HERE.parent / "native-spaces/footprint.c", "-o", tool],
                                    product_dir, "build-footprint", product_env, 30)
                    if built.get("status") != "PASS":
                        raise RuntimeError("existing kernel footprint reader could not be built")
                    idle_resources = (tool, product_dir, nonce)
                if operator_workspace is not None:
                    operator_workspace.before_host(engine, executable)
                product_launch_attempted = True
                product_process = execute([executable, "--independent-spaces-candidate", "--independent-stage-acceptance",
                                           product_dir / "config.json"], out, "product", product_env, 240 + iterations * 20 + (70 if observed_idle else 0),
                                          sample_host=product_dir if host_sampling else None, feedback_observer=feedback_observer,
                                          idle_resources=idle_resources)
                receipt = product_dir / "product-result.json"
                product = json.loads(receipt.read_text()) if receipt.exists() else {
                    "status": "UNKNOWN", "reason": "productTerminalReceiptMissing", "process": product_process, "cleanup": False}
                if observed_idle:
                    resources = finish_observed_idle(product_process.get("observedIdleResources"), product)
                    resources["sourceRevision"] = revision
                    product["observedIdleResources"] = resources
                    atomic(product_dir / "resource-idle-summary.json", resources)
                timing = summarize_selection_timing(product, read_navigation_trace(out / "product.stderr.log"), feedback_capture.read(product_dir))
                atomic(product_dir / "selection-timing.json", timing)
                product["selectionTiming"] = timing
                product["hostSampling"] = sampling_policy
                product["hostCrashRecovery"] = "NOT_RUN"
                product.update({key: "NOT_RUN" for key in LIFECYCLE_CHECKS})
                product["lifecycleReceipt"] = {"status": "NOT_RUN", "reason":
                    {"switching": "switchingMeasurementOnly", "rapidSelection": "rapidSelectionMeasurementOnly",
                     "mixedSelection": "mixedSelectionMeasurementOnly", "naturalSibling": "naturalSiblingOnly", "lastVisibleYellow": "lastVisibleYellowOnly",
                     "nativeSplitHost": "nativeSplitHostOnly", "nativeSplitCancel": "independentChooserCancelOnly", "rapidTakeover": "rapidTakeoverOnly"}.get(
                        product_scenario, "mainR4AndCrashRestartCleanupRequired")}
                if product_scenario == "naturalSibling":
                    product["originalTicket"] = ticket_proof(product, out / "product.stderr.log")
                    workers = profile_return(product_dir, [product_dir / "profile"])
                    owner = str((product.get("naturalSibling") or {}).get("ownerGeneration", "")).lower()
                    original_workers = [w for w in workers["workers"] if
                        Path(w["path"]).name == "spaces-lifecycle-" + owner + ".json" and w["hostPID"] == product.get("hostPID")
                        and w["hostBirth"] == product.get("hostBirth")]
                    product["originalWorkerReturned"] = workers["confirmed"] and len(original_workers) == 1
                    if len(original_workers) == 1:
                        product["workerFocusDecision"] = worker_focus_proof(product, product["originalTicket"],
                            product_dir / original_workers[0]["diagnostic"])
                    product["originalProfileReturn"] = workers
                    product["independentHomeAfterHost"] = independent_readback(apps["Controller"]["executable"],
                        readback_configuration(engine, {}, executable, "home"), product_dir, "sibling-original-home", product_env)
                    product["hostExit"] = product_process.get("exit")
                if product_scenario == "lastVisibleYellow":
                    product["originalTicket"] = last_visible_ticket(product, out / "product.stderr.log")
                    workers = profile_return(product_dir, [product_dir / "profile"])
                    original = (product.get("lastVisibleYellow") or {}).get("ownerGeneration", "").lower()
                    workers["matchingHostWorkers"] = [w for w in workers["workers"] if
                        Path(w["path"]).name == "spaces-lifecycle-" + original + ".json"
                        and (w["hostPID"], w["hostBirth"], w["hostExecutable"]) ==
                            (product.get("hostPID"), product.get("hostBirth"), str(Path(executable).resolve()))]
                    home = readback_configuration(engine, {}, executable, "home")
                    home["diagnoseInventoryDelta"] = True
                    product["originalProfileReturn"] = workers
                    matched = workers["matchingHostWorkers"]
                    product["independentWorkerReturn"] = (len(workers["workers"]) == len(matched) == 1 and
                        confirm_home_and_workers(apps["Controller"]["executable"], home, workers, product_dir, "yellow-home-and-worker", product_env))
                    product["independentHomeAfterHost"] = independent_readback(apps["Controller"]["executable"],
                        home, product_dir, "yellow-original-home", product_env)
                    if hosted and not product["independentWorkerReturn"]:
                        record_cursor_occupants(product, engine, matched, product_dir / "yellow-home-and-worker-0.json",
                                                product_dir, apps, product_env)
                    product["hostExit"] = product_process.get("exit")
                if host_split:
                    product["hostExit"] = product_process.get("exit")
                    workers = completed_profile(product_config, product, executable)
                    home = readback_configuration(engine, {}, executable, "home")
                    home["diagnoseInventoryDelta"] = True
                    product["originalProfileReturn"] = workers
                    product["independentWorkersAndHomeReturned"] = (
                        profile_matches(product.get("profile"), product_config["profile"])
                        and len(workers["workers"]) == len(workers["matchingHostWorkers"])
                        and confirm_home_and_workers(apps["Controller"]["executable"], home, workers, product_dir,
                                                     "split-home-and-worker-exit", product_env))
                    if not product["independentWorkersAndHomeReturned"]:
                        product["independentHomeAfterHost"] = independent_readback(apps["Controller"]["executable"],
                            home, product_dir, "split-original-home", product_env)
                if product_scenario == "rapidTakeover":
                    product["hostExit"] = product_process.get("exit")
                    workers = profile_return(product_dir, [product_dir / "profile"])
                    product["originalProfileReturn"] = workers
                    home = readback_configuration(engine, {}, executable, "home")
                    home["diagnoseInventoryDelta"] = True
                    workers["matchingHostWorkers"] = [w for w in workers["workers"] if
                        (w["hostPID"], w["hostBirth"], w["hostExecutable"]) ==
                        (product.get("hostPID"), product.get("hostBirth"), str(Path(executable).resolve()))]
                    product["takeoverProof"] = takeover_proof(product, engine, out / "product.stderr.log", workers)
                    product["independentWorkersAndHomeReturned"] = confirm_home_and_workers(apps["Controller"]["executable"],
                        home, workers, product_dir, "rapid-home-and-worker-exit", product_env)
                    if operator_rapid and product["independentWorkersAndHomeReturned"]:
                        product["independentHomeAfterHost"] = json.loads((product_dir / "rapid-home-and-worker-exit-0.json").read_bytes())
                    if not product["independentWorkersAndHomeReturned"]:
                        product["independentHomeAfterHost"] = independent_readback(apps["Controller"]["executable"], home,
                            product_dir, "rapid-original-home", product_env)
                        if product["takeoverProof"]["confirmed"]:
                            record_cursor_occupants(product, engine, workers["matchingHostWorkers"],
                                                    product_dir / "rapid-home-and-worker-exit-0.json", product_dir, apps, product_env)
                if mixed:
                    home_config = readback_configuration(engine, {}, executable, "home")
                    current_home = measurement_home_layout(home_config, product)
                    product["independentCurrentLayoutBaselineConfirmed"] = current_home is not None
                    if current_home is not None:
                        home_config = current_home
                    home_config["diagnoseInventoryDelta"] = True
                    workers = completed_profile(product_config, product, executable)
                    return_prefix = "operator-home-and-worker" if operator_workspace is not None else "mixed-home-and-worker"
                    returned = (profile_matches(product.get("profile"), product_config["profile"])
                        and len(workers["workers"]) == len(workers["matchingHostWorkers"]) > 0
                        and confirm_home_and_workers(apps["Controller"]["executable"], home_config,
                            workers, product_dir, return_prefix, product_env))
                    product["originalProfileReturn"] = workers
                    product["independentWorkersAndHomeReturned"] = returned
                    reads = workers.get("physicalReadbacks", [])
                    home = reads[0] if reads else {"status": "UNKNOWN", "reason": "originalWorkersOrProfileUnconfirmed", "cleanup": False}
                    product["independentHomeAfterHost"] = home
                    if operator_workspace is not None:
                        product["operatorProfileReturn"] = workers
                        product["operatorOriginalWorkersReturned"] = returned
                        product["operatorHostExit"] = product_process.get("exit")
                    product["mixedTiming"] = summarize_mixed(product, timing, engine, iterations)
                    if (product.get("status") == "MIXED_SELECTION_HOST_RETURNED" and
                            (product_process.get("exit") != 0 or product.get("purpose") != "product"
                             or product.get("productScenario") != product_scenario or product.get("nonce") != nonce
                             or product.get("qualificationGranted") is not False or product.get("cleanup") is not True
                             or product.get("foreignWindowReadback") is not True or home.get("cleanup") is not True
                             or home.get("status") != "INDEPENDENT_READBACK_PASS"
                             or not returned
                             or product["mixedTiming"]["status"] != "OBSERVATIONS_RECORDED")):
                        product = dict(product, status="UNKNOWN", reason="mixedMeasurementOrOriginalHomeUnconfirmed")
                if product_scenario == "switching":
                    # Preserve actual failures. A claimed completion must belong
                    # to this explicit measurement; a full-pass receipt cannot
                    # promote this lane or start crash/lifecycle work.
                    if product.get("status") == "PRODUCT_R4_PASS" or (product.get("status") == "MEASUREMENT_COMPLETE" and
                            (product.get("nonce") != nonce or product.get("purpose") != "product"
                             or product.get("productScenario") != "switching" or product.get("qualificationGranted") is not False
                             or product.get("actualR4Inputs") != 1 + iterations * 3
                             or product.get("foreignWindowReadback") is not True or product.get("cleanup") is not True)):
                        product = dict(product, originalStatus=product.get("status"), originalReason=product.get("reason"),
                                       status="UNKNOWN", reason="switchingMeasurementReceiptUnconfirmed")
                if product_scenario == "rapidSelection":
                    product["rapidSelectionNativeWrites"] = native_write_proof(
                        product, engine.get("enrolledWindows", []), out / "product.stderr.log")
                    if env.get("NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE") == "1":
                        product["rapidFirstWindowChange"] = first_window_change_proof(product, engine, product_dir)
                if product_scenario == "rapidSelection" and product.get("status") in (
                        "PRODUCT_R4_PASS", "MEASUREMENT_COMPLETE", "RAPID_SELECTION_COMPLETE"):
                    handoff = product.get("rapidSelection") or {}
                    valid = (product_process.get("exit") == 0 and product.get("status") == "RAPID_SELECTION_COMPLETE"
                             and product.get("productScenario") == product_scenario and product.get("purpose") == "product"
                             and product.get("nonce") == nonce and product.get("actualR4Inputs") == 3
                             and product.get("qualificationGranted") is False and product.get("cleanup") is True
                             and product.get("foreignWindowReadback") is True and handoff.get("complete") is True)
                    if not valid:
                        product = dict(product, originalStatus=product.get("status"), status="UNKNOWN",
                                       reason="rapidSelectionHandoffReceiptUnconfirmed")
                if product_scenario == "full" and product.get("status") == "PRODUCT_R4_PASS" and product.get("cleanup") is True:
                    phase = "productCrash"
                    if full_product_handoff(product, product_process, product_config):
                        crash = run_host_crash(executable, apps["Controller"]["executable"], product_config, engine,
                                               out / "product-crash", product_env, product, tuple(p for _, p in children))
                        product["hostCrashReceipt"] = crash
                        crash_return = crash.get("crashRecovery") or {}
                        terminal = crash.get("crashedWorkerTerminal") or {}
                        product["hostCrashRecovery"] = ("PASS" if crash_return.get("status") == "PASS"
                                                        and terminal.get("confirmed") is True else "UNKNOWN")
                        restart = crash.get("restartReceipt") or {}
                        product["sameProfileRestart"] = crash.get("sameProfileRestart", "NOT_RUN")
                        receipt = out / "product-crash/restart-product-result.json"
                        if restart.get("started") and receipt.is_file():
                            lifecycle = json.loads(receipt.read_text())
                            original = (lifecycle.get("purpose") == "restartLifecycle" and lifecycle.get("nonce") == nonce
                                        and lifecycle.get("hostPID") == restart.get("hostPID")
                                        and profile_matches(lifecycle.get("profile"), product_config["profile"]))
                            if not original or restart.get("cleanup") is not True:
                                lifecycle = dict(lifecycle, cleanup=False, reason="restartLifecycleIdentityOrReturnUnconfirmed")
                            product = attach_lifecycle(product, lifecycle, {"exit": restart.get("hostExit")})
                        atomic(out / "product-with-lifecycle.json", product)
                    else:
                        product["lifecycleReceipt"] = {"status": "NOT_RUN", "reason": "normalProductHandoffUnconfirmed"}
                        product["hostCrashRecovery"] = "BLOCKED"
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            failure = {"status": "BLOCKED" if isinstance(error, PreflightBlocked) else "UNKNOWN", "phase": phase,
                       "reason": type(error).__name__ + ": " + str(error)}
            if phase == "platformDiagnostic":
                platform_diagnostic = dict(failure, cleanup=False)
            elif phase == "productLifecycle":
                product = attach_lifecycle(product, dict(failure, cleanup=False), {})
            elif phase in ("productCandidate", "productCrash"):
                product = failure
            else:
                engine = dict(engine, **failure)
        finally:
            for directory, child in reversed(children):
                exit_receipt = close_fixture(directory, child, nonce)
                if native_split_pairs is not None:
                    fixture = next((f for f in config["fixtures"] if f["directory"] == str(directory) and f["pid"] == child.pid), {})
                    exit_receipt.update(pid=child.pid, birth=fixture.get("birth"), directory=str(directory))
                cleanup.append(exit_receipt)
            atomic(out / "fixture-cleanup.json", cleanup)
            if owner_census and env.get("NEARPANE_YELLOW_DOCUMENT_CONTROL") == "1" and engine and len(cleanup) == 2 and all(
                    c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup):
                trial = engine.get("yellowFocus", {}).get("neverOrderedWindowControl", {})
                samples = trial.get("beforeHide", [])
                if len(samples) == 2 and len(samples[1].get("owners", [])) == 2:
                    owner = samples[1]["owners"][1]
                    controls = owner.get("neverOrdered") or []
                    if (owner.get("bundle") == "com.holdsnow.stage-engine-fixture-b" and len(controls) == 2
                            and owner.get("fixtureBound") is True and trial.get("closeAck") is True):
                        config_path, path = out / "exited-preloads-input.json", out / "exited-preloads.json"
                        atomic(config_path, dict(nonce=nonce, pid=owner["pid"], birth=owner["birth"],
                              numbers=[c["number"] for c in controls], originalSpaces=engine["originalSpaceInventory"]))
                        execute([apps["Controller"]["executable"], "--read-exited-controls", config_path, path],
                                out, "run-exited-preloads", env, timeout=12)
            secondary_returned = True
            second_dir = out / "document-control-desktop"
            if not second_loan_returned and (second_dir / "ci-workspace-state.json").is_file():
                secondary = ci_workspace(apps, second_dir, env, "cleanup")
                secondary_returned = secondary.get("status") == "READY" and secondary.get("cleanup") is True
            if (out / "ci-workspace-state.json").is_file() and secondary_returned:
                workspace_cleanup = ci_workspace(apps, out, env, "cleanup")
                if host_split:
                    split_inventory_after = ci_workspace(apps, out, env, "inspect-split-inventory", "-after", nonce)
    result = evaluate(engine, product, platform_diagnostic)
    result.update(engineReceipt=engine, productReceipt=product, fixtureCleanup=cleanup, hostSampling=sampling_policy,
                  productScenario=product_scenario,
                  tracePolicy=trace_policy, traceEnvironment=trace_environment,
                  platformDiagnosticReceipt=platform_diagnostic, ciWorkspacePreparation=workspace,
                  ciWorkspaceCleanup=workspace_cleanup, ciWorkspaceCleanupBeforeFixtures=workspace_before_fixtures)
    if product_lifecycle_baseline:
        result.update(engine="NOT_RUN",productLifecycleBaseline="OBSERVED" if controller_exited_normally
                      and lifecycle_baseline_verified(engine,config) else "INCOMPLETE")
    if host_split:
        result["ciAllSpaceInventory"] = {
            "before": split_inventory_before, "after": split_inventory_after,
            "status": split_inventory_status(split_inventory_before, split_inventory_after, nonce, workspace_cleanup),
        }
        result["ciManagedDesktopReturn"] = split_navigation_status(
            split_inventory_before, split_inventory_after, nonce, workspace_cleanup)
        verified = controller_exited_normally and host_split_observed(
            engine, config, product or {}, cleanup, workspace_cleanup or {}, split_inventory_before, split_inventory_after)
        observed = "NATIVE_SPLIT_CANCEL_OBSERVED" if cancel_split else "NATIVE_SPLIT_HOST_OBSERVED"
        result.update(engine="NOT_RUN", R4ProductPath=observed if verified else "INCOMPLETE",
                      qualificationGranted=False, overall="INCOMPLETE")
        if cancel_split:
            result["nativeSplitCancel"] = ("PASS" if verified else
                ("FAIL" if (product or {}).get("dispatchAttempted") is True else "BLOCKED"))
    if canary_focus:
        from canary_focus import evaluate_canary
        result.update(canaryFocus=evaluate_canary(out, canary_focus, engine, config, cleanup, workspace_cleanup),
                      engine="NOT_RUN", overall="INCOMPLETE")
    if split_control:
        observation = engine.get("nativeSplitControl") or {}
        if native_split_pairs is not None:
            pairs = observation.get("pairs") or []
            observation = (pairs[-1].get("operation") or {}) if pairs else {}
        numbers = [w["number"] for w in config["fixtures"][0]["windows"]] if config["fixtures"] else []
        home, space = observation.get("home"), observation.get("halfSpace")
        pair = observation.get("pair") or {}
        reads = observation.get("pairReadbacks") or []
        inventory = engine.get("originalSpaceInventory") or []
        collected = bool(controller_exited_normally and product is None and observation.get("nonce") == nonce == engine.get("nonce")
            and engine.get("status") == "NATIVE_SPLIT_CONTROL_OBSERVED" and engine.get("engineCreated") is False
            and type(engine.get("windowWrites")) is int and engine["windowWrites"] == 0 and engine.get("cleanup") is True
            and observation.get("originalInventory") == inventory and home in inventory and home == engine.get("ordinaryHome")
            and type(space) is int and space > 0 and space not in inventory and observation.get("observed") is True
            and observation.get("tile", {}).get("issued") is True and observation["tile"].get("axError") == 0
            and (pair.get("alreadyTogether") is True or (pair.get("issued") is True and pair.get("axError", 0) == 0))
            and len(numbers) == 2 and len(reads) == 2 and 0 < reads[0].get("uptime", 0) < reads[1].get("uptime", 0)
            and all(r.get("verified") is True and r.get("same") is True and r.get("numbers") == numbers
                    and r.get("space") == r.get("current") == space and r.get("currentCount") == 1 for r in reads)
            and original_windows_returned(engine, config, engine.get("finalObservations"))
            and len(cleanup) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup)
            and workspace_cleanup and workspace_cleanup.get("status") == "READY" and workspace_cleanup.get("cleanup") is True)
        result.update(nativeSplitControl="OBSERVED" if collected else "INCOMPLETE", engine="NOT_RUN", R4ProductPath="NOT_RUN",
                      overall="INCOMPLETE", qualificationGranted=False)
    if native_control:
        observation = engine.get("nativeFullscreenControl") or {}
        returned = (len(cleanup) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup)
                    and workspace_cleanup and workspace_cleanup.get("status") == "READY" and workspace_cleanup.get("cleanup") is True)
        proof = native_fullscreen_control(observation, engine.get("originalSpaceInventory"), engine.get("enrolledWindows"))
        collected = bool(returned and proof["confirmed"] and controller_exited_normally and engine.get("nonce") == nonce and engine.get("cleanup") is True
                         and engine.get("status") == "NATIVE_FULLSCREEN_CONTROL_OBSERVED" and engine.get("engineCreated") is False
                         and type(engine.get("windowWrites")) is int and engine["windowWrites"] == 0 and product is None
                         and observation.get("nonce") == nonce and observation.get("observed") is True
                         and observation.get("entryRequests") == 1 and observation.get("exitRequests") == 1)
        result.update(nativeFullscreenControl="OBSERVED" if collected else "INCOMPLETE", nativeControlEvidence=proof,
                      engine="NOT_RUN", R4ProductPath="NOT_RUN",
                      overall="INCOMPLETE", qualificationGranted=False)
    if product_scenario == "rapidTakeover":
        observed = product or {}
        if operator_rapid:
            try:
                operator_return = operator_workspace.returned_pair(engine, product_launch_attempted)
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
                operator_return = {"reason": str(error), "hardwareUnchanged": False}
            operator_return["hostLaunchAttempted"] = product_launch_attempted
            operator_return["fixtureProcessesStarted"] = len(children)
            result["operatorRapidReturn"] = operator_return
            workspace_returned = operator_return.get("nonce") == nonce and operator_return["hardwareUnchanged"] is True
            atomic(out / "operator-rapid-return.json", operator_return)
        else:
            workspace_returned = workspace_cleanup and workspace_cleanup.get("status") == "READY" and workspace_cleanup.get("cleanup") is True
        clean = (len(cleanup) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup)
                 and workspace_returned)
        confirmed = bool(clean and observed.get("status") == "RAPID_TAKEOVER_HOST_RETURNED" and observed.get("hostExit") == 0
                         and observed.get("productScenario") == product_scenario and observed.get("purpose") == "product"
                         and observed.get("nonce") == nonce and observed.get("qualificationGranted") is False and observed.get("cleanup") is True
                         and observed.get("foreignWindowReadback") is True and observed.get("takeoverProof", {}).get("confirmed") is True
                         and observed.get("independentWorkersAndHomeReturned") is True)
        result.update(engine="NOT_RUN", R4ProductPath="RAPID_TAKEOVER_OBSERVED" if confirmed else "INCOMPLETE",
                      qualificationGranted=False, overall="INCOMPLETE")
    if product_scenario == "lastVisibleYellow":
        observed = product or {}
        ticket = observed.get("originalTicket", {})
        home = observed.get("independentHomeAfterHost", {})
        clean = (len(cleanup) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup)
                 and (not hosted or (workspace_cleanup and workspace_cleanup.get("status") == "READY" and workspace_cleanup.get("cleanup") is True)))
        confirmed = bool(clean and observed.get("status") == "LAST_VISIBLE_HOST_RETURNED" and observed.get("hostExit") == 0
            and observed.get("nonce") == nonce and observed.get("purpose") == "product" and observed.get("productScenario") == product_scenario
            and observed.get("actualR4Inputs") == 2 and observed.get("yellowButtonRouting") == "PASS" and observed.get("foreignWindowReadback") is True
            and observed.get("cleanup") is True and observed.get("qualificationGranted") is False and observed.get("independentWorkerReturn") is True
            and home.get("status") == "INDEPENDENT_READBACK_PASS" and home.get("cleanup") is True and ticket.get("confirmed") is True)
        result.update(engine="NOT_RUN", R4ProductPath="LAST_VISIBLE_YELLOW_OBSERVED" if confirmed else "INCOMPLETE",
                      nativeDockPresentation=ticket.get("dockMode"),
                      standaloneTileRemoval="OBSERVED" if confirmed and ticket.get("dockMode") == "standaloneWindowTile" else "NOT_OBSERVED",
                      overall="INCOMPLETE", qualificationGranted=False)
    if product_scenario == "naturalSibling":
        home = (product or {}).get("independentHomeAfterHost") or {}
        clean = (len(cleanup) == 2 and all(c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in cleanup)
                 and (not hosted or (workspace_cleanup and workspace_cleanup.get("status") == "READY" and workspace_cleanup.get("cleanup") is True)))
        confirmed = bool(product and product.get("status") == "NATURAL_SIBLING_HOST_RETURNED" and product.get("hostExit") == 0
                         and product.get("nonce") == nonce and product.get("purpose") == "product" and product.get("productScenario") == product_scenario
                         and product.get("actualR4Inputs") == 2 and product.get("qualificationGranted") is False
                         and product.get("cleanup") is True and product.get("originalWorkerReturned") is True and product.get("originalTicket", {}).get("confirmed") is True
                         and product.get("workerFocusDecision", {}).get("confirmed") is True
                         and home.get("status") == "INDEPENDENT_READBACK_PASS" and home.get("cleanup") is True and clean)
        mode = ((product or {}).get("naturalSibling") or {}).get("nativeDockPresentation")
        path = "INCOMPLETE"
        if confirmed:
            if mode == "standaloneWindowTile":
                path = "NATURAL_SIBLING_OBSERVED"
            elif mode == "originalApplicationIcon":
                path = "NATURAL_SIBLING_APPLICATION_ICON_OBSERVED"
        result.update(engine="NOT_RUN", R4ProductPath=path, nativeDockPresentation=mode,
                      standaloneTileRemoval="OBSERVED" if path == "NATURAL_SIBLING_OBSERVED" else "NOT_OBSERVED",
                      overall="INCOMPLETE", qualificationGranted=False)
    if product_scenario == "mixedSelection":
        all_returned = (len(cleanup) == 2 and all(child.get("exit") == 0 and child.get("command") == "ownedWindowQuit" for child in cleanup)
                        and (not hosted or (workspace_cleanup and workspace_cleanup.get("status") == "READY"
                                             and workspace_cleanup.get("cleanup") is True)))
        verified = (all_returned and product and product.get("status") == "MIXED_SELECTION_HOST_RETURNED"
                    and (product.get("automaticLayoutReadbackRequired") is not True
                         or product.get("independentCurrentLayoutBaselineConfirmed") is True)
                    and product.get("mixedTiming", {}).get("status") == "OBSERVATIONS_RECORDED"
                    and product.get("independentHomeAfterHost", {}).get("status") == "INDEPENDENT_READBACK_PASS")
        result.update(engine="NOT_RUN", R4ProductPath="MIXED_SELECTION_COMPLETE" if verified else "INCOMPLETE",
                      overall="INCOMPLETE", qualificationGranted=False)
        if observed_idle:
            result["observedIdleResources"] = (product or {}).get("observedIdleResources", {
                "status": "NOT_RUN", "reason": "mixedSettlementNotReached", "pureIdle": False, "qualificationGranted": False})
        atomic(out / "mixed-selection-timing.json", {"status": result["R4ProductPath"], "qualificationGranted": False,
               "allFixtureAndDesktopCleanupConfirmed": bool(all_returned), "observation": (product or {}).get("mixedTiming"),
               "originalHomeAfterHost": (product or {}).get("independentHomeAfterHost")})
    if yellow_focus:
        if env.get("NEARPANE_YELLOW_OWNER_SURFACES") == "1" and env.get("NEARPANE_YELLOW_DOCUMENT_CONTROL") != "1":
            catalog = sampled_owner_surfaces(engine.get("yellowFocus", {}), engine.get("enrolledWindows", []))
            result["ownerSurfaceInventories"] = catalog["status"]
            atomic(out / "owner-surface-classification.json", catalog)
        returned = yellow_run_returned(engine, nonce, controller_exit, cleanup, workspace_cleanup)
        result["diagnosticCleanupConfirmed"] = returned
        observed = returned and engine.get("status") == "YELLOW_FOCUS_OBSERVED" and controller_exited_normally
        if visible_receiver:
            control = engine.get("yellowFocus", {}).get("visibleReceiverControl", {})
            observed = (observed and control.get("observed") is True and control.get("dualPhysicalProof") is True
                        and control.get("hideAttempts") == 1 and control.get("inputUsedForRetirement") is False
                        and control.get("outcome") == "preselectedVisibleReceiverRetainedWithExactKeyboard")
        if owner_visibility:
            control = engine.get("yellowFocus", {}).get("ownerVisibility", {})
            observed = (observed and control.get("observed") is True and control.get("originalOwnerReturnConfirmed") is True
                        and control.get("scope") == "originalWindowOnOrdinaryHomeAfterGuardedTicket"
                        and control.get("usedForRetirement") is False and control.get("keyEvents") == 0
                        and control.get("clearAttempts") in (0, 1) and control.get("orderRequested") is True
                        and control.get("outcome") in ("clearWithOriginalAppNoFocusedWindow", "clearWithOriginalDocumentFocused",
                                                        "clearAcknowledgedOriginalStillMinimized", "ownerSetterRemovedOriginalHomeMembership",
                                                        "originalMinimizedSetterReturnedError"))
        if parked_owner or fresh_parked_owner:
            focus = engine.get("yellowFocus", {})
            try:
                sealed = json.loads((out / "parked-owner-sealed-input.json").read_text())
            except (OSError, ValueError):
                sealed = {}
            observed = observed and parked_owner_observed(focus, sealed, nonce, fresh_visible=fresh_parked_owner)
        if owner_census and env.get("NEARPANE_YELLOW_DOCUMENT_CONTROL") == "1":
            focus = engine.get("yellowFocus", {})
            control = focus.get("documentSurfaceControl", {})
            trial = focus.get("neverOrderedWindowControl", {})
            focus_reads = [focus.get("focusAttributeBeforeYellow", {}), *focus.get("focusAttributeWhileMinimized", []),
                           focus.get("focusAttributeAfterReturn", {})]
            result["originalFocusedAttributeReads"] = len(focus_reads) == 4 and all(
                x.get("setAttempts") == 0 and x.get("boundOriginalResponder") is True
                and all(x.get(key, {}).get("available") is True for key in ("window", "originalResponder")) for x in focus_reads)
            result["neverOrderedScopeObserved"] = bool(trial.get("observed") is True
                and trial.get("constructAck") is True and trial.get("hideConfirmed") is True and trial.get("closeAck") is True
                and trial.get("externalUnhideConfirmed") is True
                and (out / "exited-preloads.json").is_file()
                and json.loads((out / "exited-preloads.json").read_bytes()).get("confirmed") is True
                and all(len(trial.get(phase, [])) == 2 for phase in ("beforeHide", "afterHide", "afterExternalUnhide", "afterClose"))
                and trial.get("productionAdmission") is False and trial.get("keyEvents") == 0)
            observed = (observed and result["originalFocusedAttributeReads"] and result["neverOrderedScopeObserved"]
                        and focus.get("outcome") == "externalOwnerScopeMeasured"
                        and focus.get("applicationHideReturn", {}).get("confirmed") is True
                        and all(control.get(k) is True for k in ("returned", "otherOrdinaryConfirmed", "homeAfterMoveConfirmed",
                                                                 "orderedOutConfirmed", "orderOutAck", "orderFrontAck"))
                        and all(len(control.get(k, [])) == 2 for k in ("before", "otherOrdinary", "homeAfterMove",
                                                                       "orderedOut", "homeAfterOrderFront"))
                        and control.get("takesApplicationHide") is False)
        elif owner_census:
            focus = engine.get("yellowFocus", {})
            trial = focus.get("ownerSurfaceCensus", {})
            rows = trial.get("samples", [])
            observed = (observed and focus.get("outcome") == "externalOwnerScopeMeasured"
                        and focus.get("applicationHideReturn", {}).get("confirmed") is True
                        and isinstance(trial.get("stableScope"), dict) and stable_owner_scope(rows) == trial["stableScope"]
                        and trial.get("productionAdmission") is False and all(trial.get(key) == 0 for key in
                            ("applicationHideAttempts", "applicationUnhideAttempts", "retirementAttempts", "keyEvents")))
        elif application_hide:
            focus = engine.get("yellowFocus", {})
            trial = focus.get("applicationHide", {})
            observed = (observed and focus.get("applicationHideReturn", {}).get("confirmed") is True
                        and trial.get("observed") is True and trial.get("hideAttempts") == trial.get("unhideAttempts") == 1
                        and trial.get("appHideConfirmed") is True and trial.get("appUnhideConfirmed") is True
                        and trial.get("usedForRetirement") is False and trial.get("explicitExternalActivation") is False
                        and trial.get("visibleFixtureControl") is application_hide_visible and trial.get("ownerCleanupAttempts") == 0
                        and trial.get("beforeHandoffOp14Attempts") == 0 and trial.get("confirmedNoAdmissibleReceiverBeforeHandoff") is True)
            if application_hide_held_peer:
                peer = engine.get("enrolledWindows", [{}, {}])[1]
                rows = [focus.get("heldPeerBeforeYellow", {})]
                for stage in ("before", "afterHide", "afterExternalUnhide"):
                    rows.extend(row.get("heldPeer", {}) for row in trial.get(stage, []))
                rows.extend(row.get("heldPeer", {}) for row in trial.get("hiddenReadbacks", []))
                returned_peer = focus.get("heldPeerReturn", {})
                rows.extend(returned_peer.get(k, {}) for k in ("stillOwnedBeforeReturn", "first", "second"))
                hidden = trial.get("afterHide", [])
                full = trial.get("before", []) + trial.get("afterExternalUnhide", [])
                exact_rosters = (len(full) == 4 and len(hidden) == 2
                                 and all(s.get("owner", {}).get("allOriginalAXWindows") is True for s in full)
                                 and all(s.get("exactOriginalOwnerScope") is True
                                         and (s.get("owner", {}).get("allOriginalAXWindows") is True
                                              or s.get("onlyRetainedPeerOmittedWhileAppHidden") is True
                                              and s["owner"].get("primaryAXOccurrences") == 1
                                              and s["owner"].get("ownerAXCount") == 1
                                              and s["owner"].get("peerAXOccurrences") == 0) for s in hidden))
                observed = (observed and exact_rosters and returned_peer.get("confirmed") is True and trial.get("sameOwnerHeldPeer") is True
                            and focus.get("originalPeerBeforeParking", {}).get("number") == peer.get("number")
                            and len(rows) == 10 + len(trial.get("hiddenReadbacks", []))
                            and all(row.get("verified") is True and row.get("number") == peer.get("number")
                                    and row.get("group") == peer.get("group") and row.get("member") == peer.get("member")
                                    and row.get("lifetime") == peer.get("lifetime") and row.get("hidCounters") == rows[0].get("hidCounters")
                                    for row in rows))
            if external_application_hide:
                observed = (observed and trial.get("externalCalls") is True
                            and type(trial.get("externalHideBoolResult")) is bool and type(trial.get("externalUnhideBoolResult")) is bool
                            and "ownerHideAcknowledged" not in trial and "unhideAcknowledged" not in trial)
            else:
                observed = observed and trial.get("ownerHideAcknowledged") is True and trial.get("unhideAcknowledged") is True
            if trial.get("independentOp14Attempts") == 0:
                observed = (observed and trial.get("keyEvents") == 0 and trial.get("keyboardIsolation") == "UNKNOWN"
                            and (trial.get("outcome") == "originalRemainsMinimizedWithoutNativeFocusAuthority"
                                 and trial.get("nativeFocusGuard") is False or application_hide_visible
                                 and trial.get("outcome") == "systemSelectedAnotherForegroundProcess" or external_application_hide
                                 and trial.get("sourceReactivatedOnUnhide") is True
                                 and trial.get("outcome") in ("externalUnhideReactivatedOriginalWithNativeMinimization",
                                                              "externalUnhideReactivatedOriginalVisibleKey")))
            else:
                observed = (observed and trial.get("independentOp14Attempts") == 1 and trial.get("nativeFocusGuard") is True
                            and len(trial.get("hiddenReadbacks", [])) == 2)
                if application_hide_visible:
                    key = trial.get("independentKeyboard", {})
                    observed = (observed and trial.get("outcome") == "naturallySelectedVisibleFixtureReceivedKey"
                                and trial.get("keyboardIsolation") == "onlyEnrolledVisibleFixtureReceived" and trial.get("keyEvents") == 1
                                and key.get("verified") is True and key.get("appDeliveries") == 1 and key.get("appUnassignedDeliveries") == 0
                                and key.get("receiverWindows") == [engine.get("enrolledWindows", [{}])[0].get("number")])
                else:
                    observed = (observed and trial.get("outcome") == "originalParkedAfterNaturalApplicationHandoff"
                                and trial.get("keyboardIsolation") == "UNKNOWN" and trial.get("keyEvents") == 0)
        if original_dock:
            observed = observed and original_dock_observed(engine.get("yellowFocus", {}).get("originalDockRestore", {}))
        if original_raise:
            observed = observed and original_raise_observed(engine.get("yellowFocus", {}).get("originalRaise", {}))
        if home_then_hide and env.get("NEARPANE_YELLOW_RETAINED_RESPONDER") == "1":
            arm = engine.get("yellowFocus", {}).get("retainedResponder", {})
            source = env.get("NEARPANE_YELLOW_RESPONDER_SOURCE", "originalMinimizedHome")
            baseline = engine.get("yellowFocus", {}).get("homeThenHide", {})
            seal = feedback_capture.document(out / "responder-sealed-input.json")
            observed = observed and retained_responder_observed(arm, baseline, seal, nonce, source)
            result["retainedResponderSource"] = source
            result["retainedResponderOutcome"] = arm.get("outcome")
        elif home_then_hide:
            observed = observed and home_hide_observed(engine.get("yellowFocus", {}).get("homeThenHide", {}))
        result.update(status="OBSERVED" if observed else "INCOMPLETE", engine="NOT_RUN", overall="INCOMPLETE",
                      diagnostic={"ownerSurfaceCensus": "yellow-owner-census", "applicationHideVisible": "yellow-application-hide-visible", "applicationHide": "yellow-application-hide", "freshParkedOwner": "fresh-parked-owner", "freshVisibleResponder": "yellow-fresh-responder", "originalDockRestore": "yellow-dock-identity", "parkedOwner": "yellow-parked-owner", "originalRaise": "yellow-original-raise", "homeThenHide": "yellow-home-hide", "ownerVisibility": "yellow-owner-visibility",
                                  "visibleReceiver": "yellow-visible"}.get(config["yellowHandoffExperiment"], "yellow-focus"),
                      qualificationGranted=False)
    if platform_diagnostic and platform_diagnostic.get("cleanup") is not True:
        result.update(status="UNKNOWN", overall="INCOMPLETE", reason="platformDiagnosticCleanupUnconfirmed")
    if workspace_cleanup and (workspace_cleanup.get("status") != "READY" or workspace_cleanup.get("cleanup") is not True):
        result.update(status="UNKNOWN", overall="INCOMPLETE", reason="ciOwnedWorkspaceCleanupUnconfirmed")
    atomic(out / "summary.json", result)
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output", type=Path, help="new evidence directory")
    p.add_argument("--scope", choices=("source", "runtime", "all"), default="all")
    p.add_argument("--archive", type=Path, help="existing production Rust static archive; built if omitted")
    p.add_argument("--product-host", type=Path, help="reuse a complete Nearpane.app; --scope all builds it automatically when omitted")
    p.add_argument("--product-lifecycle-baseline", action="store_true",
                   help="observe the original three windows without running a separate mechanism test before full Host lifecycle")
    p.add_argument("--product-scenario", choices=("full", "nativeSplitHost", "nativeSplitCancel", "switching", "rapidSelection", "rapidTakeover", "mixedSelection", "naturalSibling", "lastVisibleYellow", "nativeFullscreenControl", "nativeSplitControl", "nativeSplitSeries"), default="full",
                   help="explicit switching measurement only; formal qualification and its exit gate stay unchanged")
    p.add_argument("--fixture-layout", choices=("automatic", "naturalSize"),
                   help="naturalSize preserves strict fixture-frame checks without validating tiling; native split handoff defaults to this isolated rule")
    p.add_argument("--yellow-focus", action="store_true", help="hosted disposable last-window yellow diagnostic only")
    p.add_argument("--parked-owner", action="store_true", help="test the owner visibility setter after sealing exact hidden key delivery")
    p.add_argument("--application-hide-held-peer", action="store_true", help="keep A1 on its original held lease while externally hiding and unhiding the owner of A0")
    p.add_argument("--owner-census", action="store_true", help="measure all WindowServer surfaces of the original owner before any application hide")
    p.add_argument("--external-application-hide", action="store_true", help="use only the external singleton NSRunningApplication hide/unhide calls during measurement")
    p.add_argument("--application-hide-visible", action="store_true", help="leave the pre-yellow enrolled prior app visible during the application hide arm")
    p.add_argument("--application-hide", action="store_true", help="hide only the singleton fixture process, then unhide its own windows without activation")
    p.add_argument("--fresh-parked-owner", action="store_true", help="start a fresh ordinary-HIDE/owner diagnostic without a native minimize or clear")
    p.add_argument("--original-dock", action="store_true", help="measure the public original-window relationship of its Dock miniature before any action")
    p.add_argument("--original-raise", action="store_true", help="measure one original minimized window action only if AXRaise is advertised")
    p.add_argument("--home-then-hide", action="store_true", help="clear the original minimized AX window at home then submit one ordinary HIDE")
    p.add_argument("--owner-visibility", action="store_true", help="measure only the original disposable NSWindow visibility setter after guarded refusal")
    p.add_argument("--visible-receiver", action="store_true", help="select the other scoped visible fixture before one guarded yellow retirement")
    p.add_argument("--canary-focus", choices=("normal", "receiver-delay"),
                   help="one real launch-panel ticket with focus on the retained original fixture")
    p.add_argument("--iterations", type=int, default=3, choices=range(1, 51), metavar="1..50")
    p.add_argument("--no-host-sampling", action="store_true",
                   help="run the unchanged product acceptance without diagnostic Host sampling")
    p.add_argument("--trace-policy", choices=("diagnostic", "production"), default="diagnostic",
                   help="runtime diagnostics only; production removes both opt-in trace variables")
    a = p.parse_args()
    a.fixture_layout = measurement_fixture_layout(a.product_scenario, a.fixture_layout)
    if a.product_scenario == "nativeSplitSeries" and a.scope != "runtime":
        p.error("the native split series requires --scope runtime --iterations 1")
    if a.application_hide_held_peer and (not a.external_application_hide or a.application_hide_visible):
        p.error("--application-hide-held-peer requires --external-application-hide without --application-hide-visible")
    if a.owner_census and (not a.yellow_focus or a.application_hide or a.external_application_hide or a.application_hide_visible):
        p.error("--owner-census requires its own --yellow-focus run")
    if a.external_application_hide and not a.application_hide:
        p.error("--external-application-hide requires --application-hide")
    if a.application_hide_visible and not a.application_hide:
        p.error("--application-hide-visible requires --application-hide")
    if a.application_hide and (not a.yellow_focus or any((a.fresh_parked_owner, a.original_dock, a.original_raise, a.parked_owner, a.home_then_hide, a.owner_visibility, a.visible_receiver))):
        p.error("--application-hide requires its own --yellow-focus run")
    if a.fresh_parked_owner and (not a.yellow_focus or a.original_dock or a.original_raise or a.parked_owner or a.home_then_hide or a.owner_visibility or a.visible_receiver):
        p.error("--fresh-parked-owner requires its own --yellow-focus run")
    if a.original_dock and (not a.yellow_focus or a.original_raise or a.parked_owner or a.home_then_hide or a.owner_visibility or a.visible_receiver):
        p.error("--original-dock requires its own --yellow-focus run")
    if a.parked_owner and (not a.yellow_focus or a.home_then_hide or a.original_raise or a.owner_visibility or a.visible_receiver):
        p.error("--parked-owner requires its own --yellow-focus run")
    if a.original_raise and (not a.yellow_focus or a.home_then_hide or a.owner_visibility or a.visible_receiver):
        p.error("--original-raise requires its own --yellow-focus run")
    if a.home_then_hide and (not a.yellow_focus or a.visible_receiver or a.owner_visibility):
        p.error("--home-then-hide requires its own --yellow-focus run")
    if a.owner_visibility and (not a.yellow_focus or a.visible_receiver):
        p.error("--owner-visibility requires its own --yellow-focus run")
    if a.visible_receiver and not a.yellow_focus:
        p.error("--visible-receiver requires --yellow-focus")
    if a.yellow_focus and (a.scope != "runtime" or a.product_host):
        p.error("--yellow-focus requires --scope runtime without a product Host")
    os.umask(0o077)
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    env.setdefault("NEARPANE_RUN_ID", "independent-" + uuid.uuid4().hex[:12])
    toolchain = select_toolchain(env)
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    summary = {"schema": 1, "revision": revision, "buildRunID": env["NEARPANE_RUN_ID"], "toolchain": toolchain,
               "hostSampling": "disabledByRequest" if a.no_host_sampling else "enabled",
               "productScenario": a.product_scenario, "tracePolicy": a.trace_policy, "fixtureLayout": a.fixture_layout,
               "source": "NOT_RUN", "runtime": "NOT_RUN",
               "candidate": {"status": "SUPPLIED", "completeApp": str(a.product_host)} if a.product_host else {"status": "NOT_RUN"}}
    print("revision", revision, "buildRunID", env["NEARPANE_RUN_ID"], "scope", a.scope, flush=True)
    if platform.system() != "Darwin":
        summary.update(status="BLOCKED", reason="macOSWindowServerRequired")
        atomic(out / "summary.json", summary)
        return 2
    if a.scope in ("source", "all"):
        summary["source"] = source_checks(out / "source", env)
    product_host = a.product_host
    if a.scope == "all" and product_host is None:
        if summary["source"].get("status") == "PASS":
            summary["candidate"], product_host = build_candidate(out / "candidate", env, revision)
        else:
            summary["candidate"] = {"status": "FAIL", "reason": "sourceChecksFailed", "fullBuild": "NOT_RUN"}
    if a.scope in ("runtime", "all"):
        archive = a.archive
        built = None
        if archive is None:
            built = execute(["bash", "scripts/build-window-engine.sh"], out, "build-engine", env)
            if built["status"] == "PASS":
                archive = Path((out / "build-engine.log").read_text().splitlines()[-1])
        if archive and archive.is_file():
            summary["runtime"] = runtime_checks(out / "runtime", env, archive.resolve(), product_host,
                                                  a.iterations, revision, host_sampling=not a.no_host_sampling,
                                                  product_scenario=a.product_scenario, trace_policy=a.trace_policy, yellow_focus=a.yellow_focus,
                                                  visible_receiver=a.visible_receiver, owner_visibility=a.owner_visibility, home_then_hide=a.home_then_hide,
                                                  original_raise=a.original_raise, parked_owner=a.parked_owner, original_dock=a.original_dock,
                                                  fresh_parked_owner=a.fresh_parked_owner, application_hide=a.application_hide, application_hide_visible=a.application_hide_visible,
                                                  external_application_hide=a.external_application_hide,
                                                  application_hide_held_peer=a.application_hide_held_peer, owner_census=a.owner_census,
                                                  product_lifecycle_baseline=a.product_lifecycle_baseline, canary_focus=a.canary_focus,
                                                  fixture_layout=a.fixture_layout)
        else:
            summary["runtime"] = {"status": "FAIL" if built and built["status"] != "PASS" else "BLOCKED",
                                  "reason": "engineArchiveUnavailable"}
    atomic(out / "summary.json", summary)
    print(json.dumps({k: v for k, v in summary.items() if k not in ("runtime", "source")}, indent=2))
    # Preserve blocked/not-run receipts, but a lane that explicitly supplied the
    # product Host cannot be green without a real R4 product result.
    source_failed = isinstance(summary["source"], dict) and summary["source"].get("status") != "PASS"
    candidate_failed = summary["candidate"].get("status") in ("FAIL", "UNKNOWN")
    runtime = summary["runtime"] if isinstance(summary["runtime"], dict) else {}
    runtime_failed = any(runtime.get(key) in ("FAIL", "UNKNOWN") for key in
                         ("status", "engine", "R4ProductPath", "platformForeignMechanism", *SYSTEM_CHECKS))
    if a.canary_focus and (runtime.get("canaryFocus") or {}).get("status") != "OBSERVED":
        runtime_failed = True
    if a.product_lifecycle_baseline and runtime.get("productLifecycleBaseline") != "OBSERVED":
        runtime_failed = True
    if a.scope in ("runtime", "all") and product_host is not None:
        if a.product_scenario in ("nativeSplitHost", "nativeSplitCancel"):
            expected = "NATIVE_SPLIT_CANCEL_OBSERVED" if a.product_scenario == "nativeSplitCancel" else "NATIVE_SPLIT_HOST_OBSERVED"
            runtime_failed |= runtime.get("R4ProductPath") != expected
        elif a.product_scenario == "rapidTakeover":
            runtime_failed |= runtime.get("R4ProductPath") != "RAPID_TAKEOVER_OBSERVED"
        elif a.product_scenario == "lastVisibleYellow":
            runtime_failed |= runtime.get("R4ProductPath") != "LAST_VISIBLE_YELLOW_OBSERVED"
        elif a.product_scenario == "naturalSibling":
            runtime_failed |= runtime.get("R4ProductPath") != "NATURAL_SIBLING_OBSERVED"
        elif a.product_scenario == "mixedSelection":
            runtime_failed |= runtime.get("R4ProductPath") != "MIXED_SELECTION_COMPLETE"
            if env.get("NEARPANE_R4_OBSERVED_IDLE") == "1":
                runtime_failed |= runtime.get("observedIdleResources", {}).get("status") != "OBSERVED"
        elif a.product_scenario == "rapidSelection":
            children = runtime.get("fixtureCleanup", [])
            runtime_failed |= (runtime.get("R4ProductPath") != "RAPID_SELECTION_COMPLETE"
                               or runtime.get("engine") != "PASS" or len(children) != 2
                               or any(child.get("exit") != 0 for child in children))
            if env.get("NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE") == "1":
                runtime_failed |= (runtime.get("productReceipt", {}).get("rapidFirstWindowChange", {}).get("status") != "OBSERVED")
        elif a.product_scenario == "full":
            if not full_run_passed(runtime):
                print("Full R4 incomplete:", {k: runtime.get(k) for k in
                      ("R4ProductPath", "sameProfileRestart", *SYSTEM_CHECKS)
                      if k != "desktopGestures" and runtime.get(k) != "PASS"}, file=sys.stderr)
                runtime_failed = True
        elif runtime.get("R4ProductPath") != "PASS":
            runtime_failed = True
    if a.product_scenario in ("nativeFullscreenControl", "nativeSplitControl", "nativeSplitSeries") and runtime.get(a.product_scenario) != "OBSERVED":
        runtime_failed = True
    if a.yellow_focus and runtime.get("status") != "OBSERVED":
        runtime_failed = True
    return 1 if source_failed or candidate_failed or runtime_failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
