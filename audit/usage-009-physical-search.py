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


import uuid
editor=main_editor
search="notebook-search"
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
def current(stage):
    values={"body":node(editor).get("value"),"query":node(search).get("value"),"focus":json.loads(cmdkey("focus"))}
    event("evidence",stage=stage,**values);subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    return values
marker="findme"
baseline="freshbaseanchor"
for label in ("caret","partial","all"):
    click("关闭搜索","text",optional=True)
    click(editor);cmdkey("select-all");cmdkey("type-"+baseline);time.sleep(.35)
    if node(editor).get("value")!=baseline:raise RuntimeError("Could not reset fresh synthetic note")
    if label=="all":cmdkey("select-all")
    if label=="partial":
        subprocess.run(["osascript","-e",'tell application "System Events" to repeat 6 times','-e','key code 123 using shift down','-e','end repeat'],check=True);time.sleep(.3)
    selected=cmdkey("selected")
    event("selection",case=label,selected=selected,body=baseline)
    if selected!=({"all":baseline,"partial":"anchor","caret":""}[label]):raise RuntimeError("Incorrect native selection "+label+": "+selected)
    click("notebook-show-search")
    current(label+"-opened")
    cmdkey("type-"+marker);time.sleep(.6)
    current(label+"-typed")
    click(search)
    cmdkey("type-control");time.sleep(.5)
    current(label+"-explicit-field")

# Reopen the note after the bulk-selection trial and compare actual persisted contents.
click("关闭搜索","text",optional=True)
click("main-nav-modules");click("main-nav-library");click("settings-nav-memoArchive",optional=True)
current("full-selection-before-relaunch")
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
current("full-selection-after-relaunch")
