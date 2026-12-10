"""Verify selection and actual removal on three synthetic archive files in a disposable runner."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path(os.environ.get("OUT", "evidence/files-filter"))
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
if os.environ.get("USAGE_SOURCE") and (
    info.get("NearpaneSourceRevision"), info.get("CFBundleShortVersionString"), str(info.get("CFBundleVersion"))
) != (os.environ["USAGE_SOURCE"], os.environ["USAGE_VERSION"], os.environ["USAGE_BUILD"]):
    raise RuntimeError("Opened app does not match the fixed candidate")
if not os.environ.get("INPUT_TOOL"):
    import tempfile
    helper = tempfile.TemporaryDirectory()
    pointer = Path(helper.name) / "native-input"
    subprocess.run(["xcrun","clang","-O1","-fobjc-arc","-framework","AppKit","-framework",
                    "ApplicationServices",str(Path(__file__).with_name("file_ax.m")),"-o",str(pointer)],check=True)
    os.environ["INPUT_TOOL"] = str(pointer)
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
    origin=ctl("rowhit",*a,path.name)
    destination=ctl("rowhit",*b,board_id)
    event("drag-endpoints",file=path.name,start=a,end=b,origin=origin,destination=destination)
    source_match=any(path.name in (e.get("title"),e.get("description"),e.get("value")) for e in origin.get("ancestors",[]))
    board_match=any(e.get("id")==board_id for e in destination.get("ancestors",[]))
    if origin.get("pid")!=finder or not source_match or destination.get("pid")!=pid or not board_match:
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
if os.environ.get("NP_SAVED_PREVIEW") == "1":
    # Only move the three generated source files. The archive keeps its own copies.
    moved = folder / "moved-after-import"
    moved.mkdir()
    for source in paths:
        source.rename(moved / source.name)
    results = []
    for label, source in (("first", paths[0]), ("again", paths[0]), ("another", paths[1])):
        if label != "again":
            click(rows[source.name])
        if not wait(lambda: node("file-archive-preview").get("frame"), seconds=3):
            state(label + "-after-row-click")
            event("preview-unavailable", stage=label, row=node(rows[source.name]))
            raise RuntimeError("Preview unavailable after observing selection for 3 seconds")
        photo(label + "-selection")
        click("file-archive-preview")
        def visible_name():
            title = node("file-quick-look-name")
            return source.name in (title.get("value"), title.get("title"), title.get("description"))
        if not wait(visible_name):
            photo(label + "-unmatched")
            raise RuntimeError("Quick Look title did not resolve to the selected file")
        photo(label + "-opened")
        time.sleep(1)
        photo(label + "-body")
        event("preview-observation", stage=label, expectedBody="Synthetic warehouse test " + source.name + ".",
              sourceAbsent=not source.exists(), originalDigest=digest(moved/source.name))
        click("file-quick-look-close")
        if not wait(lambda: not node("file-quick-look-close") and bool(node(rows[source.name]))):
            raise RuntimeError("File list did not return after Quick Look dismissal")
        results.append(source.name)
        photo(label + "-returned")
    event("saved-preview-result", viewedInOrder=results, bodyRequiresImageReview=True)
    raise SystemExit(0)

if os.environ.get("NP_MULTI_DELIVERY") == "1":
    # Compare a single archived file and a selected pair in separate empty Finder folders.
    # Verify the actual receiving directory, item count, names and bytes after each release.
    root = Path(tempfile.mkdtemp(prefix="NP-delivery-"))
    inventory = {p.name: digest(p) for p in paths}
    deliveries = []
    ctl("place", pid, "nearpane-main-window", 0, 34, 735, 525)
    for label, selected in (("single", [paths[2]]), ("pair", paths[:2]), ("pair-again", paths[:2])):
        target = root / (unique + "-" + label)
        target.mkdir()
        subprocess.run(["open", str(target)], check=True)
        time.sleep(0.7)
        layout = ctl("windowplace", finder, target.name, 430, 320, 550, 370)
        bounds = layout.get("frame")
        if not bounds: raise RuntimeError("Finder destination window missing")
        # Opening any destination also fronts the earlier Finder source window.
        # Raise the tested app before verifying BOTH endpoints, even for the control.
        subprocess.run(["open", str(app)], check=True)
        ctl("activate", pid)
        time.sleep(.55)
        if label != "single":
            if label == "pair":
                if node("file-archive-select").get("frame"):
                    click("file-archive-select")
                for path in selected:
                    click(rows[path.name])
            state("delivery-" + label + "-selection")
            labels = [str(n.get(k,"")).replace(" ","") for n in nodes()
                      for k in ("title","description","value")]
            if "已选2项" not in labels:
                event("selection-readback", stage=label, verifiedPair=False,
                      selectionLabels=[v for v in labels if "已选" in v], priorDeliveries=deliveries)
                if label == "pair-again":
                    break
                raise RuntimeError("Two-item selection was not verified")
        item = node(rows[selected[0].name])
        x,y,w,h = item["frame"]
        source = (round(x+min(w*.25,42)),round(y+h/2))
        # Keep the destination visible even while the Nearpane management window is frontmost.
        x,y,w,h = bounds
        target_hit = None
        for fx in (.86,.74,.64):
            dest = (round(x+w*fx), round(y+h*.70))
            htest = ctl("rowhit", *dest, target.name)
            if htest.get("pid")==finder and any(
                n.get("role")=="AXWindow" and n.get("title")==target.name
                for n in htest.get("ancestors",[])):
                target_hit = htest
                break
        source_hit = ctl("rowhit",*source,rows[selected[0].name])
        event("multi-endpoints",stage=label,source=source,sourceHit=source_hit,
              destination=dest,destinationHit=target_hit,layout=layout)
        if not target_hit or source_hit.get("pid")!=pid or not any(
            n.get("id")==rows[selected[0].name] for n in source_hit.get("ancestors",[])):
            photo("delivery-"+label+"-unavailable")
            raise RuntimeError("Could not hit the named file and its independent Finder destination")
        photo("delivery-"+label+"-before")
        posted = ctl("drag",*source,*dest)
        event("multi-drop",stage=label,posted=posted)
        expected = {p.name:inventory[p.name] for p in selected}
        deadlines = (0.3,1.2,3.0,5.0)
        started = time.monotonic()
        for delay in deadlines:
            time.sleep(max(0,started+delay-time.monotonic()))
            actual = {p.name:digest(p) for p in target.iterdir() if p.is_file() and not p.name.startswith(".")}
            event("finder-receipt",stage=label,expected=expected,actual=actual,
                  originals={p.name:digest(p) for p in paths})
        photo("delivery-"+label+"-after")
        deliveries.append(actual==expected)
    event("multi-result",singleControl=deliveries[0],pairMatched=deliveries[1],
          repeatedPairMatched=deliveries[2] if len(deliveries)==3 else None,
          originalsPreserved=inventory=={p.name:digest(p) for p in paths})
    raise SystemExit(0)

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
remaining=state("07-reopened-archive")
event("deletion-readback",expected=[paths[0].name,paths[2].name],actual=sorted(remaining),
      externalOriginals={p.name:digest(p) for p in paths})

# User returns to a narrowed file list after looking up a task.
click("file-archive-search")
type_text("Keep")
before = state("08-keep-before-navigation")
if set(before) != {paths[2].name} or node("file-archive-search").get("value") != "Keep":
    raise RuntimeError("Keep filter was not established")
click("settings-nav-tasksArchive")
if not node("tasks-add").get("frame"):
    raise RuntimeError("Tasks did not become visible")
photo("09-task-destination")
click("settings-nav-fileArchive")
returned = state("10-keep-after-navigation")
event("filter-return",before=before,after=returned,query=node("file-archive-search").get("value"))
if node("file-archive-search").get("value"):
    click("file-archive-search")
    subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "a" using command down',
                    "-e",'tell application "System Events" to key code 51'],check=True)
    time.sleep(.5)
restored=state("11-final-visible-files")
event("final-receipt",expected=sorted([paths[0].name,paths[2].name]),actual=sorted(restored),
      externalOriginals={p.name:digest(p) for p in paths})
