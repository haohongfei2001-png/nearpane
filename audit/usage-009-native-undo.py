"""Check undo and redo with OS-generated shortcuts after normal editing in each window."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path(os.environ.get("OUT","evidence/undo"))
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
    if identifier in ("quick-notes-editor","notebook-editor-document") and not matched:
        targetLayer=3 if identifier=="quick-notes-editor" else 0
        # A scrolled text area's AX frame can put its centre above the visible text.
        # Only post a click after the system resolves a visible point to this editor.
        for window in ctl("desktop-windows"):
            if window.get("pid") != pid or window.get("layer") != targetLayer:
                continue
            b = window["bounds"]
            if not b["X"] <= point[0] < b["X"] + b["Width"]:
                continue
            for fraction in (.65, .82, .48):
                candidate = (point[0], b["Y"] + b["Height"] * fraction)
                hit = ctl("rowhit", *candidate, identifier)
                matched = hit.get("pid") == pid and any(
                    a.get("id") == identifier for a in hit.get("ancestors", []))
                event("visible-shelf-hit" if targetLayer==3 else "visible-main-hit", identifier=identifier, point=candidate,
                      pid=hit.get("pid"), matched=matched, role=hit.get("role"))
                if matched:
                    point, h = candidate, hit
                    break
            if matched:
                break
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
    if([action isEqual:@"home"])code=126;else if([action isEqual:@"select-all"])code=0;else if([action isEqual:@"end"])code=125;else if([action isEqual:@"undo"])code=6;else if([action isEqual:@"quit"])code=12;else return 2;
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
    event("editors",stage=stage,windows=ctl("desktop-windows"),editor=node(main_editor).get("frame"),
          focus=json.loads(cmdkey("focus")),**values)
    subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
    event("frame-complete",stage=stage,windows=ctl("desktop-windows"))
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
def focus_editor(editor, capture_clicks=False):
    click(editor)
    for attempt in range(3):
        focus=json.loads(cmdkey("focus"))
        event("focus",expected=editor,actual=focus,attempt=attempt+1)
        if capture_clicks:
            record(f"main-click-only-{attempt+1}")
        if focus.get("AXIdentifier")==editor:
            return
        label=f"focus-miss-{editor}-{time.monotonic_ns()}"
        subprocess.run(["screencapture","-x",str(out/(label+".png"))],check=True)
        if attempt==0:
            click(editor)
        elif attempt==1:
            x,y,w,h=node(editor)["frame"]
            point=(x+min(w/2,50),y+min(h/2,12))
            hit=ctl("rowhit",*point,editor)
            event("text-row-hit",point=point,expected=editor,hit=hit)
            if hit.get("pid")!=pid or not any(a.get("id")==editor for a in hit.get("ancestors",[])):
                break
            ctl("click",*point)
            time.sleep(.25)
    raise RuntimeError("Editor did not receive verified mouse focus")
def type_physical(text,editor):
    focus_editor(editor)
    cmdkey("type-"+text); time.sleep(.6)
click("main-nav-library");click("settings-nav-memoArchive",optional=True)
def concurrent_search():
    def capture(stage):
        started = time.monotonic()
        subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
        ended = time.monotonic()
        nxt = node("notebook-search-next")
        point = ctl("point", *next_point) if next_point else {}
        event("task-sample", stage=stage, capture=[started,ended],
              nextButton=nxt, atButton=point, count=node("notebook-search-count"),
              body=node(main_editor), query=node("notebook-search"),
              task=node("task-board-editor-","prefix"), focus=json.loads(cmdkey("focus")))

    click("main-nav-modules")
    toggle = "module-enabled-com.holdsnow.nearpane.tasks"
    if node(toggle).get("value") == "0":
        click(toggle)
        time.sleep(.6)
    if node(toggle).get("value") != "1":
        raise RuntimeError("Tasks could not be enabled")
    click("main-nav-library")
    click("settings-nav-memoArchive")
    focus_editor(main_editor)
    if node(main_editor).get("value"):
        raise RuntimeError("Test needs a fresh notebook")
    initial = "春天的风 夏天的风 秋天的风"
    type_text(initial)
    click("notebook-show-search")
    click("notebook-search")
    if json.loads(cmdkey("focus")).get("AXRole") != "AXTextField":
        raise RuntimeError("Search field did not receive focus")
    type_text("风")
    time.sleep(.5)
    click("notebook-search-next")
    x,y,w,h = node("notebook-search-next")["frame"]
    next_point = (x+w/2,y+h/2)
    capture("01-second-match")
    if not node("task-board-add"):
        click("nearpane-domain-com.holdsnow.nearpane.tasks")
    click("task-board-add")
    time.sleep(.7)
    task = node("task-board-editor-","prefix")["id"]
    focus_editor(task)
    capture("02-task-focused")
    for label,word in [("03","preparethepresentationtomorrow"),("04","confirmthelocationwiththeteam")]:
        if json.loads(cmdkey("focus")).get("AXIdentifier") != task:
            raise RuntimeError("Lost task focus")
        event("typing-start", task=task, word=word)
        with subprocess.Popen([str(native),str(pid),"type-"+word]) as typing:
            for i in range(3):
                time.sleep(.21)
                if typing.poll() is not None:
                    break
                capture(label+"-typing-"+str(i))
            event("typing-stop", code=typing.wait(timeout=10))
        time.sleep(.65)
        capture(label+"-settled")
        if node(main_editor).get("value")!=initial or word not in node(task).get("value",""):
            raise RuntimeError("Task input or control document mismatch")
    click("notebook-search-next")
    capture("05-third-match")
    click("main-nav-library")
    click("settings-nav-tasksArchive")
    event("task-in-archive", task=node(task))
    subprocess.run(["screencapture","-x",str(out/"06-task-archive.png")],check=True)
    click("settings-nav-memoArchive")
    time.sleep(.65)
    capture("07-returned")

if os.environ.get("NP_TASK_DURING_SEARCH") == "1":
    try:
        concurrent_search()
    except Exception as exc:
        event("blocked", reason=str(exc), tree=ctl("dump",pid))
        snap("blocked")
        raise
    raise SystemExit(0)

def search_revisit():
    global pid
    cut = os.environ.get("NP_CONTEXT_CUT") == "1"
    shelf_open()
    if node("notebook-close-search").get("frame"):
        click("notebook-close-search")
    search = "notebook-search"
    def inspect(label):
        time.sleep(.55)
        event("revisit", stage=label, main=node(main_editor), side=node(shelf),
              count=node("notebook-search-count"), query=node(search),
              focus=json.loads(cmdkey("focus")))
        subprocess.run(["screencapture", "-x", str(out/(label+".png"))], check=True)

    def query(word):
        if node("notebook-show-search").get("frame"):
            click("notebook-show-search")
        if node("notebook-resume-search").get("frame"):
            click("notebook-resume-search")
        click(search)
        focus = json.loads(cmdkey("focus"))
        event("query-focus", actual=focus, word=word)
        if focus.get("AXRole") not in ("AXTextField","AXComboBox"):
            raise RuntimeError("Search field not focused")
        cmdkey("select-all")
        type_text(word)
        if node(search).get("value") != word:
            raise RuntimeError("Search text did not reach the field")

    focus_editor(main_editor)
    body = "甲乙丙丁 红一 红二 红三 蓝一 蓝二 蓝三 绿一 绿二"
    if node(main_editor).get("value"):
        raise RuntimeError("This trial requires a fresh empty notebook")
    type_text(body)
    inspect("01-initial")
    if node(main_editor).get("value") != body or node(shelf).get("value") != body:
        raise RuntimeError("Initial text mismatch")
    def contextual_transfer(label):
        current = node(main_editor)
        if not current.get("selectionBox"):
            raise RuntimeError("No selected range geometry")
        x,y,w,h = current["selectionBox"]
        point = [x+w*.5, y+h*.5]
        hit = ctl("rowhit",*point,main_editor)
        event("selection-hit", stage=label, point=point, hit=hit)
        if hit.get("pid") != pid or not any(a.get("id")==main_editor for a in hit.get("ancestors",[])):
            raise RuntimeError("Right-click point outside main editor")
        subprocess.run(["pbcopy"],input=b"NP-CONTROL",check=True)
        if not ctl("contextclick",*point).get("posted"):
            raise RuntimeError("Context click not posted")
        inspect(label+"-menu")
        titles = ("剪切","剪下","Cut") if cut else ("拷贝","复制","Copy")
        def transfer_item(row):
            return row.get("role") == "AXMenuItem" and any(
                row.get(k) in titles for k in ("title","description","value"))
        candidates = [node(name,"text") for name in titles]
        points = []
        for item in candidates:
            if transfer_item(item) and item.get("frame"):
                left,top,width,height = item["frame"]
                points.append((left+width/2,top+height/2))
        points.extend((point[0]+51, point[1]+delta) for delta in range(10,418,10))
        for where in points:
            target = ctl("point", *where)
            if target.get("pid")==pid and transfer_item(target):
                result=ctl("click",*where)
                event("menu-click",stage=label,point=where,target=target,result=result)
                break
        else:
            ctl("keyboard",pid,"escape")
            raise RuntimeError("No verified transfer menu item")
        time.sleep(.45)
        copied = subprocess.check_output(["pbpaste"],text=True)
        event("clipboard", stage=label, text=copied, selection=current)
        if copied not in ("甲乙","乙丙"):
            raise RuntimeError("Transfer did not return a known selection")
        if cut:
            inspect("18-after-cut")
            if os.environ.get("NP_CUT_RECOVERY")=="1":
                bare = ("序"+body).replace(copied, "", 1)
                if not all(node(surface).get("value")==bare for surface in (main_editor,shelf)):
                    raise RuntimeError("Post-cut text is not the expected disposable remainder")
                for redo,label,expected in [(False,"18a-undo","序"+body),(True,"18b-redo",bare),
                                            (False,"18c-undo-again","序"+body)]:
                    if ctl("front").get("pid")!=pid:
                        raise RuntimeError("Host is not frontmost")
                    shortcut(redo)
                    inspect(label)
                    same=all(node(surface).get("value")==expected for surface in (main_editor,shelf))
                    event("recovery",stage=label,bothMatch=same,clipboard=subprocess.check_output(["pbpaste"],text=True))
                    if not same: break
            return
        receiver = Path(tempfile.mkdtemp())/(label+".txt")
        receiver.write_text("PASTE HERE")
        subprocess.run(["open","-a","TextEdit",str(receiver)],check=True)
        for _ in range(32):
            time.sleep(.25)
            front=ctl("front")
            te=front.get("pid")
            if not any(a.get("pid")==te for a in ctl("apps","com.apple.TextEdit")):
                continue
            field=ctl("find",te,"text","PASTE HERE")
            if field.get("role")=="AXTextArea" and field.get("frame"):
                break
        else:
            raise RuntimeError("TextEdit did not expose receiver")
        command='tell application "System Events" to keystroke "{}" using command down'
        for key in ("a","v"):
            if ctl("front").get("pid")!=te:
                raise RuntimeError("TextEdit lost focus")
            subprocess.run(["osascript","-e",command.format(key)],check=True,timeout=10)
            time.sleep(.4)
        pasted = ctl("find",te,"text",copied)
        event("paste",stage=label,receiver=te,field=pasted)
        subprocess.run(["screencapture","-x",str(out/(label+"-paste.png"))],check=True)
        if pasted.get("role")!="AXTextArea":
            raise RuntimeError("Paste did not reach the real document")
        ctl("activate",pid)
        time.sleep(.55)

    if cut or os.environ.get("NP_CONTEXT_COPY") == "1":
        query("乙丙")
    else:
        query("红")
        inspect("02-red")
        click("notebook-search-next")
        click("notebook-search-next")
        inspect("03-red-third")
        click("notebook-close-search")
        inspect("04-closed")
        query("蓝")
        inspect("05-blue-reopened")
        query("红")
        inspect("06-red-direct")
        click("notebook-search-previous")
        inspect("07-red-wrap")
        query("蓝")
        inspect("08-blue-direct")
        click("notebook-search-previous")
        inspect("09-blue-wrap")
        click("notebook-close-search")
        inspect("10-closed")
        query("绿")
        inspect("11-green-reopened")
        query("紫")
        inspect("12-no-match")
        query("乙丙")
    inspect("13-before-prefix")
    focus_editor(shelf)
    cmdkey("home")
    inspect("14-before-input")
    if node(shelf).get("selectionRange") != [0,0]:
        raise RuntimeError("Side caret not at start")
    type_text("序")
    inspect("15-after-prefix")
    time.sleep(1)
    inspect("16-settled")
    if cut or os.environ.get("NP_CONTEXT_COPY") == "1":
        if cut and os.environ.get("NP_RELOCATE") == "1":
            click("notebook-search-next")
            inspect("17-before-cut-control")
        if cut and node(main_editor).get("value") != "序"+body:
            raise RuntimeError("Cut is only allowed on the exact test fixture")
        contextual_transfer("drift")
        if cut:
            previous = pid
            cmdkey("quit")
            deadline = time.monotonic()+15
            while any(a["pid"]==previous for a in ctl("apps",info["CFBundleIdentifier"])):
                if time.monotonic() >= deadline:
                    raise RuntimeError("Normal quit not observed")
                time.sleep(.25)
            event("normal-exit", old=previous)
            subprocess.run(["open",str(app)],check=True)
            deadline = time.monotonic()+15
            while time.monotonic()<deadline:
                hosts = [a for a in ctl("apps",info["CFBundleIdentifier"])
                         if Path(a["path"]).resolve()==app and a["pid"]!=previous]
                if len(hosts)==1:
                    break
                time.sleep(.25)
            if len(hosts)!=1:
                raise RuntimeError("Unable to identify a fresh process")
            pid = hosts[0]["pid"]
            event("relaunched", old=previous, new=pid)
            time.sleep(1)
            subprocess.run(["open",str(app)],check=True)
            time.sleep(.8)
            click("product-permission-guidance-close",optional=True)
            click("main-nav-library")
            click("settings-nav-memoArchive",optional=True)
            inspect("19-after-relaunch")
            if os.environ.get("NP_POSTQUIT_UNDO")=="1":
                focus_editor(main_editor)
                current=node(main_editor).get("value")
                if current not in (("序"+body).replace("甲乙","",1),("序"+body).replace("乙丙","",1)):
                    raise RuntimeError("Unexpected post-quit content")
                shortcut()
                inspect("20-reopened-undo")
                check=node(main_editor).get("value")
                event("post-quit-undo",restored=check=="序"+body,unchanged=check==current,
                      clipboard=subprocess.check_output(["pbpaste"],text=True))
                if check not in (current,"序"+body):
                    raise RuntimeError("Unexpected undo text")
                cmdkey("home")
                type_text("再试")
                inspect("21-control-input")
                if node(main_editor).get("value")!="再试"+check:
                    raise RuntimeError("Positive control did not insert at beginning")
                shortcut()
                inspect("22-control-undo")
                event("control-undo",restored=node(main_editor).get("value")==check)
                shortcut()
                inspect("23-repeat-undo")
                event("repeat-undo",restored=node(main_editor).get("value")=="序"+body,
                      clipboard=subprocess.check_output(["pbpaste"],text=True))
            return
    click("notebook-search-next")
    inspect("17-navigate-again")
    if cut or os.environ.get("NP_CONTEXT_COPY") == "1":
        contextual_transfer("relocated")
    if node(main_editor).get("value") != "序"+body:
        raise RuntimeError("Unexpected stored text")

if os.environ.get("NP_SEARCH_REVISIT") == "1":
    try:
        search_revisit()
    except Exception as exc:
        event("blocked", reason=str(exc), tree=ctl("dump",pid))
        snap("blocked")
        raise
    raise SystemExit(0)

def verify_edit_cycle(label,editor,token):
    baseline=record(label+"-before")[editor]
    if not isinstance(baseline,str):
        raise RuntimeError("Could not read the initial user-visible editor")
    type_physical(token,editor)
    typed=record(label+"-typed")[editor]
    inserted=isinstance(typed,str) and typed.count(token)>baseline.count(token)
    event("typing-control",stage=label,inserted=inserted)
    if not inserted:
        return
    shortcut()
    undone=record(label+"-undo")[editor]
    shortcut(True)
    redone=record(label+"-redo")[editor]
    event("undo-redo-readback",stage=label,undoEqualsBaseline=(undone==baseline),redoEqualsTyped=(redone==typed))
def cross_surface_cycle():
    # Compare each editor with its own prior projection, even if the shelf is shorter.
    shelf_open()
    if node("notebook-search").get("frame"):
        click("notebook-close-search")
    before = record("cross-0-before")
    import uuid
    token = "cross" + "".join(chr(97 + int(c,16)) for c in uuid.uuid4().hex[:8])
    type_physical(token, shelf)
    first = record("cross-1-side-input")
    observed_at=time.monotonic()
    for delay in (1,2,4):
        time.sleep(max(0,observed_at+delay-time.monotonic()))
        record("cross-1-side-input-plus-"+str(delay))
    if not all(isinstance(first.get(k),str) and token in first[k] and
               token not in (before.get(k) or "") for k in (shelf,main_editor)):
        raise RuntimeError("Shelf edit did not reach both mounted editors")
    second_token = token[::-1]
    focus_editor(main_editor, capture_clicks=True)
    time.sleep(1.0)
    after_focus = record("main-focused-before-key")
    if any(after_focus.get(k) != first.get(k) for k in (shelf, main_editor)):
        raise RuntimeError("Body changed before a main-editor keystroke")
    cmdkey("type-" + second_token)
    time.sleep(.6)
    second = record("cross-2-main-input")
    if not all(second_token in (second.get(k) or "") and second_token not in first[k]
               for k in (shelf,main_editor)):
        raise RuntimeError("Main edit did not reach both mounted editors")
    focus_editor(shelf)
    # Return to the first editor without a fresh edit. Replaying its own new input
    # here would conceal loss of history after the other surface edits the document.
    if json.loads(cmdkey("focus")).get("AXIdentifier") != shelf:
        raise RuntimeError("Did not return to the shelf editor")
    shortcut()
    undo = record("cross-3-undo-from-shelf")
    shortcut(True)
    redo = record("cross-4-redo-from-shelf")
    event("cross-history-readback",token=token,secondToken=second_token,
          undoRestoredFirst={k:undo.get(k)==first[k] for k in first},
          redoRestoredSecond={k:redo.get(k)==second[k] for k in second})
def measure_typing_group(label, editor):
    token = "kiwifruit"
    before = record(label+"-before")[editor]
    if not isinstance(before,str):
        raise RuntimeError("Initial editor unavailable")
    type_physical(token,editor)
    typed = record(label+"-typed")[editor]
    # Identify the insertion point even when earlier trials contain the same word.
    pos = next((i for i in range(len(before)+1)
                if typed==before[:i]+token+before[i:]), None)
    if pos is None:
        event("group-blocked",stage=label,reason="insertion not established")
        return
    steps = []
    for attempt in range(len(token)):
        shortcut()
        actual = node(editor).get("value")
        remaining = next((n for n in range(len(token)+1)
                          if actual==before[:pos]+token[:n]+before[pos:]),None)
        steps.append(remaining)
        event("group-step",stage=label,remaining=remaining,attempt=attempt+1)
        if remaining is None or remaining==0 or (len(steps)>1 and remaining==steps[-2]):
            break
    record(label+"-after-undo")
    event("group-readback",stage=label,steps=steps,baselineRestored=(node(editor).get("value")==before))
if os.environ.get("NP_CROSS_ONLY") == "1":
    for name,run in (("cross",cross_surface_cycle),
                     ("both-main",lambda:measure_typing_group("both-main",main_editor)),
                     ("both-shelf",lambda:measure_typing_group("both-shelf",shelf))):
        try:
            run()
        except (RuntimeError,subprocess.SubprocessError) as err:
            event("partial",stage=name,reason=str(err))
            record(name+"-blocked")
    click("nearpane-domain-com.holdsnow.nearpane.memo")
    if node(shelf).get("frame"):
        event("group-blocked",stage="alone-main",reason="shelf editor still visible")
    else:
        measure_typing_group("alone-main",main_editor)
    raise SystemExit(0)
if os.environ.get("NP_LONG_REVISIT")=="1":
    shelf_open()
    focus_editor(main_editor)
    baseline=node(main_editor).get("value")
    seed="".join("A8-53901-330-%03d "%i for i in range(110))+"findend"
    subprocess.run(["pbcopy"],input=seed.encode(),check=True)
    subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "v" using command down'],timeout=10,check=True)
    time.sleep(.8)
    seeded=node(main_editor).get("value")
    event("long-paste",chars=len(seeded or ""),matches=seeded==seed)
    if seeded!=seed:raise RuntimeError("Initial long text not verified")
    click("notebook-show-search")
    click("notebook-search")
    cmdkey("type-findend")
    time.sleep(.9)
    event("query",value=node("notebook-search").get("value"),count=node("notebook-search-count").get("value"))
verify_edit_cycle("01-main",main_editor,"alpha")
shelf_open()
verify_edit_cycle("02-shelf",shelf,"bravo")
verify_edit_cycle("03-return-main",main_editor,"delta")

# Test the same keystroke delivery against the system's shipping TextEdit, using only a disposable file.
from pathlib import Path
path=Path(tempfile.mkdtemp())/"Nearpane-control.txt"
path.write_text("PRE")
subprocess.run(["open","-a","TextEdit",str(path)],check=True)
limit=time.monotonic()+15
native_pid=None
te=None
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
subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "a" using command down'],timeout=10,check=True)
time.sleep(.3)
event("candidate-command-control",selected=cmdkey("selected"),whole=node(main_editor).get("value"))
event("os-processes",host=pid,textedit=native_pid)
