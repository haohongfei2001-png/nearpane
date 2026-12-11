"""Replay indexed, original Host/worker runs for R4 release qualification."""
import hashlib
import json
import math
from pathlib import Path
import sys
import uuid

from r4_lifecycle_gate import supported_system_build

# Use the same physical-read and presented-frame semantics as the runner.
sys.path.insert(0, str(Path(__file__).resolve().parent / "acceptance/independent-stage"))
import feedback_capture
import last_visible_yellow
import mixed_measurement
import natural_sibling
import operator_desktops
import rapid_takeover
import selection_timing
sys.path.pop(0)

YELLOW = "r4_last_window_yellow_and_safe_input"
SELECTION = "r4_selection_timing_and_rapid_inputs"
TIMING = {
    "feedbackPresentedMS": "feedbackPresented", "firstWindowChangeMS": "firstWindowChangeObserved",
    "wholeGroupUsableMS": "targetGroupUsableObserved", "physicalConfirmationMS": "completePhysicalConfirmation",
    "transactionEndedMS": "transactionTaskFinished", "retainedActivityEndedMS": "retainedActivityFinished",
    "actualInputQueueMS": "inputQueueWait",
}
STATUS = {"naturalSibling": "NATURAL_SIBLING_HOST_RETURNED", "lastVisibleYellow": "LAST_VISIBLE_HOST_RETURNED", "mixedSelection": "MIXED_SELECTION_HOST_RETURNED",
          "rapidTakeover": "RAPID_TAKEOVER_HOST_RETURNED"}
HOME_READ = {"lastVisibleYellow": "yellow-home-and-worker", "mixedSelection": "operator-home-and-worker",
             "rapidTakeover": "rapid-home-and-worker-exit"}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def identity(row):
    return tuple(row[k] for k in ("pid", "birth", "number"))


