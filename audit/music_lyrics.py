"""A real linked-package Music diagnostic. Only called after normal transport and current track are verified."""
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
import time


def exercise(*, host, mpid, title, app, tmp, out, ctl, node, press, script, read, command, emit, report):
    result={"status":"BLOCKED","scope":"Current real Apple Music local track. Genuine file-panel selection and native complete-lyrics reader."}
    report["fullLyrics"]=result
    def require(ok,why):
        if not ok:raise RuntimeError(why)
    def paused_at(state, seconds):
        try:
            return (state.get("exit") == 0 and state.get("state") == "paused"
                    and state.get("title") == title
                    and abs(float(state["seconds"]) - seconds) < 1)
        except (KeyError, TypeError, ValueError):
            return False
    def wait(fn,limit=5):
        end=time.monotonic()+limit
        while time.monotonic()<end:
            v=fn()
            if v:return v
            time.sleep(.2)
    def read_screen_text(name, image):
        # Preparation compiles the unchanged Vision source once. Every actual
        # image still has the original 35-second execution budget.
        binary = os.environ.get("NP_LYRIC_OCR_BINARY", "")
        require(binary and Path(binary).is_file(), "Prepared native OCR binary is unavailable")
        result.setdefault("ocrTool", {
            "binarySHA256": hashlib.sha256(Path(binary).read_bytes()).hexdigest(),
            "sourceSHA256": hashlib.sha256(Path(__file__).with_name("lyric_lines.swift").read_bytes()).hexdigest(),
        })
        started = time.monotonic()
        timed_out = False
        try:
            reply = command([binary, image], timeout=35)
            code, stdout, stderr = reply.returncode, reply.stdout, reply.stderr
        except subprocess.TimeoutExpired as exc:
            code, stdout, stderr = 124, exc.stdout or b"", exc.stderr or b""
            timed_out = True
        (out/(name+"-ocr-stdout.json")).write_bytes(stdout)
        (out/(name+"-ocr-stderr.txt")).write_bytes(stderr)
        emit("lyric-ocr", snapshot=name, exit=code, timedOut=timed_out,
             seconds=round(time.monotonic()-started, 3), budgetSeconds=35)
        require(code == 0, "Native OCR failed for " + name + "; see retained stdout/stderr")
        readings = json.loads(stdout)
        require(isinstance(readings, list), "Native OCR returned a non-list observation")
        (out/(name+"-screen-text.json")).write_text(json.dumps(readings, ensure_ascii=False))
        return readings
    def evidence(name):
        frame=node(host,"id","nearpane-main-window")
        rows=ctl("subtree",host,"nearpane-main-window")
        (out/(name+"-ax.json")).write_text(json.dumps(rows,ensure_ascii=False))
        im=out/(name+".png"); command(["/usr/sbin/screencapture","-x",im])
        # Public Vision OCR reads actual rendered pixels, separately from offscreen AX descendants.
        readings=read_screen_text(name, im)
        display=ctl("display")
        if not frame.get("frame") or not display.get("width"):
            return []
        x,y,w,h=frame["frame"]
        # Score only the management window's lyric rows, excluding the separate edge panel
        # that may legitimately show the currently playing line while the full reader does not.
        cues=[s["text"] for s in readings if isinstance(s,dict) and "PATROL LINE" in s["text"].upper()
             and x+.15*w<s["cx"]*display["width"]<x+.72*w and y+.18*h<s["cy"]*display["height"]<y+h]
        emit("fullLyrics-viewport",snapshot=name,hostFrame=frame.get("frame"),visibleCueRows=cues[:24],ocrExit=0)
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
        initial=read("before-long-lyrics")
        if initial.get("title")==title and not paused_at(initial,50.6):
            result["firstPositionAttempt"]=initial
            rc,_,err=script('tell application id "com.apple.Music"\nplay\ndelay 0.35\nset player position to 50.2\ndelay 0.25\npause\nend tell')
            require(rc==0,"Cannot prepare timed playback: "+err[:160])
            initial=read("before-long-lyrics-after-playing-seek")
        result["musicBefore"]=initial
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
        def cue_hit(hit, cue):
            # OCR supplies the visible cue position. The continuous reader exposes one text area.
            return hit.get("pid") == host and any(
                row.get("id") == "lyrics-full-text" or cue in
                (row.get("value"), row.get("title"), row.get("description"))
                for row in hit.get("ancestors", [])
            )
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
                if not cue_hit(hit, text):continue
                if not ctl("contextclick",px,py).get("posted"):continue
                time.sleep(.45)
                im=out/"lyrics-contextmenu.png";command(["/usr/sbin/screencapture","-x",im])
                read_screen_text("lyrics-contextmenu", im)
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
        result["checks"]["seekPreservesPause"]=result["lineSeek"]["status"]=="OBSERVED" and paused_at(result["musicAfter"],result["lineSeek"]["targetSeconds"])
        # Compare the real selection with the pasteboard, including where two lines meet.
        # All text here comes from this runner's synthetic local track. Never export other clipboard contents.
        if bounds and ctl("front").get("pid")==host:
            try:
                evidence("lyrics-copy-before")
                display=ctl("display")
                rows=[]
                for word in json.loads((out/"lyrics-copy-before-screen-text.json").read_text()):
                    text=word["text"].strip()
                    m=re.fullmatch(r"PATROL\s+LINE\s+(\d{2})",text,re.I)
                    if not m:continue
                    pt=[round(word["cx"]*display["width"]),round(word["cy"]*display["height"])]
                    if not (x+.15*w<pt[0]<x+.70*w and y+.29*h<pt[1]<y+.78*h):continue
                    hit=ctl("rowhit",*pt,text)
                    if cue_hit(hit, text):
                        rows.append((int(m[1]),pt,hit))
                rows.sort(key=lambda r:r[1][1])
                pair=next(((a,b) for a,b in zip(rows,rows[1:]) if b[0]==a[0]+1),None)
                if not pair:raise RuntimeError("Two adjacent cues with OCR and system hits unavailable")
                a,b=pair
                emit("lyrics-copy-points",first=a,last=b)
                require(ctl("front").get("pid")==host,"No foreground reader")
                subprocess.run(["pbcopy"],input=b"np-lyric-copy-control",check=True)
                posted=ctl("drag",*a[1],*b[1]).get("posted")
                emit("lyrics-copy-drag",posted=posted)
                time.sleep(.5)
                command(["/usr/sbin/screencapture","-x",out/"lyrics-copy-selection.png"])
                require(posted and ctl("front").get("pid")==host,"Selection unavailable")
                subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "c" using command down'],check=True,timeout=6)
                time.sleep(.4)
                clip=subprocess.check_output(["pbpaste"],timeout=5).decode("utf-8","replace")
                owned=bool(re.fullmatch(r"[PATROLINE0-9\s]{1,90}",clip)) and clip in ("PATROL LINE %02d\nPATROL LINE %02d"%(a[0],b[0]))
                result["copyAcrossRows"]={"cues":[a[0],b[0]],"copied":clip if owned else None,
                    "unchanged":clip=="np-lyric-copy-control","length":len(clip),
                    "music":read("after-lyric-multiline-copy")}
                emit("lyrics-copy-result",**result["copyAcrossRows"])
                fresh=ctl("rowhit",*a[1],"PATROL LINE %02d"%a[0])
                if cue_hit(fresh, "PATROL LINE %02d"%a[0]):
                    ctl("click",*a[1])
                    time.sleep(.5)
                    emit("lyrics-copy-clear",hit=fresh,music=read("after-deselect"))
                if __import__("os").environ.get("NP_TEST_LYRIC_RANGE")=="1":
                    def verified_point(cue,offset):
                        name="PATROL LINE %02d"%cue[0]
                        pt=[cue[1][0]+offset,cue[1][1]]
                        ctl("hover",*pt)
                        hit=ctl("rowhit",*pt,name)
                        matched=cue_hit(hit, name)
                        emit("range-point",name=name,point=pt,matched=matched,hit=hit)
                        require(matched,"Cannot verify synthetic lyric at endpoint")
                        return pt
                    def copy_range(label,first,last):
                        # Explicitly clear any selection outside the drag start and verify both glyphs again.
                        ctl("click",*verified_point(first,0))
                        time.sleep(.35)
                        rev=first[0]>last[0]
                        start=verified_point(first,48 if rev else -48)
                        stop=verified_point(last,-48 if rev else 48)
                        require(ctl("front").get("pid")==host,"Focus changed")
                        subprocess.run(["pbcopy"],input=b"np-lyric-copy-control",check=True)
                        posted=ctl("drag",*start,*stop).get("posted")
                        time.sleep(.4)
                        command(["/usr/sbin/screencapture","-x",out/(label+".png")])
                        require(posted and ctl("front").get("pid")==host,"Drag not verified")
                        subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "c" using command down'],check=True,timeout=6)
                        time.sleep(.45)
                        clip=subprocess.check_output(["pbpaste"],timeout=5).decode("utf-8","replace")
                        emit("range-result",trial=label,start=start,stop=stop,posted=posted,
                             copied=clip if clip and clip in ("PATROL LINE %02d\nPATROL LINE %02d"%(a[0],b[0])) else None,
                             unchanged=clip=="np-lyric-copy-control",length=len(clip),music=read(label))
                    for label,first,last in [("single-a",a,a),("single-b",b,b),("forward",a,b),("backward",b,a),("forward-repeat",a,b),("last-line-reselect",b,b)]:
                        try:copy_range(label,first,last)
                        except Exception as exc:emit("range-partial",trial=label,why=str(exc)[:150])
                    ctl("click",*verified_point(b,0))
                    time.sleep(.5)
                    command(["/usr/sbin/screencapture","-x",out/"after-final-click.png"])
                    if __import__("os").environ.get("NP_TEST_LYRIC_EDGE")=="1":
                        directions=("up",) if __import__("os").environ.get("NP_LYRIC_EDGE_UP_ONLY")=="1" else ("down","up")
                        for direction in directions:
                            try:
                                require(click_control("lyrics-current-line"),"Return button unavailable")
                                time.sleep(.45)
                                prefix="lyrics-edge-"+direction
                                before=evidence(prefix+"-before")
                                seen=[int(m[1]) for line in before if (m:=re.fullmatch(r"PATROL LINE (\d+)",line,re.I))]
                                require(len(seen)>=5,"Initial rendered range unavailable")
                                cue=sorted(seen)[len(seen)//2]
                                words=json.loads((out/(prefix+"-before-screen-text.json")).read_text())
                                word=next(wd for wd in words if wd["text"].strip().upper()==f"PATROL LINE {cue:02d}" and x+.15*w<wd["cx"]*display["width"]<x+.70*w)
                                center=[round(word["cx"]*display["width"]),round(word["cy"]*display["height"])]
                                require(ctl("click",*verified_point((cue,center),0)).get("posted"),"Cannot collapse the previous selection")
                                time.sleep(.45)
                                current=node(host,"id","lyrics-full-text")
                                selection=current.get("selectionRange")
                                emit("edge-begin-selection",direction=direction,range=selection)
                                require(selection and selection[1]==0,"A prior selection is active or cannot be read")
                                command(["/usr/sbin/screencapture","-x",out/(prefix+"-clear.png")])
                                start=verified_point((cue,center),-30 if direction=="down" else 30)
                                hit=ctl("rowhit",*start,"lyrics-full-text")
                                area=next(row["frame"] for row in hit["ancestors"] if row.get("role")=="AXScrollArea")
                                top=area[1]
                                bottom=top+area[3]
                                stop=[start[0],round(bottom+9 if direction=="down" else top-9)]
                                require(0<stop[1]<display["height"] and ctl("front").get("pid")==host,"Edge unavailable")
                                subprocess.run(["pbcopy"],input=b"np-lyric-copy-control",check=True)
                                emit("edge-drag-start",direction=direction,point=start,end=stop,scrollFrame=area,cue=cue,visible=seen)
                                from concurrent.futures import ThreadPoolExecutor
                                with ThreadPoolExecutor(max_workers=1) as worker:
                                    future=worker.submit(ctl,"draghold",*start,*stop)
                                    time.sleep(1.7)
                                    command(["/usr/sbin/screencapture","-x",out/(prefix+"-held.png")])
                                    posted=future.result().get("posted")
                                require(posted and ctl("front").get("pid")==host,"Held drag was not posted to foreground reader")
                                subprocess.run(["osascript","-e",'tell application "System Events" to keystroke "c" using command down'],check=True,timeout=6)
                                clip=subprocess.check_output(["pbpaste"],timeout=5).decode("utf-8","replace")
                                lines="\n".join(f"PATROL LINE {i:02d}" for i in range(80))
                                owned=bool(clip) and clip in lines
                                complete=[int(n) for n in re.findall(r"PATROL LINE (\d{2})",clip)] if owned else []
                                after=evidence(prefix+"-released")
                                extended=any(n>max(seen) if direction=="down" else n<min(seen) for n in complete)
                                emit("edge-result",direction=direction,posted=posted,fixtureSubstring=owned,copied=clip if owned else None,
                                     length=len(clip),initialRange=seen,visibleAfter=after,crossedInitialRange=extended,music=read(prefix))
                            except Exception as exc:
                                emit("edge-partial",direction=direction,why=str(exc)[:220])
                        click_control("lyrics-current-line")
                        time.sleep(.5)
                        evidence("lyrics-edge-return")

            except Exception as exc:
                emit("lyrics-copy-partial",reason=str(exc)[:200])
        # One distinct full-window case: close the real sidebar content, then
        # allow the real player to advance beyond the initial reader viewport.
        # Music.play is an independent stimulus, never credited as host control.
        full={"status":"BLOCKED","scope":"Real playback while only the full-lyrics management page is visible."}
        result["fullWindowPlayback"]=full
        result["checks"]["fullWindowPlaybackWithoutSidebar"]=False
        domain="nearpane-domain-com.holdsnow.nearpane.lyrictile"
        def sidebar_state():
            button=node(host,"id",domain)
            state={"button":button,"card":node(host,"id","nearpane-lyrics-card")}
            if button.get("frame"):
                x,y,w,h=button["frame"];point=[round(x+w/2),round(y+h/2)]
                hit=ctl("rowhit",*point,"音乐板");state.update(point=point,hit=hit)
                owned=[r for r in hit.get("axOwnerWindowsAtPoint",[]) if r.get("pid")==host and r.get("frame")]
                if owned:
                    state["window"]=min(owned,key=lambda r:r["frame"][2]*r["frame"][3])
                    wx,wy,ww,wh=state["window"]["frame"]
                    controls=[]
                    identifiers={r.get("identifier","") for r in ctl("dump",host)
                                 if r.get("role")=="AXButton" and r.get("identifier","").startswith("nearpane-domain-")}
                    for identifier in identifiers:
                        control=node(host,"id",identifier)
                        if not control.get("frame"):continue
                        cx,cy,cw,ch=control["frame"]
                        if wx<=cx+cw/2<=wx+ww and wy<=cy+ch/2<=wy+wh:controls.append(control)
                    if controls:
                        top=min(c["frame"][1] for c in controls)
                        bottom=max(c["frame"][1]+c["frame"][3] for c in controls)
                        state.update(domainButtons=controls,buttonContentHeight=bottom-top)
            return state
        def only_button_board(state):
            return (bool(state.get("window")) and not state["card"]
                    and state["button"].get("role")=="AXButton"
                    and state.get("buttonContentHeight",0)>0
                    and state["window"]["frame"][3]<=state["buttonContentHeight"]+24)
        def collapsed_sidebar():
            state=sidebar_state()
            return state if only_button_board(state) else None
        def cue_numbers(rows):
            return [int(m[1]) for row in rows if (m:=re.fullmatch(r"PATROL\s+LINE\s+(\d{2})",row.strip(),re.I))]
        try:
            rc,_,err=script('tell application id "com.apple.Music"\npause\nset player position to 45.0\nend tell')
            require(rc==0,"Could not establish the full-window playback start: "+err[:160])
            require(paused_at(read("full-window-start"),45.0),"Wrong full-window start position or song.")
            full["returnMouseClick"]=click_control("lyrics-current-line")
            time.sleep(.4)
            before=sidebar_state();full["sidebarBefore"]=before
            require(before["card"] and before["button"].get("role")=="AXButton" and before.get("window"),
                    "The real sidebar music content or its window was not identified.")
            # SwiftUI's inverse AX hit can name the enclosing scroll area even
            # at the live semantic button centre. The owning WindowServer
            # window and post-click unmount are independently required.
            require(before["hit"].get("pid")==host,
                    "The sidebar close point was not owned by this candidate.")
            command(["/usr/sbin/screencapture","-x",out/"lyrics-full-window-sidebar-before.png"])
            require(ctl("click",*before["point"]).get("posted"),"The sidebar close input was not posted.")
            require(wait(lambda:not node(host,"id","nearpane-lyrics-card")),"The sidebar music content remained mounted.")
            after=wait(collapsed_sidebar)
            full["sidebarAfterClose"]=after or sidebar_state()
            require(after and before["window"]["frame"][3]>after["window"]["frame"][3]+40,
                    "The window geometry did not confirm only the compact button board remained.")
            require(current_button().get("role")=="AXButton","The full-lyrics page was no longer present.")
            full["initialRows"]=evidence("lyrics-full-window-before-play")
            initial_numbers=cue_numbers(full["initialRows"])
            require(45 in initial_numbers,"The full-window reader did not return to the paused starting line.")
            rc,_,err=script('tell application id "com.apple.Music" to play')
            full["playStimulus"]={"channel":"Apple Music scripting command; not a host-transport assertion","exit":rc}
            require(rc==0,"The actual Music playback stimulus failed: "+err[:160])
            full["musicStart"]=read("full-window-playing-start")
            require(full["musicStart"].get("state")=="playing" and full["musicStart"].get("title")==title,
                    "The intended original track did not start playing.")
            for sample in range(4):
                time.sleep(4)
                full.setdefault("progress",[]).append(read("sidebar-closed-playing-"+str(sample)))
            full["musicBeforeLiveCapture"]=read("full-window-playing-before-capture")
            live=full["musicBeforeLiveCapture"]
            require(live.get("state")=="playing" and live.get("title")==title and float(live["seconds"])>=59,
                    "The real player did not advance beyond the starting viewport.")
            # Capture before pausing: a pause publication cannot rescue a stale
            # reader and turn a missing live timer into a false pass.
            full["liveRows"]=evidence("lyrics-full-window-playing")
            live_numbers=cue_numbers(full["liveRows"])
            full["sidebarDuringPlayback"]=sidebar_state()
            full["musicAfterLiveCapture"]=read("full-window-playing-after-capture")
            full["checks"]={
                "sidebarContentUnmounted":not full["sidebarDuringPlayback"]["card"],
                "buttonBoardRetained":only_button_board(full["sidebarDuringPlayback"]),
                "liveViewportAdvanced":bool(live_numbers) and min(live_numbers)>max(initial_numbers),
                "currentPlayingLineVisible":bool(live_numbers)
                    and any(abs(n-int(float(live["seconds"])))<=1 for n in live_numbers),
                "sameTrackStillPlaying":full["musicAfterLiveCapture"].get("state")=="playing"
                    and full["musicAfterLiveCapture"].get("title")==title,
            }
            full["status"]="OBSERVED" if all(full["checks"].values()) else "INCONCLUSIVE"
            result["checks"]["fullWindowPlaybackWithoutSidebar"]=full["status"]=="OBSERVED"
        finally:
            script('tell application id "com.apple.Music" to pause')
            full["musicAfterCleanup"]=read("full-window-paused-cleanup")
            # Restore the same domain for the already-existing next/previous case.
            if not node(host,"id","nearpane-lyrics-card") and node(host,"id",domain):
                full["restoreDomainAXSuccess"]=press(host,"id",domain)
                full["sidebarRestored"]=bool(wait(lambda:node(host,"id","nearpane-lyrics-card")))
        cleanup=full["musicAfterCleanup"]
        if full["status"] in ("OBSERVED","INCONCLUSIVE"):
            full["checks"]["cleanupReturnedPaused"]=(cleanup.get("exit")==0
                and cleanup.get("state")=="paused" and cleanup.get("title")==title)
            full["status"]="OBSERVED" if all(full["checks"].values()) else "INCONCLUSIVE"
        result["checks"]["fullWindowPlaybackWithoutSidebar"]=full["status"]=="OBSERVED"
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
