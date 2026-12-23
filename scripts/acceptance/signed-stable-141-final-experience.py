#!/usr/bin/env python3
"""Replay the previously successful 133 scoped screenshot collection/local Chrome drag and corrected live lyrics on exact 141."""
from contextlib import closing
import argparse
import http.server
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import runpy
import sqlite3
import subprocess
import threading
import time
import uuid

HERE = Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("business141",HERE/"signed-stable-141-business.py")
business=importlib.util.module_from_spec(spec)
spec.loader.exec_module(business)
Business, up, install, require, digest=business.Business,business.up,business.install,business.require,business.digest
SOURCE, SCREEN=business.SOURCE,business.SCREEN
wait=up.until
CAMERA="nearpane-domain-"+SCREEN
GUIDE = "product-permission-guidance-close"
COLLECTION_SOURCE_CONTROL = "settings-tray-collection-source"
SCREEN_METADATA = "com.apple.metadata:kMDItemIsScreenCapture"
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
KEYS = r"""
#import <AppKit/AppKit.h>
int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 3 || !CGPreflightPostEventAccess() ||
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != atoi(argv[1])) return 2;
    int code = !strcmp(argv[2],"desktop") ? 2 : (!strcmp(argv[2],"screen") ? 20 : -1);
    if (code < 0) return 3;
    for (int step=0; step<2; step++) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL,code,step==0);
        if (!e) return 4;
        CGEventSetFlags(e,kCGEventFlagMaskCommand|kCGEventFlagMaskShift);
        CGEventPost(kCGHIDEventTap,e); CFRelease(e); [NSThread sleepForTimeInterval:.045];
    }
    return 0;
}}
"""


def marked(path):
    try:
        # The Apple-supplied Python lacks the Linux os.getxattr API.
        # Only read the system's binary-plist tag, without synthesizing it.
        probe = subprocess.run(["/usr/bin/xattr", "-px", SCREEN_METADATA, path],
                               capture_output=True, timeout=5)
        if probe.returncode:
            return False
        return plistlib.loads(bytes.fromhex(probe.stdout.decode("ascii"))) is True
    except (ValueError, OSError, plistlib.InvalidFileException):
        return False


def validate_drop(rows, original):
    drops = [r for r in rows if r.get("drag") == "drop"]
    files = [r for r in rows if "sha256" in r]
    require(len(drops) == len(files) == 1, "Expected one drop with one received file")
    drop, received = drops[0], files[0]
    require(drop["trusted"] and drop["hitTarget"] == "field" and drop["fileCount"] == 1
            and received["trusted"] and received["method"] == "drop"
            and received["draft"] == "Existing synthetic draft, preserved."
            and received["sha256"] == digest(original) and received["size"] == original.stat().st_size,
            "Browser received a different image, altered the draft, or did not see a physical drop")



