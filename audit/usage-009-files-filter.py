"""Verify selection and actual removal on three synthetic archive files in a disposable runner."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/files-filter")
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
import hashlib
import tempfile
import uuid

click("main-nav-modules")
toggle="module-enabled-com.holdsnow.nearpane.files"
if node(toggle).get("value") in ("0","false"):click(toggle)
time.sleep(.8)
board_id="file-board-content"
if not node(board_id):
    if not node("nearpane-domain-com.holdsnow.nearpane.files"):click("nearpane-domain-more")
    click("nearpane-domain-com.holdsnow.nearpane.files")
board=node(board_id)
if not board.get("frame"):raise RuntimeError("File board not available")
def mid(r):
    x,y,w,h=r["frame"]
    return x+w/2,y+h/2
def wait(check, seconds=7):
    limit=time.monotonic()+seconds
    while time.monotonic()<limit:
        ret=check()
        if ret:return ret
        time.sleep(.22)
    return None
def nodes():return ctl("dump",pid)
def photo(name):
    subprocess.run(["screencapture","-x",str(out/(name+".png"))],check=True)
unique=uuid.uuid4().hex[:6]
folder=Path(tempfile.mkdtemp(prefix="NP009-selection-"))
paths=[folder/("NP009-"+unique+"-"+name+".txt") for name in ("Alpha","Beta","Keep")]
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
for i,path in enumerate(paths):
    path.write_text("Synthetic warehouse test %s.\n" % path.name)
    subprocess.run(["open","-R",str(path)],check=True);time.sleep(.8)
    finder=ctl("apps","com.apple.finder")[0]["pid"]
    source=wait(lambda:ctl("find",finder,"text",path.name))
    board=node(board_id)
    if not source or not board:raise RuntimeError("Missing native drag endpoint")
    a,b=mid(source),mid(board)
    if ctl("point",*a).get("pid")!=finder or ctl("point",*b).get("pid")!=pid:
        photo("covered");raise RuntimeError("A drag endpoint was covered")
    ctl("drag",*a,*b)
    if not wait(lambda:node(path.name,"text")):raise RuntimeError("Missing file board receipt")
    event("file-imported",name=path.name,digest=digest(path))
subprocess.run(["open",str(app)],check=True);time.sleep(.6)
click("main-nav-library");click("settings-nav-fileArchive",optional=True)
def state(stage):
    tree=nodes()
    rows={x["description"] if x.get("description") else x["title"]:x["identifier"] for x in tree if x.get("identifier","").startswith("file-archive-item-")}
    if not all(label in [p.name for p in paths] for label in rows):
        raise RuntimeError("Archive contains a nonfixture file; stop.")
    text=[v for x in tree for v in (x.get("value",""),x.get("description",""),x.get("title","")) if v and ("已选" in v or "没有匹配" in v)]
    event("archive",stage=stage,rows=rows,labels=text,query=node("file-archive-search").get("value"),deleteVisible=bool(node("file-archive-delete")))
    photo(stage)
    return rows
time.sleep(.55)
rows=state("01-all")
if set(rows)!=set(p.name for p in paths):raise RuntimeError("Three exact disposable rows required")
click("file-archive-select"); click(rows[paths[0].name])
state("02-alpha-selected")
click("file-archive-search");type_text("Beta")
rows=state("03-filter-beta")
if set(rows)!={paths[1].name}:raise RuntimeError("Beta-only visual filter required")
click("file-archive-select-all")
rows=state("04-select-all-visible")
if set(rows)!={paths[1].name}:raise RuntimeError("Filter changed")
click("file-archive-delete")
time.sleep(.8)
state("05-after-deletion")
# Clear using the search field's native select-all and delete. The disposable fixture never targets another process.
click("file-archive-search")
subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "a" using command down','-e','tell application "System Events" to key code 51'],check=True)
time.sleep(.55)
state("06-clear-filter")
if node("file-archive-search").get("value"):raise RuntimeError("Could not clear filter")
event("originals",hashes={p.name:digest(p) for p in paths})
click("main-nav-modules");click("main-nav-library");click("settings-nav-fileArchive",optional=True);time.sleep(.45)
state("07-reopened-archive")
