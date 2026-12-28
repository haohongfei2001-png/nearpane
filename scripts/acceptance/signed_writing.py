"""Regression checks for the signed host, only on an empty, disposable Actions Mac."""
import hashlib
import json
import os
import shutil
import time
import uuid
from pathlib import Path

EDITOR = "notebook-editor-document"
TASK = "ORIGINAL_TASK"
LOCAL = "LOCAL_NOTE_28361"
FOREIGN = "EXTERNAL_76033"


def body(doc):
    return "".join(b["body"] for d in doc["days"] for b in d["blocks"])


def journal_line(task):
    return json.dumps(dict(blockID=task["id"],schemaVersion=2,previousUpdatedAt=task["updatedAt"],
        updatedAt=task["updatedAt"]+100, previousLength=len(TASK), location=0,
        length=len(TASK), replacement=FOREIGN),separators=(",",":")).encode()


def run(case, u):
    require, until = u.require, u.until
    def stopped():
        require(not case.writer_held() and not case.observe("before-snapshot")["productProcesses"], "Active profile")
    def press(operation, **kwargs):
        code, data = case.control(operation, **kwargs)
        require(code == 0, operation + " failed: " + str(data))
    def read():
        result=case.read_json(primary)
        require(result["taskRecords"][0]["body"]==TASK and FOREIGN not in body(result),"Foreign replay")
        return result
    def open_note(label, text):
        require(case.launch(label,require_window=False)==case.baseline_profile,"User settings changed")
        require(case.notebook().get("value")==text,"Wrong text on cold open")
    def select_editor():
        press("click", identifier=EDITOR)
        press("key", identifier=EDITOR, keyCode=0, flags=1<<20)
        until(lambda:(case.node(EDITOR) or {}).get("selectedText")==u.MARKER,5,"No select-all in expected editor")
    def closed_legacy(build, name):
        stopped()
        previous = case.cdhash
        app,proof = apps[build]
        case.cdhash=proof["cdHash"]
        case.run("launch_"+name,["/usr/bin/open", "-n",app])
        case.active_identity=case.observe_pid(app)
        case.runtime_app=app
        until(case.writer_held,20,"Old app did not enter profile")
        # Never write via an old build. Require the actual read-only warning.
        def warning():
            code, rows=case.control("tree",includeMenus=True)
            if code or not isinstance(rows,list):return False
            case.write(name+"-tree.json",rows)
            text=case.visible_text(rows)
            return "更新版本" in text or "更新应用后" in text
        if not warning():
            if not case.node("settings-nav-memoArchive") and not case.node("main-nav-library"):
                case.run("old_reopen",["/usr/bin/open",app])
            def entry():
                return case.node("settings-nav-memoArchive") or case.node("main-nav-library") or warning()
            ready=until(entry,10,"No archive entry on older host")
            if isinstance(ready,dict):case.press(ready["id"])
            if case.node("settings-nav-memoArchive") and not warning():case.press("settings-nav-memoArchive")
        until(warning,9,"No clear newer-version warning on "+build)
        case.terminate(name+"-quit")
        case.cdhash=previous
        case.runtime_app=None
        require(primary.read_bytes()==protected and log.read_bytes()==extended and mirror.is_dir(),
                "Old app overwrote protected files")
        case.passed("protectedOn"+build, snapshot=u.digest(primary),journal=u.digest(log), **proof)

    case.prepare()
    case.start()
    stopped()
    folder=case.generation/"Nearpane"
    primary=folder/"sidebar-notebook.json"
    log=folder/"sidebar-notebook.journal-v2.jsonl"
    mirror=folder/"sidebar-notebook.recovery.json"
    seed=case.read_json(primary)
    require(not seed["taskRecords"] and body(seed)==u.MARKER and not log.exists(),"Unexpected seed")
    task=dict(seed["days"][0]["blocks"][0],kind="task",id=str(uuid.uuid4()),body=TASK)
    seed["taskRecords"]=[task]
    for item in (primary,mirror):
        require(item.resolve()==item and item.stat().st_nlink==1,"Unsafe fixture")
        item.write_text(json.dumps(seed))
    open_note("baseline",u.MARKER)
    select_editor()
    line=journal_line(task)
    external=(line+b"\n")*2
    mirror.rename(case.work/"before-mirror.json")
    mirror.mkdir()
    with log.open("xb") as f:f.write(external)
    press("type",identifier=EDITOR,text=LOCAL)
    until(lambda:(case.node(EDITOR) or {}).get("value")==LOCAL,8,"Edit did not reach the document")
    press("quit")
    until(lambda:case.node("np.quit.window-recovery.keep"),15,"Unsaved writing did not stop exit")
    require(case.writer_held() and case.observe_pid(case.app)==case.active_identity, "Wrong process after refused quit")
    protected=primary.read_bytes()
    doc=read()
    require(body(doc)==LOCAL and doc["schemaVersion"]==7 and log.read_bytes()==external
            and doc["excludedJournalLengths"]==[len(external)],"Missing protected checkpoint")
    case.passed("exitRefusedAndUnchangedForeignTaskQuarantined", protectedSHA=u.digest(primary), foreignSHA=u.digest(log))
    # Model an external CRLF rewrite followed by an additional record.
    extended=(line+b"\r\n")*2+line
    log.write_bytes(extended)
    mirror.rmdir()
    until(lambda:case.node("np.quit.window-recovery.retry"),10,"Retry not available")
    # An AXPress RPC can lose its reply when its own host exits. Use one
    # hit-tested mouse click and observe the kernel exit status independently.
    def click_retry(target):
        key="np.quit.window-recovery.retry"
        require(case.observe_pid(case.app)==target,"Retry host changed")
        err,hit=case.control("point",identifier=key)
        require(err==0 and hit.get("hitsTarget") and hit["hitPID"]==target["pid"],"Retry target covered")
        press("click",identifier=key)
        case.receipt.setdefault("nativeActions",[]).append(
            {"operation":"click","identifier":key,"pid":target["pid"],"point":hit})
        case.save()
    case.observe_clean_exit("restored-exit",click_retry)
    until(lambda:not case.observe("after-retry")["productProcesses"] and not case.writer_held(),8,"Writer still held")
    case.active_identity=None
    require(body(read())==LOCAL and primary.read_bytes()==mirror.read_bytes(), "Divergent snapshots")
    preserved=[p for p in folder.glob("sidebar-notebook.journal-preserved-*") if p.read_bytes()==extended]
    require(len(preserved)==1 and not log.exists(),"Exact external records not preserved")
    case.passed("exitRetryKeepsBothSources", savedSHA=u.digest(primary), externalSHA=u.digest(preserved[0]))
    open_note("repaired",LOCAL)
    until(lambda:case.node("notebook-acknowledge-partial-recovery"),10,"No external edit notice")
    case.press("notebook-acknowledge-partial-recovery")
    case.terminate("acknowledged")
    require(read()["schemaVersion"]==6 and body(read())==LOCAL and primary.read_bytes()==mirror.read_bytes(),
            "Snapshot not backward compatible after acknowledgment")
    open_note("normal-reopen",LOCAL)
    case.terminate("normal-quit")
    case.passed("acknowledgementRestoresCompatibleSnapshot", schema=6)
    # Preserve a separate clone and reconstruct the observed power-loss
    # boundary in the synthetic generation. Never stop or kill a process.
    stopped()
    shutil.copytree(case.root,case.work/"acknowledged")
    primary.write_bytes(protected)
    mirror.rename(case.work/"repaired-mirror.json")
    mirror.mkdir()
    with log.open("xb") as f:f.write(extended)
    open_note("cold-excluded",LOCAL)
    require(body(read())==LOCAL and log.read_bytes()==extended,"External journal applied at cold start")
    case.passed("coldReadPreservesTaskAcrossCRLFAppend", protectedSHA=u.digest(primary))
    mirror.rmdir()
    case.terminate("cold-exit")
    require(body(read())==LOCAL and primary.read_bytes()==mirror.read_bytes(),"Cold retry did not save both files")
    case.passed("coldRetrySafe")
    if os.environ.get("OBSERVE_DOWNGRADE")=="yes":
        apps=case.legacy
        for build in ("141","140"):
            stopped()
            primary.write_bytes(protected)
            if mirror.is_file():mirror.rename(case.work/("kept-"+build+".json"))
            mirror.mkdir(exist_ok=True)
            log.write_bytes(extended)
            closed_legacy(build,"older-"+build)
    case.receipt["status"]="PASS_SCOPED_WRITING"
