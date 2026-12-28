"""An Actions-only Apple Music exercise using two synthetic tones, no user tracks."""
from pathlib import Path
import json
import os
import subprocess
import sys

# Stop using the foreground test player only after confirming its PID, local
# track and title in Nearpane. Require ordinary Quit and independent AX readback.
EXIT_CHECK = '''
        if not all(report["checks"].values()):
            raise RuntimeError("Incomplete host playback checks before player exit")
        old=ctl("apps",MUSIC)
        if len(old)!=1 or old[0]["pid"]!=music_start:
            raise RuntimeError("Music process changed")
        state=read("exit-fixture")
        if state.get("title") not in titles:
            raise RuntimeError("Unexpected track on exit")
        if state.get("state")!="playing":
            script('tell application id "com.apple.Music" to play')
        for _ in range(30):
            current=read("playing-before-exit")
            if current.get("state")=="playing" and current.get("title") in titles and node(host,"id","nearpane-lyrics-card"):
                break
            time.sleep(.3)
        else:
            raise RuntimeError("No visible playback before Music quit")
        if not view("visible-exit-track",current["title"]):
            raise RuntimeError("Playback title not visible before quit")
        if [row["pid"] for row in ctl("apps",MUSIC)] != [music_start]:
            raise RuntimeError("Cannot attest player identity before exit")
        # Music's notification offer exposes Not Now as AXStaticText on macOS 26.
        for caption in ("Not Now","暂不","以后再说"):
            if node(music_start,"text",caption).get("role") not in ("AXButton","AXStaticText"):
                continue
            if len(ctl("apps",MUSIC))!=1 or ctl("apps",MUSIC)[0]["pid"]!=music_start:
                raise RuntimeError("Player identity changed before deferring notifications")
            script('tell application id "com.apple.Music" to activate')
            time.sleep(.4)
            dump(music_start,"notification-offer")
            clicked=press(music_start,"text",caption,mouse_required=True)
            time.sleep(.5)
            emit("defer-notifications",posted=clicked,remaining=bool(node(music_start,"text",caption)))
            dump(music_start,"notification-result")
            break
        if not node(host,"id","nearpane-lyrics-card") or not node(host,"id","nearpane-domain-com.holdsnow.nearpane.memo"):
            raise RuntimeError("Cannot read host before quit")
        rc,_,_=script('tell application id "com.apple.Music" to quit')
        if rc:raise RuntimeError("Music rejected quit")
        settled=0
        for _ in range(45):
            running=command(["/bin/ps","-p",str(music_start),"-o","comm="]).returncode==0
            readable=node(host,"id","nearpane-domain-com.holdsnow.nearpane.memo")
            absent=not node(host,"id","nearpane-lyrics-card")
            processes=ctl("apps",MUSIC)
            if _ in (0,4,15,44):
                emit("exit-probe",pidRunning=running,hostReadable=bool(readable),cardAbsent=absent,players=processes)
            if not running and readable and absent and processes==[]:
                settled+=1
                if settled==4:break
            else:settled=0
            time.sleep(.25)
        if settled<4 and running:dump(music_start,"exit-blocker")
        if settled<4:raise RuntimeError("Player exit or card withdrawal not independently confirmed")
        report["checks"]["ordinaryPlayerExitWithdrawsCard"]=True
        emit("ordinary-player-exit-card-withdrawn",observations=settled)
'''


def run(case,u):
    case.prepare()
    qa=Path("qa").resolve()
    revision="86279b36806c84053492d826c0e4d54605da767b"
    u.require(subprocess.check_output(["git","-C",qa,"rev-parse","HEAD"],text=True).strip()==revision,
              "Wrong music observer")
    patch=Path(__file__).resolve().parent/"reader-022.patch"
    subprocess.run(["git","-C",qa,"apply","--check",patch],check=True)
    subprocess.run(["git","-C",qa,"apply",patch],check=True)
    player=qa/"audit/music_use.py"
    script=player.read_text()
    key='        report["status"]="COMPLETED"'
    u.require(script.count(key)==1 and script.count("os.kill(music_start,15)")==1,"Unexpected observer source")
    # Never signal Music on a failed attempt. The disposable VM owns its session.
    script=script.replace(key,EXIT_CHECK+key).replace("os.kill(music_start,15)","pass")
    compile(script,str(player),"exec")
    player.write_text(script)
    case.receipt.update(auditObserver=revision,observerSHA=u.digest(player))
    case.save()
    exit_only=os.environ.get("SIGNED_SUITE")=="signed-player-exit"
    ocr=case.work/"ocr"
    if not exit_only:
        subprocess.run([sys.executable,qa/"audit/prepare_lyric_ocr.py","--binary",ocr,"--output",
                    case.output.resolve()/"ocr"],check=True,timeout=180)
    case.baseline_profile=case.launch("music-host",require_window=True)
    case.verify_installed_signatures(case.baseline_profile)
    case.passed("signedHostAndBundledMusicModule")
    out=case.output.resolve()/"music"
    env=dict(os.environ,NP_TEST_LYRIC_RANGE="1",NP_TEST_LYRIC_EDGE="1",NP_LYRIC_OCR_BINARY=str(ocr))
    subprocess.run([sys.executable,player,case.app,out,"--expected-source",case.args.expected_source,
                    "--version","0.0.23","--build","147",*([] if exit_only else ["--lyrics"])],env=env,check=True,timeout=470)
    receipt=out/"receipt.json"
    evidence=json.loads(receipt.read_bytes())
    u.require(evidence["status"]=="COMPLETED" and evidence["host"]["pid"]==case.active_identity["pid"]
              and evidence["host"]["executableSHA256"]==case.receipt["executableSHA256"] and
              evidence["checks"].get("ordinaryPlayerExitWithdrawsCard") and all(evidence["checks"].values()),
              "Music observations not bound to candidate")
    if exit_only:
        u.require(all(evidence["checks"].get(k) for k in ("hostObservedBothTracks","realPlayerTrackTransition","hostPauseAndAutoHide","playerResumeAndAutoReturn","ordinaryPlayerExitWithdrawsCard")), "Missing player checks")
        case.passed("signedNativePlayerTransportAndExitOnly",results=evidence["checks"],receiptSHA=u.digest(receipt))
        case.terminate("music-host-exit")
        case.receipt["status"]="PASS_SCOPED_PLAYER_EXIT"
        return
    subprocess.run([sys.executable,"-I",patch.parent/"verify-lyric-selection.py",receipt],check=True)
    case.passed("signedNativePlayerTransportSelectionAndExit",results=evidence["checks"],receiptSHA=u.digest(receipt))
    case.terminate("music-host-exit")
    case.receipt["status"]="PASS_SCOPED_MUSIC"
