"""Independent supervisor for one signed, candidate-specific first fixture session."""
import json
import os
import time
import uuid

WORKER = "Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def subject(release, installed, candidate, profile, image):
    pin = release.qualification_subject(candidate)
    require(profile.is_absolute() and profile == profile.resolve(strict=True) and profile.is_dir() and
            not (profile / "r4-first-fixture-session.json").exists(), "freshStagedR4ProfileRequired")
    staged = json.loads((profile / "qualification-stage.json").read_bytes())
    require(staged.get("status") == "FIXTURE_STAGED" and staged.get("candidateProfile") == str(profile)
            and staged.get("qualificationGranted") is False and all(staged.get(k) == v for k, v in pin.items()),
            "stagedProfileOrCandidateMismatch")
    sealed = json.loads((candidate / "package-verification.json").read_bytes())
    require(image.get("sourceState") == "clean" and image.get("source") == sealed["sourceRevision"]
            and image.get("Identifier") == release.HOST_ID and image.get("CDHash") == pin["hostCDHash"]
            and image.get("build") == str(release.BUILD) and image.get("version") == release.VERSION
            and image.get("engineABI") == 1 and image.get("multipleInstancesProhibited") is True
            and release.inventory_digest(installed) == sealed["app"]["bundleTreeSHA256"],
            "canonicalHostDiffersFromSignedCandidate")
    release.bundle_signature(installed, release.HOST_ID, distribution=True)
    worker = profile / WORKER
    require(release.sha(worker) == pin["workerSHA256"] and release.arm64_cdhash(worker) == staged["workerCDHash"],
            "stagedWorkerIdentityMismatch")
    return dict(pin, sourceRevision=sealed["sourceRevision"], bundleTreeSHA256=release.inventory_digest(installed),
                executableSHA256=release.sha(installed / "Contents/MacOS/NearpaneHost"), measuredWorkerSHA256=release.sha(worker),
                workerCDHash=staged["workerCDHash"])


def approve(scope, directory, output, nonce, launch, subject, profile, reviewed):
    request, _ = scope.response(directory, "r4-fixture-request.json", 12)
    info = profile.stat()
    expected = dict(purpose="nearpane.r4.signed-fixture-round-trip.v1", evidenceID=subject["evidenceID"].upper(),
                    challenge=nonce.upper(), hostCDHash=subject["hostCDHash"], hostPID=launch["pid"],
                    hostBirth=launch["birth"], sourceRevision=subject["sourceRevision"], workerSHA256=subject["workerSHA256"],
                    profile=str(profile), profileDevice=info.st_dev, profileInode=info.st_ino,
                    fixtureCDHash=reviewed["OWNER"], bystanderCDHash=reviewed["BYSTANDER"])
    require(request == expected, "candidateLiveSubjectOrEnrolledFixtureChanged")
    scope.publish(output, "r4-fixture-request.json", scope.read_private(directory / "r4-fixture-request.json", 4096))
    # An independent authority signs these exact bytes for the live PID/birth.
    # The reusable qualification key never enters the supervisor or the Host.
    signature = output / "r4-fixture-signature.der"
    until = time.monotonic() + 165
    while not signature.exists() and time.monotonic() < until:
        time.sleep(.2)
    require(signature.exists(), "liveFixtureApprovalNotReceived")
    scope.publish(directory, signature.name, scope.read_private(signature, 128))


