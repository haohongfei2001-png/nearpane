#!/usr/bin/env python3
"""Run the current Host's card observer on generated images in an isolated offline Edge.
Requires the native Debug build, node and Edge. No browser account or draft is opened.
"""
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def host_program(temp):
    # Link the same native resource loader and run the entire Swift adaptation.
    # The former originalComparison/resizedComparison literals are retired.
    build = ROOT / ".build/native/debug"
    if not (build / "description.json").exists():
        raise RuntimeError("Run scripts/test-native-appkit.sh before this fixture")
    commands = json.loads((build / "description.json").read_text())["swiftCommands"]
    targets = {item["moduleName"]: item for item in commands.values()}
    objects = [path for target in ("RiftletCore", "RiftletAdapters") for path in targets[target]["objects"]]
    args = targets["RiftletCore"]["otherArguments"]
    sqlite = next(arg for arg in args if arg.startswith("-fmodule-map-file=")
                  and arg.endswith("/CSQLite/module.modulemap"))
    main = temp / "main.swift"
    main.write_text("""
import Foundation
import RiftletAdapters
let original = try ChatGPTWebPageProgram.load()
let adapted = ProductPreviewProgram.adapt(original)
precondition(adapted.functionSource != original.functionSource)
precondition(adapted.functionSource.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes)
precondition(adapted.sourceID == original.sourceID && adapted.pinSource != original.pinSource)
FileHandle.standardOutput.write(Data(adapted.functionSource.utf8))
""")
    executable = temp / "adapter"
    subprocess.run(["xcrun", "swiftc", "-target", args[args.index("-target") + 1],
                    "-Xcc", sqlite, "-I", build / "Modules", main,
                    ROOT / "Sources/NearpaneTray/ProductPreviewProgram.swift",
                    *objects, "-o", executable], check=True, timeout=90)
    program = subprocess.check_output([executable], text=True, timeout=15)
    subprocess.run(["node", "--check"], input="(" + program + "\n)", text=True, check=True)
    return program


def observers(program):
    # Only lift the read-only functions for this local page. No input or handoff.
    groups = [
        ("  const visible = node =>", "\n  };"),
        ("  const composerSurface =", ";\n"),
        ("  const MAX_BYTES =", ";\n"),
        ("  function renderedPreview(", "\n  }"),
        ("  const fileNamePattern =", "return consistent(card.textContent);\n  }"),
        ("  function watchEncodedPreview(", "return {inspect, close};\n  }"),
        ("  function edgeImageCard(", "\n  }"),
    ]
    pieces = []
    for start, end in groups:
        assert program.count(start) == 1, start
        begin = program.index(start)
        pieces.append(program[begin:program.index(end, begin) + len(end)])
    return "\n".join(pieces)


HTML = """<!doctype html><meta charset=utf-8>
<style>img { width: 72px } span {display:inline-block}</style>
<pre id=result>NOT_RUN</pre><form><textarea>original draft</textarea></form><form></form>
<script>
(async () => {
  const registry = {}, checks = {};
  /* OBSERVERS */
  const [form, other] = document.forms, editor = form.querySelector('textarea');
  const name = 'riftlet-01234567-1234-4321-8123-000000000001.png', wrong = name.replace('1.png','2.png');
  const op = {name, binding:{form, editor}}, filename = fileNamePattern(name);
  function canvas(w,h) {
    const c = document.createElement('canvas'); c.width=w; c.height=h;
    const ctx = c.getContext('2d');
    ctx.fillStyle='#e34832'; ctx.fillRect(0,0,w,h);
    ctx.fillStyle='#2455d0'; ctx.fillRect(w/2,0,w/2,h);
    return c;
  }
  async function preview(key, w, h, converted, blob=false) {
    const original = w > h ? canvas(3584,1904) : canvas(1344,2304);
    const report = value => document.querySelector('#result').textContent=key+value;
    report(' file');
    const png = c => Uint8Array.from(atob(c.toDataURL().split(',')[1]), ch=>ch.charCodeAt(0));
    const file = new File([png(original)],name,{type:'image/png'});
    const card = document.createElement('div'), visual = document.createElement('span');
    const image = new Image(), remove = document.createElement('button');
    card.title=name; image.alt=name; remove.ariaLabel='Remove '+name;
    visual.append(image); card.append(visual,remove); form.append(card);
    const scaled = canvas(w,h);
    scaled.getContext('2d').drawImage(original,0,0,w,h);
    const src = blob ? URL.createObjectURL(new Blob([png(scaled)], {type:'image/png'})) : scaled.toDataURL();
    report(' load');
    await new Promise((resolve,reject)=>{image.onload=resolve; image.onerror=reject; image.src=src;});
    report(' loaded');
    const currentCard=()=>inOriginalCardContainer(card,op.binding) && edgeImageCard(image,op,filename)===card;
    checks[key+'Identity']=currentCard() && image.naturalWidth===w && image.naturalHeight===h;
    const watcher=watchEncodedPreview(file,name);
    const started = await new Promise(done => {
      const state = watcher.inspect(image,card,()=>done(true),converted);
      if (state!=='encoding') done(false);
    });
    const state=()=>watcher.inspect(image,card,()=>{},converted);
    checks[key]=started && state()==='matched';
    if (key==='landscape') {
      image.src=canvas(128,128).toDataURL();
      checks.changedSource=state()==='mismatch';
    } else if (key==='portraitFloor') {
      const replacement=image.cloneNode(); image.replaceWith(replacement);
      checks.replaced=watcher.inspect(replacement,card,()=>{},converted)!=='matched' && state()!=='matched';
    } else if (key==='portraitRound') {
      other.append(card);
      checks.changedDraft=!currentCard() && state()!=='matched';
    } else if (key==='nonconvertedScaled') {
      card.hidden=true;
      checks.hiddenCard=!currentCard();
      watcher.close();
      checks.closed=state()==='unavailable';
    } else {
      remove.ariaLabel='Remove '+wrong;
      checks.wrongFile=!currentCard() && state()!=='matched';
      remove.ariaLabel='Remove '+name;
      image.alt=wrong;
      checks.wrongImageLabel=!currentCard();
      image.alt=name;
      card.append(new Image());
      checks.ambiguous=!currentCard();
    }
    watcher.close(); card.remove(); if(blob) URL.revokeObjectURL(src);
  }
  await preview('landscape',2048,1088,true);
  await preview('portraitFloor',1194,2048,true);
  await preview('portraitRound',1195,2048,true);
  await preview('nonconvertedScaled',2048,1088,false,true);
  await preview('original',3584,1904,false,true);
  checks.draftIntact=editor.value==='original draft' && form.children.length===1;
  document.querySelector('#result').textContent=JSON.stringify(checks);
})().catch(e=>document.querySelector('#result').textContent=String(e));
</script>"""

with tempfile.TemporaryDirectory(prefix="nearpane-scaled-preview-") as td:
    temp = Path(td)
    program = host_program(temp)
    page = temp / "fixture.html"
    html = HTML.replace("/* OBSERVERS */", observers(program))
    script = html.split("<script>", 1)[1].split("</script>", 1)[0]
    subprocess.run(["node", "--check"], input=script, text=True, check=True)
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
    assert len(checks) == 19 and all(v is True for v in checks.values()), "scaled preview regression failed"
