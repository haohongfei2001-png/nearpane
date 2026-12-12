#!/bin/bash
# Run from the checkout of the frozen hourly audit. Use one clean hosted desktop.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "$(uname -s)" == Darwin ]] || {
    echo "Requires an isolated GitHub-hosted macOS desktop" >&2; exit 2;
}
: "${APP:?}" "${OUT:?}" "${USAGE_SOURCE:?}" "${USAGE_VERSION:?}" "${USAGE_BUILD:?}"
python3 -u - <<'PY'
import ast, hashlib, json, os, plistlib, re, subprocess, sys, tempfile, time, traceback, uuid
from pathlib import Path

evidence = Path(os.environ["OUT"])
if not evidence.is_absolute() or not evidence.is_dir() or any(evidence.iterdir()):
    raise RuntimeError("OUT must be an empty absolute directory")
os.environ["OUT"] = str(evidence / "finder")
for key in ("INPUT_TOOL", "NP_PDF_DELIVERY", "NP_THREE_SELECTED"):
    os.environ.pop(key, None)
driver = Path("audit/usage-009-files-filter.py").resolve()
__file__ = str(driver)
summary = {"status":"INCOMPLETE", "audit":"4460051b6730f92bbd6a1dcfa6bd4c0f2fd3e02e",
           "source":os.environ["USAGE_SOURCE"], "deliveries":{}, "archive":{},
           "localReturn":"not attempted"}
