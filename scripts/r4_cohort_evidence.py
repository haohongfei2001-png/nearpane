"""Replay original signed cohort enrollment for a private measurement worker."""
import base64
import hashlib
import json
from pathlib import Path, PurePosixPath
import math
import subprocess
import tempfile
import uuid

from candidate_signing import gate


def require(condition, message):
    if not condition:
        raise ValueError("R4 signed cohort: " + message)


def uuid_text(value):
    return str(uuid.UUID(value))


def signature(key, message, proof):
    with tempfile.TemporaryDirectory(prefix="nearpane-cohort-proof-") as folder:
        root = Path(folder)
        (root/"key.pem").write_bytes(b"-----BEGIN PUBLIC KEY-----\n"+base64.encodebytes(key)+b"-----END PUBLIC KEY-----\n")
        (root/"message").write_bytes(message)
        (root/"proof").write_bytes(proof)
        result = subprocess.run(["/usr/bin/openssl","dgst","-sha256","-verify","key.pem","-signature","proof","message"],
                                cwd=root, capture_output=True, timeout=5)
        require(result.returncode == 0, "original raw signature does not verify")


def participants(fixtures):
    result = set()
    for fixture in fixtures:
        for w in fixture["windows"]:
            key = fixture["pid"], fixture["birth"], w["number"], w["index"], fixture["directory"], fixture["executable"]
            require(all(type(i) is int and i > 0 for i in key[:3]), "invalid enrolled fixture identity")
            result.add(key)
    require(len(result) == 3 and len({k[2] for k in result}) == 3 and len({k[:2] for k in result}) == 2,
            "original three window identities unavailable")
    return result


def enrollment(fixtures):
    """Frames belong to each fresh signed phase; original receiver identities persist."""
    return sorted([dict(fixture, windows=[{key:value for key,value in member.items() if key != "frame"}
                                         for member in fixture["windows"]]) for fixture in fixtures],
                  key=lambda fixture: fixture["role"])


