"""Test native border resizing while editing a note in the verified disposable host."""
import hashlib
import json
import os
import plistlib
import subprocess
import time
import uuid
from pathlib import Path

out = Path("startup/resize")
out.mkdir()
app = Path(os.environ["APP"])
tool = os.environ["INPUT_TOOL"]
def ctl(*args):
    return json.loads(subprocess.check_output([tool, *map(str, args)], timeout=8))

def log(stage, **values):
    with (out / "events.jsonl").open("a") as stream:
        print(json.dumps(dict(stage=stage, uptime=time.monotonic(), **values), ensure_ascii=False), file=stream)

def snap(stage):
    subprocess.run(["screencapture", "-x", str(out / (stage + ".png"))], check=True)

info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
pid, = [p["pid"] for p in ctl("apps", info["CFBundleIdentifier"]) if Path(p["path"]).resolve() == app.resolve()]
def node(key):
    return ctl("find", pid, "id", key)

def click(key):
    x, y, w, h = node(key)["frame"]
    for fy in (.5, .2, .8):
        point = [round(x+w/2), round(y+h*fy)]
        hit = ctl("rowhit", *point, key)
        if hit.get("pid") == pid and any(a.get("id") == key for a in hit.get("ancestors", [])):
            log("click", target=key, point=point, hit=hit, receipt=ctl("click", *point))
            time.sleep(.4)
            return
    raise RuntimeError("No WindowServer/AX hit for " + key)

def host_window():
    windows = [w for w in ctl("windows", pid) if w["layer"] == 0 and w["bounds"]["Width"] >= 480]
    return max(windows, key=lambda w: w["bounds"]["Width"] * w["bounds"]["Height"])

def read(stage):
    value = node("notebook-editor-document")["value"]
    log(stage, hash=hashlib.sha256(value.encode()).hexdigest(), length=len(value), frame=host_window(), front=ctl("front"))
    snap(stage)
    return value

def drag_edge(stage, distance):
    win = host_window()
    b = win["bounds"]
    y = round(b["Y"] + b["Height"] * .56)
    for inset in (1, 2, 3):
        px = round(b["X"] + b["Width"] - inset)
        hit = ctl("point", px, y)
        if hit.get("pid") == pid:
            break
    else:
        raise RuntimeError("Could not verify right window edge")
    receipt = ctl("drag", px, y, px + distance, y)
    time.sleep(.65)
    after = host_window()
    log(stage, before=win, start=[px,y], end=[px+distance,y], hit=hit, receipt=receipt, after=after)
    snap(stage)
    delta = after["bounds"]["Width"] - b["Width"]
    if win["number"] != after["number"] or delta * distance <= 0 or abs(delta) < 20:
        raise RuntimeError("No verified native resize " + stage)