class Collection(Business):
    def click(self, operation, **kwargs):
        code, proof = self.control(operation, **kwargs)
        require(code == 0, "Actual native control could not be reached: " + str(kwargs))
        return proof

    def ctl(self, *args):
        return json.loads(subprocess.check_output(list(map(str, [self.work / "input", *args])), timeout=12))

    def probe(self, *args):
        return json.loads(subprocess.check_output(list(map(str, [self.work / "probe", *args])), timeout=12))

    def tools(self):
        self.controller = self.work / "native-control"
        (self.work / "keys.m").write_text(KEYS)
        for src, target in [(HERE / "stable-maturity/native-control.m", self.controller),
                            (self.audit / "file_ax.m", self.work / "input"), (self.audit / "capture_probe.m", self.work / "probe"),
                            (self.work / "keys.m", self.work / "keys")]:
            self.run("compile", ["xcrun", "clang", "-fobjc-arc", "-O1", "-framework", "Cocoa",
                     "-framework", "ApplicationServices", "-framework", "Carbon", "-framework", "ImageIO",
                     src, "-o", target], timeout=75)
        access = self.ctl("access")
        self.receipt["driverOnly"] = access
        require(all(access.get(k) for k in ("ax", "post", "screen")), "Test harness lacks desktop access")
        self.host = self.active_identity["pid"]
        profile = self.profile()
        self.generation = Path(profile["root"]) / "generations" / profile["active"]
        self.desktop = Path.home() / "Desktop"
        require(self.desktop.is_dir() and self.desktop.resolve() == self.desktop
                and not any(not f.name.startswith(".") for f in self.desktop.iterdir()), "Expected empty runner desktop")
        result = subprocess.run(["defaults", "read", "com.apple.screencapture", "location"], capture_output=True, text=True)
        if result.returncode == 0:
            require(Path(result.stdout.strip()).expanduser() == self.desktop, "Nondefault screenshot folder")
        self.press("main-nav-modules")
        self.install_screenshot(profile)

    def select_folder(self):
        if self.node(GUIDE):
            self.press(GUIDE)
            wait(lambda: not self.node(GUIDE), 8, "Initial guidance remained visible")
        self.press("main-nav-settings")
        self.press("main-module-nav-" + SCREEN)
        choose = "settings-tray-collection-folder"
        wait(lambda: self.node(choose), 12, "Folder chooser disabled or missing")
        self.click("click", identifier=choose)

        def chooser():
            front = self.ctl("front")
            services = [p["pid"] for p in self.ctl("apps", "com.apple.appkit.xpc.openAndSavePanelService")]
            if front["pid"] not in [self.host, *services]:
                return None
            if any(self.ctl("find", p, "text", "选择") or self.ctl("find", p, "role", "AXSheet")
                   for p in [self.host, *services]):
                return front["pid"]

        panel = wait(chooser, 10, "Expected the original macOS Open panel")
        self.snapshot("chooser")
        self.run("desktop_shortcut", [self.work / "keys", panel, "desktop"])
        time.sleep(.8)
        require(chooser() == panel, "Folder picker lost focus")
        self.snapshot("desktop-selected")
        require(self.ctl("keyboard", panel, "return").get("posted"), "Folder selection not dispatched")
        selected = wait(lambda: self.node(COLLECTION_SOURCE_CONTROL) if self.node("settings-tray-stop-collection") else None,
                        15, "Host did not confirm its active system screenshot directory")
        require("Desktop" in str(selected) or "桌面" in str(selected), "Unexpected watched directory")
        self.snapshot("active-directory")
        self.receipt["directory"] = selected
        self.receipt["checks"]["uiFolderConsent"] = "PASS"
        self.save()

    def spawn(self, *args):
        p = subprocess.Popen(list(map(str, args)), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.owned.append(p)
        return p

    def fixture(self):
        app = self.work / "RedFixture.app"
        exe = app / "Contents/MacOS/RedFixture"
        exe.parent.mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleExecutable=exe.name,
            CFBundlePackageType="APPL", CFBundleVersion="1", CFBundleName=exe.name,
            CFBundleIdentifier="local.nearpane.delivery.redfixture")))
        self.run("fixture", ["xcrun", "clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "QuartzCore",
                 HERE / "independent-stage/fixture.m", "-o", exe], timeout=75)
        self.run("fixture_only", ["codesign", "--sign", "-", app])
        state = self.work / "window"
        state.mkdir()
        nonce = str(uuid.uuid4())
        p = self.spawn(exe, state, nonce, 1, 0)

        def info():
            try:
                status = json.loads((state / "state.json").read_bytes())
                if status["pid"] == p.pid and status["nonce"] == nonce and len(status["windows"]) == 1:
                    return status["windows"][0]["number"]
            except (OSError, ValueError):
                return None

        number = wait(info, 15, "Independent test window missing")
        self.ctl("activate", p.pid)
        wait(lambda: self.ctl("front").get("pid") == p.pid, 6, "Cannot activate synthetic test window")
        time.sleep(.5)
        scene = self.probe("windows")
        window, = [r for r in scene["windows"] if r["pid"] == p.pid and r["id"] == number]
        self.receipt["fixture"] = window
        self.save()
        return p, window, scene["displays"]

    def capture(self):
        p, window, displays = self.fixture()
        source = self.desktop / ("Nearpane-window-" + uuid.uuid4().hex + ".png")
        self.run("real_window_capture", ["/usr/sbin/screencapture", "-x", "-o", "-l", window["id"], source])
        pixels = self.probe("image", source)
        require(pixels["redFraction"] > .30, "Captured window lacks known red marker")
        self.receipt["windowProbe"] = dict(pixels=pixels, sha256=digest(source), marked=marked(source))
        self.save()
        kind = "screencapture-window"
        if not marked(source):
            # Some macOS command-line captures have no screenshot xattr. Only a fresh, genuine system
            # screenshot is admissible. Never add, rewrite or simulate any file metadata.
            time.sleep(1)
            if not marked(source):
                require(len(displays) == 1, "Desktop fallback requires exactly one display")
                previous = set(self.desktop.iterdir())
                self.run("native_system_screenshot", [self.work / "keys", p.pid, "screen"])

                def arrived():
                    images = [f for f in self.desktop.iterdir() if f not in previous and not f.name.startswith(".")
                              and f.is_file() and not f.is_symlink() and marked(f)]
                    require(len(images) <= 1, "Multiple system screenshots arrived")
                    return images[0] if images else None

                source = wait(arrived, 20, "No screenshot with genuine Apple capture metadata")
                x, y, w, h = displays[0]["bounds"]
                b = window["bounds"]
                pixels = self.probe("image", source, (b["X"]-x)/w, (b["Y"]-y)/h, b["Width"]/w, b["Height"]/h)
                require(pixels["redFraction"] > .30, "Screen does not contain the expected fixture window")
                kind = "system-full-screen-including-window"
        require(marked(source), "No native boolean screen capture tag")
        self.receipt["systemScreenshot"] = dict(mode=kind, source=source.name, pixels=pixels,
            sha256=digest(source), bytes=source.stat().st_size, metadata=True)
        self.receipt["checks"]["systemScreenshotWithFixture"] = "PASS"
        self.save()
        return source

    def rows(self):
        db = self.generation / "Riftlet/queue.sqlite"
        if not db.exists():
            return None
        require(db.resolve() == db and db.is_file(), "Unexpected archive path")
        with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=3)) as conn:
            return conn.execute("SELECT id, sequence, file_name, image_json FROM assets ORDER BY sequence").fetchall()

    def archive(self, source):
        row, = wait(self.rows, 20, "No screenshot in the host queue")
        aid, seq, name, encoded = row
        image = json.loads(encoded)
        saved = self.generation / "Riftlet/media" / name
        expected = self.receipt["systemScreenshot"]["sha256"]
        require(Path(name).name == name and saved.resolve() == saved and saved.is_file()
                and not saved.samefile(source) and str(image["id"]).lower() == aid.lower()
                and image["fileName"] == name and image["sha256"] == digest(saved) == digest(source) == expected
                and saved.read_bytes() == source.read_bytes(), "Archived original and system screenshot differ")
        self.receipt["archive"] = dict(id=aid, sequence=seq, name=name, sha256=expected, bytes=saved.stat().st_size)
        self.receipt["checks"]["hostHistoryExactCopy"] = "PASS"
        self.save()
        return seq, saved

    def tile(self, sequence):
        labels = ["附加到草稿，截图 " + str(sequence), "截图 " + str(sequence), "再次附加到草稿，截图 " + str(sequence)]
        for label in labels:
            tile = self.ctl("find", self.host, "text", label)
            if not tile.get("frame"):
                continue
            x, y, w, h = tile["frame"]
            pt = [round(x + w / 2), round(y + h / 2)]
            hit = self.ctl("rowhit", *pt, label)
            if hit.get("pid") == self.host and any(label in (n.get("description"), n.get("title"), n.get("value"))
                    for n in hit.get("ancestors", [])) and any(r["layer"] == 3 for r in hit["axOwnerWindowsAtPoint"]):
                return dict(point=pt, element=tile, hit=hit)

    def show_tray(self, sequence):
        if self.node(GUIDE):
            self.press(GUIDE)
        if not self.tile(sequence):
            if not self.node(CAMERA) and self.node("nearpane-domain-more"):
                self.press("nearpane-domain-more")
            self.press(CAMERA)
            wait(lambda: self.node(GUIDE) or self.node("tray-capture-cancel") or self.tile(sequence), 10,
                 "No screenshot board, guidance or active mode")
        if self.node(GUIDE):
            self.press(GUIDE)
            wait(lambda: not self.node(GUIDE), 6, "Product guidance remained open")
        if self.node("tray-capture-cancel"):
            self.press("tray-capture-cancel")
            wait(lambda: not self.node("tray-capture-cancel"), 6, "Active capture remained open")
        wait(lambda: self.tile(sequence), 10, "No separately identifiable screenshot thumbnail on sidebar")
        self.snapshot("thumbnail")

    def deliver(self, seq, saved):
        page = runpy.run_path(str(self.audit / "file_use.py"))["PAGE"]
        events = []

        class Receiver(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(page)

            def do_POST(self):
                n = int(self.headers.get("Content-Length", "0"))
                if self.path != "/receipt" or not 0 < n <= 1300:
                    return self.send_error(400)
                events.append(json.loads(self.rfile.read(n)))
                self.send_response(204)
                self.end_headers()

        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                browser = self.spawn(CHROME, "--user-data-dir=" + str(self.work / "chrome"), "--no-first-run",
                    "--no-default-browser-check", "--disable-background-networking", "--force-renderer-accessibility",
                    "--window-size=560,490", "--window-position=85,90", f"http://127.0.0.1:{server.server_port}/")
                wait(lambda: any(r.get("ready") for r in events), 18, "Loopback draft did not open")
                self.ctl("activate", browser.pid)
                wait(lambda: self.ctl("front").get("pid") == browser.pid, 6, "Isolated Chrome not foreground")
                time.sleep(.6)
                box = next(r["fileBox"] for r in reversed(events) if r.get("ready"))
                target = list(map(round, box["center"]))
                require(self.ctl("point", *target).get("pid") == browser.pid, "Chrome attachment field covered")
                self.ctl("hover", *target)
                wait(lambda: any(r.get("trusted") and r.get("hit") == "field" for r in events), 6,
                     "Pointer did not reach the form file field")
                tile = wait(lambda: self.tile(seq), 6, "Thumbnail obscured by Chrome")
                self.receipt["drag"] = dict(ownedSource=tile, chromePID=browser.pid, field=target)
                self.save()
                self.snapshot("before-drag")
                require(self.ctl("draghold", *tile["point"], *target).get("posted"), "No native drag")
                wait(lambda: any(r.get("sha256") for r in events), 10, "No file bytes reached local Chrome")
                self.snapshot("after-drag")
                validate_drop(events, saved)
            finally:
                server.shutdown()
                self.write("local-draft.json", events)
        self.receipt["checks"]["nativeScreenshotDragToLocalChrome"] = "PASS"
        self.save()

    def execute(self):
        self.owned = []
        self.prepare()
        self.launch("first-launch", require_window=True)
        require(self.runtime_app==self.app, "Expected exact signed application path")
        self.audit=self.prepare_audit("d91a1f6cdc656b45e7b9dabcc6cd83dae0eb8bd9")
        try:
            self.tools()
            self.select_folder()
            require(wait(lambda: self.rows() is not None, 8, "Missing empty queue") and self.rows() == [],
                    "Initial queue must be empty")
            source = self.capture()
            seq, saved = self.archive(source)
            self.show_tray(seq)
            self.deliver(seq, saved)
            require(digest(source) == digest(saved) == self.receipt["systemScreenshot"]["sha256"]
                    and len(self.rows()) == 1, "Changed originals or duplicate records after drag")
        except Exception:
            if hasattr(self, "controller") and self.controller.exists():
                self.snapshot("unconfirmed")
            raise
        finally:
            for p in reversed(self.owned):
                if p.poll() is None:
                    p.terminate()
                    try:
                        p.wait(timeout=8)
                    except subprocess.TimeoutExpired:
                        p.kill()
                        p.wait()
            if self.active_identity is not None:
                self.terminate("normal-quit")
                self.receipt["checks"]["cleanExitAndWriterRelease"] = "PASS"





class Retention(Collection):
    """Exercise preservation of a real screenshot across module removal/reinstall."""
    def installed_profile(self):
        # First-run profile() remains strict and is called before installing
        # screenshots. This later read intentionally requires the two actual
        # installed packages and three enabled module choices.
        root = self.support / "Nearpane Alpha Profiles"
        require(root.resolve() == root, "Profile path unexpectedly contains an alias/link")
        index = self.read_json(root / "profile-index.json")
        active = index["active"]
        require(index["format"] == 1 and str(uuid.UUID(active)) == active, "Invalid active profile generation")
        generation = root / "generations" / active
        require(generation == self.generation and (generation / "profile.version").read_bytes() == b"Nearpane P5.3\n",
                "Profile changed after actual module installation")
        config = self.read_json(generation / "Nearpane/host-configuration.json")
        choices = sorted(config["modules"], key=lambda x: x["id"])
        expected = {install.LYRICS, SCREEN, install.NOTEBOOK, install.VOICE, install.TASKS}
        require(len(choices) == len(expected) and {x["id"] for x in choices} == expected,
                "Unexpected module choice identities")
        require({x["id"] for x in choices if x["enabled"]} == {install.LYRICS, SCREEN, install.NOTEBOOK},
                "Expected both downloaded modules and notebook to be enabled")
        installed = generation / "Nearpane/Modules/Installed"
        require({x.name for x in installed.iterdir()} == {install.LYRICS, SCREEN}, "Unexpected installed package set")
        receipts = {}
        for module in (install.LYRICS, SCREEN):
            path = installed / module / "install-receipt.json"
            actual = self.read_json(path)
            item = next(x for x in self.catalog["modules"] if x["id"] == module)
            require((actual["id"], actual["archiveSHA256"], actual["version"]) ==
                    (module, item["sha256"], item["version"]), "Installed receipt differs from signed catalog")
            self.signature(installed / module / item["bundleName"], item["bundleIdentifier"])
            receipts[module] = (digest(path), actual["archiveSHA256"])
        return {"root": str(root), "active": active, "moduleChoices": choices,
                "musicInstallReceiptSHA256": receipts[install.LYRICS][0],
                "musicArchiveSHA256": receipts[install.LYRICS][1]}

    def deliver(self, seq, saved):
        # No browser repeat: the identical signed package already passed that
        # business path. Stop only our synthetic fixture before module UI work.
        for p in reversed(self.owned):
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=8)
        self.ctl("activate", self.host)
        original = self.rows()
        require(len(original) == 1 and original[0][1] == seq, "Unexpected archive identity")
        before = digest(saved)
        profile = self.installed_profile()
        choices = {x["id"]: x["enabled"] for x in profile["moduleChoices"]}
        require(choices.get("com.holdsnow.nearpane.lyrictile") is True and
                choices.get(SCREEN) is True, "Both actual module choices must be enabled")
        self.receipt["coexistingModuleChoices"] = choices
        self.receipt["checks"]["bothModuleChoicesEnabled"] = "PASS"
        self.save()
        self.uninstall_reinstall(profile)
        after = self.rows()
        require(len(after) == 1 and after[0][:3] == original[0][:3] and
                saved.is_file() and digest(saved) == before and
                json.loads(after[0][3])["sha256"] == before,
                "Retained screenshot identity or bytes changed after reinstall")
        final = self.installed_profile()
        require(final["active"] == profile["active"] and
                final["musicArchiveSHA256"] == profile["musicArchiveSHA256"] and
                final["musicInstallReceiptSHA256"] == profile["musicInstallReceiptSHA256"] and
                final["moduleChoices"] == profile["moduleChoices"],
                "Module reinstall changed the active profile or music archive")
        self.show_tray(seq)
        self.receipt["retainedMedia"] = {"id": after[0][0], "sequence": seq,
                                        "sha256": before, "bytes": saved.stat().st_size}
        self.receipt["checks"]["retainedScreenshotAfterModuleReinstall"] = "PASS"
        self.save()



