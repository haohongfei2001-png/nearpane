"""Read-only lifecycle for the two adjacent temporary desktops created by the operator."""
import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import time
import uuid


def receipt(folder, name, value=None):
    folder = Path(folder)
    if folder != folder.resolve(strict=True) or folder.stat().st_uid != os.getuid() or stat.S_IMODE(folder.stat().st_mode) != 0o700:
        raise ValueError("expectedPrivateOperatorDirectory")
    path = folder / (name + ".json")
    if value is not None:
        with path.open("x") as out:
            json.dump(value, out, ensure_ascii=False, indent=2)
            out.write("\n")
        return value
    mode = path.lstat()
    if not stat.S_ISREG(mode.st_mode) or mode.st_nlink != 1 or mode.st_uid != os.getuid() or stat.S_IMODE(mode.st_mode) != 0o600:
        raise ValueError("expectedOriginalOperatorReceipt")
    return json.loads(path.read_bytes())


@contextmanager
def exclusive_activity(folder):
    # Lock the original protected directory itself. A second process cannot
    # replace a sidecar lock or race the first pair read with a fixture launch.
    receipt(folder, "original")
    fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


def subject(tool):
    tool = Path(tool).resolve(strict=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "-R",
                    '=identifier "com.holdsnow.nearpane.physical-gesture-observer"', tool], check=True)
    boot = subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.bootsessionuuid"], text=True).strip()
    with tool.open("rb") as stream:
        return {"observerSHA256": hashlib.file_digest(stream, "sha256").hexdigest(), "boot": boot}


def snapshot(tool, ids=()):
    result = json.loads(subprocess.check_output([tool, "--operator-inventory", *map(str, ids)], timeout=12))
    if result.get("status") != "OBSERVED" or not result.get("desktop") or result.get("stageManagerPreference") is None:
        raise ValueError("operatorWorkspaceObservationUnavailable")
    return result


def identify_pair(original, now):
    if original["display"] != now["display"]:
        raise ValueError("operatorDisplayChanged")
    if original.get("protectedTopology") != now.get("protectedTopology"):
        raise ValueError("otherDisplayTopologyChanged")
    protected = {s["id"] for s in original["ordinary"]}
    if [s for s in now["ordinary"] if s["id"] in protected] != original["ordinary"]:
        raise ValueError("originalOrdinaryIdentityOrOrderChanged")
    extra = [s for s in now["ordinary"] if s["id"] not in protected]
    if len(extra) != 2 or len({s["uuid"] for s in original["ordinary"] + extra}) != len(original["ordinary"]) + 2:
        raise ValueError("twoDistinctOperatorDesktopsRequired")
    ids = [s["id"] for s in extra]
    navigation = now["navigationOrder"]
    if [i for i in navigation if i not in ids] != original["navigationOrder"] or navigation.index(ids[1]) != navigation.index(ids[0]) + 1:
        raise ValueError("operatorDesktopsMustBeAdjacentAndOriginalOrderUnchanged")
    home = now["current"]
    if home not in ids:
        raise ValueError("selectOneOperatorDesktopForEnrollment")
    return {"home": home, "neighbor": next(i for i in ids if i != home), "pair": extra,
            "direction": "right" if home == ids[0] else "left"}


def empty_pair(row, opening, ids):
    return (row.get("status") == "OBSERVED" and row.get("desktop") == opening and
            set(row.get("occupancy", {})) == {str(i) for i in ids} and
            all(isinstance(v, dict) and v.get("empty") is True and v.get("ordinaryCount") == 0 and
                v.get("unresolved") == 0 and v.get("otherVerifiedSystem") is True for v in row["occupancy"].values()))


def twice(read, check):
    first = read()
    if not check(first):
        raise ValueError("originalWorkspaceOrControlledOccupancyUnconfirmed")
    time.sleep(.18)
    second = read()
    if not check(second) or second["uptime"] <= first["uptime"] or second["desktop"] != first["desktop"]:
        raise ValueError("repeatWorkspaceReadbackUnavailable")
    return [first, second]


