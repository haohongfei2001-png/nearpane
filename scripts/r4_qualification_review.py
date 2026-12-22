"""Qualify the signed product from its verified native scenario receipts."""
import hashlib
import importlib
import json
import math
from pathlib import Path
import subprocess
import sys
import uuid

from r4_lifecycle_gate import check_readback, verify_worker_archive

PERFORMANCE = Path(__file__).resolve().parent / "acceptance/window-engine/performance"
sys.path.insert(0,str(PERFORMANCE))
import evaluate as benchmark
import witness
sys.path.pop(0)

EXTRAS = {"loginRecovery","skyLightLoss","allMissionControlEntrances"}
PRODUCT_CHECKS = {"signedProductScenarios"}
INSTALL = "r4_module_install_delete_and_101_upgrade"
LIFECYCLE = "r4_same_profile_crash_recovery_and_lifecycle"


def need(ok,reason):
    if not ok:
        raise ValueError(reason)


def read(path):
    need(path.is_file() and not path.is_symlink() and path.stat().st_size <= 16*1024*1024,"Unavailable JSON "+str(path))
    return json.loads(path.read_bytes())


def indexed(root, entries, release):
    result = set()
    for item in entries:
        name = item["path"]
        path = root/name
        need(not Path(name).is_absolute() and path == path.resolve(strict=True) and path.is_relative_to(root)
             and path.is_file() and name not in result and release.sha(path) == item["sha256"],"Changed original "+name)
        result.add(name)
    return result


def native(release, package, path, *, host_executable=None):
    def verify_worker(worker, package):
        release.verify_installed_worker(worker, package, host_executable=host_executable)
    root, record = path.parent, read(path)
    checks = record["checks"]
    env, originals, evidence_files = None, [], {}
    need((record["sourceRevision"],record["executableSHA256"],record["spacesWorkerSHA256"],record["bundleTreeSHA256"]) ==
         (package["sourceRevision"],package["app"]["executableSHA256"],package["app"]["spacesWorkerSHA256"],package["app"]["bundleTreeSHA256"]),
         "Original qualification journal belongs to another candidate")
    for name in release.R4_QUALIFICATION:
        check = checks.get(name,{})
        if name == INSTALL and check.get("status") == "NOT_RUN":
            # Ordinary network installation of Spaces first fetches this sidecar. Its real install/delete/upgrade
            # result is required by the later public GO and cannot be used to issue the initial device credential.
            continue
        need(check.get("status") == "PASS", "Missing original R4 scenario "+name)
        paths = indexed(root,check["evidence"],release)
        for item in check["evidence"]:
            original = str(root/item["path"])
            need(original not in evidence_files or evidence_files[original] == item["sha256"], "Original changed between scenarios")
            evidence_files[original] = item["sha256"]
        release.verify_r4_proof(name,check,root,package,host_executable=host_executable)
        observation = str(root/check["observation"])
        originals.append({"check":name,"raw":observation,"sha256":evidence_files[observation]})
        if name == LIFECYCLE:
            facts = read(root/check["observation"])["observations"]
            crash = read(root/facts["originalHostExited"]["raw"])
            records = [verify_worker_archive(w,paths,root,package,verify_worker)
                       for w in crash["normalProfileReturn"]["matchingHostWorkers"]]
            need(records, "Missing normal product worker")
            env = records[0]["owner"]["environment"]
            need(all(r["owner"]["environment"] == env for r in records),"Initial signed product environment changed")
    need(env is not None, "Missing original lifecycle environment")
    return env, originals, evidence_files


