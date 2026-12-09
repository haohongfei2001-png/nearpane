"""Probe normal search and editor focus using only disposable runner documents."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/notebook-search")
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
click("main-nav-library")
click("settings-nav-memoArchive",optional=True)
editor="notebook-editor-document"
search="notebook-search"
click(editor)
seed="Start M7Q2 middle M7Q2 end."
type_text(seed)
if seed not in (snap("01-seeded")[editor] or ""):raise RuntimeError("Missing seeded text")
for label in ("02","03"):
    click(editor)
    before=snap(label+"-before")
    click("notebook-show-search")
    type_text("Q2")
    after=snap(label+"-typed-after-opening")
    event("open-search-outcome",case=label,queryReceived=after[search]=="Q2",bodyUnchanged=after[editor]==before[editor])
    click("关闭搜索","text")
# Control: click inside the search field before typing in two bursts.
click("notebook-show-search")
click(search)
before=snap("04-explicit-field")
type_text("M7")
first=snap("05-prefix")
type_text("Q2")
second=snap("06-complete-query")
event("explicit-search-outcome",queryReceived=second[search]=="M7Q2",bodyUnchanged=second[editor]==before[editor],matches=second["notebook-search-count"])
for name, ident in (("07-next","notebook-search-next"),("08-previous","notebook-search-previous")):
    if click(ident,optional=True):snap(name)
# Navigate away and return through the normal management window; inspect document and saved search.
click("main-nav-modules")
click("main-nav-library")
click("settings-nav-memoArchive",optional=True)
snap("09-return-to-warehouse")