def verified(folder, tool):
    baseline = receipt(folder, "original")
    if baseline["subject"] != subject(tool):
        raise ValueError("operatorObserverOrBootChanged")
    return baseline


def enroll(folder, tool):
    baseline = verified(folder, tool)
    plan = receipt(folder, "pair")
    if plan.get("subject") != baseline["subject"] or plan["cohort"] != identify_pair(baseline["opening"]["desktop"], plan["opening"]):
        raise ValueError("operatorPairDoesNotMatchOriginalReceipt")
    ids = [s["id"] for s in plan["cohort"]["pair"]]
    page = lambda: snapshot(tool, ids)
    reads = twice(page, lambda row: empty_pair(row, plan["opening"], ids))
    return {**plan, "freshEmptyReads": reads}


def signed_cohort_return(run, report, result, plan):
    # The signed supervisor already checks the original windows, every worker
    # and its WAL before closing either fixture. Read that original return;
    # product success and physical trackpad feel are separate observations.
    from physical_gestures import quiet_authority
    session = result.parent
    nonce = str(uuid.UUID(report["nonce"]))
    support = session / "profile/Nearpane"
    opening = receipt(session, "operator-opening")
    phases = report.get("phases", [])
    ids = [s["id"] for s in plan["cohort"]["pair"]]
    reads, exits = report.get("returnedDesktops", []), report.get("fixtureExit", [])
    if (run.get("result") != str(result) or result.name != "supervisor-result.json" or
            session.name != "nearpane-r4-product." + nonce or run.get("fixtureNonce") != nonce or
            run.get("subject") != plan["subject"] or run.get("cohort") != plan["cohort"] or
            opening.get("subject") != plan["subject"] or opening.get("cohort") != plan["cohort"] or
            opening.get("opening") != plan["opening"] or
            any(run.get(k) != report.get(k) for k in ("sourceRevision", "hostCDHash", "workerSHA256", "hostExecutable")) or
            report.get("physicalReturn") is not True or quiet_authority(support) is None or
            len(exits) != 2 or {x.get("role") for x in exits} != {"A", "B"} or
            not all(x.get("exit") == 0 and x.get("command") in ("ownedWindowQuit", "alreadyExited") for x in exits) or
            len(reads) != 2 or not all(empty_pair(r, plan["opening"], ids) and r.get("stageManagerPreference") == 0 for r in reads) or
            reads[1]["uptime"] <= reads[0]["uptime"]):
        raise ValueError("signedCohortReturnUnconfirmed")
    for phase in phases:
        directory = Path(phase["directory"])
        identity = phase.get("runningHost")
        if (directory.parent != session or directory.name != "host." + str(uuid.UUID(directory.name.removeprefix("host."))) or
                type(phase.get("pid")) is not int or phase["pid"] <= 1 or
                identity is not None and (identity.get("pid") != phase["pid"] or
                    identity.get("executable") != run["hostExecutable"] or identity.get("source") != run["sourceRevision"] or
                    identity.get("cdhash") != run["hostCDHash"] or
                    phase.get("hostBirth", identity.get("birth")) != identity.get("birth"))):
            raise ValueError("signedCohortPhaseChanged")
    return nonce


