"""Interactive signed onboarding without changing grants. Disposable runner only."""
from pathlib import Path
import subprocess
import json
import time


def run(case,u):
    u.hosted()
    require,until=u.require,u.until
    case.prepare()
    probe=case.work/"guide-observer"
    source=Path(__file__).with_name("signed-first-windows.swift")
    case.run("build-probe",["xcrun","swiftc",source,"-o",probe],timeout=90)
    log=case.output/"guide-window-owners.jsonl"
    guide="product-permission-guidance-close"
    def click(key):
        until(lambda:case.node(key),8,"No visible control "+key)
        code,detail=case.control("click",identifier=key)
        require(code==0,"Click not delivered: "+str(detail))
        time.sleep(.2)
    def guide_rows():
        rows=case.tree()
        labels=[]
        for r in rows:
            if r.get("role")!="AXButton":continue
            for key in ("description","AXDescription","title","AXTitle"):
                name=r.get(key,"")
                if isinstance(name,str) and ("允许" in name or "Allow" in name):
                    labels.append(name)
        return sorted(set(labels))
    with log.open("xb") as stream:
        observer=subprocess.Popen([probe],stdout=stream)
        try:
            until(lambda:log.stat().st_size>0,10,"No baseline")
            start=time.monotonic()
            case.baseline_profile=case.launch("ordinary",require_window=True)
            case.verify_installed_signatures(case.baseline_profile)
            until(lambda:case.node(guide),8,"No initial missing-permission guide in this environment")
            rows=case.tree()
            ids=[r.get("id","") for r in rows]
            slots=[i.split(".")[-1] for i in ids if i.startswith("nearpane-domain-com.holdsnow.nearpane.")]
            case.receipt.update(labels=guide_rows(),firstSlots=slots)
            case.save()
            require(slots==["memo","tasks","saytile","riftlet"], "Wrong initial button order")
            require("module-open-com.holdsnow.nearpane.memo" in ids,"Not on modules")
            require(case.receipt["labels"] and all(any(s in label for s in ["屏幕录制","辅助功能","Screen Recording","Accessibility"]) for label in case.receipt["labels"]),"Unknown permission offered")
            click(guide)
            until(lambda:not case.node(guide),5,"Guide remains after Later")
            case.passed("firstGuideSkipped",labels=case.receipt["labels"],slots=slots)
            case.write_note()
            until(case.notebook_files_if_saved,12,"No persisted typing")
            case.terminate("recorded")
            case.notes=case.notebook_files()
            require(case.launch("reopened",require_window=True)==case.baseline_profile,"Module or profile changed")
            require(not case.node(guide),"First guide replayed")
            require(u.MARKER in case.notebook().get("value","") and not case.node(guide),"First task inaccessible")
            wall=round(time.monotonic()-start,3)
            case.passed("firstRecordAndFind",wallSeconds=wall)
            require(wall<60,"Could not find the first note in one minute")
            click("nearpane-domain-com.holdsnow.nearpane.riftlet")
            until(lambda:case.node(guide),6,"Explicit capture action did not offer missing permission")
            labels=guide_rows()
            case.receipt.update(explicitGuide=labels)
            case.save()
            require(labels and all(any(s in n for s in ["屏幕录制","Screen Recording"]) for n in labels),"Capture requested unrelated permission")
            click(guide)
            require(u.MARKER in case.notebook().get("value",""),"Lost notebook while changing modules")
            case.terminate("closed")
            require(case.notebook_files()==case.notes,"Read modified the note")
            case.passed("captureDismissalReturnsToWriting")
            require(observer.poll() is None,"Observer stopped early")
        finally:
            if observer.poll() is None:observer.terminate()
            observer.wait(timeout=6)
    samples=[json.loads(l) for l in log.read_text().splitlines()]
    owners=sorted(set(w["bundle"] or w["owner"] for r in samples[1:] for w in r["new"]))
    case.receipt.update(windowOwners=owners)
    require(not any("SecurityAgent" in s or "UserNotificationCenter" in s or "SystemSettings" in s for s in owners),"Found external prompt")
    case.receipt.update(status="PASS_SCOPED_ONBOARDING",scope="Fresh hosted Mac. Skip, typing, read on reopen and explicit permission guide. No TCC grant or revocation.")