class Roundtrip(Business):
    """Run on a clean hosted user only. No customer profile ever enters these tests."""
    def profile(self):
        if not hasattr(self, "baseline"):
            return super().profile()
        root = self.support / "Nearpane Alpha Profiles"
        active = self.read_json(root/"profile-index.json")["active"]
        require(active == self.baseline["active"], "Profile generation changed")
        cfg = self.read_json(root/"generations"/active/"Nearpane/host-configuration.json")
        choices = sorted(cfg["modules"], key=lambda x:x["id"])
        require(choices == self.baseline["moduleChoices"], "Stored module choices changed")
        return {"root":str(root), "active":active, "moduleChoices":choices}

    def execute(self):
        self.prepare()
        self.receipt.update(scope="Isolated 141-140-141 note and preferences roundtrip",
                            notTested=["tasks","screenshot index","profile from a customer"])
        self.baseline=self.launch("start-141",require_window=True)
        self.write_note()
        self.terminate("commit-141")
        gen=Path(self.baseline["root"])/"generations"/self.baseline["active"]/"Nearpane"
        notebook=gen/"sidebar-notebook.json"
        config=gen/"host-configuration.json"
        require(notebook.is_file() and up.MARKER.encode() in notebook.read_bytes(),"Missing synthetic note")
        before=(digest(notebook),self.read_json(config))
        self.receipt["beforeNoteSHA256"]=before[0]
        self.save()
        marker=up.MARKER
        up.select_baseline("140")
        old=self.api("/releases/tags/"+up.BASE_TAG)
        require(old["tag_name"]==up.BASE_TAG and not old["draft"] and not old["prerelease"] and old["published_at"]
                and old["target_commitish"]==up.BASE_SOURCE,"Wrong stable version")
        arch=self.asset(old,up.BASE_ASSET,up.BASE_NAME,up.BASE_SHA,up.BASE_BYTES)
        other=self.work/"stable-only"
        other.mkdir(mode=0o700)
        self.run("extract-140",["/usr/bin/ditto","-x","-k",arch,other],timeout=60)
        baseline=other/"Nearpane.app"
        original=self.app
        saved=self.work/"saved-141.app"
        for build,v,source,app,exe in [("140",up.BASE_VERSION,up.BASE_SOURCE,baseline,up.BASE_EXE),
                                        ("141","0.0.20",SOURCE,original,business.transfer.EXE_SHA)]:
            require(not self.active_identity and not self.writer_held(), "App still writing")
            if build=="140":
                original.rename(saved)
                baseline.rename(original)
            else:
                original.rename(baseline)
                saved.rename(original)
            app=original
            fact=self.verify_app(app,v,build,source)
            require(fact["executableSHA256"]==exe,"App changed on disk")
            self.app=app
            self.receipt["executableSHA256"]=exe
            self.runtime_app=None
            self.cdhash=fact["cdHash"]
            self.args.expected_source=source
            self.version=install.VERSION=v
            self.build=install.BUILD=build
            self.catalog=json.loads((self.app/"Contents/Resources/OfficialModules.json").read_bytes())
            self.launch("normal-return-"+build,require_window=False)
            require(self.runtime_app==self.app,"Unexpected launch path")
            self.notebook()
            require(marker in self.node("notebook-editor-document").get("value",""),"Editor text lost")
            self.terminate("normal-exit-"+build)
            after=(digest(notebook),self.read_json(config))
            self.receipt["after"+build+"NoteSHA256"]=after[0]
            self.receipt["changedConfigKeys"+build]=sorted(k for k in set(before[1])|set(after[1]) if before[1].get(k)!=after[1].get(k))
            self.save()
            require(before==after,"Notebook bytes or settings changed")
            self.receipt["checks"]["preservedNoteAndSettings"+build]="PASS"
            self.save()


