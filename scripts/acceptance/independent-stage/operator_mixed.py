"""Measure mixed selection or rapid takeover on the operator's enrolled pair with the sealed engineering Host."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time
import uuid

from operator_desktops import empty_pair, enroll, exclusive_activity, receipt, snapshot, twice, verified


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def signature(path):
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", path], check=True)
    output = subprocess.check_output(["/usr/bin/codesign", "-dv", "--verbose=4", path], stderr=subprocess.STDOUT, text=True)
    fields = dict(x.split("=", 1) for x in output.splitlines() if "=" in x)
    return {k: fields.get(k) for k in ("Identifier", "TeamIdentifier", "Signature", "CDHash")}


def candidate(bundle, expected_revision):
    if bundle != bundle.resolve(strict=True) or bundle.is_relative_to("/Applications"):
        raise ValueError("explicitCleanEngineeringDonorRequired")
    metadata = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    binary = bundle / "Contents/MacOS/NearpaneHost"
    worker = bundle / "Contents/Helpers/NearpaneSpacesEngine"
    if (metadata.get("NearpaneStageEngineSourceRevision") != expected_revision
            or metadata.get("NearpaneStageEngineSourceState") != "clean"
            or metadata.get("NearpaneSpacesEngineSHA256") != digest(worker)):
        raise ValueError("donorSourceOrWorkerMismatch")
    return {"source": expected_revision, "bundle": metadata["CFBundleIdentifier"], "host": digest(binary),
            "version": metadata["CFBundleShortVersionString"], "build": metadata["CFBundleVersion"],
            "ABI": metadata["NearpaneStageEngineABI"], "worker": digest(worker),
            "signer": signature(bundle), "workerSigner": signature(worker)}


def hardware():
    # Exactly the same five count-only HID queries as system_workspace.swift.
    cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    counter = cg.CGEventSourceCounterForEventType
    counter.argtypes, counter.restype = [ctypes.c_int32, ctypes.c_uint32], ctypes.c_uint32
    return tuple(counter(1, event) for event in (1, 3, 25, 10, 22))


def quiet_enrollment(folder, observer):
    start = hardware()
    plan = enroll(folder, observer)
    if any(r["stageManagerPreference"] != 0 for r in plan["freshEmptyReads"]):
        raise ValueError("ordinaryDispatchRequiresOperatorToTurnStageManagerOff")
    time.sleep(1.2)
    if hardware() != start:
        raise ValueError("physicalInputChangedAtEnrollment")
    return plan, start


def signed_worker_return(result, scenario="mixedSelection"):
    product = result.get("productReceipt") or {}
    initial = result.get("engineReceipt") or {}
    home = product.get("independentHomeAfterHost") or {}
    rapid = scenario == "rapidTakeover"
    workers = product.get("originalProfileReturn" if rapid else "operatorProfileReturn") or {}
    children = result.get("fixtureCleanup") or []
    environment = initial.get("targetEnvironment") or {}
    return bool(environment.get("kernelBuild") == "26A428" and environment.get("sipEnabled") is True and initial.get("status") == "FOREIGN_BASELINE_OBSERVED" and initial.get("cleanup") is True
        and initial.get("windowWrites") == initial.get("setupAXWrites") == initial.get("fixtureFocusCommands") == 0
        and len(initial.get("enrolledWindows", [])) == 3 and (initial.get("targetEnvironment") or {}).get("exactTarget") is True
        and product.get("nonce") == initial.get("nonce") == home.get("nonce") and product.get("purpose") == "product"
        and product.get("productScenario") == scenario and product.get("qualificationGranted") is False
        and product.get("hostExit" if rapid else "operatorHostExit") == 0 and product.get("cleanup") is True
        and (product.get("shutdownReturnReadback") or {}).get("confirmed") is True
        and home.get("status") == "INDEPENDENT_READBACK_PASS" and home.get("windowWrites") == 0 and home.get("cleanup") is True
        and len(home.get("observations", [])) == 2 and workers.get("confirmed") is True and workers.get("matchingHostWorkers")
        and product.get("independentWorkersAndHomeReturned" if rapid else "operatorOriginalWorkersReturned") is True and len(children) == 2
        and all(r.get("exit") == 0 and r.get("command") == "ownedWindowQuit" for r in children))


def unlaunched_rapid_return(result, nonce, plan):
    observed = result.get("operatorRapidReturn") or {}
    children = result.get("fixtureCleanup") or []
    return (result.get("productScenario") == "rapidTakeover" and observed.get("nonce") == nonce
            and observed.get("subject") == plan["subject"] and observed.get("cohort") == plan["cohort"]
            and observed.get("hostLaunchAttempted") is False and len(observed.get("emptyReads", [])) == 2
            and type(observed.get("fixtureProcessesStarted")) is int and 0 <= len(children) <= 2
            and observed["fixtureProcessesStarted"] == len(children) and all(
                c.get("exit") == 0 and c.get("command") == "ownedWindowQuit" for c in children))


class OperatorMeasurement:
    def __init__(self, folder, observer, output, donor, revision, expected_acceptance, scenario="mixedSelection"):
        if scenario not in ("mixedSelection", "rapidTakeover"):
            raise ValueError("unknownOperatorMeasurement")
        self.scenario = scenario
        self.prefix = "rapid" if scenario == "rapidTakeover" else "mixed"
        self.folder, self.observer, self.output = folder, observer, output
        self.donor, self.revision, self.expected_acceptance = donor, revision, expected_acceptance
        self.plan, self.hid = quiet_enrollment(folder, observer)
        self.nonce = None

    def before_fixtures(self, nonce):
        fresh, counts = quiet_enrollment(self.folder, self.observer)
        if fresh["cohort"] != self.plan["cohort"] or counts != self.hid:
            raise ValueError("operatorWorkspaceChangedWhilePreparingFixtureKit")
        self.nonce = str(uuid.UUID(nonce))
        runner = Path(__file__).resolve().parents[3]
        running_sha = subprocess.check_output(["git", "-C", runner, "rev-parse", "HEAD"], text=True).strip()
        if subprocess.check_output(["git", "-C", runner, "status", "--porcelain", "--untracked-files=no"], text=True).strip():
            raise ValueError("originalPerformanceHarnessMustBeClean")
        receipt(self.folder, self.prefix + "-start-" + self.nonce, {"nonce": self.nonce, "scenario": self.scenario, "harnessSource": running_sha, "subject": self.plan["subject"],
                "cohort": self.plan["cohort"], "output": str(self.output), "donor": self.donor,
                "qualificationGranted": False, "emptyReads": fresh["freshEmptyReads"]})

    def before_rapid_fixture(self):
        neighbor = self.plan["cohort"]["neighbor"]
        current = snapshot(self.observer, [neighbor])
        if (current["stageManagerPreference"] != 0 or not empty_pair(current, self.plan["opening"], [neighbor])
                or hardware() != self.hid):
            raise ValueError("operatorWorkspaceChangedBeforeFixtureLaunch")

    def returned_pair(self, engine, host_launch_attempted):
        fresh, counts = quiet_enrollment(self.folder, self.observer)
        if fresh["cohort"] != self.plan["cohort"] or (host_launch_attempted and engine.get("ordinaryHome") != fresh["cohort"]["home"]):
            raise ValueError("originalOperatorDesktopsNotReturned")
        return {"subject": fresh["subject"], "cohort": fresh["cohort"], "emptyReads": fresh["freshEmptyReads"],
                "nonce": self.nonce, "hardwareUnchanged": counts == self.hid, "qualificationGranted": False}

    def rapid_binding(self):
        if self.scenario != "rapidTakeover" or not self.nonce or hardware() != self.hid:
            raise ValueError("originalOperatorRapidInputChanged")
        home = self.plan["cohort"]["home"]
        pair = self.plan["cohort"]["pair"]
        return {"nonce": self.nonce, "home": home, "pair": pair, "display": self.plan["opening"]["display"],
                "input": list(self.hid), "protectedTopology": self.plan["opening"]["protectedTopology"]}

    def before_host(self, engine, executable):
        cohort = self.plan["cohort"]
        if (engine.get("nonce") != self.nonce or engine.get("ordinaryHome") != cohort["home"]
                or (engine.get("targetEnvironment") or {}).get("exactTarget") is not True
                or len(engine.get("enrolledWindows", [])) != 3 or hardware() != self.hid):
            raise ValueError("originalPhysicalBaselineDoesNotMatchOperatorHome")
        neighbor = cohort["neighbor"]
        reads = twice(lambda: snapshot(self.observer, [neighbor]), lambda r: r["stageManagerPreference"] == 0
                     and empty_pair(r, self.plan["opening"], [neighbor]))
        bundle = Path(executable).resolve().parents[2]
        acceptance = candidate(bundle, self.revision)
        metadata = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
        if (acceptance != self.expected_acceptance or metadata.get("NearpaneIndependentStageAcceptance") != 1 or metadata.get("NearpaneIndependentStageWorkspace")
                or acceptance["bundle"] != "com.holdsnow.nearpane.independent-stage-candidate"
                or acceptance["signer"].get("Signature") != "adhoc" or hardware() != self.hid):
            raise ValueError("expectedIsolatedResignedAcceptanceHost")
        receipt(self.folder, self.prefix + "-host-" + self.nonce, {"subject": self.plan["subject"], "cohort": cohort,
                "engineeringAcceptanceCopy": acceptance, "donor": self.donor, "neighborReads": reads,
                "sameSignedReleaseHostTested": False, "qualificationGranted": False})

    def finish(self, result):
        if not self.nonce:
            raise ValueError("noMixedFixtureEnrollment")
        fresh, counts = quiet_enrollment(self.folder, self.observer)
        completed_return = signed_worker_return(result, self.scenario) and result["engineReceipt"]["ordinaryHome"] == fresh["cohort"]["home"]
        aborted = self.scenario == "rapidTakeover" and unlaunched_rapid_return(result, self.nonce, self.plan)
        if fresh["cohort"] != self.plan["cohort"] or not (completed_return or aborted):
            raise ValueError("originalWorkersWindowsOrEmptyOperatorPairNotReturned")
        summary = self.output / "summary.json"
        receipt(self.folder, self.prefix + "-return-" + self.nonce, {"subject": fresh["subject"], "cohort": fresh["cohort"],
                "emptyReads": fresh["freshEmptyReads"], "summarySHA256": digest(summary),
                "returned": True, "unlaunched": aborted, "hardwareUnchanged": counts == self.hid, "qualificationGranted": False})
        if counts != self.hid:
            raise ValueError("physicalInputChangedDuringQuietMeasurement")


def main():
    from run import runtime_checks
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("check", "measure"))
    parser.add_argument("--scenario", choices=("mixedSelection", "rapidTakeover"), default="mixedSelection",
                        help="Both run only the exact engineering acceptance copy on the enrolled desktops")
    parser.add_argument("--trace-policy", choices=("diagnostic", "production"), default="diagnostic",
                        help="Use the existing runtime trace policy; external window and feedback observations remain enabled")
    parser.add_argument("--operator-desktops", type=Path, required=True)
    parser.add_argument("--observer", type=Path, required=True)
    parser.add_argument("--donor", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--acceptance-reference", type=Path, required=True)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    if os.getenv("GITHUB_ACTIONS") == "true" or os.getenv("NP_ENGINE_FIXTURE_SIGN_IDENTITY", "-") != "-":
        raise ValueError("physicalEngineeringMeasurementOnly")
    donor = candidate(args.donor, args.revision)
    expected = candidate(args.acceptance_reference, args.revision)
    manifest = plistlib.loads((args.acceptance_reference / "Contents/Info.plist").read_bytes())
    if (manifest.get("NearpaneIndependentStageAcceptance") != 1 or manifest.get("NearpaneIndependentStageWorkspace")
            or expected["signer"].get("Signature") != "adhoc"):
        raise ValueError("expectedOfflineSealedAcceptanceReference")
    archive = args.archive.resolve(strict=True)
    if archive.name != "libnearpane_window_engine.a" or archive.parent.name != digest(archive):
        raise ValueError("contentAddressedEngineArchiveRequired")
    if args.output.exists() or args.output != args.output.resolve() or args.output.is_relative_to("/private/tmp"):
        raise ValueError("freshCanonicalMacOutputRequired")
    baseline = verified(args.operator_desktops, args.observer)
    prior_mixed_returns(args.operator_desktops)
    describe = {"scenario": args.scenario, "tracePolicy": args.trace_policy, "donor": donor, "expectedEngineeringAcceptance": expected, "archiveSHA256": archive.parent.name, "observer": baseline["subject"],
                "measurement": "engineeringAcceptanceCopy", "sameSignedReleaseHostTested": False, "qualificationGranted": False}
    if args.phase == "check":
        print(json.dumps(describe, ensure_ascii=False))
        return
    with exclusive_activity(args.operator_desktops):
        prior_mixed_returns(args.operator_desktops)
        if any(args.operator_desktops.glob("measurement-*.json")) or (args.operator_desktops / "returned-pair.json").exists():
            raise ValueError("mixedMeasurementMustPrecedeOriginalGestureAttachment")
        if not (args.operator_desktops / "pair.json").exists():
            from operator_desktops import main as workspace_phase
            workspace_phase(argparse.Namespace(phase="pair", directory=args.operator_desktops, observer=args.observer))
        trial = OperatorMeasurement(args.operator_desktops, args.observer, args.output, donor, args.revision, expected, args.scenario)
        args.output.parent.mkdir(mode=0o700, parents=True, exist_ok=False)
        result = runtime_checks(args.output, dict(os.environ, NEARPANE_R4_FEEDBACK_FRAMES="1"), archive, args.donor, 3,
                                args.revision, host_sampling=False, product_scenario=args.scenario, operator_workspace=trial,
                                trace_policy=args.trace_policy)
        trial.finish(result)
        print(result["R4ProductPath"])
        if result["R4ProductPath"] != ("RAPID_TAKEOVER_OBSERVED" if args.scenario == "rapidTakeover" else "MIXED_SELECTION_COMPLETE"):
            raise SystemExit(1)


def require_mixed_return(folder, attempt, plan):
    start = receipt(folder, attempt.stem)
    nonce = str(uuid.UUID(start["nonce"]))
    scenario = start.get("scenario", "mixedSelection")
    if scenario not in ("rapidTakeover", "mixedSelection"):
        raise ValueError("unknownOperatorMeasurement")
    prefix = "rapid" if scenario == "rapidTakeover" else "mixed"
    returned = receipt(folder, prefix + "-return-" + nonce)
    path = Path(start["output"]) / "summary.json"
    if (attempt.stem != prefix + "-start-" + nonce or start["subject"] != plan["subject"]
            or start["subject"] != returned.get("subject") or start["cohort"] != returned.get("cohort")
            or returned.get("returned") is not True or digest(path) != returned.get("summarySHA256")
            or start["cohort"] != plan["cohort"]):
        raise ValueError("originalMixedMeasurementUnreturned")
    result = json.loads(path.read_bytes())
    if scenario == "rapidTakeover" and returned.get("unlaunched") is True:
        if not unlaunched_rapid_return(result, nonce, plan):
            raise ValueError("unlaunchedRapidWorkspaceUnconfirmed")
        return returned
    host = receipt(folder, prefix + "-host-" + nonce)
    if (result.get("engineReceipt", {}).get("nonce") != nonce or host["subject"] != plan["subject"]
            or host["cohort"] != plan["cohort"] or host["donor"] != start["donor"] or not signed_worker_return(result, scenario)):
        raise ValueError("originalMixedMeasurementUnreturned")
    return returned


def prior_mixed_returns(folder, require_quiet=False):
    attempts = sorted([*folder.glob("mixed-start-*.json"), *folder.glob("rapid-start-*.json")])
    if not attempts:
        return []
    plan = receipt(folder, "pair")
    returned = [require_mixed_return(folder, item, plan) for item in attempts]
    if require_quiet and any(r.get("hardwareUnchanged") is not True for r in returned):
        raise ValueError("originalMixedMeasurementInterrupted")
    return returned


if __name__ == "__main__":
    main()
