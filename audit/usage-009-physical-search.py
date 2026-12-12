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
if os.environ.get("NP_RECOVERY_SINGLE_CLICK") == "1":
    prefix = "nearpane-domain-com.holdsnow.nearpane."
    file_id, memo_id, music_id = [prefix + name for name in ("files","memo","lyrictile")]
    def observe(stage):
        ids = {row.get("identifier") for row in ctl("dump",pid)}
        state = {name: key in ids for name,key in {
            "memo":"quick-notes-editor","files":"file-board-content",
            "recovery":"module-recovery-replace-app-com.holdsnow.nearpane.lyrictile"}.items()}
        event("panel-state", stage=stage, **state)
        subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
        return state
    for index, with_popover in enumerate((False, True, True, False)):
        stage = str(index+1)
        if not node("file-board-content").get("frame"):
            click(file_id)
        if not observe(stage+"-file-start")["files"]:raise RuntimeError("Could not establish file work surface")
        if with_popover:
            click(music_id)
            if not observe(stage+"-music")["recovery"]:raise RuntimeError("Music replacement popover unavailable")
        click(memo_id)
        first=observe(stage+"-first-click")
        time.sleep(1)
        settled=observe(stage+"-settled")
        if not settled["memo"]:
            click(memo_id)
            time.sleep(.6)
        final=observe(stage+"-before-edit")
        if not final["memo"]:raise RuntimeError("Notebook was unavailable after retry")
        click("quick-notes-editor")
        marker=" PanelCheck-"+stage
        type_text(marker)
        event("panel-trial", stage=stage, popover=with_popover, first=first, settled=settled,
              recovered=final, typed=marker in (node("quick-notes-editor").get("value") or ""))
    if os.environ.get("NP_RECOVERY_EDITOR_CLICK") == "1":
        before_text = node("quick-notes-editor").get("value")
        click(music_id)
        state = observe("5-recovery-over-notebook")
        if state["memo"] and state["recovery"] and click("quick-notes-editor", optional=True):
            observe("5-editor-first-click")
            suffix = " ResumePanel60"
            type_text(suffix)
            actual = node("quick-notes-editor").get("value") or ""
            end = observe("5-after-typing")
            event("resumed-edit", once=actual.count(suffix)==1, previousPreserved=actual.replace(suffix,"",1)==before_text, recoveryVisible=end["recovery"])
        else:
            event("resumed-edit-unavailable", state=state)
    raise SystemExit(0)

if os.environ.get("NP_NOTE_INTERRUPTED_REOPEN") == "1":
    import hashlib
    import signal
    import uuid

    def read_editor():
        click("main-nav-library")
        click("settings-nav-memoArchive", optional=True)
        click("notebook-editor-document")
        return node("notebook-editor-document").get("value")

    def candidate_hosts():
        return [a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app]

    for mode in ("ordinary-quit", "interrupted"):
        before = read_editor()
        if before is None:
            raise RuntimeError("The starting document is unavailable")
        token = " Note-" + uuid.uuid4().hex[:10]
        type_text(token)
        state = snap(mode+"-typed")
        displayed = state["notebook-editor-document"]
        if token not in displayed or displayed.replace(token,"",1) != before:
            raise RuntimeError("Text did not arrive as a single edit in the intended document")
        if mode == "interrupted":
            # Terminate only this disposable fixture host after a visible edit.
            time.sleep(3)
            if [a["pid"] for a in candidate_hosts()] != [pid]:
                raise RuntimeError("Candidate changed before interruption")
            os.kill(pid,signal.SIGKILL)
        else:
            subprocess.run(["osascript","-e",'tell application id "'+info["CFBundleIdentifier"]+'" to quit'],check=True,timeout=10)
        old=pid
        for attempt in range(40):
            if not any(a["pid"]==old for a in candidate_hosts()):break
            time.sleep(.2)
        else:raise RuntimeError("Old host is still present")
        subprocess.run(["open",str(app)],check=True)
        for attempt in range(50):
            hosts=candidate_hosts()
            if len(hosts)==1 and hosts[0]["pid"]!=old:break
            time.sleep(.2)
        else:raise RuntimeError("New candidate process did not appear")
        pid=hosts[0]["pid"]
        time.sleep(1)
        ctl("activate",pid)
        subprocess.run(["open",str(app)],check=True)
        time.sleep(.7)
        actual=read_editor()
        snap(mode+"-reopened")
        event("recovery",mode=mode,oldPID=old,newPID=pid,previousLength=len(displayed),
              reopenedLength=len(actual or ""),wholeTextMatches=actual==displayed,
              expectedDigest=hashlib.sha256(displayed.encode()).hexdigest(),
              actualDigest=hashlib.sha256((actual or "").encode()).hexdigest())
        if actual != displayed:raise RuntimeError("Document differs after reopening")
    raise SystemExit(0)

