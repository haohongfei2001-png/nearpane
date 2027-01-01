"""Exercise the visible archive in the verified application on a disposable Mac."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time
import uuid

if not (sys.platform == "darwin" and os.getenv("GITHUB_ACTIONS") == "true"
        and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted"):
    sys.exit("Only the disposable hosted desktop is supported")

app = Path(os.environ["APP"]).resolve()
out = Path(os.environ["OUT"])
work = Path(tempfile.mkdtemp(dir=os.environ["RUNNER_TEMP"])).resolve()
root = work / "Library/Application Support/Nearpane Alpha Profiles"
helper = work / "control"
subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "ApplicationServices",
                "-framework", "Carbon", Path(__file__).with_name("native-control.m"), "-o", helper], check=True)
original = ["L\U0001f9d1\U0001f3fd\u200d\U0001f4bb", "\u4e2d\u6bb5", "e\u0301R"]
ids = [str(uuid.uuid4()).upper() for _ in original]
steps = []


def record(step, **data):
    entry = dict(step=step, pid=child.pid, **data)
    print(json.dumps(entry), flush=True)
    steps.append(entry)
    (out / "archive.json").write_text(json.dumps(steps, indent=2))


def control(operation, identifier=None, **kwargs):
    assert child.poll() is None
    request = work / "action.json"
    request.write_text(json.dumps(dict(pid=child.pid, bundlePath=str(app), operation=operation,
                                       identifier=identifier or "", **kwargs)))
    result = subprocess.run([helper, request], capture_output=True, timeout=10)
    if result.returncode:
        raise RuntimeError((operation, identifier, result.stdout[:250], result.stderr[:250]))
    return json.loads(result.stdout) if result.stdout else None


def wait_for(label, condition, seconds=10):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = condition()
        if value:
            return value
        time.sleep(.18)
    raise RuntimeError(label)


def nodes():
    return {n["id"]: n for n in control("tree") if n.get("id")}


def archive():
    entry = "settings-nav-voiceArchive"
    search = "voice-archive-search"
    time.sleep(.7)
    if not {entry, search, "main-go-back"}.intersection(nodes()):
        subprocess.run(["open", app], check=True)
    control("activate")
    for _ in range(3):
        tree = wait_for("main navigation", lambda: (v if {entry, search, "main-go-back"}.intersection(v := nodes()) else None))
        if search in tree:
            return
        control("press", entry if entry in tree else "main-go-back")
        time.sleep(.5)
    raise RuntimeError("Cannot reach the archive")


def seed(db):
    # The empty schema belongs to the candidate. Write only to this private profile, between processes.
    assert child.returncode == 0 and db.is_file() and db.resolve().is_relative_to(work)
    with sqlite3.connect(db) as c:
        assert c.execute("pragma user_version").fetchone() == (6,)
        assert c.execute("select count(*) from recordings").fetchone() == (0,)
        for i, (rid, text) in enumerate(zip(ids, original)):
            rev = str(uuid.uuid4()).upper()
            t = 1704110400. + i
            c.execute("insert into recordings values(?,?,16000,?,0,0,'deleted','cancelled',0,1,NULL,NULL,0)", (rid, t, rev))
            c.execute("insert into revisions values(?,?,?,'userEdit',?,NULL,NULL)", (rev, rid, text, t))
        assert c.execute("select count(*), count(distinct paragraph_start) from timeline_paragraphs").fetchone() == (3, 1)
        assert not c.execute("pragma foreign_key_check").fetchall()
    c.close()


def saved():
    c = sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)
    try:
        rows = dict(c.execute("select r.id,v.text from recordings r join revisions v on v.id=r.preferred_revision"))
        return [rows[i] for i in ids], c.execute("select count(*) from editing_drafts").fetchone()[0]
    finally:
        c.close()


def editor():
    rows = [n for n in control("tree") if n["id"].startswith("voice-archive-row-")]
    return rows[0] if len(rows) == 1 else None


def replay():
    field = wait_for("single archive row", editor)
    target = field["id"]
    cmd, shift = 1 << 20, 1 << 17

    def key(code, flags=0):
        control("key", target, keyCode=code, flags=flags)

    def verify(step, expected):
        row = wait_for(step, lambda: r if (r := editor()) and r.get("value") == "".join(expected) else None)
        wait_for(step + " on disk", lambda: saved() == (expected, 0))
        record(step, frame=row["frame"], text=row["value"], recordings=expected)

    verify("open", original)
    control("click", target)
    time.sleep(.25)
    key(123, cmd)
    key(124)
    for _ in range(4):
        key(124, shift)
    selection = editor()["selectedText"]
    record("select", text=selection)
    assert selection == "".join(original)[1:-1]
    key(7, cmd)
    # Deliberately joining Latin words consumes the automatic separator.
    # Undo must still return R to its own original recording.
    cut = ["LR", "", ""]
    verify("cut", cut)
    assert subprocess.check_output(["pbpaste"]).decode() == selection
    search = "voice-archive-search"
    control("click", search)
    time.sleep(.25)
    control("type", text="zzvoid")
    wait_for("filter out", lambda: "voice-archive-empty" in nodes() and editor() is None)
    control("press", "voice-archive-clear-search")
    verify("return from search", cut)
    control("click", target)
    time.sleep(.25)
    for label, flags, expected in [("undo", cmd, original), ("redo", cmd|shift, cut), ("undo again", cmd, original)]:
        key(6, flags)
        verify(label, expected)


def competing_revision(value):
    # Model a second writer at the transaction boundary, only in this disposable store.
    assert db.resolve().is_relative_to(work) and child.poll() is None
    with sqlite3.connect(db) as c:
        rid = ids[-1]
        current, = c.execute("select preferred_revision from recordings where id=?", (rid,)).fetchone()
        rev = str(uuid.uuid4()).upper()
        c.execute("insert into revisions values(?,?,?,'userEdit',?,NULL,?)", (rev, rid, value, time.time(), current))
        assert c.execute("update recordings set preferred_revision=? where id=? and preferred_revision=?",
                         (rev, rid, current)).rowcount == 1
    c.close()


def conflict():
    row = wait_for("reopened row", editor)
    assert row["value"] == "".join(original)
    target = row["id"]
    control("click", target)
    time.sleep(.3)
    control("key", target, keyCode=124, flags=1 << 20)
    competing_revision("saved-1")
    control("type", target, text="local")
    retry = "voice-archive-save-retry-1"
    keep = "np.quit.window-recovery.keep"
    review = "\u6838\u5bf9\u65b0\u7248"
    use = "voice-archive-adopt-saved-1"
    local = "".join(original) + "local"

    def check_pending(label, other):
        wait_for(label, lambda: retry in nodes())
        assert editor()["value"] == local and saved() == (original[:2] + [other], 0)
        record(label, editor=local, saved=other)

    check_pending("conflict", "saved-1")
    control("quit")
    wait_for("blocked quit", lambda: keep in nodes())
    control("press", keep)
    wait_for("resume", lambda: keep not in nodes())
    check_pending("continued after blocked quit", "saved-1")
    control("press", review)
    wait_for("review", lambda: use in nodes())
    competing_revision("saved-2")
    control("press", use)
    check_pending("stale review refused", "saved-2")
    control("press", review)
    wait_for("second review", lambda: use in nodes())
    control("press", use)
    expected = original[:2] + ["saved-2"]
    wait_for("adoption", lambda: editor() and editor()["value"] == "".join(expected) and use not in nodes())
    assert saved() == (expected, 0)
    record("adopt after fresh review", text=editor()["value"])
    return expected


def block_draft_writes(blocked):
    # Inject a disk refusal only in this disposable profile. Never stage text for the app.
    assert db.resolve().is_relative_to(work) and db.is_file()
    c = sqlite3.connect(db.as_uri() + "?mode=rw", uri=True)
    try:
        with c:
            c.execute("CREATE TRIGGER fail_draft BEFORE INSERT ON editing_drafts "
                      "BEGIN SELECT RAISE(ABORT, 'fixture'); END" if blocked else "DROP TRIGGER fail_draft")
    finally:
        c.close()


retry_text = "RETRY-DRAFT"


def cross_surface(expected, phase):
    # Exercise two real editors. Do not write the database from the observer.
    def board():
        fields = [r for r in control("tree") if r["role"] == "AXTextArea" and not r["id"].startswith("voice-archive-")]
        if len(fields) == 1 and fields[0].get("value"):
            return fields[0]

    def menu(item):
        anchor = nodes()["voice-copy"]["frame"]
        control("rightClick", "voice-copy")
        time.sleep(.35)
        control("ownedMenuChoice", title=item, anchor=anchor)
        time.sleep(.45)

    def drafts():
        c = sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)
        try:
            return dict(c.execute("select recording_id,text from editing_drafts"))
        finally:
            c.close()

    assert saved() == (expected, int(phase == "resume"))
    switch = "nearpane-domain-com.holdsnow.nearpane.saytile"
    if "voice-copy" not in nodes():
        control("click", switch)
    line = wait_for("board transcript", board)
    record("board", line=line)
    control("press", "\u4fee\u6539\u8fd9\u6bb5\u6587\u5b57\u2026")
    if phase == "resume":
        wait_for("resume same draft", lambda: board() and board()["value"] == retry_text)
        assert drafts() == {ids[staged_owner]: retry_text}
        menu("\u53d6\u6d88\u4fee\u6539")
        wait_for("cancel only this draft", lambda: saved() == (expected, 0))
        record("draft restored and cancelled", owner=staged_owner, recordings=expected)
        return expected
    field = wait_for("board edit", lambda: f if (f := board()) and f["value"] in expected else None)
    owner = expected.index(field["value"])
    assert owner in (0, 2)
    x, y, w, h = field["frame"]
    control("pointer", point=[x+w/2, y+min(10, h/2)])
    wait_for("board focus", lambda: board() and board().get("AXFocused"))
    control("key", keyCode=0, flags=1 << 20)
    if phase == "draft":
        keep = "np.quit.window-recovery.keep"
        block_draft_writes(True)
        try:
            for text in ("DRAFT", retry_text):
                control("type", text=text)
                wait_for("pending edit", lambda: board() and board()["value"] == text)
                control("quit")
                wait_for("draft blocked quit", lambda: keep in nodes())
                assert saved() == (expected, 0)
                control("press", keep)
                wait_for("keep editing", lambda: keep not in nodes() and board() and board()["value"] == text)
                assert not drafts() and saved() == (expected, 0)
                record("draft refused quit", owner=owner, pending=text, recordings=expected)
                if text != retry_text:
                    x, y, w, h = board()["frame"]
                    control("pointer", point=[x+w/2, y+min(10, h/2)])
                    wait_for("board refocus", lambda: board() and board().get("AXFocused"))
                    control("key", keyCode=0, flags=1 << 20)
        finally:
            block_draft_writes(False)
        # No further typing. A normal quit must retry the last failed edit.
        record("quit with pending edit", owner=owner)
        return owner
    control("type", text="BOARD")
    wait_for("board stage", lambda: drafts() == {ids[owner]: "BOARD"})
    record("draft staged", owner=owner)
    target = editor()["id"]
    control("click", target)
    time.sleep(.25)
    control("key", target, keyCode=123 if owner == 0 else 124, flags=1 << 20)
    control("type", target, text="Q")
    other = list(expected)
    other[owner] = "Q" + other[owner] if owner == 0 else other[owner] + "Q"
    wait_for("archive commit", lambda: saved() == (other, 1))
    assert drafts() == {ids[owner]: "BOARD"}
    record("archive changed while board is editing", archive=other, draft="BOARD")
    menu("\u4fdd\u5b58\u4fee\u6539")
    assert saved() == (other, 1)
    menu("\u67e5\u770b\u5df2\u4fdd\u5b58\u7248\u672c")
    wait_for("board review", lambda: board() and board()["value"] == other[owner])
    menu("\u4fdd\u5b58\u672c\u6b21\u4fee\u6539")
    final = list(other)
    final[owner] = "BOARD"
    wait_for("board save", lambda: saved() == (final, 0))
    wait_for("archive refresh", lambda: editor() and editor()["value"] == "".join(final))
    record("reviewed edit saved", recordings=final, drafts=0)
    if owner == 2:
        # The board menu must not send the next archive keystroke to an
        # obsolete revision or to the beginning of the replacement text.
        assert editor()["selectedRange"] == [len("".join(final).encode("utf-16-le")) // 2, 0]
        control("type", target, text="!")
        final[owner] += "!"
        wait_for("next archive keystroke", lambda: saved() == (final, 0))
        record("next archive keystroke", recordings=final)
    return final


def focus_trial():
    import plistlib
    holder = work / "Fields.app"
    exe = holder / "Contents/MacOS/Fields"
    exe.parent.mkdir(parents=True)
    (holder / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="com.holdsnow.nearpane.test-fields",
        CFBundleExecutable="Fields", CFBundleName="Fields", CFBundlePackageType="APPL", NSPrincipalClass="NSApplication")))
    subprocess.run(["xcrun", "swiftc", Path(__file__).with_name("focus-fields.swift"), "-o", exe], check=True)
    subprocess.run(["codesign","--force","-s","-",holder], check=True)
    if "voice-copy" not in nodes():
        control("click","nearpane-domain-com.holdsnow.nearpane.saytile")
    button = "voice-capture-toggle"
    wait_for("voice board", lambda: nodes().get(button))
    target = subprocess.Popen([exe])

    def fields(op="tree", name=""):
        assert target.poll() is None
        f = work / "fields.json"
        f.write_text(json.dumps(dict(operation=op, identifier=name, pid=target.pid, bundlePath=str(holder))))
        reply = subprocess.check_output([helper, f], timeout=5)
        if op == "tree":
            rows = {r["id"]:r for r in json.loads(reply) if r["id"] in ("field-A","field-B")}
            assert all(r["value"] == "untouched-" + key for key, r in rows.items())
            return rows

    def focus(letter):
        key = "field-" + letter
        fields("click",key)
        wait_for("focus " + key, lambda: fields().get(key,{}).get("AXFocused"))

    def state():
        c = sqlite3.connect(db.as_uri()+"?mode=ro",uri=True,timeout=1)
        try:
            return [r[0] for r in c.execute("select active from bindings order by rowid")]
        finally:
            c.close()

    def bind():
        anchor = nodes()[button]["frame"]
        control("rightClick",button)
        time.sleep(.25)
        control("ownedMenuChoice",title="\u7ed1\u5b9a\u5f53\u524d\u8349\u7a3f\u5e76\u76f4\u63a5\u8f93\u5165",anchor=anchor)

    try:
        time.sleep(1)
        focus("A")
        record("focused A", control=nodes()[button], bindings=state())
        assert state() == []
        bind()
        wait_for("binding active in A", lambda: state() == [1])
        assert fields()["field-A"]["AXFocused"]
        record("bound A", control=nodes()[button])
        focus("B")
        wait_for("binding invalidated", lambda: state() == [0])
        record("B remains untouched", bindings=state())
        focus("A")
        # Hold only this synthetic database's writer. The actual bind action
        # must remain attached to A across a suspension, even in the same window.
        lock = sqlite3.connect(db)
        try:
            lock.execute("begin immediate")
            bind()
            # Allow the native context menu to close before switching the
            # owned first responder. The SQLite write remains blocked.
            time.sleep(.45)
            assert fields()["field-A"]["AXFocused"]
            fields("focus","field-B")
            wait_for("focus moved during bind", lambda: fields()["field-B"]["AXFocused"], 2)
            record("focus switched before releasing the store")
        finally:
            lock.rollback()
            lock.close()
        wait_for("expired pending binding", lambda: state() == [0,0])
        assert fields()["field-B"]["AXFocused"]
        record("pending A cannot become B", bindings=state())
        bind()
        wait_for("fresh explicit binding to B", lambda: state() == [0,0,1])
        focus("A")
        wait_for("second detach", lambda: state() == [0,0,0])
        assert len(fields()) == 2
        record("detached with both fields intact", bindings=state())
    finally:
        if target.poll() is None:
            fields("quit")
        assert target.wait(timeout=10) == 0


expected = original
phases = ("focus",) if os.environ.get("SUITE") == "voice-focus" else ("initialize", "edit", "conflict", "board", "draft", "resume", "reopen")
for phase in phases:
    with (work / (phase + ".log")).open("wb") as log:
        child = subprocess.Popen([app / "Contents/MacOS/NearpaneHost"], stdout=log, stderr=log,
                                 env=dict(os.environ, CFFIXED_USER_HOME=str(work), NEARPANE_DEVELOPMENT_APP=str(app)))
    try:
        index = root / "profile-index.json"
        wait_for("private profile", index.is_file, 25)
        generation = root / "generations" / str(uuid.UUID(json.loads(index.read_text())["active"]))
        db = generation / "Nearpane/Voice/Saytile.sqlite"
        wait_for("private writer", lambda: subprocess.run(["lsof", "-a", "-p", str(child.pid), "-t", root / "writer.lock"],
                 capture_output=True).stdout.strip() == str(child.pid).encode())
        archive()
        if phase == "focus":
            wait_for("empty store", db.is_file)
            focus_trial()
        elif phase == "initialize":
            wait_for("empty store", db.is_file)
        elif phase == "edit":
            replay()
        elif phase == "conflict":
            expected = conflict()
        elif phase in ("board", "resume"):
            expected = cross_surface(expected, phase)
        elif phase == "draft":
            staged_owner = cross_surface(expected, phase)
        else:
            assert wait_for("reopened row", editor)["value"] == "".join(expected)
            assert saved() == (expected, 0)
            record("reopen", recordings=expected)
        control("quit")
        assert child.wait(timeout=30) == 0
        record(phase + " normal exit")
        if phase == "focus":
            continue
        if phase == "initialize":
            seed(db)
        elif phase == "draft":
            assert saved() == (expected, 1)
        else:
            assert saved() == (expected, 0)
    except Exception:
        if child.poll() is None:
            try:
                print("visible identifiers", list(nodes())[:80], "editor", editor(), flush=True)
                if phase in ("board", "draft", "resume"):
                    print("text areas", [n for n in control("tree") if n["role"] == "AXTextArea"], flush=True)
                if phase not in ("initialize", "focus"):
                    print("stored", saved(), flush=True)
            finally:
                child.terminate()
        raise
