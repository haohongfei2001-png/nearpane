#!/usr/bin/env python3
"""Collect installed sidebar pressure after returning the original three-window worker."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

from signed_cohort import HERE, PRESSURE, await_file, phase_evidence_names, raw_file, require, stamp, write
from signed_sidebar_geometry import Observer
from host_crash import completed_profile, confirm_home_and_workers, readback_configuration
from r4_sidebar_evidence import bound_sample, cards, external_pressure, fully_inside, pressure_scroll, uuid
from r4_sidebar_controls_evidence import file_control_ids


def emit_signal(folder, stem, row):
    pending = folder/(stem+".pending")
    write(pending,row)
    os.link(pending,folder/(stem+".ack.json"))
    pending.unlink()


def fixture_command(folder, child, original, nonce, action, capture=None):
    def state():
        require(stamp(child,Path(original["executable"])) == original["birth"],"fixture changed at pressure command")
        raw = raw_file(folder/"state.json",limit=262144,private=True)
        obj = json.loads(raw)
        require(obj["nonce"] == nonce and obj["pid"] == child.pid and obj["birth"] == original["birth"] and
                obj["signedFixtureMode"] == "pressure","pressure fixture no longer original")
        return obj,raw
    before,_ = state()
    seq = before["commandSequence"]+1
    numbers = [w["number"] for w in original["windows"]]
    data = dict(action=action,index=0,sequence=seq,pid=child.pid,birth=original["birth"],nonce=nonce,originalNumbers=numbers)
    with tempfile.NamedTemporaryFile(mode="w",dir=folder,delete=False) as out:
        json.dump(data,out)
    os.replace(out.name,folder/"command.json")
    deadline = time.monotonic()+4
    while time.monotonic()<deadline:
        seen,raw = state()
        if seen["commandSequence"] == seq:
            docs = seen["windows"]
            count = len(numbers)+(5 if len(numbers)==2 and action=="pressureEight" else 0)
            require(len(docs)==count and [r["number"] for r in docs[:len(numbers)]]==numbers
                    and len({r["number"] for r in docs})==count and all(r["number"]>0 and r["index"]==i
                    and not r["miniaturized"] and bool(r["visible"])==(action!="pressureZero") for i,r in enumerate(docs)),
                    "original receipt did not confirm requested disposable fixture state")
            if capture is not None:
                with capture.open("xb") as out: out.write(raw)
            return seen
        require(seen["commandSequence"]<seq,"another fixture command took over")
        time.sleep(.05)
    raise ValueError("original pressure fixture did not acknowledge "+action)


def visible(rows):
    return {key for key,r in rows.items() if r.get("viewport") and fully_inside(r["frame"],r["viewport"])}


def file_moves(rows, missing, sweep):
    # Prioritize a measured clipped cell. Unmaterialized history lies along the
    # two-column warehouse's vertical axis. Try another axis only when the
    # original NSScrollView positively reports an absent bar or a reached end.
    ranked = []
    for key in sorted(missing & rows.keys()):
        cell,clip = rows[key]["frame"],rows[key].get("viewport")
        if not clip: continue
        displacement = [min(0,cell[i]-clip[i])+max(0,cell[i]+cell[i+2]-clip[i]-clip[i+2]) for i in (0,1)]
        for i, distance in enumerate(displacement):
            if abs(distance) > .5:
                ranked.append((sum(abs(x) for x in displacement),abs(distance),
                               ("horizontal","vertical")[i],"forward" if distance>0 else "backward"))
    moves = [(axis,direction) for _,_,axis,direction in sorted(ranked)]
    return list(dict.fromkeys(moves + sweep))


class PressureObserver(Observer):
    fixture_changes = False

    def restore_only(self,config,children,record=False):
        return [fixture_command(folder,child,fixture,config["nonce"],"pressureRestore",
                                self.folder/f"pressure-return-{folder.name}.json" if record else None)
                for (folder,child),fixture in zip(children,config["fixtures"],strict=True)]

    def pressure(self,session,config,engine,controller,env,children,current):
        edge = PRESSURE[config["productScenario"]]
        profile, folder = Path(config["profile"]), self.folder
        self.edge, self.stages = edge, []
        original = None

        def wait(stem):
            nonlocal original
            row = json.loads(await_file(folder/(stem+".request.json"),self.child,time.monotonic()+45))
            require(current() and row["hostPID"]==self.child.pid and row["hostBirth"]==self.scope["hostBirth"] and
                    uuid(row["nonce"])==self.session and folder.name=="host."+uuid(row["challenge"]) and row["edge"]==edge,
                    "pressure Host or operator changed")
            generation = uuid(row["originalGeneration"])
            require(original is None or original==generation,"worker generation changed")
            original = generation
            return row

        sequence = 0
        def read():
            nonlocal sequence
            sequence += 1
            name = f"pressure-{sequence:03d}.json"
            require(current(),"hardware takeover before sidebar pressure observation")
            sample = self.read("sidebar-controls",name)
            bound_sample(sample,self.scope,self.session,"sidebarControlRead")
            require(sample["home"]==self.home and sample["stageManagerEnabled"] is False,"pressure home or native mode changed")
            return name,sample

        def obtain(predicate):
            deadline = time.monotonic()+8
            while time.monotonic()<deadline:
                name,sample = read()
                if predicate(sample): return name,sample
                time.sleep(.12)
            raise ValueError("stable native panel/documents did not match original pressure stage")

        def mutate(action,index):
            require(current(),"hardware takeover before controlled fixture operation")
            self.fixture_changes=True
            return [fixture_command(directory,child,entry,config["nonce"],action,folder/f"pressure-{index}-{directory.name}.state.json")
                    for (directory,child),entry in zip(children,config["fixtures"],strict=True)]

        req=wait("pressure-files")
        file_name,sample=obtain(lambda s: any(r["identifier"].startswith("file-board-item-") for r in s["controls"]))
        panel,={r["panel"] for r in sample["controls"] if r["identifier"].startswith("file-board-item-")}
        life,=list(profile.rglob("spaces-lifecycle-"+original+".json"))
        result=folder/"release-files.json"
        subprocess.run([sys.executable,HERE.parents[1]/"r4_sidebar_controls_evidence.py","release-files","--enrollment",
                        folder/"sidebar-observer-enrollment.json","--lifecycle",life,"--window",str(panel),"--output",result],
                       check=True,timeout=55)
        file_receipt=json.loads(result.read_bytes())
        require(file_receipt.get("schema")==2,"current pressure requires the independent file board")
        files=file_control_ids(file_receipt)
        require(len(files)>2 and current(),"original file population missing or interrupted")
        emit_signal(folder,"pressure-files",{"request":req["request"]})
        req=wait("pressure-returned")
        identity=dict(hostPID=self.child.pid,hostBirth=self.scope["hostBirth"])
        archive=completed_profile(config,identity,self.host)
        require(len(archive["workers"])==1 and archive["matchingHostWorkers"]==archive["workers"] and
                confirm_home_and_workers(controller,readback_configuration(engine,{},self.host,"home"),archive,folder,"before-pressure",env),
                "original worker terminal and independent three-window home required before changing fixture count")
        self.worker=archive["workers"][0]
        before=mutate("pressureZero",0)
        emit_signal(folder,"pressure-returned",{"request":req["request"]})
        with tempfile.TemporaryDirectory() as build:
            scroll=Path(build)/"controls"
            subprocess.run(["xcrun","swiftc","-parse-as-library",HERE/"r4-sidebar-controls.swift","-o",scroll],check=True)
            for index,count in enumerate((0,3,8,0)):
                stem=f"pressure-stage-{index}"
                req=wait(stem)
                expected={(r["pid"],r["birth"],r["number"]) for r in req["groups"]}
                real={(f["pid"],f["birth"],w["number"]) for f in before for w in f["windows"] if w["visible"]}
                require(req["count"]==count==len(expected)==len(req["groups"])==len({uuid(r["group"]) for r in req["groups"]})
                        and expected==real,"group directory does not match the owned native documents")
                target={f"{p}:{n}" for p,_,n in expected}
                def matches(row):
                    docs={(r["pid"],r["birth"],r["number"]) for r in row["documents"] if r["onscreen"] and
                          not r["minimized"] and r["spaces"]==[self.home]}
                    card=cards(row,"current-desktop-window:")
                    return row.get("additionalOrdinaryCount")==0 and docs==expected and len(row["documents"])==count and set(card)<=target and (
                        not count or bool(visible(card))) and any(r["panel"]==panel and
                        r["identifier"].startswith("file-board-item-") for r in row["controls"])
                name,sample=obtain(matches)
                stage={"samples":[name],"projection":stem+".request.json","fixtures":[f"pressure-{index}-{role}.state.json" for role in ("A","B")],"scroll":[]}
                self.stages.append(stage)
                def scroll_to(required,category,axis):
                    nonlocal sample
                    reached=set()
                    sweep=[("vertical","forward"),("horizontal","forward"),("vertical","backward"),("horizontal","backward")]
                    for step in range(36 if category=="file" else 20):
                        if category=="group":
                            rows=cards(sample,"current-desktop-window:")
                        else:
                            rows={r["identifier"].lower():r for r in sample["controls"] if r["identifier"].startswith("file-board-item-")}
                        shown=visible(rows)
                        reached.update(shown)
                        if required<=reached: return
                        require(shown and current(),"no original fully visible anchored control for scroll")
                        anchor=rows[sorted(shown)[0]]
                        moves = file_moves(rows,required-reached,sweep) if category=="file" else [(axis,"forward")]
                        for seek,direction in moves:
                            require(current(),"console changed before original native scroll")
                            info=subprocess.run([scroll,"pressure-scroll",str(self.child.pid),str(self.scope["hostBirth"]),self.host,
                                 self.scope["hostCDHash"],str(panel),self.session,uuid(req["challenge"]),seek,anchor["identifier"],direction],
                                 capture_output=True,timeout=5)
                            if info.returncode == 0: break
                            reason = info.stderr.decode(errors="replace")
                            write(folder/f"pressure-{index}-{category}-{step}-{seek}-{direction}-unknown.json",{"reason":reason})
                            if category!="file" or reason not in ("innerScrollbarAbsent","innerScrollAtBoundary"):
                                raise ValueError("original scrollbar observation or operation failed: "+reason)
                            if (seek,direction)==sweep[0]:
                                sweep = sweep[1:]+sweep[:1]
                        else:
                            raise ValueError("no original native scrollbar can reach the remaining files")
                        action=f"pressure-{index}-{category}-scroll-{step}.json"
                        with (folder/action).open("xb") as stream: stream.write(info.stdout)
                        stage["scroll"].append(action)
                        receipt=json.loads(info.stdout)
                        before_sample=sample
                        def completed(row):
                            if not matches(row): return False
                            if receipt.get("route") != "nativeViewport": return True
                            try:
                                pressure_scroll(receipt,before_sample,edge,row)
                                return True
                            except ValueError:
                                return False
                        name,sample=obtain(completed)
                        stage["samples"].append(name)
                    raise ValueError("original native scrollbar did not expose every "+category)
                if count==8:
                    scroll_to(target,"group","horizontal" if edge in ("top","bottom") else "vertical")
                    scroll_to(files,"file",None)
                if index<3:
                    before=mutate(("pressureThree","pressureEight","pressureZero")[index],index+1)
                else:
                    self.restore_only(config,children,record=True)
                require(current(),"operator took over before pressure phase acknowledgment")
                emit_signal(folder,stem,{"request":req["request"]})
        external_pressure({"stages":self.stages},edge,lambda p:json.loads((folder/p).read_bytes()),files)


def finish(session,folder,config,product,engine,host,controller,env,result,observer):
    require(result==0 and product["status"]=="SIDEBAR_PRESSURE_HOST_RETURNED" and product["cleanup"] is True and
            len(observer.stages)==4,"signed pressure sequence or Host return incomplete")
    proof=completed_profile(config,product,host)
    require(proof["workers"]==proof["matchingHostWorkers"]==[observer.worker] and
            confirm_home_and_workers(controller,readback_configuration(engine,{},host,"home"),proof,folder,"after-pressure",env),
            "original three windows and same retired worker were not independently returned")
    write(folder/"pressure-arm.json",dict(edge=observer.edge,nonce=config["nonce"],worker=observer.worker,
          stages=observer.stages,control="release-files.json",homeBefore="before-pressure-0.json",homeAfter="after-pressure-0.json"))


def archive(session,folder,report,release):
    from signed_selection import copy_original
    require(report["physicalReturn"] and len(report["returnedDesktops"])==len(report["fixtureExit"])==2 and
            all(f["exit"]==0 for f in report["fixtureExit"]),"two original empty desktops and both fixture exits required")
    raw=json.loads((folder/"pressure-arm.json").read_bytes())
    dest=session/"sidebar-evidence"
    dest.mkdir(mode=0o700)
    kept={}
    def keep(path):
        name=str(path.relative_to(session))
        if name not in kept:
            kept[name]=copy_original(path,dest/name,session,release)
        return name
    for name in phase_evidence_names(report["phases"]):
        keep(session/name)
    for name in ("config.json","product-result.json","before-signing/engine-result.json","before-delivery/engine-result.json",
                 "pressure-returned.request.json","pressure-return-A.json","pressure-return-B.json","pressure-files.request.json",
                 "sidebar-observer-enrollment.json"):
        keep(folder/name)
    for k in ("homeBefore","homeAfter","control"):
        raw[k]=keep(folder/raw[k])
    for k in ("path","diagnostic"):
        require(keep(session/raw["worker"][k])==raw["worker"][k],"worker archive path changed")
    for stage in raw["stages"]:
        for k in ("samples","scroll","fixtures"): stage[k]=[keep(folder/p) for p in stage[k]]
        stage["projection"]=keep(folder/stage["projection"])
    write(dest/"edge.json",raw)
    kept["edge.json"]=release.sha(dest/"edge.json")
    write(session/"sidebar-pressure-index.json",dict(edge=raw["edge"],nonce=raw["nonce"],files=kept))


def assemble(candidate, sessions, output, candidate_source=None):
    """Export four verified public arms alongside the other signed product evidence."""
    import importlib
    from signed_selection import copy_original
    from r4_sidebar_evidence import pressure_projections
    from r4_sidebar_controls_evidence import verify_controls
    from r4_lifecycle_gate import verify_worker_archive

    if candidate_source:
        from signed_sidebar_native import frozen_release
        release=frozen_release(candidate_source,candidate)
    else:
        release=importlib.import_module("public-release")
    require(os.environ.get("NEARPANE_PUBLIC_PRESET")=="spaces-r4","R4 release preset required")
    release.qualification_subject(candidate)
    package=json.loads((candidate/"package-verification.json").read_bytes())
    output.mkdir(mode=0o700)
    evidence, edges, nonces = {}, {}, set()
    for session in sessions:
        session=session.resolve(strict=True)
        manifest=json.loads((session/"sidebar-pressure-index.json").read_bytes())
        nonce=uuid(manifest["nonce"])
        require(session.name=="nearpane-r4-product."+nonce and nonce not in nonces,"reused or foreign pressure session")
        nonces.add(nonce)
        for name,digest in manifest["files"].items():
            rel=Path(name)
            require(not rel.is_absolute() and ".." not in rel.parts,"unsafe pressure attachment")
            target=str(Path(nonce)/rel)
            evidence[target]=copy_original(session/"sidebar-evidence"/rel,output/target,session/"sidebar-evidence",release,digest)
        run=json.loads((output/nonce/"edge.json").read_bytes())
        edge=run["edge"]
        require(nonce==uuid(run["nonce"]) and edge==manifest["edge"] and edge not in edges,"different edge or session")
        for key in ("control","homeBefore","homeAfter"): run[key]=nonce+"/"+run[key]
        for scene in run["stages"]:
            scene["projection"]=nonce+"/"+scene["projection"]
            for key in ("fixtures","scroll","samples"): scene[key]=[nonce+"/"+n for n in scene[key]]
        archive=verify_worker_archive(run["worker"],set(evidence),output,package,release.verify_installed_worker,nonce=nonce,phase="product")
        worker={**run["worker"],"generation":archive["owner"]["generation"]}
        tray=verify_controls("release-files",run,output,set(evidence),package,release.verify_installed_worker)
        file_ids=file_control_ids(tray)
        def read(p):
            require(p in evidence,"unindexed pressure attachment")
            return json.loads((output/p).read_bytes())
        pressure_projections(run,edge,read,worker,nonce)
        external_pressure(run,edge,lambda p:bound_sample(read(p),worker,nonce,"sidebarControlRead"),file_ids)
        edges[edge]=run
    require(set(edges)==set(PRESSURE.values()),"four separately signed edge sessions required")
    write(output/"public-pressure-edges.json",{"edges":edges})
    evidence["public-pressure-edges.json"]=release.sha(output/"public-pressure-edges.json")
    write(output/"public-pressure-index.json",{"evidence":[dict(path=k,sha256=v) for k,v in sorted(evidence.items())],
          "publicPressure":"public-pressure-edges.json",
          "separateEvidence":["release-preset","twoAndThreeGroups","visibleHeldDisjoint"],
          "physicalTrackpadFeel":{"status":"NOT_RUN","scope":"continuous three-finger partial progress and reverse cancellation feel"},
          "nativeInteractionEvidence":"original full Host lifecycle; Mission Control application/Escape and existing Control-arrow system shortcuts"})


if __name__=="__main__":
    import argparse
    os.umask(0o077)
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate",type=Path,required=True)
    parser.add_argument("--candidate-source",type=Path,help="Exact clean checkout of the sealed release candidate")
    parser.add_argument("--session",type=Path,action="append",required=True)
    parser.add_argument("--output",type=Path,required=True)
    a=parser.parse_args()
    assemble(a.candidate.resolve(strict=True),a.session,a.output,a.candidate_source)
