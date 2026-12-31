"""Operate on disposable duplicate text in the same signed task, across two native editors."""
import json, time, uuid
import subprocess


def run(case,u,paste=False):
    u.hosted()
    require,until=u.require,u.until
    case.prepare()
    case.start()
    require(not case.writer_held(),"Profile in use")
    root=case.generation/"Nearpane"
    primary=root/"sidebar-notebook.json"
    mirror=root/"sidebar-notebook.recovery.json"
    seed=case.read_json(primary)
    require(not seed["taskRecords"],"Expected a fresh profile")
    text="甲乙"
    task=dict(seed["days"][0]["blocks"][0],kind="task",id=str(uuid.uuid4()).upper(),body=text)
    seed["taskRecords"]=[task]
    for p in (primary,mirror):
        require(p.resolve()==p and p.stat().st_nlink==1,"Invalid task fixture")
        p.write_text(json.dumps(seed))
    ident="task-board-editor-"+task["id"]
    def action(op,**kw):
        code,result=case.control(op,**kw)
        require(code==0,"Action "+op+" "+str(result))
        time.sleep(.13)
    def click(key):
        until(lambda:case.node(key),5,"Unavailable "+key)
        action("click",identifier=key)
    def rows():
        entries=[n for n in case.tree() if n.get("id")==ident and n.get("frame") and n["frame"][2]>15 and n.get("role")=="AXTextArea"]
        return sorted(entries,key=lambda n:n["frame"][2],reverse=True)
    def pair():
        r=rows()
        return r if len(r)==2 and r[0]["frame"][2]>r[1]["frame"][2] else None
    def verify(value):
        return until(lambda:(lambda r:r if r and all(n.get("value")==value for n in r) else None)(pair()),6,"Wrong synchronized task: "+value)
    def select(which):
        x,y,w,h=pair()[which]["frame"]
        action("pointer",point=[x+min(20,w/2),y+h/2])
        until(lambda:pair()[which].get("AXFocused"),4,"Editor did not receive focus")
    def key(code,flags=0):
        action("key",identifier=ident,keyCode=code,flags=flags)
    cmd,shift=1<<20,1<<17
    require(case.launch("two-editors",require_window=True)==case.baseline_profile,"Profile changed")
    if not case.node("settings-nav-tasksArchive"):click("main-go-back")
    click("settings-nav-tasksArchive")
    click("nearpane-domain-com.holdsnow.nearpane.tasks")
    until(pair,8,"Expected two views of one task")
    verify(text)
    case.passed("sameTaskInBothEditors",areas=[n["frame"] for n in pair()])
    operations=[] if paste else [(o,f) for o in ('delete','cut','replace') for f in [True,False]]
    for i,(op,front) in enumerate(operations):
        select(0)
        key(123,cmd)
        key(124,shift)
        require(pair()[0].get("selectedRange")==[0,1],"Original character not selected")
        select(1)
        key(123 if front else 124,cmd)
        subprocess.run(["/usr/bin/pbcopy"],input=text.encode(),check=True)
        key(9,cmd)
        r=verify(text*2)
        expected=[2 if front else 0,1]
        case.receipt.setdefault("peerRanges",[]).append([n.get("selectedRange") for n in r])
        case.save()
        require(r[0].get("selectedRange")==expected,"Lost or misplaced original selection")
        frame=case.node("nearpane-main-window")["frame"]
        # Return through the title bar without touching the selected text.
        action("pointer",point=[frame[0]+frame[2]//2,frame[1]+12])
        until(lambda:pair()[0].get("AXFocused") and not pair()[1].get("AXFocused"),5,"Title click did not restore the original editor")
        require(pair()[0].get("selectedRange")==expected,"Moved selection on window return")
        if op=="replace":
            action("type",identifier=ident,text="丁")
            verify("甲乙丁乙" if front else "丁乙甲乙")
        else:
            if op=="cut":
                key(7,cmd)
                require(subprocess.check_output(["/usr/bin/pbpaste"],env={"LANG":"en_US.UTF-8","LC_ALL":"en_US.UTF-8"})=="甲".encode(),"Clipboard did not contain the exact original")
            else:
                key(51)
            verify("甲乙乙" if front else "乙甲乙")
        case.passed(op+"Original"+str(i),selected=expected)
        key(6,cmd)
        verify(text*2)
        case.passed("undo"+op.title()+str(i))
        if i!=5:
            key(0,cmd)
            action("type",identifier=ident,text=text)
            verify(text)
    # A contiguous replacement with different text must not retarget a stale delete.
    def select_middle(which):
        select(which)
        key(123,cmd)
        key(124)
        key(124,shift)
        require(pair()[which].get("selectedRange")==[1,1],"Unable to select the middle character")
    outcomes=[]
    for modifier in ([0] if paste else [0,1<<19]):
        select(0)
        key(0,cmd)
        action("type",identifier=ident,text="甲乙丙")
        verify("甲乙丙")
        select_middle(0)
        select_middle(1)
        action("type",identifier=ident,text="丁")
        verify("甲丁丙")
        frame=case.node("nearpane-main-window")["frame"]
        # Return through the title bar without touching the selected text.
        action("pointer",point=[frame[0]+frame[2]//2,frame[1]+12])
        until(lambda:pair()[0].get("AXFocused") and not pair()[1].get("AXFocused"),5,"Title click did not restore the original editor")
        before=pair()[0].get("selectedRange")
        if paste:
            subprocess.run(["/usr/bin/pbcopy"], input="新".encode(),check=True)
            key(9,cmd)
            time.sleep(.3)
            require(all(n.get("value")=="甲丁丙" for n in pair()),"Stale paste retargeted after external replacement")
            require(subprocess.check_output(["/usr/bin/pbpaste"],env={"LC_ALL":"en_US.UTF-8"})=="新".encode(),"Changed clipboard on refusal")
            case.passed("stalePasteRetainsTextAndClipboard")
            # Explicit repositioning should immediately allow paste.
            select(0)
            key(124,cmd)
            key(123)
            require(pair()[0].get("selectedRange")==[2,0],"Wrong explicit paste caret")
            key(9,cmd)
            verify("甲丁新丙")
            key(6,cmd)
            verify("甲丁丙")
            case.passed("explicitPasteOnceUndo")
            select_middle(0)
            key(9,cmd)
            verify("甲新丙")
            key(6,cmd)
            verify("甲丁丙")
            case.passed("selectedReplaceUndo")
            break
        key(51,modifier)
        time.sleep(.3)
        result=[r.get("value") for r in pair()]
        outcomes.append(dict(option=bool(modifier),before=before,after=result))
        case.receipt["afterPeerReplacedSelection"]=outcomes
        case.save()
        if result==["甲丁丙","甲丁丙"]:
            select_middle(0)
            key(51)
            verify("甲丙")
            key(6,cmd)
            verify("甲丁丙")
            case.passed("explicitReselectDeleteUndo"+str(modifier))
    case.terminate("save-both")
    # Only the cold launch reads both the checkpoint and the accepted journal.
    case.receipt["checkpointBeforeJournalReplay"]=case.read_json(primary)["taskRecords"][0]["body"]
    stored="甲丁丙"
    case.launch("verify-closed",require_window=True)
    if not rows():
        if not case.node("settings-nav-tasksArchive"):click("main-go-back")
        click("settings-nav-tasksArchive")
    until(lambda:rows() and all(n.get("value")==stored for n in rows()),8,"Wrong content on reopen")
    require(case.notebook().get("value")==u.MARKER,"Unrelated note was altered")
    case.terminate("after-readback")
    case.passed("reopensWithExactTask",actual=stored)
    if paste:
        require(case.receipt["checks"]["selectedReplaceUndo"]=="PASS","No paste trial")
        case.receipt.update(status="PASS_SCOPED_PASTE",scope="Two surfaces and one same-document stale paste, then explicit repositioning, paste, selection replacement, undo and reopen.")
        return
    require(len(outcomes)==2 and all(i["after"]==["甲丁丙","甲丁丙"] for i in outcomes),"Selection replaced in peer permitted a stale delete")
    case.passed("noStaleDeleteOrWordDeleteAfterFullPeerSync")
    case.receipt.update(status="PASS_SCOPED_TASKS",scope="Duplicate task prepended and appended, delete, undo, replace peer selection, delete and word-delete across windows, persisted result.")
