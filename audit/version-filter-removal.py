"""Check two identically named files from distinct project folders in a disposable runner."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path(os.environ.get("OUT", "evidence/same-name"))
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
root=Path(tempfile.mkdtemp(prefix="np-same-name-"))
finder=ctl("apps","com.apple.finder")[0]["pid"]
def buttons():
    return {e["identifier"]:e for e in ctl("subtree",pid,board_id)
            if e.get("identifier","").startswith("file-board-item-")}
def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def verify_point(point, host, key):
    hit=ctl("rowhit",*point,key)
    valid=hit.get("pid")==host and any(key in (n.get("id"),n.get("value"),n.get("title"),n.get("description")) for n in hit.get("ancestors",[]))
    event("endpoint",point=point,host=host,key=key,valid=valid,hit=hit)
    if not valid:raise RuntimeError("Endpoint covered: "+key)
split_origin = os.environ.get("NP_DISTINCT_ORIGIN") == "1"
saved={}
original_paths=set()
for project in ("Revision-1","Revision-2","Revision-3"):
    directory = "#Independent" if split_origin and project == "Revision-3" else "Reports"
    source=root/directory/"report.txt"
    original_paths.add(source)
    source.parent.mkdir(exist_ok=True)
    source.write_text("Only "+project+" should arrive.\n")
    previous=set(buttons())
    subprocess.run(["open","-R",str(source)],check=True);time.sleep(.8)
    ctl("windowplace",finder,source.parent.name,42,224,620,365)
    origin=wait(lambda:ctl("find",finder,"text",source.name))
    a,b=mid(origin),mid(node(board_id))
    verify_point(a,finder,source.name);verify_point(b,pid,board_id)
    ctl("drag",*a,*b)
    keys=wait(lambda:set(buttons())-previous)
    if not keys or len(keys)!=1:raise RuntimeError("Distinct item was not observed")
    key=keys.pop(); reference=root/project/"report.txt"
    reference.parent.mkdir();reference.write_bytes(source.read_bytes());saved[key]=reference
    event("import",project=project,key=key,hash=digest(source))
time.sleep(.6)
photo("both-file-captions")
event("captions",items=buttons())
for original in original_paths:
    original.rename(original.with_suffix(".moved"))
old_pid=pid
quit_result=subprocess.run(["osascript","-e",'tell application id "'+info["CFBundleIdentifier"]+'" to quit'],timeout=12)
if quit_result.returncode or not wait(lambda:not any(a["pid"]==old_pid for a in ctl("apps",info["CFBundleIdentifier"]))):raise RuntimeError("Normal quit not verified")
subprocess.run(["open",str(app)],check=True)
host=wait(lambda:next((a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app),None))
if not host:raise RuntimeError("New process missing")
pid=host["pid"];ctl("activate",pid);time.sleep(1)
if not node(board_id).get("frame"):click("nearpane-domain-com.holdsnow.nearpane.files")
event("reopened",previous=old_pid,pid=pid,items=buttons())
photo("reopened-without-originals")
click("main-nav-library")
click("settings-nav-fileArchive",optional=True)
def archive(stage):
    rows={r["identifier"]:r for r in nodes() if r.get("identifier","").startswith("file-archive-item-")}
    event("archive",stage=stage,query=node("file-archive-search").get("value"),rows=rows,board=buttons())
    photo(stage)
    return set(rows)
def latest_markers(stage, expected_key):
    refreshed = {}
    def consistent():
        by_id = {e["identifier"]:e for e in nodes() if e.get("identifier", "").startswith("file-archive-item-")}
        board_rows = buttons()
        for surface, rows, prefix in (("board", board_rows, "file-board-item-"), ("archive", by_id, "file-archive-item-")):
            group = {k.replace("file-board-item-", prefix) for k in saved}
            marked = sorted(k for k in group if "最新" in str(rows.get(k, {}).get("value", "")))
            refreshed[surface] = {"marked":marked, "rows":{k:rows.get(k) for k in group}}
        return refreshed["board"]["marked"] == [expected_key] and refreshed["archive"]["marked"] == [expected_key.replace("file-board-item-", "file-archive-item-")]
    result = bool(wait(consistent, 4))
    event("latest-version", stage=stage, expected=expected_key, observed=refreshed, agrees=result)
    photo(stage)
    if not result:
        raise RuntimeError("Latest version identification disagrees with actual import order")

if os.environ.get("NP_LATEST_REELECTION") == "1":
    latest_markers("latest-after-relaunch", list(saved)[-1])
expected={k.replace("file-board-item-","file-archive-item-") for k in saved}
if os.environ.get("NP_VISIBLE_LATEST_DELIVERY") == "1":
    if split_origin:
        latest_markers("latest-only-within-shared-origin",list(saved)[1])
    archive("choose-by-visible-label")
    # Choose by the same latest label the person sees. Compare with actual import order only at the receiver.
    by_id = {e["identifier"]:e for e in nodes() if e.get("identifier", "").startswith("file-archive-item-")}
    matches = [e for e in by_id.values() if "最新" in str(e.get("value", "")) and source.name in str(e)]
    event("displayed-latest", matches=matches)
    if len(matches) != 1:
        raise RuntimeError("No unique latest label for this filename")
    row = matches[0]["identifier"]
    tile = row.replace("file-archive-item-", "file-board-item-")
    point = mid(node(tile))
    verify_point(point, pid, tile)
    photo("latest-tile-before-hover")
    event("hover-latest", item=tile, point=point, posted=ctl("hover", *point))
    for stage, delay in (("one-second",1), ("three-seconds",2)):
        time.sleep(delay)
        event("hover-observed", stage=stage, tile=node(tile), tooltips=[e for e in nodes() if "tooltip" in str(e.get("role","")).lower()])
        photo("latest-tile-hover-" + stage)
    target = root/"Receive-visible-latest"
    target.mkdir()
    subprocess.run(["open", str(target)], check=True)
    time.sleep(.8)
    layout = ctl("windowplace", finder, target.name, 390, 445, 590, 270)
    x,y,w,h=layout["frame"]
    end = (x+w*.78,y+h*.76)
    if split_origin:
        ctl("activate",pid)
        time.sleep(.55)
    start = mid(node(row))
    verify_point(start,pid,row)
    verify_point(end,finder,target.name)
    photo("visible-latest-before-drop")
    ctl("drag",*start,*end)
    wait(lambda:(target/source.name).is_file())
    actual={q.name:digest(q) for q in target.iterdir() if q.is_file() and not q.name.startswith(".")}
    expected_tile=list(saved)[1 if split_origin else -1]
    expected_bytes={source.name:digest(saved[expected_tile])}
    event("visible-latest-delivery", selected=row, expectedGroupLatest=expected_tile, latestImported=list(saved)[-1], expected=expected_bytes, actual=actual)
    photo("visible-latest-received")
    if actual != expected_bytes:
        raise RuntimeError("The visible latest item did not deliver the newest imported bytes")
    raise SystemExit(0)
if os.environ.get("NP_FILTERED_DELIVERY") == "1":
    if not expected.issubset(archive("archive-before-lookup")):
        raise RuntimeError("One or more fixture revisions are missing from the archive")
    for index, key in enumerate(list(saved)[1::-1]):
        reference = saved[key]
        row = key.replace("file-board-item-", "file-archive-item-")
        label = buttons()[key]["value"].split("，", 1)[0]
        if not label.startswith("#") or len(label) != 7:
            raise RuntimeError("Missing displayed revision label: " + label)
        query = label if index == 0 else label[1:].lower()
        click("file-archive-search")
        if node("file-archive-search").get("value"):
            subprocess.run(["osascript", "-e", 'tell application "System Events" to keystroke "a" using command down'],check=True)
        type_text(query)
        if not wait(lambda: node("file-archive-search").get("value") == query):
            raise RuntimeError("The typed query was not retained")
        rows = archive("filtered-" + reference.parent.name)
        event("lookup", query=query, visibleLabel=label, expected=row, visible=sorted(rows))
        if rows != {row}:
            raise RuntimeError("Displayed revision label did not retrieve only the intended file")
        target = root / ("Delivery-" + reference.parent.name)
        target.mkdir()
        subprocess.run(["open", str(target)], check=True)
        time.sleep(.8)
        win = ctl("windowplace", finder, target.name, 390, 445, 590, 270)
        x, y, w, h = win["frame"]
        end = (x+w*.78,y+h*.76)
        start = mid(node(row))
        verify_point(start, pid, row)
        verify_point(end, finder, target.name)
        photo("before-delivery-" + reference.parent.name)
        ctl("drag", *start, *end)
        wait(lambda: (target/reference.name).is_file(), 7)
        actual = {p.name:digest(p) for p in target.iterdir() if p.is_file() and not p.name.startswith(".")}
        event("received-filtered-version", query=query, item=row, actual=actual,
              expected={reference.name:digest(reference)}, sourceMoved=not source.exists())
        photo("received-" + reference.parent.name)
        if actual != {reference.name:digest(reference)}:
            raise RuntimeError("Finder receipt does not match the stored revision")
        ctl("activate",pid)
        click("main-nav-modules")
        click("main-nav-library")
        click("settings-nav-fileArchive",optional=True)
        rows = archive("returned-" + reference.parent.name)
        event("revisit", expectedQuery=query, actualQuery=node("file-archive-search").get("value"),
              expectedRow=row, actualRows=sorted(rows))
    raise SystemExit(0)
if split_origin:
    latest_markers("before-removal-shared-origin",list(saved)[1])
initial = archive("archive-three")
if not expected.issubset(initial) or (os.environ.get("NP_SEARCH_VISIBLE_HINT") != "1" and os.environ.get("NP_LATEST_REELECTION") != "1" and not split_origin and initial != expected):
    raise RuntimeError("Required file revisions are missing or the removal fixture is ambiguous")
if os.environ.get("NP_SEARCH_VISIBLE_HINT") == "1":
    # Read the displayed hint of the middle import rather than deriving it from a UUID.
    key = list(saved)[1]
    caption = buttons()[key]["value"]
    label = caption.split("，", 1)[0]
    assert label.startswith("#") and len(label) == 7, caption
    event("label-reference", label=label, item=key, allItems=sorted(expected))
    for stage, term in (
        ("full-name", "report.txt"), ("exact-tag", label), ("tag-without-hash", label[1:]),
        ("origin-folder", "Reports"), ("unmatched", "zz-unmatched"), ("name-again", "report.txt")
    ):
        click("file-archive-search")
        if node("file-archive-search").get("value"):
            # Switch terms using the focused native field and system keyboard events.
            subprocess.run(["osascript", "-e", 'tell application "System Events" to keystroke "a" using command down'], check=True)
            time.sleep(.18)
        type_text(term)
        time.sleep(.65)
        if node("file-archive-search").get("value") != term:
            raise RuntimeError("Replacement text was not accepted in the search field")
        rows = archive(stage)
        empty = [n for n in nodes() if n.get("value") == "没有匹配的文件" or n.get("description") == "没有匹配的文件"]
        event("search-outcome", stage=stage, query=term, rowIDs=sorted(rows), emptyState=empty, item=key)
    raise SystemExit(0)
click("file-archive-search");type_text("report")
if archive("archive-filter")!=expected or node("file-archive-search").get("value")!="report":raise RuntimeError("Filter did not yield three synthetic versions")
second=list(saved)[-1 if os.environ.get("NP_LATEST_REELECTION") == "1" else 1];row=second.replace("file-board-item-","file-archive-item-")
def selection(stage):
    event("selection",stage=stage,select=node("file-archive-select"),all=node("file-archive-select-all"),remove=node("file-archive-delete"),selected=[e for e in nodes() if "已选" in str(e)])
    photo(stage)
click("file-archive-select")
time.sleep(.55);selection("select-once")
if not node("file-archive-select-all").get("frame"):
    click("file-archive-select");time.sleep(.55);selection("select-twice")
if not node("file-archive-select-all").get("frame"):raise RuntimeError("Selection mode was not entered")
click(row);time.sleep(.65);selection("row-center")
if not node("file-archive-delete").get("frame"):
    x,y,w,h=node(row)["frame"];point=(x+18,y+h/2)
    verify_point(point,pid,row);ctl("click",*point);time.sleep(.7);selection("row-leading")
if not node("file-archive-delete").get("frame"):raise RuntimeError("Selection did not enable removal")
if os.environ.get("NP_PREVIEW_REVISIONS") == "1":
    click("file-archive-preview")
    def preview(stage):
        displayed = wait(lambda: next((e for e in nodes() if e.get("identifier", "").startswith("file-quick-look-drag-")), None))
        if not displayed:
            raise RuntimeError("Native preview did not present an identified file")
        key = displayed["identifier"].replace("file-quick-look-drag-", "file-board-item-")
        position = node("file-quick-look-position")
        time.sleep(.7)
        event("preview", stage=stage, item=key, position=position, source=saved[key].parent.name, visibleText=[e for e in nodes() if "Only Revision-" in str(e)][:5])
        photo(stage)
        return key
    if preview("preview-selected-middle") != second:
        raise RuntimeError("Preview item does not match the selected version")
    click("file-quick-look-next")
    current = preview("preview-next")
    if current == second:
        raise RuntimeError("Next did not advance")
    click("file-quick-look-previous")
    if preview("preview-back") != second:
        raise RuntimeError("Previous did not restore original preview")
    click("file-quick-look-previous")
    current = preview("preview-other-end")
    source = saved[current]
    # Keep the temporary source window clear of the preview and receiver.
    ctl("windowplace",finder,"Reports",8,42,500,295)
    receiver = root/"Receive-from-preview"
    receiver.mkdir()
    subprocess.run(["open",str(receiver)],check=True)
    time.sleep(.8)
    win = ctl("windowplace",finder,receiver.name,8,42,500,295)
    x,y,w,h = win["frame"]
    end=(x+w*.7,y+h*.73)
    dragkey = current.replace("file-board-item-", "file-quick-look-drag-")
    start=mid(node(dragkey))
    verify_point(start,pid,dragkey)
    verify_point(end,finder,receiver.name)
    ctl("drag",*start,*end)
    wait(lambda:(receiver/source.name).is_file(),6)
    actual={p.name:digest(p) for p in receiver.iterdir() if p.is_file() and not p.name.startswith(".")}
    event("preview-delivery", source=source.parent.name, item=current, expected={source.name:digest(source)}, actual=actual)
    photo("preview-finder-receipt")
    ctl("activate",pid)
    click("file-quick-look-close")
    rows=archive("returned-from-preview")
    if rows!=expected or node("file-archive-search").get("value")!="report":
        raise RuntimeError("Archive lost the filtered rows upon return")
    if actual != {source.name:digest(source)}:
        raise RuntimeError("Preview did not deliver the expected bytes")
    raise SystemExit(0)
archive("before-remove-second")
click("file-archive-delete");time.sleep(.8)
if archive("after-remove-second")!=expected-{row}:raise RuntimeError("Unexpected removal result")
click("main-nav-modules");click("main-nav-library");click("settings-nav-fileArchive",optional=True)
if archive("revisit-filter")!=expected-{row}:raise RuntimeError("Surviving rows changed")
del saved[second]
if split_origin:
    remaining=buttons()
    archive_rows={r["identifier"]:r for r in nodes() if r.get("identifier","").startswith("file-archive-item-")}
    for surface, records, prefix in (("board",remaining,"file-board-item-"),("archive",archive_rows,"file-archive-item-")):
        keys=[k.replace("file-board-item-",prefix) for k in saved]
        if not all(k in records for k in keys):raise RuntimeError("The surviving files are not visible on "+surface)
        marked=[k for k in keys if "最新" in str(records[k].get("value",""))]
        event("unrelated-survivors",surface=surface,marked=marked,keys=keys)
        if marked:raise RuntimeError("A singleton after removal is still labeled latest")
    photo("independent-survivors-after-return")
if os.environ.get("NP_LATEST_REELECTION") == "1":
    latest_markers("latest-after-removal-and-return", list(saved)[-1])
for key,source in saved.items():
    target=root/("Receive-"+source.parent.name)
    target.mkdir()
    subprocess.run(["open",str(target)],check=True);time.sleep(.8)
    placement=ctl("windowplace",finder,target.name,36,204,600,355)
    x,y,w,h=placement["frame"];end=(x+w*.7,y+h*.72)
    start=mid(node(key))
    verify_point(start,pid,key);verify_point(end,finder,target.name)
    ctl("drag",*start,*end)
    wait(lambda:(target/source.name).is_file(),6)
    actual={f.name:digest(f) for f in target.iterdir() if f.is_file() and not f.name.startswith(".")}
    event("received",project=source.parent.name,item=key,actual=actual,expected={source.name:digest(source)})
    photo("delivered-"+source.parent.name)

    if actual != {source.name:digest(source)}:
        raise RuntimeError("Surviving stored revision was not delivered with its original bytes")
