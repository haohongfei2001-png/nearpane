"""Black-box full display capture. Isolated single-screen hosted runner, signed 151, no image export."""
from pathlib import Path
import json
import os
import subprocess
import time


def run(case, u):
    u.hosted()
    require, until = u.require, u.until
    case.prepare()
    cover = case.work / "color-chart"
    source = Path(__file__).with_name("signed-cover.swift")
    case.receipt.update(chartDriver=u.install.digest(source))
    case.run("compile_chart",["xcrun","swiftc",source,"-o",cover],timeout=100)
    # Separate ordinary signed launch from an authorized runner-process launch.
    # No TCC writes, profile overrides, debug code, or private launch arguments.
    previous=case.normal_open
    children=[]
    def from_runner(label):
        when=time.time()
        children.append(subprocess.Popen([case.app/"Contents/MacOS/NearpaneHost"],
            env={k:v for k,v in os.environ.items() if k not in ("GH_TOKEN","GITHUB_TOKEN")},
            stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL))
        return when
    bind=case.bind_runtime_copy
    def bind_host(label,observation):
        products=observation["productProcesses"]
        hosts=[p for p in products if p["bundleID"]==u.install.HOST]
        require(len(hosts)==1,"Expected one host")
        if label=="first-runtime":
            require(hosts[0]["pid"]==children[0].pid,"Unexpected direct host")
        # The child can finish between enumeration and a separate ps call.
        # Use the executable paths from the very same process snapshot.
        reader=case.app/"Contents/Helpers/NearpaneDesktopReader"
        companions=[p for p in products if p not in hosts]
        require(all(Path(p["executablePath"])==reader and reader.is_file() and
                    not reader.is_symlink() and not p["bundleID"] for p in companions),
                "Unrecognized process on the disposable runner")
        case.receipt.setdefault("readerSnapshot",{})[label]=[p["pid"] for p in companions]
        return bind(label,dict(observation,productProcesses=hosts))
    case.bind_runtime_copy=bind_host
    case.normal_open=from_runner
    case.receipt.update(launchMethod="Direct signed executable from hosted Actions worker, no change to TCC")
    profile=case.launch("first",require_window=True)
    require(children[0].pid==case.active_identity["pid"], "Wrong runtime")
    case.normal_open=previous
    case.verify_installed_signatures(profile)
    root=Path(profile["root"])/"generations"/profile["active"]/"Riftlet"
    camera="nearpane-domain-com.holdsnow.nearpane.riftlet"
    full="tray-capture-mode-fullScreen"
    cancel="tray-capture-cancel"
    def names():
        return sorted(set(n["id"] for n in case.tree() if n.get("id","").startswith(("tray-","nearpane-domain-","main-nav-","settings-nav-","sidebar-"))))
    def images():
        return {p for p in (root/"media").glob("*") if p.is_file() and not p.is_symlink() and
                root.resolve() in p.resolve().parents and p.suffix.lower()==".png"}
    def click(ident):
        until(lambda:case.node(ident),6,"Missing "+ident)
        code,obs=case.control("click",identifier=ident)
        require(code==0,"Missing mouse hit on "+ident+" "+str(obs))
        time.sleep(0.3)
    before=images()
    case.receipt["availableControls"]=names()
    case.save()
    if not case.node(full):
        if not case.node(camera) and case.node("nearpane-domain-more"):
            click("nearpane-domain-more")
        click(camera)
    if case.node("tray-camera-entry"):
        click("tray-camera-entry")
    case.receipt["afterCamera"]=names()
    case.save()
    click(full)
    until(lambda:case.node(cancel),5,"No active selector")
    case.passed("realFullDisplaySelector",controls=names())
    child=subprocess.Popen([str(cover),"display"],stdout=subprocess.PIPE,text=True)
    try:
        meta=json.loads(child.stdout.readline())
        proof=subprocess.run([str(cover),"prove",str(child.pid),str(case.active_identity["pid"]),str(meta["id"])],
                             text=True,capture_output=True,timeout=6)
        case.receipt.update(coverProof=proof.stdout,coverExit=proof.returncode)
        case.save()
        require(proof.returncode==0 and child.poll() is None,"No verified full display, stopping before commit")
        code,obs=case.control("pointer",point=meta["point"])
        require(code==0 and obs.get("inputPosted"),"Selector did not own the click")

        until(lambda:images()-before,12,"No new PNG")
        time.sleep(0.8)
        require(child.poll() is None,"Lost authored chart")
    finally:
        if child.poll() is None: child.terminate()
        child.wait(timeout=6)
    require(case.node(cancel),"Missing continuous capture after one shot")
    click(cancel)
    until(lambda:not case.node(cancel),6,"Cancel did not end capture")
    def verified(items):
        found=[]
        for image in items:
            result=subprocess.run([str(cover),"inspect",str(image)],capture_output=True,text=True,timeout=5)
            if result.returncode==0:
                found.append((image,u.install.digest(image),json.loads(result.stdout)))
        return found
    found=verified(images()-before)
    case.receipt["newPngCount"]=len(images()-before)
    require(len(found)==1,"Expected one exact full-screen four-stripe image")
    image,digest,data=found[0]
    require(data["matches"]==16 and data["pixels"]==meta["size"],"Chart mismatched")
    case.passed("realFullDisplayCapture",sha256=digest,**data)
    case.terminate("saved")
    require(children[0].wait(timeout=5)==0,"Direct process exit")
    case.launch("reread",require_window=False)
    require(verified(images()-before)==found,"Full display screenshot lost or duplicated")
    case.terminate("closed")
    case.passed("fullDisplayPreservedAfterReopen",sha256=digest)
    case.receipt.update(status="PASS",scope="Signed hosted full display only, synthetic chart, no native Space claim.")
