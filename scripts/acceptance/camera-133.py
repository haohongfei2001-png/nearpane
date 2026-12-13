#!/usr/bin/env python3
"""Stable 133 camera. Only use an already running fresh signed test profile on a hosted Mac.
The test clicks the app's own controls. It never approves OS prompts or changes grants.
"""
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

CAMERA = "nearpane-domain-com.holdsnow.nearpane.riftlet"
GUIDE = "product-permission-guidance-close"
CANCEL = "tray-capture-cancel"
FEEDBACK = "tray-feedback"
MODES = ["window", "region", "fullScreen"]


class Blocked(Exception):
    pass


def require(ok, reason):
    if not ok:
        raise Blocked(reason)


def run(args, timeout=18):
    return subprocess.run([str(a) for a in args], capture_output=True, check=True, timeout=timeout)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pause(fn, why, limit=8):
    end = time.monotonic() + limit
    while True:
        value = fn()
        if value:
            return value
        require(time.monotonic() < end, why)
        time.sleep(.2)


def main(app, out, tmp):
    out.mkdir(parents=True, exist_ok=True)
    tools = Path("qa/audit").resolve()
    ax = tmp / "input"
    probe = tmp / "probe"
    report = dict(status="FAIL", permissionGuidance="NOT_RUN", realScreenshotCollection="NOT_RUN",
                  osGrantTransition="NOT_RUN", actions=[], scenarios={})
    children = []

    def save():
        path = out / "receipt.tmp"
        path.write_text(json.dumps(report, indent=2, ensure_ascii=False))
        path.replace(out / "receipt.json")

    def j(*args):
        return json.loads(run(args).stdout)

    def ctl(*args):
        return j(ax, *args)

    def snapshot(label):
        run(["/usr/sbin/screencapture", "-x", out/(label + ".png")])

    def find(identifier):
        return ctl("find", host, "id", identifier)

    def press(identifier):
        node = pause(lambda: find(identifier), "Missing control " + identifier)
        require(len(node.get("frame", [])) == 4, "No frame for " + identifier)
        x, y, w, h = node["frame"]
        require(w > 1 and h > 1, "Collapsed control " + identifier)
        point = [x + w/2, y + h/2]
        # SwiftUI may expose the surrounding window for a child label.
        # Probe the control and the separate icon. Record all hit results.
        # A confirmed frame is usable only inside the owned topmost window,
        # with the same live ID, frame and PID. The caller must then observe
        # the unique next UI state from the real click.
        labels = {node.get(k) for k in ("description", "title") if node.get(k)}
        best = None
        for fx in (0.5, 0.25, 0.90, 0.5):
            time.sleep(.15)
            current = find(identifier)
            if not current or current["frame"] != node["frame"]:
                continue
            point = [x + w*fx, y + h/2]
            hit = ctl("rowhit", *point, identifier)
            report.setdefault("hitTests", []).append(dict(point=point, node=node, hit=hit))
            save()
            # Dock reports a full-display transparent WindowServer surface.
            # AX hit-testing identifies the actual receiving process; require
            # a visible window of that same PID at the hit, too.
            if hit.get("pid") != host or not any(w.get("pid") == host for w in hit.get("axOwnerWindowsAtPoint", [])):
                continue
            parents = hit.get("ancestors", [])
            exact = any(a.get("id") == identifier for a in parents)
            exact |= hit.get("role") == node.get("role") == "AXButton" and bool(
                labels.intersection((hit.get("description"), hit.get("title"))))
            if exact:
                best = (point,hit,"AX control")
                break
            if (identifier in (FEEDBACK, "tray-feedback-recovery", "tray-feedback-close")
                    and node.get("role")=="AXButton" and fx == 0.5
                    and not any(a.get("role")=="AXButton" and a.get("id") not in (None,"",identifier)
                                for a in parents)):
                best = (point,hit,"button center in foreground product window")
        require(best is not None, "Unconfirmed target " + identifier)
        point,hit,how = best
        result = ctl("click", *point)
        require(result.get("posted"), "No mouse event " + identifier)
        report["actions"].append(dict(identifier=identifier, point=point, pid=host, verification=how,
            role=hit.get("role"), title=hit.get("title"), description=hit.get("description"),
            matchedIDs=[n.get("id") for n in hit.get("ancestors", []) if n.get("id")]))
        save()
        time.sleep(.4)
        return report["actions"][-1]

    def model():
        require(json.loads(index.read_text())["active"] == active, "Profile changed")
        root = index.parent / "generations" / active / "Riftlet"
        db = root / "queue.sqlite"
        rows = {}
        if db.is_file():
            with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=2) as c:
                cols = [r[1] for r in c.execute("pragma table_info(assets)")]
                ident = next((i for i,n in enumerate(cols) if n.lower() in ("id","assetid","asset_id","uuid")), None)
                require(ident is not None, "No readable asset ID")
                rows = {str(row[ident]):[v for v in row if isinstance(v, str)] for row in c.execute("select * from assets")}
        files = {str(p.relative_to(root)):p for p in root.rglob("media/*") if p.is_file() and not p.is_symlink()}
        return rows, files

    def confirm_unchanged():
        rows, files = model()
        report["after"] = dict(assets=len(rows), media=len(files))
        require(set(rows) == set(before) and set(files) == set(initial_files), "Unexpected queue or image change")

    def dismiss(label):
        pause(lambda: find(GUIDE), "No in-app guide at " + label)
        require(not find(CANCEL), "Blocked camera still armed")
        snapshot(label)
        press(GUIDE)
        pause(lambda: not find(GUIDE), "App guide still present")

    try:
        for src, binary in [(tools/"file_ax.m",ax), (tools/"capture_probe.m",probe)]:
            run(["xcrun","clang","-fobjc-arc","-O1","-framework","AppKit","-framework","ApplicationServices",
                 "-framework","ImageIO",src,"-o",binary], timeout=70)
        access = ctl("access")
        report["driverOnly"] = access
        require(all(access.get(k) for k in ("ax","post","screen")), "External driver lacks a required capability")
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        bundle = info["CFBundleIdentifier"]
        version, build = info["CFBundleShortVersionString"], str(info["CFBundleVersion"])
        source = info.get("NearpaneSourceRevision") or info.get("NearpaneStageEngineSourceRevision")
        require((version, build) == ("0.0.13","133") == (os.environ["USAGE_VERSION"],os.environ["USAGE_BUILD"])
                and source == os.environ["USAGE_SOURCE"] and len(source) == 40, "Candidate identity mismatch")
        require(bundle == "com.holdsnow.nearpane.alpha", "Unexpected release bundle")
        apps = ctl("apps", bundle)
        require(len(apps) == 1 and Path(apps[0]["path"]).resolve() == app, "Expected one exact active host")
        host = apps[0]["pid"]
        report["identity"] = dict(pid=host, source=source, version=version, build=build,
            executableSHA256=sha(app/"Contents/MacOS"/info["CFBundleExecutable"]))
        index = Path(j(probe,"supportPath")["support"]) / "Nearpane Alpha Profiles/profile-index.json"
        active = json.loads(index.read_text())["active"]
        require(active == str(uuid.UUID(active)), "Unexpected profile")
        before, initial_files = model()
        report["before"] = dict(assets=len(before), media=len(initial_files))
        if find(GUIDE):
            press(GUIDE)
            pause(lambda: not find(GUIDE), "Existing guidance remained visible")
        if not find(CAMERA) and find("nearpane-domain-more"):
            press("nearpane-domain-more")
        press(CAMERA)
        state = pause(lambda: "guide" if find(GUIDE) else ("active" if find(CANCEL) else None),
                      "Camera neither began selection nor explained its permission")
        if state == "guide":
            report.update(permissionGuidance="FAIL", realScreenshotCollection="BLOCKED_PERMISSION")
            dismiss("01-guidance")
            feedback = pause(lambda: find(FEEDBACK), "Missing screen recording explanation")
            report["explanation"] = feedback
            require("屏幕录制" in json.dumps(feedback, ensure_ascii=False), "Different permission reason")
            snapshot("02-feedback")
            press(FEEDBACK)
            pause(lambda: find("tray-feedback-recovery"), "No recovery action")
            snapshot("03-details")
            press("tray-feedback-recovery")
            dismiss("04-reopened-guidance")
            press(FEEDBACK)
            press("tray-feedback-close")
            pause(lambda: not find("tray-feedback-close"), "Feedback sheet remained open")
            press(CAMERA)
            dismiss("05-retry")
            pause(lambda: find(CAMERA) and find(FEEDBACK), "Cannot return to camera")
            confirm_unchanged()
            snapshot("06-return")
            report.update(permissionGuidance="PASS", status="PASS")
            return
        report["realScreenshotCollection"] = "FAIL"
        pause(lambda: all(find("tray-capture-mode-"+m) for m in ("region","fullScreen")),
              "Initial camera did not start in window mode")
        snapshot("01-window")
        press("tray-capture-mode-region")
        pause(lambda: find(CANCEL) and find("tray-capture-mode-window") and not find("tray-capture-mode-region"),
              "Cancel cover did not follow region selection")
        snapshot("02-region")
        press(CANCEL)
        pause(lambda: find(CAMERA) and not find(CANCEL), "Cancel did not restore the camera")
        confirm_unchanged()
        report["cancelNoNewMedia"] = True

        # Reuse the independent-window fixture and pixel checks from the pinned
        # audit/capture_use.py. Only the driver may create reference pictures.
        fixture_src = Path("candidate/scripts/acceptance/independent-stage/fixture.m")
        require(fixture_src.is_file(), "Missing independent test window source")
        report["fixtureSHA256"] = sha(fixture_src)
        def fail(reason):
            raise Blocked(reason)
        def proc(args):
            p = subprocess.Popen(list(map(str, args)), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            children.append(p)
            return p

        def start(mode, record):
            if not find(CANCEL):
                press(CAMERA)
                pause(lambda: find(CANCEL), "Camera did not rearm")
            target = "tray-capture-mode-" + mode
            if find(target):
                record["selection"] = press(target)
            pause(lambda: find(CANCEL) and not find(target) and all(
                find("tray-capture-mode-"+m) for m in MODES if m != mode), "Wrong active mode " + mode)
            snapshot(record["stage"]+"-active")

        fixture_app=tmp/"PatrolCaptureFixture.app";fexec=fixture_app/"Contents/MacOS/PatrolCaptureFixture";fexec.parent.mkdir(parents=True)
        info_f={"CFBundleIdentifier":"local.nearpane.patrol.capturefixture","CFBundleName":"PatrolCaptureFixture","CFBundleExecutable":fexec.name,"CFBundlePackageType":"APPL","CFBundleVersion":"1"}
        (fixture_app/"Contents/Info.plist").write_bytes(plistlib.dumps(info_f))
        run(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","QuartzCore",fixture_src,"-o",fexec],timeout=65)
        run(["codesign","--sign","-","--force",fixture_app],timeout=20)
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
        def capture(mode,i,r):
            x,y,w,hh=bounds(i);point=geom([x,y,w,hh]);before,files=model()
            if not front(i,point):fail("Fixture not frontmost ordinary window at target point before entering camera mode")
            beforehit=ctl("point",*point)
            if beforehit.get("pid")!=fixture.pid:fail("Pointer destination before mode did not resolve to native fixture")
            start(mode,r);r.update({"mode":mode,"cancelSeen":True,"fixtureWindowID":wid[i],"windowRect":[x,y,w,hh],"targetPoint":point,"preModeHit":beforehit})
            if not front(i,point):fail("An ordinary window covered the test target after entering selection")
            if mode=="region":
                p=[int(x+.15*w),int(y+.77*hh)];q=[int(x+.86*w),int(y+.92*hh)]
                if not all(front(i,pt) for pt in [p,q]):fail("Region corners are occluded")
                ctl("drag",*p,*q);r["dragRect"]=[*p,q[0]-p[0],q[1]-p[1]]
            else:ctl("hover",*point);time.sleep(.22);ctl("click",*point)
            snapshot(r["stage"]+"-after-target")
            def added():
                rows,paths=model();ids=set(rows)-set(before);names=set(paths)-set(files)
                return (rows,paths,ids,names) if names else None
            rows,paths,ids,names=pause(added,"Target gesture delivered, but no new image appeared in any known product media directory within 12 seconds",12)
            time.sleep(.6);rows,paths=model();ids=set(rows)-set(before);names=set(paths)-set(files)
            r.update({"newQueueIDs":sorted(ids),"newMediaRelativePaths":sorted(names)})
            if len(names)!=1:fail("New product media were not unique after the single capture gesture")
            f=paths[next(iter(names))];digest=sha(f)
            aid=next(iter(ids)) if len(ids)==1 else None
            serialized=json.dumps(rows[aid]) if aid else ""
            r["linkedToNewQueueRow"]=bool(aid and (f.name in serialized or digest in serialized or aid.lower() in f.name.lower()))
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

            require(len(ids) == 1 and r["linkedToNewQueueRow"], "No one-to-one queue/image link")
            if mode == "window":
                require(r["observedWindowMatches"], "Wrong window pixels")
            elif mode == "region":
                require(r["matchesRequestedRegion"], "Wrong region pixels")
            else:
                require(r["screenDimensionsMatch"] and r["screenContainsExpectedMarkerAtFixture"],
                        "Wrong display pixels")

        for mode,i in [("window",1),("window",0),("region",1),("fullScreen",1)]:
            name = mode + str(i)
            record = report["scenarios"][name] = {"stage":name}
            capture(mode, i, record)
            save()
        if find(CANCEL):
            press(CANCEL)
        pause(lambda: find(CAMERA) and not find(CANCEL), "Final cancel did not restore the camera")
        rows, files = model()
        require(len(rows) == len(before) + 4 and len(files) == len(initial_files) + 4,
                "Unexpected additional screenshot or queue entry")
        report.update(realScreenshotCollection="PASS", status="PASS")
    except Exception as err:
        report["error"] = str(err)[:800]
        if isinstance(err, subprocess.CalledProcessError):
            report["toolError"] = (err.stderr or b"").decode(errors="replace")[:700]
        try:
            snapshot("unconfirmed")
        except (OSError,subprocess.SubprocessError):
            pass
        raise
    finally:
        save()
        for child in reversed(children):
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()


if __name__ == "__main__":
    require(sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("GITHUB_REPOSITORY") == "haohongfei2001-png/nearpane"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted",
            "Requires a disposable hosted macOS machine for this repository")
    app, out = map(lambda x: Path(x).resolve(), sys.argv[1:])
    temp = Path(os.environ["RUNNER_TEMP"]).resolve()
    require(temp in app.parents and app.is_dir() and app.name == "Nearpane.app", "Unexpected app")
    with tempfile.TemporaryDirectory(prefix="camera133-", dir=temp) as work:
        main(app, out, Path(work))
