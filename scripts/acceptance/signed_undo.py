"""Repeat the joined-day undo regression in an isolated Actions account."""
import json
import uuid
from datetime import date, timedelta

def run(case,u):
    case.prepare()
    case.start()
    require,until=u.require,u.until
    folder=case.generation/"Nearpane"
    primary=folder/"sidebar-notebook.json"
    mirror=folder/"sidebar-notebook.recovery.json"
    log=folder/"sidebar-notebook.journal-v2.jsonl"
    doc=case.read_json(primary)
    require(not case.writer_held() and not log.exists() and not case.observe("before-undo")["productProcesses"],"Active profile")
    require(doc["days"][0]["blocks"][0]["body"]==u.MARKER and not doc["taskRecords"],"Unexpected baseline")
    seed=doc["days"][0]["blocks"][0]
    doc.pop("writingSession",None)
    doc["days"]=[]
    for index,body in enumerate(["甲乙","丙"]):
        key=(date(2026,1,1)+timedelta(days=index)).isoformat()
        stamp=(date.fromisoformat(key)-date(2001,1,1)).days*86400+43200
        block=dict(seed,id=str(uuid.uuid4()),body=body,createdAt=stamp,updatedAt=stamp,
                   localDayKey=key,timeZoneIdentifier="GMT",joinsPrevious=bool(index))
        doc["days"].append(dict(dateKey=key,timeZoneIdentifier="GMT",firstEntryAt=stamp,blocks=[block]))
    for p in (primary,mirror):
        require(p.resolve()==p and p.stat().st_nlink==1,"Unsafe fixture")
        p.write_text(json.dumps(doc))
    editor="notebook-editor-document"
    def reopen(label):
        require(case.launch(label,require_window=False)==case.baseline_profile,"Profile changed")
        require(case.notebook()["value"]=="甲乙丙","Cross-day text mismatch on "+label)
    def control(op,**opts):
        code,reply=case.control(op,**opts)
        require(code==0,op+" failed: "+str(reply))
    def key(code,flags=0):
        control("key",identifier=editor,keyCode=code,flags=flags)
    def field(name,value):
        until(lambda:(case.node(editor) or {}).get(name)==value,6,"Expected "+name+" "+str(value))
    def preserved():
        saved=case.read_json(primary)
        return [(d['dateKey'],b['id'],b['body']) for d in saved['days'] for b in d['blocks']]==[(d['dateKey'],b['id'],b['body']) for d in doc['days'] for b in d['blocks']]
    reopen("joined")
    mirror.rename(case.work/"before-undo-mirror.json")
    mirror.mkdir()
    control("click",identifier=editor)
    key(0,1<<20);field("selectedText","甲乙丙")
    key(124);field("selectedRange",[3,0])
    key(123);field("selectedRange",[2,0])
    key(51);field("value","甲丙")
    until(lambda:log.is_file() and log.stat().st_size>0,12,"Missing deletion journal")
    deleted=log.read_bytes()
    case.passed("joinedDayDeletionPersisted",journal=u.digest(log))
    key(6,1<<20);field("value","甲乙丙")
    control("quit")
    until(lambda:case.node("np.quit.window-recovery.keep"),16,"Did not protect pending undo")
    require(case.writer_held() and preserved() and log.read_bytes()==deleted,"Pending undo lost")
    case.passed("undoRestoresBothDaysWithBlockedMirror",primary=u.digest(primary))
    mirror.rmdir()
    def retry(target):
        require(case.observe_pid(case.app)==target,"Unexpected PID")
        ident="np.quit.window-recovery.retry"
        code,hit=case.control("point",identifier=ident)
        require(code==0 and hit.get("hitsTarget") and hit["hitPID"]==target["pid"],"Retry obscured")
        control("click",identifier=ident)
    case.observe_clean_exit("undo-retry",retry)
    until(lambda:not case.observe("undo-exited")["productProcesses"] and not case.writer_held(),8,"Still running")
    case.active_identity=None
    require(preserved() and mirror.read_bytes()==primary.read_bytes() and not log.exists(),"Undo retry failed")
    case.passed("undoRetryPreservesBothDays")
    reopen("undo-cold")
    case.terminate("undo-final")
    require(preserved() and mirror.read_bytes()==primary.read_bytes(),"Undo replayed on restart")
    case.passed("coldReopenPreservesUndoneTextAndDays",primary=u.digest(primary))
    case.receipt["status"]="PASS_SCOPED_UNDO"
