#!/usr/bin/env python3
"""Use two original audio files with native Apple Music and the running Stable Nearpane bundle on an ephemeral Mac."""
import argparse
import array
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
import wave

MUSIC = "com.apple.Music"
LYRIC = "com.holdsnow.nearpane.lyrictile"
READ = '''tell application id "com.apple.Music"
set s to player state as text
if s = "stopped" then return "stopped"
return s & linefeed & (name of current track as text) & linefeed & (player position as text)
end tell'''


def command(args, timeout=8, **kw):
    return subprocess.run([str(a) for a in args], capture_output=True, timeout=timeout, **kw)


def owns_mouse_point(hit, pid):
    window=hit.get("nativeWindow",{})
    number=window.get("number")
    return (hit.get("rc")==0 and hit.get("pid")==pid and window.get("pid")==pid
            and isinstance(number,int) and number>0)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("app",type=Path);p.add_argument("out",type=Path)
    p.add_argument("--linked-build",action="store_true",help="Use the original packaged full native build, separately labelled; distinct from the Stable preset.")
    p.add_argument("--expected-source", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--lyrics",action="store_true",help="Exercise local-LRC import and the current-line action for a late paused cue.")
    opts=p.parse_args()
    if sys.platform!="darwin" or os.environ.get("GITHUB_ACTIONS")!="true":
        p.error("Use an ephemeral macOS Actions runner.")
    app,out=opts.app.resolve(),opts.out.resolve()
    out.mkdir(parents=True,exist_ok=True)
    if (out/"receipt.json").exists():p.error("Choose a new evidence directory.")
    tmp=Path(tempfile.mkdtemp(prefix="nearpane-native-music-"))
    stages=[]; owned_host=None; music_start=None
    report={"status":"IN_PROGRESS","source":opts.expected_source,"stages":stages,
            "scope":"Two original local WAV tracks, ordinary unmodified Stable client and real Music. Music-only results are distinct from host observations and host-delivered transport."}
    def save():
        target=out/"receipt.tmp";target.write_text(json.dumps(report,indent=2,ensure_ascii=False));target.replace(out/"receipt.json")
    def emit(action,**kw):
        stages.append({"stage":action,"monotonic":round(time.monotonic(),3),**kw});save()
    access={}
    def shot(name):
        if not access.get("screen"):return
        r=command(["/usr/sbin/screencapture","-x",out/(name+".png")])
        emit("desktop-screenshot",name=name,exit=r.returncode)
    try:
        if shutil.which("xcrun") is None:raise RuntimeError("No macOS native compiler.")
        stamp=plistlib.loads((app/"Contents/Info.plist").read_bytes())
        b=stamp["CFBundleIdentifier"]
        exe=app/"Contents/MacOS"/stamp["CFBundleExecutable"]
        correct_preset=not stamp.get("NearpaneReleasePreset") if opts.linked_build else stamp.get("NearpaneReleasePreset")==opts.version
        if not correct_preset or str(stamp.get("CFBundleVersion"))!=opts.build or stamp.get("CFBundleShortVersionString")!=opts.version or stamp.get("NearpaneSourceRevision", stamp.get("NearpaneStageEngineSourceRevision"))!=opts.expected_source:
            raise RuntimeError("This bundle does not match the specified frozen candidate/build configuration.")
        report["scope"]=("Original full native development package, ordinary interactive mode, not the Stable preset. " if opts.linked_build else "Original unmodified Stable package. ") + "Two real local tracks in Apple Music; player-only observations and host transport are recorded separately."
        report["host"]={"kind":"linked-development" if opts.linked_build else "stable-preset","bundle":b,"executableSHA256":hashlib.sha256(exe.read_bytes()).hexdigest(),"build":opts.build,"version":opts.version}
        binary=tmp/"input"
        r=command(["xcrun","clang","-fobjc-arc","-framework","AppKit","-framework","ApplicationServices",Path(__file__).with_name("file_ax.m"),"-o",binary],timeout=70)
        if r.returncode:raise RuntimeError(r.stderr.decode(errors="replace")[-1500:])
        def ctl(*args):
            try:
                resp=command([binary,*args],timeout=10);return json.loads(resp.stdout) if resp.returncode==0 else {}
            except (subprocess.TimeoutExpired,ValueError):
                return [] if args[0] in ("apps","dump","subtree") else {}
        access=ctl("access");emit("permissions",**access)
        if ctl("apps",MUSIC):raise RuntimeError("Music was already running; no playback changes attempted.")
        hosts=[h for h in ctl("apps",b) if Path(h["path"]).resolve()==app]
        if not hosts:
            launched=command(["open",app])
            if launched.returncode:raise RuntimeError("Ordinary launch failed: "+launched.stderr.decode(errors="replace"))
            for _ in range(30):
                time.sleep(.2)
                hosts=[h for h in ctl("apps",b) if Path(h["path"]).resolve()==app]
                if hosts:break
        if len(hosts)!=1:raise RuntimeError("Cannot identify a unique candidate process.")
        host=hosts[0]["pid"];report["host"]["pid"]=host
        def node(pid,mode,key):
            return ctl("find",pid,mode,key) if access.get("ax") else {}
        def press(pid,mode,key,mouse_required=False):
            if not access.get("ax"):return False
            control=node(pid,mode,key)
            if control.get("frame") and access.get("post"):
                x,y,w,h=control["frame"]
                if not all(math.isfinite(v) for v in (x,y,w,h)) or w<=0 or h<=0:return False
                point=(round(x+w/2), round(y+h/2))
                hit=ctl("rowhit",*point,key)
                chain=hit.get("ancestors",[])
                if mode=="id":
                    matched=any(item.get("id")==key for item in chain)
                else:
                    matched=any(item.get("role")==control.get("role") and
                                key in (item.get("title"),item.get("description"),item.get("value")) for item in chain)
                if owns_mouse_point(hit,pid) and matched:
                    posted=ctl("click",*point).get("posted")
                    emit("native-control",pid=pid,target=key,method="CG mouse",point=point,
                         nativeWindow=hit.get("nativeWindow"),topWindow=hit.get("topWindow"),hitChain=chain[:4],posted=posted)
                    return bool(posted)
                emit("mouse-target-unavailable",pid=pid,target=key,point=point,hitPID=hit.get("pid"),
                     nativeWindow=hit.get("nativeWindow"),topWindow=hit.get("topWindow"),matched=matched)
            if mouse_required:return False
            v=ctl("press",pid,mode,key)
            if v:emit("native-control",pid=pid,target=key,method="AXPress fallback",dispatch=v.get("press"),role=v.get("role"))
            return v.get("press")==0
        def dump(pid,label):
            if access.get("ax"):
                raw=ctl("dump",pid)
                (out/(label+"-ax.json")).write_text(json.dumps(raw,ensure_ascii=False))
                return raw
            return []
        def dialog_actions(mpid):
            # Operate only literal Music onboarding and the isolated runner's explicitly named Music authorization.
            for caption in ("Start Listening","开始聆听","开始收听"):
                button=node(mpid,"text",caption)
                if button.get("role")=="AXButton":
                    shot("music-before-welcome");press(mpid,"text",caption);time.sleep(.5)
            for caption in ("Not Now","暂不","以后再说"):
                btn=node(mpid,"text",caption)
                if btn.get("role")=="AXButton":
                    press(mpid,"text",caption);time.sleep(.4);break
            for bid in ("com.apple.SecurityAgent","com.apple.CoreServicesUIAgent","com.apple.UserNotificationCenter"):
                for proc in ctl("apps",bid):
                    items=ctl("dump",proc["pid"])
                    words=" ".join(str(v.get(k,"")) for v in items for k in ("title","description","value"))
                    target=('control “Music”' in words or 'control "Music"' in words or '控制“音乐”' in words)
                    if target and any(w in words for w in ("hosted-compute-agent","Nearpane","osascript","Terminal")):
                        for caption in ("Allow","允许"):
                            if node(proc["pid"],"text",caption).get("role")=="AXButton":
                                shot("music-automation-prompt");press(proc["pid"],"text",caption);break
        def script(text,interactive=False):
            proc=subprocess.Popen(["/usr/bin/osascript","-e",text],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
            try:
                if interactive and access.get("ax"):
                    time.sleep(.5)
                    if proc.poll() is None:dialog_actions(music_start)
                stdout,stderr=proc.communicate(timeout=5)
                return proc.returncode,stdout.strip(),stderr.strip()
            except subprocess.TimeoutExpired:
                proc.kill();stdout,stderr=proc.communicate();return 124,stdout.strip(),stderr.strip()
        # This is a read-only second consumer of the same real media session. Its observation never
        # substitutes for seeing the title in Nearpane itself.
        adapter=None
        try:
            resources=app/"Contents/Resources"
            catalog=json.loads((resources/"OfficialModules.json").read_bytes())["modules"]
            entry=next(item for item in catalog if "lyric" in item["archiveName"].lower() and item["preinstalled"])
            archive=resources/"BundledModules"/entry["archiveName"]
            if hashlib.sha256(archive.read_bytes()).hexdigest()==entry["sha256"]:
                unwrapped=tmp/"official-music-helper";unwrapped.mkdir()
                if command(["/usr/bin/ditto","-x","-k",archive,unwrapped],timeout=15).returncode==0:
                    adapter=(next(unwrapped.rglob("mediaremote-adapter.pl")),next(unwrapped.rglob("MediaRemoteAdapter.framework")))
        except (StopIteration,KeyError,ValueError,OSError,subprocess.SubprocessError):
            pass
        if opts.linked_build and adapter is None:
            library=app/"Contents/Resources/MediaRemote"
            try:adapter=(next(library.rglob("mediaremote-adapter.pl")),next(library.rglob("MediaRemoteAdapter.framework")))
            except StopIteration:pass
        emit("readback-channels",appleScript=True,bundledMediaReader=adapter is not None)
        def read(label,interactive=False):
            rc,data,error=script(READ,interactive);lines=data.splitlines()
            value={"exit":rc,"channel":"Apple Music scripting readback","state":lines[0] if lines else None,"title":lines[1] if len(lines)>1 else None,
                   "seconds":lines[2] if len(lines)>2 else None}
            if error:value["error"]=error[:500]
            emit("music-readback",label=label,**value)
            if (value["state"] in ("playing","paused") and value["title"]) or adapter is None:
                return value
            try:
                result=command(["/usr/bin/perl",*adapter,"get","--bundle-id="+MUSIC,"--now","--no-artwork"],timeout=7)
                data=json.loads(result.stdout) if result.returncode==0 else []
                rows=data if isinstance(data,list) else [data]
                founded=[r for r in rows if isinstance(r,dict) and MUSIC in (r.get("bundleIdentifier"),r.get("parentApplicationBundleIdentifier")) and isinstance(r.get("playing"),(bool,int)) and r.get("title")]
                if len(founded)==1:
                    r=founded[0]
                    fallback={"exit":0,"channel":"external read-only OS Now Playing feed","state":"playing" if r["playing"] else "paused","title":r["title"],"seconds":r.get("elapsedTimeNow",r.get("elapsedTime"))}
                    emit("music-readback",label=label,**fallback);return fallback
                emit("external-readback-unavailable",label=label,matchingSources=len(founded),exit=result.returncode,stderr=result.stderr.decode(errors="replace")[:200])
            except (ValueError,subprocess.SubprocessError):
                emit("external-readback-unavailable",label=label)
            return value
        def ready(state,title):
            return state.get("exit")==0 and state.get("state") in ("playing","paused") and title in (state.get("title") or "")
        def view(label,title):
            raw=ctl("subtree",host,"nearpane-lyrics-card") if access.get("ax") else []
            (out/(label+"-music-card-ax.json")).write_text(json.dumps(raw,ensure_ascii=False))
            # The process' global menus contain system-wide recent files, including audio that
            # was only opened by Music. Those rows are never evidence of a Nearpane song title.
            found=any(title in str(row.get(key,"")) for row in raw
                      if row.get("role") not in ("AXMenuItem","AXMenu","AXMenuBarItem")
                      and row.get("identifier")!="_recentItemRequested:" for key in ("title","description","value"))
            shot(label);emit("nearpane-observation",label=label,expectedTitle=title,hostAXRead=bool(raw),hasTitle=found)
            return found
        def reveal_transport(title):
            if not access.get("ax") or not access.get("post"):return False
            card_id="nearpane-lyrics-card"
            def hover(key):
                control=node(host,"id",key)
                frame=control.get("frame",[])
                if len(frame)!=4 or not all(math.isfinite(v) for v in frame) or frame[2]<=0 or frame[3]<=0:return False
                x,y,w,h=frame;point=(round(x+w/2),round(y+h/2))
                hit=ctl("rowhit",*point,key)
                matched=any(item.get("id")==key and item.get("role")==control.get("role")
                            for item in hit.get("ancestors",[]))
                if not owns_mouse_point(hit,host) or not matched:
                    emit("transport-hover-refused",target=key,point=point,hit=hit)
                    return False
                posted=ctl("hover",*point).get("posted")==True
                emit("transport-hover",target=key,point=point,hit=hit,posted=posted)
                return posted
            # Wait for this real track in the Host, then enter the mounted card.
            # Starting over the owned button ensures a real enter even if an
            # earlier move occurred before the card's tracking area existed.
            for attempt in range(6):
                rows=ctl("subtree",host,card_id)
                confirmed=any(title in str(row.get(key,"")) for row in rows
                              if row.get("role") not in ("AXMenuItem","AXMenu","AXMenuBarItem")
                              and row.get("identifier")!="_recentItemRequested:"
                              for key in ("title","description","value"))
                if confirmed:
                    if ctl("within",host,card_id,"lyric-playback-toggle").get("frame"):
                        emit("transport-controls-ready",expectedTitle=title,attempt=attempt)
                        return True
                    if hover("nearpane-domain-"+LYRIC):hover(card_id)
                time.sleep(.2)
            ready=bool(ctl("within",host,card_id,"lyric-playback-toggle").get("frame")) if confirmed else False
            emit("transport-controls-readiness",expectedTitle=title,ready=ready)
            return ready
        key=uuid.uuid4().hex[:6];titles=["NP-A-"+key,"NP-B-"+key]
        files=[]
        for title,hz in zip(titles,(220,330)):
            # Low-volume original one-second motif repeated for 80s so the track survives setup and observation.
            f=tmp/(title+".wav");rate=8000
            seq=array.array("h",(int(250*min(1,i/200,(rate-i)/200)*math.sin(2*math.pi*hz*i/rate)) for i in range(rate)))
            if sys.byteorder!="little":seq.byteswap()
            with wave.open(str(f),"wb") as w:w.setparams((1,2,rate,0,"NONE","not compressed"));w.writeframes(seq.tobytes()*80)
            files.append(f)
            emit("local-audio",name=f.name,sha256=hashlib.sha256(f.read_bytes()).hexdigest(),seconds=80)
        if access.get("ax"):
            command(["open",app]);time.sleep(.5)
            if node(host,"id","product-permission-guidance-close"):
                press(host,"id","product-permission-guidance-close");time.sleep(.3)
            press(host,"id","main-nav-modules")
            module=node(host,"id","module-enabled-"+LYRIC)
            if module.get("value") in ("0","false"):press(host,"id","module-enabled-"+LYRIC)
            elif not module and node(host,"id","module-download-"+LYRIC):
                press(host,"id","module-download-"+LYRIC);time.sleep(2)
                if node(host,"id","module-enabled-"+LYRIC).get("value")=="0":press(host,"id","module-enabled-"+LYRIC)
        r=command(["open","-a","Music",files[0]]);time.sleep(2)
        players=ctl("apps",MUSIC)
        if r.returncode or len(players)!=1:raise RuntimeError("Launch Services did not open the original local file in a unique Apple Music process.")
        music_start=players[0]["pid"];report["musicPID"]=music_start
        if access.get("ax"):dialog_actions(music_start)
        shot("first-local-track");dump(music_start,"first-music")
        a=read("after-open-A",True)
        if not ready(a,titles[0]) and a["exit"]==0:
            # Use only the original local track, never a preexisting library selection.
            command(["open","-a","Music",files[0]]);time.sleep(1.5);a=read("after-reopen-A",True)
        if not ready(a,titles[0]):
            view("nearpane-first-unconfirmed",titles[0]);shot("music-readback-blocked");dump(music_start,"music-before-B")
            command(["open","-a","Music",files[1]]);time.sleep(1);read("after-open-B",True)
            raise RuntimeError("Music did not independently confirm playback of the first file. Inspect readback and actual welcome/consent screenshots.")
        if a["state"]!="playing":
            script('tell application id "com.apple.Music" to play');time.sleep(.5);a=read("started-A")
        if a.get("state")!="playing":raise RuntimeError("First track was identified but the player did not enter playing state.")
        if access.get("ax"):
            if not node(host,"id","nearpane-lyrics-card"):
                if not node(host,"id","nearpane-domain-"+LYRIC):press(host,"id","nearpane-domain-more")
                press(host,"id","nearpane-domain-"+LYRIC)
        reveal_transport(titles[0])
        observed_a=view("nearpane-playing-A",titles[0])
        controls=[]
        for expected in ("paused","playing"):
            applied=reveal_transport(titles[0]) and press(host,"id","lyric-playback-toggle",mouse_required=True)
            if applied:
                time.sleep(.9)
                result=read("after-host-toggle-"+expected)
            else:
                result={}
            host_confirmed=applied and result.get("state")==expected and ready(result,titles[0])
            ctrl={"expected":expected,"hostDispatched":applied,"hostConfirmedByMusic":host_confirmed}
            if not host_confirmed:
                action="pause" if expected=="paused" else "play"
                captions=("Pause","暂停") if expected=="paused" else ("Play","播放")
                gui=any(node(music_start,"text",c).get("role")=="AXButton" and press(music_start,"text",c) for c in captions)
                if gui: rc,err=0,""
                else: rc,_,err=script('tell application id "com.apple.Music" to '+action)
                ctrl["playerFallbackMethod"]="Music UI" if gui else "Apple Music scripting command"
                time.sleep(.7)
                state=read("after-player-"+action)
                ctrl.update(playerFallbackExit=rc,playerFallbackConfirmed=state.get("state")==expected and ready(state,titles[0]),playerError=err[:280])
            controls.append(ctrl);view("nearpane-"+expected+"-A",titles[0])
        report["transport"]=controls
        r=command(["open","-a","Music",files[1]]);time.sleep(1.5);b=read("after-open-B")
        observed_b=view("nearpane-B",titles[1])
        for attempt in range(1,7):
            if observed_b:break
            time.sleep(.45)
            current=read("title-confirmation-"+str(attempt))
            if current.get("title")!=titles[1]:break
            observed_b=view("nearpane-B-recheck-"+str(attempt),titles[1])
        report["playerTrackTransition"]=r.returncode==0 and ready(b,titles[1]) and b["state"]=="playing"
        report["nearpaneObservedAandB"]=observed_a and observed_b
        if opts.lyrics and report["playerTrackTransition"]:
            from music_lyrics import exercise, exercise_queue
            exercise(host=host,mpid=music_start,title=titles[1],app=app,tmp=tmp,out=out,ctl=ctl,node=node,press=press,script=script,read=read,command=command,emit=emit,report=report)
            exercise_queue(titles=titles,host=host,ctl=ctl,node=node,press=press,script=script,read=read,emit=emit,shot=shot,report=report)
        report["checks"]={
            "hostObservedBothTracks":report["nearpaneObservedAandB"],
            "realPlayerTrackTransition":report["playerTrackTransition"],
            "hostPauseAndResume":len(controls)==2 and all(x["hostConfirmedByMusic"] for x in controls),
        }
        if opts.lyrics:
            report["checks"].update(
                fullLyrics=report.get("fullLyrics",{}).get("status")=="OBSERVED",
                hostNextAndPrevious=report.get("hostQueueTransport",{}).get("status")=="OBSERVED")
        report["status"]="COMPLETED" if all(report["checks"].values()) else "PARTIAL"
    except (RuntimeError,OSError,ValueError,KeyError,subprocess.SubprocessError) as exc:
        report["status"]="BLOCKED";report["reason"]=str(exc)[:750]
    finally:
        if music_start:
            # The player was absent on entry. Only terminate the matching process this run created.
            try:
                if any(row["pid"]==music_start for row in ctl("apps",MUSIC)):
                    os.kill(music_start,15)
            except (ProcessLookupError,subprocess.SubprocessError,ValueError):pass
        if owned_host and owned_host.poll() is None:owned_host.terminate()
        save();shutil.rmtree(tmp,ignore_errors=True)
    print(json.dumps({"status":report["status"],"reason":report.get("reason"),"evidence":str(out)},ensure_ascii=False))

    return 0 if report["status"]=="COMPLETED" else 1

if __name__=="__main__":sys.exit(main())