class Runtime:
    def __init__(self, scenario, raw, root, paths, package, verify_installed_worker):
        raw = Path(raw)
        need(raw.name == "summary.json", "Expected original runtime summary.json")
        self.root, self.directory, self.paths = Path(root), raw.parent, paths
        summary = self.read("summary.json")
        self.engine = self.read("engine-result.json")
        self.product = product = self.read("product/product-result.json")
        self.config = config = self.read("product/config.json")
        process = self.read("product.json")
        target = self.engine["targetEnvironment"]
        need(target["sipEnabled"] is True and supported_system_build(target["kernelBuild"])
             and package["app"].get("stageEngineABI") == 1,
             "Original engine observation was not on a supported target OS/ABI with SIP enabled")
        self.nonce = product["nonce"]
        uuid.UUID(self.nonce)
        original = self.engine["enrolledWindows"]
        self.originals = {identity(r) for r in original}
        need(len(self.originals) == len(original) == 3 and len({i[0] for i in self.originals}) == 2
             and all(all(type(v) is int and v > 0 for v in i) for i in self.originals)
             and self.originals == {(f["pid"], f["birth"], w["number"]) for f in config["fixtures"] for w in f["windows"]},
             "Controller and Host enrolled different original fixture windows")
        receipt = summary["productReceipt"]
        need(summary["productScenario"] == config["productScenario"] == product["productScenario"] == scenario
             and self.nonce == config["nonce"] == self.engine["nonce"]
             and product["profile"] == config["profile"] and product["purpose"] == "product"
             and process["exit"] == 0 and process["stderr"] == "product.stderr.log"
             and product["status"] == STATUS[scenario] and product["cleanup"] is True
             and product["foreignWindowReadback"] is True and product["stageWindowShutdown"]["released"] is True
             and summary["engineReceipt"]["enrolledWindows"] == original and summary["engineReceipt"]["nonce"] == self.nonce
             and all(receipt.get(k) == v for k, v in product.items()), "Original Host process, scenario or session disagrees")
        self.trace = self.path("product.stderr.log")
        cleanup = self.read("fixture-cleanup.json")
        need(cleanup == summary["fixtureCleanup"] and len(cleanup) == 2
             and all(r.get("command") == "ownedWindowQuit" and r.get("exit") == 0 for r in cleanup),
             "Original two fixture processes did not finish normally")
        workspace = summary.get("ciWorkspacePreparation") or {}
        if workspace.get("status") != "NOT_RUN" or summary.get("ciWorkspaceCleanup") is not None:
            prepared = self.read("ci-workspace-prepare-receipt.json")
            returned = self.read("ci-workspace-cleanup-receipt.json")
            need(summary["ciWorkspacePreparation"] == prepared and summary["ciWorkspaceCleanup"] == returned
                 and returned["status"] == "READY" and returned["cleanup"] is True
                 and returned["current"] == returned["originalCurrent"] == prepared["originalCurrent"]
                 and prepared["created"] == returned["created"] and returned["phase"] == "cleaned",
                 "Created acceptance desktop was not returned")
        if scenario == "rapidTakeover" and workspace.get("status") == "NOT_RUN":
            returned = self.read("operator-rapid-return.json")
            binding = config["operatorRapid"]
            need(returned == summary["operatorRapidReturn"] and returned["nonce"] == self.nonce == binding["nonce"]
                 and returned["hardwareUnchanged"] is True and len(returned["emptyReads"]) == 2
                 and returned["cohort"]["pair"] == binding["pair"] and returned["cohort"]["home"] == binding["home"],
                 "Physical rapid input or borrowed desktop return was not confirmed")
            ids = [item["id"] for item in binding["pair"]]
            opening, closing = returned["emptyReads"]
            need(opening["uptime"] < closing["uptime"] and all(
                r["stageManagerPreference"] == 0 and r["desktop"]["current"] == binding["home"]
                and r["desktop"]["display"] == binding["display"] and operator_desktops.empty_pair(r, opening["desktop"], ids)
                for r in (opening, closing)), "Physical rapid desk or its bystanders changed")
        self.profile = receipt["operatorProfileReturn" if scenario == "mixedSelection" else "originalProfileReturn"]
        from r4_lifecycle_gate import verify_worker_archive
        workers = self.profile["workers"]
        need(self.profile["confirmed"] is True and self.profile["failures"] == [] and len(self.profile["ledgers"]) == 1
             and workers, "Missing original worker or ledger return")
        # A qualified run may close multiple generations. Check every one and
        # join the relevant retirement/takeover to its actual owning worker.
        measured_machine = None
        for worker in workers:
            need((worker["hostPID"], worker["hostBirth"]) == (product["hostPID"], product["hostBirth"]),
                 "Worker receipt belongs to another Host")
            archive = [self.path("product/" + worker[key]) for key in ("path", "diagnostic")]
            local = {str(p.relative_to(self.root)) for p in archive}
            record = verify_worker_archive(worker, local, self.root, package, verify_installed_worker,
                                           grant_paths=self.paths, nonce=self.nonce, phase="product", windows=self.originals)
            environment = record["owner"]["environment"]
            need(isinstance(environment["hardware"], str) and bool(environment["hardware"].strip())
                 and environment["osBuild"] == target["kernelBuild"]
                 and environment["sipEnabled"] is True
                 and {"accessibility", "screenCapture"} <= set(environment["permissions"]),
                 "Installed Host did not observe the qualified physical environment and permissions")
            machine = environment["hardware"], environment["osBuild"]
            need(measured_machine is None or machine == measured_machine,
                 "Original worker machine changed within the physical session")
            measured_machine = machine
        if scenario != "naturalSibling":
            need(self.profile["matchingHostWorkers"] == workers, "An original worker was omitted")
        if scenario == "mixedSelection":
            self.worker = workers[0]
        else:
            generation = str(uuid.UUID(product[scenario]["ownerGeneration"]))
            original = [w for w in workers if Path(w["path"]).name == "spaces-lifecycle-" + generation + ".json"]
            need(len(original) == 1, "Ambiguous original worker generation")
            self.worker = original[0]
        ledger = self.profile["ledgers"][0]
        path = self.path("product/" + ledger["path"])
        need(path.name == "stage-visibility-v1.json" and hashlib.sha256(path.read_bytes()).hexdigest() == ledger["sha256"],
             "Original visibility ledger changed")
        state = json.loads(path.read_bytes())
        need(state["version"] == 1 and state["owned"] == [] and all(not state.get(k) for k in
             ("owner", "pending", "activeScopes", "releases")), "Original visibility ledger still owns windows")
        if scenario == "naturalSibling":
            self.check_home("sibling-original-home")
        else:
            for index, worker in enumerate(workers):
                self.check_home(f"{HOME_READ[scenario]}-{index}", worker)
        self.check_presses()
        check_physical_deadlines(product)

    def path(self, name):
        relative = self.directory / name
        need(not relative.is_absolute() and ".." not in relative.parts and str(relative) in self.paths,
             "Missing indexed original recording: " + str(relative))
        return self.root / relative

    def read(self, name):
        return json.loads(self.path(name).read_bytes())

    def check_home(self, name, worker=None):
        request = self.read("product/" + name + "-config.json")
        read = self.read("product/" + name + ".json")
        original = self.engine["originalSpaceInventory"]
        topology = self.engine["originalManagedDesktopTopology"]
        home = self.engine["ordinaryHome"]
        requested = [(r["pid"], r["birth"], r["number"], r["frame"], r["executable"]) for r in request["windows"]]
        baseline = [(r["pid"], r["birth"], r["number"], r["frame"], r["executable"]) for r in self.engine["enrolledWindows"]]
        need(request["nonce"] == read["nonce"] == self.nonce and sorted(requested) == sorted(baseline)
             and request["originalSpaceInventory"] == original and home in original and original
             and request["originalManagedDesktopTopology"] == topology and isinstance(topology, list) and topology
             and request.get("worker") == ({k: worker[key] for k, key in
                 (("pid", "pid"), ("birth", "birth"), ("executable", "workerExecutable"))} if worker else None)
             and read["mode"] == "home" and read["windowWrites"] == 0 and read["cleanup"] is True
             and read["status"] == "INDEPENDENT_READBACK_PASS", "Independent home/worker reader is unbound")
        from r4_lifecycle_gate import check_managed_return, check_readback, twice
        if worker:
            check_readback(read, self.nonce, worker, "home", managed_topology=topology)
        frames = {identity(r): r["frame"] for r in self.engine["enrolledWindows"]}
        for obs in twice(read["observations"]):
            check_managed_return(obs, topology)
            windows = obs["windows"]
            need(obs["verified"] is True and obs["hostUnchanged"] is True
                 and obs["originalInventoryRestored"] is (sorted(obs["observedSpaceInventory"]) == sorted(original))
                 and len(windows) == 3 and {identity(w) for w in windows} == self.originals,
                 "An original window or desktop has not returned")
            for w in windows:
                actual, frame = w["observedFrame"], frames[identity(w)]
                need(w["verified"] is True and w["identityMatches"] is True and w["geometryPreserved"] is True
                     and w["expectedFrame"] == frame and len(actual) == len(frame) == 4
                     and all(type(n) in (int, float) and math.isfinite(n) and abs(n - expected) <= 1
                             for n, expected in zip(actual, frame))
                     and w["spaceContainsWindow"] is True and w["windowSpaceCount"] == 1 and w["onScreen"] == 1
                     and w["windowSpace"] == w["expectedSpace"] == home, "Original frame, visibility or membership changed")

    def check_presses(self):
        # Frame replay opens these same files by glob. Every request/result it
        # can consume must have been indexed, with exactly one per actual press.
        folder = self.root / self.directory / "product"
        events = [e for e in self.product["events"] if e.get("phase") == "R4AccessibilityButton"]
        by_time = {e["inputUptime"]: e for e in events}
        need(len(events) == len(by_time) == self.product["actualR4Inputs"], "Incomplete original AX presses")
        for file in folder.glob("r4-press-*.request.json"):
            req = self.read("product/" + file.name)
            result = file.name.replace(".request.json", ".result.json")
            res = self.read("product/" + result)
            stamp = req["host"]
            event = by_time.pop(res["inputUptime"], None)
            need(event is not None and event["route"] == "externalAXPress" and res["issued"] is True
                 and res["status"] == "ISSUED" and res["directEngineInvocation"] is False and res["axError"] == 0
                 and req["nonce"] == res["nonce"] == self.nonce and Path(req["result"]).name == result
                 and (stamp["pid"], stamp["birth"], stamp["executable"]) == (
                     self.worker["hostPID"], self.worker["hostBirth"], self.worker["hostExecutable"])
                 and res["selectedIdentifier"] == event["selectedIdentifier"] == res["prePress"]["identifier"]
                 and res["selectedIdentifier"] in req["identifiers"] and all(res["prePress"].get(k) is True for k in
                     ("sameOriginalElement", "sameRetainedPanel", "ownerMatches", "insidePanel")),
                 "Press receipt belongs to another panel, input or Host")
        need(not by_time, "Missing original external AXPress receipts")


