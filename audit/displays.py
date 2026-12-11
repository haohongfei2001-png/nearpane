#!/usr/bin/env python3
"""Run only on GitHub's disposable GUI runner. No virtual-display interfaces are loaded by Nearpane."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import tempfile
import time
import uuid

PIN = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
HERE = Path(__file__).resolve().parent


def run():
    app = Path(os.environ["APP"]).resolve()
    out = Path(os.environ["OUT"]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    repo = Path(os.environ.get("CANDIDATE_CHECKOUT", os.getcwd())).resolve()
    rel = "engineering/verification/stage-groups/visibility-feasibility/poc"
    if not (repo / rel).is_dir() and (repo / "nearpane" / rel).is_dir():
        repo = repo / "nearpane"
    poc = repo / rel
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    summary = {"source": info.get("NearpaneSourceRevision"), "type": "WindowServer software virtual display on disposable hosted Mac; no physical cable, panel, or owner Mac", "events": []}

    def save(name, data):
        (out / name).write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")

    current = bool(os.environ.get("USAGE_SOURCE"))
    identity_ok = (summary["source"] == os.environ["USAGE_SOURCE"] and
                   info.get("CFBundleShortVersionString") == os.environ.get("USAGE_VERSION") and
                   str(info.get("CFBundleVersion")) == os.environ.get("USAGE_BUILD")) if current else summary["source"] == PIN
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or not identity_ok:
        save("result.json", {**summary, "status": "NOT_RUN", "reason": "environment or candidate mismatch"})
        return
    summary["hostSHA256"] = hashlib.sha256((app / "Contents/MacOS" / info["CFBundleExecutable"]).read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory() as folder, (out / "driver.log").open("w") as log:
        work = Path(folder).resolve()
        holder = None
        fixture = None
        host_child = None
        initial_toggle = None

        def call(*args, timeout=15):
            p = sp.run([str(a) for a in args], stdout=sp.PIPE, stderr=log, text=True, timeout=timeout, check=True)
            return p.stdout.strip()

        def probe(op, *args):
            return json.loads(call(work / "observe", work, app, op, *args))

        def snap(tag):
            s = probe("snapshot")
            save(tag + ".json", s)
            summary["events"].append({"stage": tag, "seconds": round(time.monotonic() - start, 3)})
            return s

        def flag(s):
            v = s.get("boundaryEnabled")
            return str(v).lower() in ("1", "true") if v is not None else None

        def boundary(enabled):
            s = probe("snapshot")
            if flag(s) is None:
                return False
            if flag(s) != enabled:
                probe("press", "settings-public-boundary-enabled")
                time.sleep(.6)
            return flag(probe("snapshot")) == enabled

        def await_json(file, seconds=13):
            stop = time.monotonic() + seconds
            while not file.exists() and time.monotonic() < stop:
                time.sleep(.15)
            return json.loads(file.read_text())

        def screens(s):
            return {v["id"]: v for v in s.get("active", [])}

        def both_frames(s, index):
            ids = s.get("fixtureWindowIDs", [])
            if len(ids) <= index:
                return None, None
            foreign = next((w["frame"] for w in s["fixtureCG"] if w["id"] == ids[index]), None)
            ax = next((w["frame"] for w in s["fixtureAX"] if w["id"] == f"A{index}"), None)
            return foreign, ax

        def close(f, g, eps=2):
            return bool(f and g and len(f)==len(g)==4 and max(abs(a-b) for a,b in zip(f,g)) <= eps)

        def panel(s):
            for ax in s.get("hostAX", []):
                if ax["panelControls"]:
                    for c in s["hostCG"]:
                        if c["layer"] > 0 and close(ax["frame"], c["frame"]):
                            return c
            return None

        def is_on(w, bounds):
            if not w:
                return False
            x,y,a,b = w["frame"]
            dx,dy,c,d = bounds
            return dx <= x+a/2 < dx+c and dy <= y+b/2 < dy+d

        def shot(tag, display=1):
            rc=sp.run(["/usr/sbin/screencapture","-x","-D",str(display),str(out / (tag+".png"))],stdout=log,stderr=log,timeout=6)
            summary["events"].append({"stage":tag,"screencaptureExit":rc.returncode})

        def settings():
            call("open", str(app)); time.sleep(.6)
            for k in ("product-permission-guidance-close","main-nav-settings","settings-nav-displays"):
                probe("press",k);time.sleep(.3)

        track_note = os.environ.get("NP_SCREEN_NOTE") == "1"
        editor_id = "notebook-editor-document"
        marker = "OnSecond" + uuid.uuid4().hex[:8]
        original_text = None
        def record_note(stage, **fields):
            with (out/"note-events.jsonl").open("a") as stream:
                print(json.dumps(dict(stage=stage, uptime=time.monotonic(), **fields), ensure_ascii=False),file=stream)

        def pointer(*args):
            return json.loads(call(work/"pointer", *args))

        def read_note(stage):
            node = pointer("find", host, "id", editor_id)
            body = node.get("value")
            if not isinstance(body, str):
                raise RuntimeError("Cannot read editor at " + stage)
            record_note(stage, sha=hashlib.sha256(body.encode()).hexdigest(), size=len(body),
                        count=body.count(marker), suffixCount=body.count("Back" + marker[8:]),
                        frame=node.get("frame"), front=pointer("front"))
            return body

        def press_visible(key, bounds):
            item = pointer("find",host,"id",key)
            if not item.get("frame"):
                raise RuntimeError("No frame for " + key)
            x,y,w,h = item["frame"]
            px,py = round(x+w/2),round(y+h/2)
            dx,dy,dw,dh = bounds
            hit = pointer("rowhit",px,py,key)
            ok = (dx <= px < dx+dw and dy <= py < dy+dh and hit.get("pid")==host and
                  any(a.get("id")==key for a in hit.get("ancestors",[])))
            record_note("hit", key=key, pointer=[px,py], bounds=bounds, hit=hit, matched=ok)
            if not ok:
                raise RuntimeError("Wrong display or covered control " + key)
            call(work/"pointer","click",px,py)
            time.sleep(.35)

        def enter_note(token):
            posted = pointer("keyboard",host,"text",token)
            record_note("input",token=token,result=posted)
            if not posted.get("posted"):
                raise RuntimeError("Wrong frontmost app")
            time.sleep(.45)

        def seed(index=1):
            nonce=str(uuid.uuid4());temp=work/"new-command"
            temp.write_text(json.dumps({"nonce":nonce,"index":index,"op":"seed"}));temp.replace(work/"A.command")
            return await_json(work/("A-"+nonce+".json"),3)

        start=time.monotonic()
        try:
            for name,src in [("Fixture",poc/"Fixture.m"),("Display",poc/"Display.m"),("observe",HERE/"display_observe.m")]:
                call("xcrun","clang","-fobjc-arc","-Wno-deprecated-declarations","-Wno-unused-function","-I",poc,"-framework","Cocoa","-framework","ApplicationServices",src,"-o",work/name,timeout=45)
                call("codesign","--force","--sign","-",work/name)
            bundle=work/"A.app"; dest=bundle/"Contents/MacOS/Fixture";dest.parent.mkdir(parents=True);shutil.copy2(work/"Fixture",dest)
            (bundle/"Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleName="Nearpane Fixture A",CFBundleExecutable="Fixture",CFBundleIdentifier="net.example.nearpane.visibility.a",CFBundleVersion="1",CFBundlePackageType="APPL",NSPrincipalClass="NSApplication")))
            call("codesign","--force","--sign","-",bundle)
            base="GITHUB_ACTIONS","RUNNER_ENVIRONMENT","RUNNER_OS"
            options=sum((["--env",k+"="+os.environ[k]] for k in base),[])
            fixture=sp.Popen(["open","-g","-n","-W",*options,"-a",str(bundle),"--args","A",str(work)],stdout=log,stderr=log)
            await_json(work/"A.json")
            # Reuse the repo's public-boundary acceptance launcher so the frozen
            # binary may inherit the hosted runner's normal accessibility authority.
            previous=probe("snapshot")
            if current:
                if not previous.get("candidatePID"):
                    call("open", str(app))
                for _ in range(45):
                    ordinary_pid = probe("snapshot").get("candidatePID")
                    if ordinary_pid:
                        break
                    time.sleep(.2)
                else:
                    raise RuntimeError("Standard launched host not visible to WindowServer")
                summary["launch"] = {"method": "ordinary LaunchServices session", "pid": ordinary_pid}
            else:
                if previous.get("candidatePID"):
                    summary["stopExisting"]=probe("terminate-owned")
                    for _ in range(65):
                        if not probe("snapshot").get("candidatePID"):break
                        time.sleep(.2)
                    else:raise RuntimeError("Existing candidate did not quit normally")
                host_child=sp.Popen([str(app/"Contents/MacOS"/info["CFBundleExecutable"])],stdout=log,stderr=log)
                for _ in range(55):
                    if probe("snapshot").get("candidatePID")==host_child.pid:break
                    if host_child.poll() is not None:raise RuntimeError("Candidate child exited during startup")
                    time.sleep(.2)
                else:raise RuntimeError("Direct candidate failed to register under its own bundle")
                summary["launch"]={"method":"original candidate child of CI driver", "pid":host_child.pid,
                                   "observedParent":call("ps","-p",str(host_child.pid),"-o","ppid="),"driverPID":os.getpid()}
            settings()
            baseline=snap("01-single"); initial_toggle=flag(baseline)
            if len(screens(baseline))!=1: raise RuntimeError("Runner did not start with one active display")
            main_id=next(iter(screens(baseline)))
            holder=sp.Popen([str(work/"Display"),str(work)],stdout=log,stderr=log)
            spec=await_json(work/"display.json");summary["virtualDescriptor"]=spec
            if spec.get("status")!="READY":raise RuntimeError("WindowServer denied software display")
            vid=spec["id"];summary["arrange"]=probe("arrange");time.sleep(1.2)
            # The hosted primary can change resolution when a display joins.
            # Reapply once after settling so the new screen touches its live bottom.
            summary["arrangeSettled"]=probe("arrange");time.sleep(.7)
            dual=snap("02-dual-below"); ds=screens(dual);v=ds.get(vid)
            if len(ds)!=2 or not v or main_id not in ds or not ds[main_id]["main"]:
                raise RuntimeError("Connecting the virtual screen did not produce two distinct active displays")
            mx,my,mw,mh=ds[main_id]["bounds"]
            if v["mirrors"] or abs(v["bounds"][0]-mx)>1 or abs(v["bounds"][1]-(my+mh))>1:
                raise RuntimeError("Public display enumeration did not witness distinct nonmirrored secondary below primary")
            vx,vy,vw,vh=v["bounds"]
            settings()
            if not boundary(False):raise RuntimeError("Cannot isolate manual layout with avoidance disabled")
            rightEdges={}
            # Stable exposes the position of the selected sidebar host. Move it
            # to each screen through its ordinary picker and read both actual
            # surfaces before choosing the seam test point.
            for name,operation,display in (("secondary","select-virtual",v),("primary","select-primary",ds[main_id])):
                choice=probe(operation);time.sleep(.8)
                if choice.get("selectStatus")!=0:raise RuntimeError("Sidebar picker failed on "+name)
                setEdge=probe("set-right");time.sleep(.8);s=snap("02-right-"+name);shown=panel(s)
                dX,dY,dW,dH=display["bounds"]
                if setEdge.get("rightPress")!=0 or s.get("selectedEdge")!="右侧" or not is_on(shown,display["bounds"]) or abs(dX+dW-(shown["frame"][0]+shown["frame"][2]))>24:
                    raise RuntimeError("Right edge not corroborated by live radio and panel on "+name)
                rightEdges[name]={"display":display["id"],"displayBounds":display["bounds"],"panel":shown,"radio":s["selectedEdge"],"picker":s["displayChoice"]}
                shot("02-right-"+name,2 if name=="secondary" else 1)
            summary["verifiedRightEdges"]=rightEdges
            p=panel(probe("snapshot"))
            if p is not None and p["frame"][0] > mx + mw*.55:
                hpos,hpy,pw,ph=p["frame"]
                if boundary(False):
                    frame0,ax0=both_frames(probe("snapshot"),0);frame1,ax1=both_frames(probe("snapshot"),1)
                    if close(frame0,ax0) and close(frame1,ax1):
                        layout=[[mx+75,vy-round(frame0[3]*.66)],
                                [max(mx+20,min(hpos+22,mx+mw-frame1[2]-8)),max(my+35,min(hpy+8,my+mh-frame1[3]-5))]]
                        summary["fixtureMove"]=[probe("move","A"+str(i),*loc) for i,loc in enumerate(layout)]
                        seed();time.sleep(1.0);off=snap("03-off-control");shot("03-off-main");shot("03-off-virtual",2)
                        o0,oa0=both_frames(off,0);o1,oa1=both_frames(off,1)
                        bothRight=min(edge["panel"]["frame"][0] for edge in rightEdges.values())
                        legal=bool(close(o0,oa0) and o0[1]<vy<o0[1]+o0[3] and o0[1]+o0[3]/2<vy
                                   and o0[0]>max(mx,vx) and o0[0]+o0[2]<bothRight-12)
                        positive=bool(close(o1,oa1) and o1[0]<hpos+pw and o1[0]+o1[2]>hpos and o1[1]<hpy+ph and o1[1]+o1[3]>hpy)
                        # Native AX toggles the shipping UI, then returns frontmost status to the known test app.
                        if boundary(True):
                            save("fixture-owner-after-enable.json",seed());time.sleep(1.4)
                            s1=snap("04-on-early");time.sleep(3);on=snap("05-on-settled")
                            n0,na0=both_frames(on,0);n1,na1=both_frames(on,1)
                            pos_changed=bool(positive and close(n1,na1) and n1[0]+n1[2] <= hpos+4 and not close(n1,o1))
                            summary["avoidance"]={"offRealSeamAndClear":legal,"clearanceFromBothRightEdgesPoints":bothRight-(o0[0]+o0[2]) if o0 else None,
                                "offPositiveIntersectsRightStrip":positive,
                                "observableWorkerPositiveControl":pos_changed,"offA0":o0,"onA0":n0,"offA1":o1,"onA1":n1,
                                "onAXAndCGAgree":close(n0,na0),"onA0Preserved":legal and close(n0,o0) and close(n0,na0),
                                "eligibleForBehaviorConclusion":legal and pos_changed and not on["needsPermission"] and flag(on) is True}
                            shot("05-on-main");shot("05-on-virtual",2)
            # Move the actual management window fully onto the second display by AX.
            # Its dimensions can exceed 800x600; verify its center, rather than containment.
            settings();summary["moveManagement"]=probe("move","nearpane-main-window",vx+5,vy+35);time.sleep(.6)
            beforeChoice=snap("06-management-on-virtual")
            summary["selectVirtualInNativeSettings"]=probe("select-virtual");time.sleep(1.5)
            if track_note:
                try:
                    host=summary["launch"]["pid"]
                    call("xcrun","clang","-O1","-fobjc-arc","-framework","AppKit","-framework",
                         "ApplicationServices",HERE/"file_ax.m","-o",work/"pointer",timeout=50)
                    for key in ("main-nav-library","settings-nav-memoArchive",editor_id):
                        press_visible(key,v["bounds"])
                    baseline=read_note("before-input")
                    enter_note(marker)
                    typed=read_note("secondary-edited")
                    shot("06-secondary-typed",2)
                    if typed.count(marker)!=1 or typed.replace(marker,"")!=baseline:
                        raise RuntimeError("Secondary input did not insert at a caret")
                    original_text=typed
                except Exception as e:
                    record_note("partial-before",reason=str(e))
            beforeRemove=snap("07-before-unplug");shot("07-unplug-before-main");shot("07-unplug-before-secondary",2)
            summary["beforeRemovePanelOnVirtual"]=is_on(panel(beforeRemove),v["bounds"])
            summary["beforeRemoveManagerOnVirtual"]=any(w["layer"]==0 and is_on(w,v["bounds"]) for w in beforeRemove["hostCG"])
            (work/"display-stop").touch();holder.wait(timeout=5);holder=None
            for _ in range(35):
                if vid not in screens(probe("snapshot")):break
                time.sleep(.2)
            time.sleep(1.2);after=snap("08-unplug-no-reopen");shot("08-unplug-no-reopen")
            summary["virtualRemoved"]=vid not in screens(after) and set(screens(after))=={main_id}
            final_main=screens(after).get(main_id)
            summary["panelRecoveredWithoutReopening"]=bool(final_main and summary["beforeRemovePanelOnVirtual"] and is_on(panel(after),final_main["bounds"]))
            summary["managerReturnedWithoutReopening"]=bool(final_main and summary["beforeRemoveManagerOnVirtual"] and any(w["layer"]==0 and is_on(w,final_main["bounds"]) for w in after["hostCG"]))
            if track_note and original_text is not None:
                try:
                    if after.get("candidatePID")!=host or not summary["virtualRemoved"]:
                        raise RuntimeError("Original PID or unplug not verified")
                    returned=read_note("unplug-no-reactivation")
                    summary["sameTextOnReturn"]=returned==original_text
                    if returned!=original_text:
                        raise RuntimeError("Changed body after unplug")
                    press_visible(editor_id, final_main["bounds"])
                    enter_note("Back"+marker[8:])
                    edited=read_note("primary-edited")
                    shot("09-primary-typed")
                    for key in ("main-nav-modules","main-nav-library","settings-nav-memoArchive"):
                        press_visible(key,final_main["bounds"])
                    revisited=read_note("page-return")
                    shot("10-primary-revisited")
                    summary["sameTextAfterNavigation"]=(edited==revisited and
                        edited.count("Back"+marker[8:])==1 and edited.replace("Back"+marker[8:],"")==original_text)
                except Exception as e:
                    record_note("partial-after",reason=str(e))
            summary["status"]="OBSERVED"
        except Exception as e:
            summary["status"]="PARTIAL";summary["reason"]=str(e)
        finally:
            (work/"display-stop").touch(); (work/"stop").touch()
            for proc in (holder,fixture):
                if proc is not None:
                    try: proc.wait(timeout=5)
                    except sp.TimeoutExpired: proc.terminate()
            if initial_toggle is not None:
                try:settings();summary["restoredOriginalToggle"]=boundary(initial_toggle)
                except Exception as e:summary["restoreNote"]=str(e)
            if host_child is not None and host_child.poll() is None:
                try:probe("terminate-owned");host_child.wait(timeout=8)
                except (sp.TimeoutExpired,sp.SubprocessError):pass
            save("result.json",summary)
    print(json.dumps(summary,ensure_ascii=False))


if __name__=="__main__":run()
