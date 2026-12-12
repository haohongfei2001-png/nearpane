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
pdf_delivery = os.environ.get("NP_PDF_DELIVERY") == "1"
suffix = ".pdf" if pdf_delivery else ".txt"
paths = [folder / ("NP009-" + unique + "-" + name + suffix) for name in ("Alpha", "Beta", "Keep")]

def write_pdf(path, caption):
    # A one-page ASCII fixture. Both versions use the same name and distinct visible text.
    assert all(c.isalnum() or c in " .-" for c in caption)
    page = ("BT /F1 15 Tf 30 240 Td (" + caption + ") Tj ET\n").encode("ascii")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 300] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length %d >>\nstream\n" % len(page) + page + b"endstream",
    ]
    data = bytearray(b"%PDF-1.4\n")
    offsets = []
    for index, obj in enumerate(objects, 1):
        offsets.append(len(data))
        data.extend(b"%d 0 obj\n" % index + obj + b"\nendobj\n")
    xref = len(data)
    data.extend(b"xref\n0 6\n0000000000 65535 f \n")
    for offset in offsets:
        data.extend(b"%010d 00000 n \n" % offset)
    data.extend(b"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % xref)
    path.write_bytes(data)

def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
for i,path in enumerate(paths):
    if pdf_delivery:
        write_pdf(path, "ARCHIVED " + path.name)
    else:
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
initial_rows=rows.copy()
if set(rows)!=set(p.name for p in paths):raise RuntimeError("Three exact disposable rows required")
if pdf_delivery:
    from urllib.parse import unquote, urlparse

    saved = {p.name: digest(p) for p in paths}
    for source in paths:
        write_pdf(source, "CHANGED SOURCE " + source.name)
        assert digest(source) != saved[source.name]
    event("pdf-source-replaced", archived=saved, source={p.name: digest(p) for p in paths})

    original = paths[1]
    click(rows[original.name])
    if not wait(lambda: node("file-archive-preview").get("frame")):
        raise RuntimeError("Selection did not expose Quick Look")
    click("file-archive-preview")

    def title():
        item = node("file-quick-look-name")
        return next((item.get(k) for k in ("value", "title", "description") if item.get(k) in saved), None)

    def observe_pdf(label, predicate):
        current = wait(lambda: (name if (name := title()) and predicate(name) else None))
        photo(label + "-title")
        if not current:
            raise RuntimeError("No matching sheet title at " + label)
        if os.environ.get("NP_PDF_RENDER") == "1":
            start = time.monotonic()
            delays = (0, 1, 3) if label in ("first", "next") else (0, 1, 3, 7, 12)
            if label == "reopened":
                delays += (24,)
            for delay in delays:
                time.sleep(max(0.0, start + delay - time.monotonic()))
                frame = f"{label}-body-{delay:02d}s"
                capture_start = time.monotonic()
                photo(frame)
                event("pdf-render-frame", stage=label, frame=frame + ".png", expected=current,
                      titleAtStart=start, captureStart=capture_start, captureEnd=time.monotonic())
        else:
            time.sleep(1.0)
            photo(label + "-body")
        event("pdf-preview", stage=label, name=current, expectedBody="ARCHIVED " + current)
        return current

    observe_pdf("first", lambda name: name == original.name)
    click("file-quick-look-next")
    neighbour = observe_pdf("next", lambda name: name != original.name)
    click("file-quick-look-previous")
    observe_pdf("back", lambda name: name == original.name)
    click("file-quick-look-next")
    observe_pdf("next-again", lambda name: name == neighbour)
    click("file-quick-look-open")
    def external_window():
        current = ctl("front-document")
        external = current["pid"] != pid and current["bundle"] not in ("", "com.apple.finder")
        window_name = current["title"]
        document_name = Path(unquote(urlparse(current["document"]).path)).name
        matches = neighbour in window_name or window_name == Path(neighbour).stem or document_name == neighbour
        return current if external and matches else None
    receiver = wait(external_window, seconds=12)
    photo("external-receiver")
    if not receiver:
        event("receiver-inconclusive", front=ctl("front-document"))
        raise RuntimeError("The expected external PDF window was not observed")
    uri = urlparse(receiver["document"])
    path = Path(unquote(uri.path)) if uri.scheme == "file" and uri.netloc in ("", "localhost") else None
    received = digest(path) if path and path.is_file() else None
    event("external-document", **receiver, receivedDigest=received, expected=saved[neighbour])
    if not received or received != saved[neighbour]:
        raise RuntimeError("Receiver document bytes could not be matched to the imported PDF")
    ctl("activate", pid)
    if not wait(lambda: ctl("front-document")["pid"] == pid):
        raise RuntimeError("Nearpane did not return to the foreground")
    observe_pdf("return", lambda name: name == neighbour)
    click("file-quick-look-close")
    if not wait(lambda: not node("file-quick-look-close") and bool(node(rows[original.name]))):
        raise RuntimeError("The archive did not return")
    photo("archive-return")
    click("file-archive-preview")
    observe_pdf("reopened", lambda name: name == original.name)
    click("file-quick-look-close")
    event("pdf-delivery-finished", selected=original.name, delivered=neighbour)
    raise SystemExit(0)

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

if os.environ.get("NP_BROWSER_GROUP") == "1":
    import http.server,threading
    from file_use import PAGE, Blocked
    # Snapshot the FileList during the drop event, before its protected window closes.
    PAGE=PAGE.replace(b"for(const f of files)",b"for(const f of Array.from(files))")
    receiver=[]
    scratch=Path(tempfile.mkdtemp(prefix="NPgroup-"))
    native=ctl
    log=event
    ctl("place",pid,"nearpane-main-window",0,34,735,525)
    chrome=Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    if not chrome.exists(): raise Blocked("Chrome binary is not installed on the runner.")
    class Receiver(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            self.send_response(200);self.send_header("Content-Type","text/html; charset=utf-8");self.end_headers();self.wfile.write(PAGE)
        def do_POST(self):
            try:
                n=int(self.headers.get("Content-Length","0"))
                if self.path!="/receipt" or not 0<n<=1300: raise ValueError()
                row=json.loads(self.rfile.read(n)); receiver.append({**row,"monotonic":round(time.monotonic(),3)})
                self.send_response(204)
            except (ValueError,TypeError): self.send_response(400)
            self.end_headers()
    server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Receiver)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    browser=subprocess.Popen([str(chrome),"--user-data-dir="+str(scratch/"chrome"),"--no-first-run","--no-default-browser-check",
                              "--disable-background-networking","--force-renderer-accessibility","--window-size=550,480","--window-position=470,270",
                              "http://127.0.0.1:"+str(server.server_port)+"/"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    import atexit
    atexit.register(browser.terminate)
    if not wait(lambda:any(r.get("ready") for r in receiver),15): raise Blocked("receiver missing")
    browserpid=browser.pid
    log("activate-isolated-chrome",pid=browserpid,activation=native("activate",browserpid));time.sleep(.8)
    def target_point_for(label,box_key):
        box=next(r[box_key] for r in reversed(receiver) if r.get("ready"))
        cx,cy=box["center"]; width,height=box["size"]
        attempts=[]
        for fraction in (.30, 0, -.30, .43, -.43):
            for vertical in (0,.30,-.30):
                point=[round(cx+width*fraction),round(cy+height*vertical)]
                hit=native("point",*point)
                attempts.append({"point":point,"pid":hit.get("pid"),"role":hit.get("role")})
                if hit.get("pid")!=browserpid:continue
                start=len(receiver)
                native("hover",*point);time.sleep(.2)
                if any(r.get("hit")==label and r.get("trusted") is True for r in receiver[start:]):
                    log("verified-browser-target",label=label,point=point,attempts=attempts)
                    return point
        log("no-exposed-browser-target",label=label,pid=browserpid,box=box,attempts=attempts)
        snap("browser-receiver-geometry")
        raise Blocked("The rendered browser element could not be reached by actual pointer input: "+label)

    inventory={p.name:digest(p) for p in paths}
    event("expected-bytes",inventory=inventory)
    def bring_back():
        ctl("activate",pid)
        time.sleep(.55)
    def deliver(stage,origin,subset):
        bring_back()
        observed=state(stage+"-rows")
        event("selection-text",stage=stage,labels=[n.get(k) for n in nodes() for k in ("description","title","value") if "已选" in str(n.get(k))])
        ctl("activate",browserpid)
        time.sleep(.45)
        ctl("hover",640,370)
        time.sleep(.2)
        dest=target_point_for("field","fileBox")
        bring_back()
        rid=observed[origin.name]
        x,y,w,h=node(rid)["frame"]
        source=(round(x+min(w*.25,42)),round(y+h/2))
        source_hit=ctl("rowhit",*source,rid)
        dest_hit=ctl("point",*dest)
        matched=source_hit.get("pid")==pid and any(n.get("id")==rid for n in source_hit.get("ancestors",[])) and dest_hit.get("pid")==browserpid
        event("transfer",stage=stage,matched=matched,source=source,sourceHit=source_hit,destination=dest,destinationHit=dest_hit)
        if not matched:raise Blocked("Wrong origin or destination")
        offset=len(receiver)
        event("drag-posted",stage=stage,post=ctl("drag",*source,*dest))
        expected={p.name:inventory[p.name] for p in subset}
        for delay in [.35,1.3,1.5]:
            time.sleep(delay)
            events=receiver[offset:]
            files=[r for r in events if r.get("method")=="drop"]
            drops=[r for r in events if r.get("drag")=="drop"]
            event("chrome-observed",stage=stage,expected=expected,drops=drops,files=files,
                  good=len(drops)==1 and drops[0].get("hitTarget")=="field" and drops[0].get("fileCount")==len(expected) and drops[0]["trusted"] and len(files)==len(expected) and {r["name"]:r["sha256"] for r in files}==expected and all(r["trusted"] and r["draft"]=="Existing synthetic draft, preserved." for r in files))
        photo(stage+"-result")
        (out/"browser.json").write_text(json.dumps(receiver,ensure_ascii=False))
    bring_back()
    def verify_count(n):
        labels=[str(o.get(k,"")).replace(" ","") for o in nodes() for k in ("title","description","value")]
        if (n and f"已选{n}项" not in labels) or (not n and any("已选" in v for v in labels)):
            state("unexpected-count-"+str(n))
            raise Blocked("Unexpected selection count")
    click("file-archive-select")
    click("file-archive-select-all")
    time.sleep(.65)
    verify_count(3)
    deliver("all-alpha",paths[0],paths)
    bring_back()
    click(rows[paths[1].name])
    time.sleep(.55)
    verify_count(2)
    deliver("unchecked-beta",paths[1],[paths[1]])
    bring_back()
    verify_count(2)
    deliver("checked-alpha",paths[0],[paths[0],paths[2]])
    bring_back()
    click("取消选择","text")
    time.sleep(.6)
    verify_count(0)
    deliver("cancelled-alpha",paths[0],[paths[0]])
    bring_back()
    click("file-archive-search");type_text("Keep")
    time.sleep(.45)
    if set(state("filter-before-select"))!={paths[2].name}:raise Blocked("Filter did not show Keep only")
    click("file-archive-select")
    click("file-archive-select-all")
    time.sleep(.5)
    verify_count(1)
    deliver("filtered-one",paths[2],[paths[2]])
    event("done",originals={p.name:digest(p) for p in paths})
    raise SystemExit(0)

if os.environ.get("NP_FINDER_RECEIVER_CONTROL") == "1":
    target = Path(tempfile.mkdtemp(prefix="NP-Receiving-"))
    reference = folder / ("Finder-control-" + unique + ".txt")
    reference.write_text("Native Finder destination calibration " + unique)
    inventory = {p.name: digest(p) for p in [reference, *paths]}
    source_after_import = {p.name: digest(p) for p in paths}
    if os.environ.get("NP_FINDER_REPLACED_SOURCE") == "1":
        for item in paths:
            kept = item.with_suffix(".original")
            item.rename(kept)
            item.write_text("Later file at the same path " + item.name)
            source_after_import[item.name] = digest(item)
            if digest(kept) != inventory[item.name] or digest(item) == inventory[item.name]:
                raise RuntimeError("Replacement fixture did not preserve both identities")
        event("source-replaced", archived=inventory, live=source_after_import)
    subprocess.run(["open", str(target)], check=True)
    time.sleep(.8)
    bounds = ctl("windowplace", finder, target.name, 430, 320, 550, 370).get("frame")
    if not bounds:
        raise RuntimeError("Missing independent receiving window")
    subprocess.run(["open", "-R", str(reference)], check=True)
    time.sleep(.8)
    ctl("windowplace", finder, folder.name, 0, 38, 630, 325)
    time.sleep(.45)

    def finder_drop(label, source, owner, name, identifier=None, items=None):
        expected = {key: inventory[key] for key in (items or [name])}
        baseline = {p.name for p in target.iterdir() if not p.name.startswith(".")}
        source_hit = ctl("rowhit", *source, identifier or name)
        matched = any(n.get("id") == identifier if identifier else
                      name in (n.get("title"), n.get("value"), n.get("description"))
                      for n in source_hit.get("ancestors", []))
        x, y, w, h = bounds
        for fx, fy in ((.74,.70), (.65,.79), (.85,.65), (.57,.86), (.92,.84), (.91,.46), (.88,.30), (.75,.91), (.64,.91)):
            end = [round(x + w*fx), round(y + h*fy)]
            hit = ctl("rowhit", *end, target.name)
            chain = hit.get("ancestors", [])
            if (hit.get("pid") == finder and hit.get("role") in ("AXList","AXScrollArea") and
                    any(n.get("role") == "AXWindow" and n.get("title") == target.name for n in chain)):
                break
        else:
            photo(label + "-covered")
            event("receiver-blocked", stage=label, reason="Finder receiving area is not exposed")
            return None
        event("receiver-endpoints", stage=label, source=source, sourceHit=source_hit,
              destination=end, destinationHit=hit, expected=expected)
        if source_hit.get("pid") != owner or not matched or baseline.intersection(expected):
            raise RuntimeError("Source or empty destination not verified")
        photo(label + "-before")
        posted = ctl("drag", *source, *end)
        event("receiver-release", stage=label, posted=posted)
        started = time.monotonic()
        received = False
        for delay in (.25, 1.0, 3.0, 5.0):
            time.sleep(max(0, started + delay - time.monotonic()))
            got = {p.name: digest(p) for p in target.iterdir() if p.is_file() and
                   not p.name.startswith(".") and p.name not in baseline}
            received = got == expected
            event("receiver-readback", stage=label, name=name, actual=got,
                  expected=expected, received=received)
            if received: break
        for delivered in sorted(target.iterdir()):
            if delivered.name not in got or not delivered.is_file():
                continue
            with delivered.open("rb") as payload:
                prefix = payload.read(96).hex()
            kind = subprocess.run(["/usr/bin/file", "-b", str(delivered)], capture_output=True, text=True)
            event("receiver-content", stage=label, name=delivered.name, bytes=delivered.stat().st_size,
                  fileType=kind.stdout.strip(), prefixHex=prefix, symlink=delivered.is_symlink(),
                  receivedDigest=got[delivered.name], archivedDigest=inventory.get(delivered.name),
                  liveDigest=source_after_import.get(delivered.name))
        photo(label + "-after")
        return received

    source = ctl("find", finder, "text", reference.name)
    if not source.get("frame"):
        raise RuntimeError("Finder reference unavailable")
    positive = finder_drop("finder-origin", mid(source), finder, reference.name)
    subprocess.run(["open", str(app)], check=True)
    ctl("activate", pid)
    ctl("place", pid, "nearpane-main-window", 0, 34, 735, 525)
    time.sleep(.65)
    results = {}
    for index, area in enumerate(("icon","label")):
        item = paths[index]
        identifier = rows[item.name]
        frame = node(identifier)["frame"]
        x,y,w,h = frame
        point = [round(x + (22 if area == "icon" else w/2)), round(y + h/2)]
        results[area] = finder_drop("archive-" + area, point, pid, item.name, identifier)
        ctl("activate",pid)
        time.sleep(.4)
    pair_root = target / "Group"
    pair_root.mkdir()
    subprocess.run(["open", str(pair_root)], check=True)
    time.sleep(.8)
    target = pair_root
    bounds = ctl("windowplace", finder, target.name, 430, 320, 550, 370).get("frame")
    if not bounds:
        raise RuntimeError("Group receiving window unavailable")
    ctl("activate", pid)
    time.sleep(.6)
    if node("file-archive-select").get("frame"):
        click("file-archive-select")
    click("file-archive-select-all")
    time.sleep(.45)
    labels = {str(n.get(k, "")).replace(" ", "") for n in nodes()
              for k in ("description", "title", "value")}
    event("selection-count", labels=sorted(v for v in labels if "已选" in v))
    if "已选3项" in labels:
        photo("group-selection")
        origin = paths[2].name
        rid = rows[origin]
        results["three"] = finder_drop("archive-three", mid(node(rid)), pid, origin, rid,
                                       items=[p.name for p in paths])
    event("comparison", finderControl=positive, archive=results,
          sourcePathsUnchangedByDrop={p.name: digest(p) == source_after_import[p.name] for p in paths},
          archivedBytes=inventory)
    raise SystemExit(0)

if os.environ.get("NP_MULTI_DELIVERY") == "1":
    # Compare a single archived file and a selected pair in separate empty Finder folders.
    # Verify the actual receiving directory, item count, names and bytes after each release.
    root = Path(tempfile.mkdtemp(prefix="NP-delivery-"))
    inventory = {p.name: digest(p) for p in paths}
    deliveries = []
    ctl("place", pid, "nearpane-main-window", 0, 34, 735, 525)
    triple = os.environ.get("NP_THREE_SELECTED") == "1"
    group = paths[:3] if triple else paths[:2]
    for label, selected in (("single", [paths[2]]), ("pair", group), ("pair-again", group)):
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
            if f"已选{len(selected)}项" not in labels:
                event("selection-readback", stage=label, verifiedPair=False,
                      selectionLabels=[v for v in labels if "已选" in v], priorDeliveries=deliveries)
                if label == "pair-again":
                    break
                raise RuntimeError("Requested selection count was not verified")
        origin = selected[-1 if label=="pair" else 1] if triple and label!="single" else selected[0]
        event("chosen-origin",stage=label,origin=origin.name,expected=[x.name for x in selected])
        item = node(rows[origin.name])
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
        source_hit = ctl("rowhit",*source,rows[origin.name])
        event("multi-endpoints",stage=label,source=source,sourceHit=source_hit,
              destination=dest,destinationHit=target_hit,layout=layout)
        if not target_hit or source_hit.get("pid")!=pid or not any(
            n.get("id")==rows[origin.name] for n in source_hit.get("ancestors",[])):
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
    event("multi-result",groupSize=len(group),singleControl=deliveries[0],pairMatched=deliveries[1],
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

if os.environ.get("NP_FINDER_PAIR") != "1":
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

# Independent reappearance check on one synthetic payload. Never touch product metadata.
if os.environ.get("NP_SIBLING_RESTORE") == "1":
    try:
        alpha, beta, keep = paths
        if set(restored) != {alpha.name,keep.name} or node("file-archive-search").get("value"):
            raise RuntimeError("Unexpected archive baseline")
        key = restored[alpha.name]
        record = str(uuid.UUID(key.removeprefix("file-archive-item-"))).upper()
        support = (Path.home()/"Library"/"Application Support").resolve()
        copies = [s for s in support.rglob(record+"/"+alpha.name)
                  if s.resolve()==s and s.is_file() and s.parent.name==record and digest(s)==digest(alpha)]
        if len(copies)!=1:
            raise RuntimeError("No unique synthetic copy: "+str(len(copies)))
        saved = copies[0]
        sidecar = saved.parent.parent/(".nearpane-record-"+record+".json")
        def metadata():
            if sidecar.is_symlink() or not sidecar.exists(): return None
            return json.loads(sidecar.read_text())
        initial = metadata()
        if not initial or initial.get("name")!=alpha.name:
            raise RuntimeError("Identity metadata missing")
        sibling = saved.with_name("Backup-"+unique+".txt")
        def observe(label):
            current = {x["identifier"]:x.get("description") or x.get("title") for x in nodes()
                       if x.get("identifier","").startswith("file-archive-item-")}
            event("record-observation",stage=label,rows=current,record=key,pid=pid,metadata=metadata(),
                  saved=digest(saved),sibling=digest(sibling),sources={p.name:digest(p) for p in paths})
            photo(label)
            return current
        with sibling.open("x") as temp:
            temp.write("Independent backup "+unique+" only.\n")
        event("fixture-sibling",path=str(sibling.relative_to(support)),record=record,original=digest(alpha),
              independent=digest(sibling),different=digest(sibling)!=digest(saved))
        if observe("12-before-trash")!={v:k for k,v in restored.items()}:
            raise RuntimeError("Archive changed before selection")
        if node("file-archive-delete"): raise RuntimeError("Existing selection")
        if node("file-archive-select"): click("file-archive-select")
        click(key)
        button=wait(lambda:node("file-archive-delete"),3)
        selected=node(key)
        event("selection-check",beforeDelete=button,selected=selected,expected=alpha.name)
        if not button or alpha.name not in [selected.get(field) for field in ("title","description","value")]:
            raise RuntimeError("No exact Alpha selection")
        if observe("13-selected")!={v:k for k,v in restored.items()} or digest(saved)!=digest(alpha):
            raise RuntimeError("Unexpected selection or change")
        click("file-archive-delete")
        gone=wait(lambda:not saved.exists(),5)
        time.sleep(1)
        observe("14-after-trash")
        if not gone or saved.exists() or not sibling.exists() or saved.parent.resolve()!=saved.parent:
            raise RuntimeError("No observed removal with surviving sibling")
        click("main-nav-modules");click("main-nav-library");click("settings-nav-fileArchive",optional=True)
        time.sleep(.8)
        observe("15-return-to-archive")
        if os.environ.get("NP_FINDER_PAIR")=="1":
            def finder_return(original, destination, label):
                if destination.exists() or destination.is_symlink() or not destination.parent.is_dir():
                    raise RuntimeError("Unexpected state before Finder Put Back")
                subprocess.run(["osascript","-e",'tell application "Finder" to open trash',
                                "-e",'tell application "Finder" to activate'],check=True,timeout=10)
                time.sleep(1)
                finder=ctl("apps","com.apple.finder")[0]["pid"]
                def find_label(name):
                    return ctl("find",finder,"text",name)
                def match(h,title):
                    return h.get("pid")==finder and any(title in (a["title"],a["description"],a["value"])
                                                         for a in h.get("ancestors",[]))
                found=wait(lambda:find_label(original.name),4)
                photo(label+"-trash")
                if not found or not found.get("frame"):
                    raise RuntimeError("Trash item not visible")
                xy=mid(found)
                h=ctl("rowhit",*xy,original.name)
                event("trash-hit",stage=label,hit=h,target=original.name,xy=xy)
                if not match(h,original.name) or not any(a["role"]=="AXWindow" and a["title"] in ("Trash","Bin","废纸篓","垃圾桶") for a in h["ancestors"]):
                    raise RuntimeError("Exact Finder trash hit not verified")
                ctl("contextclick",*xy)
                time.sleep(.6)
                photo(label+"-context")
                menu=next((n for t in ("Put Back","放回原处","放回原位置") if (n:=find_label(t)) and n.get("role")=="AXMenuItem"),None)
                if not menu: raise RuntimeError("Put Back menu action missing")
                at=mid(menu)
                check=ctl("rowhit",*at,menu["title"])
                event("restore-hit",stage=label,hit=check,xy=at,menu=menu)
                if not menu["title"] or not match(check,menu["title"]) or check["role"]!="AXMenuItem":
                    raise RuntimeError("Put Back item hit not verified")
                ctl("click",*at)
                ok=wait(lambda:digest(destination)==digest(original),5)
                event("finder-return",stage=label,original=original.name,destination=destination.name,
                      record=destination.parent.name,sha=digest(destination),expected=digest(original),same=bool(ok))
                photo(label+"-returned")
                if not ok:raise RuntimeError("No returned payload matching the expected digest")
            finder_return(alpha,saved,"15a-alpha")
            beta_key=initial_rows[beta.name].removeprefix("file-archive-item-")
            beta_saved=saved.parent.parent/str(uuid.UUID(beta_key)).upper()/beta.name
            if beta_saved.parent.resolve()!=beta_saved.parent: raise RuntimeError("Unexpected parent")
            finder_return(beta,beta_saved,"15b-control")
            subprocess.run(["open",str(app)],check=True)
            time.sleep(.8)
            click("main-nav-modules");click("main-nav-library");click("settings-nav-fileArchive",optional=True)
        else:
            # Exact-path reconstitution, NOT a claim of Finder Put Back. No overwrites.
            with saved.open("xb") as restored_copy:
                restored_copy.write(alpha.read_bytes())
            event("synthetic-return",path=saved.name,sha256=digest(saved),same=digest(saved)==digest(alpha))
        time.sleep(.8)
        observe("16-bytes-returned")
        previous=pid
        if ctl("front").get("pid")!=pid:
            raise RuntimeError("Candidate not frontmost")
        subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "q" using command down'],check=True)
        event("cmd-q",old=previous)
        if not wait(lambda:all(a["pid"]!=previous for a in ctl("apps",info["CFBundleIdentifier"])),15):
            raise RuntimeError("Normal quit not observed")
        event("normal-exit",old=previous)
        subprocess.run(["open",str(app)],check=True)
        fresh=wait(lambda:[a for a in ctl("apps",info["CFBundleIdentifier"])
                           if Path(a["path"]).resolve()==app and a["pid"]!=previous],15)
        if not fresh or len(fresh)!=1:raise RuntimeError("Ambiguous relaunch")
        pid=fresh[0]["pid"]
        event("relaunch",old=previous,new=pid)
        time.sleep(1)
        subprocess.run(["open",str(app)],check=True)
        time.sleep(.75)
        click("product-permission-guidance-close",optional=True)
        click("main-nav-library")
        click("settings-nav-fileArchive",optional=True)
        time.sleep(1.2)
        visible=observe("17-new-process")
        if visible.get(key) in (alpha.name,sibling.name):
            click(key)
            if wait(lambda:node("file-archive-preview").get("frame"),3):
                click("file-archive-preview")
                time.sleep(1.4)
                event("preview-after-return",name=node("file-quick-look-name"))
                photo("18-preview-returned")
                click("file-quick-look-close",optional=True)
        if os.environ.get("NP_RESTORED_DRAG")=="1":
            click("file-archive-search")
            type_text("Alpha")
            time.sleep(.6)
            observe("19-alpha-query")
            if node("file-archive-search").get("value")!="Alpha" or ctl("front").get("pid")!=pid:
                raise RuntimeError("Query focus unavailable")
            subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "a" using command down',
                            "-e",'tell application "System Events" to key code 51'],check=True)
            time.sleep(.7)
            if node("file-archive-search").get("value") or observe("20-query-clear")!=visible:
                raise RuntimeError("Archive filter did not reset")
            root = Path(tempfile.mkdtemp(prefix="NP-delivery-"))
            inventory = {p.name: digest(p) for p in paths}
            replacement_hash = None
            if os.environ.get("NP_CHANGED_ORIGINAL_AFTER_RESTORE") == "1":
                # The original is a disposable sample created earlier in this run.
                displaced = root / "preserved-import-source"
                alpha.rename(displaced)
                with alpha.open("xb") as replacement:
                    replacement.write(b"Changed after Finder Put Back and normal relaunch.\n")
                replacement_hash = digest(alpha)
                if digest(displaced) != inventory[alpha.name] or replacement_hash == inventory[alpha.name]:
                    raise RuntimeError("Source replacement fixture was not established")
                event("changed-source", saved=digest(saved), original=inventory[alpha.name], replacement=replacement_hash)
            deliveries = []
            ctl("place", pid, "nearpane-main-window", 0, 34, 735, 525)
            for label, selected in (("control", [beta]), ("restored", [alpha])):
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
                item = node(initial_rows[selected[0].name])
                event("source-row",stage=label,item=item,initialName=selected[0].name)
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
                source_hit = ctl("rowhit",*source,initial_rows[selected[0].name])
                event("multi-endpoints",stage=label,source=source,sourceHit=source_hit,
                      destination=dest,destinationHit=target_hit,layout=layout)
                if not target_hit or source_hit.get("pid")!=pid or not any(
                    n.get("id")==initial_rows[selected[0].name] for n in source_hit.get("ancestors",[])):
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
            observe("21-after-delivery")
            if replacement_hash is not None:
                event("after-replacement-delivery", correct=deliveries, originalAtPath=digest(alpha), replacement=replacement_hash, stored=digest(saved), initial=inventory[alpha.name])
                if deliveries != [True, True] or digest(alpha) != replacement_hash or digest(saved) != inventory[alpha.name]:
                    raise RuntimeError("Restored attachment delivery diverged after original replacement")
    except Exception as exc:
        event("partial",reason=str(exc))
        photo("sibling-blocked")
        raise
