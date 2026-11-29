#!/usr/bin/env python3
"""Run native visual acceptance with real, restored CI display preferences."""
from __future__ import annotations

import json
import math
import os
from pathlib import Path
import subprocess
import sys
import time


def wallpaper_options_match(original: dict | None, restored: dict | None) -> bool:
    if not isinstance(original, dict) or not isinstance(restored, dict) or original.keys() != restored.keys():
        return False
    for key, value in original.items():
        actual = restored[key]
        if isinstance(value, dict) and value.keys() == {"colorRGBA"}:
            if not isinstance(actual, dict) or actual.keys() != {"colorRGBA"}:
                return False
            expected_rgba, actual_rgba = value["colorRGBA"], actual["colorRGBA"]
            if (not isinstance(expected_rgba, list) or not isinstance(actual_rgba, list)
                    or len(expected_rgba) != 4 or len(actual_rgba) != 4):
                return False
            # NSColor's device-RGB encode/decode can round through Float precision.
            # Only its four normalized components receive this absolute roundtrip tolerance.
            if not all(type(a) in (int, float) and type(b) in (int, float)
                       and math.isfinite(a) and math.isfinite(b)
                       and math.isclose(a, b, rel_tol=0.0, abs_tol=1e-6)
                       for a, b in zip(expected_rgba, actual_rgba)):
                return False
        elif type(value) is not type(actual) or value != actual:
            return False
    return True