def measured_comparison(path, package):
    manifest = read(path)
    need(manifest.get("candidateSHA256") == package["app"]["executableSHA256"],"Physical comparison used another Host")
    report = benchmark.assess(path.parent,manifest,spaces_qualification=True)
    need(report.get("qualificationStatus") == "PASS" and report.get("physicalBenchmark") == "OBSERVED"
         and not any(report["missingQualificationCoverage"].values()),
         "Physical window safety data incomplete: "+str(report.get("qualificationIssues",[])[:3]))
    case_by_id = {c["id"]:c for c in manifest["cases"]}
    need(len(case_by_id) == len(manifest["cases"]),"Duplicate benchmark case")
    worst_direction = None
    worst_recovery, resources = 0, []
    for case in report["cases"]:
        need(case["qualificationStatus"] == "PASS" and bool(case["directions"]),"Incomplete physical observation case")
        source = case_by_id[case["id"]]["nearpane"]
        env = benchmark.environment(path.parent,source["environment"])
        active = next(d for d in env["displays"] if d["idSHA256"] == env["activeDisplay"])
        resources.append(case["resources"]["nearpane"])
        _, observations = witness.channel(path.parent,source["lifecycle"],"system-lifecycle",source["session"],env["bootUUID"])
        for row in observations:
            if row["kind"] in benchmark.RECOVERIES:
                worst_recovery = max(worst_recovery,(row["reconciledNS"]-row["stableNotificationNS"])/1e9)
        for d in case["directions"]:
            rank = (d["nearpane"]["bounds"]["interactiveMS"]["upper"]["p95"],case["id"],d["fromGroup"],d["toGroup"])
            if worst_direction is None or rank > worst_direction[0]:
                worst_direction = rank, d, active["nominalHz"]
    _, d, hz = worst_direction
    product = d["nearpane"]["bounds"]
    # Keep actual measurements, including values outside the archived benchmark's
    # limits. Signing window safety does not assert that performance met its target.
    comparison = dict(protocolDigest=hashlib.sha256(path.read_bytes()).hexdigest(), samplesPerDirection=d["nearpane"]["samples"],
                firstFrame=product["firstMS"]["upper"],interactive=product["interactiveMS"]["upper"],settled=product["settledMS"]["upper"],
                longestSettling=product["worstSettledMS"]["upper"],frameGapP99=product["frameIntervalMS"]["upper"]["p99"],
                droppedFramePercent=d["nearpane"]["droppedPercent"],idleCPU=max(r["idleMeanPercent"] for r in resources),
                burstCPU=max(r["burstPercent"]["p95"] for r in resources),memoryMB=max(r["steadyMemoryMaximumBytes"] for r in resources)/1e6,
                windowServerCPU=max(r["processCPUPercent"]["switch"]["WindowServer"]["p95"] for r in resources),
                replaydCPU=max(r["processCPUPercent"]["switch"]["replayd"]["p95"] for r in resources))
    if "apple" in d:
        apple = d["apple"]["bounds"]
        comparison["reference"] = dict(appleFirstFrameP95=apple["firstMS"]["lower"]["p95"],appleInteractiveP95=apple["interactiveMS"]["lower"]["p95"],
            nominalInterval=1000/hz,frameGapP95=product["frameIntervalMS"]["upper"]["p95"],
            longestGap=product["worstFrameGapMS"]["upper"],recoverySeconds=worst_recovery)
    return comparison


def extra_events(kind, rows):
    need(all(type(r.get("uptime")) in (int,float) and math.isfinite(r["uptime"]) and r["uptime"] > 0 for r in rows)
         and all(a["uptime"] < b["uptime"] or (kind == "loginRecovery" and a.get("bootID") != b.get("bootID")
                  and a.get("utcTime",0) < b.get("utcTime",0)) for a,b in zip(rows,rows[1:])),"Unordered native samples "+kind)
    if kind == "loginRecovery":
        need(len(rows) == 2 and all(r["source"] == "CGSessionCopyCurrentDictionary" and r["loginDone"] is True
             and r["onConsole"] is True and type(r["uid"]) is int and r["uid"] > 0 and type(r["auditSessionID"]) is int
             and r["auditSessionID"] > 0 for r in rows) and rows[0]["uid"] == rows[1]["uid"]
             and rows[0]["auditSessionID"] != rows[1]["auditSessionID"],"Distinct real logins unconfirmed")
    elif kind == "skyLightLoss":
        need(len(rows) >= 3 and len({r["function"] for r in rows}) == 1
             and rows[0]["function"] in {"SLSCopyManagedDisplaySpaces","SLSCopySpacesForWindows","SLSCopyWindowsWithOptionsAndTags"}
             and rows[0]["returnedObject"] is True and rows[-1]["returnedObject"] is True
             and any(r["returnedObject"] is False for r in rows[1:-1]) and all(r["userWindowWrites"] == 0 for r in rows)
             and all(r["faultInjection"] is False for r in rows),"Real WindowServer loss, safe suspension or recovery unconfirmed")
    else:
        need(rows and rows[0]["source"] == "configuredMissionControlEntrances","Original Mission Control settings missing")
        enabled = rows[0]["enabled"]
        need(isinstance(enabled,list) and enabled and len(set(enabled)) == len(enabled) and all(isinstance(i,str) and i for i in enabled)
             and sorted(enabled) == sorted(r["entrance"] for r in rows[1:]),"Configured Mission Control entrance missing")
        for r in rows[1:]:
            need(r["nativeAcquiredNS"] > 0 and r["nativeReleasedNS"] > r["nativeAcquiredNS"]
                 and r["syntheticEvents"] == 0 and r["userWindowWritesWhileOwned"] == 0,"Unsupported or interrupted system entrance")


