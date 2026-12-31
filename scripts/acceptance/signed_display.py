"""Black-box full display capture. Isolated single-screen hosted runner, signed 149, no image export."""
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
    profile=case.launch("first",require_window=True)
    case.verify_installed_signatures(profile)
    root=Path(profile["root"])/"generations"/profile["active"]/"Riftlet"
    camera="nearpane-domain-com.holdsnow.nearpane.riftlet"
    full="tray-capture-mode-fullScreen"
    cancel="tray-capture-cancel"
    def names():
        return sorted(set(n["id"] for n in case.tree() if n.get("id","").startswith(("tray-","nearpane-domain-","main-nav-","settings-nav-","sidebar-"))))
    def images():
        return {p for p in root.rglob("*") if p.is_file() and not p.is_symlink() and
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
        until(lambda:not case.node(cancel),10,"Capture mode active after click")
        until(lambda:images()-before,12,"No new PNG")
        time.sleep(0.8)
        require(child.poll() is None,"Lost authored chart")
    finally:
        if child.poll() is None: child.terminate()
        child.wait(timeout=6)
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
    case.launch("reread",require_window=False)
    require(verified(images()-before)==found,"Full display screenshot lost or duplicated")
    case.terminate("closed")
    case.passed("fullDisplayPreservedAfterReopen",sha256=digest)
    case.receipt.update(status="PASS",scope="Signed hosted full display only, synthetic chart, no native Space claim.")
