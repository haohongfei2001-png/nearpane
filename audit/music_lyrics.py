"""A real linked-package Music diagnostic. Only called after normal transport and current track are verified."""
import json
import re
import subprocess
from pathlib import Path
import time


def exercise(*, host, mpid, title, app, tmp, out, ctl, node, press, script, read, command, emit, report):
    result={"status":"BLOCKED","scope":"Current real Apple Music local track. Genuine file-panel selection and native complete-lyrics reader."}
    report["fullLyrics"]=result
    def require(ok,why):
        if not ok:raise RuntimeError(why)
    def wait(fn,limit=5):
        end=time.monotonic()+limit
        while time.monotonic()<end:
            v=fn()
            if v:return v
            time.sleep(.2)
    def evidence(name):
        frame=node(host,"id","nearpane-main-window")
        rows=ctl("subtree",host,"nearpane-main-window")
        (out/(name+"-ax.json")).write_text(json.dumps(rows,ensure_ascii=False))
        im=out/(name+".png"); command(["/usr/sbin/screencapture","-x",im])
        # Public Vision OCR reads actual rendered pixels, separately from offscreen AX descendants.
        ocr=command(["/usr/bin/swift", str(Path(__file__).with_name("lyric_lines.swift")),im],timeout=35)
        readings=json.loads(ocr.stdout) if ocr.returncode==0 else []
        (out/(name+"-screen-text.json")).write_text(json.dumps(readings,ensure_ascii=False))
        display=ctl("display")
        if not frame.get("frame") or not display.get("width"):
            return []
        x,y,w,h=frame["frame"]
        # Score only the management window's lyric rows, excluding the separate edge panel
        # that may legitimately show the currently playing line while the full reader does not.
        cues=[s["text"] for s in readings if isinstance(s,dict) and "PATROL LINE" in s["text"].upper()
             and x+.15*w<s["cx"]*display["width"]<x+.72*w and y+.18*h<s["cy"]*display["height"]<y+h]
        emit("fullLyrics-viewport",snapshot=name,hostFrame=frame.get("frame"),visibleCueRows=cues[:24],ocrExit=ocr.returncode)
        return cues
    def keyboard(kind,*args):
        foreground=ctl("front")
        require(foreground.get("pid")==host or "openandsave" in str(foreground.get("bundle","")).lower(),"The file panel is not the foreground input recipient.")
        require(ctl("keyboard",foreground["pid"],kind,*args).get("posted"),"Keyboard event did not reach the expected foreground application.")
    def click_control(identifier):
        control=node(host,"id",identifier)
        if not control.get("frame"):return False
        x,y,w,h=control["frame"]
        point=[round(x+w/2),round(y+h/2)]
        hit=ctl("rowhit",*point,identifier)
        for attempt in range(4):
            if hit.get("rc")==0 or hit.get("pid",-1)>0:break
            emit("lyrics-unresolved-point",target=identifier,attempt=attempt,point=point,hit=hit)
            ctl("hover",*point)
            time.sleep(.25)
            hit=ctl("rowhit",*point,identifier)
        matched=hit.get("pid")==host and any(row.get("id")==identifier for row in hit.get("ancestors",[]))
        posted=matched and ctl("click",*point).get("posted") is True
        emit("lyrics-mouse-hit",target=identifier,point=point,hit=hit,posted=posted)
        return posted
    created_lyrics=None
    try:
        rc,_,err=script('tell application id "com.apple.Music" to pause')
        require(rc==0,"Could not pause the actual player: "+err[:160])
        rc,_,err=script('tell application id "com.apple.Music" to set player position to 50.6')
        require(rc==0,"Could not set the actual music source position: "+err[:160])
        initial=read("before-long-lyrics");result["musicBefore"]=initial
        require(initial.get("state")=="paused" and title in (initial.get("title") or "") and abs(float(initial["seconds"])-50.6)<1,"Incorrect song, paused state, or intended position.")
        documents=Path.home()/"Documents"
        documents.mkdir(exist_ok=True)
        lyrics=documents/(title+"-Original-patrol-lines.lrc")
        with lyrics.open("x") as original:
            created_lyrics=lyrics
            original.write("\n".join(f"[{i//60:02d}:{i%60:02d}.00]PATROL LINE {i:02d}" for i in range(80))+"\n")
        command(["open",app]);ctl("activate",host);time.sleep(.7)
        guide="product-permission-guidance-close"
        if node(host,"id",guide):
            require(press(host,"id",guide) and wait(lambda:not node(host,"id",guide),3),"The first-use permission guide still covers the management page.")
        press(host,"id","main-nav-modules")
        press(host,"id","module-open-com.holdsnow.nearpane.lyrictile")
        wait(lambda:node(host,"id","lyrics-empty-import") or node(host,"id","archive-lyrics-settings") or node(host,"id","nearpane-lyrics-import"),5)
        if node(host,"id","lyrics-empty-import"):
            require(click_control("lyrics-empty-import"),"Empty reader import was not hit by the mouse.")
        else:
            if not node(host,"id","nearpane-lyrics-import"):
                require(click_control("archive-lyrics-settings"),"Cannot hit the reader's settings entry.")
                require(wait(lambda:node(host,"id","nearpane-lyrics-import"),5),"Import did not appear in settings.")
            require(click_control("nearpane-lyrics-import"),"The import button was not hit by the mouse.")
        time.sleep(.8)
        command(["/usr/sbin/screencapture","-x",out/"long-lyrics-open-panel.png"])
        # Only interact with the foreground native open chooser; both representations occur on macOS.
        hosts=[host]+[p["pid"] for p in ctl("apps","com.apple.appkit.xpc.openAndSavePanelService")]
        def chooser():
            return any(node(pid,"text","Import lyrics") or node(pid,"text","导入歌词") or node(pid,"role","AXSheet") or node(pid,"text","Cancel") or node(pid,"text","取消") for pid in hosts)
        require(wait(chooser,4),"The expected native file picker was not visible.")
        def panel_processes():
            return [host]+[p["pid"] for p in ctl("apps","com.apple.appkit.xpc.openAndSavePanelService")]
        def live_control(captions,acceptable=None):
            for pid in panel_processes():
                for caption in captions:
                    found=node(pid,"text",caption)
                    if found.get("frame") and (acceptable is None or found.get("role") in acceptable):
                        x,y,w,h=found["frame"];point=[round(x+w*.5),round(y+h*.5)]
                        hit=ctl("point",*point)
                        if hit.get("pid") in panel_processes() and any(hit.get(k) in captions for k in ("title","description","value")):
                            return pid,found,point
        candidate=wait(lambda:live_control((lyrics.name,lyrics.stem)),2)
        if not candidate:
            # The chooser normally opens in Documents on a fresh VM. When it remembered another
            # folder, navigate with its own sidebar and check that the real fixture becomes visible.
            location=live_control(("Documents","文稿","文件"))
            if location:
                ctl("click",*location[2]);time.sleep(.6)
                candidate=wait(lambda:live_control((lyrics.name,lyrics.stem)),2)
        if candidate:
            ctl("click",*candidate[2]);time.sleep(.35)
            submit=live_control(("Import lyrics","导入歌词","Open","打开"),("AXButton",))
            if submit:
                emit("fullLyrics-open-visible-file",row=candidate[1],button=submit[1])
                ctl("click",*submit[2])
            else:keyboard("return")
            time.sleep(.65)
        else:
            # macOS event Unicode payloads are bounded. Paste this one local synthetic path through
            # the panel's standard Go-to-Folder editor and observe each true dialog independently.
            keyboard("folder");time.sleep(.45)
            foreground=ctl("front")
            require(ctl("keyboard",foreground["pid"],"pastepath",str(lyrics)).get("posted"),"The fixture path could not be entered in Go to Folder.")
            time.sleep(.5);command(["/usr/sbin/screencapture","-x",out/"long-lyrics-go-to-path.png"])
            keyboard("return");time.sleep(.7)
            submit=live_control(("Import lyrics","导入歌词","Open","打开"),("AXButton",))
            if submit:ctl("click",*submit[2]);time.sleep(.5)
            elif chooser() and not node(host,"id","lyrics-current-line"):keyboard("return");time.sleep(.55)
        command(["/usr/sbin/screencapture","-x",out/"long-lyrics-after-submit.png"])
        require(wait(lambda:node(host,"id","lyrics-current-line") or node(host,"id","nearpane-lyrics-full"),7),"No reader or full-lyrics route after submitting the file panel.")
        if not node(host,"id","lyrics-current-line"):
            require(click_control("nearpane-lyrics-full"),"The full-lyrics entry was not hit by the mouse.")
        require(wait(lambda:node(host,"id","lyrics-current-line"),5),"Timed lyrics were not present in the reader.")
        time.sleep(.45); first=evidence("lyrics-first-paused")
        def current_button():
            return node(host,"text","回到当前句") or node(host,"text","Current line")
        button=wait(current_button)
        require(button and button.get("role")=="AXButton","The current-line button was not found.")
        name="回到当前句" if node(host,"text","回到当前句") else "Current line"
        require(click_control("lyrics-current-line"),"Current-line button was not hit.");time.sleep(.4); after=evidence("lyrics-after-return")
        # A genuine scroll followed by the same button action provides a separate control.
        bounds=node(host,"id","nearpane-main-window").get("frame")
        if bounds:
            x,y,w,h=bounds;px=round(x+w*.55);py=round(y+h*.55)
            hit=ctl("point",px,py)
            if hit.get("pid")==host:
                for _ in range(5):
                    if not ctl("wheel",px,py,-6).get("posted"):
                        raise RuntimeError("Scroll was not delivered to the reader.")
                    time.sleep(.17)
                time.sleep(.4)
                result["scrolledRows"]=evidence("lyrics-after-wheel")
                require(click_control("lyrics-current-line"),"Current-line button was not hit.");time.sleep(.4);result["controlRows"]=evidence("lyrics-after-wheel-return")
        result["firstRows"],result["afterReturnRows"]=first,after
        result["musicAfterNavigation"]=read("after-paused-lyrics-navigation")
        def has_current(rows):
            return any(re.search(r"\bPATROL\s+LINE\s+50\b", row, re.I) for row in rows)
        result["checks"]={
            "pausedCurrentLineOnOpen":has_current(first),
            "pausedCurrentLineAfterReturn":has_current(after),
            "pausedCurrentLineAfterScrollReturn":bool(result.get("scrolledRows")) and not has_current(result["scrolledRows"]) and has_current(result.get("controlRows",[])),
            "navigationPreservesPausedPosition":result["musicAfterNavigation"].get("state")=="paused"
                and result["musicAfterNavigation"].get("title")==title
                and abs(float(result["musicAfterNavigation"].get("seconds") or -1)-50.6)<1,
        }
        result["lineSeek"]={"status":"BLOCKED","reason":"No separately timed visible lyric and native menu action were reached."}
        # Right-click the rendered, named body text only when both live AX and OCR identify it.
        paragraphs="lyrics-after-wheel-return" if (out/"lyrics-after-wheel-return-screen-text.json").exists() else "lyrics-after-return"
        file=out/(paragraphs+"-screen-text.json")
        if file.exists() and bounds:
            display=ctl("display");x,y,w,h=bounds
            for word in json.loads(file.read_text()):
                text=word.get("text","")
                match=re.fullmatch(r"PATROL\s+LINE\s+(\d{2})",text.strip(),re.I)
                # Seeking a different timestamp excludes an unchanged player position as a false positive.
                if not match or abs(int(match[1])-50)<2:continue
                target_seconds=int(match[1])
                px=round(word["cx"]*display["width"]);py=round(word["cy"]*display["height"])
                if "PATROL LINE" not in text.upper() or not(x+.15*w<px<x+.70*w and y+.29*h<py<y+.78*h):continue
                hit=ctl("rowhit",px,py,text)
                if hit.get("pid")!=host or not any(text in (r.get("value"),r.get("title"),r.get("description")) for r in hit.get("ancestors",[])):continue
                if not ctl("contextclick",px,py).get("posted"):continue
                time.sleep(.45)
                im=out/"lyrics-contextmenu.png";command(["/usr/sbin/screencapture","-x",im])
                menu=command(["/usr/bin/swift",str(Path(__file__).with_name("lyric_lines.swift")),im],timeout=35)
                if menu.returncode==0:(out/"lyrics-contextmenu-screen-text.json").write_bytes(menu.stdout)
                (out/"lyrics-contextmenu-ax.json").write_text(json.dumps(ctl("dump",host),ensure_ascii=False))
                result["contextMenu"]={"target":text,"point":[px,py],"sourceHit":hit}
                item=node(host,"id","lyrics-play-from-line") or node(host,"text","从这一句播放") or node(host,"text","Play from this line")
                seek={"status":"BLOCKED","targetSeconds":target_seconds,"menu":item,"dispatched":False}
                result["lineSeek"]=seek
                if item.get("role")=="AXMenuItem" and item.get("frame"):
                    mx,my,mw,mh=item["frame"];point=[round(mx+mw*.5),round(my+mh*.5)]
                    menu_hit=ctl("point",*point);seek["hit"]=menu_hit
                    if menu_hit.get("pid")==host and any(menu_hit.get(k) in ("跳到这一句","Jump to this line","从这一句播放","Play from this line") for k in ("title","description","value")):
                        seek["dispatched"]=ctl("click",*point).get("posted") is True
                        if seek["dispatched"]:
                            for attempt in range(5):
                                time.sleep(.2)
                                actual=read("after-lyric-line-seek")
                                seek["musicReadback"]=actual
                                if actual.get("title")==title and actual.get("state") in ("paused","playing") and abs(float(actual.get("seconds") or -1)-target_seconds)<1:
                                    seek["status"]="OBSERVED";break
                            if seek["status"]!="OBSERVED":seek["status"]="INCONCLUSIVE"
                if ctl("front").get("pid")==host:ctl("keyboard",host,"escape")
                break
        result["musicAfter"]=read("after-long-lyrics")
        result["checks"]["nativeLyricLineSeek"]=result["lineSeek"]["status"]=="OBSERVED"
        result["status"]="OBSERVED" if all(result["checks"].values()) else "INCONCLUSIVE"
    except (OSError,TypeError,KeyError,RuntimeError,ValueError,TimeoutError,subprocess.SubprocessError) as e:
        result["reason"]=str(e)
        command(["/usr/sbin/screencapture","-x",out/"long-lyrics-blocked.png"])
        (out/"long-lyrics-blocked-ax.json").write_text(json.dumps(ctl("dump",host),ensure_ascii=False))
    finally:
        if created_lyrics:created_lyrics.unlink(missing_ok=True)
    emit("fullLyrics-outcome",**result)