def main() -> int:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Environment preparation is restricted to disposable GitHub Actions runners.")
    if len(sys.argv) < 2:
        raise SystemExit("Usage: environment.py <candidate.app> [run.py arguments]")
    repo = Path(__file__).resolve().parents[3]
    output = repo / "build/sidebar-desktop-evidence"
    output.mkdir(parents=True, exist_ok=True)
    helper = output / "native-environment"
    receipt = {"schema": 2, "status": "RUNNING", "commands": [], "requestedResolution": [1920, 1080],
               "scope": "Disposable GitHub Actions login session; public macOS APIs; no user-device changes"}
    original = None
    preference = None
    preference_attempted = False
    mode_attempted = False
    wallpaper_attempted = False
    original_wallpaper = None
    selected_wallpaper = None

    def run(command: list[str], *, check: bool = True, timeout: int = 90) -> subprocess.CompletedProcess:
        result = subprocess.run(command, cwd=repo, capture_output=True, text=True, timeout=timeout)
        receipt["commands"].append({"argv": command, "exitCode": result.returncode, "stderr": result.stderr[-2000:]})
        if check and result.returncode:
            raise RuntimeError(f"Command failed ({result.returncode}): {command[0]}: {result.stderr[-1000:]}")
        return result

    def native(command: str = "query") -> dict:
        return json.loads(run([str(helper), command]).stdout)

    def mode_matches(state: dict, mode: dict) -> bool:
        current = state.get("currentMode", {})
        return current.get("id") == mode["id"] and all(
            state.get(key, {}).get("width") == mode["width"]
            and state.get(key, {}).get("height") == mode["height"]
            for key in ("currentMode", "displayBounds", "screenFrame"))

    def wallpaper_matches(state: dict, image: dict) -> bool:
        active_image = state.get("wallpaper") or {}
        return (active_image.get("readable") is True and bool(active_image.get("path"))
                and Path(active_image["path"]).resolve() == Path(image["path"]).resolve())

    def usable_wallpaper(image: dict | None) -> bool:
        return bool(image and image.get("readable") is True and image.get("width", 0) >= 1024
                    and image.get("height", 0) >= 576 and "solid colors" not in image["path"].lower())

    def set_mode(mode: dict, key: str) -> None:
        result = run([str(helper), "set", str(mode["id"])], check=False)
        receipt[key] = json.loads(result.stdout)
        if result.returncode or receipt[key].get("setModeResult") != 0:
            raise RuntimeError(f"Session display configuration failed; see {key} in environment.json.")

    def set_wallpaper(image: dict, key: str, options: dict | None = None) -> None:
        command = [str(helper), "set-wallpaper", image["path"]]
        if options is not None:
            command.append(json.dumps(options, separators=(",", ":")))
        result = run(command, check=False)
        receipt[key] = json.loads(result.stdout)
        if result.returncode or receipt[key].get("setWallpaperResult") != "success":
            raise RuntimeError(f"Public desktop image API failed; see {key} in environment.json.")

    try:
        run(["xcrun", "swiftc", "-swift-version", "5", str(Path(__file__).with_name("Environment.swift")), "-o", str(helper)])
        original = native("inventory")
        original_wallpaper = original.get("wallpaper")
        observed = run(["defaults", "read", "com.apple.universalaccess", "reduceTransparency"], check=False)
        preference = observed.stdout.strip() if observed.returncode == 0 else None
        if preference is not None and preference.lower() not in ("0", "1", "true", "false", "yes", "no"):
            raise RuntimeError("Original reduceTransparency preference is not a boolean; no changes made.")
        receipt["original"] = {"native": original, "reduceTransparencyPreference": preference}
        eligible = [mode for mode in original["availableModes"] if mode["width"] == 1920 and mode["height"] == 1080]
        selected = max(eligible, key=lambda mode: (mode["pixelWidth"], mode["refreshRate"])) if eligible else None
        receipt["resolutionSupported"] = selected is not None
        if selected is None:
            raise RuntimeError("This runner offers no 1920×1080 mode; desktop visual acceptance needs a supported display.")
        receipt["selectedMode"] = selected
        if not mode_matches(original, selected):
            mode_attempted = True
            set_mode(selected, "modeChange")
        candidates = [image for image in original.get("wallpaperCandidates", []) if usable_wallpaper(image)]
        if usable_wallpaper(original_wallpaper) and original_wallpaper["path"].startswith("/System/Library/"):
            selected_wallpaper = original_wallpaper
        elif candidates:
            selected_wallpaper = min(candidates, key=lambda image: (
                "defaultdesktop" not in image["path"].lower(),
                "sequoia" not in image["path"].lower(),
                abs(image["width"] / image["height"] - 16 / 9), image["path"]))
        if selected_wallpaper is None:
            raise RuntimeError("No readable built-in macOS desktop image is available; see the wallpaper inventory.")
        receipt["selectedWallpaper"] = selected_wallpaper
        receipt["originalWallpaperRestorable"] = bool(original_wallpaper and original_wallpaper.get("readable"))
        if not wallpaper_matches(original, selected_wallpaper):
            wallpaper_attempted = True
            set_wallpaper(selected_wallpaper, "wallpaperChange")
        if not receipt["originalWallpaperRestorable"]:
            receipt["wallpaperRestorePolicy"] = (
                "Original wallpaper URL is nil or unreadable. NSWorkspace requires a readable file URL and cannot "
                "restore that state. The selected built-in wallpaper is confined to this disposable CI runner; "
                "the runner is destroyed after the job. No private wallpaper preferences are modified.")
        preference_attempted = True
        run(["defaults", "write", "com.apple.universalaccess", "reduceTransparency", "-bool", "false"])
        for _ in range(20):
            active = native()  # Fresh process verifies the session survived the configuring helper's exit.
            if (active["reduceTransparency"] is False and mode_matches(active, selected)
                    and wallpaper_matches(active, selected_wallpaper)):
                break
            time.sleep(0.3)
        receipt["active"] = active
        if not mode_matches(active, selected):
            raise RuntimeError("The requested 1920×1080 session configuration did not persist in a fresh process.")
        if active["reduceTransparency"] is not False:
            raise RuntimeError("Native NSWorkspace still reports Reduce Transparency; visual acceptance was not started.")
        if not wallpaper_matches(active, selected_wallpaper):
            raise RuntimeError("The selected built-in wallpaper was not observed by a fresh native process.")
        # Preserve unedited WindowServer pixels before the owned document cohort opens.
        time.sleep(1)
        run(["/usr/sbin/screencapture", "-x", "-D", "1", str(output / "environment-desktop.png")])
        capture = run([sys.executable, str(Path(__file__).with_name("run.py")), *sys.argv[1:]], check=False, timeout=540)
        (output / "environment-capture.log").write_text(capture.stdout + capture.stderr)
        if capture.returncode:
            raise RuntimeError(f"Native desktop acceptance exited {capture.returncode}; see environment-capture.log.")
        host = json.loads((output / "native/native-desktop-visual-receipt.json").read_text())
        receipt["hostObserved"] = {"reduceTransparency": host.get("reducesTransparency"), "display": host.get("display")}
        if host.get("reducesTransparency") is not False:
            raise RuntimeError("The running Host did not observe normal transparency; captures are not glass acceptance.")
        if host.get("display", {}).get("width") != 1920 or host.get("display", {}).get("height") != 1080:
            raise RuntimeError("The running Host did not observe 1920×1080; these captures cannot pass desktop acceptance.")
        receipt["afterCapture"] = native()
        if (not mode_matches(receipt["afterCapture"], selected)
                or not wallpaper_matches(receipt["afterCapture"], selected_wallpaper)):
            raise RuntimeError("The selected display mode or built-in wallpaper changed during desktop acceptance.")
        receipt["status"] = "PASS"
    except (Exception, KeyboardInterrupt) as error:
        receipt["status"] = "FAIL"
        receipt["error"] = str(error)
    finally:
        failures = []
        if wallpaper_attempted and original_wallpaper and original_wallpaper.get("readable"):
            try:
                set_wallpaper(original_wallpaper, "wallpaperRestore", original.get("wallpaperOptions", {}))
            except Exception as error:
                failures.append(str(error))
        if preference_attempted:
            restore = ["defaults", "delete", "com.apple.universalaccess", "reduceTransparency"] if preference is None else [
                "defaults", "write", "com.apple.universalaccess", "reduceTransparency", "-bool",
                "true" if preference.lower() in ("1", "true", "yes") else "false"]
            try:
                run(restore)
            except Exception as error:
                failures.append(str(error))
        if mode_attempted and original:
            try:
                set_mode(original["currentMode"], "modeRestore")
            except Exception as error:
                failures.append(str(error))
        if original:
            try:
                for _ in range(10):
                    restored = native()
                    if (restored["reduceTransparency"] == original["reduceTransparency"]
                            and mode_matches(restored, original["currentMode"])
                            and (not original_wallpaper or not original_wallpaper.get("readable")
                                 or wallpaper_matches(restored, original_wallpaper))):
                        break
                    time.sleep(0.3)
                observed = run(["defaults", "read", "com.apple.universalaccess", "reduceTransparency"], check=False)
                final_preference = observed.stdout.strip() if observed.returncode == 0 else None
                receipt["restored"] = {"native": restored, "reduceTransparencyPreference": final_preference}
                if not mode_matches(restored, original["currentMode"]):
                    failures.append("Original display mode was not restored.")
                if restored["reduceTransparency"] != original["reduceTransparency"] or final_preference != preference:
                    failures.append("Original transparency preference/policy was not restored.")
                if original_wallpaper and original_wallpaper.get("readable"):
                    if not wallpaper_matches(restored, original_wallpaper):
                        failures.append("Original desktop image was not restored.")
                    if not wallpaper_options_match(original.get("wallpaperOptions"), restored.get("wallpaperOptions")):
                        failures.append("Original desktop image options were not restored.")
            except Exception as error:
                failures.append(str(error))
        if failures:
            receipt["status"] = "FAIL"
            receipt["restoreErrors"] = failures
        (output / "environment.json").write_text(json.dumps(receipt, indent=2) + "\n")
        print(json.dumps({"environmentStatus": receipt["status"], "receipt": str(output / "environment.json")}))
    return 0 if receipt["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
