"""Check undo and redo with OS-generated shortcuts after normal editing in each window."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/undo")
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

def shortcut(restore=False):
    from subprocess import CalledProcessError
    before=json.loads(cmdkey("focus"))
    if before.get("AXIdentifier") not in (main_editor,shelf):raise RuntimeError("A different control owns input")
    modifiers="{command down, shift down}" if restore else "command down"
    command='tell application "System Events" to keystroke "z" using '+modifiers
    result=subprocess.run(["osascript","-e",command],capture_output=True,text=True,timeout=12)
    event("shortcut",restore=restore,code=result.returncode,error=result.stderr,focus=before)
    if result.returncode:raise RuntimeError("System keyboard unavailable")
    time.sleep(.7)
def type_physical(text,editor):
    click(editor); event("focus",expected=editor,actual=json.loads(cmdkey("focus")))
    cmdkey("type-"+text); time.sleep(.6)
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
if node(main_editor).get("value") not in ("",None):raise RuntimeError("Need fresh disposable notebook")
type_physical("alpha",main_editor);record("01-main-typed")
shortcut();record("02-main-undo");shortcut(True);record("03-main-redo")
shelf_open()
type_physical("bravo",shelf);record("04-shelf-typed")
shortcut();record("05-shelf-undo");shortcut(True);record("06-shelf-redo")
type_physical("delta",main_editor);record("07-cross-typed")
shortcut();record("08-cross-undo");shortcut(True);record("09-cross-redo")

# Test the same keystroke delivery against the system's shipping TextEdit, using only a disposable file.
from pathlib import Path
path=Path(tempfile.mkdtemp())/"Nearpane-control.txt"
path.write_text("PRE")
subprocess.run(["open","-a","TextEdit",str(path)],check=True)
limit=time.monotonic()+15
native_pid=None
while time.monotonic()<limit:
    candidates=ctl("apps","com.apple.TextEdit")
    if candidates:
        te=candidates[0]["pid"]
        field=ctl("find",te,"text","PRE")
        areas=[field] if field.get("role")=="AXTextArea" and field.get("frame") else []
        if areas:
            rect=areas[0]["frame"];x,y,w,h=rect
            if ctl("point",x+w/2,y+h/2).get("pid")==te:
                ctl("click",x+w/2,y+h/2);native_pid=te;break
    time.sleep(.4)
if not native_pid:
    if te:event("textedit-block",tree=ctl("dump",te))
    raise RuntimeError("TextEdit positive-control document did not become visible")
def te_text():
    tree=ctl("dump",native_pid)
    return [r.get("value","") for r in tree if r.get("role")=="AXTextArea"]
def control_shot(stage):
    event("textedit",stage=stage,values=te_text())
    subprocess.run(["screencapture","-x",str(out/("control-"+stage+".png"))],check=True)
control_shot("before")
subprocess.run([str(native),str(native_pid),"type-control"],check=True)
time.sleep(.6)
control_shot("typed")
for label,mods in (("undo","command down"),("redo","{command down, shift down}")):
    subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "z" using '+mods],timeout=12,check=True)
    time.sleep(.65);control_shot(label)
# Revisit Nearpane, compare generic Command+A with undo dispatch in the same active text area.
subprocess.run(["open",str(app)],check=True);time.sleep(.7)
click(main_editor)
cmdkey("select-all")
event("candidate-command-control",selected=cmdkey("selected"),whole=node(main_editor).get("value"))
event("os-processes",host=pid,textedit=native_pid)
