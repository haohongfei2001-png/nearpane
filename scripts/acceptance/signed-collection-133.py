"""Scoped consent for a real screenshot import on an empty hosted Mac. No permission or metadata overrides."""
from contextlib import closing
import http.server
import json
import os
from pathlib import Path
import plistlib
import runpy
import sqlite3
import subprocess
import sys
import threading
import time
from types import SimpleNamespace
import uuid

HERE = Path(__file__).resolve().parent
mod = SimpleNamespace(**runpy.run_path(str(HERE / "signed-modules-133.py")))
base, wait, require = mod.base, mod.up.until, mod.require
QA = base.QA
CAMERA = "nearpane-domain-" + mod.ID
GUIDE = "product-permission-guidance-close"
SOURCE = "settings-tray-collection-source"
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
            and received["sha256"] == base.digest(original) and received["size"] == original.stat().st_size,
            "Browser received a different image, altered the draft, or did not see a physical drop")


class Collection(mod.Live):
    def ctl(self, *args):
        return json.loads(subprocess.check_output(list(map(str, [self.work / "input", *args])), timeout=12))

    def probe(self, *args):
        return json.loads(subprocess.check_output(list(map(str, [self.work / "probe", *args])), timeout=12))

    def tools(self):
        self.controller = self.work / "native-control"
        (self.work / "keys.m").write_text(KEYS)
        for src, target in [(base.ACCEPT / "stable-maturity/native-control.m", self.controller),
                            (QA / "file_ax.m", self.work / "input"), (QA / "capture_probe.m", self.work / "probe"),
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
        self.install_module(self.generation / "Nearpane/Modules/Installed" / mod.ID, "productionInstall")

    def select_folder(self):
        if self.node(GUIDE):
            self.press(GUIDE)
            wait(lambda: not self.node(GUIDE), 8, "Initial guidance remained visible")
        self.press("main-nav-settings")
        self.press("main-module-nav-" + mod.ID)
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
        selected = wait(lambda: self.node(SOURCE) if self.node("settings-tray-stop-collection") else None,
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
                 base.ACCEPT / "independent-stage/fixture.m", "-o", exe], timeout=75)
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
        self.receipt["windowProbe"] = dict(pixels=pixels, sha256=base.digest(source), marked=marked(source))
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
            sha256=base.digest(source), bytes=source.stat().st_size, metadata=True)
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
                and image["fileName"] == name and image["sha256"] == base.digest(saved) == base.digest(source) == expected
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
        page = runpy.run_path(str(QA / "file_use.py"))["PAGE"]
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
        try:
            self.tools()
            self.select_folder()
            require(wait(lambda: self.rows() is not None, 8, "Missing empty queue") and self.rows() == [],
                    "Initial queue must be empty")
            source = self.capture()
            seq, saved = self.archive(source)
            self.show_tray(seq)
            self.deliver(seq, saved)
            require(base.digest(source) == base.digest(saved) == self.receipt["systemScreenshot"]["sha256"]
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


if __name__ == "__main__":
    require(sys.platform == "darwin" and os.getenv("GITHUB_ACTIONS") == "true"
            and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted" and os.getenv("GITHUB_REPOSITORY") == mod.up.REPO
            and not os.getenv("GH_TOKEN") and not os.getenv("GITHUB_TOKEN")
            and subprocess.check_output(["git", "-C", "candidate", "rev-parse", "HEAD"], text=True).strip() == base.SOURCE,
            "Only run on uncredentialed ephemeral desktops with fixed checkout")
    reader = Collection(SimpleNamespace(expected_source=base.SOURCE, output=Path("evidence/collection")))
    reader.receipt.update(scope="Consent for system screenshot collection, original bytes, local trusted Chrome drop",
                          notTested=["host direct screen capture", "OS grant changes", "single-click attachment"])
    try:
        reader.execute()
        reader.receipt["status"] = "PASSED_COLLECTION_AND_LOCAL_DRAG"
    except Exception as exc:
        reader.receipt.update(status="INCOMPLETE", reason=str(exc)[:600])
        raise
    finally:
        reader.save()