if os.environ.get("NP_MODULE_RECOVERY_LINK") == "1":
    from urllib.parse import urlsplit
    def capture(label):
        subprocess.run(["screencapture", "-x", str(out / (label + ".png"))], check=True)

    click("nearpane-domain-com.holdsnow.nearpane.lyrictile")
    capture("01-music-entry")
    panel = os.environ.get("NP_PANEL_RECOVERY_LINK") == "1"
    if panel:
        labels = ["module-recovery-" + kind + "-com.holdsnow.nearpane.lyrictile" for kind in ("replace-app", "reinstall", "open-settings", "restart")]
        event("visible-panel-routes", actions={key:node(key) for key in labels})
        visible = [route_id for route_id in labels if node(route_id).get("frame")]
        if not visible and node("nearpane-domain-workspace-com.holdsnow.nearpane.lyrictile").get("frame"):
            event("available-directly", workspace=True)
            raise SystemExit(0)
        if len(visible) != 1:
            raise RuntimeError("The recovery popover did not expose exactly one action")
        key = visible[0]
        if key != labels[0]:
            click(key)
            time.sleep(.8)
            capture("02-after-panel-action")
            event("panel-action-result", action=key, workspace=node("nearpane-domain-workspace-com.holdsnow.nearpane.lyrictile"),
                  retry=node("module-download-retry-com.holdsnow.nearpane.lyrictile"), remaining=[rid for rid in labels if node(rid).get("frame")])
            click("main-nav-settings")
            click("main-nav-modules")
            capture("03-return-to-modules")
            raise SystemExit(0)
    else:
        click("main-nav-modules")
        key = "module-recover-app-com.holdsnow.nearpane.lyrictile"
    retry = "module-download-retry-com.holdsnow.nearpane.lyrictile"
    event("offered-actions", recovery=node(key), retry=node(retry))
    capture("02-recovery-action")
    if not node(key).get("frame"):
        raise RuntimeError("No visible complete-application recovery link")
    click(key)
    for _ in range(40):
        front = ctl("front")
        if front.get("bundle") in ("com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox"):
            break
        time.sleep(.25)
    else:
        capture("blocked-browser")
        raise RuntimeError("No foreground browser after clicking recovery")
    capture("03-browser")
    browser = front["pid"]
    # Capture the observed browser address without a System Events/Apple Events permission round trip.
    subprocess.run(["pbcopy"],input=b"",check=True)
    url=""
    for attempt in range(5):
        if ctl("front").get("pid") != browser:
            raise RuntimeError("Browser lost focus before address readback")
        for keycode in ("location","copy"):
            outcome=ctl("keyboard",browser,keycode)
            event("browser-key", attempt=attempt, action=keycode, posted=outcome)
            if not outcome.get("posted"):raise RuntimeError("Browser key delivery blocked")
            time.sleep(.4)
        url=subprocess.check_output(["pbpaste"],text=True,timeout=3).strip()
        if url.startswith(("https://","http://")):break
        time.sleep(.7)
    loc = urlsplit(url)
    event("browser-destination", bundle=front["bundle"], host=loc.hostname, path=loc.path, fragment=loc.fragment)
    capture("04-address")
    ctl("activate", pid)
    click("main-nav-settings")
    click("main-nav-modules")
    event("return", recovery=node(key), retry=node(retry))
    capture("05-return")
    if loc.hostname not in ("nearpane.com", "www.nearpane.com") or loc.fragment != "download":
        raise RuntimeError("Displayed destination differs from the download page")
    raise SystemExit(0)

if os.environ.get("NP_CAMERA_CANCEL_RETURN") == "1":
    module = "com.holdsnow.nearpane.riftlet"
    toggle = "module-enabled-" + module
    camera = "nearpane-domain-" + module
    cancel = "tray-capture-cancel"
    modes = ["tray-capture-mode-" + k for k in ("window", "region", "fullScreen")]
    memo = "nearpane-domain-com.holdsnow.nearpane.memo"

    def observe_camera(stage):
        tree = ctl("dump", pid)
        shown = [row for row in tree if row.get("identifier") in
                 [camera, cancel, toggle, memo, *modes] or
                 any(s in str(row.get("identifier", "")) for s in ("riftlet","lyrictile","permission","capture")) or
                 any(word in str(row.get("value","")) for word in ("签名","安装包","暂不可用"))]
        event("camera-state", stage=stage, controls=shown, front=ctl("front"))
        subprocess.run(["screencapture", "-x", str(out/(stage+".png"))], check=True)

    try:
        click("main-nav-modules")
        if not node(toggle).get("frame"):
            first = "module-download-" + module
            retry = "module-download-retry-" + module
            for attempt in range(2):
                target = first if attempt == 0 and node(first).get("frame") else retry
                if not click(target, optional=True):
                    break
                until = time.monotonic() + 8
                while not node(toggle).get("frame") and time.monotonic() < until:
                    time.sleep(.25)
                observe_camera("01-install-attempt-" + str(attempt + 1))
                if node(toggle).get("frame"):
                    break
        observe_camera("01-module")
        if not node(toggle).get("frame"):
            music = "com.holdsnow.nearpane.lyrictile"
            if click("module-download-retry-" + music, optional=True):
                time.sleep(1)
                observe_camera("01-music-retry")
            raise RuntimeError("Screenshot module did not install; modes and cancel unavailable")
        if str(node(toggle).get("value")).lower() in ("0","false"):
            click(toggle)
        if not node(camera).get("frame"):
            click("nearpane-domain-more", optional=True)
        click(camera)
        observe_camera("02-default-start")
        if not node(cancel).get("frame"):
            guidance = "product-permission-guidance-close"
            if not node(guidance).get("frame"):
                raise RuntimeError("Default capture did not expose a cancel control")
            observe_camera("02a-permission-guide")
            click(guidance)
            if node(guidance).get("frame"):
                raise RuntimeError("Permission guide still visible after deferring")
            click(memo)
            observe_camera("02b-after-defer-notebook")
            click(camera)
            observe_camera("02c-camera-retry")
            if not node(cancel).get("frame"):
                guide_returned = bool(node(guidance).get("frame"))
                event("camera-permission-retry", guidanceReturned=guide_returned,
                      modesTested=False, cancelTested=False)
                if guide_returned:
                    click(guidance)
                raise RuntimeError("Capture mode controls unavailable after permission deferral and retry")
        click(modes[1])
        observe_camera("03-region")
        click(cancel)
        observe_camera("04-cancelled")
        if node(cancel).get("frame"):
            raise RuntimeError("Cancel remained after the click")
        click(camera)
        observe_camera("05-reentered")
        if not node(cancel).get("frame"):
            raise RuntimeError("Repeat camera click did not expose active capture")
        click(memo)
        observe_camera("06-notebook")
        if node(cancel).get("frame"):
            raise RuntimeError("Capture persisted after switching modules")
        event("camera-return-finished", editor=node("quick-notes-editor"))
    except RuntimeError as exc:
        event("camera-partial", reason=str(exc))
        observe_camera("partial")
        raise
    raise SystemExit(0)

