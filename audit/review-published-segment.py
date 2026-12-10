"""Read one published native evidence segment on a Linux runner. Emits no desktop input."""
from pathlib import Path
from collections import Counter
from io import BytesIO
import base64
import hashlib
import json
import os
import runpy
import subprocess
import time
import zipfile

from PIL import Image, ImageDraw

def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path]))

repo = os.environ["GITHUB_REPOSITORY"]
run_id = int(Path("audit/evidence-review-target").read_text().strip())
part = int(os.environ["PART"])
run_path = f"repos/{repo}/actions/runs/{run_id}"
run = api(run_path)
assert run["path"] == ".github/workflows/audit-latest-usage.yml"
assert run["head_branch"] == "audit/stable-latest-usage-20261210"
name = f"latest-{run['run_number']}-segment-{part}"
for attempt in range(42):
    artifacts = api(run_path + "/artifacts")["artifacts"]
    artifact = next((a for a in artifacts if a["name"] == name and not a["expired"]), None)
    if artifact:
        break
    if api(run_path)["status"] == "completed":
        raise RuntimeError(f"{name} was not published")
    time.sleep(30)
else:
    raise RuntimeError("Timed out awaiting " + name)
with open("native.zip", "wb") as output:
    subprocess.run(["gh", "api", f"repos/{repo}/actions/artifacts/{artifact['id']}/zip"], stdout=output, check=True)
digest = hashlib.sha256(Path("native.zip").read_bytes()).hexdigest()
assert "sha256:" + digest == artifact["digest"]
root = Path("native-evidence").resolve()
with zipfile.ZipFile("native.zip") as z:
    assert all((root / n).resolve().is_relative_to(root) for n in z.namelist())
    z.extractall(root)
def emit(tag, obj):
    print("NP_REVIEW_" + tag + " " + json.dumps(obj, ensure_ascii=False, separators=(",", ":")))
def emit_image(label, img, quality=76):
    out = BytesIO()
    img.convert("RGB").save(out, "JPEG", quality=quality)
    encoded = base64.b64encode(out.getvalue()).decode("ascii")
    for i in range(0, len(encoded), 3500):
        emit("IMAGE", [label, i // 3500, encoded[i:i+3500]])
emit("IDENTITY", [artifact["id"], digest, json.loads((root/"candidate.json").read_text())])
emit("SEQUENCE", json.loads((root/"sequence.json").read_text()))
measure = runpy.run_path("audit/measure-usage-events.py")["measure"]
for p in root.rglob("*events.jsonl"):
    rows = [json.loads(l) for l in p.read_text().splitlines()]
    rel = str(p.relative_to(root))
    event_key = lambda e: e.get("event", e.get("kind", ""))
    emit("EVENTS", [rel, len(rows), Counter(map(event_key, rows))])
    if p.name == "steady-events.jsonl":
        emit("MEASURE", [rel, measure(p), rows[0], rows[-1].get("uptime")])
        for e in rows:
            if e.get("kind") == "selection diagnostic" or (e.get("check")=="selected match text" and not e["met"]):
                emit("DETAIL", [rel,e])
        continue
    for e in rows:
        kind = event_key(e)
        if kind in ("desktopWindowStack", "snapshot windows", "os-processes"): continue
        brief = {k:v for k,v in e.items() if k not in ("windows","stack","appTree","ancestors","inventory")}
        for k,v in list(brief.items()):
            if isinstance(v,(list,dict)) and len(str(v))>550:
                if isinstance(v, dict):
                    fields = ("pid", "id", "role", "title", "AXIdentifier", "AXRole", "matched",
                              "name", "description", "frame", "point", "editorMatched", "available", "value")
                    compact = {key: v[key] for key in fields if key in v}
                    if isinstance(compact.get("value"), str) and len(compact["value"]) > 240:
                        compact["value"] = compact["value"][-240:]
                    if isinstance(v.get("hit"), dict):
                        hit = v["hit"]
                        compact["hit"] = {key: hit[key] for key in ("pid", "role", "rc") if key in hit}
                        compact["hit"]["chain"] = [item.get("id") for item in hit.get("ancestors", [])]
                    brief[k] = compact
                else:
                    brief[k] = str(v)[:220]
            if isinstance(v,str) and len(v)>320: brief[k]=v[-240:]
        emit("DETAIL",[rel,brief])
for p in root.rglob("receipt.json"):
    j=json.loads(p.read_text())
    emit("RECEIPT",[str(p.relative_to(root)),{k:j[k] for k in ("status","checks","host","changedSource","scope","reason","positiveControls") if k in j}])
    for e in j.get("receiver",[]):
        if e.get("drag")=="dragenter" or e.get("method")=="drop": emit("RECEIVER",e)
for p in root.glob("*.log"):
    tail=p.read_text(errors="replace").splitlines()[-5:]
    emit("LOG",[p.name,tail])
files=sorted(root.rglob("*.png"))
emit("FILES",[str(p.relative_to(root)) for p in files])
for start in range(0,len(files),9):
    sample=files[start:start+9]
    canvas=Image.new("RGB",(900,((len(sample)+2)//3)*235),"white")
    draw=ImageDraw.Draw(canvas)
    for ix,p in enumerate(sample):
        with Image.open(p) as im:
            im.thumbnail((298,210))
            x,y=ix%3*300,ix//3*235
            canvas.paste(im,(x,y))
            draw.text((x,y+210),f"{start+ix}: "+p.stem[:38],fill="black")
    emit_image("grid-"+str(start),canvas,67)
for p in files:
    if ("pdf-delivery" in p.parts and ("body" in p.stem or "receiver" in p.stem or "unmatched" in p.stem)) or "selection-miss" in p.stem:
        with Image.open(p) as im: emit_image(p.stem,im,81)
