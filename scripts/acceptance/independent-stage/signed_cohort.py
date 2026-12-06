#!/usr/bin/env python3
"""Supervise a sealed, installed R4 Host and three owned fixture windows on the operator's desktops."""
import argparse
import base64
from contextlib import ExitStack
import ctypes
import hashlib
import importlib
import json
import math
import os
from pathlib import Path
import stat
import subprocess
import sys
import time
import uuid

from evaluate import attach_lifecycle
from host_crash import (completed_profile, confirm_home_and_workers, full_product_handoff,
                        independent_readback, observe_foreign_baseline, readback_configuration, run_host_crash)
from operator_desktops import empty_pair, exclusive_activity, identify_pair, receipt, snapshot, twice, verified
from operator_mixed import hardware, quiet_enrollment
from physical_gestures import quiet_authority
from profile_return import worker_returns
from run import close_fixture, wait_fixture

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
APP = Path("/Applications/Nearpane.app")
HOST = APP / "Contents/MacOS/NearpaneHost"
IDS = {"FixtureA":"com.holdsnow.stage-engine-fixture-a", "FixtureB":"com.holdsnow.stage-engine-fixture-b",
       "Controller":"com.holdsnow.nearpane.independent-stage-controller",
       "SplitViewHelper":"com.holdsnow.nearpane.independent-stage-split-helper"}
PHASES = ("product", "hostCrash", "restartLifecycle")


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def candidate_app(path):
    app = Path(path)
    host = app / "Contents/MacOS/NearpaneHost"
    require(app.is_absolute() and app.suffix.lower() == ".app" and app == app.resolve(strict=True)
            and host == host.resolve(strict=True) and host.is_file(), "candidate app or Host path is redirected")
    return app


def write(path, obj):
    with path.open("x") as out:
        json.dump(obj, out, ensure_ascii=False, indent=2, allow_nan=False)
        out.write("\n")


def raw_file(path, *, limit, private=False):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as handle:
        s = os.fstat(fd)
        require(stat.S_ISREG(s.st_mode) and s.st_nlink == 1 and 0 < s.st_size <= limit
                and (not private or (s.st_uid == os.getuid() and stat.S_IMODE(s.st_mode) == 0o600)),
                "invalid regular evidence " + path.name)
        data = handle.read(limit + 1)
        require(len(data) == s.st_size, "incomplete evidence " + path.name)
        return data


def live_identity(pid, executable):
    require(type(pid) is int and pid > 1, "invalid live process identity")
    # proc_bsdinfo from the Darwin SDK. Require both the entire kernel record and the executable.
    class BSDInfo(ctypes.Structure):
        _fields_ = [("head", ctypes.c_uint32 * 12), ("command", ctypes.c_char * 48),
                    ("group", ctypes.c_uint32 * 6), ("sec", ctypes.c_uint64), ("usec", ctypes.c_uint64)]
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    info, path = BSDInfo(), ctypes.create_string_buffer(4096)
    require(lib.proc_pidinfo(pid, 3, 0, ctypes.byref(info), ctypes.sizeof(info)) == ctypes.sizeof(info)
            and info.head[3] == pid and info.head[5] == os.getuid() and info.sec > 0
            and lib.proc_pidpath(pid, path, len(path)) > 0 and Path(os.fsdecode(path.value)) == executable,
            "live PID/birth/executable unavailable")
    return info.sec * 1000000 + info.usec, info.head[4]


def stamp(child, executable):
    require(child.poll() is None,"original direct child exited")
    birth, parent = live_identity(child.pid, executable)
    require(child.poll() is None and parent == os.getpid(),"process is not the original direct child")
    return birth


def observed_release_host(observer, child, metadata, release, app=APP):
    host = app / "Contents/MacOS/NearpaneHost"
    birth = stamp(child, host)
    read = json.loads(subprocess.check_output([observer, "inspect-release", str(child.pid)], timeout=8))
    target, signed = read["target"], read["securedMetadata"]
    require(read["ok"] is True and read["issued"] is False and target["liveSignatureValid"] is True
            and target["uid"] == os.getuid() and target["pid"] == child.pid
            and target["birthSeconds"] * 1_000_000 + target["birthMicros"] == birth
            and target["executablePath"] == str(host) and target["bundlePath"] == str(app)
            and signed["identifier"] == target["bundleID"] == release.HOST_ID and signed["team"] == release.TEAM
            and signed["version"] == release.VERSION and signed["build"] == str(release.BUILD)
            and signed["source"] == metadata["sourceRevision"] and target["liveCDHash"] == metadata["hostCDHash"]
            and stamp(child, host) == birth, "Running Host differs from the frozen signed R4 candidate")
    return dict(signed, pid=child.pid, birth=birth, executable=target["executablePath"], cdhash=target["liveCDHash"])


def sha(data):
    return hashlib.sha256(data).hexdigest()


def sign_identity(path, identifier, release):
    release.bundle_signature(path, identifier, distribution=True)
    return release.arm64_cdhash(path)