if os.environ.get("NP_RETAINED_HISTORY") == "1":
    import uuid
    suffix = "com.holdsnow.nearpane.memo"
    toggle = "module-enabled-" + suffix
    history = "module-history-" + suffix
    marker = "HistoryCheck" + uuid.uuid4().hex[:8]
    def photo(stage):
        p = out / (stage + ".png")
        subprocess.run(["screencapture", "-x", str(p)], check=True)
        return p
    def state(stage):
        body = node("history-readonly-body")
        row = node(toggle)
        event("history-state", stage=stage, visible=bool(body.get("frame")),
              containsMarker=marker in str(body.get("value", "")),
              toggle=row, entrance=node(history), close=node("module-history-close"),
              windows=ctl("desktop-windows"))
        return body
    try:
        click("main-nav-library")
        click("settings-nav-memoArchive")
        click("notebook-editor-document")
        type_text(marker)
        if marker not in str(node("notebook-editor-document").get("value", "")):
            raise RuntimeError("Typed fixture not found in notebook")
        click("main-nav-modules")
        state("enabled-before")
        click(toggle)
        time.sleep(.6)
        state("disabled")
        photo("01-disabled-before-history")
        click(history)
        time.sleep(.6)
        opened = state("opened")
        shot = photo("02-visible-read-only-history")
        if marker not in str(opened.get("value", "")):
            raise RuntimeError("Fixture text unavailable in the read-only sheet")
        closed = click("module-history-close", optional=True)
        if not closed:
            closed = click("完成", mode="text", optional=True)
        if not closed:
            # Locate the rendered button on the actual desktop when AX omits its name.
            swift = out / "locate-done.swift"
            swift.write_text("""
    import AppKit
    import Vision
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    try VNImageRequestHandler(url: url).perform([request])
    let screen = CGDisplayBounds(CGMainDisplayID())
    let matches = (request.results ?? []).compactMap { obs -> [String:Double]? in
        guard let rec = obs.topCandidates(1).first, rec.confidence >= 0.65,
              ["完成","Done"].contains(rec.string.trimmingCharacters(in: .whitespacesAndNewlines)) else {return nil}
        return ["x": screen.minX + screen.width * obs.boundingBox.midX,
                "y": screen.minY + screen.height * (1 - obs.boundingBox.midY),
                "confidence": Double(rec.confidence)]
    }
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: matches))
    """)
            matches = json.loads(subprocess.check_output(["xcrun","swift",str(swift),str(shot)],timeout=70))
            event("done-on-screen",matches=matches)
            if len(matches)==1:
                point=[matches[0]["x"],matches[0]["y"]]
                hit=ctl("rowhit",*point,"module-history-close")
                event("visual-done-hit",point=point,hit=hit)
                if hit.get("pid")==pid and node("history-readonly-body").get("frame"):
                    ctl("click",*point)
                    closed=True
        time.sleep(.7)
        still_visible=bool(state("after-done").get("frame"))
        photo("03-after-done")
        event("done-result",mousePosted=closed,sheetGone=not still_visible)
        if not closed or still_visible:
            raise RuntimeError("History close not confirmed by the visible sheet")
        click(history)
        state("reopened-with-module-disabled")
        if marker not in str(node("history-readonly-body").get("value", "")):
            raise RuntimeError("Reopened history lost the fixture")
        # Restore the disposable session via the visible close or the same fallback point.
        if not click("module-history-close",optional=True) and not click("完成",mode="text",optional=True):
            if "point" not in locals() or ctl("rowhit",*point,"module-history-close").get("pid")!=pid:
                raise RuntimeError("No verified close position on the reopened sheet")
            ctl("click",*point)
        time.sleep(.5)
        if node("history-readonly-body").get("frame"):
            raise RuntimeError("Second dismissal was not verified")
        click(toggle)
        click("main-nav-library")
        click("settings-nav-memoArchive")
        value=node("notebook-editor-document").get("value","")
        event("restored-notebook", containsMarker=marker in str(value),length=len(str(value)))
        photo("04-restored-editable-notebook")
        raise SystemExit(0 if marker in str(value) else 3)
    finally:
        if node("history-readonly-body").get("frame"):
            event("cleanup-escape",result=ctl("keyboard",pid,"escape"))
            time.sleep(.45)
        if node(history).get("frame") and node(toggle).get("frame"):
            event("restore-disabled-module",clicked=click(toggle,optional=True))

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


