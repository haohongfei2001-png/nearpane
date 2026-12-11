"""Exercise the real TextEdit full-screen Space and prove which Nearpane controls are physically reachable."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

import tempfile

out = Path(os.environ.get("OUT", "evidence/native-fullscreen"))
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
    raise RuntimeError("Opened bundle differs from the fixed candidate")
if not os.environ.get("INPUT_TOOL"):
    helper_dir = tempfile.TemporaryDirectory()
    pointer = Path(helper_dir.name) / "input"
    subprocess.run(["xcrun", "clang", "-O1", "-fobjc-arc", "-framework", "AppKit", "-framework",
                    "ApplicationServices", str(Path(__file__).with_name("file_ax.m")), "-o", str(pointer)], check=True)
    os.environ["INPUT_TOOL"] = str(pointer)
hosts=[a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app]
if len(hosts)!=1: raise RuntimeError("Candidate host is ambiguous")
pid=hosts[0]["pid"]; access=ctl("access")
event("identity",source=info["NearpaneSourceRevision"],version=info["CFBundleShortVersionString"],pid=pid,access=access)
if not all(access.get(k) for k in ("ax","post","screen")):raise RuntimeError("Incomplete desktop access")
ctl("activate",pid)
click("product-permission-guidance-close",optional=True)

import uuid
root=Path(tempfile.mkdtemp())
probe=root/"visible.m"
probe.write_text(r'''
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
int main(int argc,const char **v){ @autoreleasepool{
 if(argc!=4)return 2;int host=atoi(v[1]),te=atoi(v[2]);NSMutableArray *found=[NSMutableArray array];
 NSArray *wins=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
 for(NSDictionary *w in wins){int pid=[w[(id)kCGWindowOwnerPID] intValue];if(pid!=host && pid!=te)continue;
   [found addObject:@{@"pid":@(pid),@"num":w[(id)kCGWindowNumber],@"layer":w[(id)kCGWindowLayer],@"name":w[(id)kCGWindowName]?:@"",@"rect":w[(id)kCGWindowBounds]}];}
 id state = NSNull.null;
 AXUIElementRef app = AXUIElementCreateApplication(te);
 CFTypeRef windows = NULL;
 if (AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&windows)==kAXErrorSuccess && windows) {
   NSString *marker = [NSString stringWithUTF8String:v[3]];
   for (id item in (__bridge NSArray *)windows) {
     AXUIElementRef window = (__bridge AXUIElementRef)item;
     CFTypeRef name = NULL, value = NULL;
     if (AXUIElementCopyAttributeValue(window,kAXTitleAttribute,&name)!=kAXErrorSuccess || !name) continue;
     NSString *title = CFBridgingRelease(name);
     if (![title isKindOfClass:NSString.class] || ![title containsString:marker]) continue;
     if (AXUIElementCopyAttributeValue(window,CFSTR("AXFullScreen"),&value)==kAXErrorSuccess && value)
       state = CFBridgingRelease(value);
     break;
   }
   CFRelease(windows);
 }
 CFRelease(app);
 NSDictionary *d=@{@"fixtureFullscreen":state,@"front":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),@"visible":found};
 NSData *j=[NSJSONSerialization dataWithJSONObject:d options:0 error:nil];fwrite(j.bytes,1,j.length,stdout);return 0;
}}
''')
bin=root/"visible"
subprocess.run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",str(probe),"-o",str(bin)],check=True)
click("main-nav-settings",optional=True);click("settings-nav-displays",optional=True)
setting=node("np.fullscreen.enabled")
if not setting.get("frame"):event("preference-unavailable", reason="No full-screen preference at this entry")
if str(setting.get("value")).lower() in ("0","false"):click("np.fullscreen.enabled")
event("preference",initial=setting.get("value"),enabled=node("np.fullscreen.enabled").get("value"),permissionNotice=node("np.fullscreen.permission-needed"),guide=node("np.fullscreen.open-permissions"))
resume=os.environ.get("NP_FS_RESUME")=="1"
doc="notebook-editor-document"
def bodies(stage):
    body=node(doc).get("value")
    side=node("quick-notes-editor").get("value")
    event("bodies",stage=stage,body=body,side=side)
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    return body
seed="PreFS"+uuid.uuid4().hex[:6]
seeded=None
if resume:
    try:
        for control in ("main-nav-library","settings-nav-memoArchive",doc):click(control)
        baseline=bodies("00a-origin")
        type_text(seed)
        result=bodies("00b-inserted")
        if result and result.count(seed)==1 and result.replace(seed,"")==baseline:seeded=result
    except Exception as e:event("partial-before",detail=str(e))
filename="Nearpane-fullscreen-"+uuid.uuid4().hex[:7]+".txt"
f=root/filename;f.write_text("Nearpane full-screen control")
subprocess.run(["open","-a","TextEdit",str(f)],check=True)
stop=time.monotonic()+12;te=None;matches=[]
while time.monotonic()<stop:
    arr=ctl("apps","com.apple.TextEdit")
    if arr:
        te=arr[0]["pid"]; windows=json.loads(subprocess.check_output([str(bin),str(pid),str(te),f.stem]))["visible"]
        matches=[w for w in windows if w["pid"]==te and filename.removesuffix(".txt") in w["name"]]
        if matches:break
    time.sleep(.35)
if not te or not matches:raise RuntimeError("TextEdit witness window missing")
marker=matches[0]["num"]
def fs():
    state=json.loads(subprocess.check_output([str(bin),str(pid),str(te),f.stem]))["fixtureFullscreen"]
    return "true" if state is True else "false" if state is False else "unknown"
def snapshot(stage):
    scene=json.loads(subprocess.check_output([str(bin),str(pid),str(te),f.stem]))
    reachable=[]
    for c in ctl("dump",pid):
        ident=c.get("identifier","")
        if not (ident=="nearpane-open-panel" or ident.startswith(("np.fullscreen.","np.sidebar.open.","nearpane-domain-"))):continue
        if ident.startswith("nearpane-domain-workspace") or c.get("role")!="AXButton":continue
        live=ctl("find",pid,"id",ident)
        if not live.get("frame"):continue
        x,y,w,h=live["frame"];x+=w/2;y+=h/2
        hit=ctl("rowhit",x,y,ident)
        ok=hit.get("pid")==pid and any(a.get("id")==ident for a in hit.get("ancestors",[]))
        reachable.append({"id":ident,"point":[x,y],"hit":ok,"hitPID":hit.get("pid")})
    event("scene",stage=stage,textEditFullscreen=fs(),textEditVisible=any(w["num"]==marker for w in scene["visible"]),cg=scene,controls=reachable)
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    return reachable
snapshot("01-normal")
def toggle(expect):
    ctl("activate",te);time.sleep(.45)
    if fs()==expect:return True
    a=ctl("keyboard",te,"fullscreen");event("fullscreen-shortcut",target=expect,response=a)
    if not a.get("posted"):return False
    until=time.monotonic()+9
    while time.monotonic()<until and fs()!=expect:time.sleep(.35)
    return fs()==expect
if not toggle("true"):
    snapshot("02-no-system-transition");raise RuntimeError("OS did not enter native full screen")
for stage,delay in (("02-fullscreen",1.0),("03-settled",3.0),("04-recheck",4.0)):
    time.sleep(delay);controls=snapshot(stage)
available=[c for c in controls if c["hit"] and (c["id"].startswith(("np.fullscreen.open.","np.sidebar.open.")) or c["id"]=="nearpane-open-panel")]
if available:
    selected=next((c for c in available if "memo" in c["id"]),available[0])
    ctl("click",*selected["point"]);time.sleep(1.1)
    snapshot("05-clicked-entry")
returned=toggle("false");time.sleep(1.8);snapshot("06-exit-fullscreen")
if not returned:raise RuntimeError("TextEdit fixture did not confirm exit from native full screen")

if resume and seeded:
    try:
        same=bodies("07-no-reactivation")==seeded
        event("continuity",same=same)
        if not same: raise RuntimeError("original text not verified after exit")
        def textedit_body():
            return [x.get("value","") for x in ctl("dump",te) if x.get("role")=="AXTextArea"]
        other=textedit_body()
        assert other==["Nearpane full-screen control"]
        memo="nearpane-domain-com.holdsnow.nearpane.memo"
        if not node("quick-notes-editor").get("frame"):click(memo)
        time.sleep(.8)
        snapshot("07a-notebook-open")
        click("quick-notes-editor")
        time.sleep(.4)
        for k in (15,14,17,32,15,45):
            if textedit_body()!=other:raise RuntimeError("Input entered fixture")
            subprocess.run(["osascript","-e","tell application \"System Events\" to key code "+str(k)],check=True)
            time.sleep(.24)
            event("letter",key=k,side=node("quick-notes-editor").get("value"),main=node(doc).get("value"),fixture=textedit_body())
        time.sleep(.6)
        updated=bodies("08-after-sidebar")
        assert updated.count("return")==1 and updated.replace("return","")==seeded
        assert updated==node("quick-notes-editor").get("value") and other==textedit_body()
        # Click only exposed portions of the Nearpane window while TextEdit is in front.
        if not click("main-nav-library",optional=True):
            for x,y in [(86,48),(122,48),(24,208),(26,360)]:
                h=ctl("rowhit",x,y,"")
                event("exposed",point=[x,y],owner=h.get("pid"),role=h.get("role"))
                if h.get("pid")==pid and h.get("role") in ["AXStaticText","AXGroup","AXWindow","AXToolbar"]:
                    ctl("click",x,y)
                    time.sleep(.8)
                    break
        snapshot("09-foreground")
        click(doc)
        type_text("Again")
        before=bodies("10-edited")
        for key in ("main-nav-modules","main-nav-library","settings-nav-memoArchive"):click(key)
        after=bodies("11-returned")
        event("continuation",same=after==before,sidebar=after==node("quick-notes-editor").get("value"),insertOnly=before.replace("Again","")==updated,fixture=textedit_body())
    except Exception as e:
        event("partial-after",detail=str(e))
        snapshot("partial")
        raise
