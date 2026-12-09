"""Compare a real bottom-right drag with AX resizing on the ephemeral candidate desktop."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/window")
out.mkdir(parents=True)
app = Path(os.environ["APP"]).resolve()
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
log = out / "events.jsonl"

def note(event, **details):
    with log.open("a") as stream:
        print(json.dumps({"time":time.monotonic(),"event":event,**details}, ensure_ascii=False), file=stream)

def ctl(*args):
    return json.loads(subprocess.check_output([os.environ["INPUT_TOOL"], *map(str,args)], timeout=12))

def find(ident):
    return ctl("find", pid, "id", ident)

def center(frame):
    x,y,w,h = frame
    return x+w/2, y+h/2

def hit(ident):
    node = find(ident)
    if "frame" not in node:
        return {"present":False}
    pos = center(node["frame"])
    target = ctl("rowhit", *pos, ident)
    matched = any(a.get("id")==ident for a in target.get("ancestors",[]))
    return {"present":True,"point":pos,"node":node,"target":target,
            "matched":target.get("pid")==pid and matched}

def click(ident, optional=False):
    check = hit(ident)
    note("button-hit", identifier=ident, result=check)
    if not check.get("matched"):
        if optional: return
        raise RuntimeError("Did not hit " + ident)
    ctl("click", *check["point"])
    time.sleep(.25)

def picture(name):
    subprocess.run(["screencapture","-x",str(out/(name+".png"))],check=True)

if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
    raise RuntimeError("Use a disposable hosted desktop.")
access = ctl("access")
hosts = [p for p in ctl("apps",info["CFBundleIdentifier"]) if Path(p["path"]).resolve()==app]
if len(hosts)!=1 or not all(access.get(k) for k in ("ax","post","screen")):
    raise RuntimeError("Window test lacks a unique host or access.")
pid = hosts[0]["pid"]
note("identity",pid=pid,source=info["NearpaneSourceRevision"],display=ctl("display"),access=access)
click("product-permission-guidance-close", optional=True)
click("main-nav-library")
click("settings-nav-memoArchive", optional=True)
if not find("nearpane-domain-workspace-com.holdsnow.nearpane.memo"):
    click("nearpane-domain-com.holdsnow.nearpane.memo")
if not find("notebook-date-jump"):
    raise RuntimeError("Notebook date control not found.")
for mode in ("mouse-drag","ax-resize"):
    before = ctl("windowplace",pid,"Nearpane",0,30,740,550)
    time.sleep(.6)
    control = hit("notebook-date-jump")
    note("baseline",mode=mode,geometry=before,control=control)
    if not control.get("matched"):
        raise RuntimeError("Baseline date control not reachable.")
    picture(mode+"-before")
    x,y,w,h = before["frame"]
    if mode=="mouse-drag":
        a=(x+w-2,y+h-2)
        source=ctl("rowhit",*a,"notebook-date-jump")
        note("resize-start-hit",point=a,target=source)
        if source.get("pid")!=pid or not any(a.get("id")=="nearpane-main-window" for a in source.get("ancestors",[])):
            raise RuntimeError("Resize point does not hit the Nearpane management window.")
        command=ctl("drag",*a,x+908,y+633)
    else:
        command=ctl("windowplace",pid,"Nearpane",0,30,910,635)
    started=time.monotonic()
    note("resize-returned",mode=mode,result=command)
    for ordinal, offset in enumerate((0,.35,1,2,4,8)):
        time.sleep(max(0,started+offset-time.monotonic()))
        result=hit("notebook-date-jump")
        main=ctl("find",pid,"id","main-nav-library")
        mainHit=ctl("rowhit",*center(main["frame"]),"main-nav-library") if main.get("frame") else {}
        note("sample",mode=mode,elapsed=time.monotonic()-started,control=result,window=next((a for a in mainHit.get("ancestors",[]) if a.get("id")=="nearpane-main-window"),None))
        if ordinal in (0,3,5):picture(mode+"-"+str(ordinal))