if os.environ.get("NP_FEEDBACK_DRAFT") == "1":
    import uuid
    token=uuid.uuid4().hex[:8]
    area="np.feedback.text"
    opener="np.feedback.open"
    preview="np.feedback.preview"
    def read_draft(stage):
        tree=ctl("dump",pid)
        (out/(stage+".json")).write_text(json.dumps(tree,ensure_ascii=False))
        draft=node(area)
        value=draft.get("value")
        event("feedback-state",stage=stage,pid=pid,editor=draft,expanded=node(opener),preview=node(preview),
              send=node("np.feedback.send"),tokenCount=str(tree).count(token))
        subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
        return value
    def reach(k):
        if k not in [opener,area,preview]:raise RuntimeError("Unsupported action")
        for count in range(6):
            if click(k,optional=True):return
            r=node(k).get("frame")
            if not r:raise RuntimeError("Missing "+k)
            w=node("nearpane-main-window").get("frame") or [0,34,730,535]
            x=round(w[0]+w[2]*.82);y=round(w[1]+w[3]*.39)
            hit=ctl("point",x,y)
            if hit.get("pid")!=pid:raise RuntimeError("Covered scroll surface")
            delta=-4 if r[1]+r[3]/2>y else 4
            event("wheel",at=[x,y],target=k,frame=r,hit=hit,posted=ctl("wheel",x,y,delta))
            time.sleep(.5)
        raise RuntimeError("Unreachable "+k)
    def enter(label):
        click("main-nav-settings")
        click("settings-nav-app")
        time.sleep(.45)
        read_draft(label+"-about")
        if not node(opener).get("frame"):
            time.sleep(1.2)
            read_draft(label+"-late")
            if not node(opener).get("frame"):
                click("settings-nav-app")
                time.sleep(.7)
                read_draft(label+"-retry")
        if not node(area).get("frame"):
            for dx in (60,78,26):
                d=node(opener)
                if d.get("value")=="1":break
                x,y,w,h=d["frame"]
                pt=(round(x+dx),round(y+h/2))
                check=ctl("rowhit",*pt,opener)
                if check.get("pid")!=pid or not any(a.get("id")==opener for a in check["ancestors"]):raise RuntimeError("Label hit changed")
                posted=ctl("click",*pt)
                event("feedback-hit",point=pt,hit=check,posted=posted,before=d)
                time.sleep(.8)
                read_draft(label+"-offset-"+str(dx))
            time.sleep(.5)
        read_draft(label+"-opened")
    def prepare():
        ctl("activate",pid)
        time.sleep(.45)
        click("product-permission-guidance-close",optional=True)
        event("placed",layout=ctl("place",pid,"nearpane-main-window",0,34,740,630))
        time.sleep(.35)
    try:
        prepare()
        enter("01")
        reach(area)
        marker="巡检草稿 "+token+" 拖放资料后返回仓库，想继续编辑。"
        type_text(marker)
        first=read_draft("02-edited")
        if token not in str(first):raise RuntimeError("Draft input unconfirmed")
        reach(preview)
        time.sleep(.55)
        read_draft("03-preview")
        time.sleep(2)
        read_draft("03-still")
        def reveal(label):
            for n in range(4):
                r=node("np.feedback.send").get("frame")
                if not r or r[1]+r[3]<654:break
                x,y=649,356
                hit=ctl("point",x,y)
                if hit.get("pid")!=pid:raise RuntimeError("Covered")
                event("wheel-reveal",frame=r,hit=hit,posted=ctl("wheel",x,y,-6))
                time.sleep(.6)
            read_draft(label+"-scrolled")
        reveal("03")
        reach(area)
        cmdkey("end")
        type_text(" 第二段仅留在本机。")
        updated=read_draft("04-revised")
        click("settings-nav-permissions")
        time.sleep(.4)
        read_draft("05-permission")
        enter("06")
        returned=read_draft("07-back")
        previous=pid
        cmdkey("quit")
        for i in range(25):
            time.sleep(.2)
            if not any(a["pid"]==pid for a in ctl("apps",info["CFBundleIdentifier"])):break
        else:raise RuntimeError("Normal quit not observed")
        event("verified-exit",oldPID=pid)
        subprocess.run(["open",str(app)],check=True)
        time.sleep(2.4)
        subprocess.run(["open",str(app)],check=True)
        time.sleep(.75)
        nxt=[a for a in ctl("apps",info["CFBundleIdentifier"]) if Path(a["path"]).resolve()==app]
        if len(nxt)!=1 or nxt[0]["pid"]==previous:raise RuntimeError("Fresh host missing")
        pid=nxt[0]["pid"]
        prepare()
        enter("08")
        reloaded=read_draft("09-reloaded")
        reach(preview)
        time.sleep(.55)
        read_draft("10-fresh-preview")
        time.sleep(2)
        read_draft("10-still")
        reveal("10")
        event("result",newPID=pid,revisionVerified=updated==first+" 第二段仅留在本机。",returnedEqual=returned==updated,reopenedEqual=reloaded==updated)
    except Exception as e:
        event("partial",reason=str(e))
        read_draft("blocked")
        raise
    raise SystemExit(0)

