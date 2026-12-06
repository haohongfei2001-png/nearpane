"""Measure real sidebar group geometry on the original, signed three-window Host."""
import json
import os
from pathlib import Path
import selectors
import subprocess
import time

from signed_cohort import raw_file, require, write, phase_evidence_names, await_file
from r4_sidebar_evidence import bound_sample, group_layout, group_return, uuid, visible_pair_layout


class Observer:
    def __init__(self, child, folder, binary, cdhash, host, env, stack):
        self.folder, self.child = folder, child
        self.host = Path(host)
        config = json.loads(raw_file(folder/"config.json", limit=262144, private=True))
        self.session = uuid(config["nonce"])
        self.scope = {"hostPID":child.pid, "hostExecutable":str(host), "hostCDHash":cdhash}
        self.process = subprocess.Popen([binary, str(child.pid), host, cdhash, folder/"config.json",
            "com.apple.AppleMultitouchTrackpad"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=stack.enter_context((folder/"sidebar-observer.stderr.log").open("xb")))
        stack.callback(self.close)
        ready = self.read(None, "sidebar-observer-enrollment.json")
        require(ready.get("status") == "ENROLLED" and ready["pid"] == child.pid and uuid(ready["nonce"]) == self.session
                and ready["cdhash"] == cdhash, "original readonly observer did not enroll the three live windows")
        self.scope["hostBirth"] = ready["birth"]
        self.home = ready["home"]
        self.windows = {(f["pid"],f["birth"],w["number"]) for f in config["fixtures"] for w in f["windows"]}
        self.results = []

    def close(self):
        if not self.process.stdin.closed:
            self.process.stdin.close()
        try:
            self.process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=3)
        self.process.stdout.close()

    def read(self, command, name):
        if command:
            self.process.stdin.write(command.encode()+b"\n")
            self.process.stdin.flush()
        with selectors.DefaultSelector() as poll:
            poll.register(self.process.stdout,selectors.EVENT_READ)
            require(poll.select(6),"sidebar observer timed out")
        line = self.process.stdout.readline(1024*1024)
        require(line.endswith(b"\n"),"incomplete sidebar observer sample")
        with (self.folder/name).open("xb") as stream:
            stream.write(line)
        return json.loads(line)

    def collect(self, overlap, profile, current):
        ledger_files = lambda: list(profile.rglob("stage-visibility-v1.json"))
        for label in ("singleton", "overlap" if overlap else "pair"):
            case = {"restored":[], "checkpoints":[]}
            samples = []
            for step in ("visible","held","restored1","restored2"):
                stem = "sidebar-"+label+"-"+step
                request_file = self.folder/(stem+".request.json")
                request = json.loads(await_file(request_file,self.child,time.monotonic()+40))
                require(current(),"operator input changed before sidebar sampling")
                require(request["hostPID"] == self.scope["hostPID"] and request["hostBirth"] == self.scope["hostBirth"]
                        and uuid(request["nonce"]) == self.session and "host."+uuid(request["challenge"]) == self.folder.name
                        and request["case"] == label and request["step"] == step, "mismatched original Host checkpoint")
                metadata = {k:uuid(request[k]) for k in ("group","selected","generation")}
                if step == "visible":
                    case.update(metadata)
                require(all(case[k] == v for k,v in metadata.items()), "changed owner or member during geometry case")
                ledger, = ledger_files()
                before = raw_file(ledger,limit=2*1024*1024)
                frozen = json.loads(before)
                require(uuid(frozen["owner"]["generation"]) == case["generation"] and frozen.get("pending") is None,
                        "different or pending actual worker WAL")
                accepted = False
                deadline = time.monotonic()+10
                attempts = 0
                while time.monotonic()<deadline:
                    name = stem+f".read-{attempts}.json"
                    attempts += 1
                    row = self.read("sidebar-groups",name)
                    if row.get("event") == "sidebarGroupRead":
                        bound_sample(row,self.scope,self.session)
                        require(row["home"] == self.home and
                                {(m["pid"],m["birth"],m["number"]) for m in row["members"]} == self.windows,
                                "different original document or desktop")
                        try:
                            if step == "visible" and label != "singleton":
                                require(visible_pair_layout(row,case["group"]) == label, "wrong visible group geometry class")
                            elif step == "held":
                                require(group_layout(samples[0],row,frozen,case["group"]) == label, "wrong actual geometry class")
                            elif step == "restored2":
                                group_return(samples[0],samples[1],[samples[2],row],saved_ledger,case["group"],case["selected"])
                        except (ValueError,KeyError,TypeError):
                            if step not in ("visible","held","restored2"):
                                raise
                        else:
                            accepted = True
                            break
                    time.sleep(.08)
                require(accepted and before == raw_file(ledger,limit=2*1024*1024), "original read or stable owner unavailable at "+stem)
                samples.append(row)
                wal_name = stem+".wal.json"
                with (self.folder/wal_name).open("xb") as out:
                    out.write(before)
                case["checkpoints"].append({"request":request_file.name,"wal":wal_name,"sample":name})
                if step == "held":
                    saved_ledger = frozen
                    case["ledger"] = wal_name
                if step.startswith("restored"):
                    case["restored"].append(name)
                else:
                    case[step] = name
                require(current(),"operator took over before next sidebar action")
                temporary = self.folder/(stem+".ack.pending")
                write(temporary,{"request":request["request"]})
                os.link(temporary,self.folder/(stem+".ack.json"))
                temporary.unlink()
            case["selectedMember"] = case.pop("selected")
            self.results.append(case)


