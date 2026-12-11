#!/usr/bin/env python3
"""Disposable macOS runner only. Exercise the candidate production file board against a local browser draft."""
import argparse
import hashlib
import http.server
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid

FILE_ID = "com.holdsnow.nearpane.files"
PAGE = b'''<!doctype html><html lang="en"><meta charset="utf-8"><title>Nearpane audit receiver</title>
<style>body{margin:0;font:16px sans-serif}textarea{width:90%;height:75px}input{display:block;width:94%;height:200px;background:#dfefe7}</style>
<textarea aria-label="Nearpane audit draft">Existing synthetic draft, preserved.</textarea>
<input type="file" multiple aria-label="Nearpane audit attachments"><p id="status">No attachments received</p>
<script>const draft=document.querySelector('textarea'), field=document.querySelector('input');
const emit=x=>fetch('/receipt',{method:'POST',body:JSON.stringify(x)});
async function publish(files,method,event){for(const f of files){
 const b=await f.arrayBuffer(),h=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b))).map(x=>x.toString(16).padStart(2,'0')).join('');
 await emit({name:f.name,size:f.size,sha256:h,draft:draft.value,method,trusted:event.isTrusted});
 document.querySelector('#status').textContent='Received '+f.name;}}
field.addEventListener('change',e=>publish(field.files,'input-change',e));
let previousDrag='';
for(const kind of ['dragenter','dragover','drop','dragleave'])document.addEventListener(kind,e=>{
 const label=e.target===field?'field':(e.target===draft?'draft':'other'), tag=kind+' '+label;
 if(tag!==previousDrag){previousDrag=tag;emit({drag:kind,hitTarget:label,client:[e.clientX,e.clientY],
 types:Array.from(e.dataTransfer.types),fileCount:e.dataTransfer.files.length,trusted:e.isTrusted});}
 if(kind==='dragover')e.preventDefault();
});
document.addEventListener('drop',e=>{e.preventDefault();publish(e.dataTransfer.files,'drop',e)});
document.addEventListener('mousemove',e=>{
 const hit=e.target===draft?'draft':(e.target===field?'field':'other');
 emit({hit,client:[e.clientX,e.clientY],trusted:e.isTrusted});
});
function screenBox(el) {
 const r=el.getBoundingClientRect(),border=(outerWidth-innerWidth)/2;
 return {center:[screenX+border+r.x+r.width/2,screenY+outerHeight-innerHeight-border+r.y+r.height/2],
 size:[r.width,r.height],client:[r.x+r.width/2,r.y+r.height/2]};
}
let previousGeometry='';
function geometry(){
 const data={draftBox:screenBox(draft),fileBox:screenBox(field),viewport:[innerWidth,innerHeight]};
 const key=JSON.stringify(data);
 if(key!==previousGeometry){previousGeometry=key;emit({ready:true,draft:draft.value,...data});}
}
geometry();setInterval(geometry,400);</script></html>'''


class Blocked(Exception):
    pass