if os.environ.get("NP_WAKE_NOTE") == "1":
    import hashlib
    import uuid

    editor = "notebook-editor-document"
    token = uuid.uuid4().hex[:8]
    before_marker = "BeforeSleep" + token
    after_marker = "AfterWake" + token

    def record_body(stage):
        body = node(editor).get("value")
        if not isinstance(body, str):
            raise RuntimeError("Notebook body unavailable at " + stage)
        front = ctl("front")
        focus_result = subprocess.run([str(native), str(pid), "focus"], capture_output=True, text=True, timeout=5)
        event("wake-notebook", stage=stage, front=front, focusExit=focus_result.returncode, sha256=hashlib.sha256(body.encode()).hexdigest(),
              characters=len(body), beforeCount=body.count(before_marker), afterCount=body.count(after_marker),
              focus=json.loads(focus_result.stdout) if focus_result.returncode == 0 else None)
        return body

    try:
        click("main-nav-library")
        click("settings-nav-memoArchive")
        click(editor)
        cmdkey("end")
        type_text(before_marker)
        before = record_body("before-sleep")
        if before.count(before_marker) != 1:
            raise RuntimeError("Pre-sleep marker was not visible")
        power = out / "power"
        subprocess.run(["xcrun", "swift", str(Path(__file__).with_name("display-power.swift")),
                        str(app), str(power)], check=True, timeout=90)
        result = json.loads((power / "result.json").read_text())
        if result["status"] != "DISPLAY_TRANSITION_OBSERVED" or not result["sameProcess"]:
            raise RuntimeError("Display sleep, wake and original host were not all observed")
        after = record_body("after-wake")
        if after != before:
            raise RuntimeError("Post-wake text differs before further input")
        snap("wake-pre-click")
        if ctl("front").get("pid")!=pid:
            x,y,w,h=node(editor)["frame"]
            for px,py in [(x+w*.20,y+h*.86),(x+18,y+h-26),(x+w*.8,y+h*.72)]:
                htest=ctl("rowhit",px,py,editor)
                ok=htest.get("pid")==pid and any(a.get("id")==editor for a in htest.get("ancestors",[]))
                event("uncovered",point=[px,py],matched=ok,pid=htest.get("pid"))
                if ok:
                    ctl("click",px,py)
                    time.sleep(.65)
                    break
            if ctl("front").get("pid")!=pid:
                event("programmatic-return",front=ctl("front"))
                subprocess.run(["open",str(app)],check=True)
                time.sleep(1)
        snap("before-center-retry")
        click(editor)
        if ctl("front").get("pid") != pid:
            click(editor)
        if json.loads(cmdkey("focus")).get("AXIdentifier") != editor:
            raise RuntimeError("No confirmed editor focus after click")
        cmdkey("end")
        type_text(after_marker)
        edited = record_body("after-edit")
        if edited != before + after_marker:
            raise RuntimeError("First post-wake edit differs from the expected append")
        click("main-nav-modules")
        snap("wake-other-page")
        click("main-nav-library")
        click("settings-nav-memoArchive")
        returned = record_body("after-page-return")
        snap("wake-note-returned")
        if edited != returned:
            raise RuntimeError("Post-wake edit changed on return")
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
        reopened=record_body("after-restart")
        snap("wake-note-reopened")
        if edited != reopened:
            raise RuntimeError("Restored text changed after quit")
    except Exception as exc:
        event("partial", reason=str(exc))
        subprocess.run(["screencapture", "-x", str(out / "wake-note-blocked.png")])
        raise
    raise SystemExit(0)

