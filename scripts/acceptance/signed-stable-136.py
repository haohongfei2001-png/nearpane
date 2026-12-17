#!/usr/bin/env python3
"""Exact signed 0.0.15 (136) business qualification on disposable hosted Macs.

Reuse the existing install/upgrade identity observer and audited QA 86279 native
input. The Chrome page is an actual headed, local draft receiver; it is never
reported as a production chat-service integration. No product fixture flags,
profile injection, TCC database changes, security preference changes or sends.
"""
import argparse
import hashlib
import http.server
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import uuid

HERE = Path(__file__).resolve().parent
VERSION, BUILD = "0.0.15", "136"
SCREEN = "com.holdsnow.nearpane.riftlet"
QA_SOURCE = "86279b36806c84053492d826c0e4d54605da767b"
QA_BLOBS = {"file_ax.m": "0474b26cc06335890e7a5eb8d0e22fdcec98f1aa",
            "capture_probe.m": "9edcc4b3a2db0266a101f6bfc5a3c0a7bc64950f"}
spec = importlib.util.spec_from_file_location("business_upgrade", HERE / "private-upgrade-smoke.py")
up = importlib.util.module_from_spec(spec)
spec.loader.exec_module(up)
install = up.install
require, digest = install.require, install.digest


def git_blob(path):
    data = path.read_bytes()
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()


def center(frame):
    require(len(frame) == 4 and frame[2] > 0 and frame[3] > 0, "Invalid observed native frame")
    return [frame[0] + frame[2] / 2, frame[1] + frame[3] / 2]


def owns_point(hit, pid):
    native = hit.get("nativeWindow", {})
    return (hit.get("rc") == 0 and hit.get("pid") == pid and native.get("pid") == pid
            and isinstance(native.get("number"), int) and native["number"] > 0)


def native_access_ready(access):
    # AXIsProcessTrusted's C Boolean is encoded by NSNumber as JSON integer 1;
    # the other preflight APIs can encode the same granted state as JSON true.
    values = (access.get(key) for key in ("ax", "post", "screen"))
    return all(value is True or (type(value) is int and value == 1) for value in values)


def transfer_valid(receipt, expected, previous):
    """Only independently read native File bytes and complete draft state qualify."""
    files = receipt.get("attachments", [])
    return (receipt.get("kind") == "drop" and receipt.get("trusted") is True
            and receipt.get("accepted") is True and receipt.get("textPreserved") is True
            and receipt.get("submitCount") == 0 and len(files) == len(previous) + 1
            and files[:-1] == previous and files[-1].get("sha256") == expected["sha256"]
            and files[-1].get("size") == expected["byteCount"]
            and files[-1].get("width") == expected["width"]
            and files[-1].get("height") == expected["height"])


