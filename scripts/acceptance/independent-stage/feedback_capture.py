"""Observe the acceptance Host independently and join frame evidence after it exits."""
import json
import math
from pathlib import Path
import subprocess
import time


def prepare(output, env):
    if env.get("NEARPANE_R4_FEEDBACK_FRAMES") != "1":
        return None
    binary = output / "feedback-frames"
    with (output / "feedback-observer-build.log").open("x") as log:
        try:
            here = Path(__file__).resolve().parent
            header = here / "r4-signed-host.h"
            diagnostic = []
            if env.get("NEARPANE_R4_FEEDBACK_SPACE_DIAGNOSTICS") == "1":
                source = here.parents[2] / "Sources/CReadOnlySpaces"
                reader = output / "feedback-space-reader.o"
                compile_reader = subprocess.run(["xcrun", "clang", "-c", source / "ReadOnlySpaces.c",
                    "-I", source / "include", "-o", reader], env=env, stdout=log, stderr=subprocess.STDOUT, timeout=30)
                if compile_reader.returncode != 0:
                    return None
                header = output / "feedback-space-reader.h"
                header.write_text('#include "ReadOnlySpaces.h"\n#import "r4-signed-host.h"\n')
                diagnostic = ["-D", "R4_FEEDBACK_SPACE_DIAGNOSTICS", "-Xcc", "-I" + str(source / "include"),
                              "-Xcc", "-I" + str(here), reader]
            build = subprocess.run(["xcrun", "swiftc", "-O", "-parse-as-library", "-D", "R4_SIGNED_OBSERVER",
                                "-import-objc-header", header, *diagnostic, here / "feedback-frames.swift", "-o", binary],
                                   env=env, stdout=log, stderr=subprocess.STDOUT, timeout=60)
        except (OSError, subprocess.TimeoutExpired) as error:
            log.write(str(error))
            return None
    return binary if build.returncode == 0 else None


def start(stack, binary, pid, output):
    frames = stack.enter_context((output / "feedback-frames.jsonl").open("x"))
    errors = stack.enter_context((output / "feedback-observer.log").open("x"))
    try:
        worker = subprocess.Popen([binary, str(pid), output], stdout=frames, stderr=errors)
    except OSError as error:
        errors.write(str(error))
        return

    def stop():
        began = time.monotonic()
        forced = False
        try:
            worker.wait(timeout=1)
        except subprocess.TimeoutExpired:
            forced = True
            worker.kill()
            worker.wait()
        with (output / "feedback-observer-exit.json").open("x") as receipt:
            json.dump({"observerPID": worker.pid, "hostPID": pid, "exit": worker.returncode,
                       "waitBeganMonotonic": began, "reapedMonotonic": time.monotonic(), "forcedKill": forced}, receipt)
    stack.callback(stop)


def document(path):
    try:
        value = json.loads(path.read_bytes())
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def read(directory):
    try:
        with (directory / "feedback-frames.jsonl").open() as stream:
            frames = []
            for line in stream:
                try:
                    value = json.loads(line)
                except ValueError:
                    continue
                if isinstance(value, dict) and value.get("status") in ("FRAME", "FRAME_WITHOUT_TARGET_PANEL"):
                    frames.append(value)
    except OSError:
        return None
    presses = []
    for file in directory.glob("r4-press-*.request.json"):
        req = document(file)
        receipt = file.with_name(file.name.replace(".request.json", ".result.json"))
        if Path(str(req.get("result", ""))).name == receipt.name and req.get("schema") == 1:
            presses.append((req, document(receipt), receipt.name))
    return frames, presses


def finite(x):
    return type(x) in (int, float) and math.isfinite(x)


def rectangle(value):
    return (isinstance(value, list) and len(value) == 4 and all(finite(x) for x in value)
            and value[2] > 0 and value[3] > 0)