def save():
    (evidence / "receipt.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False)+"\n")
def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def pinned(path, expected):
    data = path.read_bytes()
    blob = hashlib.sha1(("blob %d\0" % len(data)).encode() + data).hexdigest()
    require(blob == expected, "Unexpected audit source "+str(path))
    return data

def selection(label, count):
    # An AX hit alone does not show whether the selection mode actually opened.
    end = time.monotonic() + 5
    while True:
        tree = nodes()
        ids = {row["identifier"] for row in tree}
        labels = sorted({"".join(row[k].split()) for row in tree for k in ("title","description","value")
                         if "已选" in row.get(k,"")})
        mode = "file-archive-select-all" in ids and "file-archive-select" not in ids
        matched = mode and labels == (["已选%d项" % count] if count else [])
        if matched or time.monotonic() >= end:
            break
        time.sleep(.15)
    event("selection-readback", stage=label, expected=count, mode=mode, labels=labels, matched=matched)
    (out/(label+"-ax.json")).write_text(json.dumps(tree, ensure_ascii=False, indent=2))
    photo(label)
    require(matched, "Selection state mismatch at "+label)

def contents(directory):
    # Count all payloads. Ignore only Finder's presentation metadata.
    return {p.name: digest(p) if p.is_file() and not p.is_symlink() else "not a regular file"
            for p in directory.iterdir() if p.name != ".DS_Store"}

def failure_sample(directory):
    # Only the synthetic inputs in this run, never arbitrary files or links.
    sample = {}
    for name in inventory:
        path = directory / name
        if not path.is_symlink() and path.is_file():
            with path.open("rb") as f:
                sample[name] = [os.fstat(f.fileno()).st_size, f.read(180).hex()]
    return sample

def archive(label):
    source = contents(folder)
    copies = {}
    for directory in saved_root.iterdir():
        if directory.is_dir() and re.fullmatch(r"[0-9a-fA-F-]{36}", directory.name):
            copies[directory.name] = contents(directory)
    visible = [r for r in nodes() if r["identifier"].startswith("file-archive-item-")]
    visible_ids = sorted(r["identifier"] for r in visible)
    sample = {"originals":source, "originalCount":len(source), "saved":copies,
              "recordCount":len(copies), "visibleIDs":visible_ids}
    summary["archive"][label] = sample
    event("archive-readback", stage=label, **sample)
    save()
    require(source == inventory, "External originals changed at "+label)
    require(copies == expected_copies, "Saved files changed at "+label)
    require(visible_ids == sorted(rows.values()), "Visible archive changed at "+label)

def move_pair(label, origin):
    global target, bounds
    target = Path(tempfile.mkdtemp(prefix="Nearpane-133-"+label+"-"))
    subprocess.run(["open",str(target)],check=True)
    bounds = wait(lambda: ctl("windowplace",finder,target.name,430,320,550,370).get("frame"))
    require(bounds and not contents(target), "Expected an empty Finder receiver")
    subprocess.run(["open",str(app)],check=True)
    ctl("activate",pid)
    time.sleep(.65)
    if label == "pair":
        click("file-archive-select")
        selection("02-select-mode",0)
        for i, path in enumerate(paths[:2],1):
            click(rows[path.name])
            selection("03-selected-"+str(i),i)
    else:
        selection("04-repeat-selection",2)
    # Reuse batch 43's independently checked Finder window/view hit test,
    # real mouse gesture, before/after screenshots and receiver digest samples.
    rid = rows[origin.name]
    received = finder_drop(label, mid(node(rid)), pid, origin.name, rid, items=list(pair))
    actual = contents(target)
    summary["deliveries"][label] = {"expected":pair, "actual":actual,
        "count":len(actual), "matched":received and actual == pair}
    if not summary["deliveries"][label]["matched"]:
        summary["deliveries"][label]["sample"] = failure_sample(target)
    destinations[label] = target
    save()
    archive(label)

def local_return():
    source_id = rows[paths[0].name]
    a, b = mid(node(source_id)), mid(node(board_id))
    hits = [ctl("rowhit",*point,ident) for point,ident in [(a,source_id),(b,board_id)]]
    event("return-endpoints", start=a, end=b, hits=hits)
    for hit, ident in zip(hits, [source_id, board_id]):
        require(hit.get("pid")==pid and any(n.get("id")==ident for n in hit.get("ancestors",[])),
                "Local return endpoint not exposed")
    photo("05-return-before")
    with subprocess.Popen([os.environ["INPUT_TOOL"],"draghold",*map(str,(*a,*b))],
                          stdout=subprocess.PIPE) as drag:
        time.sleep(2)
        photo("06-return-held")
        held = drag.poll() is None
        posted = json.loads(drag.communicate(timeout=10)[0])
    event("return-release", posted=posted, inFlightDuringSample=held)
    require(held and posted.get("posted"), "No observed held gesture")
    # A lack of extra rows is an observation, not a receipt from the destination.
    start = time.monotonic()
    for offset in (.4, 2, 5):
        time.sleep(max(0, start+offset-time.monotonic()))
        archive("return-"+str(offset))
    photo("07-return-after")
    summary["localReturn"] = "held over file board; no additional saved or visible item observed"

try:
    raw = pinned(driver,"714c7dfe2d5bf50572a7910c22f8960820c1238c")
    pinned(driver.with_name("file_ax.m"),"be789d8838596798690f3e74d6829659f61d6bbe")
    require((os.environ["USAGE_VERSION"],os.environ["USAGE_BUILD"])==("0.0.13","133")
            and re.fullmatch("[a-f0-9]{40}",summary["source"]), "Expected 0.0.13 (133) and full source SHA")
    app = Path(os.environ["APP"]).resolve()
    stamp = plistlib.loads((app/"Contents/Info.plist").read_bytes())
    require((stamp.get("NearpaneSourceRevision"),stamp.get("NearpaneReleasePreset"),
             stamp.get("CFBundleShortVersionString"),str(stamp.get("CFBundleVersion"))) ==
            (summary["source"],"0.0.13","0.0.13","133"),"Unexpected engineering host identity")
    summary.update(build=133, version="0.0.13", hostSHA256=hashlib.sha256(
        (app/"Contents/MacOS"/stamp["CFBundleExecutable"]).read_bytes()).hexdigest())
    save()
    subprocess.run(["codesign","--verify","--deep","--strict",str(app)],check=True)

    # This pinned audit is a top-level executable, not an importable library.
    # Execute its unaltered three-import setup through the exact baseline
    # assertion and its Finder helper. Never enter its deletion or all-select flows.
    tree = ast.parse(raw,filename=__file__)
    stop = next(i for i,n in enumerate(tree.body)
                if isinstance(n,ast.If) and isinstance(n.test,ast.Name) and n.test.id=="pdf_delivery")
    receiver, = [n for n in ast.walk(tree) if isinstance(n,ast.FunctionDef) and n.name=="finder_drop"]
    require(tree.body[stop-1].lineno==165 and receiver.lineno==422, "Unexpected frozen probe structure")
    setup = ast.Module(body=tree.body[:stop]+[receiver], type_ignores=[])
    subprocess.run(["open",str(app)],check=True)
    time.sleep(2)
    subprocess.run(["open",str(app)],check=True)
    exec(compile(setup, __file__, "exec"), globals())
    inventory = {p.name:hashlib.sha256(("Synthetic warehouse test %s.\n" % p.name).encode()).hexdigest()
                 for p in paths}
    pair = {p.name:inventory[p.name] for p in paths[:2]}
    expected_copies = {str(uuid.UUID(record.removeprefix("file-archive-item-"))).upper():{name:inventory[name]}
                       for name,record in rows.items()}
    # Scope the read-only lookup to one randomly generated test UUID and name.
    uid = next(iter(expected_copies))
    support = (Path.home()/"Library"/"Application Support").resolve()
    saved, = [p for p in support.rglob(uid+"/"+next(iter(expected_copies[uid])))
              if p.is_file() and p.resolve()==p]
    saved_root = saved.parent.parent
    archive("baseline")
    ctl("place",pid,"nearpane-main-window",0,34,735,525)
    destinations = {}
    move_pair("pair",paths[0])
    move_pair("pair-again",paths[1])
    local_return()
    for label, dest in destinations.items():
        final = contents(dest)
        summary["deliveries"][label]["final"] = final
        if final != pair:
            summary["deliveries"][label]["finalSample"] = failure_sample(dest)
    for label, delivery in summary["deliveries"].items():
        require(delivery["matched"] and delivery["final"]==pair, "Finder receipt mismatch: "+label)
    summary["status"]="PASS"
except Exception as error:
    summary.update(status="FAIL",reason=str(error))
    traceback.print_exc()
    if "photo" in globals():
        try: photo("failure")
        except Exception: pass
finally:
    save()
    print(json.dumps({k:v for k,v in summary.items() if k!="archive"},ensure_ascii=False))
if summary["status"] != "PASS":
    sys.exit(1)
PY