if os.environ.get("NP_NOTE_EXPORT") == "1":
    import hashlib
    import uuid

    target = Path(tempfile.mkdtemp(prefix="Nearpane-export-"))
    marker = "ExportProof" + uuid.uuid4().hex[:8]
    editor = "notebook-editor-document"

    replace_existing = os.environ.get("NP_EXPORT_COLLISION") == "1"
    saved = target / "Nearpane 记事本.txt"
    original = b"Original destination document retained on cancel.\n"
    if replace_existing:
        saved.write_bytes(original)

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

    try:
        click("main-nav-library")
        click("settings-nav-memoArchive", optional=True)
        click(editor)
        cmdkey("end")
        type_text(marker)
        body = node(editor).get("value")
        if not body or marker not in body:
            raise RuntimeError("Typed marker missing from the notebook")
        click("notebook-export")
        snap("export-before-cancel")
        panel_button(("Cancel", "取消"))
        time.sleep(.5)
        if node(editor).get("value") != body:
            raise RuntimeError("Notebook changed after cancel")
        click("notebook-export")
        if not node("导出", "text").get("frame"):
            raise RuntimeError("Export panel missing on second entry")
        # Use the standard Go to Folder dialog with a fresh, empty destination.
        subprocess.run(["osascript", "-e", 'tell application "System Events" to keystroke "g" using {command down, shift down}'], check=True)
        time.sleep(.6)
        type_text(str(target))
        subprocess.run(["osascript","-e",'tell application "System Events" to key code 36'], check=True)
        time.sleep(.6)
        snap("export-chosen-folder")
        panel_button(("导出",))
        if replace_existing:
            snap("replacement-question")
            panel_button(("取消", "Cancel"), "action-button-2")
            preserved = saved.read_bytes() == original
            event("replacement-declined", originalUnchanged=preserved)
            if not preserved:
                raise RuntimeError("Cancelling replacement changed the original file")
            if not node("导出", "text").get("frame"):
                click("notebook-export")
                subprocess.run(["osascript", "-e", 'tell application "System Events" to keystroke "g" using {command down, shift down}'], check=True)
                time.sleep(.6)
                type_text(str(target))
                subprocess.run(["osascript", "-e", 'tell application "System Events" to key code 36'], check=True)
                time.sleep(.6)
            panel_button(("导出",))
            snap("replacement-confirmation")
            panel_button(("替换", "Replace", "取代"), "action-button-1")
        # Quit as the export sheet closes, before inspecting the output. This
        # follows the user's accepted export through normal app termination.
        confirmed_at = time.monotonic()
        old_pid = pid
        cmdkey("quit")
        def same_candidate_pids():
            return [h["pid"] for h in ctl("apps", info["CFBundleIdentifier"])
                    if Path(h["path"]).resolve() == app]
        deadline = time.monotonic() + 12
        while old_pid in same_candidate_pids() and time.monotonic() < deadline:
            time.sleep(.2)
        if old_pid in same_candidate_pids():
            raise RuntimeError("Normal quit after export was not observed")
        event("export-quit", oldPID=old_pid, confirmReturned=confirmed_at)
        saved = target / "Nearpane 记事本.txt"
        deadline = time.monotonic() + 8
        while not saved.is_file() and time.monotonic() < deadline:
            time.sleep(.2)
        data = saved.read_bytes()
        exported = data.decode("utf-8")
        subprocess.run(["open", str(app)], check=True)
        deadline = time.monotonic() + 12
        while not same_candidate_pids() and time.monotonic() < deadline:
            time.sleep(.2)
        matches = same_candidate_pids()
        if len(matches) != 1 or matches[0] == old_pid:
            raise RuntimeError("Could not identify the reopened candidate")
        pid = matches[0]
        event("export-reopened", previous=old_pid, current=pid)
        subprocess.run(["open", str(app)], check=True)
        time.sleep(.8)
        click("product-permission-guidance-close", optional=True)
        click("main-nav-library")
        click("settings-nav-memoArchive", optional=True)
        unchanged = node(editor).get("value") == body
        event("export-file", folder=str(target), name=saved.name, bytes=len(data),
              sha256=hashlib.sha256(data).hexdigest(), markerCount=exported.count(marker),
              bodyUnchanged=unchanged)
        (out / "exported.txt").write_bytes(data)
        if replace_existing:
            subprocess.run(["open", "-a", "TextEdit", str(saved)], check=True)
            deadline = time.monotonic() + 14
            while time.monotonic() < deadline:
                apps = ctl("apps", "com.apple.TextEdit")
                if len(apps) == 1:
                    receiver = apps[0]["pid"]
                    actual = ctl("find", receiver, "text", exported)
                    if actual.get("role") == "AXTextArea" and actual.get("frame"):
                        x, y, w, h = actual["frame"]
                        point = [x + min(w / 2, 30), y + min(h / 2, 24)]
                        hit = ctl("rowhit", *point, "")
                        if hit.get("pid") == receiver and any(
                                row.get("role") == "AXTextArea" for row in hit.get("ancestors", [])):
                            event("textedit-visible-document", pid=receiver, point=point,
                                  bodySHA256=hashlib.sha256(actual["value"].encode()).hexdigest(),
                                  windows=[r["title"] for r in ctl("dump", receiver) if r["role"]=="AXWindow"])
                            break
                time.sleep(.25)
            else:
                raise RuntimeError("TextEdit visible document body could not be corroborated")
            event("textedit-replacement", matchesExport=True, includesFullNotebook=body in exported,
                  originalGone=original not in data)
            subprocess.run(["screencapture", "-x", str(out/"replacement-in-textedit.png")], check=True)
            if body not in exported or original in data:
                raise RuntimeError("Final replacement does not match notebook")
            ctl("activate", pid)
        snap("export-returned")
        if exported.count(marker) != 1 or not unchanged:
            raise RuntimeError("Output marker or source-body check failed")
    except Exception as exc:
        event("partial", reason=str(exc))
        subprocess.run(["screencapture", "-x", str(out / "export-blocked.png")])
        raise
    raise SystemExit(0)

