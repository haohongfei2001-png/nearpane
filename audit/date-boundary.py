"""Check where a search term goes after opening Find with a caret, partial selection or full selection."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

import tempfile

out = Path(os.environ.get("OUT", "evidence/physical-search"))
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
native = Path(tempfile.mkdtemp())/"key"
source = native.with_suffix(".m")
source.write_text(r'''
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
int main(int argc, const char **v) { @autoreleasepool {
    if(argc!=3)return 2;
    int pid=atoi(v[1]); NSString *action=@(v[2]);
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid)return 3;
    if([action hasPrefix:@"type-"]){
        NSDictionary *codes=@{@"a":@0,@"s":@1,@"d":@2,@"f":@3,@"h":@4,@"g":@5,@"z":@6,@"x":@7,@"c":@8,@"v":@9,@"b":@11,@"q":@12,@"w":@13,@"e":@14,@"r":@15,@"y":@16,@"t":@17,@"o":@31,@"u":@32,@"i":@34,@"p":@35,@"l":@37,@"j":@38,@"k":@40,@"n":@45,@"m":@46};
        NSString *str=[action substringFromIndex:5];
        for(NSUInteger j=0;j<str.length;j++){
            NSNumber *code=codes[[str substringWithRange:NSMakeRange(j,1)]];if(!code)return 7;
            for(int i=0;i<2;i++){
                CGEventRef e=CGEventCreateKeyboardEvent(NULL,code.unsignedShortValue,i==0);
                CGEventSetFlags(e,0);CGEventPost(kCGHIDEventTap,e);CFRelease(e);
                [NSThread sleepForTimeInterval:.045];
            }
        }
        return 0;
    }
    if([action isEqual:@"focus"]){
        AXUIElementRef a=AXUIElementCreateApplication(pid);CFTypeRef f=NULL;
        NSMutableDictionary *result=[NSMutableDictionary dictionary];
        if(!AXUIElementCopyAttributeValue(a,kAXFocusedUIElementAttribute,&f) && f){
            for(NSString *key in @[@"AXIdentifier",@"AXRole",@"AXTitle"]){
                CFTypeRef value=NULL;
                if(!AXUIElementCopyAttributeValue((AXUIElementRef)f,(__bridge CFStringRef)key,&value) && value){
                    if(CFGetTypeID(value)==CFStringGetTypeID())result[key]=(__bridge NSString*)value;
                    CFRelease(value);
                }
            }
            CFRelease(f);
        }
        CFRelease(a);NSData *data=[NSJSONSerialization dataWithJSONObject:result options:0 error:nil];fwrite(data.bytes,1,data.length,stdout);return 0;
    }
    if([action isEqual:@"selected"]){
        AXUIElementRef app=AXUIElementCreateApplication(pid); CFTypeRef focus=NULL,text=NULL;
        AXError rc=AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute,&focus);
        if(!rc && focus)rc=AXUIElementCopyAttributeValue((AXUIElementRef)focus,kAXSelectedTextAttribute,&text);
        if(!rc && text && CFGetTypeID(text)==CFStringGetTypeID()) fputs([(__bridge NSString*)text UTF8String],stdout);
        if(text)CFRelease(text);if(focus)CFRelease(focus);CFRelease(app);return rc==0?0:4;
    }
    CGEventFlags before=CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    if(before & (kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift))return 8;
    if([action isEqual:@"backspace"]){
        for(int i=0;i<2;i++){
            CGEventRef e=CGEventCreateKeyboardEvent(NULL,51,i==0);
            CGEventSetFlags(e,0);CGEventPost(kCGHIDEventTap,e);CFRelease(e);
            [NSThread sleepForTimeInterval:.06];
        }
        return 0;
    }
    CGKeyCode code;
    if([action isEqual:@"select-all"])code=0;else if([action isEqual:@"end"])code=125;else if([action isEqual:@"undo"])code=6;else if([action isEqual:@"quit"])code=12;else return 2;
    for(int i=0;i<2;i++){
        CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);
        CGEventSetFlags(e,kCGEventFlagMaskCommand);CGEventPost(kCGHIDEventTap,e);CFRelease(e);
        [NSThread sleepForTimeInterval:.06];
    }
    CGEventFlags after=CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    if(after & kCGEventFlagMaskCommand){
        CGEventRef up=CGEventCreateKeyboardEvent(NULL,55,false);
        if(!up)return 9;
        CGEventSetFlags(up,after & ~kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap,up);CFRelease(up);
        [NSThread sleepForTimeInterval:.08];
    }
    CGEventFlags final=CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    printf("{\"before\":%llu,\"afterChord\":%llu,\"afterRelease\":%llu}",(unsigned long long)before,(unsigned long long)after,(unsigned long long)final);
    return (final & kCGEventFlagMaskCommand)?10:0;
}}
''')
subprocess.run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",str(source),"-o",str(native)],check=True)
def cmdkey(key):
    result=subprocess.run([str(native),str(pid),key],text=True,timeout=5,capture_output=True)
    if key in ("quit","end","select-all","undo"):
        event("shortcut-modifiers",key=key,exit=result.returncode,flags=result.stdout.strip())
    result.check_returncode()
    return result.stdout



import uuid, datetime, hashlib
editor="notebook-editor-document"
def enter():
    ctl("activate",pid)
    click("product-permission-guidance-close",optional=True)
    click("main-nav-library")
    click("settings-nav-memoArchive",optional=True)
    click(editor)
    time.sleep(.4)
    assert json.loads(cmdkey("focus"))["AXIdentifier"]==editor
def pids():
    return [x["pid"] for x in ctl("apps",info["CFBundleIdentifier"]) if Path(x["path"]).resolve()==app]
def restart(prepare=None):
    global pid
    ctl("activate",pid)
    time.sleep(.5)
    prev=pid
    cmdkey("quit")
    for i in range(65):
        if not pids():break
        time.sleep(.2)
    assert not pids()
    event("exit",pid=prev)
    if prepare:prepare()
    subprocess.run(["open",str(app)],check=True)
    time.sleep(2.5)
    subprocess.run(["open",str(app)],check=True)
    time.sleep(.9)
    pid,=pids()
    assert pid!=prev
    event("reopened",pid=pid)
    enter()
def notebook():
    root=Path.home()/"Library/Application Support"
    files=[p for name in ["Nearpane Alpha Profiles","Nearpane"] for p in (root/name).rglob("sidebar-notebook.json") if p.is_file() and not p.is_symlink()]
    event("profile-lookup",count=len(files))
    assert len(files)==1
    return files[0]
def disk(stage):
    p=notebook()
    doc=json.loads(p.read_text())
    event("disk",stage=stage,days=doc.get("days"),journalSize=sum(x.stat().st_size for x in p.parent.glob('sidebar-notebook.journal*.jsonl')))
def make_fixture():
    p=notebook()
    d=json.loads(p.read_text())
    assert d["schemaVersion"]==6 and not d["taskRecords"] and not d["undatedBlocks"] and not d["words"]
    assert sum(x.stat().st_size for x in p.parent.glob('sidebar-notebook.journal*.jsonl'))==0
    assert "".join(r["body"] for day in d["days"] for r in day["blocks"])==seed
    days=[]
    for i,body in enumerate(["甲乙","丙丁"]):
        date=datetime.datetime(2026,12,7+i,12,tzinfo=datetime.timezone.utc)
        stamp=date.timestamp()-978307200
        key=date.date().isoformat()
        block=dict(id=str(uuid.uuid4()).upper(),body=body,kind="note",createdAt=stamp,updatedAt=stamp,isCompleted=False,dateOrigin="captured",localDayKey=key,timeZoneIdentifier="UTC",joinsPrevious=bool(i))
        days.append(dict(dateKey=key,timeZoneIdentifier="UTC",firstEntryAt=stamp,blocks=[block]))
    d.update(days=days)
    d.pop("writingSession",None)
    p.write_text(json.dumps(d,ensure_ascii=False))
    disk("fixture")
def export(stage):
    target=Path(tempfile.mkdtemp(prefix="export-"))
    saved=target/"Nearpane 记事本.txt"
    def panel_button(labels, alert_id=None):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            for label in labels:
                button = node(alert_id) if alert_id else node(label, "text")
                if button.get("role") != "AXButton" or not button.get("frame"):
                    continue
                x, y, w, h = button["frame"]
                point = [x + w / 2, y + h / 2]
                hit = ctl("rowhit", *point, label)
                chain = hit.get("ancestors", [])
                if alert_id:
                    if not any(row.get("id") == alert_id and row.get("role") == "AXButton" for row in chain):
                        continue
                    if not node("“Nearpane 记事本.txt”已存在。你要替换它吗？", "text") and not any(
                            row.get("subrole") == "AXSystemDialog" for row in chain):
                        # English hosts emit a different title. Accept only the named fixture and replacement question.
                        window_text = str(ctl("dump", pid))
                        if saved.name not in window_text or "replace" not in window_text.lower():
                            continue
                elif not any(row.get("role") == "AXSheet" for row in chain):
                    continue
                if hit.get("pid") != pid or not any(row.get("role") == "AXButton" and
                        label in (row.get("title"), row.get("description")) for row in chain):
                    continue
                event("sheet-button-hit", label=label, alertID=alert_id, point=point, chain=chain, pid=pid)
                if not ctl("click", *point).get("posted"):
                    raise RuntimeError("Sheet mouse delivery failed")
                return
            time.sleep(.2)
        raise RuntimeError("No verified sheet button: " + str(labels))


    click("notebook-export")
    time.sleep(.65)
    snap(stage+"-export")
    subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "g" using {command down, shift down}'],check=True)
    time.sleep(.65)
    type_text(str(target))
    subprocess.run(["osascript","-e",'tell application "System Events" to key code 36'],check=True)
    time.sleep(.6)
    panel_button(("导出",))
    for _ in range(40):
        if saved.is_file():break
        time.sleep(.2)
    data=saved.read_bytes()
    (out/(stage+".txt")).write_bytes(data)
    event("export",stage=stage,text=data.decode("utf8"),sha=hashlib.sha256(data).hexdigest())
    time.sleep(.6)
    return data
def remove_and_undo(stage,step):
    click(editor)
    assert json.loads(cmdkey("focus"))["AXIdentifier"]==editor
    for source in ['key code 126 using command down']+['key code 124']*step+['key code 124 using shift down']:
        subprocess.run(["osascript","-e",'tell application "System Events" to '+source],check=True)
        time.sleep(.16)
    value=cmdkey("selected")
    event("selection",value=value,stage=stage)
    snap(stage+"-selected")
    assert value=="甲乙"[step]
    cmdkey("backspace")
    time.sleep(.7)
    snap(stage+"-removed")
    assert node(editor)["value"]==("乙丙丁","甲丙丁")[step]
    cmdkey("undo")
    time.sleep(.8)
    snap(stage+"-undo")
    assert node(editor)["value"]=="甲乙丙丁"
    return export(stage)
enter()
seed="DateSeed"+uuid.uuid4().hex[:7]
assert not node(editor).get("value")
type_text(seed)
assert node(editor)["value"]==seed
restart()
assert node(editor)["value"]==seed
restart(make_fixture)
snap("00-fixture")
assert node(editor)["value"]=="甲乙丙丁"
baseline=export("01-before")
first=remove_and_undo("02-control",0)
edge=remove_and_undo("03-edge",1)
restart()
snap("04-reopened")
disk("04-reopened")
after=export("04-reopened")
event("comparison",baselineMatchesControl=baseline==first,baselineMatchesEdge=baseline==edge,reopenedMatchesEdge=after==edge)