class Music(Business):
    def prepare_audit(self, ref):
        # The exact same pinned native reader already passed the predecessor lyric-reader
        # run. Do not patch obsolete UI identifiers or alter the frozen product.
        return super().prepare_audit("d91a1f6cdc656b45e7b9dabcc6cd83dae0eb8bd9")


def transfer_source():
    return business.transfer.SOURCE


def validate_driver():
    revision=os.environ.get("GITHUB_SHA")
    require(SOURCE == transfer_source() and len(SOURCE) == 40, "Frozen product SHA was not retained")
    def git(*a):
        return subprocess.check_output(["git","-C",str(HERE.parents[1]),*a],text=True,timeout=20).strip()
    require(git("rev-parse","HEAD")==revision and git("merge-base",SOURCE,revision)==SOURCE,"Unbound candidate revision")
    require(not git("status","--porcelain"),"Dirty driver checkout")
    allowed={
        "scripts/acceptance/signed-stable-141-transfer.py",
        "scripts/acceptance/signed-stable-141-business.py",
        "scripts/acceptance/signed-stable-141-final-experience.py",".github/workflows/qa-020-signed-experience.yml"}
    changed=set(git("diff","--name-only",SOURCE,revision).splitlines())
    require(changed==allowed,"Non-test change in driver")
    return {"candidateSource":SOURCE,"driverRevision":revision,"changedPaths":sorted(changed)}