def kit_subject(kit, pin, revision, release, *, feedback=False):
    require(kit == kit.resolve(strict=True) and (kit/"build.json").resolve(strict=True).parent == kit,
            "noncanonical fixture kit")
    raw = raw_file(kit/"build.json", limit=65536)
    require(sha(raw) == pin, "fixture kit manifest differs from approved digest")
    manifest = json.loads(raw)
    require(manifest.get("sourceRevision") == revision and manifest.get("sourceState") == "clean",
            "fixture kit was not built from the sealed revision")
    result = {}
    ids = dict(IDS, FeedbackFrames="com.holdsnow.nearpane.independent-stage-feedback") if feedback else IDS
    for name, ident in ids.items():
        bundle = kit/name if name in ("FeedbackFrames","SplitViewHelper") else kit/(name+".app")
        executable = bundle/"Contents/MacOS"/name if bundle != kit/name else bundle
        row = manifest["apps"][name]
        require(executable == executable.resolve(strict=True) and bundle == bundle.resolve(strict=True)
                and row["bundle"] == ident and row["sha256"] == release.sha(executable), "fixture kit bytes changed " + name)
        # Engineering kit has a Developer ID signature; notarization applies to the shipped Host and module.
        requirement = ('=anchor apple generic and identifier "' + ident
                       + '" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", "-R", requirement, bundle], check=True)
        result[name] = {"bundle":bundle, "binary":executable, "sha256":row["sha256"], "cdhash":release.arm64_cdhash(bundle)}
    return result


def uuid_text(value):
    u = uuid.UUID(value)
    require(u.int and value.lower() == str(u), "invalid canonical UUID")
    return str(u)


def normalize_grant(value):
    # Swift uses capitalized UUID strings. Preserve the signed request bytes for verification.
    def normalize(obj, field=None):
        if isinstance(obj, dict):
            return {k:normalize(v,k) for k,v in obj.items()}
        if isinstance(obj,list):
            return [normalize(v) for v in obj]
        if field in ("nonce","bootID","evidenceID","challenge","display","nativeSpace"):
            return uuid_text(obj)
        if field in ("pid","birth","number","index","schema","hostPID","hostBirth","profileDevice","profileInode","home"):
            require(type(obj) is int and obj >= 0, "bad integer " + field)
        if field in ("x","y","width","height"):
            require(type(obj) in (int,float) and math.isfinite(obj), "bad frame " + field)
        return obj
    return normalize(value)


def validate_request(data, expected):
    def unique(pairs):
        row = dict(pairs)
        require(len(row) == len(pairs), "duplicate grant attribute")
        return row
    actual = json.loads(data, object_pairs_hook=unique)
    require(normalize_grant(actual) == normalize_grant(expected), "grant differs from the independently observed cohort")


def grants_for(fixtures, engine):
    rows = engine["enrolledWindows"]
    require(len(rows) == 3 and len({w["number"] for w in rows}) == 3, "expected original A0,A1,B0")
    result = []
    for role, fixture in zip(("A","B"), fixtures, strict=True):
        windows = []
        for i,w in enumerate(fixture["windows"]):
            matches = [r for r in rows if all(r[k] == fixture[k] for k in ("pid","birth","directory","executable"))
                       and r["number"] == w["number"] and r["index"] == w["index"] == i]
            require(len(matches) == 1 and matches[0]["frame"][2] > 0 and matches[0]["frame"][3] > 0, "foreign window changed")
            windows.append({"index":i, "number":w["number"], "frame":dict(zip(("x","y","width","height"), matches[0]["frame"], strict=True))})
        require(len(windows) == (2 if role=="A" else 1), "unrecognized fixture roster")
        result.append({**{k:fixture[k] for k in ("pid","birth","directory","executable","cdhash")}, "role":role, "windows":windows})
    return result


def baseline(folder, config, controller, env, home):
    read = observe_foreign_baseline(controller, config, folder, env)
    require(read["nonce"] == config["nonce"] and read["status"] == "FOREIGN_BASELINE_OBSERVED" and read["cleanup"] is True
            and read["qualificationGranted"] is False and read["ordinaryHome"] == home and read["originalSpaceInventory"]
            and read["targetEnvironment"] == {"kernelBuild":"26A428","sipEnabled":True,"exactTarget":True}
            and all(type(read[k]) is int and read[k] == 0 for k in ("windowWrites","setupAXWrites","fixtureFocusCommands")),
            "incomplete read-only foreign baseline")
    return read


def verify_der(request, signature, public_der):
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        (d/"request").write_bytes(request)
        (d/"signature").write_bytes(signature)
        pem = b"-----BEGIN PUBLIC KEY-----\n" + base64.encodebytes(public_der) + b"-----END PUBLIC KEY-----\n"
        (d/"key.pem").write_bytes(pem)
        result = subprocess.run(["/usr/bin/openssl","dgst","-sha256","-verify",d/"key.pem","-signature",d/"signature",d/"request"],
                                capture_output=True)
        require(result.returncode == 0, "signature does not match the installed Host's authority")


def publish_der(path, data):
    # The Host polls this filename; it must never see a partial DER.
    stage = path.with_name("supervisor-verified.der")
    with stage.open("xb") as out:
        out.write(data)
        out.flush()
        os.fsync(out.fileno())
    # Darwin RENAME_EXCL publishes one completed file with link count one.
    importlib.import_module("publish-candidate").rename(stage,path,4)


def await_file(path, child, deadline):
    first_empty = None
    while child.poll() is None and time.monotonic() < deadline:
        try:
            entry = path.lstat()
        except FileNotFoundError:
            time.sleep(.08)
            continue
        if path.name == "r4-cohort-request.json" and entry.st_size == 0:
            # The Host exclusively creates the file before its single write. Only the same
            # freshly created, owner-only regular inode can be momentarily empty.
            require(stat.S_ISREG(entry.st_mode) and entry.st_uid == os.getuid() and entry.st_nlink == 1
                    and stat.S_IMODE(entry.st_mode) == 0o600, "invalid new request")
            now = time.monotonic()
            if first_empty is None:
                first_empty = (entry.st_dev,entry.st_ino,now)
            require((entry.st_dev,entry.st_ino)==first_empty[:2] and now-first_empty[2] < 1,
                    "original Host request stayed empty or changed")
            time.sleep(.02)
            continue
        if first_empty:
            require((entry.st_dev,entry.st_ino)==first_empty[:2],"original request was replaced")
        return raw_file(path, limit=65536, private=True)
    raise ValueError("fixture Host exited or timed out awaiting " + path.name)


class PhaseLauncher:
    def __init__(self, session, env, pin, metadata, plan, tools, children, original, hid, release, observer, on_launch=None, *, app=APP):
        self.session, self.env, self.pin, self.metadata = session, env, pin, metadata
        self.plan, self.tools, self.children, self.original = plan, tools, children, original
        self.hid, self.release, self.history = hid, release, []
        self.observer, self.on_launch = observer, on_launch
        self.app = app

    def adopt_returned_baseline(self, observed):
        # Called only after the normal Host's complete worker/WAL return and
        # independent physical readbacks. The original files remain intact.
        require(len(self.history) == 1 and self.history[0]["phase"] == "product"
                and observed["nonce"] == self.original["nonce"]
                and observed["ordinaryHome"] == self.original["ordinaryHome"]
                and observed["originalManagedDesktopTopology"] == self.original["originalManagedDesktopTopology"],
                "returned baseline is not the original product phase")
        key = lambda r: tuple(r[k] for k in ("pid", "birth", "number", "executable", "directory", "index"))
        require(len(observed["enrolledWindows"]) == 3
                and {key(r) for r in observed["enrolledWindows"]} == {key(r) for r in self.original["enrolledWindows"]},
                "returned baseline substituted an original fixture")
        self.original = observed

    def __call__(self, config, stdout, stderr):
        app, host = self.app, self.app / "Contents/MacOS/NearpaneHost"
        phase = config["purpose"]
        require(len(self.history) < len(PHASES) and phase == PHASES[len(self.history)], "out-of-order phase")
        support = self.session/"profile/Nearpane"
        require(config["profile"] == str(support.parent) and support == support.resolve(strict=True), "changed original profile")
        challenge = str(uuid.uuid4())
        folder = self.session/("host."+challenge)
        folder.mkdir(mode=0o700)
        config = dict(config, output=str(folder))
        path = folder/"config.json"
        write(path, config)
        config_sha = self.release.sha(path)
        request, pending, delivery = [folder/name for name in ("r4-cohort-request.json","r4-cohort-signature.pending","r4-cohort-signature.der")]
        installed = self.release.info(app)
        require((installed.get("CFBundleShortVersionString"), installed.get("CFBundleVersion"), installed.get("NearpaneSourceRevision"))
                == (self.release.VERSION, str(self.release.BUILD), self.metadata["sourceRevision"])
                and sign_identity(app, self.release.HOST_ID, self.release) == self.metadata["hostCDHash"],
                "Installed candidate changed before starting the original Host")
        importlib.import_module("publish-candidate").require_stopped(app)
        require(hardware() == self.hid, "physical input changed before Host startup")
        child = subprocess.Popen([host, "--independent-stage-signed-cohort", path], env=dict(self.env,NP_SPACES_LAUNCH_TRACE="1"),
                                 stdout=stdout, stderr=stderr, start_new_session=True)
        self.history.append({"phase":phase, "directory":str(folder), "pid":child.pid})
        try:
            deadline = time.monotonic() + 165
            raw = await_file(request, child, deadline)
            observer = self.session/"inspect-host"
            identity = observed_release_host(observer, child, self.metadata, self.release, app=app)
            write(folder/"running-host.json", identity)
            self.history[-1]["runningHost"] = identity
            if self.on_launch is not None:
                self.on_launch(child,folder)
            original_fixtures = grants_for(config["fixtures"], self.original)
            expected = {"purpose":"nearpane.r4.signed-product-cohort.v1", "schema":1, "phase":phase, "challenge":challenge,
                        "nonce":config["nonce"], "evidenceID":self.pin["evidenceID"], "bootID":self.plan["subject"]["boot"],
                        "configurationSHA256":config_sha, "controllerSHA256":self.tools["Controller"]["sha256"],
                        "systemHelperSHA256":self.tools["SplitViewHelper"]["sha256"], "profile":str(support),
                        "profileDevice":support.stat().st_dev, "profileInode":support.stat().st_ino,
                        "hostPID":child.pid,"hostBirth":stamp(child,host),"hostCDHash":self.metadata["hostCDHash"],
                        "workerSHA256":self.metadata["workerSHA256"],"sourceRevision":self.metadata["sourceRevision"],
                        "scope":{"display":self.plan["opening"]["display"],
                                 "nativeSpace":next(x["uuid"] for x in self.plan["cohort"]["pair"] if x["id"] == self.original["ordinaryHome"])},
                        "home":self.original["ordinaryHome"],"fixtures":original_fixtures}
            def check_live(label):
                require(not delivery.exists() and raw_file(request,limit=65536,private=True) == raw and self.release.sha(path) == config_sha
                        and hardware() == self.hid and stamp(child,host) == expected["hostBirth"], "Host request or console changed")
                require((support.stat().st_dev,support.stat().st_ino) == (expected["profileDevice"],expected["profileInode"])
                        and self.release.arm64_cdhash(app) == expected["hostCDHash"], "Host or original profile changed")
                for tool in self.tools.values():
                    require(self.release.sha(tool["binary"]) == tool["sha256"], "fixture control binary changed")
                for (_,owned), fixture in zip(self.children, original_fixtures, strict=True):
                    require(stamp(owned, Path(fixture["executable"])) == fixture["birth"]
                            and self.release.arm64_cdhash(Path(fixture["executable"])) == fixture["cdhash"], "foreign owner changed")
                read = baseline(folder/label, config, self.tools["Controller"]["binary"], self.env, expected["home"])
                require(read["originalSpaceInventory"] == self.original["originalSpaceInventory"]
                        and read["originalManagedDesktopTopology"] == self.original["originalManagedDesktopTopology"]
                        and grants_for(config["fixtures"], read) == original_fixtures, "original three windows did not return")
                validate_scenario(config,self.plan,self.observer,self.hid)
                validate_request(raw, expected)
            check_live("before-signing")
            write(folder/"supervisor-request-review.json", {"phase":phase,"challenge":challenge,"requestSHA256":sha(raw),
                                                           "configSHA256":config_sha,"status":"OBSERVED"})
            print(f"{phase}: verified request {request}; deliver external DER at {pending}",flush=True)
            signature = await_file(pending, child, deadline)
            require(8 < len(signature) <= 72, "invalid DER size")
            verify_der(raw, signature, base64.b64decode(self.pin["publicKeyDER"],validate=True))
            check_live("before-delivery")
            require(observed_release_host(observer, child, self.metadata, self.release, app=app) == identity,
                    "Running signed Host changed before grant delivery")
            publish_der(delivery,signature)
            self.history[-1].update(requestSHA256=sha(raw), signatureSHA256=sha(signature), hostBirth=expected["hostBirth"])
            return child,folder
        except BaseException:
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=15)
            raise


