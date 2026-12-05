#!/usr/bin/env python3
"""Exercise the production observation-only replacement in a fresh, offline browser."""
from pathlib import Path
import hashlib
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
swift = (ROOT / "Sources/NearpaneTray/ProductPreviewProgram.swift").read_text()
digest = re.search(r'originalDigest = "([a-f0-9]{64})"', swift)[1]
def literal(name):
    return re.search(r'static let ' + name + r' = """\n(.*?)\n    """', swift, re.S)[1]

anchor, replacement = literal("originalComparison"), literal("resizedComparison")
paths = list((ROOT / ".build/domain-cache-v1").glob("*/Sources/RiftletAdapters/Resources/chatgpt-web-20261027.js"))
pinned = next(p for p in paths if hashlib.sha256(p.read_bytes()).hexdigest() == digest)
original = pinned.read_text()
assert original.count(anchor) == 1
adapted = original.replace(anchor, replacement)
assert len(adapted.encode()) <= 152 * 1024
marker = "\n  // RIFTLET_CLICK_PIN_END\n"
assert adapted.split(marker)[0] == original.split(marker)[0]

html = """<!doctype html><meta charset=utf-8><pre id=result>NOT_RUN</pre><script>
(async () => {
  const make = (w,h,wrong=false) => {
    const c = document.createElement('canvas'); c.width=w; c.height=h;
    const ctx=c.getContext('2d');
    for (let y=0;y<2;y++) for (let x=0;x<2;x++) {
      ctx.fillStyle=(wrong?['#111','#222','#333','#444']:['#e34832','#268e54','#2455d0','#e8b423'])[y*2+x];
      ctx.fillRect(x*w/2,y*h/2,w/2,h/2);
    }
    return c;
  };
  async function observe(bitmap, image, converted, valid=true, same=true) {
    const size=[bitmap.width, bitmap.height], source=same?image.currentSrc:'changed';
    const current=()=>valid;
    const samePixels=async()=> 'original-comparison';
""" + replacement + """
    return 'original-nonconverted-path';
  }
  const original=make(3584,1904);
  async function preview(w,h,wrong=false) {
    const c=document.createElement('canvas'); c.width=w; c.height=h;
    const ctx=c.getContext('2d'); ctx.drawImage(wrong?make(3584,1904,true):original,0,0,w,h);
    Object.defineProperties(c,{naturalWidth:{value:w},naturalHeight:{value:h},currentSrc:{value:'fixture-preview'}}); return c;
  }
  const correct=await preview(2048,1088);
  const wrongSize=await preview(2040,1088);
  const wrongContent=await preview(2048,1088,true);
  const sameSize=await preview(3584,1904);
  const portrait=make(1344,2304);
  function portraitPreview(w,h,wrong=false) {
    const c=make(w,h,wrong);
    if (!wrong) c.getContext('2d').drawImage(portrait,0,0,w,h);
    Object.defineProperties(c,{naturalWidth:{value:w},naturalHeight:{value:h},currentSrc:{value:'fixture-preview'}});
    return c;
  }
  const checks={
    actualPortraitFloor:await observe(portrait,portraitPreview(1194,2048),true)===true,
    actualPortraitRound:await observe(portrait,portraitPreview(1195,2048),true)===true,
    portraitWrongMinor:await observe(portrait,portraitPreview(1193,2048),true)===false,
    portraitWrongLong:await observe(portrait,portraitPreview(1194,2047),true)===false,
    portraitWrongContent:await observe(portrait,portraitPreview(1194,2048,true),true)===false,
    scaled:await observe(original,correct,true)===true,
    wrongDimensions:await observe(original,wrongSize,true)===false,
    wrongImage:await observe(original,wrongContent,true)===false,
    changedDraft:await observe(original,correct,true,false)===false,
    changedSource:await observe(original,correct,true,true,false)===false,
    originalSizeUsesExistingComparison:await observe(original,sameSize,true)==='original-comparison',
    nonconvertedResizingRejected:await observe(original,correct,false)===false,
    nonconvertedUnchanged:await observe(original,sameSize,false)==='original-nonconverted-path'
  };
  document.querySelector('#result').textContent=JSON.stringify(checks);
})().catch(e=>document.querySelector('#result').textContent=String(e));
</script>"""
with tempfile.TemporaryDirectory(prefix="nearpane-scaled-preview-") as td:
    temp = Path(td)
    js = temp / "adapted.js"
    js.write_text("(" + adapted + "\n)")
    subprocess.run(["node", "--check", str(js)], check=True)
    page = temp / "fixture.html"
    page.write_text(html)
    edge = "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
    proc = subprocess.run([edge,"--headless=new","--disable-background-networking",
        "--disable-sync","--disable-extensions","--no-first-run","--no-default-browser-check",
        "--disable-component-update","--use-mock-keychain","--disable-quic",
        "--host-resolver-rules=MAP * ~NOTFOUND","--user-data-dir="+str(temp/"profile"),
        "--virtual-time-budget=5000","--dump-dom",page.as_uri()],
        capture_output=True,text=True,timeout=40,check=True)
    match = re.search(r'<pre id="result">(.*?)</pre>',proc.stdout,re.S)
    assert match, "fixture result unavailable"
    assert match[1].startswith('{'), repr(match[1])
    checks=json.loads(match[1])
    print(json.dumps(checks,ensure_ascii=False))
    assert all(checks.values()), "scaled preview regression failed"
