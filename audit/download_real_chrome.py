#!/usr/bin/env python3
"""Exercise real Chrome downloads and the unmodified Stable product on a disposable macOS runner."""
from contextlib import closing
import hashlib
import http.server
import json
import os
from pathlib import Path
import platform
import plistlib
import select
import subprocess
import tempfile
import threading
import time
import uuid

class Blocked(RuntimeError):
    pass

def main():
    assert platform.system() == "Darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
    original = Path(os.environ["NEARPANE_CANDIDATE_APP"]).resolve()
    expected = os.environ["NEARPANE_EXPECTED_SOURCE"]
    app = Path("/Applications/Nearpane.app")
    chrome = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    out = Path("evidence/real-downloads").resolve()
    out.mkdir(parents=True, exist_ok=False)
    tmp = Path(tempfile.mkdtemp(prefix="nearpane-download-audit-", dir=os.environ["RUNNER_TEMP"]))
    helper = tmp / "native-control"
    downloads = Path.home() / "Downloads"
    support = Path.home() / "Library/Application Support"
    legacy_store = support / "Riftlet/files"
    token = uuid.uuid4().hex
    files = {kind: f"nearpane-audit-{token}-{kind}.txt" for kind in ("baseline", "enabled", "disabled")}
    payloads = {kind: ("Nearpane synthetic download " + token + " " + kind + "\n").encode() for kind in files}
    report = {"status": "IN_PROGRESS", "source": expected, "actions": [], "requests": [],
              "scope": "Unmodified Developer ID candidate; normal LaunchServices install; actual Chrome HTTP attachment downloads, original bytes, product-owned UUID copy and warehouse, opt-in and opt-out. No production website or user data."}
    pid = None
    browser = None
    server = None
    watching_requested = False

    def save():
        (out / "receipt.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    def command(argv, timeout=15, check=True):
        return subprocess.run([str(x) for x in argv], capture_output=True, text=True, timeout=timeout, check=check)
    def action(operation, **kwargs):
        req = {"operation": operation, **kwargs}
        if pid is not None:
            req.update(pid=pid, bundlePath=str(app))
        request = tmp / "request.json"
        request.write_text(json.dumps(req))
        result = command([helper, request], check=False)
        value = json.loads(result.stdout or "{}")
        if operation != "tree":
            report["actions"].append({"operation": operation, "identifier": kwargs.get("identifier"), "result": value, "exit": result.returncode})
            save()
        if result.returncode != 0:
            raise Blocked(f"Native {operation} refused: {value}")
        return value
    def tree(label=None):
        nodes = action("tree")
        if label:
            (out / (label + "-ax.json")).write_text(json.dumps(nodes, ensure_ascii=False, indent=2))
        return nodes
    def node(ident, nodes=None):
        hits = [n for n in (nodes if nodes is not None else tree()) if n.get("id") == ident]
        if len(hits) > 1:
            raise Blocked("Ambiguous native identifier " + ident)
        return hits[0] if hits else None
    def wait_for(fn, message, seconds=15, error=Blocked):
        deadline = time.monotonic() + seconds
        while True:
            value = fn()
            if value:
                return value
            if time.monotonic() >= deadline:
                raise error(message)
            time.sleep(.25)
    def click(ident):
        action("activate")
        wait_for(lambda: node(ident), "Missing control " + ident)
        action("click", identifier=ident)
    def pids():
        p = command(["/usr/bin/pgrep", "-x", "NearpaneHost"], check=False)
        return [int(x) for x in p.stdout.split() if x.isdecimal()]
    def state_switch(ident, enabled):
        node_value = node(ident)
        return node_value and node_value.get("AXEnabled") and str(node_value.get("value")).lower() in (("1", "true") if enabled else ("0", "false"))
    def contains_name(nodes, name):
        return any(any(name in str(n.get(k, "")) for k in ("AXTitle", "AXDescription", "value", "AXValue")) for n in nodes)
    def product_stores():
        # The signed host owns an active generation, not the historical
        # unversioned Riftlet directory. Resolve only actual profile pointers.
        roots = []
        for pointer in sorted(support.glob("Nearpane*Profiles/profile-index.json")):
            index = json.loads(pointer.read_text())
            active = index["active"]
            assert index["format"] == 1 and str(uuid.UUID(active)) == active
            generation = pointer.parent / "generations" / active
            assert generation.is_dir(), "Active product generation does not exist"
            roots.append(generation / "Riftlet/files")
        if not roots and legacy_store.is_dir():
            roots.append(legacy_store)
        assert len(roots) <= 1, "Ambiguous active product profile on disposable runner"
        return roots
    def file_copies(kind):
        results = []
        paths = [p for root in product_stores() for p in root.glob("*/" + files[kind])]
        for path in paths:
            try:
                uuid.UUID(path.parent.name)
            except ValueError:
                continue
            if path.is_file():
                results.append({"record": path.parent.name, "name": path.name, "size": path.stat().st_size,
                                "sha256": hashlib.sha256(path.read_bytes()).hexdigest()})
        return results
    def check_original(kind):
        path = downloads / files[kind]
        return path.is_file() and path.read_bytes() == payloads[kind]
    def settings():
        click("main-nav-settings")
        target = "main-module-nav-com.holdsnow.nearpane.files"
        if node(target):
            click(target)
        else:
            click("main-nav-library")
            click("settings-nav-fileArchive")
            click("archive-file-settings")
        wait_for(lambda: node("settings-file-downloads"), "No real Downloads setting")
    def quit_normally():
        nonlocal pid
        if pid is None:
            return
        original_pid = pid
        flags = 0x80000000 | 0x04000000
        with closing(select.kqueue()) as queue:
            queue.control([select.kevent(pid, filter=select.KQ_FILTER_PROC,
                          flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=flags)], 0, 0)
            try:
                action("press", identifier="terminate:")
            except (Blocked, subprocess.TimeoutExpired, ValueError) as e:
                report["quitDispatchIssue"] = str(e)
            events = queue.control([], 1, 25)
        report["normalExit"] = [{"pid": e.ident, "flags": e.flags, "fflags": e.fflags, "waitStatus": e.data} for e in events]
        assert events and events[0].ident == original_pid and events[0].fflags & flags == flags and events[0].data == 0, "Normal exit not confirmed"
        pid = None

    try:
        assert not app.exists() and not pids(), "Do not replace an existing installation or running host"
        if not chrome.exists():
            raise Blocked("Chrome absent")
        downloads.mkdir(exist_ok=True)
        assert not any((downloads / f).exists() for f in files.values())
        assert not any(file_copies(k) for k in files)
        (downloads / files["baseline"]).write_bytes(payloads["baseline"])
        command(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "ApplicationServices", "-framework", "Carbon", Path(__file__).with_name("login-native-control.m"), "-o", helper], timeout=80)
        access = action("permissions")
        report["permissions"] = access
        if not access.get("ax") or not access.get("postEvents"):
            raise Blocked("Native driver lacks Accessibility or event posting")
        command(["/usr/bin/ditto", original, app], timeout=30)
        command(["/usr/bin/codesign", "--verify", "--deep", "--strict", app])
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        assert info.get("NearpaneSourceRevision") == expected and info.get("NearpaneReleasePreset") == "0.0.9"
        report["installedIdentity"] = {"source": expected, "version": info["CFBundleShortVersionString"],
            "build": info["CFBundleVersion"], "executableSHA256": hashlib.sha256((app / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()}
        command(["/usr/bin/open", app])
        ids = wait_for(pids, "Host did not launch", 20)
        assert len(ids) == 1
        pid = ids[0]
        assert command(["/bin/ps", "-p", pid, "-o", "comm="]).stdout.strip() == str(app / "Contents/MacOS/NearpaneHost")
        action("activate")
        wait_for(lambda: node("main-nav-modules") or node("product-permission-guidance-close"), "Main window did not appear", 20)
        if node("product-permission-guidance-close"):
            click("product-permission-guidance-close")
        click("main-nav-modules")
        module_id = "module-enabled-com.holdsnow.nearpane.files"
        wait_for(lambda: node(module_id), "No file module toggle")
        if state_switch(module_id, False):
            click(module_id)
        wait_for(lambda: state_switch(module_id, True), "File module did not become enabled")
        settings()
        ident = "settings-file-downloads"
        assert state_switch(ident, False), "Fresh product must not automatically collect Downloads"
        watching_requested = True
        click(ident)
        wait_for(lambda: state_switch(ident, True), "Auto-collection did not enable", error=RuntimeError)
        def connected():
            nodes = tree()
            text = "\n".join(str(n.get(k, "")) for n in nodes for k in ("AXTitle", "AXDescription", "value"))
            if "无法访问下载文件夹" in text or "下载文件夹暂时不可用" in text:
                tree("downloads-permission-boundary")
                raise Blocked("Product reports Downloads unavailable or access denied")
            return not any(s in text for s in ("正在连接下载文件夹", "启用文件板后开始收录"))
        wait_for(connected, "Real watcher did not finish connection", 15)
        tree("collection-enabled")
        report["activeStore"] = [str(p.relative_to(support)) for p in product_stores()]
        assert len(report["activeStore"]) == 1, "No unique active product storage root"
        time.sleep(3)
        assert not file_copies("baseline"), "Opt-in incorrectly imported pre-existing history"

        class Receiver(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_GET(self):
                kind = self.path.removeprefix("/download/")
                if kind not in ("enabled", "disabled"):
                    self.send_error(404); return
                data = payloads[kind]
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Disposition", 'attachment; filename="' + files[kind] + '"')
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                report["requests"].append({"kind": kind, "userAgent": self.headers.get("User-Agent", ""),
                                           "size": len(data), "sha256": hashlib.sha256(data).hexdigest()})
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Receiver)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        profile = tmp / "chrome"
        default = profile / "Default"
        default.mkdir(parents=True)
        (default / "Preferences").write_text(json.dumps({"download": {"default_directory": str(downloads),
            "prompt_for_download": False, "directory_upgrade": True}, "browser": {"has_seen_welcome_page": True}}))
        args = [chrome, "--user-data-dir=" + str(profile), "--no-first-run", "--no-default-browser-check",
                "--disable-background-networking", "--disable-sync", "--new-window"]
        def start_download(kind):
            url = f"http://127.0.0.1:{server.server_port}/download/{kind}"
            return subprocess.Popen([str(x) for x in args + [url]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        def download_completed(kind):
            wait_for(lambda: any(r["kind"] == kind and "Chrome/" in r["userAgent"] for r in report["requests"]),
                     f"No genuine Chrome HTTP request for {kind}", 25)
            wait_for(lambda: check_original(kind), f"Chrome did not write complete {kind} download", 25)
        browser = start_download("enabled")
        download_completed("enabled")
        expected_hash = hashlib.sha256(payloads["enabled"]).hexdigest()
        wait_for(lambda: file_copies("enabled"), "Downloaded original arrived but the active product did not save a copy", 30, RuntimeError)
        copies = file_copies("enabled")
        assert len(copies) == 1 and copies[0]["sha256"] == expected_hash and copies[0]["size"] == len(payloads["enabled"])
        assert check_original("enabled")
        report["enabledCopy"] = copies[0]
        save()
        action("activate")
        click("main-nav-library")
        click("settings-nav-fileArchive")
        wait_for(lambda: contains_name(tree(), files["enabled"]), "Saved copy not displayed by actual file warehouse", 15, RuntimeError)
        assert node("file-archive-item-" + copies[0]["record"], tree()) is not None or contains_name(tree(), files["enabled"])
        tree("warehouse-enabled-download")
        if access.get("screenCapture"):
            command(["/usr/sbin/screencapture", "-x", out / "warehouse-enabled-download.png"], check=False)

        settings()
        assert state_switch(ident, True)
        click(ident)
        wait_for(lambda: state_switch(ident, False), "Opt-out did not settle", error=RuntimeError)
        watching_requested = False
        second = start_download("disabled")
        download_completed("disabled")
        # The production collector waits 2 seconds for quiescence; allow several
        # intervals after actual Chrome completion, not a synthetic file write.
        time.sleep(7)
        assert not file_copies("disabled"), "Disabled automatic collection still saved a file"
        assert not file_copies("baseline") and check_original("baseline")
        assert file_copies("enabled") == copies and check_original("enabled") and check_original("disabled")
        report["disabledCopyCount"] = len(file_copies("disabled"))
        report["baselineCopyCount"] = len(file_copies("baseline"))
        report["originalHashes"] = {k: hashlib.sha256((downloads / name).read_bytes()).hexdigest() for k, name in files.items()}
        tree("collection-disabled")
        report["status"] = "PASS"
    except Blocked as e:
        report.update(status="BLOCKED", error=str(e))
    except Exception as e:
        report.update(status="FAIL", error=repr(e))
    finally:
        if pid is not None:
            try:
                if watching_requested:
                    settings()
                    if state_switch("settings-file-downloads", True):
                        click("settings-file-downloads")
                        wait_for(lambda: state_switch("settings-file-downloads", False), "Cleanup opt-out not confirmed")
                quit_normally()
            except Exception as e:
                report["cleanupError"] = str(e)
                if report["status"] == "PASS":
                    report["status"] = "FAIL"
        if server is not None:
            server.shutdown()
        if browser is not None and browser.poll() is None:
            browser.terminate()
            try:
                browser.wait(timeout=10)
            except subprocess.TimeoutExpired:
                browser.kill(); browser.wait()
        # The runner is disposable; never touch other Downloads files.
        save()
        print("REAL_DOWNLOAD_RECEIPT " + json.dumps(report, ensure_ascii=False))
    raise SystemExit(0 if report["status"] == "PASS" else 2)

if __name__ == "__main__":
    main()
