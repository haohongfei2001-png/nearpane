"""Check reachable controls and work area after changing each dock position."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/dock-position")
out.mkdir(parents=True)
app = Path(os.environ["APP"]).resolve()
info = plistlib.loads((app/"Contents/Info.plist").read_bytes())
def event(kind, **data):
    with (out/"events.jsonl").open("a") as stream:
        print(json.dumps({"event":kind,"uptime":time.monotonic(),**data},ensure_ascii=False),file=stream)

def ctl(*args):
    return json.loads(subprocess.check_output([os.environ["INPUT_TOOL"],*map(str,args)],timeout=10))

def node(identifier, mode="id"):
    return ctl("find",pid,mode,identifier)

def click(identifier, mode="id", optional=False):
    control = node(identifier,mode)
    if not control.get("frame"):
        if optional: return False
        raise RuntimeError("Missing control: "+identifier)
    x,y,w,h=control["frame"]
    point=(x+w/2,y+h/2)
    h=ctl("rowhit",*point,identifier)
    matched=any(a.get("id")==identifier if mode=="id" else identifier in (a.get("description"),a.get("title"),a.get("value")) for a in h.get("ancestors",[]))
    event("hit",identifier=identifier,point=point,pid=h.get("pid"),matched=matched,role=h.get("role"))
    if not matched or h.get("pid")!=pid:
        if optional:return False
        raise RuntimeError("Covered control: "+identifier)
    ctl("click",*point)
    time.sleep(.22)
    return True

def type_text(text):
    result=ctl("keyboard",pid,"text",text)
    event("input",text=text,result=result)
    if not result.get("posted"):
        raise RuntimeError("Candidate is not the front application")
    time.sleep(.4)

def snap(stage):
    state={key:node(key).get("value") for key in ("notebook-editor-document","notebook-search","notebook-search-count")}
    event("state",stage=stage,**state)
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    return state

if os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted":
    raise RuntimeError("Requires a disposable runner")
hosts=[a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app]
if len(hosts)!=1: raise RuntimeError("Candidate host is ambiguous")
pid=hosts[0]["pid"]; access=ctl("access")
event("identity",source=info["NearpaneSourceRevision"],version=info["CFBundleShortVersionString"],pid=pid,access=access)
if not all(access.get(k) for k in ("ax","post","screen")):raise RuntimeError("Incomplete desktop access")
ctl("activate",pid)
click("product-permission-guidance-close",optional=True)

def mid(v):
    x,y,w,h=v["frame"];return x+w/2,y+h/2
def read(identifier):
    entry=node(identifier)
    if not entry.get("frame"):return None
    x,y=mid(entry);hit=ctl("rowhit",x,y,identifier)
    return {"frame":entry["frame"],"role":entry.get("role"),"hit":hit.get("pid")==pid and any(v.get("id")==identifier for v in hit.get("ancestors",[])),"owner":hit.get("pid"),"ancestors":[a.get("id") or a.get("description") for a in hit.get("ancestors",[])][:7]}
def shot(name):subprocess.run(["screencapture","-x",str(out/(name+".png"))],check=True)
memo="nearpane-domain-com.holdsnow.nearpane.memo"
shelf="quick-notes-editor"
click("main-nav-settings")
click("settings-nav-displays")
if not node("sidebar-position"):raise RuntimeError("Missing edge picker")
for key,label in (("right","右侧"),("top","上方"),("bottom","下方"),("left","左侧"),("right-restored","右侧")):
    clicked=click(label,"text",optional=True)
    time.sleep(1)
    values={l:node(l,"text").get("value") for l in ("右侧","上方","下方","左侧")}
    event("edge",key=key,clicked=clicked,values=values,position=read("sidebar-position"),memo=read(memo),shelf=read(shelf))
    shot(key+"-setting")
    if not clicked or str(values[label]).lower() not in ("1","true"):continue
    if not node(shelf).get("frame"):
        if not node(memo).get("frame"):click("nearpane-domain-more",optional=True)
        hit=click(memo,optional=True)
        event("open-memo",key=key,clicked=hit)
        time.sleep(.55)
    before=read(shelf)
    clicked_editor=click(shelf,optional=True)
    marker="edge"+key.replace("-","")
    if clicked_editor:type_text(marker)
    time.sleep(.45)
    event("notebook",key=key,marker=marker,clicked=clicked_editor,value=node(shelf).get("value"),editor=before,memo=read(memo))
    shot(key+"-note")
    if not node("sidebar-position").get("frame"):
        subprocess.run(["open",str(app)],check=True);time.sleep(.6)
        click("main-nav-settings",optional=True);click("settings-nav-displays",optional=True)