def shelf_width_journey():
    from plistlib import loads
    memo = "nearpane-domain-com.holdsnow.nearpane.memo"
    tasks = "nearpane-domain-com.holdsnow.nearpane.tasks"
    editor = "quick-notes-editor"

    def shelf():
        x, y, w, h = node(memo)["frame"]
        for win in ctl("windows", pid):
            r = win["bounds"]
            if win["layer"] > 0 and r["X"] <= x+w/2 < r["X"]+r["Width"] and r["Y"] <= y+h/2 < r["Y"]+r["Height"]:
                return win
        raise RuntimeError("Could not identify the button panel in WindowServer")

    def state(stage):
        win = shelf()
        r = win["bounds"]
        right = r["X"] + r["Width"]
        body = node(editor).get("value")
        log(stage, window=win, right=right, body=body, front=ctl("front"))
        snap(stage)
        return r["Width"], right, body

    def ensure_memo():
        if not node(editor):
            click(memo)
        assert node(editor).get("role") == "AXTextArea"

    global pid
    subprocess.run(["open", str(app)], check=True)
    time.sleep(.7)
    ensure_memo()
    click(editor)
    marker = "ShelfWidth" + uuid.uuid4().hex[:8]
    log("key", token=marker, receipt=ctl("keyboard", pid, "text", marker))
    time.sleep(.6)
    width, right, body = state("shelf-01-edited")
    assert body.count(marker) == 1
    assert abs(right - ctl("display")["width"]) < 16
    r = shelf()["bounds"]
    px, py = round(r["X"]+2), round(r["Y"] + r["Height"]/2)
    hit = ctl("point", px, py)
    assert hit.get("pid") == pid, "inner edge is occluded"
    log("shelf-drag", start=[px, py], end=[px-40, py], hit=hit, receipt=ctl("drag", px, py, px-40, py))
    time.sleep(.7)
    wide, new_right, other_body = state("shelf-02-dragged")
    assert wide >= width+20 and abs(new_right-right) <= 2 and other_body == body
    click(tasks)
    assert not node(editor), "task action did not replace the note"
    state("shelf-03-tasks")
    click(memo)
    again, edge, returned = state("shelf-04-return")
    assert abs(again-wide) <= 2 and abs(edge-right) <= 2 and returned == body

    bundle = loads((app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"]
    old_pid = pid
    subprocess.run(["osascript", "-e", 'tell application id "' + bundle + '" to quit'], timeout=12, check=True)
    for _ in range(32):
        if not any(p["pid"] == old_pid for p in ctl("apps", bundle)):
            break
        time.sleep(.25)
    else:
        raise RuntimeError("Previous host still running")
    log("quit-verified", method="quit Apple event", previous=old_pid)
    subprocess.run(["open", str(app)], check=True)
    for _ in range(32):
        hosts = [p for p in ctl("apps",bundle) if p["pid"] != old_pid and Path(p["path"]).resolve() == app.resolve()]
        if len(hosts) == 1:
            pid = hosts[0]["pid"]
            if node(memo):
                break
        time.sleep(.3)
    else:
        raise RuntimeError("No fresh host and visible memo button")
    state("shelf-05-relaunch")
    ensure_memo()
    last, edge, restored = state("shelf-06-reopen-memo")
    log("shelf-readback", priorWidth=wide, finalWidth=last, sameEdge=abs(edge-right)<=2, sameBody=restored==body, pid=pid)
    assert abs(last-wide) <= 2 and abs(edge-right) <= 2 and restored == body
    log("complete")

if os.environ.get("NP_SHELF_WIDTH") == "1":
    try:
        shelf_width_journey()
    except Exception as exc:
        log("partial", reason=str(exc))
        snap("partial")
        raise
    raise SystemExit(0)

editor = "notebook-editor-document"
try:
    subprocess.run(["open", str(app)], check=True)
    time.sleep(.8)
    click("main-nav-library")
    if node("settings-nav-memoArchive"):
        click("settings-nav-memoArchive")
    click(editor)
    before = read("01-before")
    token = "Resize" + uuid.uuid4().hex[:8]
    log("key", token=token, receipt=ctl("keyboard", pid, "text", token))
    time.sleep(.5)
    typed = read("02-typed")
    assert token not in before and typed.count(token) == 1
    drag_edge("03-narrow", -110)
    assert read("04-narrow-note") == typed
    click(editor)
    more = "Narrow" + uuid.uuid4().hex[:8]
    log("key", token=more, receipt=ctl("keyboard", pid, "text", more))
    time.sleep(.45)
    edited = read("05-edited")
    assert edited.count(more) == 1 and edited.replace(more,"",1) == typed
    drag_edge("06-wide", 102)
    assert read("07-wide-note") == edited
    click("main-nav-modules")
    click("main-nav-library")
    if node("settings-nav-memoArchive"):
        click("settings-nav-memoArchive")
    assert read("08-return") == edited
    log("complete")
except Exception as exc:
    log("partial", reason=str(exc))
    snap("partial")
    raise
