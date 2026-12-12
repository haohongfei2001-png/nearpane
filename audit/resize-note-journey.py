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
