"""Additional signed desktop checks after the 133 module resources go live."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
base = SimpleNamespace(**runpy.run_path(str(HERE / "signed-stable-133.py")))
up, require, SOURCE = base.up, base.require, base.SOURCE
ID = up.install.RIFTLET
ENABLE = "module-enabled-" + ID
DOWNLOAD = "module-download-" + ID
ACTION = "module-actions-" + ID


class Live(base.Reader):
    control = up.Upgrade.control
    tree = up.Upgrade.tree
    node = up.Upgrade.node
    press = up.Upgrade.press

    def snapshot(self, stage):
        self.run(stage, ["screencapture", "-x", self.output / (stage + ".png")], required=False)
        self.write(stage + ".json", self.tree())

    def click(self, operation, **params):
        status, data = self.control(operation, **params)
        self.receipt.setdefault("nativeActions", []).append(dict(operation=operation, exit=status,
                                                                receipt=data, **params))
        self.save()
        require(status == 0, "Unconfirmed native action " + operation)

    def enabled(self, value):
        return (self.node(ENABLE) or {}).get("value") in (value, str(value))

    def install_module(self, directory, phase):
        require(not directory.exists(), "Expected empty module slot")
        self.press(DOWNLOAD)
        receipt = directory / "install-receipt.json"
        up.until(lambda: self.node(ENABLE) and receipt.is_file(), 60, "No production installation receipt")
        item, = [m for m in self.catalog["modules"] if m["id"] == ID]
        doc = self.read_json(receipt)
        require(doc["id"] == ID and doc["archiveSHA256"] == item["sha256"] and doc["version"] == "0.0.13",
                "Installed bytes differ from approved signed catalog")
        self.signature(directory / item["bundleName"], item["bundleIdentifier"])
        self.receipt[phase] = dict(installReceipt=doc, url=item["url"], transportOverride=False)
        if self.enabled(0):
            self.press(ENABLE)
        up.until(lambda: self.enabled(1), 15, "Installed module not enabled")
        self.snapshot(phase)
        self.receipt["checks"][phase] = "PASS"
        self.save()

    def modules(self):
        profile = self.profile()
        directory = Path(profile["root"]) / "generations" / profile["active"] / "Nearpane/Modules/Installed" / ID
        self.controller = self.work / "native-control"
        self.run("compile_control", ["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework",
                 "ApplicationServices", "-framework", "Carbon", base.ACCEPT / "stable-maturity/native-control.m",
                 "-o", self.controller], timeout=90)
        if not self.node("main-nav-modules"):
            self.run("open_main", ["open", self.app])
        self.press("main-nav-modules")
        self.install_module(directory, "productionInstall")
        self.press(ENABLE)
        up.until(lambda: self.enabled(0), 15, "Module was not disabled")
        self.receipt["checks"]["disabled"] = "PASS"
        anchor = up.until(lambda: self.node(ACTION), 12, "No owned menu trigger")
        self.click("click", identifier=ACTION)
        self.snapshot("menu")
        self.click("ownedMenuChoice", anchor=anchor["frame"], title="卸载模块")

        def confirmation():
            return len([n for n in self.tree() if n.get("role") == "AXButton" and "frame" in n and
                        n.get("AXEnabled", True) and "卸载模块" in (n.get("AXTitle"), n.get("AXDescription"))]) == 1

        up.until(confirmation, 12, "No unambiguous confirmation")
        self.snapshot("confirmation")
        self.click("click", identifier="卸载模块")
        up.until(lambda: not directory.exists() and self.node(DOWNLOAD), 25, "Module was not removed")
        self.receipt["checks"]["uninstalled"] = "PASS"
        self.install_module(directory, "productionReinstall")
        os.environ.update(APP=str(self.app), USAGE_SOURCE=SOURCE, USAGE_VERSION="0.0.13", USAGE_BUILD="133")
        out = self.output / "camera"
        result = subprocess.run(["python3", HERE / "camera-133.py", self.app, out], timeout=270)
        camera = json.loads((out / "receipt.json").read_bytes())
        self.receipt["camera"] = {k: camera[k] for k in
                                  ("status", "permissionGuidance", "realScreenshotCollection", "osGrantTransition")}
        self.save()
        require(result.returncode == 0 and camera["status"] == "PASS", "Camera branch unverified")
        if camera["realScreenshotCollection"] == "PASS":
            self.receipt["checkedBranch"] = "actual screenshot"
        else:
            require(camera["realScreenshotCollection"] == "BLOCKED_PERMISSION"
                    and camera["permissionGuidance"] == "PASS", "No verified permission response")
            self.receipt["checkedBranch"] = "permission guidance only"

    def boundary(self):
        out = self.output / "windows"
        result = subprocess.run(["python3", base.ACCEPT / "public-boundary-107.py", self.app, "--version", "0.0.13",
                                 "--build", "133", "--expected-source", SOURCE, "--temporarily-hide-other-apps",
                                 "--output", out], timeout=540)
        report = json.loads((out / "receipt.json").read_bytes())
        self.receipt["windowTest"] = {k: report.get(k) for k in
                                      ("sourceRevision", "hostAccessibility", "checks", "status", "error", "cleanup")}
        self.save()
        require(result.returncode == 0 and report["status"] == "PASS" and report["sourceRevision"] == SOURCE
                and report["cleanup"]["complete"], report.get("error") or "Window restoration unconfirmed")
        self.receipt["checks"]["ordinaryWindowsAndExitRestoration"] = "PASS"


def main(mode):
    require(sys.platform == "darwin" and os.getenv("GITHUB_ACTIONS") == "true"
            and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted" and os.getenv("GITHUB_REPOSITORY") == up.REPO
            and not os.getenv("GH_TOKEN") and not os.getenv("GITHUB_TOKEN") and mode in ("module", "boundary")
            and subprocess.check_output(["git", "-C", "candidate", "rev-parse", "HEAD"], text=True).strip() == SOURCE,
            "Only run on uncredentialed ephemeral desktops with fixed checkout")
    app = Live(SimpleNamespace(expected_source=SOURCE, output=Path("evidence") / mode))
    app.receipt.update(scope=mode, notTested=["production host upgrade", "OS permission grant transition"])
    try:
        app.prepare()
        try:
            if mode == "module":
                app.modules()
        finally:
            if app.active_identity is not None:
                app.terminate("normal-quit")
                app.receipt["checks"]["normalExitAndWriterRelease"] = "PASS"
                app.save()
        if mode == "boundary":
            app.boundary()
        app.receipt["status"] = "PASSED_SCOPED_BRANCH_ONLY"
    except Exception as exc:
        app.receipt.update(status="INCOMPLETE", reason=str(exc)[:500])
        raise
    finally:
        app.save()


if __name__ == "__main__":
    main(sys.argv[1])