def check_physical_deadlines(product):
    events = product["events"]
    presses = {e["selection"]: e for e in events if e.get("phase") == "R4AccessibilityButton"}
    for row in events:
        phase = row.get("phase")
        if phase not in ("R4SwitchConfirmed", "R4SelectionSettled"):
            continue
        source = presses[row["selection"]]
        start, deadline = source["inputUptime"], source["physicalDeadlineUptime"]
        need(row["step"] == source["step"] and row["window"] == source["window"]
             and all(selection_timing.number(t) for t in (start, deadline))
             and deadline == start + 8, "Wrong original input or physical deadline")
        if phase == "R4SwitchConfirmed":
            reads = row["observations"]
            need(len(reads) == 2 and start <= reads[0]["readStart"] < reads[0]["readEnd"] <=
                 reads[1]["readStart"] < reads[1]["readEnd"] < deadline,
                 "Double read was outside the original input deadline")
        else:
            need(start + row["pressToSettlementMS"] / 1000 < row["originalDeadlineUptime"]
                 and row["originalDeadlineUptime"] == start + 8, "Renewed or expired retained task settlement")


def rapid_queue(run):
    proof = rapid_takeover.takeover_proof(run.product, run.engine, run.trace, run.profile)
    need(proof["confirmed"] is True, "Rapid input overlap, pending ownership, final focus or takeover was not observed")
    trace = list(selection_timing.read_navigation_trace(run.trace))
    waits = []
    previous = None
    for choice in run.product["rapidSelection"]["choices"]:
        job = [r for r in trace if r.get("job") == choice["job"]]
        phases = {}
        for phase in ("navigation-selection-accepted", "navigation-dequeue", "navigation-user-activity-end", "navigation-job-finished"):
            hits = [r for r in job if r["phase"] == phase and r.get("event") == "independentStageProduct"]
            need(len(hits) == 1, "Missing or ambiguous original navigation phase")
            phases[phase] = hits[0]
        accepted, dequeue, ended, finished = phases.values()
        need(accepted["epoch"] == dequeue["epoch"] == finished["epoch"] == choice["epoch"]
             and accepted["precedingJob"] == choice["precedingJob"] and finished["successful"] is choice["successful"]
             and choice["inputUptime"] <= accepted["uptime"] <= dequeue["uptime"] <= ended["uptime"] <= finished["uptime"],
             "Rapid job belonged to another epoch or lacks ordered queue evidence")
        if previous is not None:
            need(previous[0]["uptime"] <= choice["inputUptime"] <= accepted["uptime"] < previous[1]["uptime"]
                 and previous[2]["uptime"] <= dequeue["uptime"] and accepted["running"] is True,
                 "Original trace does not show this input waiting for its active predecessor")
        previous = dequeue, ended, finished
        waits.append((dequeue["uptime"] - accepted["uptime"]) * 1000)
    return waits


