"""Normal LaunchServices install, register/readback/unregister on an owned runner."""
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import select
import subprocess
import tempfile
import time


class Blocked(RuntimeError):
    pass


def main():
    assert platform.system() == "Darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
    original = Path(os.environ["NEARPANE_CANDIDATE_APP"]).resolve()
    app = Path("/Applications/Nearpane.app")
    expected = os.environ["NEARPANE_EXPECTED_SOURCE"]
    out = Path("evidence/installed-login").resolve()
    out.mkdir(parents=True, exist_ok=False)
    temporary = Path(tempfile.mkdtemp(prefix="nearpane-installed-login-"))
    helper = temporary / "native-control"
    actions = []
    report = {"status": "IN_PROGRESS", "source": expected, "actions": actions,
              "scope": "Unmodified signed Stable candidate installed in Applications and launched normally by LaunchServices on a disposable macOS user. Register/status/unregister; no reboot or notarization claim."}
    pid = None
    registration_requested = False
    access = {}

    def save():
        (out / "receipt.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")

    def command(argv, timeout=15, check=True):
        return subprocess.run([str(x) for x in argv], capture_output=True, text=True,
                              timeout=timeout, check=check)

    def action(operation, **kwargs):
        req = {"operation": operation, **kwargs}
        if pid is not None:
            req.update(pid=pid, bundlePath=str(app))
        path = temporary / "request.json"
        path.write_text(json.dumps(req))
        result = command([helper, path], check=False)
        value = json.loads(result.stdout or "{}")
        entry = {"operation": operation, "identifier": kwargs.get("identifier"),
                 "at": time.time(), "exit": result.returncode}
        if operation != "tree":
            entry["result"] = value
        actions.append(entry)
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

    def wait_for(fn, message, seconds=12):
        deadline = time.monotonic() + seconds
        while True:
            result = fn()
            if result:
                return result
            if time.monotonic() >= deadline:
                raise Blocked(message)
            time.sleep(.2)

    def click(ident):
        action("activate")
        wait_for(lambda: node(ident), "Missing control " + ident)
        action("click", identifier=ident)

    def pids():
        result = command(["/usr/bin/pgrep", "-x", "NearpaneHost"], check=False)
        return [int(s) for s in result.stdout.split() if s.isdecimal()]

    def launch():
        nonlocal pid
        assert not pids(), "An existing Host prevents a unique normal launch"
        command(["/usr/bin/open", str(app)])
        ids = wait_for(pids, "Normal LaunchServices launch produced no Host", 20)
        assert len(ids) == 1, ids
        pid = ids[0]
        commandline = command(["/bin/ps", "-p", pid, "-o", "comm="]).stdout.strip()
        assert commandline == str(app / "Contents/MacOS/NearpaneHost"), commandline
        report.setdefault("launches", []).append({"pid": pid, "path": commandline,
                                                  "method": "open /Applications/Nearpane.app"})
        action("activate")
        wait_for(lambda: node("main-nav-settings") or node("product-permission-guidance-close"),
                 "Normal main window did not appear", 20)
        if node("product-permission-guidance-close"):
            click("product-permission-guidance-close")
        save()

    def general():
        click("main-nav-settings")
        click("settings-nav-general")
        return wait_for(lambda: ready_switch(), "Login switch did not finish its real service read")

    def ready_switch():
        result = node("settings-login-item")
        return result if result and result.get("AXEnabled") else None

    def state(label):
        nodes = tree(label)
        switch = node("settings-login-item", nodes)
        assert switch and switch.get("AXEnabled"), "Login switch is unavailable"
        values = [str(n.get(k, "")) for n in nodes for k in ("AXTitle", "AXDescription", "value")]
        text = "\n".join(values)
        result = {"switch": switch, "approvalRequired": "在系统设置中允许" in text,
                  "operationFailed": "未能更改登录启动" in text,
                  "wrongLocationGuidance": "请将 Nearpane 放入" in text}
        report[label] = result
        save()
        assert not result["wrongLocationGuidance"], "Installed app displays incorrect location guidance"
        assert not result["operationFailed"], "Real SMAppService operation failed"
        return result

    def system_readback(label):
        result = command(["/usr/bin/sfltool", "dumpbtm"], timeout=25, check=False)
        lines = result.stdout.splitlines()
        keep = set()
        for i, line in enumerate(lines):
            if "com.holdsnow.nearpane" in line or str(app) in line:
                keep.update(range(max(0, i - 10), min(len(lines), i + 12)))
        report[label] = {"exit": result.returncode,
                         "matchingSystemRecordExcerpt": [lines[i] for i in sorted(keep)],
                         "scope": "Read-only matching background-item records; UI status comes from the app's SMAppService read."}
        save()

    def wait_login(expected_value, label):
        deadline = time.monotonic() + 12
        consecutive = 0
        while time.monotonic() < deadline:
            nodes = tree()
            current = node("settings-login-item", nodes)
            texts = "\n".join(str(n.get(k, "")) for n in nodes
                              for k in ("AXTitle", "AXDescription", "value"))
            if "未能更改登录启动" in texts:
                return state(label)  # Preserve the actual failed operation before raising.
            expected_values = (1, True, "1", "true") if expected_value else (0, False, "0", "false")
            if current and current.get("AXEnabled") and current.get("value") in expected_values:
                consecutive += 1
                if consecutive >= 2:
                    return state(label)
            else:
                consecutive = 0
            time.sleep(.2)
        raise RuntimeError(f"Requested real login state {expected_value} did not settle")

    def quit_normally(label):
        nonlocal pid
        if pid is None:
            return
        original_pid = pid
        flags = 0x80000000 | 0x04000000
        with closing(select.kqueue()) as queue:
            queue.control([select.kevent(pid, filter=select.KQ_FILTER_PROC,
                          flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=flags)], 0, 0)
            action("press", identifier="terminate:")
            events = queue.control([], 1, 25)
        actual = [{"pid": e.ident, "flags": e.flags, "fflags": e.fflags,
                   "waitStatus": e.data} for e in events]
        report[label] = actual
        save()
        assert events and events[0].ident == original_pid and events[0].fflags & flags == flags and events[0].data == 0, "Normal app quit did not finish"
        pid = None

    try:
        assert not app.exists(), "Do not replace any existing installed application"
        assert not pids(), "Do not alter an existing Host"
        command(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework",
                 "ApplicationServices", "-framework", "Carbon", Path(__file__).with_name("login-native-control.m"), "-o", helper], timeout=80)
        access = action("permissions")
        report["permissions"] = access
        if not access.get("ax") or not access.get("postEvents"):
            raise Blocked("Native driver lacks Accessibility/event-posting access")
        command(["/usr/bin/ditto", original, app], timeout=30)
        command(["/usr/bin/codesign", "--verify", "--deep", "--strict", app])
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        assert info.get("NearpaneSourceRevision") == expected
        assert info.get("NearpaneReleasePreset") == "0.0.9"
        report["installedIdentity"] = {"path": str(app), "source": info["NearpaneSourceRevision"],
                                       "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
                                       "executableSHA256": hashlib.sha256((app / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()}
        launch()
        general()
        before = state("before")
        assert before["switch"].get("value") in (0, False, "0"), "Disposable user already has a registered login item"
        system_readback("systemBefore")
        registration_requested = True
        click("settings-login-item")
        registered = wait_login(1, "afterRegister")
        assert registered["switch"].get("value") in (1, True, "1"), "Registration did not appear in real service readback"
        system_readback("systemRegistered")
        if registered["approvalRequired"]:
            raise Blocked("Registration requires actual system approval; not counted as enabled")
        click("settings-nav-permissions")
        click("settings-nav-general")
        wait_for(ready_switch, "Reopened General did not finish service readback")
        assert state("afterPageReload")["switch"].get("value") in (1, True, "1")
        if access.get("screenCapture"):
            command(["/usr/sbin/screencapture", "-x", out / "registered.png"])
        click("settings-login-item")
        assert wait_login(0, "afterUnregister")["switch"].get("value") in (0, False, "0")
        registration_requested = False
        system_readback("systemUnregistered")
        quit_normally("firstNormalExit")
        launch()
        general()
        assert state("afterNormalRelaunch")["switch"].get("value") in (0, False, "0")
        report["status"] = "PASS"
    except Blocked as error:
        report.update(status="BLOCKED", error=str(error))
    except Exception as error:
        report.update(status="FAIL", error=str(error))
    finally:
        if pid is not None:
            try:
                if registration_requested:
                    general()
                    current = ready_switch()
                    if current and current.get("value") in (1, True, "1"):
                        click("settings-login-item")
                        report["cleanupLoginOff"] = wait_login(0, "cleanupLoginState")["switch"].get("value") in (0, False, "0")
                quit_normally("finalNormalExit")
            except Exception as error:
                report["cleanupError"] = str(error)
                if report["status"] == "PASS":
                    report["status"] = "FAIL"
        save()
        print("INSTALLED_LOGIN_RECEIPT " + json.dumps(report, ensure_ascii=False))
    raise SystemExit(0 if report["status"] == "PASS" else 2)


if __name__ == "__main__":
    main()
