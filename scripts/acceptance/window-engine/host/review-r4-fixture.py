#!/usr/bin/env python3
"""Review a completed signed single-window session against the final, stapled candidate."""
import argparse
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import uuid

import r4_bootstrap

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path.insert(0, str(ROOT / "scripts"))
from r4_lifecycle_gate import verify_worker_archive


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


def require(value, reason):
    if not value:
        raise ValueError(reason)


def verify_grant(pin, message, signature):
    require(0 < len(message) <= 4096 and 0 < len(signature) <= 128, "incomplete signed live grant")
    with tempfile.TemporaryDirectory(prefix="nearpane-first-session-review-") as name:
        folder = Path(name)
        der = base64.b64decode(pin["publicKeyDER"], validate=True)
        (folder / "key.der").write_bytes(der)
        (folder / "grant.json").write_bytes(message)
        (folder / "signature.der").write_bytes(signature)
        openssl = "/usr/bin/openssl"
        subprocess.run([openssl, "pkey", "-pubin", "-inform", "DER", "-in", "key.der", "-out", "key.pem"],
                       cwd=folder, capture_output=True, check=True)
        result = subprocess.run([openssl, "dgst", "-sha256", "-verify", "key.pem", "-signature", "signature.der", "grant.json"],
                                cwd=folder, capture_output=True)
        require(result.returncode == 0, "fixture grant signature did not match the final Host pin")


def ordinary_environment(raw, subject):
    def normalized(value):
        env = dict(value)
        permissions = env["permissions"]
        require(isinstance(permissions, list) and len(set(permissions)) == len(permissions)
                and set(permissions) == {k for k,v in raw["permissions"].items() if v is True},
                "normal Host and fixture preflight report different permissions")
        env["permissions"] = sorted(permissions)
        return env
    before = normalized(raw["ordinaryEnvironmentBefore"])
    after = normalized(raw["ordinaryEnvironmentAfter"])
    require(raw["ordinaryEnvironmentUnchanged"] is True and before == after and before["osBuild"] == "26A428"
            and before["hardware"] == "Mac17,3" and before["sipEnabled"] is True and before["windowClass"] == "ordinary-standard"
            and re.fullmatch("[0-9a-f]{64}", before["topology"]) and before["hostCDHash"] == subject["hostCDHash"]
            and before["engineRevision"] == subject["sourceRevision"], "ordinary product environment unconfirmed")
    return before