PRESSURE = {f"sidebarPressure{edge.title()}":edge for edge in ("left","right","top","bottom")}


def disposable_mode(scenario):
    if scenario in PRESSURE:
        return "signed-cohort-pressure","pressure"
    if scenario in ("sidebarPairGeometry","sidebarOverlapGeometry"):
        return "signed-cohort-geometry","geometry"
    return {"lastVisibleYellow":("signed-cohort-yellow-observe","yellow-observe"),
            "naturalSibling":("signed-cohort-sibling-count","sibling-count")}.get(scenario,("signed-cohort","ordinary"))


def validate_scenario(config,plan,observer,initial_hid):
    scenario = config["productScenario"]
    rapid = scenario == "rapidTakeover"
    fields = {"schema","nonce","purpose","productScenario","iterations","profile","output","fixtures","r4Controller","systemHelper","operatorRapid"}
    require(set(config) == fields and type(config["schema"]) is int and config["schema"] == 1
            and type(config["iterations"]) is int and config["iterations"] == 10 and config["purpose"] in PHASES
            and (scenario == "full" or config["purpose"] == "product" and scenario in ("mixedSelection","rapidTakeover","lastVisibleYellow","naturalSibling","physicalGestures","sidebarPairGeometry","sidebarOverlapGeometry",*PRESSURE)),
            "unexpected product scenario or configuration fields")
    expected = {"nonce":config["nonce"],"home":plan["cohort"]["home"],"pair":plan["cohort"]["pair"],
                "display":plan["opening"]["display"],"input":list(initial_hid),
                "protectedTopology":plan["opening"]["protectedTopology"]}
    require(config["operatorRapid"] == expected and all(type(c) is int for c in config["operatorRapid"]["input"]),
            "configuration changed the original operator display binding")
    if rapid:
        require(tuple(initial_hid) == hardware(), "rapid configuration changed the operator input")
        neighbor = plan["cohort"]["neighbor"]
        twice(lambda:snapshot(observer,[neighbor]),lambda r:r["stageManagerPreference"] == 0 and empty_pair(r,plan["opening"],[neighbor]))


