"""Reproduce notebook checkpoint replacement in the signed UI on a fresh Mac."""
import json
import unicodedata

def run(case,u):
    case.prepare()
    case.start()
    require,until=u.require,u.until
    folder=case.generation/"Nearpane"
    primary=folder/"sidebar-notebook.json"
    mirror=folder/"sidebar-notebook.recovery.json"
    journal=folder/"sidebar-notebook.journal-v2.jsonl"
    editor="notebook-editor-document"
    seed=primary.read_bytes()
    def control(op,**opts):
        code,reply=case.control(op,**opts)
        require(code==0,op+" failed: "+str(reply))
    def read():
        return case.read_json(primary)
    def block(doc):
        return doc["days"][0]["blocks"][0]
    def units(text):
        return len(text.encode("utf-16-le"))//2
    def reopen(label,expected):
        require(case.launch(label,require_window=False)==case.baseline_profile,"Unexpected profile")
        require(case.notebook()["value"]==expected,"Unexpected text on "+label)
    def append(s,expected):
        control("type",identifier=editor,text=s)
        until(lambda:(case.node(editor) or {}).get("value")==expected,7,"Expected live text "+expected)
    def click_retry(identity):
        key="np.quit.window-recovery.retry"
        code,hit=case.control("point",identifier=key)
        require(case.observe_pid(case.app)==identity and code==0 and hit.get("hitsTarget") and hit["hitPID"]==identity["pid"],"Retry target covered")
        control("click",identifier=key)
    def external(doc):
        t=folder/"test-checkpoint.tmp"
        with t.open("xb") as fp: fp.write(json.dumps(doc).encode())
        t.replace(primary)
        return primary.read_bytes()
    for label,word,change in [("exact","\u00e9",False),("decomposed","\u00e9",True),("reordered","a\u0301\u0323",True)]:
        require(not case.writer_held() and not case.observe("before-"+label)["productProcesses"] and not journal.exists(),"Active generation")
        doc=json.loads(seed)
        original="甲"+word
        require(block(doc)["body"]==u.MARKER and not doc["taskRecords"],"Unexpected profile")
        block(doc)["body"]=original
        for p in (primary,mirror):
            require(p.resolve()==p and p.stat().st_nlink==1,"Unsafe fixture")
            p.write_text(json.dumps(doc))
        reopen("open-"+label,original)
        control("click",identifier=editor)
        control("key",identifier=editor,keyCode=0,flags=1<<20)
        control("key",identifier=editor,keyCode=124,flags=0)
        until(lambda:(case.node(editor) or {}).get("selectedRange")==[units(original),0],6,"Wrong initial caret")
        live=original+"乙"
        append("乙",live)
        until(lambda:journal.is_file() and journal.stat().st_size>0,9,"Missing accepted edit")
        base=read()
        j=json.loads(journal.read_bytes())
        case.write(label+"-journal.json",j)
        require(j["blockID"].lower()==block(base)["id"].lower() and j["length"]==0 and j["location"]==units(original)
            and j["replacement"]=="乙" and block(base)["body"]==original,"Unexpected journal")
        remote=unicodedata.normalize("NFD",live) if change else live
        require((remote!=live)==change and unicodedata.normalize("NFC",remote)==unicodedata.normalize("NFC",live),"Invalid witness")
        block(base).update(body=remote,updatedAt=j["updatedAt"])
        if j.get("writingSession"):base["writingSession"]=j["writingSession"]
        before=external(base)
        journal.rename(case.work/(label+"-retired.jsonl"))
        append("丙",live+"丙")
        if change:
            control("quit")
            until(lambda:case.node("np.quit.window-recovery.keep"),15,"Exit did not preserve a conflict")
            require(case.writer_held() and case.node(editor)["value"]==live+"丙" and primary.read_bytes()==before and not journal.exists(),"Conflicting editor, journal or original lost")
            case.passed(label+"RetainedBoth",local=live+"丙",external=remote,localBaseUnits=units(live),externalUnits=units(remote),disk=u.digest(primary))
            case.write(label+"-external.json",read())
            block(base)["body"]=live
            external(base)
            case.observe_clean_exit("retry-"+label,click_retry)
            until(lambda:not case.observe("after-"+label)["productProcesses"] and not case.writer_held(),9,"Writer still active")
            case.active_identity=None
        else:
            case.terminate("clean-exact")
        reopen("cold-"+label,live+"丙")
        case.terminate("done-"+label)
        require(block(read())["body"]==live+"丙" and primary.read_bytes()==mirror.read_bytes(),"Stored text changed after reopening")
        case.passed(label+"ColdReopen",body=live+"丙",snapshot=u.digest(primary))
    case.receipt.update(status="PASS_SCOPED_BASE",scope="Exact external compaction, changed UTF-16 length and changed combining mark order, refused exit, external reconciliation and cold read.")