def measured_values(mixed, rapid_waits):
    need(mixed["status"] == "OBSERVATIONS_RECORDED" and {r["kind"] for r in mixed["samples"]} == {"singleton", "pair", "member"},
         "Actual mixed-group observations are incomplete")
    values = {k: [] for k in TIMING}
    presented = set()
    for row in mixed["samples"]:
        for field, key in TIMING.items():
            value = row["metrics"][key]["durationMS"]
            if value is None and (key == "feedbackPresented" or (key == "firstWindowChangeObserved" and row["kind"] == "member")):
                continue
            need(selection_timing.number(value), "Missing physical metric " + key)
            values[field].append(value)
            if key == "feedbackPresented":
                presented.add(row["kind"])
    need({"singleton", "pair"} <= presented, "Missing actually presented singleton or paired feedback")
    # Report measured queue waits in mixed-input order, then the three
    # physically issued rapid inputs, including those blocked by a prior job.
    values["actualInputQueueMS"].extend(rapid_waits)
    return values


def last_window(run):
    report, proof = run.product, run.product["lastVisibleYellow"]
    ticket = last_visible_yellow.ticket_proof(report, run.trace)
    need(ticket["confirmed"] and report["actualR4Inputs"] == 2 and report["yellowButtonRouting"] == "PASS",
         "Original native notice, op14, readback, two hidden observations or restore missing")
    original = proof["enrolled"][0]
    need({(r["pid"], r["birth"], r["window"]) for r in proof["enrolled"]} == run.originals
         and Path(run.worker["path"]).name == "spaces-lifecycle-" + str(uuid.UUID(proof["ownerGeneration"])) + ".json",
         "Yellow retirement belongs to another worker generation or fixture")
    endpoints = set()
    for end in ticket["independentPostEnds"]:
        current, = [row for row in proof["samples"] if row["end"] == end]
        for k in ("ownerContextOpen", "ownerContextClose"):
            context = current[k]
            endpoint = (context["frontPID"], context["frontBirth"])
            need(all(type(n) is int and n > 0 for n in endpoint) and endpoint[0] != original["pid"]
                 and (context["frontIsFinder"] is True or endpoint in {i[:2] for i in run.originals})
                 and ((context["ownerFocusAXError"] == -25212 and context["ownerFocusWindow"] is None)
                      or (context["ownerFocusAXError"] == 0 and context["originalReceiver"] is True
                          and (original["pid"], original["birth"], context["ownerFocusWindow"]) in run.originals)),
                 "Hidden app still owns input or the natural frontend is unknown")
            endpoints.add(endpoint)
        need(all(current["fixture"][key] is False for key in ("active", "a0Key", "a1Key")),
             "Original fixture still has a key window while hidden")
    need(len(endpoints) == 1, "The two original physical reads disagree on the natural input endpoint")
    check_restore_focus(run, original)
    restore, = [r for r in report["events"] if r.get("phase") == "R4SelectionSettled" and r.get("step") == "yellowButtonRestore"]
    need(restore["window"] == original["window"] and restore["group"] == original["group"]
         and restore["selectedMember"] == original["member"] and all(restore[k] is True for k in
             ("exactMember", "verifiedActive", "sameSelection", "sameOwnershipEpoch", "activityFinished")),
         "Original member was not restored")


