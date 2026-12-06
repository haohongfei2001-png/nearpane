"""Attach the physical observer to the supervisor's already admitted three windows."""
import argparse
import base64
import json
from pathlib import Path
import plistlib
import time
import uuid

import physical_gestures
from operator_desktops import receipt
from signed_cohort import (APP, await_file, grants_for, normalize_grant, publish_der,
                           raw_file, require, sha, stamp, verify_der, write)


def gesture_bytes(path):
    return raw_file(path, limit=65536, private=True)


class GestureSession:
    def __init__(self, session, folder, child, config, engine, plan, *, app=APP):
        self.app, self.host = app, app / "Contents/MacOS/NearpaneHost"
        signed = gesture_bytes(folder / "r4-cohort-request.json")
        require(gesture_bytes(folder / "r4-cohort-consumed.json") == signed, "Host did not consume this gesture request")
        request = normalize_grant(json.loads(signed))
        self.profile = session / "profile/Nearpane"
        self.plan, self.child, self.folder = plan, child, folder
        self.binding = {key: request[key] for key in ("nonce", "challenge", "hostPID", "hostBirth")}
        self.profile_identity = (request["profileDevice"], request["profileInode"])
        self.fixtures = request["fixtures"]
        self.code = request["hostCDHash"]
        self.released = False
        original_config = gesture_bytes(folder / "config.json")
        require(request["phase"] == config["purpose"] == "product" and config["productScenario"] == "physicalGestures"
                and json.loads(original_config) == dict(config, output=str(folder))
                and sha(original_config) == request["configurationSHA256"]
                and session.name == "nearpane-r4-product." + request["nonce"]
                and folder == session / ("host." + request["challenge"]) and config["nonce"] == request["nonce"]
                and self.profile == Path(request["profile"]) == Path(config["profile"]) / "Nearpane"
                and request["home"] == plan["cohort"]["home"] == engine["ordinaryHome"]
                and request["fixtures"] == normalize_grant(grants_for(config["fixtures"], engine))
                and request["hostPID"] == child.pid and stamp(child, self.host) == request["hostBirth"]
                and self.profile_matches(), "gesture request and original enrollment differ")
        pin = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["NearpaneR4QualificationPin"]
        require(uuid.UUID(pin["evidenceID"]) == uuid.UUID(request["evidenceID"]), "different gesture authority")
        verify_der(signed, gesture_bytes(folder / "r4-cohort-signature.der"),
                   base64.b64decode(pin["publicKeyDER"], validate=True))

    def profile_matches(self):
        return self.profile.resolve(strict=True) == self.profile and (
            self.profile.stat().st_dev, self.profile.stat().st_ino) == self.profile_identity

    def confirm_enrolled(self, row):
        members = row["initial"]["members"]
        observed = {(w["pid"], w["birth"], w["number"]) for w in members if isinstance(w, dict)}
        frames = {(f["pid"], f["birth"], w["number"]): [w["frame"][axis] for axis in ("x", "y", "width", "height")]
                  for f in self.fixtures for w in f["windows"]}
        expected = set(frames)
        require(len(members) == len(expected) == 3 and observed == expected
                and all(w.get("cgFrame") == frames[w["pid"], w["birth"], w["number"]] for w in members)
                and uuid.UUID(row["nonce"]) == uuid.UUID(self.binding["nonce"])
                and (row["pid"], row["birth"], row["cdhash"].lower()) ==
                    (self.child.pid, self.binding["hostBirth"], self.code.lower())
                and row["home"] == self.plan["cohort"]["home"] and self.profile_matches(),
                "native gesture observer enrolled other windows, Host or desktop")

    def signal(self, verb):
        require(verb in ("release", "stop") and stamp(self.child, self.host) == self.binding["hostBirth"]
                and self.profile_matches(), "gesture phase owner changed")
        publish_der(self.folder / ("physical-gesture-" + verb + ".json"),
                    json.dumps(self.binding, sort_keys=True).encode())

    def request_release(self):
        if not self.released:
            self.signal("release")
            self.released = True