def independent_review(phase_directory, candidate, kit, kit_manifest_sha256, operator, observer, *, app=APP):
    """Fresh public-key signer review. The caller must pin the kit digest independently of the request."""
    app = candidate_app(app)
    executable = app / "Contents/MacOS/NearpaneHost"
    folder = Path(phase_directory)
    session = folder.parent
    require(folder == folder.resolve(strict=True) and session.parent == Path("/private/tmp"), "noncanonical challenge")
    nonce = uuid_text(session.name.removeprefix("nearpane-r4-product."))
    challenge = uuid_text(folder.name.removeprefix("host."))
    require(session.name == "nearpane-r4-product."+nonce and folder.name == "host."+challenge, "invalid challenge path")
    profile = session/"profile"
    support = profile/"Nearpane"
    for item in (session,folder,profile,support,session/"A",session/"B"):
        st = item.lstat()
        require(stat.S_ISDIR(st.st_mode) and item == item.resolve(strict=True) and st.st_uid == os.getuid()
                and stat.S_IMODE(st.st_mode) == 0o700, "nonprivate fixture directory")
    release = importlib.import_module("public-release")
    candidate = Path(candidate).resolve(strict=True)
    subject = release.qualification_subject(candidate)
    package = json.loads((candidate/"package-verification.json").read_bytes())
    require(app == app.resolve(strict=True) and release.inventory_digest(app) == package["app"]["bundleTreeSHA256"]
            and sign_identity(app,release.HOST_ID,release) == subject["hostCDHash"] == package["app"]["hostCDHash"]
            and release.sha(executable) == package["app"]["executableSHA256"], "installed release differs")
    pin = release.validate_pin(release.info(app)[release.R4_PIN_KEY])
    vetted = kit_subject(Path(kit),kit_manifest_sha256,package["sourceRevision"],release)
    worker = support/"Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"
    require(worker == worker.resolve(strict=True) and release.sha(worker) == subject["workerSHA256"],"staged worker differs")
    sign_identity(worker,"com.holdsnow.nearpane.spaces-engine",release)
    sign_identity(worker.parents[2],"com.holdsnow.nearpane.module.spaces",release)
    enrollment = verified(Path(operator),observer)
    opening = enrollment["opening"]["desktop"]
    plan = receipt(Path(operator),"pair")
    now = snapshot(observer)["desktop"]
    require(plan.get("subject") == enrollment["subject"] and plan["opening"] == now
            and identify_pair(opening,now) == plan["cohort"],"different enrolled observer, boot or operator desktop")
    home = plan["cohort"]["home"]
    config_raw = raw_file(folder/"config.json",limit=65536,private=True)
    config = json.loads(config_raw)
    validate_scenario(config,plan,observer,hardware())
    require(config["nonce"] == nonce
            and config["profile"] == str(profile) and config["output"] == str(folder)
            and config["r4Controller"] == str(vetted["Controller"]["binary"])
            and config["systemHelper"] == str(vetted["SplitViewHelper"]["binary"]), "unrecognized Host configuration")
    request = folder/"r4-cohort-request.json"
    data = raw_file(request,limit=16384,private=True)
    grant = json.loads(data)
    host = grant["hostPID"]
    born, supervisor = live_identity(host,executable)
    require(supervisor > 1, "supervisor not observed")
    def live():
        require(live_identity(host,executable) == (born,supervisor), "challenge Host was replaced")
        for role, fixture in zip(("A","B"),config["fixtures"],strict=True):
            directory = session/role
            name = "Fixture"+role
            fixture_app = directory/(name+".app")
            exe = fixture_app/"Contents/MacOS"/name
            state = json.loads(raw_file(directory/"state.json",limit=65536,private=True))
            require(state["nonce"] == nonce and state.get("signedFixtureMode") == disposable_mode(config["productScenario"])[1]
                    and all("text" not in w for w in state["windows"]), "wrong disposable fixture mode")
            require(exe == exe.resolve(strict=True) and fixture["directory"] == str(directory) and fixture["executable"] == str(exe)
                    and release.sha(exe) == vetted[name]["sha256"] and release.arm64_cdhash(fixture_app) == vetted[name]["cdhash"]
                    and release.inventory_digest(fixture_app) == release.inventory_digest(vetted[name]["bundle"])
                    and fixture["cdhash"] == vetted[name]["cdhash"]
                    and live_identity(fixture["pid"],exe) == (fixture["birth"],supervisor),"unrelated fixture image or process")
    live()
    require(not (folder/"r4-cohort-signature.der").exists(), "challenge already answered")
    # The independently pinned Controller's baseline mode checks both membership directions, CG frame and visibility twice.
    measured = baseline(folder/("issuer-read-"+str(uuid.uuid4())),config,vetted["Controller"]["binary"],{"PATH":"/usr/bin:/bin:/usr/sbin:/sbin"},home)
    expected = {"schema":1,"purpose":"nearpane.r4.signed-product-cohort.v1","nonce":nonce,"challenge":challenge,
                "phase":config["purpose"],"bootID":plan["subject"]["boot"],"hostPID":host,"hostBirth":born,
                **subject,"sourceRevision":package["sourceRevision"],"profile":str(support),
                "profileDevice":support.stat().st_dev,"profileInode":support.stat().st_ino,"configurationSHA256":sha(config_raw),
                "controllerSHA256":vetted["Controller"]["sha256"],"systemHelperSHA256":vetted["SplitViewHelper"]["sha256"],
                "home":home,"scope":{"display":now["display"],"nativeSpace":next(x["uuid"] for x in now["ordinary"] if x["id"]==home)},
                "fixtures":grants_for(config["fixtures"],measured)}
    validate_request(data, expected)
    live()
    require(raw_file(request,limit=16384,private=True) == data and raw_file(folder/"config.json",limit=65536,private=True) == config_raw
            and snapshot(observer)["desktop"] == now, "signed subject changed during independent readback")
    return data,pin