def receiver_page(nonce):
    # The baseline attachment and prose are authored here. Received PNGs only
    # come from native DataTransfer files; no DOM file setter or synthetic drop.
    return ('''<!doctype html><html lang="en"><meta charset="utf-8">
<title>Nearpane 136 owned draft</title><style>
body{margin:16px;font:14px sans-serif}textarea{width:95%;height:96px}
li{margin:5px}img{max-height:70px;max-width:150px}button{margin:12px 0}
</style><form><textarea aria-label="Nearpane owned draft">Existing authored draft __NONCE__</textarea>
<button type="button" aria-label="Toggle owned receiver rejection">Reject next drop</button>
<ul aria-label="Owned draft attachments"></ul></form><script>
const token='__NONCE__', draft=document.querySelector('textarea'), list=document.querySelector('ul');
const marker=draft.value, attachments=[], emit=x=>fetch('/receipt/'+token,{method:'POST',body:JSON.stringify(x)});
let rejecting=false, submitCount=0, sequence=0, chain=Promise.resolve();
const hash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b))).map(x=>x.toString(16).padStart(2,'0')).join('');
function state(extra){return {token,sequence:++sequence,textPreserved:draft.value===marker,submitCount,
 attachments:attachments.map(x=>({...x})),...extra};}
document.querySelector('form').addEventListener('submit',e=>{submitCount++;e.preventDefault();emit(state({kind:'submit'}));});
document.querySelector('button').addEventListener('click',e=>{rejecting=!rejecting;
 e.target.textContent=rejecting?'Accept next drop':'Reject next drop';emit(state({kind:'mode',rejecting,trusted:e.isTrusted}));});
function preview(file, info){const li=document.createElement('li');li.textContent=info.name;list.append(li);
 if(info.width){const im=new Image();im.alt=info.name;im.src=URL.createObjectURL(file);li.append(im);}}
async function describe(file){const data=await file.arrayBuffer();const info={name:file.name,size:file.size,sha256:await hash(data)};
 if(file.type==='image/png'){const image=new Image();image.src=URL.createObjectURL(file);await image.decode();
 info.width=image.naturalWidth;info.height=image.naturalHeight;URL.revokeObjectURL(image.src);}return info;}
document.addEventListener('dragover',e=>e.preventDefault());
document.addEventListener('drop',e=>{e.preventDefault();const files=Array.from(e.dataTransfer.files),trusted=e.isTrusted,refuse=rejecting;
 chain=chain.then(async()=>{const received=[];for(const file of files){const item=await describe(file);received.push(item);
 if(!refuse){attachments.push(item);preview(file,item);}}await emit(state({kind:'drop',trusted,accepted:!refuse,received}));})
 .catch(e=>emit(state({kind:'error',message:String(e)})));});
(async()=>{const file=new File(['Authored existing attachment '+token],'existing-draft-note.txt',{type:'text/plain'});
 const info=await describe(file);attachments.push(info);preview(file,info);await emit(state({kind:'ready'}));})();
</script></html>'''.replace("__NONCE__", nonce)).encode()


