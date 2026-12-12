"""Exercise the real TextEdit full-screen Space and prove which Nearpane controls are physically reachable."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

out = Path(os.environ.get("OUT", "evidence/accessibility-fullscreen"))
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

def click_visible_note():
    if click("quick-notes-editor", optional=True):
        return
    editor=node("quick-notes-editor")
    if not editor.get("frame"):
        raise RuntimeError("Notebook editor is unavailable")
    x,y,w,h=editor["frame"]
    display=ctl("display")
    for window in ctl("windows",pid):
        box=window["bounds"]
        left=max(x,box["X"],0)
        top=max(y,box["Y"],0)
        right=min(x+w,box["X"]+box["Width"],display["width"])
        bottom=min(y+h,box["Y"]+box["Height"],display["height"])
        if right-left<8 or bottom-top<8:
            continue
        for fraction in (.5,.25,.75):
            point=[left+(right-left)*.45, top+(bottom-top)*fraction]
            hit=ctl("rowhit",*point,"quick-notes-editor")
            matched=hit.get("pid")==pid and any(n.get("id")=="quick-notes-editor" for n in hit.get("ancestors",[]))
            event("clipped-editor-hit",point=point,matched=matched,role=hit.get("role"),pid=hit.get("pid"))
            if matched:
                ctl("click",*point)
                time.sleep(.25)
                return
    snap("editor-not-reachable")
    raise RuntimeError("No visible point reached the notebook text area")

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
import tempfile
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

import tempfile
import uuid
root=Path(tempfile.mkdtemp())
probe=root/"visible.m"
probe.write_text(r'''
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
int main(int argc,const char **v){ @autoreleasepool{
 if(argc!=3)return 2;int host=atoi(v[1]),te=atoi(v[2]);NSMutableArray *found=[NSMutableArray array];
 NSArray *wins=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
 for(NSDictionary *w in wins){int pid=[w[(id)kCGWindowOwnerPID] intValue];if(te!=-1 && pid!=host && pid!=te)continue;
   [found addObject:@{@"pid":@(pid),@"owner":w[(id)kCGWindowOwnerName]?:@"",@"num":w[(id)kCGWindowNumber],@"layer":w[(id)kCGWindowLayer],@"name":w[(id)kCGWindowName]?:@"",@"rect":w[(id)kCGWindowBounds]}];}
 NSDictionary *d=@{@"front":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),@"visible":found};
 NSData *j=[NSJSONSerialization dataWithJSONObject:d options:0 error:nil];fwrite(j.bytes,1,j.length,stdout);return 0;
}}
''')
bin=root/"visible"
subprocess.run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",str(probe),"-o",str(bin)],check=True)
def osa(code):
    p=subprocess.run(["osascript","-e",code],text=True,capture_output=True,timeout=10)
    return (p.stdout.strip(),p.stderr.strip(),p.returncode)
if os.environ.get("NP_PERMISSION_WITH_MEMO")=="1" and not node("quick-notes-editor").get("frame"):
    click("nearpane-domain-com.holdsnow.nearpane.memo")
    event("memo-panel-before-settings",editor=node("quick-notes-editor"))
if os.environ.get("NP_PERMISSION_LONG_NOTE")=="1":
    click_visible_note()
    marker="QA-visible-last-line"
    note="\n"+"\n".join("Notebook permission recovery line "+str(i) for i in range(45))+"\n"+marker
    subprocess.run(["pbcopy"],input=note,text=True,check=True)
    result=osa('tell application "System Events" to keystroke "v" using command down')
    time.sleep(1)
    observed=node("quick-notes-editor")
    inserted=marker in observed.get("value","")
    event("long-note",inserted=inserted,frame=observed.get("frame"),pasteStatus=result[2])
    if not inserted:raise RuntimeError("Long-note paste did not reach the sidebar editor")
click("main-nav-settings");click("settings-nav-displays")
setting=node("np.fullscreen.enabled")
if not setting.get("frame"):raise RuntimeError("Full-screen preference missing")
if str(setting.get("value")).lower() in ("0","false"):click("np.fullscreen.enabled")
event("preference",initial=setting.get("value"),enabled=node("np.fullscreen.enabled").get("value"),permissionNotice=node("np.fullscreen.permission-needed"),guide=node("np.fullscreen.open-permissions"))

def click_permission_link():
    key = "np.fullscreen.open-permissions"
    for attempt in range(5):
        if click(key, optional=True):
            return
        if attempt == 0:
            # The previous Finder drop may have left the management window short.
            event("test-window-placement", result=ctl("place", pid, "nearpane-main-window", 0, 32, 770, 665))
            time.sleep(.4)
        else:
            frame = node("nearpane-main-window").get("frame")
            if not frame:
                break
            x, y, width, height = frame
            point = [round(x + width * .62), round(y + height * .60)]
            if ctl("point", *point).get("pid") != pid:
                break
            event("reveal-permission-link", point=point, dispatch=ctl("wheel", *point, -6))
            time.sleep(.35)
    snap("permission-link-covered")
    raise RuntimeError("Permission link remained outside a verified click target")

if node("np.fullscreen.permission-needed").get("frame"):
    click_permission_link()
    event("permission-navigation",status=node("settings-permission-accessibility"),action=node("settings-permission-accessibility-action"),back=node("main-go-back"))
    click("main-go-back")
    event("returned-to-displays",position=bool(node("sidebar-position")),notice=bool(node("np.fullscreen.permission-needed")))
    click_permission_link()
    click("settings-permission-accessibility-action")
    time.sleep(1.8)
    def system_snapshot(stage):
        seen={}
        for bundle in ("com.apple.systempreferences","com.apple.SecurityAgent","com.apple.CoreServicesUIAgent","com.apple.UserNotificationCenter","com.apple.usernotificationcenterui"):
            for a in ctl("apps",bundle):
                tree=ctl("dump",a["pid"])
                seen[bundle]={"pid":a["pid"],"tree":tree}
        windows=json.loads(subprocess.check_output([str(bin),str(pid),"-1"]))["visible"]
        for w in windows:
            if w["pid"]==pid or w["pid"] in {a["pid"] for a in seen.values()}:continue
            if w["owner"] in ("Dock","Window Server","Finder","Control Centre","Control Center","Wallpaper","SystemUIServer"):continue
            t=ctl("dump",w["pid"])
            lines=json.dumps(t,ensure_ascii=False).lower()
            if "nearpane" in lines and ("accessibility" in lines or "辅助功能" in lines):
                seen[w["owner"]]={"pid":w["pid"],"tree":t}
        event("system",stage=stage,apps=seen,windowOwners=sorted(set(w["owner"] for w in windows)))
        subprocess.run(["screencapture","-x",str(out/(stage+".png"))],check=True)
        return seen
    def physical_system(target,p):
        b=target.get("frame")
        if not b:return False
        x,y,w,h=b;x+=w/2;y+=h/2
        if ctl("point",x,y).get("pid")!=p:return False
        ctl("click",x,y);return True
    def authorized_screen():
        observed=system_snapshot("request")
        # Only respond to a named Nearpane accessibility prompt on the disposable desktop.
        for bundle,e in observed.items():
            if bundle=="com.apple.systempreferences":continue
            string=json.dumps(e["tree"],ensure_ascii=False).lower()
            if "nearpane" not in string or ("accessibility" not in string and "辅助功能" not in string):continue
            for label in ("Open System Settings","打开系统设置","Open System Settings…","打开系统设置…"):
                b=ctl("find",e["pid"],"text",label)
                if b.get("role")=="AXButton" and physical_system(b,e["pid"]):
                    event("system-open",bundle=bundle,matched=label);time.sleep(2.8);break
        observed=system_snapshot("accessibility-pane")
        e=observed.get("com.apple.systempreferences")
        if not e:return
        for row in e["tree"]:
            label=row.get("description") or row.get("title") or ""
            if row.get("role") not in ("AXCheckBox","AXSwitch") or "nearpane" not in label.lower() or row.get("value") not in ("0","false"):continue
            if physical_system(ctl("find",e["pid"],"text",label),e["pid"]):
                event("target-switch",label=label);time.sleep(1.5);system_snapshot("after-target-switch")
                return
        # Native System Settings exposes the label and unnamed switch separately, on the same table row.
        owner=e["pid"]; label=ctl("find",owner,"text","Nearpane")
        first=ctl("find",owner,"role","AXCheckBox")
        if not label.get("frame") or label.get("role")!="AXStaticText" or not first.get("frame"):return
        x,y,w,h=label["frame"];y+=h/2
        # Require the label and the toggle to be visually on the same row of this specific Accessibility pane.
        if ctl("point",x+w/2,y).get("pid")!=owner:return
        pos,_,width,_=first["frame"];px=pos+width/2
        if px<=x+w:return
        hit=ctl("rowhit",px,y,"")
        if hit.get("pid")!=owner or hit.get("role") not in ("AXCheckBox","AXSwitch") or str(hit.get("value","")) not in ("0","false"): 
            event("switch-hit",label=label,point=[px,y],hit=hit)
            if hit.get("pid")!=pid:
                return
            identifiers=[element.get("id","") for element in hit.get("ancestors",[])]
            if any(ident.startswith("file-board-item-") for ident in identifiers):
                domain="files"
            elif "quick-notes-editor" in identifiers or hit.get("role")=="AXTextArea" and node("quick-notes-editor").get("frame"):
                domain="memo"
            else:
                event("covered-by-unidentified-panel",identifiers=identifiers)
                return
            if not click("nearpane-domain-com.holdsnow.nearpane."+domain,optional=True):
                return
            time.sleep(.5)
            system_snapshot("after-active-board-click")
            current=ctl("find",owner,"text","Nearpane")
            if current.get("frame")!=label["frame"] or ctl("point",x+w/2,y).get("pid")!=owner:
                return
            hit=ctl("rowhit",px,y,"")
            event("switch-hit-after-active-board-click",domain=domain,label=current,point=[px,y],hit=hit)
            if hit.get("pid")!=owner or hit.get("role") not in ("AXCheckBox","AXSwitch") or str(hit.get("value","")) not in ("0","false"):
                return
        ctl("click",px,y);event("target-switch",label="Nearpane",point=[px,y],before=hit.get("value"));time.sleep(2)
        system_snapshot("after-target-switch")
    authorized_screen()
    if os.environ.get("NP_CANCEL_PERMISSION") == "1":
        if not (out/"after-target-switch.png").is_file():
            raise RuntimeError("System permission switch was not reached")
        outstanding=system_snapshot("before-cancelling")
        cancelled=False
        for owner, state in outstanding.items():
            if owner not in ("com.apple.systempreferences", "com.apple.SecurityAgent", "SecurityAgent",
                              "com.apple.CoreServicesUIAgent", "CoreServicesUIAgent"):
                continue
            labels=json.dumps(state["tree"],ensure_ascii=False).lower()
            if not any(word in labels for word in ("password","密码","passwort","authentication","authenticate")):
                continue
            for title in ("Cancel","取消"):
                button=ctl("find",state["pid"],"text",title)
                if button.get("role")!="AXButton" or not button.get("frame"):
                    continue
                x,y,w,h=button["frame"]
                point=[x+w/2,y+h/2]
                hit=ctl("rowhit",*point,title)
                if hit.get("pid")!=state["pid"] or hit.get("role")!="AXButton":
                    continue
                if not any(title in (item.get("title"),item.get("value"),item.get("description"))
                           for item in hit.get("ancestors",[])):
                    continue
                ctl("click",*point)
                event("cancel-confirmation",owner=owner,point=point,hit=hit)
                time.sleep(.8)
                system_snapshot("after-cancelling")
                cancelled=True
                break
            if cancelled:break
        if not cancelled:
            raise RuntimeError("No exposed Cancel button on the identified system confirmation")
    # A system authentication sheet can only be completed by the system owner. Leave it alone.
    subprocess.run(["open",str(app)],check=True);time.sleep(.9)
    if node("main-go-back").get("frame"):click("main-go-back",optional=True)
    event("full-screen-permission-after",notice=node("np.fullscreen.permission-needed"),enabled=node("np.fullscreen.enabled"))

    if os.environ.get("NP_CANCEL_PERMISSION") == "1":
        editor=node("quick-notes-editor")
        event("returned-from-cancel",editorVisible=bool(editor.get("frame")),
              preserved=marker in (editor.get("value") or ""),notice=node("np.fullscreen.permission-needed"),
              apps=ctl("apps",info["CFBundleIdentifier"]))
        snap("returned-from-cancel")
        if not editor.get("frame"):
            click("nearpane-domain-com.holdsnow.nearpane.memo")
        click_visible_note()
        continuation=" continued-after-permission-cancel"
        type_text(continuation)
        value=node("quick-notes-editor").get("value") or ""
        event("edit-after-cancel",originalMarker=marker in value,continued=continuation in value)
        snap("editing-after-cancel")
        if marker not in value or continuation not in value:
            raise RuntimeError("Expected text was not recovered after cancelling the permission change")

filename="NP009-fullscreen-"+uuid.uuid4().hex[:7]+".txt"
f=root/filename;f.write_text("Nearpane full-screen control")
subprocess.run(["open","-a","TextEdit",str(f)],check=True)
stop=time.monotonic()+12;te=None;matches=[]
while time.monotonic()<stop:
    arr=ctl("apps","com.apple.TextEdit")
    if arr:
        te=arr[0]["pid"]; windows=json.loads(subprocess.check_output([str(bin),str(pid),str(te)]))["visible"]
        matches=[w for w in windows if w["pid"]==te and filename.removesuffix(".txt") in w["name"]]
        if matches:break
    time.sleep(.35)
if not te or not matches:raise RuntimeError("TextEdit witness window missing")
marker=matches[0]["num"]
def fs():
    return osa('tell application "System Events" to tell process "TextEdit" to get value of attribute "AXFullScreen" of first window')[0]
def snapshot(stage):
    scene=json.loads(subprocess.check_output([str(bin),str(pid),str(te)]))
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
flip='tell application "System Events" to keystroke "f" using {control down, command down}'
def toggle(expect):
    ctl("activate",te);time.sleep(.45)
    a=osa(flip);event("fullscreen-shortcut",target=expect,response=a)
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
toggle("false");time.sleep(1.8);snapshot("06-exit-fullscreen")