def main():
    up.hosted()
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--mode",choices=("roundtrip","system-collection","music","collection-retention","module-capture","browser-notebook","boundary","file-transfer","notebook","modules"),required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    a.expected_source=SOURCE
    a.overlay=validate_driver()
    smoke={"roundtrip":Roundtrip,"file-transfer":business.transfer.SignedTransfer,"module-capture":Business,"browser-notebook":Business,"boundary":Business,"notebook":Business,"modules":Business,"system-collection":Collection,"music":Music,"collection-retention":Retention}[a.mode](a)
    if a.mode=="system-collection":
        smoke.receipt.update(scope="Exact signed 141 actual OS screenshot folder consent and genuine native local Chrome drop",
                             notTested=["host direct capture after screen recording authorization","external website single-click attachment",
                                        "physical multi-display","sleep recovery"])
    if a.mode=="collection-retention":
        smoke.receipt.update(scope="Exact signed 141 real screenshot archive retention through module lifecycle",
                             notTested=["host direct capture after screen recording authorization",
                                        "physical multi-display", "sleep recovery"])
    status=1
    try:
        smoke.execute()
        require(all(v=="PASS" for v in smoke.receipt["checks"].values()),"Incomplete scoped signed experience")
        smoke.receipt["status"]={"roundtrip":"PASS_SIGNED_NOTE_PREFERENCES_ROUNDTRIP",**{k:"PASS_SIGNED_"+k for k in ("module-capture","browser-notebook","boundary","file-transfer","notebook","modules")},"system-collection":"PASS_SIGNED_SYSTEM_COLLECTION","music":"PASS_SIGNED_MUSIC","collection-retention":"PASS_SIGNED_COLLECTION_RETENTION"}[a.mode]
        status=0
    except Exception as error:
        smoke.receipt.update(status="FAIL_OR_BLOCKED",reason=str(error))
    finally:
        smoke.receipt["finishedAt"]=install.now()
        smoke.receipt["decision"]="HOLD"
        smoke.save()
        print(json.dumps({"status":smoke.receipt["status"],"reason":smoke.receipt.get("reason"),
                          "checks":smoke.receipt["checks"]},ensure_ascii=False))
    raise SystemExit(status)


if __name__=="__main__":
    main()