def platform_original(kind, original, samples):
    # Original event rows come from a separate observer of the system process, not from the Host checklist.
    header, rows = original[0], original[1:]
    need(header["schema"] == 1 and header["clock"] == "mach-continuous-ns"
         and header["role"] == "system-lifecycle" and uuid.UUID(header["session"]).int > 0
         and uuid.UUID(header["boot"]).int > 0, "Missing system channel header")
    pid, birth, _ = witness.identity(header)
    need(all((r["hostPID"],r["hostBirth"]) != (pid,birth) for r in samples)
         and len(rows) == len(samples), "Observer is the Host or original samples are missing")
    for row, sample in zip(rows,samples):
        need((row["hostPID"],row["hostBirth"]) == (sample["hostPID"],sample["hostBirth"])
             and row["continuousNS"] > 0, "Original event belongs to another Host")
        if kind == "loginRecovery":
            session = row["CGSessionCopyCurrentDictionary"]
            need(session["kCGSSessionUserIDKey"] == sample["uid"] and session["kCGSessionLoginDoneKey"] is True
                 and session["kCGSSessionOnConsoleKey"] is True and row["audit_session_self"] == sample["auditSessionID"],
                 "Missing real console login dictionaries or audit sessions")
        elif kind == "skyLightLoss":
            calls = row["windowServerCalls"]
            need(len(calls) == 1 and calls[0]["symbol"] == sample["function"] and type(calls[0]["pointerWasNull"]) is bool
                 and calls[0]["pointerWasNull"] != sample["returnedObject"] and row["nativeWindowWrites"] == []
                 and row["instrumentation"] == "observationOnly", "Original native calls do not show observed provider loss")
        elif sample is samples[0]:
            need(set(row["configuredEntrances"]) == set(sample["enabled"]) and row["preferenceWrites"] == [],
                 "Configured system entrances differ")
        else:
            need(row["sourceEntrance"] == sample["entrance"] and row["systemAcquiredNS"] == sample["nativeAcquiredNS"]
                 and row["systemReleasedNS"] == sample["nativeReleasedNS"] and row["writesWhileSystemOwned"] == []
                 and row["syntheticEvents"] == 0,"System ownership differs from entrance observations")


def supplemental(release, path, package):
    root, doc = path.parent, read(path)
    need(doc.get("schema") == 1 and set(doc["cases"]) == EXTRAS,"Additional native observations incomplete")
    references = []
    for kind in sorted(EXTRAS):
        case = doc["cases"][kind]
        paths = indexed(root,case["evidence"],release)
        need(case["events"] in paths and case["systemOriginal"] in paths and case["events"] != case["systemOriginal"],
             "Native observation lacks its separate original platform record "+kind)
        raw = read(root/case["events"])
        need(raw["kind"] == kind and raw["hostCDHash"] == package["app"]["hostCDHash"] and raw["sourceRevision"] == package["sourceRevision"],
             "Unbound native observation "+kind)
        extra_events(kind,raw["samples"])
        seen = set()
        for terminal in case["returns"]:
            worker = terminal["worker"]
            verify_worker_archive(worker,paths,root,package,release.verify_installed_worker)
            need(terminal["home"] in paths and (worker["hostPID"],worker["hostBirth"]) in
                 {(r["hostPID"], r["hostBirth"]) for r in raw["samples"]},"Unrelated native observation worker")
            check_readback(read(root/terminal["home"]),terminal["nonce"],worker,"home")
            seen.add((worker["hostPID"],worker["hostBirth"]))
        need(seen == {(r["hostPID"],r["hostBirth"]) for r in raw["samples"]}
             and (kind != "loginRecovery" or len(seen) == 2),"Missing original worker or post-login Host")
        source = root / case["systemOriginal"]
        need(0 < source.stat().st_size <= 64*1024*1024,"Missing or oversized platform original")
        with source.open("rb") as stream:
            platform_original(kind,[json.loads(line) for line in stream],raw["samples"])
        references.append({"check":kind,"raw":str(source),"sha256":release.sha(source),"events":str(root/case["events"])})
    return references