if os.environ.get("NP_TASK_RECOVERY") == "1":
    import uuid
    tag = "recovery" + "".join(chr(ord("a") + n % 26) for n in uuid.uuid4().bytes[:6])
    editor_prefix = "task-board-editor-"
    def photo(label):
        subprocess.run(["screencapture", "-x", str(out / (label + ".png"))], check=True)

    def visible_tasks():
        rows = ctl("subtree", pid, "nearpane-main-window")
        return {r["identifier"]: r["value"] for r in rows if r["identifier"].startswith(editor_prefix)}

    def filter_tasks(word):
        click("tasks-search")
        if json.loads(cmdkey("focus")).get("AXIdentifier") != "tasks-search":
            raise RuntimeError("Task filter did not receive focus")
        if node("tasks-search").get("value"):
            cmdkey("select-all")
            cmdkey("backspace")
        if word:
            cmdkey("type-" + word)
        time.sleep(.4)
        if (node("tasks-search").get("value") or "") != word:
            raise RuntimeError("Task filter value mismatch")

    def main_click(control):
        frame = ctl("within", pid, "nearpane-main-window", control).get("frame")
        if not frame:
            raise RuntimeError("No visible " + control)
        x, y, w, h = frame
        point = [x + w / 2, y + h / 2]
        hit = ctl("rowhit", *point, control)
        chain = [a.get("id") for a in hit.get("ancestors", [])]
        matched = control in chain and "nearpane-main-window" in chain and hit.get("pid") == pid
        event("warehouse-hit", control=control, point=point, pid=hit.get("pid"), chain=chain, matched=matched)
        if not matched or not ctl("click", *point).get("posted"):
            raise RuntimeError("Warehouse control did not receive the mouse click: " + control)
        time.sleep(.3)

    def read_group(stage):
        rows = visible_tasks()
        positions = []
        for editor_id, text in rows.items():
            if not text.startswith(tag):
                continue
            frame = ctl("within", pid, "nearpane-main-window", editor_id).get("frame")
            toggle_id = editor_id.replace(editor_prefix, "task-board-toggle-", 1)
            toggle = ctl("within", pid, "nearpane-main-window", toggle_id)
            positions.append({"editor": editor_id, "frame": frame, "toggle": toggle.get("description")})
        event("task-group", stage=stage, rows=rows, positions=positions,
              search=node("tasks-search").get("value"), pid=pid)
        photo(stage)
        return rows

    try:
        click("main-nav-modules")
        module = "module-enabled-com.holdsnow.nearpane.tasks"
        if node(module).get("value") in ("0", "false"):
            click(module)
        click("main-nav-library")
        click("settings-nav-tasksArchive", optional=True)
        filter_tasks("")
        if os.environ.get("NP_TASK_ABANDON") == "1":
            def focused_row(stage):
                row=json.loads(cmdkey("focus")).get("AXIdentifier","")
                event("check-focus",stage=stage,focused=row)
                if not row.startswith(editor_prefix) or row not in visible_tasks():
                    raise RuntimeError("Missing task focus at "+stage)
                return row

            read_group("00-before")
            main_click("tasks-add")
            seed=focused_row("seed")
            cmdkey("type-"+tag)
            time.sleep(.4)
            if visible_tasks().get(seed)!=tag:
                raise RuntimeError("Seed missing")
            filter_tasks(tag)
            read_group("01-search")
            main_click("tasks-add")
            first=focused_row("add-in-filter")
            read_group("02-add-in-filter")
            event("escape",posted=ctl("keyboard",pid,"escape"))
            time.sleep(.6)
            read_group("03-escape")
            click("main-nav-modules")
            photo("04-modules")
            click("main-nav-library")
            click("settings-nav-tasksArchive",optional=True)
            read_group("05-return")
            main_click("tasks-add")
            second=focused_row("abandon-by-switch")
            read_group("06-before-switch")
            click("main-nav-settings")
            photo("07-settings")
            click("main-nav-library")
            click("settings-nav-tasksArchive",optional=True)
            read_group("08-return")
            main_click("tasks-add")
            third=focused_row("added-for-edit")
            cmdkey("type-revise")
            time.sleep(.5)
            read_group("09-with-text")
            if visible_tasks().get(third)!="revise" or focused_row("edit-check")!=third:
                raise RuntimeError("Not in test row")
            cmdkey("select-all")
            cmdkey("backspace")
            time.sleep(.45)
            read_group("10-cleared")
            click("settings-nav-memoArchive")
            photo("11-notebook")
            click("settings-nav-tasksArchive")
            read_group("12-back")
            previous = pid
            cmdkey("quit")
            def matching_hosts():
                return [h["pid"] for h in ctl("apps", info["CFBundleIdentifier"])
                        if Path(h["path"]).resolve() == app]
            limit = time.monotonic() + 12
            while previous in matching_hosts() and time.monotonic() < limit:
                time.sleep(.25)
            if previous in matching_hosts():
                raise RuntimeError("Normal quit not observed")
            subprocess.run(["open", str(app)], check=True)
            limit = time.monotonic() + 12
            hosts = matching_hosts()
            while len(hosts) != 1 and time.monotonic() < limit:
                time.sleep(.25)
                hosts = matching_hosts()
            if len(hosts) != 1 or hosts[0] == previous:
                raise RuntimeError("Fresh candidate PID unavailable")
            pid = hosts[0]
            event("relaunch", old=previous, new=pid)
            time.sleep(1)
            subprocess.run(["open", str(app)], check=True)
            time.sleep(.7)
            click("product-permission-guidance-close", optional=True)
            click("main-nav-library")
            click("settings-nav-tasksArchive", optional=True)
            recovered=read_group("13-reopened")
            event("originals",seed=seed,first=first,second=second,third=third,rows=recovered)
            if seed not in recovered or recovered[seed]!=tag:
                raise RuntimeError("Seed did not return")
            for key in dict.fromkeys([first,second,third]):
                if key!=seed and visible_tasks().get(key) == "":
                    main_click(key.replace(editor_prefix,"task-board-delete-",1))
                    read_group("14-remove-"+key[-5:])
            read_group("15-finish")
            raise SystemExit(0)
        expected = {}
        for suffix in ("keep", "remove"):
            before = visible_tasks()
            click("tasks-add")
            focused = json.loads(cmdkey("focus")).get("AXIdentifier", "")
            if not focused.startswith(editor_prefix) or focused in before or focused not in visible_tasks():
                raise RuntimeError("New warehouse row identity or input focus ambiguous")
            word = tag + suffix
            cmdkey("type-" + word)
            time.sleep(.35)
            if visible_tasks().get(focused) != word:
                raise RuntimeError("New task content mismatch")
            expected[focused] = word
            event("created-task", editor=focused, word=word)
        filter_tasks(tag)
        if read_group("01-filtered-pair") != expected:
            raise RuntimeError("Could not isolate the two synthetic rows")
        target = next(k for k, v in expected.items() if v == tag + "remove")
        main_click(target.replace(editor_prefix, "task-board-delete-", 1))
        keep = {k:v for k,v in expected.items() if k != target}
        if read_group("02-one-removed") != keep:
            raise RuntimeError("Deletion did not leave the expected sibling")
        # Observe the inline undo affordance after its transient notice has had time to expire.
        time.sleep(5)
        read_group("03-after-notice")
        main_click("tasks-undo-delete")
        if read_group("04-undo") != expected:
            raise RuntimeError("Undo did not restore both row identities and text")
        previous = pid
        cmdkey("quit")
        def matching_hosts():
            return [h["pid"] for h in ctl("apps", info["CFBundleIdentifier"])
                    if Path(h["path"]).resolve() == app]
        limit = time.monotonic() + 12
        while previous in matching_hosts() and time.monotonic() < limit:
            time.sleep(.25)
        if previous in matching_hosts():
            raise RuntimeError("Normal quit not observed")
        subprocess.run(["open", str(app)], check=True)
        limit = time.monotonic() + 12
        hosts = matching_hosts()
        while len(hosts) != 1 and time.monotonic() < limit:
            time.sleep(.25)
            hosts = matching_hosts()
        if len(hosts) != 1 or hosts[0] == previous:
            raise RuntimeError("Fresh candidate PID unavailable")
        pid = hosts[0]
        event("relaunch", old=previous, new=pid)
        time.sleep(1)
        subprocess.run(["open", str(app)], check=True)
        time.sleep(.7)
        click("product-permission-guidance-close", optional=True)
        click("main-nav-library")
        click("settings-nav-tasksArchive", optional=True)
        filter_tasks(tag)
        if read_group("05-reopened-pair") != expected:
            raise RuntimeError("Reopened synthetic group differs")
    except (RuntimeError, subprocess.SubprocessError) as exc:
        event("partial", reason=str(exc))
        photo("partial")
        raise
    raise SystemExit(0)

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
# Compare returns to the same accumulated note before replacing the disposable test text.
import hashlib
def body_hash():
    value=node(editor).get("value")
    return hashlib.sha256(value.encode()).hexdigest() if isinstance(value,str) else None