def observe(session, folder, child, config, engine, plan, observer, env, operator, *, app=APP):
    # The supervisor holds the operator directory lock throughout the attachment.
    ready = json.loads(await_file(folder / "physical-gesture-session.json", child, time.monotonic() + 35))
    live = GestureSession(session, folder, child, config, engine, plan, app=app)
    require(all(ready.get(k) == v for k,v in live.binding.items()) and ready["status"] == "READY"
            and ready["home"] == engine["ordinaryHome"] and ready["programmaticR4Inputs"] == 0
            and len(ready["windows"]) == 3 and set(ready["windows"]) == {w["number"] for w in engine["enrolledWindows"]},
            "different signed gesture opening")
    output = session / "physical-gestures"
    result = output / "result.json"
    host_sha = physical_gestures.digest(live.host)
    receipt(operator, "measurement-" + live.binding["nonce"], {
        "subject": plan["subject"], "fixtureNonce": live.binding["nonce"], "hostPID": child.pid,
        "hostSHA256": host_sha, "result": str(result), "signedCohort": live.binding})
    args = argparse.Namespace(output=output, bundle=app, pid=child.pid, expected_host_sha256=host_sha,
                              generation=None, fixture_config=folder / "config.json", fixture_kit=None,
                              test_profile=None, observer=observer, operator_desktops=None,
                              trackpad=env["NEARPANE_GESTURE_TRACKPAD"], acceptance_identity=False)
    try:
        physical_gestures.run(args, signed_session=live)
    finally:
        if child.poll() is None:
            try:
                live.request_release()
                closed = json.loads(await_file(folder / "physical-gesture-released.json", child, time.monotonic() + 15))
                require(all(closed.get(k) == v for k,v in live.binding.items()) and closed["status"] == "RETURNED"
                        and closed["stageReleased"] is True and closed["holdsDispatch"] is False,
                        "original Host could not return the gesture cohort")
            finally:
                if child.poll() is None:
                    live.signal("stop")
    return json.loads(result.read_bytes())


def finalize(session, folder, observation, product, report, package, release):
    from signed_cohort import phase_evidence_names
    physical = session / "physical-gestures"
    original = json.loads((physical / "result.json").read_bytes())
    require(observation == original and product.get("nonce", "").lower() == report["nonce"]
            and product.get("hostPID") == observation.get("hostPID") and product.get("cleanup") is True
            and report.get("physicalReturn") is True and len(report.get("returnedDesktops", [])) == 2,
            "signed gesture Host or original home return unconfirmed")
    observation["hostExit"] = report.get("hostExit")
    observation["fixtureExit"] = report["fixtureExit"]
    observation["returnedDesktops"] = report["returnedDesktops"]
    require(len(observation["fixtureExit"]) == 2 and all(c["exit"] == 0 and c["command"] == "ownedWindowQuit"
            for c in observation["fixtureExit"]), "original gesture fixtures did not exit")
    if observation["status"] == "GESTURES_OBSERVED" and observation["hostExit"] == 0:
        observation["status"] = "PASS"
    physical_gestures.write(physical / "result.json", observation)
    # The same report remains usable for returning the desktops after an incomplete physical gesture.
    files = set(phase_evidence_names(report["phases"]))
    files.update(("physical-gestures/result.json", "physical-gestures/samples.jsonl", "baseline/engine-result.json",
                  "operator-opening.json"))
    for name in ("physical-gesture-session.json", "physical-gesture-release.json", "physical-gesture-released.json",
                 "physical-gesture-stop.json", "product-result.json"):
        files.add(str((folder / name).relative_to(session)))
    proof = product["originalProfileReturn"]
    for ledger in proof["ledgers"]:
        files.add(ledger["path"])
    for worker in proof["matchingHostWorkers"]:
        for key in ("path", "diagnostic"):
            files.add(worker[key])
    for readback in folder.glob("gesture-home-and-worker*"):
        if readback.is_file() and readback.suffix == ".json":
            files.add(str(readback.relative_to(session)))
    release.verify_physical_gestures(observation, package, session, files)
    write(session / "gesture-evidence-index.json", {
        "raw": "physical-gestures/result.json",
        "evidence": [{"path": name, "sha256": release.sha(session / name)} for name in sorted(files)]})