def observed_cycle(native, target):
    rows, operations = native.get("observations", []), native.get("receipts", [])
    phases = ["before", "beforeHide", "parked", "parked", "returned", "returned", "afterRelease", "afterRelease"]
    names = ["launch", "hide", "parkedRead", "parkedRead", "show", "returnedRead", "returnedRead"]
    if [s["phase"] for s in rows] != phases or [s["operation"] for s in operations] != names:
        return False
    if len({uuid.UUID(op["intent"]) for op in operations}) != len(operations):
        return False
    home, hidden = target["home"], native["hiddenSpace"]
    if type(home) is not int or type(hidden) is not int or min(home, hidden) <= 0 or home == hidden:
        return False
    for row in rows:
        parked = row["phase"] == "parked"
        expected = hidden if parked else home
        if not (row.get("pid") == target["fixturePID"] and row.get("birth") == target["fixtureBirth"]
                and row.get("window") == target["targetWindow"] and row.get("reverse") == [expected]
                and row.get("nativeID") == expected and row.get("forwardHits") == 1 and row.get("onActiveSpace") is (not parked)):
            return False
    for op in operations:
        parked = op["operation"] in ("hide", "parkedRead")
        if op["status"] != 0 or op["epoch"] != 1 or op["nativeID"] != (hidden if parked else home):
            return False
        if op["operation"].endswith("Read"):
            required = (2 if parked else 1) | 4 | 8 | 32
            if op["flags"] & required != required or len(op["frame"]) != 4 or len(target["frame"]) != 4:
                return False
            if not all(abs(a-b) <= .75 for a, b in zip(op["frame"], target["frame"])):
                return False
    return native.get("workerTerminalObserved") is True and native.get("safeToRollback") is True


def archive(scope, output, profile, nonce, launch, subject, native):
    require(native.get("scope") == "oneEnrolledOrdinaryWindow" and native.get("qualificationGranted") is False,
            "unexpectedInstalledFixtureTrial")
    record_name = "spaces-lifecycle-" + nonce + ".json"
    data = scope.read_private(profile / record_name, 65_536)
    record = json.loads(data)
    host, worker = record["host"], record["worker"]
    worker_nonce = str(uuid.UUID(record["nonce"]))
    name = "spaces-worker-" + worker_nonce + ".jsonl"
    require(record["schema"] == 2 and record["diagnostic"] == name
            and record["installedWorkerSHA256"] == subject["workerSHA256"]
            and record["owner"]["generation"].lower() == nonce and record["owner"]["environment"]["hostCDHash"] == subject["hostCDHash"]
            and record["owner"]["environment"]["windowClass"] == "enrolled-fixture-only"
            and host["pid"] == launch["pid"] and host["birth"] == launch["birth"] and host["executable"] == launch["kernelExecutable"]
            and worker["executable"] == str(profile / WORKER) and worker["pid"] > 1 and worker["birth"] > 0, "workerLifecycleMismatch")
    log = scope.read_private(profile / name, 131072)
    scope.publish(output, record_name, data)
    scope.publish(output, name, log)
    terminal = json.loads(log.splitlines()[-1])
    try:
        os.kill(worker["pid"], 0)
        exited = False
    except ProcessLookupError:
        exited = True
    clean = (log.endswith(b"\n") and terminal.get("event") == "spacesWorker" and terminal.get("phase") in {"released", "closed"}
             and terminal.get("engineDestroyed") is True and terminal.get("pendingDrained") is True
             and terminal.get("transport") == 0 and terminal.get("owned") == 0 and terminal["flags"] & 128 == 0
             and terminal.get("pid") == worker["pid"] and terminal.get("birth") == worker["birth"]
             and terminal.get("parentPID") == host["pid"] and terminal.get("parentBirth") == host["birth"]
             and terminal.get("lifecycleNonce") == worker_nonce and exited)
    target_data = scope.read_private(profile / "r4-first-fixture-target.json", 4096)
    scope.publish(output, "r4-first-fixture-target.json", target_data)
    target = json.loads(target_data)
    require(str(uuid.UUID(target["challenge"])) == nonce and target["hostPID"] == host["pid"] and
            target["hostBirth"] == host["birth"], "targetJournalFromDifferentOwner")
    marker = profile / ("spaces-owner-visibility-" + worker_nonce + ".jsonl")
    try:
        marker.lstat()
        no_obligation = False
    except FileNotFoundError:
        no_obligation = True
    observed = observed_cycle(native, target)
    return {"status": "PASS" if clean and observed and no_obligation and native.get("status") == "PASS" else "UNKNOWN",
            "ownerVisibilityReturned": no_obligation, "terminalAndChildExit": clean, "allTargetObservations": observed, "productionQualified": False}
