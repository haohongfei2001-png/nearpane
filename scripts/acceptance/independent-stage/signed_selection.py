#!/usr/bin/env python3
"""Replay the public-release verifier on a pair of signed selection or yellow-button sessions."""
import argparse
import base64
import importlib
import json
import os
from pathlib import Path
import shutil
import sys
import uuid

import feedback_capture
import mixed_measurement
import selection_timing
from host_crash import completed_profile, confirm_home_and_workers, independent_readback, readback_configuration
from operator_mixed import signed_worker_return
from rapid_takeover import takeover_proof
from signed_cohort import phase_evidence_names, raw_file, require, sha, verify_der, write

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from r4_native_runtime_evidence import Runtime, SELECTION, YELLOW, last_window, visible_keyboard, measured_values, rapid_queue

MIXED, RAPID = "mixedSelection", "rapidTakeover"
LAST, SIBLING = "lastVisibleYellow","naturalSibling"
PREFIX = {MIXED:"operator-home-and-worker",RAPID:"rapid-home-and-worker-exit",
          LAST:"yellow-home-and-worker",SIBLING:"sibling-home-and-worker"}


def complete_arm(session, folder, config, product, engine, host, controller, env, exit_code):
    scenario = config["productScenario"]
    require(scenario in PREFIX and product.get("productScenario") == scenario and product.get("nonce") == config["nonce"]
            and product.get("profile") == config["profile"] and product.get("purpose") == "product"
            and product.get("qualificationGranted") is False and product.get("cleanup") is True
            and product.get("stageWindowShutdown",{}).get("released") is True
            and product.get("foreignWindowReadback") is True and exit_code == 0, "signed product selection did not return")
    workers = completed_profile(config,product,host)
    home = readback_configuration(engine,{},host,"home")
    require(workers["confirmed"] and workers["workers"] == workers["matchingHostWorkers"] and workers["workers"],
            "original installed Host worker or journal not confirmed")
    if scenario in (RAPID,LAST):
        home["diagnoseInventoryDelta"] = True
    confirmed = confirm_home_and_workers(controller,home,workers,folder,PREFIX[scenario],env)
    require(confirmed,"original workers, three windows or Space inventory did not return")
    if scenario == MIXED:
        read = independent_readback(controller,home,folder,"mixed-original-home",env)
        product.update(operatorProfileReturn=workers,operatorOriginalWorkersReturned=confirmed,
                       independentHomeAfterHost=read,operatorHostExit=exit_code)
        timing = selection_timing.summarize(product,selection_timing.read_navigation_trace(session/"host.stderr.log"),
                                             feedback_capture.read(folder))
        product["mixedTiming"] = mixed_measurement.summarize_mixed(product,timing,engine,config["iterations"])
        require(product.get("status") == "MIXED_SELECTION_HOST_RETURNED" and read.get("status") == "INDEPENDENT_READBACK_PASS"
                and read.get("cleanup") is True and product["mixedTiming"]["status"] == "OBSERVATIONS_RECORDED",
                "missing mixed group, member timing, or physical return")
    elif scenario == RAPID:
        proof = takeover_proof(product,engine,session/"host.stderr.log",workers)
        product.update(originalProfileReturn=workers,independentWorkersAndHomeReturned=confirmed,
                       independentHomeAfterHost=workers["physicalReadbacks"][0],takeoverProof=proof,hostExit=exit_code)
        require(product.get("status") == "RAPID_TAKEOVER_HOST_RETURNED" and proof["confirmed"],
                "rapid overlap, final focus, or actual native takeover missing")

    else:
        import last_visible_yellow
        import natural_sibling
        original = product.get(scenario,{})
        generation = str(uuid.UUID(original["ownerGeneration"]))
        owner = [w for w in workers["workers"] if Path(w["path"]).name == "spaces-lifecycle-"+generation+".json"]
        require(len(owner) == 1,"yellow certificate belongs to a different original worker")
        out_name = "yellow-original-home" if scenario==LAST else "sibling-original-home"
        read = independent_readback(controller,home,folder,out_name,env)
        require(read["status"] == "INDEPENDENT_READBACK_PASS" and read["cleanup"] is True,"missing independent yellow return")
        product.update(independentHomeAfterHost=read,originalProfileReturn=workers,hostExit=exit_code)
        trace = session/"host.stderr.log"
        if scenario==LAST:
            ticket = last_visible_yellow.ticket_proof(product,trace)
            product.update(originalTicket=ticket,independentWorkerReturn=confirmed)
            require(len(workers["workers"]) == 1 and ticket["confirmed"] and product["status"] == "LAST_VISIBLE_HOST_RETURNED",
                    "last original retirement or restore was not confirmed")
        else:
            ticket = natural_sibling.ticket_proof(product,trace)
            focus = natural_sibling.worker_focus_proof(product,ticket,session/owner[0]["diagnostic"])
            product.update(originalTicket=ticket,workerFocusProof=focus)
            require(ticket["confirmed"] and focus["confirmed"] and product["status"]=="NATURAL_SIBLING_HOST_RETURNED",
                    "natural sibling focus or ticket was not confirmed")


