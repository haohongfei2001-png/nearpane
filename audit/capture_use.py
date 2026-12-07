#!/usr/bin/env python3
"""Use only on disposable GitHub macOS runner with no other instance of this app.

APP=... OUT=... [CAPTURE_REPO=source-checkout] python3 capture_use.py
Requires adjacent file_ax.m and capture_probe.m; runs the repository's unmodified independent-stage document fixture.
"""
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

SHA="a1b712f2e72da91b042ff990adf2519bc446fd4c"
FIXTURE="scripts/acceptance/independent-stage/fixture.m"
class Blocked(Exception): pass
def run(args, timeout=18, **kw):
    return subprocess.run([str(a) for a in args],capture_output=True,check=True,timeout=timeout,**kw)
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def pause(fn, why, limit=8):
    end=time.monotonic()+limit
    while True:
        v=fn()
        if v:return v
        if time.monotonic()>=end:raise Blocked(why)
        time.sleep(.22)
def main():
    arguments=argparse.ArgumentParser(description=__doc__)
    arguments.add_argument("--linked-build", action="store_true", help="Run the normal fully linked engineering app from the same source, separate from the Stable preset.")
    mode=arguments.parse_args()
    app=Path(os.environ["APP"]).resolve()
    out=Path(os.environ["OUT"]).resolve()/("capture-linked" if mode.linked_build else "capture")
    out.mkdir(parents=True,exist_ok=True)
    if sys.platform!="darwin" or os.environ.get("GITHUB_ACTIONS")!="true":raise SystemExit("Disposable hosted macOS runner required")
    tools=Path(__file__).resolve().parent
    tmp=Path(tempfile.mkdtemp(prefix="capture08-",dir=os.environ["RUNNER_TEMP"])).resolve()
    report={"scope":"Unmodified Release host, real camera buttons and Quartz pointer events, independently captured known CGWindowID controls, isolated input. No successful upload is inferred.","scenarios":{}}
    def save():
        p=out/"capture.tmp";p.write_text(json.dumps(report,indent=2,ensure_ascii=False));p.replace(out/"capture.json")
    report["scope"]=("Unmodified fully linked development host from the frozen 0.0.8 source; regular application startup, external native camera controls. Distinct from the Stable-distribution preset and installation path." if mode.linked_build else report["scope"])
    report["buildConfiguration"]="linked-development" if mode.linked_build else "public-preset"
    children=[];owned_host=None
    def proc(args,**kw):
        f=(out/("process-"+str(len(children))+".log")).open("wb")
        p=subprocess.Popen([str(a) for a in args],stdout=f,stderr=subprocess.STDOUT,**kw);f.close();children.append(p);return p
    def j(*args):return json.loads(run(args).stdout)
    def fail(reason):raise Blocked(reason)
    try:
        repo=Path(os.environ.get("CAPTURE_REPO",os.getcwd())).resolve()
        ax=tmp/"input";probe=tmp/"probe"
        for src,binary in [(tools/"file_ax.m",ax),(tools/"capture_probe.m",probe)]:
            run(["xcrun","clang","-fobjc-arc","-O1","-framework","AppKit","-framework","ApplicationServices","-framework","ImageIO",src,"-o",binary],timeout=85)
        def ctl(*a):return j(ax,*a)
        access=ctl("access");report["driverCapabilities"]=access;save()
        info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
        stamp=info.get("NearpaneSourceRevision") or info.get("NearpaneStageEngineSourceRevision")
        bundle=info["CFBundleIdentifier"];exe=app/"Contents/MacOS"/info["CFBundleExecutable"]
        report["identity"]={"app":str(app),"sha":sha(exe),"revision":stamp,"build":info.get("CFBundleVersion"),"version":info.get("CFBundleShortVersionString"),"preset":info.get("NearpaneReleasePreset")}
        preset=info.get("NearpaneReleasePreset")
        if (bool(preset) if mode.linked_build else preset!="0.0.8") or str(info.get("CFBundleVersion"))!="128" or stamp!=SHA:
            fail("0.0.8 (128) source stamp and requested build configuration do not match")
        initial=ctl("apps",bundle)
        if len(initial)>1 or any(Path(a["path"]).resolve()!=app for a in initial):
            fail("Bundle ID also belongs to another process or path; cannot identify the sole test candidate")
        if not all(access.get(k) for k in ["ax","post","screen"]):fail("External driver lacks Accessibility, screen read or event-posting capability; no capture-button delivery was inferred")
        fixture_src=tmp/"fixture.m";fixture_src.write_bytes(run(["git","-C",repo,"show",SHA+":"+FIXTURE]).stdout)
        fixture_app=tmp/"PatrolCaptureFixture.app";fexec=fixture_app/"Contents/MacOS/PatrolCaptureFixture";fexec.parent.mkdir(parents=True)
        info_f={"CFBundleIdentifier":"local.nearpane.patrol.capturefixture","CFBundleName":"PatrolCaptureFixture","CFBundleExecutable":fexec.name,"CFBundlePackageType":"APPL","CFBundleVersion":"1"}
        (fixture_app/"Contents/Info.plist").write_bytes(plistlib.dumps(info_f))
        run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","QuartzCore",fixture_src,"-o",fexec],timeout=65)
        run(["codesign","--sign","-","--force",fixture_app],timeout=20)
        report["fixtureSource"]={"path":FIXTURE,"pinnedCommit":SHA,"sha256":sha(fixture_src)}
        # A hosted runner is already disposable. Use exactly the same normal LS launch and ordinary
        # support directory as a fresh installation; the probe only reads this app's queue delta.
        support=Path(j(probe,"supportPath")["support"]).resolve()
        profile_index=support/"Nearpane Alpha Profiles"/"profile-index.json"
        def sole_host():
            listed=ctl("apps",bundle)
            if len(listed)>1 or any(Path(a["path"]).resolve()!=app for a in listed):
                fail("Different bundle path or multiple process identities appeared during normal launch")
            return listed[0]["pid"] if listed else None
        launch_log=report["normalLaunch"]={"initialExactInstances":len(initial),"attempts":[]}
        host=sole_host()
        if not host:
            for args in [["/usr/bin/open",str(app)],["/usr/bin/open","-a",str(app)]]:
                a=subprocess.run(args,capture_output=True,timeout=12)
                launch_log["attempts"].append({"method":" ".join(args[:2]) if len(args)==3 else "open path",
                    "exit":a.returncode,"message":a.stderr.decode(errors="replace")[:220]})
                try:host=pause(sole_host,"Exact path not registered yet",7)
                except Blocked:host=None
                if host:break
            if not host:fail("Normal LaunchServices startup did not produce one live process at the candidate's exact path")
            owned_host=host
        launch_log["pid"]=host;save()
        def find(i):return ctl("find",host,"id",i)
        def press(i,timeout=4):
            pause(lambda:find(i),"Control unavailable: "+i,timeout);v=ctl("press",host,"id",i)
            if not v:fail("Control disappeared: "+i)
            time.sleep(.3);return v
        # Reach the camera with ordinary module controls. No OS permission or consent dialog is accepted.
        mod="com.holdsnow.nearpane.riftlet"
        # Registered in LaunchServices can precede installed menu, displayed rail and AX windows.
        # Test the desired native UI after each method instead of treating "open" status as UI truth.
        routes=report["managerOpenAttempts"]=[]
        def manager_ready():return bool(find("main-nav-modules"))
        def camera_ready():return bool(find("tray-capture-mode-window") or find("nearpane-domain-"+mod))
        def initialized():
            if sole_host()!=host:fail("The verified candidate process exited during startup")
            return any(w["pid"]==host for w in j(probe,"windows")["windows"]) or manager_ready()
        try:pause(initialized,"Host registration preceded visible windows",10)
        except Blocked as e:routes.append({"startupWait":str(e)})
        for route in ["already visible","LaunchServices by path","LaunchServices by application path","owned status menu"]:
            if manager_ready() or camera_ready():break
            if sole_host()!=host:fail("The verified candidate process exited before native camera setup")
            if route=="owned status menu":
                result=j(probe,"openManager",host)
            elif route.startswith("LaunchServices"):
                args=["/usr/bin/open",str(app)] if route.endswith("by path") else ["/usr/bin/open","-a",str(app)]
                a=subprocess.run(args,capture_output=True,timeout=8)
                result={"rc":a.returncode,"stderr":a.stderr.decode(errors="replace")[:300]}
            else:result={}
            time.sleep(.55);routes.append({"route":route,**result,"managerVisible":manager_ready(),"cameraVisible":camera_ready()})
            save()
        def clear_guide(stage):
            guide="product-permission-guidance-close"
            if not find(guide):return
            action=press(guide)
            pause(lambda:not find(guide),"First-use guidance remained visible after its own Later button",5)
            report.setdefault("firstUseDismissals",[]).append({"stage":stage,"dispatch":action.get("press"),"disappeared":True});save()
        clear_guide("startup")
        if manager_ready():press("main-nav-modules")
        if not manager_ready() and not camera_ready():
            report["startupAXAfterReopenAttempts"]=ctl("dump",host)
            fail("Host management or camera controls did not become visible after normal reopen and exact status menu attempts")
        clear_guide("module-page")
        row=find("module-enabled-"+mod)
        if not mode.linked_build and not row and find("module-download-"+mod):
            report["freshInstall"]= {"method":"Normal module management Download button", "dispatched":press("module-download-"+mod).get("press")}
            save()
            deadline=time.monotonic()+30
            while time.monotonic()<deadline:
                row=find("module-enabled-"+mod)
                if row:break
                retry=find("module-download-retry-"+mod)
                if retry:break
                time.sleep(.35)
            if not row:
                report["freshInstall"]["observedControls"]=ctl("dump",host)
                report["freshInstall"]["retryAvailable"]=bool(find("module-download-retry-"+mod))
                fail("Fresh candidate presented Download, then never reached an installed module toggle; see the actual module management state")
        if str(row.get("value","")).lower() in ("0","false"):press("module-enabled-"+mod);time.sleep(.4)
        clear_guide("before-camera")
        if not find("tray-capture-mode-window"):
            if not find("nearpane-domain-"+mod):
                for i in ["np.sidebar.open.restore","nearpane-open-panel","nearpane-domain-more"]:
                    if find(i):press(i)
                    if find("nearpane-domain-"+mod):break
            press("nearpane-domain-"+mod)
        pause(lambda:find("tray-capture-mode-window"),"Camera window-mode control not exposed after enabling/opening screenshot domain")
        def queue():
            # If a profile index exists, its active generation must win over any older generation.
            if bundle=="com.holdsnow.nearpane.alpha":
                if not profile_index.is_file():return None
                active=str(uuid.UUID(json.loads(profile_index.read_text())["active"]))
                chosen=profile_index.parent/"generations"/active/"Riftlet"/"queue.sqlite"
                return chosen if chosen.is_file() else None
            direct=support/"Riftlet"/"queue.sqlite"
            return direct if direct.is_file() else None
        db=pause(queue,"Active Riftlet queue was not uniquely identifiable after native camera domain startup",10)
        media=db.parent/"media";report["queueRelativeToRunnerSupport"]=str(db.relative_to(support))
        def model():
            # Read-only transaction; WAL remains visible. No database, trigger or journal changes.
            with sqlite3.connect(db.as_uri()+"?mode=ro",uri=True,timeout=4) as c:
                cols=[r[1] for r in c.execute("pragma table_info(assets)")]
                lower={v.lower():v for v in cols}
                ident=next((lower[x] for x in ["id","assetid","asset_id","uuid"] if x in lower),None)
                if not ident:fail("Asset identity column missing; cannot qualify a capture")
                rows={str(row[cols.index(ident)]):{k:v for k,v in zip(cols,row) if isinstance(v,str)} for row in c.execute("select * from assets")}
            files={f.name:f for f in media.iterdir() if f.is_file() and not f.is_symlink()} if media.is_dir() else {}
            return rows,files
        # Fixture reports the true window numbers and independently assigned colors. Two controls have
        # equal size but different marker colors, so geometry alone cannot pass the window test.
        state=tmp/"fixture-state";state.mkdir();nonce=str(uuid.uuid4())
        fixture=proc([fexec,state,nonce,2,0])
        sf=state/"state.json"
        def state_read():
            try:return json.loads(sf.read_text())
            except (ValueError, OSError):return {}
        windows=pause(lambda:(s.get("windows") if (s:=state_read()).get("pid")==fixture.pid else None),"Native test windows did not appear",12)
        if len(windows)!=2:fail("Need two independently identifiable native windows")
        wid=[int(w["number"]) for w in windows]
        ctl("activate",fixture.pid);time.sleep(.5)
        def listwin():return j(probe,"windows")
        def bounds(i):
            w=next((r for r in listwin()["windows"] if r["id"]==wid[i] and r["pid"]==fixture.pid),None)
            if not w:fail("WindowServer does not list test window")
            b=w["bounds"];return [b["X"],b["Y"],b["Width"],b["Height"]]
        def geom(b):return [int(b[0]+b[2]*.47),int(b[1]+b[3]*.78)]
        def front(i,point):
            def has(b):return b["X"]<=point[0]<b["X"]+b["Width"] and b["Y"]<=point[1]<b["Y"]+b["Height"]
            w=next((w for w in listwin()["windows"] if w["layer"]==0 and has(w["bounds"])),None)
            return bool(w and w["id"]==wid[i] and w["pid"]==fixture.pid)
        references=[]
        for i in range(2):
            p=out/("known-window-"+str(i)+".png")
            run(["/usr/sbin/screencapture","-x","-o","-l",wid[i],p],timeout=7)
            sig=j(probe,"image",p);marker=["redFraction","blueFraction"][i]
            if sig[marker]<.30:fail("Independent known-window capture lacks expected distinct marker")
            references.append(sig)
        report["referenceWindows"]=[{"fixtureWindow":wid[i],"quartzRect":bounds(i),"pixels":sig} for i,sig in enumerate(references)];save()
        cancel="tray-capture-cancel"
        def start(mode):
            if find(cancel):press(cancel)
            press("tray-capture-mode-"+mode)
            pause(lambda:find(cancel),"Active camera state not witnessed; host may lack screen-recording permission",5)
        def sample_record(name, action):
            record=report["scenarios"][name]={}
            try:action(record)
            except (Blocked,subprocess.SubprocessError, OSError, ValueError,sqlite3.Error) as e:
                record["blocked"]=str(e)
                try:
                    record["hostAtBlock"]=ctl("dump",host)
                    run(["/usr/sbin/screencapture","-x",out/(name+"-blocked.png")],timeout=5)
                except (OSError,subprocess.SubprocessError,ValueError):
                    record["additionalUIReadback"]="unavailable"
            save()
            if find(cancel):press(cancel)
        def cancel_test(r):
            before,files=model();start("window");r["activeObserved"]=True
            r["cancelDispatch"]=press(cancel).get("press")
            pause(lambda:not find(cancel),"Cancel did not leave active capture selection")
            checks=[]
            for _ in range(5):
                time.sleep(.4);new,paths=model();checks.append([len(set(new)-set(before)),len(set(paths)-set(files))])
            r.update({"addedQueueRowsAndFilesFiveReadbacks":checks,"cancelPreservedQueueAndMedia":all(model()[0].keys()==before.keys() and model()[1].keys()==files.keys() for _ in range(1)) and all(a==b==0 for a,b in checks)})
        sample_record("cancel",cancel_test)
        def capture(mode,i,r):
            x,y,w,hh=bounds(i);point=geom([x,y,w,hh]);before,files=model()
            if not front(i,point):fail("Fixture not frontmost ordinary window at target point before entering camera mode")
            beforehit=ctl("point",*point)
            if beforehit.get("pid")!=fixture.pid:fail("Pointer destination before mode did not resolve to native fixture")
            start(mode);r.update({"mode":mode,"cancelSeen":True,"fixtureWindowID":wid[i],"windowRect":[x,y,w,hh],"targetPoint":point,"preModeHit":beforehit})
            if not front(i,point):fail("An ordinary window covered the test target after entering selection")
            if mode=="region":
                p=[int(x+.15*w),int(y+.77*hh)];q=[int(x+.86*w),int(y+.92*hh)]
                if not all(front(i,pt) for pt in [p,q]):fail("Region corners are occluded")
                ctl("drag",*p,*q);r["dragRect"]=[*p,q[0]-p[0],q[1]-p[1]]
            else:ctl("hover",*point);time.sleep(.22);ctl("click",*point)
            def added():
                rows,paths=model();ids=set(rows)-set(before);names=set(paths)-set(files)
                return (rows,paths,ids,names) if ids and names else None
            rows,paths,ids,names=pause(added,"No new original+queue pair was observed within 12 seconds",12)
            time.sleep(.6);rows,paths=model();ids=set(rows)-set(before);names=set(paths)-set(files)
            r.update({"newQueueIDs":sorted(ids),"newMediaNames":sorted(names)})
            if len(ids)!=1 or len(names)!=1:fail("Could not uniquely attribute one original to one new row")
            aid=next(iter(ids));f=paths[next(iter(names))];digest=sha(f);serialized=json.dumps(rows[aid])
            if f.name not in serialized and digest not in serialized and aid.lower() not in f.name.lower():fail("New original was not linked to new row by filename, hash or UUID")
            actual=j(probe,"image",f);r["originalSHA256"]=digest;r["actualPixels"]=actual
            marker=["redFraction","blueFraction"][i];ref=references[i]
            if mode=="window":
                scaleX=actual["width"]/ref["width"];scaleY=actual["height"]/ref["height"]
                geometry=abs(scaleX-scaleY)/max(scaleX,scaleY)<.13 and (.84<scaleX<1.18 or .42<scaleX<.59 or 1.68<scaleX<2.36)
                match=actual[marker]>.28 and abs(actual[marker]-ref[marker])<.27
                r.update({"matchesReferenceGeometry":geometry,"matchesReferenceMarker":match,"observedWindowMatches":geometry and match,
                         "mismatchedGeometryAndMarker":not geometry and not match})
                shutil.copyfile(f,out/(f"original-window-{i}"+f.suffix))
            elif mode=="region":
                ww,wh=r["dragRect"][-2:]
                sx=actual["width"]/ww;sy=actual["height"]/wh
                r.update({"markerCoverage":actual[marker],"matchesRequestedRegion":actual[marker]>.65 and abs(sx-sy)<.15 and .90<sx<3.20})
                shutil.copyfile(f,out/("original-region"+f.suffix))
            else:
                d=next((d for d in listwin()["displays"] if (b:=d["bounds"])[0]<=point[0]<b[0]+b[2] and b[1]<=point[1]<b[1]+b[3]),None)
                if not d:fail("Selected display could not be identified")
                dx,dy,dw,dh=d["bounds"]
                crop=[(x+.15*w-dx)/dw,(y+.77*hh-dy)/dh,.70*w/dw,.13*hh/dh]
                patch=j(probe,"image",f,*crop)
                pixelW,pixelH=d["pixels"]
                # CGDisplayPixelsWide may be logical on a scaled display; also accept the measured window backing scale.
                s0=ref["width"]/w
                scales=[(pixelW,pixelH),(round(dw*s0), round(dh*s0))]
                r.update({"display":d,"normalizedFixturePatch":crop,"patchSignature":patch,"screenDimensionsMatch":any(abs(actual["width"]-a)<=2 and abs(actual["height"]-b)<=2 for a,b in scales),"screenContainsExpectedMarkerAtFixture":patch[marker]>.65})
        for mode,i in [("window",0),("window",1),("region",0),("fullScreen",0)]:
            sample_record(mode+str(i),lambda r,m=mode,n=i:capture(m,n,r))
    except (Blocked,subprocess.SubprocessError,OSError,ValueError,sqlite3.Error) as e:
        report["incompleteReason"]=str(e)
        if isinstance(e,subprocess.CalledProcessError):report["failedToolMessage"]=(e.stderr or b"").decode(errors="replace")[-1400:]
    finally:
        if owned_host:
            try:report["releaseOwnedHost"]=j(probe,"quitOwned",owned_host,str(app))
            except (OSError,ValueError,subprocess.SubprocessError):report["releaseOwnedHost"]="not observed"
        for p in reversed(children):
            if p.poll() is None:
                p.terminate()
                try:p.wait(timeout=5)
                except subprocess.TimeoutExpired:p.kill();p.wait(timeout=3)
        save();print(json.dumps({"captureEvidence":str(out/"capture.json"),"incompleteReason":report.get("incompleteReason"),"stages":list(report["scenarios"])}))
if __name__=="__main__":main()