def finish(session,folder,config,product,engine,host,controller,env,code,observer):
    from host_crash import completed_profile, confirm_home_and_workers, readback_configuration
    require(code == 0 and product["status"] == "SIDEBAR_GEOMETRY_HOST_RETURNED" and product["cleanup"] is True
            and len(observer.results) == 2, "original signed Host geometry session or return incomplete")
    proof = completed_profile(config,product,host)
    require(proof["matchingHostWorkers"] and proof["matchingHostWorkers"] == proof["workers"] and
            confirm_home_and_workers(controller,readback_configuration(engine,{},host,"home"),proof,folder,"geometry-home",env),
            "original three-window return, worker terminal or owned Space cleanup unavailable")
    for case in observer.results:
        matches = [(w,read) for w,read in zip(proof["workers"],proof["physicalReadbacks"],strict=True)
                   if Path(w["path"]).name == "spaces-lifecycle-"+case["generation"]+".json"]
        require(len(matches) == 1,"original case worker did not return")
        worker, read = matches[0]
        case.update(worker=worker, nonce=config["nonce"], homeRead="geometry-home-"+str(proof["workers"].index(worker))+".json")
        require(read["cleanup"] is True,"worker return was incomplete")
    write(folder/"sidebar-geometry-cases.json",{"cases":observer.results,"profileReturn":proof})


def archive(session,folder,report,release):
    from signed_selection import copy_original
    require(report["physicalReturn"] is True and len(report["returnedDesktops"]) == 2 and
            len(report["fixtureExit"]) == 2 and all(r["exit"] == 0 for r in report["fixtureExit"]),
            "fixture exit and both original empty desktops required")
    capture = json.loads((folder/"sidebar-geometry-cases.json").read_bytes())
    proof = capture["profileReturn"]
    directory = session/"sidebar-evidence"
    directory.mkdir(mode=0o700)
    kept = {}
    def keep(path, expected=None):
        relative = str(path.relative_to(session))
        destination = directory/relative
        if relative not in kept:
            kept[relative] = copy_original(path,destination,session,release,expected)
        return relative
    for name in phase_evidence_names(report["phases"]):
        keep(session/name)
    keep(session/"operator-opening.json")
    if (folder/"geometry-observer-identity.json").exists():
        keep(folder/"geometry-observer-identity.json")
    keep(folder/"config.json")
    keep(folder/"product-result.json")
    keep(session/"host.stderr.log")
    for name in ("before-signing","before-delivery"):
        keep(folder/name/"engine-result.json")
    for path in folder.glob("r4-press-*.json"):
        keep(path)
    for worker in proof["workers"]:
        for key,digest in (("path","sha256"),("diagnostic","diagnosticSHA256")):
            keep(session/worker[key],worker[digest])
    for case in capture["cases"]:
        for key in ("ledger","held","visible","homeRead"):
            case[key] = keep(folder/case[key])
        case["restored"] = [keep(folder/v) for v in case["restored"]]
        for point in case["checkpoints"]:
            for k,v in tuple(point.items()):
                point[k] = keep(folder/v)
        # Preserve the audited external AX action for the original requested member,
        # including its actual result, panel identity and checks on the retained button.
        prefix = "held-window:"+case["selectedMember"]
        found = []
        for path in folder.glob("r4-press-*.result.json"):
            row = json.loads(path.read_bytes())
            if str(row.get("selectedIdentifier","")).lower() == prefix and row.get("issued") is True:
                found.append(path)
        require(len(found)==1,"unique real AX input on the designated member was not recorded")
        case["press"] = keep(found[0])
        case["pressRequest"] = keep(found[0].with_name(found[0].name.replace(".result.json",".request.json")))
    write(directory/"geometry.json",{"cases":capture["cases"]})
    kept["geometry.json"] = release.sha(directory/"geometry.json")
    actual = json.loads((folder/"config.json").read_bytes())["productScenario"]
    write(session/"sidebar-geometry-index.json",{"files":kept,"scenario":actual,"nonce":report["nonce"]})


