"""Check side panel history and drag six synthetic files in a disposable runner."""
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
paths = [folder / ("F" + name + suffix) for name in ("01", "02", "03", "04", "05", "06")]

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
    if i>=4:
        event("source-layout",layout=ctl("windowplace",finder,folder.name,35,270,705,400))
        time.sleep(.5)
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
    time.sleep(.35)
    photo("import-"+str(i+1))

def view(stage):
    board=node(board_id)
    visible=[]
    for path in paths:
        r=node(path.name,"text")
        if not r.get("frame"):continue
        x,y=mid(r)
        h=ctl("rowhit",x,y,path.name)
        if h.get('pid')==pid and any(path.name in (q.get("title"),q.get("description"),q.get("value")) for q in h.get('ancestors',[])):
            visible.append([path.name,x,y])
    visible.sort(key=lambda r:(r[2],r[1]))
    event("visible",stage=stage,items=visible,frame=board.get("frame"))
    photo(stage)
    return visible
def wheel(n,stage):
    pt=mid(node(board_id))
    hit=ctl("rowhit",*pt,board_id)
    event("wheel-hit",point=pt,hit=hit,lines=n)
    if hit.get("pid")!=pid or not any(q.get("id")==board_id for q in hit.get("ancestors",[])):raise RuntimeError("covered board")
    event("wheel",lines=n,posted=ctl("wheel",*pt,n))
    time.sleep(.72)
    return view(stage)
def deliver(name,label):
    target=Path(tempfile.mkdtemp(prefix="receive-"+label))
    subprocess.run(["open",str(target)],check=True)
    time.sleep(.8)
    layout=ctl("windowplace",finder,target.name,215,187,610,349)
    time.sleep(.5)
    x,y,w,h=layout["frame"]
    dest=(round(x+w*.75),round(y+h*.72))
    dst=ctl("rowhit",*dest,target.name)
    r=node(name,"text")
    if not r.get("frame"):return event("no-source",name=name)
    src=mid(r)
    hit=ctl("rowhit",*src,name)
    event("endpoints",stage=label,src=src,dest=dest,hit=hit,target=dst)
    if dst.get("pid")!=finder or not any(q.get("role")=="AXWindow" and q.get("title")==target.name for q in dst.get("ancestors",[])):return event("blocked",stage=label)
    if hit.get("pid")!=pid or not any(name in (q.get("title"),q.get("description"),q.get("value")) for q in hit.get("ancestors",[])):return event("blocked-source",stage=label)
    event("posted",stage=label,result=ctl("drag",*src,*dest))
    wait(lambda:(target/name).is_file(),4)
    actual={q.name:digest(q) for q in target.iterdir() if q.is_file() and not q.name.startswith(".")}
    event("delivered",stage=label,expected={name:digest(folder/name)},actual=actual)
    photo(label)

subprocess.run(["open",str(app)],check=True);time.sleep(.8)
click("main-nav-settings")
click("settings-nav-displays")
for key,label in (("top","上方"),("bottom","下方"),("left","左侧"),("right","右侧")):
    ctl("activate",pid);time.sleep(.5)
    if not node("sidebar-position").get("frame"):
        click("main-nav-settings",optional=True);click("settings-nav-displays",optional=True)
    clicked=click(label,"text",optional=True)
    time.sleep(1)
    val=node(label,"text").get("value")
    event("edge",key=key,clicked=clicked,value=val)
    photo(key+"-position")
    if not clicked or str(val).lower() not in ("1","true"):continue
    if not node(board_id).get("frame"):
        click("nearpane-domain-com.holdsnow.nearpane.files",optional=True)
        time.sleep(.6)
    if not node(board_id).get("frame"):
        event("missing",key=key)
        continue
    try:
        view(key+"-entry")
        for i in range(3):
            seen=wheel(10,key+"-older-"+str(i))
            if any(it[0]=="F02.txt" for it in seen):
                deliver("F02.txt",key+"-fifth")
                break
        for i in range(3):
            seen=wheel(-10,key+"-recent-"+str(i))
            if any(it[0]=="F06.txt" for it in seen):break
    except Exception as e:
        event("blocked-edge",key=key,reason=str(e))
        photo(key+"-blocked")