class SignedBusiness(install.Smoke):
    asset = up.Upgrade.asset
    verify_app = up.Upgrade.verify_app
    control = up.Upgrade.control
    tree = up.Upgrade.tree
    node = up.Upgrade.node
    press = up.Upgrade.press

    def __init__(self, args):
        require((install.VERSION, install.BUILD) == (VERSION, BUILD), "Driver checkout must carry the final 136 release identity")
        super().__init__(args)
        self.controller = self.work / "native-control"
        self.ax = self.work / "qa-input"
        self.probe = self.work / "capture-probe"
        self.children = []
        self.profile_root = None
        self.receipt.update(scope="Exact notarized 136, production startup and modules, native screenshots and headed local Chrome draft",
                            businessAcceptanceTested=True, businessDriverSHA256=digest(Path(__file__)),
                            mode=args.mode, productionChatServiceTested=False,
                            notTested=["production_chat_service", "physical_trackpad", "mixed_scale_multi_display",
                                       "new_permission_denial_regrant", "website_download"])
        self.save()

    def save(self):
        self.write("signed-136.json", self.receipt)

    def wait(self, predicate, message, seconds=12):
        return up.until(predicate, seconds, message)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "No usable hosted console")
        gate = self.run("Gatekeeper_status", ["/usr/sbin/spctl", "--status"])
        require("assessments enabled" in (gate.stdout + gate.stderr).decode(), "Gatekeeper is not enabled")
        release = self.api("/releases/" + str(self.args.release_id))
        require(release["draft"] is True and release["prerelease"] is True and release["published_at"] is None
                and release["target_commitish"] == self.args.expected_source
                and release["tag_name"] == f"nearpane-engineering-{VERSION}-{BUILD}-{self.args.expected_source[:7]}",
                "Expected one exact unpublished 136 candidate")
        archive = self.asset(release, self.args.zip_asset_id, f"Nearpane-{VERSION}-{BUILD}-arm64.zip", self.args.zip_sha256)
        self.app.parent.mkdir(mode=0o700)
        self.run("extract_exact_app", ["/usr/bin/ditto", "-x", "-k", archive, self.app.parent], timeout=60)
        fact = self.verify_app(self.app, VERSION, BUILD, self.args.expected_source)
        info = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())
        require(info.get("NearpaneReleasePreset") == VERSION and info.get("NearpaneNativeAcceptanceSchema") is None,
                "Expected ordinary release startup, without native acceptance injection")
        require(fact["executableSHA256"] == self.args.executable_sha256, "Frozen Host executable differs")
        self.cdhash = fact["cdHash"]
        self.catalog = json.loads((self.app / "Contents/Resources/OfficialModules.json").read_text())
        require(self.catalog["hostBuild"] == int(BUILD), "Module catalog is not bound to build 136")
        self.receipt.update(identity=fact, archiveSHA256=self.args.zip_sha256, app=str(self.app),
                            executableSHA256=fact["executableSHA256"], installedCDHash=fact["cdHash"])
        self.receipt["checks"]["frozenDeveloperIDNotarizedApp"] = "PASS"
        self.run("compile_native_control", ["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa",
                 "-framework", "ApplicationServices", "-framework", "Carbon",
                 HERE / "stable-maturity/native-control.m", "-o", self.controller], timeout=90)
        for name, target in [("file_ax.m", self.ax), ("capture_probe.m", self.probe)]:
            source = self.args.qa_dir / name
            require(git_blob(source) == QA_BLOBS[name], "Pinned QA helper differs: " + name)
            self.run("compile_" + name, ["xcrun", "clang", "-fobjc-arc", "-O1", "-framework", "AppKit",
                     "-framework", "ApplicationServices", "-framework", "ImageIO", source, "-o", target], timeout=90)
        self.receipt["qa"] = {"source": QA_SOURCE, "blobs": QA_BLOBS}
        access = self.qa("access")
        self.receipt["driverCapabilities"] = access
        require(native_access_ready(access), "Native observer lacks existing AX/PostEvent/Screen capability")
        self.save()

    def qa(self, *args):
        return json.loads(self.run("qa_" + str(args[0]), [self.ax, *args], timeout=15, log=False).stdout)

    def inspect(self, *args):
        return json.loads(self.run("capture_" + str(args[0]), [self.probe, *args], timeout=15, log=False).stdout)

    def check_host(self):
        old = self.active_identity
        require(old is not None, "No bound running Host")
        fact = json.loads(self.run("live_identity", [self.session, "inspect", old["pid"]], log=False).stdout)
        require(fact.get("ok") is True and fact.get("target") == old, "Host identity changed before business action")

    @property
    def pid(self):
        return self.active_identity["pid"]

    def physical(self, identifier):
        self.check_host()
        node = self.wait(lambda: self.node(identifier), "Observed Host control unavailable: " + identifier)
        point = center(node["frame"])
        hit = self.qa("rowhit", *point, identifier)
        require(owns_point(hit, self.pid), "Host control lost native mouse ownership: " + identifier)
        result = self.qa("click", *point)
        require(result.get("posted") is True, "Native mouse gesture was not posted")
        self.receipt.setdefault("nativeActions", []).append({"operation": "mouseClick", "identifier": identifier,
            "frame": node["frame"], "hit": hit, "input": result})
        self.save()
        return result

    def modules(self):
        if not self.node("main-nav-modules"):
            self.run("normal_reopen", ["/usr/bin/open", self.app])
        if self.node("product-permission-guidance-close"):
            self.press("product-permission-guidance-close")
        self.press("main-nav-modules")

    def install_screenshot(self):
        self.modules()
        path = self.profile_root / "Nearpane/Modules/Installed" / SCREEN
        require(not path.exists(), "Expected actual screenshot package absent before download")
        self.physical("module-download-" + SCREEN)
        self.wait(lambda: self.node("module-enabled-" + SCREEN) and (path / "install-receipt.json").is_file(),
                  "Production screenshot download did not reach installed state", 60)
        item = next(x for x in self.catalog["modules"] if x["id"] == SCREEN)
        receipt = self.read_json(path / "install-receipt.json")
        require(receipt["id"] == SCREEN and receipt["archiveSHA256"] == item["sha256"]
                and receipt["version"] == item["version"] == VERSION, "Installed module differs from final signed catalog")
        self.signature(path / item["bundleName"], item["bundleIdentifier"])
        self.receipt.setdefault("moduleInstalls", []).append({"receipt": receipt, "url": item["url"],
            "productionTransport": True, "bundleSHA256": up.inventory(path / item["bundleName"])})
        if self.node("product-permission-guidance-close"):
            self.press("product-permission-guidance-close")
        if self.wait(lambda: self.node("module-enabled-" + SCREEN), "Module control did not return after refresh").get("value") in (0, "0", False):
            self.physical("module-enabled-" + SCREEN)
        self.wait(lambda: (self.node("module-enabled-" + SCREEN) or {}).get("value") in (1, "1", True), "Screenshot module did not enable")
        self.receipt["checks"]["productionModuleDownloadInstall"] = "PASS"
        self.save()

    def camera(self, mode):
        # 0.0.13+ camera opens its default mode directly. The active mode's
        # identifier is cancel; older drivers wrongly waited for window-mode.
        cancel = "tray-capture-cancel"
        if self.node(cancel):
            self.physical(cancel)
            self.wait(lambda: not self.node(cancel), "Previous capture did not close")
        entry = next((key for key in ("nearpane-domain-" + SCREEN, "tray-camera-entry") if self.node(key)), None)
        require(entry is not None, "Actual unified camera entry unavailable")
        self.physical(entry)
        self.wait(lambda: self.node(cancel), "Camera did not enter real selection")
        requested = "tray-capture-mode-" + mode
        if self.node(requested):
            self.physical(requested)
        self.wait(lambda: self.node(cancel) and not self.node(requested), "Requested capture mode is not selected")

    def image_model(self):
        path = self.profile_root / "Riftlet/queue.sqlite"
        rows = {}
        if path.exists():
            with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=1) as db:
                db.row_factory = sqlite3.Row
                for record in db.execute("select * from assets"):
                    row = dict(record)
                    key = next((row[k] for k in ("id", "asset_id", "assetID", "uuid") if k in row), None)
                    require(key is not None, "Unknown screenshot queue identity schema")
                    rows[str(key)] = row
        files = {}
        for root in (self.profile_root / "Riftlet", self.profile_root / "Nearpane"):
            if root.exists():
                for media in root.rglob("media"):
                    if media.is_dir() and not media.is_symlink():
                        for file in media.iterdir():
                            if file.is_file() and not file.is_symlink():
                                files[str(file.relative_to(self.profile_root))] = file
        return rows, files

    def capture(self):
        if self.node("main-nav-modules"):
            code, result = self.control("press",identifier="AXCloseButton")
            require(code == 0, "Management window close action failed: "+str(result))
            self.wait(lambda: not self.node("main-nav-modules"), "Management window still covers capture targets")
        source = HERE / "independent-stage/fixture.m"
        frozen = self.run("frozen_fixture", ["git", "show", self.args.expected_source + ":scripts/acceptance/independent-stage/fixture.m"], log=False).stdout
        require(source.read_bytes() == frozen, "Independent target differs from frozen checkout")
        app = self.work / "CaptureTarget.app"
        executable = app / "Contents/MacOS/CaptureTarget"
        executable.parent.mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "local.nearpane.patrol.capturefixture",
            "CFBundleName": "CaptureTarget", "CFBundleExecutable": "CaptureTarget", "CFBundlePackageType": "APPL", "CFBundleVersion": "1"}))
        self.run("compile_capture_target", ["xcrun", "clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "QuartzCore", source, "-o", executable], timeout=90)
        self.run("sign_owned_capture_target", ["codesign", "--sign", "-", "--force", app])
        state = self.work / "capture-state"
        state.mkdir()
        nonce = str(uuid.uuid4())
        log = (self.output / "capture-target.log").open("wb")
        child = subprocess.Popen([str(executable), str(state), nonce, "2", "0"], stdout=log, stderr=subprocess.STDOUT,
                                 env={k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "GITHUB_TOKEN")})
        log.close()
        self.children.append((child, app))
        def fixture_state():
            try:
                value = json.loads((state / "state.json").read_text())
                return value if value.get("pid") == child.pid else None
            except (OSError, ValueError):
                return None
        fact = self.wait(fixture_state, "Actual independent windows did not appear")
        require(len(fact["windows"]) == 2, "Expected two independently colored native windows")
        window_ids = [int(w["number"]) for w in fact["windows"]]
        self.qa("activate", child.pid)
        self.receipt["captures"] = []
        originals = []
        for mode, index in (("window", 0), ("region", 1)):
            windows = self.inspect("windows")["windows"]
            window = next(w for w in windows if w["id"] == window_ids[index] and w["pid"] == child.pid)
            b = window["bounds"]
            x, y, width, height = b["X"], b["Y"], b["Width"], b["Height"]
            point = [x + width * .47, y + height * .78]
            (state / "command.json").write_text(json.dumps(dict(nonce=nonce,sequence=index+1,index=index,action="focus")))
            def focused_target():
                hit = self.qa("rowhit", *point, "")
                self.write(mode+"-ownership.json", {k:hit.get(k) for k in ("pid","rc","nativeWindow","topWindow")})
                return owns_point(hit, child.pid) and hit["nativeWindow"]["number"] == window_ids[index]
            self.wait(focused_target, "Independent target is covered before capture")
            reference = self.output / ("reference-" + mode + ".png")
            self.run("capture_reference", ["/usr/sbin/screencapture", "-x", "-o", "-l", window_ids[index], reference])
            reference_info = self.inspect("image", reference)
            marker = ("redFraction", "blueFraction")[index]
            require(reference_info[marker] > .30, "Known window reference lacks its independently colored marker")
            before, old_files = self.image_model()
            self.camera(mode)
            if mode == "region":
                start, end = [int(x + .15 * width), int(y + .77 * height)], [int(x + .86 * width), int(y + .92 * height)]
                for at in (start, end):
                    require(owns_point(self.qa("rowhit", *at, ""), self.pid), "Selection does not own the region gesture")
                posted = self.qa("drag", *start, *end)
                selected = [*start, end[0] - start[0], end[1] - start[1]]
            else:
                require(owns_point(self.qa("rowhit", *point, ""), self.pid), "Selection does not own target point")
                posted = self.qa("click", *point)
                selected = [x, y, width, height]
            require(posted.get("posted") is True, "Native capture input not posted")
            def arrived():
                rows, files = self.image_model()
                added, names = set(rows) - set(before), set(files) - set(old_files)
                return (rows, files, added, names) if added and names else None
            rows, files, added, names = self.wait(arrived, "Real capture produced no acknowledged PNG", 20)
            require(len(added) == len(names) == 1, "Single gesture did not produce one unique queue row/original")
            key, relative = next(iter(added)), next(iter(names))
            file = files[relative]
            sha = digest(file)
            record = json.dumps(rows[key], default=str)
            require(file.name in record or sha in record or key.lower() in file.name.lower(), "New PNG is not linked to the new product row")
            pixels = self.inspect("image", file)
            if mode == "window":
                sx, sy = pixels["width"] / reference_info["width"], pixels["height"] / reference_info["height"]
                matches = abs(sx - sy) / max(sx, sy) < .13 and (.84 < sx < 1.18 or .42 < sx < .59 or 1.68 < sx < 2.36)
                matches = matches and pixels[marker] > .28 and abs(pixels[marker] - reference_info[marker]) < .27
            else:
                sx, sy = pixels["width"] / selected[2], pixels["height"] / selected[3]
                matches = pixels[marker] > .65 and abs(sx - sy) < .15 and .90 < sx < 3.20
            require(matches, "Generated original differs from independently selected target geometry/marker")
            item = {"mode": mode, "assetID": key, "relativePath": relative, "sha256": sha, "byteCount": file.stat().st_size,
                    "width": pixels["width"], "height": pixels["height"], "fixtureWindowID": window_ids[index],
                    "selectedRectangle": selected, "reference": reference_info, "actual": pixels, "linkedToQueue": True}
            self.receipt["captures"].append(item)
            shutil.copyfile(file, self.output / ("original-" + mode + ".png"))
            originals.append(item)
            self.save()
            self.physical("tray-capture-cancel")
            self.wait(lambda: not self.node("tray-capture-cancel"), "Completed capture selection did not close")
        before, files = self.image_model()
        hashes = {key: digest(path) for key, path in files.items()}
        self.camera("region")
        self.physical("tray-capture-cancel")
        self.wait(lambda: not self.node("tray-capture-cancel"), "Cancel did not remove selection")
        samples = []
        for _ in range(5):
            time.sleep(.4)
            rows, current = self.image_model()
            samples.append({"queueUnchanged": rows == before, "filesUnchanged": set(current) == set(files)
                            and all(digest(current[k]) == value for k, value in hashes.items())})
        require(all(all(sample.values()) for sample in samples), "Cancel changed acknowledged assets")
        self.receipt["cancelReadback"] = samples
        self.receipt["checks"]["nativeWindowAndRegionPNGQueueAndCancel"] = "PASS"
        self.save()
        return originals

    def local_chrome(self, originals):
        chrome_app = Path("/Applications/Google Chrome.app")
        chrome = chrome_app / "Contents/MacOS/Google Chrome"
        require(chrome.exists() and not self.qa("apps", "com.google.Chrome"), "Expected a fresh runner with no existing Chrome")
        nonce = uuid.uuid4().hex
        page, events = receiver_page(nonce), []
        lock = threading.Lock()
        class Receiver(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_GET(self):
                if self.path != "/" + nonce:
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(page)
            def do_POST(self):
                try:
                    count = int(self.headers.get("Content-Length", "0"))
                    require(self.path == "/receipt/" + nonce and 0 < count <= 16384, "Unknown receiver receipt")
                    value = json.loads(self.rfile.read(count))
                    require(value.get("token") == nonce, "Receiver token differs")
                    with lock:
                        events.append(value)
                    self.send_response(204)
                except (ValueError, TypeError):
                    self.send_response(400)
                self.end_headers()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Receiver)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        log = (self.output / "owned-chrome.log").open("wb")
        browser = subprocess.Popen([str(chrome), "--user-data-dir=" + str(self.work / "chrome-profile"),
            "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--force-renderer-accessibility",
            "--window-size=650,640", "--window-position=300,70", f"http://127.0.0.1:{server.server_port}/{nonce}"],
            stdout=log, stderr=subprocess.STDOUT, env={k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "GITHUB_TOKEN")})
        log.close()
        self.children.append((browser, chrome_app))
        try:
            initial = self.wait(lambda: next((r for r in events if r.get("kind") == "ready"), None), "Headed Chrome owned draft did not load", 20)
            apps = self.qa("apps", "com.google.Chrome")
            require(len(apps) == 1 and Path(apps[0]["path"]).resolve() == chrome_app, "Owned Chrome identity is not unique")
            pid = apps[0]["pid"]
            previous = initial["attachments"]
            require(len(previous) == 1 and initial["textPreserved"] is True, "Owned existing draft baseline is invalid")
            transfer = {"scope": "Actual headed Chrome, local authored draft, native DataTransfer File bytes; not production ChatGPT",
                        "chromePID": pid,
                        "chromeVersion": plistlib.loads((chrome_app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"],
                        "initial": initial, "rounds": [], "productionServiceTested": False}
            self.receipt["chrome"] = transfer
            labels = []
            for row in self.tree():
                label = row.get("AXDescription") or row.get("AXTitle") or ""
                if row.get("role") in ("AXButton", "AXImage") and re.search(r"截图 \d+$", label) and "frame" in row:
                    labels.append(label)
            labels = sorted(set(labels), key=lambda value: int(re.search(r"(\d+)$", value)[1]))
            require(len(labels) == 2, "Expected exactly two original capture thumbnails in the fresh tray")
            expected_by_hash = {item["sha256"]: item for item in originals}
            seen = set()
            for index, label in enumerate(labels):
                self.check_host()
                tile = self.qa("find", self.pid, "text", label)
                destination = self.qa("find", pid, "text", "Nearpane owned draft")
                require(destination.get("role") == "AXTextArea", "Actual Chrome editable draft is unavailable")
                source_point, target_point = center(tile["frame"]), center(destination["frame"])
                require(owns_point(self.qa("rowhit", *source_point, label), self.pid)
                        and owns_point(self.qa("rowhit", *target_point, "Nearpane owned draft"), pid), "Native drag endpoints are covered")
                before = len(events)
                self.qa("hover", *source_point)
                time.sleep(.35)
                require(self.qa("drag", *source_point, *target_point).get("posted") is True, "Native original drag not posted")
                result = self.wait(lambda: next((r for r in events[before:] if r.get("kind") == "drop"), None), "Chrome did not observe a native File drop")
                received = result.get("received", [])
                require(len(received) == 1 and received[0].get("sha256") in expected_by_hash, "Chrome received an unexpected payload")
                expected = expected_by_hash[received[0]["sha256"]]
                require(expected["sha256"] not in seen and transfer_valid(result, expected, previous), "Original bytes, dimensions, existing text or attachments differ")
                seen.add(expected["sha256"])
                previous = result["attachments"]
                transfer["rounds"].append({"nativeSourceLabel": label, "received": result, "expectedOriginal": expected["assetID"]})
                self.save()
            require(seen == set(expected_by_hash) and len(previous) == 3, "Both full originals were not retained with the existing attachment")
            rows, files = self.image_model()
            require(all(item["assetID"] in rows and digest(files[item["relativePath"]]) == item["sha256"] for item in originals),
                    "Browser use changed retained product originals")
            transfer["finalAttachments"] = previous
            transfer["originalsRetained"] = True
            self.run("local_draft_evidence", ["/usr/sbin/screencapture", "-x", self.output / "local-chrome-multiple-originals.png"])
            self.receipt["checks"]["headedLocalChromeOriginalsExistingDraftMultipleAttachments"] = "PASS"
            self.save()
        finally:
            server.shutdown()
            server.server_close()

    def reinstall(self, originals):
        self.modules()
        if self.wait(lambda: self.node("module-enabled-" + SCREEN), "Module control did not return after refresh").get("value") in (1, "1", True):
            self.physical("module-enabled-" + SCREEN)
        self.wait(lambda: (self.node("module-enabled-" + SCREEN) or {}).get("value") in (0, "0", False), "Module did not disable")
        anchor = self.node("module-actions-" + SCREEN)
        require(anchor is not None, "Observed module action menu unavailable")
        self.physical("module-actions-" + SCREEN)
        code, fact = self.control("ownedMenuChoice", anchor=anchor["frame"], title="卸载模块")
        require(code == 0, "Actual uninstall menu choice refused")
        self.receipt["uninstallMenu"] = fact
        self.wait(lambda: any(n.get("role") == "AXButton" and "frame" in n and
                              (n.get("AXTitle") == "卸载模块" or n.get("AXDescription") == "卸载模块") for n in self.tree()),
                  "Actual uninstall confirmation unavailable")
        code, fact = self.control("click", identifier="卸载模块")
        require(code == 0, "Actual uninstall confirmation refused")
        self.receipt["uninstallConfirmation"] = fact
        path = self.profile_root / "Nearpane/Modules/Installed" / SCREEN
        self.wait(lambda: not path.exists() and self.node("module-download-" + SCREEN), "Module payload did not uninstall", 25)
        self.install_screenshot()
        rows, files = self.image_model()
        require(all(item["assetID"] in rows and digest(files[item["relativePath"]]) == item["sha256"] for item in originals),
                "Reinstall did not preserve acknowledged screenshot originals")
        self.receipt["checks"]["moduleDisableUninstallProductionReinstallDataPreserved"] = "PASS"
        self.save()

    def resource_sample(self, phase):
        result = self.run("owned_resource_sample", ["/bin/ps", "-p", self.pid, "-o", "pid=,pcpu=,rss=,comm="], log=False)
        self.receipt.setdefault("resourceObservations", []).append({"phase": phase, "observedAt": install.now(),
                                                                   "host": result.stdout.decode().strip()})
        self.save()

    def execute(self):
        try:
            self.prepare()
            first = self.launch("first-launch", require_window=True)
            require(self.runtime_app == self.app, "Expected exact nontranslocated signed application")
            self.profile_root = Path(first["root"]) / "generations" / first["active"]
            self.receipt["checks"]["normalSignedFirstLaunch"] = "PASS"
            self.resource_sample("first-launch")
            if self.args.mode in ("capture-transfer", "all"):
                self.install_screenshot()
                originals = self.capture()
                self.local_chrome(originals)
                self.reinstall(originals)
            if self.args.mode in ("music", "all"):
                helper = HERE / "signed-online-music-136.py"
                require(helper.is_file(), "Online Music companion is not installed in this checkout")
                with (self.output / "online-music.log").open("wb") as log:
                    result = subprocess.run([sys.executable, "-B", str(helper), str(self.app), str(self.output / "online-music"),
                        "--expected-source", self.args.expected_source, "--version", VERSION, "--build", BUILD,
                        "--qa-dir", str(self.args.qa_dir), "--host-pid", str(self.pid),
                        "--profile-root", str(self.profile_root)], stdout=log, stderr=subprocess.STDOUT,
                        timeout=420, env={k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "GITHUB_TOKEN")})
                report = json.loads((self.output / "online-music/receipt.json").read_text())
                self.receipt["onlineMusic"] = report
                require(result.returncode == 0 and report.get("status") == "PASS_METADATA_INTEGRATION", "Actual Music metadata integration did not qualify")
                self.receipt["checks"]["nativeMusicOnlineMetadataIntegrationAndExit"] = "PASS"
                if report.get("permissionRecovery", {}).get("status") == "PASS":
                    self.receipt["notTested"] = [name for name in self.receipt["notTested"] if name != "new_permission_denial_regrant"]
            self.resource_sample("after-business")
        finally:
            for child, app in reversed(self.children):
                try:
                    if child.poll() is None:
                        self.inspect("quitOwned", child.pid, app)
                        child.wait(timeout=10)
                except Exception as error:
                    self.receipt.setdefault("cleanupIssues", []).append("Owned target cleanup failed: " + app.name + ": " + str(error))
            if self.active_identity is not None:
                try:
                    self.terminate("final-normal-exit")
                    self.receipt["checks"]["normalExitAndWriterRelease"] = "PASS"
                except Exception as error:
                    self.receipt.setdefault("cleanupIssues", []).append("Normal Host exit failed: " + str(error))
                    self.receipt["checks"]["normalExitAndWriterRelease"] = "BLOCKED"
            self.save()
        require(not self.receipt.get("cleanupIssues"), "An owned external target did not close normally")
        self.receipt["status"] = "PASS_SIGNED_136_SCOPED_BUSINESS"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release-id", type=int, required=True)
    parser.add_argument("--zip-asset-id", type=int, required=True)
    parser.add_argument("--zip-sha256", required=True)
    parser.add_argument("--executable-sha256", required=True)
    parser.add_argument("--expected-source", required=True)
    parser.add_argument("--qa-dir", type=Path, required=True)
    parser.add_argument("--mode", choices=("capture-transfer", "music", "all"), default="capture-transfer")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    up.hosted()
    require(args.release_id > 0 and args.zip_asset_id > 0 and re.fullmatch(r"[0-9a-f]{40}", args.expected_source)
            and all(re.fullmatch(r"[0-9a-f]{64}", value) for value in (args.zip_sha256, args.executable_sha256)), "Invalid frozen candidate inputs")
    args.qa_dir = args.qa_dir.resolve()
    run = SignedBusiness(args)
    code = 1
    try:
        run.execute()
        code = 0
    except Exception as error:
        run.receipt.update(status="BLOCKED" if isinstance(error, install.Blocked) else "FAIL", reason=str(error))
    finally:
        run.receipt["finishedAt"] = install.now()
        run.receipt["decision"] = "HOLD_PENDING_OTHER_RELEASE_GATES"
        run.save()
        print(json.dumps({"status": run.receipt["status"], "reason": run.receipt.get("reason"), "checks": run.receipt["checks"]}, ensure_ascii=False))
    raise SystemExit(code)


if __name__ == "__main__":
    main()