def exercise_queue(*, titles, host, ctl, node, press, script, read, emit, shot, report):
    """A real Apple Music playlist with only the two just-created tracks, then actual Nearpane transport buttons."""
    key=titles[0].removeprefix("NP-A-")
    playlist="NP local playlist "+key
    result={"status":"BLOCKED","playlist":playlist}
    report["hostQueueTransport"]=result
    # Both filenames are generated from a UUID and both were already opened by Music on this disposable runner.
    setup=f'''tell application id "com.apple.Music"
set p to make new user playlist with properties {{name:"{playlist}"}}
duplicate (first file track of library playlist 1 whose name is "{titles[0]}") to p
duplicate (first file track of library playlist 1 whose name is "{titles[1]}") to p
set shuffle enabled to false
play p
return name of tracks of p
end tell'''
    rc,order,err=script(setup)
    result.update(setupExit=rc,order=order,error=err[:250])
    if rc==0:
        a=read("queue-start")
        if a.get("state")=="playing" and a.get("title")==titles[0] and titles[0] in order and titles[1] in order:
            card=node(host,"id","nearpane-lyrics-card")
            if card.get("frame"):
                x,y,w,h=card["frame"];ctl("hover",round(x+w/2),round(y+h/2));time.sleep(.3)
            result["buttons"]=[]
            for control,wanted in (("forward.end.fill",titles[1]),("backward.end.fill",titles[0])):
                exists=ctl("inside",host,"nearpane-lyrics-card","id",control)
                dispatched=bool(exists and exists.get("role")=="AXButton" and press(host,"id",control))
                item={"control":control,"target":wanted,"dispatched":dispatched}
                if dispatched:
                    for attempt in range(4):
                        time.sleep(.23)
                        state=read("host-queue-"+control)
                        item.update(state=state.get("state"),title=state.get("title"),confirmed=state.get("state")=="playing" and state.get("title")==wanted)
                        if item["confirmed"]:break
                result["buttons"].append(item);shot("host-queue-"+control)
                if not item.get("confirmed"):break
            result["status"]="OBSERVED" if len(result["buttons"])==2 and all(r.get("confirmed") for r in result["buttons"]) else "INCONCLUSIVE"
    emit("host-queue-outcome",**result)