def review(release, scope, candidate, session):
    require(release.R4, "select the spaces-r4 release preset")
    subject = release.qualification_subject(candidate)
    report = json.loads((candidate / "package-verification.json").read_bytes())
    pin = release.validate_pin(release.info(candidate / "Nearpane.app")[release.R4_PIN_KEY])
    indexed = {}
    def read(name, limit=196_608):
        require(Path(name).name == name, "unexpected archived filename")
        data = scope.read_private(session / name, limit)
        indexed[name] = hashlib.sha256(data).hexdigest()
        return data
    def raw(name):
        return json.loads(read(name))

    summary = raw("result.json")
    nonce = str(uuid.UUID(summary["challenge"]))
    pre, host, launch = raw("signed-host-preflight.json"), raw("host-raw.json"), raw("signed-host-launch.json")
    request = read("r4-fixture-request.json", 4096)
    grant = json.loads(request)
    verify_grant(pin, request, read("r4-fixture-signature.der", 128))
    installed = summary["r4InstalledSubject"]
    require(all(installed[k] == v for k,v in subject.items()) and installed["sourceRevision"] == report["sourceRevision"]
            and installed["bundleTreeSHA256"] == report["app"]["bundleTreeSHA256"]
            and installed["executableSHA256"] == report["app"]["executableSHA256"]
            and installed["measuredWorkerSHA256"] == subject["workerSHA256"], "installed candidate differs from signed subject")
    image = summary["installedImage"]
    require((image["version"], image["build"]) == (release.VERSION, str(release.BUILD))
            and image["source"] == report["sourceRevision"] and image["CDHash"] == subject["hostCDHash"], "wrong installed Host")
    for observation in (pre, host):
        scope.validate(observation, nonce, image, launch, scope.DAILY, "26A428", "27.0", "System Integrity Protection status: enabled.")
    scope.confirm_continuity(pre, host)
    environment = ordinary_environment(host, installed)
    pair = host["interactiveWindowPair"]
    pins = dict(re.findall(r'^#define NP_INTERACTIVE_(OWNER|BYSTANDER)_CDHASH "([a-f0-9]{40})"$',
                           (ROOT / "Engine/nearpane-window-engine/include/nearpane_interactive_fixture_pins.h").read_text(), re.M))
    expected = dict(purpose="nearpane.r4.signed-fixture-round-trip.v1", evidenceID=pin["evidenceID"], challenge=nonce.upper(),
                    hostCDHash=subject["hostCDHash"], hostPID=launch["pid"], hostBirth=launch["birth"],
                    sourceRevision=report["sourceRevision"], workerSHA256=subject["workerSHA256"],
                    fixtureCDHash=pins["OWNER"], bystanderCDHash=pins["BYSTANDER"])
    require(all(grant[k] == v for k,v in expected.items()) and Path(grant["profile"]).is_absolute()
            and grant["profileInode"] > 0 and grant["profileDevice"] > 0
            and summary["reviewedOwners"] == pins and pair["fixtureCDHash"] == pins["OWNER"]
            and pair["bystanderCDHash"] == pins["BYSTANDER"], "live grant does not identify this session")
    target = raw("r4-first-fixture-target.json")
    native = pair["windowEngineRoundTrip"]
    rows = pair["windowObservations"]
    expected_roles = ["target","sibling","bystander"]
    require([r["role"] for r in rows] == expected_roles and len({r["window"] for r in rows}) == 3
            and len({uuid.UUID(r["fixtureLifetime"]) for r in rows}) == 3 and pair["fixturePID"] != pair["bystanderPID"]
            and all(r["membership"]["status"] == "PASS" for r in rows)
            and all((r["pid"], r["birth"], r["cdhash"]) == (pair[prefix+"PID"],pair[prefix+"Birth"],pair[prefix+"CDHash"])
                    for r,prefix in zip(rows, ("fixture","fixture","bystander")))
            and uuid.UUID(target["challenge"]) == uuid.UUID(nonce)
            and (target["fixturePID"],target["fixtureBirth"],target["fixtureCDHash"]) == (pair["fixturePID"],pair["fixtureBirth"],pins["OWNER"])
            and (target["hostPID"],target["hostBirth"]) == (launch["pid"],launch["birth"])
            and target["targetWindow"] == rows[0]["window"] and target["lifetime"] == rows[0]["fixtureLifetime"]
            and target["frame"] == rows[0]["fixtureFrame"] and target["home"] == rows[0]["scope"]["nativeID"]
            and native["scope"] == "oneEnrolledOrdinaryWindow" and native["qualificationGranted"] is False
            and uuid.UUID(native["generation"]) == uuid.UUID(nonce) and r4_bootstrap.observed_cycle(native, target),
            "same-window native observations are incomplete")
    archive = summary["independentArchive"]
    done = summary["hostExit"]
    require(summary["status"] == pair["status"] == native["status"] == archive["status"] == "PASS"
            and summary["rawSHA256"] == indexed["host-raw.json"] and summary["productionQualified"] is False
            and summary["probeResourcesClear"] is True and pair["productionQualified"] is False
            and archive["ownerVisibilityReturned"] is True and archive["terminalAndChildExit"] is True
            and pair["cleanup"]["exactWindowsGone"] is True and pair["cleanup"]["fixtureExited"] is True
            and pair["cleanup"]["ownCloseAcknowledged"] is True and pair["bystanderCleanup"]["removed"] is True
            and pair["bystanderCleanup"]["exited"] is True and done["status"] == "PASS" and done["sameIdentifierRunning"] == 0
            and (done["pid"],done["birth"]) == (launch["pid"],launch["birth"]), "incomplete worker, fixture or Host return")
    record_name = "spaces-lifecycle-" + nonce + ".json"
    record = raw(record_name)
    diagnostic = "spaces-worker-" + str(uuid.UUID(record["nonce"])) + ".jsonl"
    read(diagnostic, 131_072)
    worker = record["worker"]
    require(worker["executable"] == str(Path(grant["profile"]) / r4_bootstrap.WORKER)
            and record["owner"]["environment"]["windowClass"] == "enrolled-fixture-only", "wrong enrolled worker scope")
    w = dict(lifecycleSchema=2, path=record_name, sha256=indexed[record_name], diagnostic=diagnostic, diagnosticSHA256=indexed[diagnostic],
             nonce=record["nonce"], bootID=record["bootID"], pid=worker["pid"], birth=worker["birth"],
             hostPID=launch["pid"], hostBirth=launch["birth"], hostExecutable=launch["kernelExecutable"], workerExecutable=worker["executable"],
             sourceRevision=report["sourceRevision"], hostCDHash=subject["hostCDHash"], ownerVisibilityReturned=True,
             installedWorkerSHA256=record["installedWorkerSHA256"], measuredWorkerSHA256=installed["measuredWorkerSHA256"])
    verify_worker_archive(w, indexed, session, report, release.verify_installed_worker)
    return dict(scope="oneEnrolledOrdinaryWindow", status="FIXTURE_ROUND_TRIP_REVIEWED", productionQualified=False,
                challenge=nonce, evidenceID=pin["evidenceID"], ordinaryEnvironment=environment,
                workerSHA256=subject["workerSHA256"], bundleTreeSHA256=installed["bundleTreeSHA256"],
                observedWindow=target, verifiedWorker=w, evidenceSHA256=indexed)