def check_restore_focus(run, original):
    events = run.product["events"]
    press, = [e for e in events if e.get("phase") == "R4AccessibilityButton" and e.get("step") == "yellowButtonRestore"]
    matches = [e for e in events if e.get("selection") == press["selection"] and e.get("step") == press["step"]]
    settled, = [e for e in matches if e["phase"] == "R4SwitchConfirmed"]
    reads = settled["observations"]
    need(len(reads) == 2, "Incomplete original restore reads")
    for read in reads:
        witness, = [e["observation"] for e in matches if e["phase"] == "R4PhysicalPoll"
                    and all(e["observation"].get(k) == read[k] for k in ("readStart", "readEnd", "windows"))]
        windows, focus = read["windows"], witness["focus"]
        need(witness["verified"] is True and focus["verified"] is True and focus["focusedWindowRead"] == 0
             and focus["frontPIDBefore"] == focus["frontPID"] == original["pid"]
             and focus["focusedWindow"] == original["window"] and len(windows) == 3
             and {(w["pid"], w["number"]) for w in windows} == {(p, n) for p, _, n in run.originals}
             and all(w["framePreserved"] is True and w["visibilityMatched"] is True and w["home"] == original["home"]
                     and w["onScreen"] is (w["number"] == original["window"])
                     and (w["home"] == w["space"]) == w["onScreen"] for w in windows),
             "Restored original focus, group visibility or window geometry was not read twice")


def visible_keyboard(run):
    source = run.product["naturalSibling"]
    ticket = natural_sibling.ticket_proof(run.product, run.trace)
    worker = natural_sibling.worker_focus_proof(run.product, ticket, run.path("product/" + run.worker["diagnostic"]))
    need(ticket["confirmed"] and worker["confirmed"], "Missing original visible sibling ticket or worker focus")
    check_keyboard_counts(source, run.nonce, run.originals, ticket["postReadbacks"][-1])


