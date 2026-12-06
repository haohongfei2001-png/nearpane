#!/usr/bin/env python3
"""Observe the production fullscreen surface over a real disposable browser.

Runs only on the macOS GitHub Actions desktop. No browser account is opened, no
page is uploaded, no installed Host is replaced and no TCC permission is changed.
Missing browser/console/AX authority is NOT_RUN, never an inferred product pass.
"""
import argparse
import errno
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
BROWSERS = [Path("/Applications/Google Chrome.app"), Path("/Applications/Chromium.app"),
            Path("/Applications/Microsoft Edge.app")]
BROWSER_IDS = {"com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac"}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def stop_owned(child):
    if child is None:
        return {"started": False, "groupExited": True}

    def group_exists():
        child.poll()  # Reap the group leader if it has already exited.
        try:
            os.killpg(child.pid, 0)
            return True
        except ProcessLookupError:
            return False

    def drain(seconds):
        deadline = time.monotonic() + seconds
        while group_exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        return not group_exists()

    # Both children start a fresh session/process group. A browser's leader can
    # exit before its own helpers stop writing the temporary profile, so drain
    # this exact owned group even when Popen.poll() already has an exit code.
    try:
        os.killpg(child.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    forced = not drain(8)
    if forced:
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    exited = drain(5) if forced else True
    return {"started": True, "processGroup": child.pid, "exitCode": child.poll(),
            "forced": forced, "groupExited": exited}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Exact clean-source raw debug Nearpane.app, before public preset packaging")
    parser.add_argument("--output", type=Path, default=ROOT / "build/stable-006/fullscreen-browser")
    parser.add_argument("--browser", type=Path, help="An installed Chrome, Chromium or Edge application bundle")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    runner = {"schema": 1, "status": "NOT_RUN", "scope": "Actual browser native fullscreen; isolated cloud profiles",
              "sourceAppModified": False, "publicReleaseModified": False, "permissionsModified": False,
              "installedBrowserModified": False, "classificationInjected": False}
    stage = None
    browser = None
    host = None
    session = None
    status = "NOT_RUN"
    reason = None
    result = 0
    try:
        if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
            reason = "This runner requires the disposable macOS GitHub Actions desktop"
            return 0
        browser_app = (args.browser.resolve() if args.browser else next((p for p in BROWSERS if p.is_dir()), None))
        if browser_app is None:
            reason = "No installed browser with an independently disposable profile is available; Safari's shared profile was not used"
            return 0
        browser_info = plistlib.loads((browser_app / "Contents/Info.plist").read_bytes())
        if browser_info.get("CFBundleIdentifier") not in BROWSER_IDS:
            raise RuntimeError("The selected app is not a supported independently profiled browser")
        browser_binary = (browser_app / "Contents/MacOS" / browser_info["CFBundleExecutable"]).resolve(strict=True)
        source = args.app.resolve(strict=True)
        source_info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
        revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        if (source_info.get("NearpaneStageEngineSourceRevision") != revision
                or source_info.get("NearpaneStageEngineSourceState") != "clean"
                or source_info.get("NearpaneReleasePreset") is not None):
            raise RuntimeError("An exact clean-source raw debug candidate is required; do not bypass public module installation")
        # build-app.sh emits signed executable/helper images, then finishes the
        # development bundle's metadata and resources. Like experience-v24.py,
        # seal and verify the isolated fixture below; the raw input is not yet a
        # sealed distributable app. Its exact clean source identity remains bound.
        nonce = str(uuid.uuid4())
        stage = Path(tempfile.mkdtemp(prefix="nearpane-browser-fullscreen-", dir="/private/tmp"))
        app = stage / "Nearpane.app"
        subprocess.run(["ditto", "--norsrc", "--noextattr", str(source), str(app)], check=True)
        info_path = app / "Contents/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info.update(CFBundleIdentifier="com.holdsnow.nearpane.alpha", NearpaneUnifiedWorkbenchCommit=revision)
        info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
        # Keep the exact sealed desktop-reader helper and its embedded hash.
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)], check=True, capture_output=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True, capture_output=True)
        executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
        runner.update(sourceCommit=revision, sourceBinarySHA256=digest(source / "Contents/MacOS" / info["CFBundleExecutable"]),
                      fixtureBinarySHA256=digest(executable), fixtureSession=nonce,
                      browserBundleIdentifier=browser_info["CFBundleIdentifier"],
                      browserVersion=browser_info.get("CFBundleShortVersionString", "unknown"))
        session = ROOT / "build/native-acceptance" / nonce
        env = {k: v for k, v in os.environ.items() if not k.startswith("NEARPANE_")}
        env.update(NEARPANE_ACCEPTANCE_CHECKOUT=str(ROOT), NEARPANE_BROWSER_FULLSCREEN=nonce)
        title = "Nearpane Browser " + nonce
        page = stage / "owned-page.html"
        page.write_text("<!doctype html><meta charset=utf-8><title>" + title + "</title>"
                        "<style>body{font:32px system-ui;margin:8vw;background:#edf3f8;color:#24354b}</style>"
                        "<h1>Nearpane browser fullscreen fixture</h1><p>Local disposable page.</p>")
        with (output / "native.log").open("wb") as log:
            subprocess.run([str(executable), "--verify-bundled-resources", "--native-acceptance-prepare-draft", nonce],
                           cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=60)
            with (output / "browser.log").open("wb") as browser_log:
                browser = subprocess.Popen([str(browser_binary), "--user-data-dir=" + str(stage / "browser-profile"),
                    "--no-first-run", "--no-default-browser-check", "--disable-background-networking", "--disable-sync",
                    "--disable-component-update", "--disable-session-crashed-bubble", "--new-window", page.as_uri()],
                    env=env, stdout=browser_log, stderr=subprocess.STDOUT, start_new_session=True)
                write_json(session / "browser-target.json", {"nonce": nonce, "pid": browser.pid,
                    "bundleIdentifier": browser_info["CFBundleIdentifier"], "bundlePath": str(browser_app),
                    "executablePath": str(browser_binary), "pageTitle": title, "sourceCommit": revision})
                host = subprocess.Popen([str(executable), "--verify-bundled-resources", "--native-settings-readback", nonce],
                    cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
                result = host.wait(timeout=150)
        receipt = session / "browser-fullscreen/receipt.json"
        if not receipt.is_file():
            raise RuntimeError("The browser fixture did not produce a native observation receipt")
        shutil.copyfile(receipt, output / "receipt.json")
        observed = json.loads(receipt.read_text())
        status = observed.get("status", "FAIL")
        reason = observed.get("reason")
        if status not in ("PASS", "NOT_RUN") or result != 0:
            status = "FAIL"
            result = result or 3
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        status, reason, result = "FAIL", str(error), 3
    finally:
        # Preserve the primary result before cleanup. A helper's late profile
        # write must not replace the native receipt with an rmtree traceback.
        if session is not None:
            receipt = session / "browser-fullscreen/receipt.json"
            if receipt.is_file() and not (output / "receipt.json").exists():
                shutil.copyfile(receipt, output / "receipt.json")
            failure_image = session / "browser-fullscreen/failure-desktop.png"
            if failure_image.is_file():
                try:
                    shutil.copyfile(failure_image, output / failure_image.name)
                except OSError as error:
                    runner["failureScreenshotCopyError"] = str(error)
        runner.update(status=status, reason=reason, exitCode=result)
        if not (output / "receipt.json").exists():
            write_json(output / "receipt.json", {"schema": 1, "status": status, "reason": reason, "checks": []})
        write_json(output / "runner.json", runner)
        cleanup_ok = True
        for name, child in (("hostCleanup", host), ("browserCleanup", browser)):
            try:
                runner[name] = stop_owned(child)
                cleanup_ok = runner[name]["groupExited"] and cleanup_ok
            except (OSError, subprocess.SubprocessError) as error:
                runner[name] = {"started": child is not None, "error": str(error)}
                cleanup_ok = False
        if stage is not None:
            for attempt in range(3):
                try:
                    shutil.rmtree(stage)
                    break
                except FileNotFoundError:
                    break
                except OSError as error:
                    if error.errno == errno.ENOTEMPTY and attempt < 2:
                        time.sleep(0.1)
                        continue
                    runner["temporaryDirectoryCleanupError"] = str(error)
                    cleanup_ok = False
                    break
        runner["temporaryBrowserProfileRemoved"] = stage is not None and not stage.exists()
        cleanup_ok = cleanup_ok and (stage is None or runner["temporaryBrowserProfileRemoved"])
        runner["cleanupStatus"] = "PASS" if cleanup_ok else "FAIL"
        if not cleanup_ok:
            result = result or 3
        runner["exitCode"] = result
        write_json(output / "runner.json", runner)
        print(json.dumps({"status": status, "reason": reason, "cleanupStatus": runner["cleanupStatus"],
                          "receipt": str(output / "receipt.json")}))
    return result


if __name__ == "__main__":
    raise SystemExit(main())