def copy_original(source,destination,boundary,release,expected=None):
    require(source == source.resolve(strict=True) and source.is_relative_to(boundary) and source.is_file()
            and source.stat().st_nlink == 1, "unexpected original evidence path")
    destination.parent.mkdir(parents=True,exist_ok=True)
    with source.open("rb") as inp, destination.open("xb") as out:
        shutil.copyfileobj(inp,out,1024*1024)
    digest = release.sha(destination)
    require(digest == release.sha(source) and (expected is None or digest == expected),"immutable attachment changed")
    return digest


def archive_arm(session,folder,report,config,product,engine,plan,package,release):
    scenario = config["productScenario"]
    out = session/"runtime"
    out.mkdir(mode=0o700)
    files = {}
    def keep(src,name,digest=None):
        files[name] = copy_original(src,out/name,session,release,digest)
    def generated(name,doc):
        write(out/name,doc)
        files[name] = release.sha(out/name)
    keep(session/"baseline/engine-result.json","engine-result.json")
    keep(session/"host.stderr.log","product.stderr.log")
    keep(folder/"config.json","product/config.json")
    keep(folder/"product-result.json","product/product-result.json")
    phase = report["phases"][0]
    for name in phase_evidence_names(report["phases"]):
        digest = (phase["requestSHA256"] if name.endswith("/r4-cohort-request.json") else
                  phase["signatureSHA256"] if name.endswith("/r4-cohort-signature.der") else None)
        keep(session/name,name,digest)
    for checkpoint in ("before-signing","before-delivery"):
        source = folder/checkpoint/"engine-result.json"
        keep(source,str(source.relative_to(session)))
    generated("product.json",{"exit":0,"stderr":"product.stderr.log","pid":phase["pid"],"birth":phase["hostBirth"]})
    generated("fixture-cleanup.json",report["fixtureExit"])
    workers = product["operatorProfileReturn" if scenario==MIXED else "originalProfileReturn"]
    for w in workers["workers"]:
        for path_key,digest_key in (("path","sha256"),("diagnostic","diagnosticSHA256")):
            path = w[path_key]
            require((session/path).is_relative_to(session/"profile/Nearpane"),"outside enrolled profile")
            keep(session/path,"product/"+path,w[digest_key])
    ledger = workers["ledgers"][0]
    keep(session/ledger["path"],"product/"+ledger["path"],ledger["sha256"])
    for i in range(len(workers["workers"])):
        for suffix in (".json","-config.json"):
            leaf = PREFIX[scenario]+f"-{i}"+suffix
            keep(folder/leaf,"product/"+leaf)
    for file in folder.glob("r4-press-*"):
        if file.name.endswith((".request.json",".result.json")):
            keep(file,"product/"+file.name)
    if scenario==MIXED:
        keep(folder/"feedback-frames.jsonl","product/feedback-frames.jsonl")
    if scenario in (MIXED,LAST,SIBLING):
        label = {MIXED:"mixed-original-home",LAST:"yellow-original-home",SIBLING:"sibling-original-home"}[scenario]
        for leaf in (label+".json",label+"-config.json"):
            keep(folder/leaf,"product/"+leaf)
    summary = {"productScenario":scenario,"productReceipt":product,"engineReceipt":engine,"fixtureCleanup":report["fixtureExit"],
               "ciWorkspacePreparation":{"status":"NOT_RUN"},"ciWorkspaceCleanup":None}
    if scenario==RAPID:
        returned = {"nonce":report["nonce"],"subject":plan["subject"],"cohort":plan["cohort"],"emptyReads":report["returnedDesktops"],
                    "hardwareUnchanged":report["hardwareUnchanged"],"qualificationGranted":False,"hostLaunchAttempted":True,"fixtureProcessesStarted":2}
        generated("operator-rapid-return.json",returned)
        summary["operatorRapidReturn"] = returned
    if scenario in (MIXED,RAPID):
        require(signed_worker_return(summary,scenario), "original physical returns and two direct fixture exits required")
    generated("summary.json",summary)
    runtime = Runtime(scenario,"summary.json",out,set(files),package,release.verify_installed_worker)
    if scenario==RAPID:
        rapid_queue(runtime)
    elif scenario==MIXED:
        measured_values(product["mixedTiming"],[])
    elif scenario==LAST:
        last_window(runtime)
    else:
        visible_keyboard(runtime)
    write(session/("selection-arm-index.json" if scenario in (MIXED,RAPID) else "yellow-arm-index.json"),{"scenario":scenario,"nonce":report["nonce"],"sourceRevision":package["sourceRevision"],
          "hostCDHash":report["hostCDHash"],"workerSHA256":report["workerSHA256"],"kitSHA256":report["kitSHA256"],
          "operator":plan["subject"],"cohort":plan["cohort"],"files":files})


