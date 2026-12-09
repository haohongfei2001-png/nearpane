"""Exercise opt-in download collection with actual Chrome downloads on a disposable Mac."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/browser-downloads")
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
import http.server
import tempfile
import threading
import uuid

click("main-nav-modules")
toggle="module-enabled-com.holdsnow.nearpane.files"
if node(toggle).get("value") in ("0","false"):click(toggle)
time.sleep(.7)
def front():
    subprocess.run(["open",str(app)],check=True)
    time.sleep(.65)
def archive():
    front()
    click("main-nav-library")
    click("settings-nav-fileArchive",optional=True)
    time.sleep(.5)
def settings():
    archive()
    click("archive-file-settings")
    if not node("settings-file-downloads").get("frame"):raise RuntimeError("File setting did not open")
def photo(stage):
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
def rows(stage):
    names=[item.get("description") or item.get("title") for item in ctl("dump",pid) if item.get("identifier","").startswith("file-archive-item-")]
    event("warehouse",stage=stage,rows=names)
    photo(stage)
    return names
def setting_state(stage):
    values={key:node(key).get("value") for key in ("settings-file-downloads","settings-file-downloads-issue")}
    event("setting",stage=stage,**values)
    photo(stage)
    return values
def handle_dialog():
    for bundle in ("com.apple.UserNotificationCenter","com.apple.SecurityAgent","com.apple.usernotificationcenterui","com.apple.notificationcenterui","com.apple.CoreServicesUIAgent"):
        for p in ctl("apps",bundle):
            tree=ctl("dump",p["pid"])
            labels=[v for a in tree for v in (a.get("description"),a.get("title"),a.get("value")) if isinstance(v,str)]
            s=" ".join(labels).lower()
            if "nearpane" not in s or not ("download" in s or "下载" in s):continue
            for a in tree:
                if a.get("role")!="AXButton" or not a.get("frame"):continue
                if not any(a.get(k) in ("Allow","允许","OK","好") for k in ("description","title","value")):continue
                x,y,w,h=a["frame"];x+=w/2;y+=h/2
                if ctl("point",x,y).get("pid")==p["pid"]:
                    photo("system-download-permission")
                    ctl("click",x,y);event("download-permission",clicked=True);time.sleep(.8)
                    return
settings()
first=setting_state("01-default")
if str(first["settings-file-downloads"]).lower() not in ("0","false"):raise RuntimeError("Fresh default is already enabled")
download_dir=Path.home()/"Downloads"
download_dir.mkdir(exist_ok=True)
root=Path(tempfile.mkdtemp(prefix="NP009-clean-browser-"))
prefix="NP009-"+uuid.uuid4().hex[:7]+"-"
phases=("Before","Enabled","Disabled","Reenabled")
contents={prefix+n+".txt":("Nearpane browser download\n"+n+"\n").encode() for n in phases}
class Receiver(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_GET(self):
        name=self.path.lstrip("/")
        if name not in contents:
            self.send_response(200 if self.path=="/" else 404)
            self.end_headers()
            self.wfile.write(b"Nearpane local file collection test")
            return
        data=contents[name]
        self.send_response(200);self.send_header("Content-Type","application/octet-stream")
        self.send_header("Content-Disposition",'attachment; filename="'+name+'"');self.send_header("Content-Length",str(len(data)));self.end_headers();self.wfile.write(data)
        event("download-served",name=name,length=len(data))
server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Receiver)
threading.Thread(target=server.serve_forever,daemon=True).start()
url=f"http://127.0.0.1:{server.server_port}/"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
browser=[chrome,"--user-data-dir="+str(root/"profile"),"--no-first-run","--no-default-browser-check","--disable-background-networking","--force-renderer-accessibility"]
def visit(uri):
    return subprocess.Popen(browser+[uri],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
visit(url)
time.sleep(1.8)
def download(phase):
    name=prefix+phase+".txt"
    path=download_dir/name
    if path.exists():raise RuntimeError("Fixture name collision")
    visit(url+name)
    deadline=time.monotonic()+18
    while time.monotonic()<deadline and (not path.is_file() or path.read_bytes()!=contents[name]):
        time.sleep(.25)
    if not path.is_file():photo("browser-download-missing-"+phase);raise RuntimeError("Chrome did not finish downloading "+name)
    assert path.read_bytes()==contents[name]
    event("browser-file",phase=phase,name=name,bytes=path.stat().st_size,sha256=hashlib.sha256(path.read_bytes()).hexdigest())
    time.sleep(4.5)
def set_switch(want):
    settings()
    state=node("settings-file-downloads").get("value")
    if str(state).lower() not in ("0","1","true","false"):raise RuntimeError("Unrecognized switch value: "+str(state))
    if (str(state).lower() in ("1","true"))!=want:
        click("settings-file-downloads")
    time.sleep(.8);handle_dialog()
    setting_state("switch-"+str(want)+"-"+str(int(time.monotonic())))
download("Before")
archive();rows("02-off-baseline")
set_switch(True)
download("Enabled")
archive();rows("03-enabled")
set_switch(False)
download("Disabled")
archive();rows("04-disabled")
set_switch(True)
download("Reenabled")
archive();rows("05-reenabled")
owned=Path.home()/"Library/Application Support"
for p in owned.glob("*"):
    if p.is_dir() and any(token in p.name.lower() for token in ("nearpane","riftlet","holdsnow")):
        for saved in p.rglob(prefix+"*.txt"):
            event("saved-copy",name=saved.name,relative=str(saved.relative_to(owned)),sha256=hashlib.sha256(saved.read_bytes()).hexdigest(),matches=saved.read_bytes()==contents.get(saved.name))
event("finished",originals={n:(download_dir/n).read_bytes()==c for n,c in contents.items()})
server.shutdown()