def match_independent_qualification(release, candidate, sidecar, review):
    # Verify exactly the bytes we inspect, even if the original file changes during review.
    with sidecar.open("rb") as stream:
        sealed = stream.read(release.R4_SIDECAR_LIMIT + 1)
    require(0 < len(sealed) <= release.R4_SIDECAR_LIMIT, "incomplete full qualification")
    with tempfile.TemporaryDirectory(prefix="nearpane-full-qualification-review-") as directory:
        sealed_path = Path(directory) / "candidate-evidence.json"
        sealed_path.write_bytes(sealed)
        release.qualification_operation(candidate, "verify", sealed_path)
    payload = json.loads(base64.b64decode(json.loads(sealed)["payload"], validate=True))
    record = payload["record"]
    environment = dict(record["environment"])
    environment["permissions"] = sorted(environment["permissions"])
    require(payload["workerSHA256"] == review["workerSHA256"] and uuid.UUID(record["evidence"]) == uuid.UUID(review["evidenceID"])
            and environment == review["ordinaryEnvironment"], "signed positive qualification belongs to a different measured environment")
    return {"status": "SIGNED_QUALIFICATION_MATCHES_MEASURED_ENVIRONMENT", "sha256": hashlib.sha256(sealed).hexdigest(),
            "ordinaryProductRun": "NOT_RUN"}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("candidate", type=Path, help="same signed and stapled package verification directory")
    p.add_argument("session", type=Path, help="finished private interactive-pair output")
    p.add_argument("output", type=Path, help="fresh private review JSON")
    p.add_argument("--qualification", type=Path, help="independently signed complete ordinary qualification to match against the observed Host")
    args = p.parse_args()
    try:
        release = module("r4_release", ROOT / "scripts/public-release.py")
        candidate = args.candidate.resolve(strict=True)
        result = review(release, module("scope", HERE / "observe-scope.py"), candidate, args.session.resolve(strict=True))
        if args.qualification:
            result["independentFullQualification"] = match_independent_qualification(release, candidate, args.qualification, result)
        pair = module("pair", HERE / "interactive-pair.py")
        pair.write(args.output, result)
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as error:
        sys.exit("R4 fixture review failed: " + str(error))