def check_authorization(raw,signature,config_bytes,runtime,pin,package):
    req,config = json.loads(raw),json.loads(config_bytes)
    verify_der(raw,signature,base64.b64decode(pin["publicKeyDER"],validate=True))
    worker = runtime.worker
    require(req["purpose"] == "nearpane.r4.signed-product-cohort.v1" and req["phase"] == "product"
            and uuid.UUID(req["evidenceID"]) == uuid.UUID(pin["evidenceID"]) and req["sourceRevision"] == package["sourceRevision"]
            and req["hostCDHash"] == worker["hostCDHash"] == package["app"]["hostCDHash"]
            and req["workerSHA256"] == worker["installedWorkerSHA256"] == package["app"]["spacesWorkerSHA256"]
            and (req["hostPID"],req["hostBirth"]) == (worker["hostPID"],worker["hostBirth"])
            and uuid.UUID(req["bootID"]) == uuid.UUID(worker["bootID"]) and req["configurationSHA256"] == sha(config_bytes)
            and uuid.UUID(req["nonce"]) == uuid.UUID(runtime.nonce) and req["home"] == runtime.engine["ordinaryHome"]
            and Path(req["profile"]) == Path(config["profile"])/"Nearpane" and req["profileDevice"] > 0 and req["profileInode"] > 0,
            "signed measurement authorization has a different package, Host, scope or profile")
    original = {(r["pid"],r["birth"],r["executable"],r["index"],r["number"]):r["frame"] for r in runtime.engine["enrolledWindows"]}
    grants = {(f["pid"],f["birth"],f["executable"],w["index"],w["number"]):[w["frame"][k] for k in ("x","y","width","height")]
              for f in req["fixtures"] for w in f["windows"]}
    require(len(original)==3 and original==grants,"authorization refers to different original windows")
    return req