def check_keyboard_counts(source, nonce, originals, post_end):
    key = source["siblingInput"]
    before, after = key["before"], key["after"]
    count, next_count = before["fixture"], after["fixture"]
    source_identity = source["beforeYellow"]
    need(key["confirmed"] is True and key["sent"] is True and key["bystanderUnaffected"] is True
         and post_end <= before["start"] < before["end"] <= key["posted"] < after["end"]
         and count["uptime"] <= key["posted"] < next_count["uptime"]
         and count["marker"] == next_count["marker"] == (0x4E50000000000000 | int(nonce[:8], 16))
         and source["a0"] != source["a1"]
         and all((source_identity["pid"], source_identity["birth"], n) in originals for n in (source["a0"], source["a1"])),
         "Missing nonce-bound post-retirement F18 from the enrolled visible receiver")
    for obs in (before, after):
        need(obs["pid"] == source_identity["pid"] and obs["birth"] == source_identity["birth"]
             and obs["removedFromDock"] is True and obs["frontOpen"] == obs["frontClose"] == source["a1"]
             and obs["a0AXMin"] is False and obs["a0HomeListed"] is False and obs["a0Spaces"] == [source["hiddenSpace"]]
             and obs["fixture"]["active"] is True and obs["fixture"]["a1Key"] is True and obs["fixture"]["a0Key"] is False,
             "F18 was not bracketed by the same visible A1 and hidden A0")
    for field, delta in (("appCount", 1), ("a0Count", 0), ("a1Count", 1), ("unassignedCount", 0), ("command", 0)):
        a, b = count[field], next_count[field]
        need(type(a) is int and type(b) is int and a >= 0 and b-a == delta, "Wrong F18 window or application delivery")


def verify_runtime_evidence(name, data, root, paths, package, verify_installed_worker):
    """Verify per-arm original summaries and their previously SHA-indexed siblings.

    Yellow uses lastVisibleYellow for nativeYellow, sameMemberRestored and
    windowsReturned. hiddenInputIsolated uses naturalSibling for its positive
    F18 and untouched hidden source. The no-sibling endpoint is read without
    sending input to Finder. Each requires its own complete installed Host run.

    Selection uses mixedSelection for feedbackFrame, targetGroupAvailable and
    physicalConfirmation. The other five facts use one rapidTakeover run.
    Report the seven timing arrays in original mixed input order, omitting
    unobserved presentation and focus-only window changes. Append the three
    directly observed rapid queue waits to actualInputQueueMS.
    """
    facts = data["observations"]

    def runtime(scenario, *claims):
        files = {facts[k]["raw"] for k in claims}
        need(len(files) == 1, "Original observations for one scenario came from different sessions")
        return Runtime(scenario, files.pop(), root, paths, package, verify_installed_worker)

    try:
        if name == YELLOW:
            last = runtime("lastVisibleYellow", "nativeYellow", "sameMemberRestored", "windowsReturned")
            last_window(last)
            sibling = runtime("naturalSibling", "hiddenInputIsolated")
            need(sibling.nonce != last.nonce, "Distinct yellow arms cannot share a fixture nonce")
            visible_keyboard(sibling)
        elif name == SELECTION:
            mixed = runtime("mixedSelection", "feedbackFrame", "targetGroupAvailable", "physicalConfirmation")
            rapid = runtime("rapidTakeover", "finalC", "supersededTask", "olderCompletionKeptNewPending", "queuedInput", "takeoverCleanup")
            need(mixed.nonce != rapid.nonce, "Distinct selection arms cannot share a fixture nonce")
            mixed.path("product/feedback-frames.jsonl")
            timing = selection_timing.summarize(mixed.product, selection_timing.read_navigation_trace(mixed.trace),
                                                 feedback_capture.read(mixed.root / mixed.directory / "product"))
            cycles = mixed.config["iterations"]
            need(type(cycles) is int and 1 <= cycles <= 50, "Invalid mixed cohort size")
            proof = mixed_measurement.summarize_mixed(mixed.product, timing, mixed.engine, cycles)
            expected = measured_values(proof, rapid_queue(rapid))
            for field, values in expected.items():
                actual = data["measurements"][field]
                need(type(actual) is list and all(selection_timing.number(v) for v in actual) and actual == values,
                     "Reported durations differ from original raw observations: " + field)
        else:
            raise ValueError("Unsupported R4 runtime scenario")
    except (KeyError, TypeError, IndexError, OSError, AttributeError) as error:
        raise ValueError("Incomplete R4 runtime evidence: " + str(error)) from error
