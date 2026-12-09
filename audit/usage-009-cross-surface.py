"""Alternate real editing between notebook shelf and main window and verify saved content."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/cross-surface")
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
import tempfile
native = Path(tempfile.mkdtemp())/"key"
source = native.with_suffix(".m")
source.write_text(r'''
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
int main(int argc, const char **v) { @autoreleasepool {
    if(argc!=3)return 2;
    int pid=atoi(v[1]); NSString *action=@(v[2]);
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid)return 3;
    if([action isEqual:@"selected"]){
        AXUIElementRef app=AXUIElementCreateApplication(pid); CFTypeRef focus=NULL,text=NULL;
        AXError rc=AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute,&focus);
        if(!rc && focus)rc=AXUIElementCopyAttributeValue((AXUIElementRef)focus,kAXSelectedTextAttribute,&text);
        if(!rc && text && CFGetTypeID(text)==CFStringGetTypeID()) fputs([(__bridge NSString*)text UTF8String],stdout);
        if(text)CFRelease(text);if(focus)CFRelease(focus);CFRelease(app);return rc==0?0:4;
    }
    CGKeyCode code;
    if([action isEqual:@"select-all"])code=0;else if([action isEqual:@"end"])code=125;else if([action isEqual:@"undo"])code=6;else if([action isEqual:@"quit"])code=12;else return 2;
    for(int i=0;i<2;i++){
        CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);
        CGEventSetFlags(e,kCGEventFlagMaskCommand);CGEventPost(kCGHIDEventTap,e);CFRelease(e);
        [NSThread sleepForTimeInterval:.06];
    }
    return 0;
}}
''')
subprocess.run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",str(source),"-o",str(native)],check=True)
def cmdkey(key):
    return subprocess.check_output([str(native),str(pid),key],text=True,timeout=5)

main_editor="notebook-editor-document"
shelf="quick-notes-editor"
def record(stage):
    values={k:node(k).get("value") for k in (main_editor,shelf)}
    event("editors",stage=stage,**values)
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    return values
def shelf_open():
    if node(shelf).get("frame"):return
    if not node("nearpane-domain-com.holdsnow.nearpane.memo").get("frame"):click("nearpane-domain-more")
    click("nearpane-domain-com.holdsnow.nearpane.memo")
    time.sleep(.35)
    if not node(shelf).get("frame"):
        event("no-shelf",ui=[i.get("identifier") for i in ctl("dump",pid) if i.get("identifier")])
        raise RuntimeError("Shelf notebook editor missing")
click("main-nav-modules")
module="module-enabled-com.holdsnow.nearpane.memo"
if node(module).get("value") in ("0","false"):click(module)
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
click(main_editor)
if node(main_editor).get("value") not in ("",None):raise RuntimeError("Fresh synthetic notebook required")
type_text("BASE")
record("01-base")
shelf_open()
record("02-open-shelf")
def append_in(editor,token):
    click(editor);cmdkey("end");type_text(token)
missing=[]
for step,(editor,token) in enumerate(((shelf," S1"),(main_editor," W1"),(shelf," S2"),(main_editor," W2"),(shelf," S3"),(main_editor," W3")),start=1):
    append_in(editor,token)
    v=record("03-pair-"+str(step))
    if any(token.strip() not in (v.get(k) or "") for k in (shelf,main_editor)):
        missing.append({"step":step,"token":token,"values":v})
event("alternation",differences=missing)
# With the last text inserted in the main window, undo only that last local edit.
click(main_editor);cmdkey("end");cmdkey("undo");time.sleep(.5)
record("04-undo-in-main")
append_in(main_editor," END")
click("main-nav-modules");time.sleep(.3)
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
record("05-library-return")
cmdkey("quit")
deadline=time.monotonic()+15
while time.monotonic()<deadline and any(a["pid"]==pid for a in ctl("apps",info["CFBundleIdentifier"])): time.sleep(.25)
if any(a["pid"]==pid for a in ctl("apps",info["CFBundleIdentifier"])):raise RuntimeError("Normal quit not confirmed")
subprocess.run(["open",str(app)],check=True)
next_hosts=[]
deadline=time.monotonic()+15
while time.monotonic()<deadline:
    next_hosts=[a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app and a["pid"]!=pid]
    if len(next_hosts)==1:break
    time.sleep(.25)
if len(next_hosts)!=1:raise RuntimeError("Missing fresh process after open")
previous=pid;pid=next_hosts[0]["pid"];event("relaunched",previous=previous,current=pid)
time.sleep(1);subprocess.run(["open",str(app)],check=True);time.sleep(.7)
click("product-permission-guidance-close",optional=True)
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
record("06-fresh-process")