def feedback(evidence, nonce, press, admitted, stop):
    """Measure the original group's border on physical frames around its actual AX press."""
    if not evidence or not isinstance(nonce, str) or not admitted or admitted.get("running") is not False:
        return None
    frames, presses = evidence
    start, group, accepted = press.get("inputUptime"), press.get("group"), admitted.get("uptime")
    if not isinstance(group, str) or not group or press.get("route") != "externalAXPress":
        return None
    if not all(finite(x) for x in (start, accepted, stop)) or not start <= accepted < stop:
        return None
    matches = [(req, res, name) for req, res, name in presses
               if req.get("nonce") == res.get("nonce") == nonce and res.get("inputUptime") == start]
    if len(matches) != 1:
        return None
    req, res, name = matches[0]
    host, button, key = req.get("host"), res.get("prePress"), res.get("selectedIdentifier")
    if (not isinstance(host, dict) or not isinstance(button, dict) or not isinstance(key, str)
            or not isinstance(req.get("identifiers"), list) or key not in req["identifiers"] or key != button.get("identifier")
            or res.get("status") != "ISSUED" or res.get("issued") is not True or res.get("axError") != 0
            or not all(button.get(k) is True for k in ("sameRetainedPanel", "sameOriginalElement", "insidePanel", "ownerMatches"))):
        return None
    panel, bounds = res.get("prePressPanelFrame"), button.get("frame")
    if not rectangle(panel) or not rectangle(bounds):
        return None
    if key not in ("native-held-group:" + group, "stage-group-select:" + group):
        card = button.get("enclosingGroupCard")
        if (press.get("exactMember") is not True or press.get("selectedIdentifier") != key or not key.startswith("native-space-window:") or
                type(press.get("window")) is not int or key.rsplit(":", 1)[-1] != str(press["window"]) or
                not isinstance(card, dict) or card.get("identifier") != "native-window-group:" + group or
                card.get("ownerPID") != host.get("pid") or card.get("sameRetainedPanel") is not True or
                not rectangle(card.get("frame"))):
            return None
        cx, cy, cw, ch = card["frame"]
        bx, by, bw, bh = bounds
        if not (cx <= bx and bx+bw <= cx+cw and cy <= by and by+bh <= cy+ch):
            return None
        bounds = card["frame"]
    x, y, w, h = bounds
    if (x != panel[0] or w != panel[2] or y < panel[1] or y+h > panel[1]+panel[3]
            or w < 96 or h < 40 or y != round(y) or h != round(h)):
        return None
    # Both streams show the same physical display. The control omits exactly the original panel.
    # Only an identical WindowServer display tick can establish what that panel contributed.
    controls = {}
    for frame in frames:
        if frame.get("status") == "FRAME_WITHOUT_TARGET_PANEL" and type(frame.get("ticks")) is int:
            control_key = (frame.get("captureID"), frame["ticks"])
            controls[control_key] = frame if control_key not in controls else None
    baseline = None
    last_ticks = 0
    for frame in frames:
        if frame.get("status") == "FRAME_WITHOUT_TARGET_PANEL":
            continue
        low, high, ticks = frame.get("low"), frame.get("high"), frame.get("ticks")
        if not all(finite(v) for v in (low, high)) or low > high or high-low > .001 or high < start-1:
            continue
        if low >= stop:
            break
        strip = frame.get("strip")
        if (frame.get("nonce") != nonce or any(frame.get(k) != host.get(k) or type(host.get(k)) != int or host[k] <= 0
                                               for k in ("pid", "birth", "number"))
                or frame.get("panel") != panel or not rectangle(strip) or strip[2] != 60
                or not (x+12 <= strip[0] and strip[0]+60 <= x+w-12 and strip[1] <= y and y+h <= strip[1]+strip[3])
                or type(ticks) != int or ticks <= last_ticks or not finite(frame.get("callback"))
                or not low <= frame["callback"] < low + .15 or any(not isinstance(frame.get(k), list)
                        for k in ("top", "bottom", "lightTop", "lightBottom", "hid")) or len(frame["hid"]) != 5):
            baseline = None
            continue
        last_ticks = ticks
        # The 1.4/2 pt border is inset. Both opposing edges must show nine
        # periodic strokes at their original position, with matching clean baseline.
        top = any(pixel in frame["top"] for pixel in (y, y+1))
        bottom = any(pixel in frame["bottom"] for pixel in (y+h-1, y+h-2))
        light_top = any(pixel in frame["lightTop"] for pixel in (y, y+1))
        light_bottom = any(pixel in frame["lightBottom"] for pixel in (y+h-1, y+h-2))
        if frame.get("requiresPanelExclusion", False) is True:
            control = controls.get((frame.get("captureID"), ticks))
            if not control or control.get("requiresPanelExclusion") is not True or not all(
                    control.get(k) == frame.get(k) for k in ("pid", "birth", "number", "nonce", "panel", "strip", "hid")):
                baseline = None
                continue
            # Missing/stale buffers and a dash already present without the panel cannot qualify.
            if (not all(finite(control.get(k)) for k in ("low", "high", "callback")) or
                    not control["low"] <= control["high"] <= control["low"] + .001 or
                    not control["low"] <= control["callback"] < control["low"] + .15 or
                    max(low, control["low"]) > min(high, control["high"]) or
                    any(not isinstance(control.get(k), list) for k in ("top", "bottom", "lightTop", "lightBottom")) or
                    any(v in control[k] for k in ("top", "lightTop") for v in (y, y+1)) or
                    any(v in control[k] for k in ("bottom", "lightBottom") for v in (y+h-1, y+h-2))):
                baseline = None
                continue
        if high < start:
            baseline = frame if not any((top,bottom,light_top,light_bottom)) else None
        elif (baseline and low >= accepted and high < stop and ((top and bottom) or (light_top and light_bottom))
              and frame["hid"] == baseline["hid"]
              and frame["strip"] == baseline["strip"]
              and frame.get("captureID") == baseline.get("captureID")
              and frame.get("scopeRevision") == baseline.get("scopeRevision")
              and frame.get("requiresPanelExclusion", False) == baseline.get("requiresPanelExclusion", False)):
            return {"status":"OBSERVED", "durationMS":(high-start)*1000, "startUptime":start, "endUptime":high,
                    "meaning":"Upper bound at the first sampled display frame matching both pending border edges",
                    "source":"ScreenCaptureKit displayTime", "matchedPanelExclusion":frame.get("requiresPanelExclusion", False),
                    "displayTicks":ticks, "baselineTicks":baseline["ticks"],
                    "receipt":name, "button":key, "panelNumber":host["number"], "pid":host["pid"], "birth":host["birth"]}
    return None