def run(args, timeout=12, **kwargs):
    return subprocess.run([str(x) for x in args], timeout=timeout, check=True, capture_output=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--expected-source", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--warehouse", action="store_true", help="Use the same imported file from the warehouse twice, without remounting the list.")
    parser.add_argument("--changed-source", action="store_true",
                        help="After a verified drop, move only the disposable original, then reuse its path with different bytes.")
    args = parser.parse_args()
    if args.changed_source and not args.warehouse:
        parser.error("--changed-source requires the warehouse journey.")
    app, out = args.app.resolve(), args.out.resolve()
    if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
        parser.error("Run on an ephemeral macOS Actions runner.")
    out.mkdir(mode=0o700, parents=True, exist_ok=True)
    if (out / "receipt.json").exists():
        parser.error("Choose a fresh evidence directory.")
    entries, receiver, children = [], [], []
    report = {"source": args.expected_source, "status": "IN_PROGRESS", "actions": entries, "receiver": receiver,
              "scope": "Stable preset, real Finder-to-board and board-to-local-Chrome GUI interactions. A local HTML file control is a byte-verified drag receiver, not a production chat-service integration."}
    if args.warehouse:
        report["scope"]="Stable preset, original Finder import and paired physical drags from the same live warehouse record to the same local Chrome target. Same-VM controls and foreground/background groups are identified independently."
    def save():
        p = out / "receipt.tmp"
        p.write_text(json.dumps(report, ensure_ascii=False, indent=2))
        p.replace(out / "receipt.json")
    def log(kind, **data):
        entries.append({"action": kind, "monotonic": round(time.monotonic(), 3), **data})
        save()
    scratch = Path(tempfile.mkdtemp(prefix="nearpane-file-patrol-"))
    server = None
    try:
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        pidname, bundle = info["CFBundleExecutable"], info["CFBundleIdentifier"]
        report["host"] = {k: info.get(k) for k in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString", "NearpaneReleasePreset", "NearpaneSourceRevision", "NearpaneStageEngineSourceRevision")}
        report["host"]["executableSHA256"] = hashlib.sha256((app / "Contents/MacOS" / pidname).read_bytes()).hexdigest()
        if (str(info.get("CFBundleVersion")), info.get("CFBundleShortVersionString"), info.get("NearpaneReleasePreset"), info.get("NearpaneSourceRevision", info.get("NearpaneStageEngineSourceRevision"))) != (args.build, args.version, args.version, args.expected_source):
            raise Blocked("Bundle identity or embedded source stamp does not match the frozen Stable candidate.")
        ctl = scratch / "input"
        run(["xcrun", "clang", "-O1", "-fobjc-arc", "-framework", "AppKit", "-framework", "ApplicationServices", Path(__file__).with_name("file_ax.m"), "-o", ctl], timeout=80)
        def native(*args, timeout=12):
            return json.loads(run([ctl, *args], timeout=timeout).stdout)
        access = native("access")
        log("permissions", **access)
        def snap(name):
            if access["screen"]:
                try:
                    run(["/usr/sbin/screencapture", "-x", out / (name + ".png")], timeout=5)
                except (subprocess.SubprocessError, OSError):
                    log("capture-unavailable", stage=name)
        if not access["ax"] or not access["post"]:
            snap("permission-boundary")
            raise Blocked("Test client lacks accessibility or event-posting access; no native click or drag was attempted.")
        def wait_for(fn, description, seconds=7):
            deadline=time.monotonic()+seconds
            while True:
                v=fn()
                if v: return v
                if time.monotonic() >= deadline: raise Blocked(description)
                time.sleep(.22)
        def hosts():
            return [p for p in native("apps", bundle) if Path(p["path"]).resolve() == app]
        ids=hosts()
        if not ids:
            home=scratch/"host-home"; home.mkdir()
            p=subprocess.Popen([str(app/"Contents/MacOS"/pidname)], env={**os.environ,"CFFIXED_USER_HOME":str(home)}, stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            children.append(p)
            ids=wait_for(hosts, "The isolated candidate did not register a native application.", 15)
        if len(ids)!=1: raise Blocked("Cannot establish a unique candidate process.")
        host=ids[0]["pid"]
        log("host-running", pid=host, app=str(app))
        def find(pid, mode, needle):
            return native("find",pid,mode,needle)
        def press_if(pid, ident):
            v=native("press",pid,"id",ident)
            if v: log("ax-press", identifier=ident, dispatch=v.get("press"))
            return v
        run(["open", app]);time.sleep(.7)
        guide="product-permission-guidance-close"
        def clear_guide():
            if find(host,"id",guide):
                press_if(host,guide)
                wait_for(lambda:not find(host,"id",guide),"The first-use guidance did not dismiss.")
        if args.warehouse:clear_guide()
        press_if(host, "main-nav-modules")
        toggle="module-enabled-"+FILE_ID
        row=find(host,"id",toggle)
        if row.get("value") in ("0","false"):
            press_if(host,toggle)
            wait_for(lambda:find(host,"id",toggle).get("value") in ("1","true"),"The file board could not be enabled through module management.")
        elif not row:
            log("module-toggle-unavailable")
        domain="nearpane-domain-"+FILE_ID
        if not find(host,"id","file-board-content"):
            if not find(host,"id",domain): press_if(host,"nearpane-domain-more")
            press_if(host,domain)
        board=wait_for(lambda:find(host,"id","file-board-content"),"No native file-board drop region found.")
        def center(r):
            x,y,w,h=r["frame"]; return [round(x+w*.5),round(y+h*.5)]
        def exposed(point,pid):
            return native("point",*point).get("pid")==pid
        key="np-transfer-"+uuid.uuid4().hex[:10]
        name=key+".txt"
        folder=scratch/"finder-input";folder.mkdir()
        file=folder/name
        payload=("Original synthetic payload "+key+"\n").encode()
        file.write_bytes(payload)
        expected=hashlib.sha256(payload).hexdigest()
        log("fixture", name=name, sha256=expected, size=len(payload))
        run(["open","-R",file]);time.sleep(.8)
        finder=wait_for(lambda:native("apps","com.apple.finder"),"Finder did not start.")[0]["pid"]
        source=wait_for(lambda:find(finder,"text",name),"The revealed Finder item was not exposed as an AX item with its filename.")
        a,b=center(source),center(board)
        if not (exposed(a,finder) and exposed(b,host)):
            snap("finder-board-occlusion")
            raise Blocked("Finder source and Nearpane board could not be hit independently at their actual coordinates.")
        native("drag",*a,*b)
        log("finder-board-drag",start=a,end=b)
        def imported():
            # A prior file must never be mistaken for the current probe. Require the unique
            # name in the host's actual accessibility tree before using any source coordinates.
            node=find(host,"text",name)
            if node and "frame" in node: return node
            tile=find(host,"prefix","file-board-item-")
            return tile if tile and (name in (tile.get("title"),tile.get("description"),tile.get("value"))) else None
        tile=wait_for(imported,"The unique imported filename did not appear on the live board.")
        log("import-visible",node=tile);snap("file-imported")
        original_board=dict(tile)
        if args.warehouse:
            command_window="nearpane-main-window"
            run(["open",app]);time.sleep(.6)
            press_if(host,"main-nav-library");time.sleep(.25);press_if(host,"settings-nav-fileArchive");time.sleep(.35)
            clear_guide()
            layout=native("place",host,command_window,0,34,740,535)
            log("place-file-warehouse",**layout)
            def warehouse_source():
                return native("inside",host,command_window,"text",name)
            tile=wait_for(warehouse_source,"The named file did not appear under the real management window.")
            if not tile.get("frame"):raise Blocked("The native warehouse row has no usable frame.")
            log("warehouse-row",node=tile)
            snap("warehouse-before-drag")
        chrome=Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        if not chrome.exists(): raise Blocked("Chrome binary is not installed on the runner.")
        class Receiver(http.server.BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_GET(self):
                self.send_response(200);self.send_header("Content-Type","text/html; charset=utf-8");self.end_headers();self.wfile.write(PAGE)
            def do_POST(self):
                try:
                    n=int(self.headers.get("Content-Length","0"))
                    if self.path!="/receipt" or not 0<n<=1300: raise ValueError()
                    row=json.loads(self.rfile.read(n)); receiver.append({**row,"monotonic":round(time.monotonic(),3)})
                    self.send_response(204)
                except (ValueError,TypeError): self.send_response(400)
                self.end_headers()
        server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Receiver)
        threading.Thread(target=server.serve_forever,daemon=True).start()
        browser=subprocess.Popen([str(chrome),"--user-data-dir="+str(scratch/"chrome"),"--no-first-run","--no-default-browser-check",
                                  "--disable-background-networking","--force-renderer-accessibility","--window-size=550,480" if args.warehouse else "--window-size=600,480","--window-position=470,270" if args.warehouse else "--window-position=237,85",
                                  "http://127.0.0.1:"+str(server.server_port)+"/"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        children.append(browser)
        wait_for(lambda:any(r.get("ready") for r in receiver),"The Chrome receiver did not load.",15)
        browserpid=browser.pid
        log("activate-isolated-chrome",pid=browserpid,activation=native("activate",browserpid));time.sleep(.8)
        def target_point_for(label,box_key):
            box=next(r[box_key] for r in reversed(receiver) if r.get("ready"))
            cx,cy=box["center"]; width,height=box["size"]
            attempts=[]
            for fraction in (.30, 0, -.30, .43, -.43):
                for vertical in (0,.30,-.30):
                    point=[round(cx+width*fraction),round(cy+height*vertical)]
                    hit=native("point",*point)
                    attempts.append({"point":point,"pid":hit.get("pid"),"role":hit.get("role")})
                    if hit.get("pid")!=browserpid:continue
                    start=len(receiver)
                    native("hover",*point);time.sleep(.2)
                    if any(r.get("hit")==label and r.get("trusted") is True for r in receiver[start:]):
                        log("verified-browser-target",label=label,point=point,attempts=attempts)
                        return point
            log("no-exposed-browser-target",label=label,pid=browserpid,box=box,attempts=attempts)
            snap("browser-receiver-geometry")
            raise Blocked("The rendered browser element could not be reached by actual pointer input: "+label)
        draft_point=target_point_for("draft","draftBox")
        target_point=target_point_for("field","fileBox")
        source_point=center(tile)
        for p,owner in [(source_point,host),(draft_point,browserpid),(target_point,browserpid)]:
            if not exposed(p,owner):
                snap("browser-board-occlusion")
                raise Blocked("Browser receiver and current Nearpane file could not both be hit at their measured coordinates.")
        def accepted(start):
            return [v for v in receiver[start:] if v.get("name")==name and v.get("sha256")==expected and v.get("size")==len(payload) and v.get("draft")=="Existing synthetic draft, preserved." and v.get("trusted") is True and v.get("method")=="drop"]
        native("click",*draft_point)
        if not args.warehouse:
            native("click",*source_point)
            log("file-tile-single-click",point=source_point)
            time.sleep(3.0)
            report["clickResult"]=accepted(0)
            snap("after-single-click")
        else:
            snap("warehouse-browser-start")
        results=[]
        def perform_drag(kind,attempt,tile,source_point,target_point,**details):
            offset=len(receiver)
            native("drag",*source_point,*target_point)
            deadline=time.monotonic()+3
            while not accepted(offset) and time.monotonic()<deadline:time.sleep(.1)
            received=accepted(offset)
            log(kind,attempt=attempt,sourceNode=tile,start=source_point,end=target_point,received=received,
                observedFiles=[r for r in receiver[offset:] if "sha256" in r],
                transferEvents=[r for r in receiver[offset:] if "drag" in r],**details)
            return received
        def checked_row(point):
            hit=native("rowhit",*point,name)
            chain=hit.get("ancestors",[])
            ax_main=any(n["id"]==command_window and n["role"]=="AXWindow" for n in chain)
            named=any(any(n.get(k)==name for k in ("title","value","description")) or n.get("containsFilename") for n in chain)
            wall=layout.get("frame",[])
            # Quartz includes full-display click-through surfaces (for example Dock). The system
            # AX hit already proves the event recipient; correlate its actual AX window with a
            # live WindowServer ID owned by that PID at the same bounds.
            match=next((w for w in hit.get("axOwnerWindowsAtPoint",[]) if w.get("pid")==host and
                w.get("number",0)>0 and len(w.get("frame",[]))==len(wall)==4 and
                all(abs(a-b)<=3 for a,b in zip(w["frame"],wall))),None)
            hit["matchedInputWindow"]=match
            return hit,bool(hit.get("pid")==host and ax_main and match and named)
        def try_series(area,mode):
            if mode=="foreground":
                native("activate",host);time.sleep(.3)
                if native("front").get("pid")!=host:
                    x,y,w,h=layout["frame"]
                    titlebar=[round(x+w*.5),round(y+13)]
                    if exposed(titlebar,host):native("click",*titlebar);time.sleep(.3)
            else:
                native("click",*draft_point);time.sleep(.2)
            this=[]
            for i in range(2):
                tile=warehouse_source()
                if not tile:return this
                x,y,w,h=tile["frame"]
                start=center(tile) if area=="label" else [round(x+22),round(y+h*.5)]
                hit,ok=checked_row(start)
                destination=native("point",*target_point)
                foreground=native("front")
                if i==0 and (foreground.get("pid")==host)!=(mode=="foreground"):
                    log("warehouse-front-state-unavailable",area=area,mode=mode,front=foreground);return this
                if not ok or destination.get("pid")!=browserpid:
                    snap(f"warehouse-hit-unverified-{area}-{mode}")
                    log("warehouse-hit-unverified",area=area,mode=mode,hit=hit,destination=destination,point=start)
                    return this
                received=perform_drag("warehouse-browser-drag",i+1,tile,start,target_point,area=area,
                    sequenceStartsWith=mode,frontBefore=foreground,sourceHit=hit)
                this.append(received);snap(f"warehouse-{area}-{mode}-{i+1}")
            return this
        if args.warehouse:
            # Verify the local receiver independently using the same bytes, target pixel and VM.
            # Each native source is identified by unique filename and window provenance.
            board_id=original_board.get("id","")
            side=native("inside",host,"file-board-content","text",name) or original_board
            controls={}
            if side and name in (side.get("title"),side.get("description"),side.get("value")):
                point=center(side);hit=native("rowhit",*point,name);dest=native("point",*target_point)
                log("board-control-preflight",source=side,hit=hit,destination=dest)
                chain=hit.get("ancestors",[])
                member=any(n["id"]==board_id or n["id"]=="file-board-content" for n in chain)
                named=any(name in (n["title"],n["description"],n["value"]) or n.get("containsFilename") for n in chain)
                if hit.get("pid")==host and member and named and dest.get("pid")==browserpid:
                    controls["board"]=perform_drag("control-board-browser",1,side,point,target_point,sourceHit=hit)
            if not controls.get("board"):
                run(["open","-R",file]);time.sleep(.7)
                flayout=native("windowplace",finder,folder.name,0,62,545,395)
                fnode=find(finder,"text",name)
                if fnode:
                    fp=center(fnode);fh=native("rowhit",*fp,name);dh=native("point",*target_point)
                    log("finder-control-preflight",layout=flayout,source=fnode,hit=fh,destination=dh)
                    if fh.get("pid")==finder and dh.get("pid")==browserpid:
                        controls["finder"]=perform_drag("control-finder-browser",1,fnode,fp,target_point,sourceHit=fh)
                else:log("finder-control-unavailable",layout=flayout)
                native("activate",host);time.sleep(.35)
            report["positiveControls"]=controls
            if args.changed_source:
                if not any(controls.values()):
                    raise Blocked("Original file did not arrive at the receiver before changing the fixture.")
                moved = scratch / ("moved-" + name)
                file.rename(moved)
                report["changedSource"] = {
                    "setup": "Programmatic move and replacement of this runner's unique Finder fixture only.",
                    "originalName": name, "originalSHA256": expected,
                    "movedSHA256": hashlib.sha256(moved.read_bytes()).hexdigest(),
                    "missingAtOriginalPath": not file.exists(),
                    "foregroundSeriesSource": "original path absent",
                    "backgroundSeriesSource": "same path contains different bytes",
                }
                log("fixture-original-moved", **report["changedSource"])
            for mode in ("foreground","background"):
                if args.changed_source and mode == "background":
                    alternate = bytes(value ^ 0x20 for value in payload)
                    with file.open("xb") as stream:
                        stream.write(alternate)
                    replacement = hashlib.sha256(file.read_bytes()).hexdigest()
                    report["changedSource"]["replacementSHA256"] = replacement
                    log("fixture-same-name-replaced", name=name, size=file.stat().st_size,
                        replacementSHA256=replacement, originalSHA256=expected)
                for area in ("label","icon"):
                    report.setdefault("warehouseSeries",{})[mode+"-"+area]=try_series(area,mode)
                    save()
            results=report["warehouseSeries"]["foreground-label"]
        else:
            for i in range(2):
                tile=imported()
                if not tile:raise Blocked("The named source no longer appears on the file board.")
                source_point=center(tile)
                if not exposed(source_point,host) or not exposed(target_point,browserpid):
                    raise Blocked("A source or receiving window lost hit-test ownership before drag.")
                results.append(perform_drag("board-browser-drag",i+1,tile,source_point,target_point))
        report["dragResults"]=results
        # A failed drag can reflect the harness/site, so don't promote a negative to a product defect.
        if args.warehouse:
            required=("foreground-label","foreground-icon","background-label","background-icon")
            report["checks"]={name:len(report["warehouseSeries"].get(name,[]))==2 and all(report["warehouseSeries"][name]) for name in required}
            report["checks"]["sameReceiverPositiveControl"]=any(report["positiveControls"].values())
        else:
            report["checks"]={"twoNativeBoardDrags":len(results)==2 and all(results)}
        report["status"]="COMPLETED" if all(report["checks"].values()) else "INCONCLUSIVE"
        snap("after-repeated-drag")
    except (Blocked,subprocess.SubprocessError, OSError, KeyError, ValueError) as e:
        report["status"]="BLOCKED";report["reason"]=str(e)[:1000]
        if isinstance(e,subprocess.CalledProcessError) and e.stderr:
            report["commandError"]=e.stderr.decode(errors="replace")[-1600:]
    finally:
        if server: server.shutdown();server.server_close()
        for p in reversed(children):
            if p.poll() is None:
                p.terminate()
                try: p.wait(timeout=5)
                except subprocess.TimeoutExpired: p.kill();p.wait()
        save()
        shutil.rmtree(scratch,ignore_errors=True)
    print(json.dumps({"status":report["status"],"reason":report.get("reason"),"actions":len(entries),"receipt":str(out/"receipt.json")},ensure_ascii=False))

    return 0 if report["status"]=="COMPLETED" else 1

if __name__=="__main__":
    sys.exit(main())