def measured_return(folder, path, plan):
    result = path.resolve(strict=True)
    entry = result.lstat()
    if not stat.S_ISREG(entry.st_mode) or entry.st_uid != os.getuid() or stat.S_IMODE(entry.st_mode) != 0o600:
        raise ValueError("expectedPrivateMeasurement")
    report = json.loads(result.read_bytes())
    nonce = str(uuid.UUID(report.get("fixtureNonce", report.get("nonce"))))
    run = receipt(folder, "measurement-" + nonce)
    if run.get("kind") == "signedCohortReturn":
        return signed_cohort_return(run, report, result, plan)
    observed = report.get("operatorWorkspace", {})
    if "signedCohort" in run:
        original = run["signedCohort"]
        profile_returned = (report.get("signedCohort") == original and original["nonce"] == nonce
                            and original["hostPID"] == run["hostPID"] and original["hostBirth"] == report.get("hostBirth")
                            and report.get("profileIdentityUnchanged") is True)
    else:
        profile_returned = report.get("generationUnchanged") is True and "signedCohort" not in report
    if (run["result"] != str(result) or run["hostSHA256"] != report.get("host", {}).get("sha256") or
            run["hostPID"] != report.get("hostPID") or run["subject"] != plan["subject"] or
            observed.get("subject") != plan["subject"] or observed.get("cohort") != plan["cohort"] or
            report.get("return", {}).get("physicalTwice") is not True or
            not report["return"].get("ledgerAndWorkers") or not profile_returned or
            not report.get("preferencesUnchanged") or len(report.get("fixtureExit", [])) != 2 or
            not all(x.get("command") == "ownedWindowQuit" and x.get("exit") == 0 for x in report["fixtureExit"])):
        raise ValueError("fixtureAndWorkerReturnUnconfirmed")
    return nonce


def main(args):
    os.umask(0o077)
    folder = args.directory.absolute()
    tool = args.observer.resolve(strict=True)
    if args.phase == "begin":
        if any(subprocess.check_output(cmd, text=True).strip() != expected for cmd, expected in (
                (["/usr/sbin/sysctl", "-n", "hw.model"], "Mac17,3"),
                (["/usr/bin/sw_vers", "-buildVersion"], "26A428"),
                (["/usr/bin/csrutil", "status"], "System Integrity Protection status: enabled."))):
            raise ValueError("operatorTargetMacRequired")
        identity = subject(tool)
        sample = twice(lambda: snapshot(tool), lambda row: bool(row["desktop"]["ordinary"]))
        folder.mkdir(mode=0o700)
        receipt(folder, "original", {"subject": identity, "opening": sample[-1], "reads": sample,
                                     "systemInputs": 0, "spaceWrites": 0, "preferenceWrites": 0})
        return
    baseline = verified(folder, tool)
    original = baseline["opening"]
    if args.phase == "pair":
        opening = snapshot(tool)["desktop"]
        pair = identify_pair(original["desktop"], opening)
        ids = [s["id"] for s in pair["pair"]]
        reads = twice(lambda: snapshot(tool, ids), lambda row: empty_pair(row, opening, ids))
        receipt(folder, "pair", {"subject": baseline["subject"], "opening": opening, "cohort": pair,
                                "emptyReads": reads, "ownership": "operator", "spaceWrites": 0})
    elif args.phase == "release":
        from operator_mixed import prior_mixed_returns
        prior_mixed_returns(folder)
        plan = enroll(folder, tool)
        nonce = measured_return(folder, args.measurement, plan)
        # An earlier attachment must also have independently returned its original cohort.
        attempts = sorted(folder.glob("measurement-*.json"))
        for attempt in attempts:
            record = receipt(folder, attempt.stem)
            measured_return(folder, Path(record["result"]), plan)
        receipt(folder, "returned-pair", {"subject": baseline["subject"], "cohort": plan["cohort"],
                "emptyReads": plan["freshEmptyReads"], "lastFixtureNonce": nonce,
                "returnedAttachments": len(attempts), "spaceWrites": 0})
    else:
        returned = receipt(folder, "returned-pair")
        if returned["subject"] != baseline["subject"]:
            raise ValueError("returnedPairDoesNotMatchOriginal")
        reads = twice(lambda: snapshot(tool), lambda row: row["desktop"] == original["desktop"] and
                      row["stageManagerPreference"] == original["stageManagerPreference"])
        receipt(folder, "restored", {"subject": baseline["subject"], "readbacks": reads,
                "originalDesktopAndOrder": True, "stageManagerPreferenceRestored": True, "spaceWrites": 0})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("begin", "pair", "release", "finish"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--observer", type=Path, required=True)
    parser.add_argument("--measurement", type=Path)
    opts = parser.parse_args()
    if opts.phase == "release" and not opts.measurement:
        parser.error("release requires --measurement <gesture result.json or signed cohort supervisor-result.json>")
    main(opts)