def phase_evidence_names(history):
    files = []
    for record in history:
        phase = record["phase"]
        folder = Path(record["directory"]).name
        require(phase in PHASES and folder == "host."+uuid_text(folder.removeprefix("host.")), "invalid consumed phase")
        files.append("r4-cohort-"+phase+".json")
        if "runningHost" in record:
            files.append(folder + "/running-host.json")
        files.extend(folder+"/"+leaf for leaf in ("config.json","r4-cohort-request.json","r4-cohort-signature.der","r4-cohort-consumed.json"))
    return files


def lifecycle_packet(session, product, package, release, history, *, host_executable=None):
    """Index only this session's grants and original lifecycle evidence, excluding the private module/profile data."""
    name = "r4_same_profile_crash_recovery_and_lifecycle"
    crash = product["hostCrashReceipt"]
    restart = crash["restartReceipt"]
    physical = restart["profileReturn"]["matchingHostWorkers"]
    require(physical and len(physical) == len(restart["profileReturn"]["physicalReadbacks"]), "missing final original worker")
    logs = Path("product-crash")
    life = logs/"restart-product-result.json"
    facts = {key:{"raw":str(path),"status":"PASS"} for key,path in {
        "originalHostExited":logs/"host-crash-result.json","originalWorkerReturned":logs/"after-crash.json",
        "sameLedgerRestart":logs/"same-profile-restart.json","arrivalBeforeNextClick":life,
        "newWindowClosed":life,"fixtureExited":life,"walLeasesGuardian":"product-with-lifecycle.json",
        "createdSpaceCleanup":logs/f"after-restart-{len(physical)-1}.json"}.items()}
    paths = {f["raw"] for f in facts.values()}
    paths.update(str(logs/p) for p in ("ledger-before-crash.json","after-normal-released-wal.json","after-restart-released-wal.json"))
    for worker in (crash["normalProfileReturn"]["matchingHostWorkers"] + crash["crashedWorkerTerminal"]["workers"] + physical):
        for key in ("path","diagnostic"):
            relative = Path(worker[key])
            # Crash worker_returns(profile) uses support-relative paths, normal completed_profile uses session-relative.
            file = session/relative
            if not file.exists():
                file = session/"profile"/relative
            require(file == file.resolve(strict=True) and file.is_relative_to(session/"profile"/"Nearpane"), "unexpected worker evidence path")
            paths.add(str(file.relative_to(session)))
    paths.update(phase_evidence_names(history))
    for phase in history:
        folder = Path(phase["directory"]).relative_to(session)
        for leaf in ("config.json","r4-cohort-request.json","r4-cohort-signature.der","supervisor-request-review.json",
                     "before-signing/engine-result.json","before-delivery/engine-result.json"):
            paths.add(str(folder/leaf))
    require([p["phase"] for p in history] == list(PHASES), "incomplete signed phase sequence")
    from r4_lifecycle_gate import verify_lifecycle
    def verify_worker(worker, package):
        release.verify_installed_worker(worker,package,host_executable=host_executable)
    verify_lifecycle(facts,session,paths,package,verify_worker)
    observation = "lifecycle-observation.json"
    write(session/observation,{"schema":1,"scenario":name,"sourceRevision":package["sourceRevision"],
          "executableSHA256":package["app"]["executableSHA256"],"spacesWorkerSHA256":package["app"]["spacesWorkerSHA256"],
          "physicalConsole":True,"cleanup":True,"observations":facts})
    paths.add(observation)
    check = {"observation":observation,"evidence":[{"path":p,"sha256":release.sha(session/p)} for p in sorted(paths)]}
    release.verify_r4_proof(name,check,session,package,host_executable=host_executable)
    write(session/"lifecycle-evidence-index.json",check)


def aborted_return(controller, request, session, env, profile, *, app=APP):
    support = profile/"Nearpane"
    module = support/"Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule"
    # Read the process table even when the Host never wrote a ledger. A missing record does not establish exit.
    importlib.import_module("publish-candidate").require_stopped(app, module)
    authority = quiet_authority(profile)
    errors, workers = worker_returns(profile,list(support.glob("spaces-lifecycle-*.json")),required=False)
    write(session/"aborted-profile-authority.json",{"authority":authority,"workers":workers,"failures":errors})
    if not authority or errors or authority["terminalWorkers"] != len(workers):
        return False
    reads = []
    for i, worker in enumerate(workers):
        identity = {"pid":worker["pid"],"birth":worker["birth"],"executable":worker["workerExecutable"]}
        reads.append(independent_readback(controller,dict(request,worker=identity),session,f"final-worker-{i}",env))
    if not reads:
        reads.append(independent_readback(controller,request,session,"final-originals",env))
    return all(row.get("status") == "INDEPENDENT_READBACK_PASS" and row.get("cleanup") is True for row in reads)