def editor_hit():
    target = node(editor)
    if not target.get("frame"):
        return {"available":False}
    x, y, width, height = target["frame"]
    point = [x + width / 2, y + height / 2]
    hit = ctl("rowhit", *point, editor)
    return {"point":point, "hit":hit, "editorMatched":hit.get("pid")==pid and
            any(a.get("id")==editor for a in hit.get("ancestors", []))}

permissions_route = os.environ.get("NP_PERMISSION_RETURN") == "1"
def return_trial(index, show_search):
    resume = "notebook-resume-search"
    close = "notebook-close-search"
    show = "notebook-show-search"
    def search_state():
        state = {}
        for name in (show, resume, search, close):
            control = ctl("within", pid, "nearpane-main-window", name)
            if control.get("frame"):
                state[name] = {"frame": control["frame"], "value": control.get("value")}
        return state
    before = search_state()
    event("search-before-trial", index=index, controls=before)
    # On return the visible query can be a button until the user clicks to edit.
    if close in before:
        click(close)
    if show not in search_state():
        raise RuntimeError("Closed warehouse Find control not confirmed")
    if show_search:
        click(show)
        click(search)
        cmdkey("type-probe")
        time.sleep(.35)
    initial = body_hash()
    controls = search_state()
    if initial is None or (show_search and controls.get(search, {}).get("value") != "probe") or (not show_search and show not in controls):
        event("return-control-blocked", index=index, opened=show_search, controls=controls)
        return
    if permissions_route:
        click("main-nav-settings")
        click("settings-nav-permissions")
        if not node("settings-permission-accessibility").get("frame"):
            raise RuntimeError("Permissions destination unconfirmed")
        click("main-nav-library")
        event("library-return",index=index,editorPresent=bool(node(editor).get("frame")),
              windows=ctl("windows",pid))
    else:
        click("settings-nav-tasksArchive")
        if not node("tasks-add").get("frame"):
            raise RuntimeError("Task destination unconfirmed")
    click("settings-nav-memoArchive")
    zero=time.monotonic()
    previous=None
    for step,delay in enumerate((0,.4,1,2,4,7)):
        time.sleep(max(0,zero+delay-time.monotonic()))
        stack=ctl("windows",pid)
        ids=[w["number"] for w in stack if w["layer"]==101 and w["alpha"]>0]
        label="return-%d-%s-%d"%(index,"open" if show_search else "closed",step)
        event("return-sample",stage=label,elapsed=time.monotonic()-zero,windows=stack)
        if previous!=ids or step==5:
            subprocess.run(["screencapture","-x",str(out/(label+".png"))],check=True)
            event("return-frame",stage=label,windowsAfter=ctl("windows",pid),focus=json.loads(cmdkey("focus")))
        previous=ids
    event("return-readback",index=index,requestedOpen=show_search,query=node(search),
          beforeHash=initial,afterHash=body_hash(),editorHit=editor_hit())
    returned = search_state()
    event("search-on-return", index=index, requestedOpen=show_search, controls=returned)
    if show_search and resume in returned:
        subprocess.run(["screencapture", "-x", str(out / f"return-{index}-resume.png")], check=True)
        click(resume)
        value = node(search).get("value")
        focus = json.loads(cmdkey("focus"))
        event("resumed-search", index=index, value=value, focus=focus, sameBody=initial == body_hash())
        subprocess.run(["screencapture", "-x", str(out / f"return-{index}-editing.png")], check=True)
    if previous and show_search:
        closed = click("notebook-close-search", optional=True)
        time.sleep(.4)
        event("close-recovery",index=index,clicked=closed,windows=ctl("windows",pid),
              query=node(search),editorHit=editor_hit(),beforeHash=initial,afterHash=body_hash())
        subprocess.run(["screencapture","-x",str(out/("close-recovery-%d.png"%index))],check=True)
for index,opened in enumerate((False,True,True,False),1):
    try:
        return_trial(index,opened)
    except (RuntimeError, subprocess.SubprocessError) as err:
        event("return-control-blocked",index=index,reason=str(err),windows=ctl("windows",pid))
        subprocess.run(["screencapture","-x",str(out/("return-blocked-%d.png"%index))])
        if permissions_route:
            raise
        break
if permissions_route:
    raise SystemExit(0)
marker="findme"
baseline="freshbaseanchor"
for label in ("caret","partial","all"):
    click("notebook-close-search",optional=True)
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
click("notebook-close-search",optional=True)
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
