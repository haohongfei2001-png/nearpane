#!/usr/bin/env python3
"""Observe the unmodified candidate beside genuine Stage Manager thumbnails on a disposable Mac."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

SOURCE = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
OBSERVER = r'''
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static id getAX(AXUIElementRef e, CFStringRef k) {
    CFTypeRef v = NULL; if (AXUIElementCopyAttributeValue(e,k,&v)!=kAXErrorSuccess) return nil;
    return CFBridgingRelease(v);
}
static BOOL isPanel(AXUIElementRef e, int depth) {
    if (depth>10) return NO;
    NSString *i=getAX(e,kAXIdentifierAttribute);
    if ([i isKindOfClass:NSString.class] && ([i isEqualToString:@"sidebar-module-scroll"] ||
        [i isEqualToString:@"nearpane-open-panel"] || [i hasPrefix:@"nearpane-domain-"])) return YES;
    for (id c in getAX(e,kAXChildrenAttribute))
        if (isPanel((__bridge AXUIElementRef)c,depth+1)) return YES;
    return NO;
}
static NSDictionary *frame(AXUIElementRef e) {
    id pos=getAX(e,kAXPositionAttribute),size=getAX(e,kAXSizeAttribute); CGPoint p; CGSize s;
    if (!pos || !size || CFGetTypeID((__bridge CFTypeRef)pos)!=AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)size)!=AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&p) ||
        !AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s)) return nil;
    return CFBridgingRelease(CGRectCreateDictionaryRepresentation((CGRect){p,s}));
}
static void outputJSON(id obj) {
    NSData *d=[NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    fwrite(d.bytes,1,d.length,stdout);
}
static NSArray *findControl(NSArray *roots,BOOL wantStage) {
    NSMutableArray *queue=[roots mutableCopy], *matches=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set]; int i=0;
    while(i<queue.count && i<950){
        id v=queue[i++];if([seen containsObject:v])continue;[seen addObject:v];AXUIElementRef e=(__bridge AXUIElementRef)v;
        NSString *r=getAX(e,kAXRoleAttribute), *ident=getAX(e,kAXIdentifierAttribute);
        NSString *t=getAX(e,kAXTitleAttribute),*desc=getAX(e,kAXDescriptionAttribute);
        if(![ident isKindOfClass:NSString.class])ident=@"";
        if(![t isKindOfClass:NSString.class])t=@""; if(![desc isKindOfClass:NSString.class])desc=@"";
        NSString *s=[[NSString stringWithFormat:@"%@|%@|%@",ident,t,desc] lowercaseString];
        BOOL stage = [s containsString:@"stage manager"] || [s containsString:@"stage-manager"] || [s containsString:@"台前调度"];
        BOOL cc = [s containsString:@"control center"] || [s containsString:@"controlcenter"] || [s containsString:@"control centre"] || [s containsString:@"控制中心"];
        BOOL menuRole=[r isEqual:@"AXMenuBarItem"] || [r isEqual:@"AXMenuItem"];
        BOOL toggleRole=[r isEqual:@"AXButton"] || [r isEqual:@"AXCheckBox"] || [r isEqual:@"AXSwitch"];
        if(wantStage?(stage&&toggleRole):(!stage&&cc&&menuRole)){[matches addObject:v];}
        NSArray *kids=getAX(e,kAXChildrenAttribute); if([kids isKindOfClass:NSArray.class])[queue addObjectsFromArray:kids];
    }
    return matches;
}
static int ccAction(void) {
    NSRunningApplication *cc=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.controlcenter"].firstObject;
    if(!cc || !AXIsProcessTrusted()){outputJSON(@{@"reason":@"Control Center/AX unavailable"});return 0;}
    AXUIElementRef r=AXUIElementCreateApplication(cc.processIdentifier); AXUIElementSetMessagingTimeout(r,0.20);
    NSMutableArray *roots=[NSMutableArray arrayWithObject:(__bridge id)r];
    id mb=getAX(r,kAXMenuBarAttribute); if(mb)[roots addObject:mb];
    id extras=getAX(r,CFSTR("AXExtrasMenuBar")); if(extras)[roots addObject:extras];
    NSArray *op=findControl(roots,NO); NSMutableDictionary *report=[@{@"menuMatches":@(op.count)} mutableCopy];
    if(op.count==1){
        report[@"menuPress"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)op[0],kAXPressAction));
        [NSThread sleepForTimeInterval:1];
    }
    NSArray *wins=getAX(r,kAXWindowsAttribute);NSArray *targets=findControl(wins ?: @[],YES);
    report[@"tileMatches"]=@(targets.count);
    if(targets.count==1){
        AXUIElementRef tile=(__bridge AXUIElementRef)targets[0];report[@"role"]=getAX(tile,kAXRoleAttribute) ?: @"";
        report[@"title"]=getAX(tile,kAXTitleAttribute) ?: @"";report[@"description"]=getAX(tile,kAXDescriptionAttribute) ?: @"";
        report[@"nativeTilePress"]=@(AXUIElementPerformAction(tile,kAXPressAction));
    }
    outputJSON(report); CFRelease(r);return 0;
}
static int pref(const char *action){
    CFStringRef d=CFSTR("com.apple.WindowManager"), k=CFSTR("GloballyEnabled");
    CFPropertyListRef current=CFPreferencesCopyValue(k,d,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    BOOL forced=CFPreferencesAppValueIsForced(k,d), typed=!current||CFGetTypeID(current)==CFBooleanGetTypeID();
    if(!strcmp(action,"pref-read")){
        outputJSON(@{@"exists":@(current!=NULL),@"isBool":@(typed),@"forced":@(forced),
           @"value":(current&&typed)?@(CFBooleanGetValue((CFBooleanRef)current)):(id)NSNull.null});
    }else if(typed && !forced){
        CFPropertyListRef next=!strcmp(action,"pref-absent")?NULL:(!strcmp(action,"pref-on")?kCFBooleanTrue:kCFBooleanFalse);
        CFPreferencesSetValue(k,next,d,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
        outputJSON(@{@"synchronized":@(CFPreferencesSynchronize(d,kCFPreferencesCurrentUser,kCFPreferencesAnyHost))});
    }else outputJSON(@{@"synchronized":@NO});
    if(current)CFRelease(current);return 0;
}
int main(int argc,char**argv){@autoreleasepool{
    if(argc==2 && !strcmp(argv[1],"cc")) return ccAction();
    if(argc==2 && !strncmp(argv[1],"pref-",5)) return pref(argv[1]);
    if(argc<3)return 2; pid_t pid=atoi(argv[1]), target=atoi(argv[2]);
    if(argc==4){BOOL b=[[NSRunningApplication runningApplicationWithProcessIdentifier:target] activateWithOptions:NSApplicationActivateIgnoringOtherApps]; printf("%d\n",b); return 0;}
    NSArray *wins=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
    AXUIElementRef app=AXUIElementCreateApplication(pid);AXUIElementSetMessagingTimeout(app,0.2f);
    NSMutableArray *ax=[NSMutableArray array], *host=[NSMutableArray array], *system=[NSMutableArray array], *targetRows=[NSMutableArray array];
    if(pid>0 && AXIsProcessTrusted()) for(id w in getAX(app,kAXWindowsAttribute)){
        AXUIElementRef e=(__bridge AXUIElementRef)w;
        NSDictionary *f=frame(e);
        // Skip the management window before walking descendants.
        if(![getAX(e,kAXIdentifierAttribute) isEqual:@"nearpane-main-window"] && f && isPanel(e,0)) [ax addObject:f];
    }
    CFRelease(app);
    CGRect display=CGDisplayBounds(CGMainDisplayID());
    for(NSDictionary *w in wins){
        NSDictionary *b=w[(id)kCGWindowBounds];CGRect r; if(!b || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)b,&r))continue;
        if([w[(id)kCGWindowAlpha] doubleValue]<=0 || CGRectIsEmpty(r))continue;
        NSDictionary *v=@{@"bounds":b,@"id":w[(id)kCGWindowNumber],@"layer":w[(id)kCGWindowLayer]};
        int owner=[w[(id)kCGWindowOwnerPID] intValue];
        if(owner==pid)[host addObject:v]; if(owner==target)[targetRows addObject:v];
        if([w[(id)kCGWindowOwnerName] isEqual:@"WindowManager"] && [w[(id)kCGWindowLayer] intValue]==0 && r.size.width<=display.size.width/4 &&
           r.size.height<=display.size.height/2 && !CGRectIsEmpty(CGRectIntersection(r,display)) &&
           (CGRectGetMaxX(r)<=CGRectGetMinX(display)+display.size.width/4 || CGRectGetMinX(r)>=CGRectGetMaxX(display)-display.size.width/4))[system addObject:v];
    }
    NSDictionary *v=@{@"frontmost":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),@"expectedFixture":@(target),@"targetOnScreen":targetRows,
            @"hostOnScreen":host,@"axPanels":ax,@"windowManagerStripCandidates":system,@"canCapture":@(CGPreflightScreenCaptureAccess())};
    NSData *d=[NSJSONSerialization dataWithJSONObject:v options:0 error:nil]; fwrite(d.bytes,1,d.length,stdout);
    return 0;
}}
'''


def save(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def command(args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, capture_output=True, text=True, **kwargs)


def rect(d):
    return tuple(float(d[k]) for k in ("X", "Y", "Width", "Height"))


def overlap(a, b):
    x, y, w, h = a
    u, v, z, s = b
    return max(0, min(x+w, u+z)-max(x, u)) * max(0, min(y+h, v+s)-max(y, v))


def main():
    if len(sys.argv) != 4 or sys.platform != "darwin" or os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Usage on GitHub-hosted macOS: stage_use.py APP OUTPUT PINNED_SOURCE_DIRECTORY")
    app, output, src = (Path(v).resolve() for v in sys.argv[1:])
    output.mkdir(parents=True, exist_ok=True)
    info = plistlib.loads((app/"Contents/Info.plist").read_bytes())
    if (info.get("NearpaneSourceRevision"),str(info.get("CFBundleVersion")),info.get("NearpaneReleasePreset")) != (SOURCE,"128","0.0.8"):
        raise RuntimeError("Unexpected candidate identity")
    report = {"source":SOURCE, "stage":"NOT_COVERED", "observations":[], "os":command(["sw_vers","-productVersion"]).stdout.strip()}
    children = []
    with tempfile.TemporaryDirectory(prefix="stage-patrol-") as temp:
        temp = Path(temp)
        helper = temp/"StageProbe"
        observer = temp/"Observer"
        original = None
        original_pref = None
        pref_changed = False
        def control(state, name):
            d = output/name
            d.mkdir(parents=True, exist_ok=True)
            p = subprocess.run([str(helper),"stage",state], text=True, capture_output=True, timeout=48,
                               env={**os.environ,"NEARPANE_STAGE_MANAGER_DIAGNOSTICS":str(d)})
            (d/"driver.log").write_text(p.stdout+"\n"+p.stderr)
            value = json.loads(p.stdout.strip().splitlines()[-1])
            save(d/"readback.json",value)
            return value
        def start(path, args, name, extra=None):
            with (output/(name+".log")).open("wb") as log:
                child=subprocess.Popen([str(path),*map(str,args)],stdout=log,stderr=log,env={**os.environ,**(extra or {})})
            children.append(child)
            return child
        try:
            driver = src/"scripts/acceptance/stage-manager-control.swift"
            command(["xcrun","swiftc","-swift-version","5",driver,"-o",helper],timeout=85)
            (temp/"Observer.m").write_text(OBSERVER)
            command(["xcrun","clang","-fobjc-arc",temp/"Observer.m","-framework","AppKit","-framework","ApplicationServices","-o",observer],timeout=40)
            # Establish the actual switch state before requesting a change.
            initial=control("read","initial")
            original=initial.get("original")
            if initial.get("status")!="OK" or not isinstance(original,bool):
                report["reason"]=initial.get("reason","System switch state unknown"); return
            if not original:
                original_pref=json.loads(command([observer,"pref-read"]).stdout)
                save(output/"original-key.json",original_pref)
                cc_result=json.loads(command([observer,"cc"],timeout=14).stdout)
                save(output/"control-center.json",cc_result)
                time.sleep(1)
                enabled=control("read","after-control-center")
                if enabled.get("current") is not True:
                    if original_pref["forced"] or not original_pref["isBool"]:
                        report["reason"]="WindowManager preference managed or not a Boolean";return
                    pref_changed=True
                    attempt=json.loads(command([observer,"pref-on"]).stdout)
                    save(output/"key-attempt.json",attempt)
                    time.sleep(2)
                    enabled=control("read","after-key")
                if enabled.get("status")!="OK" or enabled.get("current") is not True:
                    report["reason"]="Native System Settings did not confirm Stage Manager ON after alternate setup";return
            targets=[]
            for label in ("A","B"):
                payload=temp/(f"Stage {label}.app"); binary=payload/"Contents/MacOS/StageProbe"
                binary.parent.mkdir(parents=True);shutil.copy2(helper,binary)
                (payload/"Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleName=f"Patrol {label}",CFBundleExecutable="StageProbe",
                    CFBundleIdentifier=f"com.example.nearpane-patrol-stage.{label.lower()}", CFBundlePackageType="APPL")))
                command(["codesign","--force","--sign","-",payload])
                ready=temp/(label+".json")
                proc=start(binary,["window","Patrol "+label,ready],"target-"+label)
                end=time.monotonic()+10
                while time.monotonic()<end and not ready.exists() and proc.poll() is None:time.sleep(.15)
                if not ready.exists():raise RuntimeError("An independent fixture did not create its real window")
                targets.append((label,proc.pid,json.loads(ready.read_text())["windowNumber"]))
            preflight=[]
            for i,(_,fixture_pid,fixture_window) in enumerate([targets[1],targets[0],targets[1]]):
                command([observer,0,fixture_pid,"activate"]);time.sleep(1.5)
                row=json.loads(command([observer,0,fixture_pid],timeout=8).stdout)
                row["expectedWindow"]=fixture_window; preflight.append(row)
                # The two owned applications really have ordinary windows; demand
                # an on-screen edge thumbnail larger than a tiny strip icon.
                has_thumbnail=any(45<=rect(w["bounds"])[2] and 35<=rect(w["bounds"])[3] for w in row["windowManagerStripCandidates"])
                if row["frontmost"]==fixture_pid and any(w["id"]==fixture_window for w in row["targetOnScreen"]) and has_thumbnail and row["canCapture"]:
                    image=output/"stage-on-before-product.png"
                    shot=subprocess.run(["/usr/sbin/screencapture","-x",str(image)],capture_output=True,timeout=12)
                    if shot.returncode==0 and image.is_file():break
            else:
                save(output/"native-strip-before-product.json",preflight)
                report["reason"]="Switch read ON, but visible native thumbnail and foreground fixture not both evidenced before launching Nearpane";return
            save(output/"native-strip-before-product.json",preflight)
            home=temp/"profile";home.mkdir()
            host=start(app/"Contents/MacOS"/info["CFBundleExecutable"],[],"nearpane",{"CFFIXED_USER_HOME":str(home)})
            time.sleep(4)
            if host.poll() is not None: raise RuntimeError("Candidate exited at startup")
            for idx,(label,pid,window) in enumerate([targets[1],targets[0],targets[1]]):
                command([observer,host.pid,pid,"activate"]);time.sleep(1.3)
                row=json.loads(command([observer,host.pid,pid],timeout=12).stdout)
                row["expectedFixtureOnScreen"]=any(w["id"]==window for w in row["targetOnScreen"])
                areas=[]
                for h in row["hostOnScreen"]:
                    hr=rect(h["bounds"])
                    if not any(max(abs(a-b) for a,b in zip(hr,rect(f)))<=2 for f in row["axPanels"]):continue
                    for s in row["windowManagerStripCandidates"]:
                        areas.append({"panel":h["id"],"systemWindow":s["id"],"intersectionPt2":overlap(hr,rect(s["bounds"]))})
                row["comparisons"]=areas;row["label"]=label
                if row["canCapture"]:
                    dest=output/f"{idx+1}-{label}.png"
                    z=subprocess.run(["/usr/sbin/screencapture","-x",str(dest)],capture_output=True,timeout=12)
                    if z.returncode==0 and dest.is_file():row["screenshot"]=dest.name
                report["observations"].append(row)
                save(output/"receipt.json",report)
            report["stage"]="OBSERVED_REVIEW_SCREENSHOTS" if any(
                x["frontmost"]==x["expectedFixture"] and x["expectedFixtureOnScreen"] and x["comparisons"]
                for x in report["observations"]) else "ON_BUT_NO_COMPARABLE_STRIP_OR_PANEL"
        except Exception as exc:
            report["reason"]=str(exc)
            if isinstance(exc, subprocess.CalledProcessError): (output/"failed-command.log").write_text(str(exc.stderr))
        finally:
            for child in reversed(children):
                if child.poll() is None:
                    child.terminate()
                    try: child.wait(timeout=4)
                    except subprocess.TimeoutExpired: child.kill();child.wait(timeout=4)
            if pref_changed and original_pref is not None:
                try:
                    command([observer,"pref-absent" if not original_pref["exists"] else ("pref-on" if original_pref["value"] else "pref-off")])
                    report["keyRestored"]=json.loads(command([observer,"pref-read"]).stdout)==original_pref
                except Exception as exc: report["keyRestored"]=False;report["keyRestorationError"]=str(exc)
            if isinstance(original,bool):
                try:
                    restore=control("on" if original else "off","restore")
                    report["restored"]=restore.get("status")=="OK" and restore.get("current") is original
                except Exception as exc:report["restored"]=False;report["restorationError"]=str(exc)
            save(output/"receipt.json",report)

if __name__=="__main__":
    main()