def assemble(candidate,arms,output,candidate_source=None):
    import importlib
    from signed_selection import copy_original
    from r4_sidebar_evidence import verify_disjoint, verify_geometry_cases

    require(os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "original R4 release preset required")
    if candidate_source:
        from signed_sidebar_native import frozen_release
        release = frozen_release(candidate_source,candidate)
    else:
        release = importlib.import_module("public-release")
    release.qualification_subject(candidate)
    package = json.loads((candidate/"package-verification.json").read_bytes())
    output.mkdir(mode=0o700)
    cases, files, sessions, scenarios = [], {}, set(), set()
    for arm in arms:
        arm = arm.resolve(strict=True)
        index = json.loads((arm/"sidebar-geometry-index.json").read_bytes())
        label = uuid(index["nonce"])
        require(label not in sessions and arm.name == "nearpane-r4-product."+label, "reused original session")
        sessions.add(label)
        scenarios.add(index["scenario"])
        for name, digest in index["files"].items():
            rel = Path(name)
            require(not rel.is_absolute() and ".." not in rel.parts, "invalid attachment path")
            dest = str(Path(label)/rel)
            files[dest] = copy_original(arm/"sidebar-evidence"/rel,output/dest,arm/"sidebar-evidence",release,digest)
        packet = json.loads((output/label/"geometry.json").read_bytes())
        for case in packet["cases"]:
            require(uuid(case["nonce"]) == label,"foreign case")
            for key in ("visible","held","ledger","homeRead","press","pressRequest"):
                case[key] = label+"/"+case[key]
            case["restored"] = [label+"/"+path for path in case["restored"]]
            case["checkpoints"] = [{k:label+"/"+v for k,v in point.items()} for point in case["checkpoints"]]
            cases.append(case)
    require(scenarios == {"sidebarPairGeometry","sidebarOverlapGeometry"},"separately enrolled unequal and overlapping pairs required")
    packet = {"cases":cases}
    verify_geometry_cases(packet,output,set(files),package,release.verify_installed_worker)
    write(output/"geometry-and-order.json",packet)
    files["geometry-and-order.json"] = release.sha(output/"geometry-and-order.json")
    pair, = [r for r in cases if r["checkpoints"][0]["request"].endswith("sidebar-pair-visible.request.json")]
    disjoint = {"case":pair}
    verify_disjoint(disjoint,output,set(files),package,release.verify_installed_worker)
    write(output/"visible-and-held.json",disjoint)
    files["visible-and-held.json"] = release.sha(output/"visible-and-held.json")
    write(output/"geometry-evidence-index.json",{"visibleHeldDisjoint":{"status":"PASS","raw":"visible-and-held.json"},
                                                 "geometryAndOrder":{"status":"PASS","raw":"geometry-and-order.json"},
                                                 "evidence":[{"path":k,"sha256":v} for k,v in sorted(files.items())]})


if __name__ == "__main__":
    import argparse
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate",type=Path,required=True)
    parser.add_argument("--candidate-source",type=Path,help="Exact clean source of the sealed candidate")
    parser.add_argument("--pair-session",type=Path,required=True)
    parser.add_argument("--overlap-session",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    ns = parser.parse_args()
    assemble(ns.candidate,[ns.pair_session,ns.overlap_session],ns.output,ns.candidate_source)
