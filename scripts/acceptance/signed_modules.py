"""Verify the original signed controls, read-only history, module files and preferences across launches."""
import time


def run(case,u):
    u.hosted()
    require,until=u.require,u.until
    case.prepare()
    case.start()
    base=case.baseline_profile
    memo,screen,lyrics=u.install.NOTEBOOK,u.install.RIFTLET,u.install.LYRICS
    def config():return case.read_json(case.generation/"Nearpane/host-configuration.json")["modules"]
    def actual(k):return next(x["enabled"] for x in config() if x["id"]==k)
    def surfaces():
        return [r['id'] for r in case.tree() if r.get("id","").startswith("nearpane-domain-com.")]
    def receipts():
        return {k:u.install.digest(case.generation/"Nearpane/Modules/Installed"/k/"install-receipt.json") for k in [screen,lyrics]}
    prior=case.profile
    def profile():
        require(case.read_json(case.root/"profile-index.json")["active"]==base["active"],"Wrong generation")
        require(receipts()==base["installedReceiptSHA256"],"Bundled modules were changed by the switch")
        return dict(base,moduleChoices=config())
    def action(op,**kw):
        code,data=case.control(op,**kw)
        require(code==0,str(data))
        time.sleep(.2)
    def go():
        if not case.node("main-nav-modules") and case.node("main-go-back"):
            case.press("main-go-back")
        case.press("main-nav-modules")
        until(lambda:case.node("module-management") or case.node("module-enabled-"+memo),6,"Missing module controls")
    def change(k,to):
        require(actual(k)!=to,"Unexpected choice before switch")
        key="module-enabled-"+k
        def point():
            code,p=case.control("point",identifier=key)
            return not code and p.get("hitsTarget")
        if not point():
            action("scroll",identifier="nearpane-main-window",pixels=1280 if to==False else -1280)
            until(point,6,"Switch not visible "+k)
        action("click",identifier=key)
        until(lambda:actual(k)==to,10,"Choice not saved "+k)
        until(lambda:("nearpane-domain-"+k in surfaces())==to,6,"Wrong button after change")
        require(receipts()==base["installedReceiptSHA256"],"Unnecessary installation")
    def archive(tag):
        case.press("settings-nav-memoArchive")
        def read():
            rows=case.tree()
            return rows if any(u.MARKER in str(n.get(key,"")) for n in rows for key in ["value","AXTitle","AXDescription"]) else None
        rows=until(read,8,"Saved text not visible in archive")
        ids={n.get("id") for n in rows}
        require("retained-history-"+memo in ids and "notebook-editor-document" not in ids and
                "module-history-close" not in ids and not actual(memo),"History allowed edits, created a modal, or revived the switch")
        require(case.notebook_files()==case.notes,"Reading mutated original")
        case.passed(tag,retained=True)
    case.launch("start",require_window=True)
    go()
    change(memo,False)
    archive("disabledMemoReadOnlyInPlace")
    go()
    change(screen,False)
    case.profile=profile
    disabled=config()
    case.terminate("disabled-quit")
    after=case.launch("both-disabled",require_window=True)
    require(after["moduleChoices"]==disabled and not actual(memo) and not actual(screen),"Disabled service returned")
    case.verify_installed_signatures(after)
    case.passed("restartPreservesDisabledAndSeals",order=surfaces())
    archive("disabledMemoReadableOnReopen")
    go()
    change(memo,True)
    change(screen,True)
    require(case.notebook().get("value")==u.MARKER,"Reenabled note changed")
    case.terminate("enabled-quit")
    case.profile=prior
    require(case.launch("enabled",require_window=True)==base,"Wrong profile after restoring original choices")
    case.check_note("sameNoteAfterReenable")
    case.receipt.update(status="PASS_SCOPED_MODULES",scope="Signed fresh account, two visible switches. Not a cross-version or forced-offline test.")