def assemble(candidate,first,second,output, *, yellow=False):
    os.umask(0o077)
    require(os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "R4 preset required")
    release = importlib.import_module("public-release")
    candidate = candidate.resolve(strict=True)
    release.qualification_subject(candidate)
    package = json.loads((candidate/"package-verification.json").read_bytes())
    pin = release.validate_pin(release.info(candidate/"Nearpane.app")[release.R4_PIN_KEY])
    require(output.is_absolute() and output == output.resolve() and not output.exists() and output.parent.is_dir(),
            "fresh canonical output required")
    output.mkdir(mode=0o700)
    paths,arms,indices,grants = {},{},[],[]
    kinds = (LAST,SIBLING) if yellow else (MIXED,RAPID)
    for scenario,source in zip(kinds,(first,second),strict=True):
        require(source == source.resolve(strict=True) and source.parent == Path("/private/tmp") and source.name.startswith("nearpane-r4-product."),
                "original canonical measurement session required")
        index = json.loads(raw_file(source/("yellow-arm-index.json" if yellow else "selection-arm-index.json"),limit=524288,private=True))
        require(index["scenario"] == scenario and index["sourceRevision"] == package["sourceRevision"]
                and index["hostCDHash"] == package["app"]["hostCDHash"] and index["workerSHA256"] == package["app"]["spacesWorkerSHA256"],
                "measurement does not belong to the candidate")
        indices.append(index)
        for item,digest in index["files"].items():
            path = Path(item)
            require(not path.is_absolute() and ".." not in path.parts,"unsafe attachment")
            full = Path(scenario)/path
            paths[str(full)] = copy_original(source/"runtime"/item,output/full,source/"runtime",release,digest)
        arm = Runtime(scenario,str(Path(scenario)/"summary.json"),output,set(paths),package,release.verify_installed_worker)
        arms[scenario] = arm
        phases = {Path(name).parent for name in index["files"] if Path(name).name=="r4-cohort-consumed.json"}
        require(len(phases)==1,"expected one authorized product phase")
        grant_dir = phases.pop()
        raw,der,config = (arm.path(str(grant_dir/leaf)).read_bytes() for leaf in ("r4-cohort-request.json","r4-cohort-signature.der","config.json"))
        require(config == arm.path("product/config.json").read_bytes(),"archive changed signed configuration")
        grants.append(check_authorization(raw,der,config,arm,pin,package))
    require(indices[0]["operator"] == indices[1]["operator"] and indices[0]["cohort"] == indices[1]["cohort"]
            and indices[0]["kitSHA256"] == indices[1]["kitSHA256"] and arms[kinds[0]].nonce != arms[kinds[1]].nonce
            and grants[0]["scope"] == grants[1]["scope"] and uuid.UUID(grants[0]["challenge"]) != uuid.UUID(grants[1]["challenge"]),
            "measurements used different desktops, control kits, observer or repeated challenges")
    if yellow:
        name = YELLOW
        last_window(arms[LAST])
        visible_keyboard(arms[SIBLING])
        s = {k:(SIBLING if k == "hiddenInputIsolated" else LAST) for k in release.R4_QUALIFICATION[name]}
        measurements = {}
    else:
        name = SELECTION
        m,r = arms[MIXED],arms[RAPID]
        timing = selection_timing.summarize(m.product,selection_timing.read_navigation_trace(m.trace),feedback_capture.read(m.root/m.directory/"product"))
        values = measured_values(mixed_measurement.summarize_mixed(m.product,timing,m.engine,m.config["iterations"]),rapid_queue(r))
        s = {k:(MIXED if k in ("feedbackFrame","targetGroupAvailable","physicalConfirmation") else RAPID) for k in release.R4_QUALIFICATION[name]}
        measurements = {"measurements":values}
    facts = {k:{"status":"PASS","raw":v+"/summary.json"} for k,v in s.items()}
    packet = {"schema":1,"scenario":name,"sourceRevision":package["sourceRevision"],"executableSHA256":package["app"]["executableSHA256"],
              "spacesWorkerSHA256":package["app"]["spacesWorkerSHA256"],"physicalConsole":True,"cleanup":True,"observations":facts,**measurements}
    label = "yellow" if yellow else "selection"
    proof = label+"-observation.json"
    write(output/proof,packet)
    paths[proof] = release.sha(output/proof)
    check={"observation":proof,"evidence":[{"path":p,"sha256":h} for p,h in sorted(paths.items())]}
    release.verify_r4_proof(name,check,output,package)
    write(output/(label+"-evidence-index.json"),check)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("candidate","output"):
        parser.add_argument("--"+name,type=Path,required=True)
    for name in ("mixed","rapid","last-visible","natural-sibling"):
        parser.add_argument("--"+name,type=Path)
    args = parser.parse_args()
    if args.mixed and args.rapid and not (args.last_visible or args.natural_sibling):
        assemble(args.candidate,args.mixed,args.rapid,args.output)
    elif args.last_visible and args.natural_sibling and not (args.mixed or args.rapid):
        assemble(args.candidate,args.last_visible,args.natural_sibling,args.output,yellow=True)
    else:
        parser.error("supply either --mixed and --rapid, or --last-visible and --natural-sibling")
