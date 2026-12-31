"""Read-only database checks and local-only editing on the fresh 149 runner."""
import hashlib
import json
import sqlite3
import subprocess

HEADER = "product=Nearpane\ncomponent=general\nmacOS=not-included\n\n"
FIELD = "np.feedback.text"
EDITOR = "notebook-editor-document"


def run(case, u):
    require, until = u.require, u.until
    case.prepare()
    case.start()
    db = case.root/"Feedback"/"feedback.sqlite"
    def saved():
        if not db.exists():return None
        require(db.resolve()==db,"Invalid draft path")
        con=sqlite3.connect(db.as_uri()+"?mode=ro",uri=True)
        try:
            for table in ("reports","submissions"):
                require(con.execute("SELECT count(*) FROM "+table).fetchone()==(0,), "Unexpected queued report")
            return json.loads(con.execute("SELECT payload FROM draft WHERE id=1").fetchone()[0])["text"]
        finally:
            con.close()

    def action(op, **kw):
        code, info = case.control(op, **kw)
        require(not code, op+" failed: "+str(info))

    def edit(text):
        action("value",identifier=FIELD,value=text)
        count=len(text.encode("utf-16-le"))//2
        until(lambda:(case.node(FIELD) or {}).get("length")==count,10,"Native draft length mismatch")

    def open_draft(label):
        require(case.launch(label,require_window=False)==case.baseline_profile,"Unexpected profile")
        case.run("reopen_app",["/usr/bin/open",case.app])
        until(lambda:case.node("main-nav-settings") or case.node("settings-nav-app") or case.node("np.update.status"),
              12,"Cannot find main settings")
        case.settings()
        if not case.node(FIELD):case.press("np.feedback.open")
        return until(lambda:case.node(FIELD),12,"No native feedback editor")

    first=open_draft("open-draft")
    require(not first.get("value") and not saved(),"Nonempty initial draft")
    limit=131072-len(HEADER.encode())
    full=("abc123\n"*20000)[:limit-1]+"Z"
    edit(full)
    until(lambda:saved()==HEADER+full,10,"Full draft not persisted")
    case.passed("exactLimitDurable",bytes=len(saved().encode()))
    edit(full+"!")
    until(lambda:" 1 字节" in case.visible_text(case.tree()),8,"No exact UTF-8 overrun warning")
    for n in (1,2):
        action("quit")
        until(lambda:case.node("np.quit.window-recovery.keep"),12,"Oversized draft did not prevent quit")
        require(case.observe_pid(case.app)==case.active_identity and case.writer_held() and saved()==HEADER+full,
                "Lost last persisted draft or changed writer")
        case.press("np.quit.window-recovery.keep")
        until(lambda:not case.node("np.quit.window-recovery.keep"),10,"Continue did not close refusal panel")
        require(case.node(FIELD).get("length")==len(full)+1, "Uncommitted draft lost")
        case.passed("refusal"+str(n),storedBytes=len(saved().encode()))
    long_text="中文🌱\n"*13000+"尾行"
    edit(long_text)
    until(lambda:"复制全文" in case.visible_text(case.tree()),8,"Missing copy action")
    def copy_visible():
        err, point=case.control("point",identifier="复制全文")
        return not err and point.get("hitsTarget")
    if not copy_visible():
        action("scroll",identifier="nearpane-main-window",pixels=-1280)
        until(copy_visible,10,"Copy button is outside the visible form")
    subprocess.run(["/usr/bin/pbcopy"],input=b"unreplaced-sentinel",check=True)
    action("click",identifier="复制全文")
    def copied():
        data=subprocess.check_output(["/usr/bin/pbpaste"],env={"LANG":"en_US.UTF-8","LC_ALL":"en_US.UTF-8"})
        return data if data==long_text.encode() else None
    data=until(copied,10,"Native click did not copy complete UTF-8 text")
    require(data==long_text.encode() and saved()==HEADER+full,"Copy or saved bytes changed")
    case.passed("oversizedUnicodeCopyExact",size=len(data),digest=hashlib.sha256(data).hexdigest())
    short="已缩短的本地测试 🌿"
    edit(short)
    until(lambda:saved()==HEADER+short,10,"Shortened draft not saved")
    case.terminate("shortened-quit")
    require(open_draft("draft-restart").get("value")==short and saved()==HEADER+short, "Draft restart mismatch")
    case.passed("restartShortDraftNoSubmission")
    case.terminate("draft-exit")
    require(case.launch("search",require_window=False)==case.baseline_profile, "Profile changed")
    require(case.notebook().get("value")==u.MARKER,"Note changed")
    for n in range(2):
        action("click",identifier="notebook-show-search")
        until(lambda:(case.node("notebook-search") or {}).get("AXFocused"),6,"Search focus missed")
        action("type",identifier="notebook-search",text="READBACK")
        until(lambda:case.node("notebook-search-count"),8,"Search missed")
        require(case.node("notebook-search").get("value")=="READBACK" and case.node(EDITOR).get("value")==u.MARKER,
                "Keystroke diverted")
        action("click",identifier="notebook-close-search")
        until(lambda:case.node("notebook-show-search"),6,"Search did not close")
        case.passed("searchFocus"+str(n+1))
    case.check_note("searchPreservesDocument")
    case.receipt["status"]="PASS_SCOPED_DRAFT_SEARCH"