def run(args):
    os.umask(0o077)
    require(os.getuid() != 0 and os.getuid() == os.geteuid() and os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4",
            "use the R4 preset as the console owner")
    app = candidate_app(getattr(args,"app",APP))
    host = app / "Contents/MacOS/NearpaneHost"
    native = args.scenario == "sidebarNativeOwnership"
    geometry = args.scenario in ("sidebarPairGeometry","sidebarOverlapGeometry")
    separate_observer = native or any(getattr(args,k,None) for k in ("sidebar_observer","sidebar_observer_sha256"))
    candidate_source = getattr(args,"candidate_source",None)
    card_driver = None
    if args.native_card_driver is not None or args.native_card_sha256 is not None:
        from signed_sidebar_native import checked_card_driver
        require(native,"controlled card input is scoped to native sidebar ownership")
        card_driver = checked_card_driver(args.native_card_driver,args.native_card_sha256)
    if native:
        require(candidate_source is not None, "supply the exact clean checkout of the sealed candidate")
        require(args.check_only or sys.stdin.isatty(), "a real operator terminal is required for the system mode change")
    if separate_observer:
        from signed_sidebar_native import checked_observer
        require(native or geometry, "the extra observation binary requires native ownership or geometry")
        sidebar_binary, sidebar_pin = checked_observer(args.sidebar_observer,args.sidebar_observer_sha256)
    if candidate_source:
        from signed_sidebar_native import frozen_release
        require(native or geometry or args.scenario in PRESSURE, "candidate-source requires a reviewed external sidebar measurement")
        release = frozen_release(candidate_source, args.candidate)
    else:
        release = importlib.import_module("public-release")
    if args.scenario == "physicalGestures":
        import signed_gesture_session
    output = args.candidate.resolve(strict=True)
    subject = release.qualification_subject(output)
    package = json.loads((output/"package-verification.json").read_bytes())
    require(app == app.resolve(strict=True) and release.inventory_digest(app) == package["app"]["bundleTreeSHA256"]
            and sign_identity(app,release.HOST_ID,release) == subject["hostCDHash"] == package["app"]["hostCDHash"]
            and release.sha(host) == package["app"]["executableSHA256"], "installed Host differs from the sealed candidate")
    pin = release.validate_pin(release.info(app)[release.R4_PIN_KEY])
    tools = kit_subject(args.kit,args.kit_manifest_sha256,package["sourceRevision"],release,feedback=args.scenario=="mixedSelection")
    publisher = importlib.import_module("publish-candidate")
    publisher.require_stopped(app)
    require(subprocess.check_output(["/usr/sbin/sysctl","-n","hw.model"],text=True).strip() == "Mac17,3"
            and subprocess.check_output(["/usr/bin/sw_vers","-buildVersion"],text=True).strip() == "26A428"
            and subprocess.check_output(["/usr/bin/csrutil","status"],text=True).strip() == "System Integrity Protection status: enabled.",
            "unqualified target hardware/build/SIP")
    if args.check_only:
        print(json.dumps({"status":"PACKAGE_AND_KIT_VERIFIED","sourceRevision":package["sourceRevision"],**subject}))
        return
    env = {k:v for k,v in os.environ.items() if k in ("HOME","USER","LOGNAME","TMPDIR","LANG","LC_ALL","__CF_USER_TEXT_ENCODING")}
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    nonce = str(uuid.uuid4())
    session = Path("/private/tmp")/("nearpane-r4-product."+nonce)
    with exclusive_activity(args.operator), ExitStack() as files:
        plan,hid = quiet_enrollment(args.operator,args.observer)
        session.mkdir(mode=0o700)
        print(str(session),flush=True)
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", HERE.parent/"public-000-session.swift",
                        "-o", session/"inspect-host"], check=True, timeout=120)
        profile = session/"profile"
        profile.mkdir(mode=0o700)
        report = {"schema":1,"nonce":nonce,"status":"UNKNOWN","qualificationGranted":False,"sourceRevision":package["sourceRevision"],
                  "hostCDHash":subject["hostCDHash"],"workerSHA256":subject["workerSHA256"],"hostExecutable":str(host),"staged":False,
                  "kitSHA256":args.kit_manifest_sha256,"physicalReturn":False,"fixtureExit":[]}
        children, engine, launcher, product, crash, child = [],None,None,{},None,None
        fixture_closure_safe = True
        home = plan["cohort"]["home"]
        ids = [x["id"] for x in plan["cohort"]["pair"]]
        config = {"schema":1,"nonce":nonce,"purpose":"product","productScenario":"physicalGestures" if native else args.scenario,"iterations":10,
                  "profile":str(profile),"fixtures":[],"r4Controller":str(tools["Controller"]["binary"]),
                  "systemHelper":str(tools["SplitViewHelper"]["binary"])}
        config["operatorRapid"] = {"nonce":nonce,"home":home,"pair":plan["cohort"]["pair"],
                                   "display":plan["opening"]["display"],"input":list(hid),
                                   "protectedTopology":plan["opening"]["protectedTopology"]}
        measurement = args.scenario in ("mixedSelection","rapidTakeover","lastVisibleYellow","naturalSibling")
        gesture = args.scenario == "physicalGestures"
        pressure = args.scenario in PRESSURE
        sidebar_observer = None
        gesture_observation = None
        frame_stack = files.enter_context(ExitStack())
        folder = None
        def capture(child,folder):
            nonlocal sidebar_observer
            if geometry or pressure or native:
                from signed_sidebar_geometry import Observer
                if native:
                    from signed_sidebar_native import NativeObserver as Observer
                if pressure:
                    from signed_sidebar_pressure import PressureObserver as Observer
                if separate_observer:
                    checked_observer(sidebar_binary,sidebar_pin["observerSHA256"],expected=sidebar_pin)
                    require(plan["subject"]["boot"] == sidebar_pin["boot"],"operator and sidebar observer boots differ")
                    name = "native-observer-identity.json" if native else "geometry-observer-identity.json"
                    write(folder/name,sidebar_pin)
                sidebar_observer = Observer(child,folder,sidebar_binary if separate_observer else args.observer,subject["hostCDHash"],host,env,frame_stack)
                return
            import feedback_capture
            feedback_capture.start(frame_stack,tools["FeedbackFrames"]["binary"],child.pid,folder)
        try:
            write(session/"operator-opening.json",plan)
            if pressure:
                from signed_sidebar_pressure import copy_tray
                copy_tray(output,session,release)
            staged = release.stage_qualification_fixture(output,profile/"Nearpane")
            require(staged["workerSHA256"] == subject["workerSHA256"] and quiet_authority(profile) is not None,
                    "original staged worker or authority unavailable")
            report["staged"] = True
            # Building/staging can take time. Recheck both empty desktops immediately before opening fixtures.
            fresh, fresh_hid = quiet_enrollment(args.operator,args.observer)
            require(fresh_hid == hid and fresh["opening"] == plan["opening"], "console changed during staging")
            for role,count,offset in (("A",2,0),("B",1,125 if args.scenario == "sidebarOverlapGeometry" else 560)):
                directory = session/role
                directory.mkdir(mode=0o700)
                name = "Fixture"+role
                tool = tools[name]
                fixture_app = directory/(name+".app")
                subprocess.run(["/usr/bin/ditto",tool["bundle"],fixture_app],check=True)
                exe = fixture_app/"Contents/MacOS"/name
                require(release.sha(exe) == tool["sha256"] and release.inventory_digest(fixture_app) == release.inventory_digest(tool["bundle"]),
                        "copied fixture differs")
                subprocess.run(["/usr/bin/codesign","--verify","--deep","--strict",fixture_app],check=True)
                require(release.arm64_cdhash(fixture_app) == tool["cdhash"] and hardware() == hid,"fixture signature or console changed")
                log = files.enter_context((directory/"fixture.log").open("x"))
                mode, expected_mode = disposable_mode(args.scenario)
                fixture = subprocess.Popen([exe,directory,nonce,str(count),str(offset),mode],env=env,
                                           stdout=log,stderr=log,start_new_session=True)
                children.append((directory,fixture))
                state = wait_fixture(directory,fixture,nonce,count)
                require(stamp(fixture,exe) == state["birth"] and state["bundle"] == IDS[name]
                        and state.get("signedFixtureMode") == expected_mode and all("text" not in window for window in state["windows"]), "fixture identity or data scope changed")
                config["fixtures"].append({"directory":str(directory),"executable":str(exe),"pid":fixture.pid,"birth":state["birth"],
                                           "windows":state["windows"],"cdhash":tool["cdhash"]})
            engine = baseline(session/"baseline",config,tools["Controller"]["binary"],env,home)
            if not gesture:
                # The three original fixture windows now exist. Keep every
                # supervised attempt, including product failures that return.
                receipt(args.operator, "measurement-" + nonce, {
                    "kind":"signedCohortReturn", "fixtureNonce":nonce, "subject":plan["subject"], "cohort":plan["cohort"],
                    "result":str(session/"supervisor-result.json"), "hostExecutable":str(host),
                    "sourceRevision":package["sourceRevision"], "hostCDHash":subject["hostCDHash"], "workerSHA256":subject["workerSHA256"]})
            launcher = PhaseLauncher(session,env,pin,dict(subject,sourceRevision=package["sourceRevision"]),plan,tools,
                                     children,engine,hid,release,args.observer,capture if geometry or pressure or native or args.scenario == "mixedSelection" else None,app=app)
            fixture_closure_safe = False
            with (session/"host.log").open("x") as out,(session/"host.stderr.log").open("x") as err:
                child, folder = launcher(config,out,err)
                if pressure:
                    sidebar_observer.pressure(session,config,engine,tools["Controller"]["binary"],env,children,lambda:hardware() == hid)
                if geometry:
                    sidebar_observer.collect(args.scenario == "sidebarOverlapGeometry",profile,lambda:hardware() == hid)
                if native:
                    sidebar_observer.collect_native(session,config,engine,tools["Controller"]["binary"],env,plan,args.observer,hid,card_driver)
                if gesture:
                    gesture_observation = signed_gesture_session.observe(session,folder,child,config,engine,plan,args.observer,
                                                                         dict(env,NEARPANE_GESTURE_TRACKPAD="bluetooth"),args.operator,app=app)
                result = child.wait(timeout=240)
                report["hostExit"] = result
            frame_stack.close()
            product = json.loads(raw_file(folder/"product-result.json",limit=16*1024*1024))
            require(product.get("hostPID") == child.pid and product.get("hostBirth") == launcher.history[0]["hostBirth"],
                    "returned Host differs from authorized child")
            if pressure:
                from signed_sidebar_pressure import finish
                finish(session,folder,config,product,engine,host,tools["Controller"]["binary"],env,result,sidebar_observer)
            elif geometry:
                from signed_sidebar_geometry import finish
                finish(session,folder,config,product,engine,host,tools["Controller"]["binary"],env,result,sidebar_observer)
            elif gesture or native:
                require(result == 0 and product.get("nonce") == nonce and product.get("productScenario") == "physicalGestures"
                        and product.get("purpose") == "product" and product.get("profile") == config["profile"]
                        and product.get("cleanup") is True,"signed gesture Host did not finish normally")
                proof = completed_profile(config,product,host)
                require(proof.get("matchingHostWorkers") and proof["matchingHostWorkers"] == proof["workers"]
                        and confirm_home_and_workers(tools["Controller"]["binary"],readback_configuration(engine,{},host,"home"),
                                                    proof,folder,"gesture-home-and-worker",env),"gesture Host worker or windows did not return")
                product["originalProfileReturn"] = proof
            elif measurement:
                from signed_selection import complete_arm
                complete_arm(session,folder,config,product,engine,host,tools["Controller"]["binary"],env,result)
            else:
                require(full_product_handoff(product,{"exit":result},config),"normal product handoff not confirmed")
                crash_dir = session/"product-crash"
                crash = run_host_crash(host,tools["Controller"]["binary"],config,engine,crash_dir,env,product,
                                       [f for _,f in children],signed_launcher=launcher)
                restart = crash.get("restartReceipt") or {}
                product.update(hostCrashReceipt=crash,sameProfileRestart=crash.get("sameProfileRestart","NOT_RUN"),
                               hostCrashRecovery="PASS" if crash.get("crashRecovery",{}).get("status") == "PASS"
                               and crash.get("crashedWorkerTerminal",{}).get("confirmed") is True else "UNKNOWN")
                if restart.get("started") and (crash_dir/"restart-product-result.json").is_file():
                    life = json.loads(raw_file(crash_dir/"restart-product-result.json",limit=16*1024*1024))
                    product = attach_lifecycle(product,life,{"exit":restart.get("hostExit")})
                write(session/"product-with-lifecycle.json",product)
                if restart:
                    write(crash_dir/"same-profile-restart.json",restart)
                if restart.get("cleanup") is True and restart.get("afterReadback") == "INDEPENDENT_READBACK_PASS":
                    fixture_closure_safe = True
                require(crash["status"] == "PASS" and crash["cleanup"] is True and restart.get("cleanup") is True
                        and product["hostCrashRecovery"] == product["sameProfileRestart"] == "PASS"
                        and product.get("lifecycleReceipt",{}).get("status") == "PRODUCT_LIFECYCLE_PASS",
                        "same-profile product lifecycle was not confirmed")
            fixture_closure_safe = True
            report["status"] = "PASS"
        except (OSError,KeyError,TypeError,ValueError,RuntimeError,subprocess.SubprocessError) as e:
            report["reason"] = str(e)
        finally:
            if pressure and sidebar_observer is not None and sidebar_observer.fixture_changes and not fixture_closure_safe:
                try:
                    sidebar_observer.restore_only(config,children)
                except (OSError,KeyError,ValueError,RuntimeError,subprocess.SubprocessError) as error:
                    report["fixtureReturnError"] = str(error)
            if child is not None and child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    report.update(status="UNKNOWN",reason="direct product Host did not exit")
            if engine and not fixture_closure_safe:
                # Re-read the same three originals and any actual workers before releasing even the fixture processes.
                try:
                    publisher.require_stopped(app)
                    request = readback_configuration(engine,{},host,"home")
                    if product and launcher and product.get("hostPID") == launcher.history[0]["pid"]:
                        proof = completed_profile(config,product,host)
                        fixture_closure_safe = confirm_home_and_workers(tools["Controller"]["binary"],request,proof,session,"final-abort",env)
                    if not fixture_closure_safe:
                        fixture_closure_safe = aborted_return(tools["Controller"]["binary"],request,session,env,profile,app=app)
                except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError,RuntimeError) as e:
                    report["returnError"] = str(e)
            report["phases"] = launcher.history if launcher else []
            report["physicalReturn"] = bool(engine and fixture_closure_safe)
            if fixture_closure_safe:
                report["fixtureExit"] = [dict(close_fixture(d,f,nonce),role=d.name) for d,f in children]
                try:
                    report["returnedDesktops"] = twice(lambda:snapshot(args.observer,ids),lambda row:empty_pair(row,plan["opening"],ids)
                                                      and row.get("stageManagerPreference") == 0)
                except (OSError,ValueError,subprocess.SubprocessError) as e:
                    report.update(status="UNKNOWN",returnError=str(e))
            end_hid = hardware()
            report["hidBefore"],report["hidAfter"] = list(hid),list(end_hid)
            report["hardwareUnchanged"] = end_hid == hid
            if ((not (gesture or native) and not report["hardwareUnchanged"]) or not report["physicalReturn"] or len(report["fixtureExit"]) != 2
                    or any(row["exit"] != 0 or row["command"] not in ("ownedWindowQuit","alreadyExited") for row in report["fixtureExit"])):
                report["status"] = "UNKNOWN"
            gesture_returned = (gesture and gesture_observation is not None and report["physicalReturn"] and
                                len(report["fixtureExit"]) == 2 and len(report.get("returnedDesktops",[])) == 2)
            if report["status"] == "PASS" or gesture_returned:
                try:
                    if pressure:
                        from signed_sidebar_pressure import archive
                        archive(session,folder,report,release)
                    elif geometry:
                        from signed_sidebar_geometry import archive
                        archive(session,folder,report,release)
                    elif native:
                        from signed_sidebar_native import archive
                        archive(session,folder,report,package,release,sidebar_observer,product)
                    elif gesture:
                        signed_gesture_session.finalize(session,folder,gesture_observation,product,report,package,release)
                    elif measurement:
                        from signed_selection import archive_arm
                        archive_arm(session,folder,report,config,product,engine,plan,package,release)
                    else:
                        lifecycle_packet(session,product,package,release,launcher.history,host_executable=host)
                except (OSError,ValueError,KeyError,TypeError,RuntimeError) as e:
                    report.update(status="UNKNOWN",reason="release evidence readback failed: " + str(e))
            write(session/"supervisor-result.json",report)
        print(json.dumps({"status":report["status"],"session":str(session),"reason":report.get("reason")}),flush=True)
        require(report["status"] == "PASS","see signed cohort receipts")
        return session


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("candidate","kit","operator","observer"):
        parser.add_argument("--"+name,type=Path,required=True)
    parser.add_argument("--app",type=Path,default=APP,help="Actual signed candidate app; defaults to /Applications/Nearpane.app")
    parser.add_argument("--sidebar-observer",type=Path,help="Audited external native sidebar observation binary")
    parser.add_argument("--sidebar-observer-sha256",help="Reviewed SHA-256 of the external native observation binary")
    parser.add_argument("--candidate-source",type=Path,help="Exact clean candidate source for external sidebar ownership, geometry or pressure observation")
    parser.add_argument("--native-card-driver",type=Path,help="Audited original-card AXPress driver for sidebarNativeOwnership")
    parser.add_argument("--native-card-sha256",help="Approved SHA-256 of the signed original-card driver")
    parser.add_argument("--scenario",choices=("full","mixedSelection","rapidTakeover","lastVisibleYellow","naturalSibling","physicalGestures","sidebarNativeOwnership","sidebarPairGeometry","sidebarOverlapGeometry",*PRESSURE),default="full")
    parser.add_argument("--kit-manifest-sha256",required=True)
    parser.add_argument("--check-only",action="store_true",help="Verify package, installed bytes, kit and platform without opening windows")
    run(parser.parse_args())
