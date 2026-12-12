"""Check undo and redo with OS-generated shortcuts after normal editing in each window."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path("evidence/task-list")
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
    if([action isEqual:@"select-all"])code=0;else if([action isEqual:@"end"])code=125;else if([action isEqual:@"undo"])code=6;else if([action isEqual:@"quit"])code=12;else if([action isEqual:@"backspace"])code=51;else return 2;
    for(int i=0;i<2;i++){
        CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);
        CGEventSetFlags(e,[action isEqual:@"backspace"]?0:kCGEventFlagMaskCommand);CGEventPost(kCGHIDEventTap,e);CFRelease(e);
        [NSThread sleepForTimeInterval:.06];
    }
    return 0;
}}
''')
subprocess.run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",str(source),"-o",str(native)],check=True)
def cmdkey(key):
    return subprocess.check_output([str(native),str(pid),key],text=True,timeout=5)


def ids():
    return {o.get("identifier") for o in ctl("dump",pid) if o.get("identifier","").startswith("task-board-editor-")}
def keys(text):cmdkey("type-"+text);time.sleep(.16)
def photo(label):subprocess.run(["screencapture","-x",str(out/(label+".png"))],check=True)
click("main-nav-modules")
module="module-enabled-com.holdsnow.nearpane.tasks"
if node(module).get("value") in ("0","false"):click(module)
click("main-nav-library");click("settings-nav-tasksArchive",optional=True)
if os.environ.get("NP_CLEAR_TASK_FILTER") == "1":
    click("tasks-search")
    cmdkey("select-all")
    cmdkey("backspace")
    time.sleep(.3)
    assert node("tasks-search").get("value") == "", "Query remained active"
    event("unfiltered", query=node("tasks-search").get("value"), visible=sorted(ids()))
words=["taskmark"+c for c in "abcdefghijklmn"]
claimed=set()
for index,word in enumerate(words):
    before=ids()
    click("tasks-add");time.sleep(.18)
    focus=json.loads(cmdkey("focus"))
    actual=focus.get("AXIdentifier","")
    visible=ids()
    event("added",index=index,word=word,focused=actual,newVisible=sorted(visible-before),nowVisible=len(visible))
    if actual.startswith("task-board-editor-") and actual not in claimed:chosen=actual
    elif len(visible-before)==1:chosen=next(iter(visible-before));click(chosen)
    else:
        if index<4 or index%5==0:photo("ambiguous-"+str(index))
        continue
    claimed.add(chosen);keys(word)
    event("typed-task",index=index,expected=word,readback=node(chosen).get("value"),editor=chosen)
    if index in (0,11,23):photo("list-"+str(index))
for trial,(token,delay) in enumerate((("withoutclick",.18),("afterpause",1.6),("aftertwosec",2.5))):
    previous={r.get("identifier"):r.get("value") for r in ctl("dump",pid) if r.get("identifier","").startswith("task-board-editor-")}
    click("tasks-add");time.sleep(delay)
    fresh=ids()-set(previous)
    focus=json.loads(cmdkey("focus")).get("AXIdentifier","")
    before=node(focus).get("value") if focus else None
    new_before={k:node(k).get("value") for k in fresh}
    # Normal next keystrokes go directly to the current responder. No second click or focus repair.
    keys(token)
    content={r.get("identifier"):r.get("value") for r in ctl("dump",pid) if r.get("identifier","").startswith("task-board-editor-")}
    event("direct-input",token=token,delay=delay,focused=focus,previouslyExisting=focus in previous,focusedBefore=before,focusedAfter=content.get(focus),newBefore=new_before,newAfter={k:content.get(k) for k in fresh})
    photo("direct-"+str(trial))
# Reopen before querying: unique single-result searches verify actual records independently of the long viewport.
cmdkey("quit");stop=time.monotonic()+12
while time.monotonic()<stop and any(a["pid"]==pid for a in ctl("apps",info["CFBundleIdentifier"])):time.sleep(.25)
if any(a["pid"]==pid for a in ctl("apps",info["CFBundleIdentifier"])):raise RuntimeError("Ordinary exit not observed")
subprocess.run(["open",str(app)],check=True);time.sleep(1.4);subprocess.run(["open",str(app)],check=True);time.sleep(.6)
old=pid;arr=[a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app and a["pid"]!=old]
if len(arr)!=1:raise RuntimeError("Candidate did not relaunch")
pid=arr[0]["pid"];event("relaunch",old=old,new=pid)
click("product-permission-guidance-close",optional=True);click("main-nav-library");click("settings-nav-tasksArchive",optional=True)
for i,word in enumerate(words+["withoutclick","afterpause","aftertwosec"]):
    click("tasks-search");cmdkey("select-all");keys(word);time.sleep(.28)
    rows={r.get("identifier"):r.get("value") for r in ctl("dump",pid) if r.get("identifier","").startswith("task-board-editor-")}
    event("lookup",index=i,word=word,query=node("tasks-search").get("value"),matches=rows)
    if i in (0,11,23):photo("search-"+str(i))