def verify_worker_grant(worker, raw, paths, root, package, *, nonce=None, phase=None, windows=None):
    image = worker["workerExecutable"]
    if not image.startswith("/private/tmp/nearpane-r4-product."):
        return
    suffix = "/profile/Nearpane/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"
    cohort_root = image.removesuffix(suffix)
    enrolled_nonce = cohort_root.removeprefix("/private/tmp/nearpane-r4-product.")
    require(uuid_text(enrolled_nonce) == enrolled_nonce and (nonce is None or uuid_text(nonce) == enrolled_nonce)
            and cohort_root + suffix == image, "invalid private product cohort path")
    root, paths = Path(root), set(paths)

    def indexed(relative, limit):
        name = relative.as_posix()
        require(name in paths and not relative.is_absolute() and ".." not in relative.parts, "missing original " + name)
        file = root/name
        require(not file.is_symlink() and root.resolve() in file.resolve(strict=True).parents
                and 0 < file.stat().st_size <= limit, "invalid original " + name)
        return file.read_bytes()

    records = []
    for name in paths:
        relative = PurePosixPath(name)
        if relative.name != "r4-cohort-request.json":
            continue
        message = indexed(relative,16384)
        grant = json.loads(message)
        if uuid_text(grant["nonce"]) == enrolled_nonce and (grant["hostPID"],grant["hostBirth"]) == (worker["hostPID"],worker["hostBirth"]):
            records.append((relative.parent, message, grant))
    require(len(records) == 1, "missing or ambiguous original Host grant")
    directory, message, grant = records[0]
    app = package["app"]

    def running_host(folder, enrollment):
        if app.get("build", 0) < 108:
            return
        seen = json.loads(indexed(folder/"running-host.json", 16384))
        path = PurePosixPath(worker["hostExecutable"])
        require(path.is_absolute() and str(path) == worker["hostExecutable"] and ".." not in path.parts
                and len(path.parts) >= 5 and path.parts[-3:] == ("Contents", "MacOS", "NearpaneHost")
                and path.parents[2].suffix.lower() == ".app" and seen.get("executable") == str(path)
                and seen.get("pid") == enrollment["hostPID"] and seen.get("birth") == enrollment["hostBirth"]
                and seen.get("cdhash") == enrollment["hostCDHash"] == app["hostCDHash"]
                and seen.get("identifier") == app["bundleIdentifier"] and seen.get("team") == gate.PRODUCT_SIGNING_TEAM
                and seen.get("version") == app["version"] and seen.get("build") == str(app["build"])
                and seen.get("source") == enrollment["sourceRevision"] == package["sourceRevision"],
                "running Host differs from the signed release or original enrollment")

    der = base64.b64decode(app["qualificationPublicKeyDER"],validate=True)
    require(hashlib.sha256(der).hexdigest() == app["qualificationPublicKeySHA256"]
            and uuid_text(grant["evidenceID"]) == uuid_text(app["qualificationEvidenceID"]) == uuid_text(raw["owner"]["evidence"])
            and grant["schema"] == 1 and grant["purpose"] == "nearpane.r4.signed-product-cohort.v1"
            and grant["phase"] in ("product","hostCrash","restartLifecycle")
            and directory.name == "host."+uuid_text(grant["challenge"]) and uuid_text(grant["challenge"]) != enrolled_nonce
            and uuid_text(grant["bootID"]) == uuid_text(raw["bootID"]) and grant["hostCDHash"] == worker["hostCDHash"]
            and grant["sourceRevision"] == package["sourceRevision"] and grant["workerSHA256"] == app["spacesWorkerSHA256"]
            and grant["profile"] == cohort_root + "/profile/Nearpane" and grant["profileInode"] > 0,
            "final public pin or original Host/worker/boot/profile changed")
    proof = indexed(directory/"r4-cohort-signature.der",128)
    signature(der,message,proof)
    running_host(directory, grant)
    require(indexed(directory/"r4-cohort-consumed.json",16384) == message, "Host did not consume these exact signed bytes")
    seal = json.loads(indexed(directory.parent/("r4-cohort-"+grant["phase"]+".json"),32768))
    require(seal["version"] == 2 and base64.b64decode(seal["payload"],validate=True) == message
            and base64.b64decode(seal["signature"],validate=True) == proof, "different signed cohort transcript")
    prior_phases = {"product":(), "hostCrash":("product",), "restartLifecycle":("product","hostCrash")}
    fixed = ("nonce","evidenceID","bootID","hostCDHash","workerSHA256","sourceRevision","profile",
             "profileDevice","profileInode","scope","home","controllerSHA256")
    stamps, challenges = {(grant["hostPID"],grant["hostBirth"])}, {uuid_text(grant["challenge"])}
    for prior_phase in prior_phases[grant["phase"]]:
        prior = json.loads(indexed(directory.parent/("r4-cohort-"+prior_phase+".json"),32768))
        prior_message = base64.b64decode(prior["payload"],validate=True)
        prior_proof = base64.b64decode(prior["signature"],validate=True)
        require(prior["version"] == 2 and len(prior_message) <= 16384 and len(prior_proof) <= 128, "invalid previous enrollment")
        signature(der, prior_message, prior_proof)
        first = json.loads(prior_message)
        source = first["hostPID"], first["hostBirth"]
        challenge = uuid_text(first["challenge"])
        running_host(directory.parent/("host."+challenge), first)
        require(first["schema"] == 1 and first["purpose"] == grant["purpose"] and first["phase"] == prior_phase
                and source not in stamps and challenge not in challenges and all(first[k] == grant[k] for k in fixed)
                and enrollment(first["fixtures"]) == enrollment(grant["fixtures"]),
                "Host restart changed the first enrolled cohort")
        stamps.add(source)
        challenges.add(challenge)
    config = indexed(directory/"config.json",262144)
    require(hashlib.sha256(config).hexdigest() == grant["configurationSHA256"], "original configuration changed")
    original = json.loads(config)
    require(uuid_text(original["nonce"]) == enrolled_nonce and original["purpose"] == grant["phase"]
            and original["profile"] + "/Nearpane" == grant["profile"]
            and participants(original["fixtures"]) == participants(grant["fixtures"]),
            "configuration differs from the signed fixed roster")
    require((phase is None or grant["phase"] == phase) and (windows is None or set(windows) ==
            {row[:3] for row in participants(grant["fixtures"])}), "observation used a different phase or original windows")
    if isinstance(windows, dict):
        for fixture in grant["fixtures"]:
            for member in fixture["windows"]:
                observed = windows[(fixture["pid"], fixture["birth"], member["number"])]
                if observed is None:
                    continue
                frame, space, visible = observed
                original_frame = [member["frame"][k] for k in ("x","y","width","height")]
                require(space == grant["home"] and visible and len(frame) == 4
                        and all(math.isfinite(i) and math.isfinite(j) and abs(i-j) <= 1 for i,j in zip(original_frame,frame)),
                        "original return membership or frame differs from the enrolled window")
    return grant