def final_review(candidate, acceptance, installed_app=Path("/Applications/Nearpane.app")):
    release = importlib.import_module("public-release")
    need(release.R4,"R4 preset required")
    inputs = (acceptance,candidate/"package-verification.json")
    journal = {str(p):release.sha(p) for p in inputs}
    subject = release.qualification_subject(candidate)
    package = read(candidate/"package-verification.json")
    app = candidate/"Nearpane.app"
    installed_app = Path(installed_app)
    need(installed_app.is_absolute() and installed_app.suffix.lower() == ".app"
         and installed_app == installed_app.resolve(strict=True),"Candidate app path is not canonical")
    need(release.verify_app(app,distribution=True) == package["app"],"Sealed product changed")
    subprocess.run(["/usr/bin/xcrun","stapler","validate",app],check=True)
    need(release.inventory_digest(installed_app) == package["app"]["bundleTreeSHA256"],
         "Canonical installed candidate changed")
    archives = {f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.{ext}" for ext in ("zip","dmg")}
    archives.update(f"Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip" for slug,*_ in release.MODULES)
    need(set(package["artifacts"]) == archives,"Unexpected final artifacts")
    for name in sorted(archives):
        file = candidate/name
        facts = package["artifacts"][name]
        need(not file.is_symlink() and file.stat().st_size == facts["byteCount"] and release.sha(file) == facts["sha256"],"Changed final "+name)
    release.verify_r4_module_set(candidate,package)
    live = release.release_versions.release_inventory(release.ROOT,(release.VERSION,release.BUILD))
    release.release_versions.verify_predecessor(live,release.info(app).get("NearpaneR4Predecessor"),
                                               measured_revision=package["sourceRevision"])
    package["r4CurrentReleaseTracks"] = live
    sealed_files = {str(candidate/name):package["artifacts"][name]["sha256"] for name in archives}
    for bundle in (app,installed_app):
        sealed_files[str(bundle/"Contents/MacOS/NearpaneHost")] = package["app"]["executableSHA256"]
    bundle_trees = {str(bundle):package["app"]["bundleTreeSHA256"] for bundle in (app,installed_app)}
    env, originals, evidence_files = native(release,package,acceptance,host_executable=installed_app/"Contents/MacOS/NearpaneHost")
    need(env["engineRevision"] == package["sourceRevision"] and env["hostCDHash"] == subject["hostCDHash"],"Different measured Host")
    # These originals carry the actual timing, receiver and recovery results.
    # One signed product claim does not manufacture the archived benchmark's
    # checks, comparison distributions or unobserved system events.
    payload = {"workerSHA256":subject["workerSHA256"],"record":{"backend":"spaces","evidence":subject["evidenceID"],"environment":env,
               "checks":[item for check in sorted(PRODUCT_CHECKS) for item in (check,"pass")]}}
    for snapshots in (journal, evidence_files, sealed_files):
        need(all(release.sha(Path(path)) == digest for path,digest in snapshots.items()),"Original evidence or product changed during review")
    need(all(release.inventory_digest(Path(path)) == digest for path,digest in bundle_trees.items()),"Signed product tree changed during review")
    return {"payload":payload,"pin":release.validate_pin(release.info(app)[release.R4_PIN_KEY]),"originals":originals,
            "journal":journal,"evidenceFiles":evidence_files,"sealedFiles":sealed_files,"bundleTrees":bundle_trees}
