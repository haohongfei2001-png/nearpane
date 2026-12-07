"""A real linked-package Music diagnostic. Only called after normal transport and current track are verified."""
import json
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
    try:
        rc,_,err=script('tell application id "com.apple.Music" to pause')
        require(rc==0,"Could not pause the actual player: "+err[:160])
        rc,_,err=script('tell application id "com.apple.Music" to set player position to 50.6')
        require(rc==0,"Could not set the actual music source position: "+err[:160])
        initial=read("before-long-lyrics");result["musicBefore"]=initial
        require(initial.get("state")=="paused" and title in (initial.get("title") or "") and abs(float(initial["seconds"])-50.6)<1,"Incorrect song, paused state, or intended position.")
        lyrics=tmp/"Original-patrol-lines.lrc"
        lyrics.write_text("\n".join(f"[{i//60:02d}:{i%60:02d}.00]PATROL LINE {i:02d}" for i in range(80))+"\n")
        command(["open",app]);ctl("activate",host);time.sleep(.7)
        press(host,"id","main-nav-modules")
        press(host,"id","module-open-com.holdsnow.nearpane.lyrictile")
        triggered=press(host,"id","nearpane-lyrics-import")
        require(triggered or wait(lambda:node(host,"role","AXSheet"),1),"Cannot reach the live song's import action.")
        time.sleep(.8)
        command(["/usr/sbin/screencapture","-x",out/"long-lyrics-open-panel.png"])
        # Only interact with the foreground native open chooser; both representations occur on macOS.
        hosts=[host]+[p["pid"] for p in ctl("apps","com.apple.appkit.xpc.openAndSavePanelService")]
        def chooser():
            return any(node(pid,"text","Import lyrics") or node(pid,"text","导入歌词") or node(pid,"role","AXSheet") or node(pid,"text","Cancel") or node(pid,"text","取消") for pid in hosts)
        require(chooser(),"The expected native file picker was not visible.")
        keyboard("folder");time.sleep(.45);keyboard("text",str(lyrics));time.sleep(.4);keyboard("return");time.sleep(.65)
        if not node(host,"id","nearpane-lyrics-full") and chooser(): keyboard("return");time.sleep(.65)
        require(wait(lambda:node(host,"id","nearpane-lyrics-full"),7),"The long local lyric did not produce an enabled management route.")
        require(press(host,"id","nearpane-lyrics-full"),"Cannot open complete lyrics through the host.")
        time.sleep(.45); first=evidence("lyrics-first-paused")
        def current_button():
            return node(host,"text","回到当前句") or node(host,"text","Current line")
        button=wait(current_button)
        require(button and button.get("role")=="AXButton","The current-line button was not found.")
        name="回到当前句" if node(host,"text","回到当前句") else "Current line"
        press(host,"text",name);time.sleep(.4); after=evidence("lyrics-after-return")
        # A genuine scroll followed by the same button action provides a separate control.
        bounds=node(host,"id","nearpane-main-window").get("frame")
        if bounds:
            x,y,w,h=bounds;px=round(x+w*.55);py=round(y+h*.55)
            hit=ctl("point",px,py)
            if hit.get("pid")==host:
                ctl("wheel",px,py,-6);time.sleep(.4)
                evidence("lyrics-after-wheel")
                press(host,"text",name);time.sleep(.4);result["controlRows"]=evidence("lyrics-after-wheel-return")
        result["firstRows"],result["afterReturnRows"]=first,after
        result["musicAfter"]=read("after-long-lyrics")
        result["status"]="OBSERVED" if first and after else "INCONCLUSIVE"
    except (OSError,TypeError,KeyError,RuntimeError,ValueError,TimeoutError,subprocess.SubprocessError) as e:
        result["reason"]=str(e)
    emit("fullLyrics-outcome",**result)
