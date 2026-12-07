"""Exercise the signed install's lyric settings on a disposable macOS Actions user."""
import datetime
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

ax, output = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
started = time.monotonic()
deadline = started + 135
events = []
result = {"environment": "GitHub-hosted macOS", "events": events}
round_number=0
player_id = "nearpane-lyrics-player"
bundle = "com.holdsnow.nearpane.alpha"
module = "com.holdsnow.nearpane.lyrictile"
options = [(("自动",), None, 257), (("Apple Music",), "appleMusic", 258),
           (("Spotify",), "spotify", 259), (("QQ 音乐", "QQ Music"), "qqMusic", 260),
           (("网易云音乐", "NetEase Cloud Music"), "netease", 261)]

def save():
    result["durationSeconds"] = round(time.monotonic() - started, 3)
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_suffix(".tmp")
    tmp.write_text(json.dumps(result, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")
    tmp.replace(output)

def record(kind, **facts):
    events.append({"utc":datetime.datetime.now(datetime.timezone.utc).isoformat(),"event":kind,"round":round_number,**facts})
    save()

def invoke(*args):
    if time.monotonic() >= deadline:
        raise TimeoutError("bounded cloud settings sample ended")
    return subprocess.run(args, capture_output=True, timeout=min(3,max(.2,deadline-time.monotonic())))

def call(*args):
    p=invoke(str(ax),*args)
    return p.returncode, (json.loads(p.stdout) if p.stdout.strip() else None)

def tree():
    rc, data=call("tree")
    return data if not rc and isinstance(data,list) else []

def hit(rows,key):
    return next((e for e in rows if key in (e.get("id"),e.get("title"),e.get("desc"))),{})

def wait(check, seconds=2):
    until=min(time.monotonic()+seconds,deadline)
    while time.monotonic()<until:
        value=check()
        if value:return value
        time.sleep(.10)
    return False

def press(key):return call("press",key)[0]

def persisted():
    p=invoke("/usr/bin/defaults","export",bundle,"-")
    try:
        payload=plistlib.loads(p.stdout)["LyricTile.settings.v1"]
        return json.loads(payload)
    except (ValueError,KeyError,TypeError,plistlib.InvalidFileException):return None

def row_value(key):return hit(tree(),key).get("value")

def attest(cov,key,ui,field,val,label,rc):
    def matched():
        saved=persisted()
        return saved is not None and saved.get(field)==val and row_value(key)==ui
    passed=bool(wait(matched,1.15)) if rc==0 else False
    stored=persisted()
    record("control",coverage=cov,target=label,requested=val,ui=row_value(key),diskField=field,
           disk=(stored or {}).get(field),settingsRecordPresent=stored is not None,rc=rc,ok=passed)

def choose(labels,value,cov):
    selected=lambda:next((e.get("title") for e in tree() if e.get("role")=="AXMenuItem" and e.get("title") in labels),None)
    menu=selected()
    rc=0
    if not menu:
        rc=press(player_id)
        menu=wait(selected,1.4) if rc==0 else False
        if not menu and not any(e.get("role")=="AXMenuItem" for e in tree()):
            rc=press(player_id)
            menu=wait(selected,1.4) if rc==0 else False
    if not menu:
        record("control",coverage=cov,target=labels[0],ok=False,reason="requested player item unavailable",rc=rc)
        return
    rc=call("choose",menu)[0]
    wait(lambda:not any(e.get("role")=="AXMenuItem" for e in tree()),.7)
    attest(cov,player_id,menu,"preferredPlayer",value,menu,rc)

def open_settings():
    initial=tree()
    if hit(initial,"稍后"):press("稍后")
    if not hit(tree(),"main-nav-settings"):
        press("openMainWindow")
    if not wait(lambda:hit(tree(),"main-nav-settings"),8):
        initial=tree()
        record("management-unavailable",ids=[e.get("id") for e in initial if e.get("id")][:45],visibleButtons=[e.get("title") or e.get("desc") for e in initial if e.get("role")=="AXButton"][:20])
        return False
    press("main-nav-settings")
    if not wait(lambda:hit(tree(),"main-module-nav-"+module),1):
        press("main-nav-modules")
        wait(lambda:hit(tree(),"module-management"))
        download="module-download-"+module
        if hit(tree(),download):
            record("bundled-module-install",rc=press(download))
            wait(lambda:hit(tree(),"module-enabled-"+module),6)
        toggle="module-enabled-"+module
        if hit(tree(),toggle).get("value")==0:
            press(toggle);wait(lambda:hit(tree(),toggle).get("value")==1,4)
        press("main-nav-settings")
    press("main-module-nav-"+module)
    reached=wait(lambda:hit(tree(),player_id),4)
    if not reached:record("module-navigation-unavailable",ids=[e.get("id") for e in tree() if e.get("id")][:75])
    return reached

try:
    if os.geteuid()==0 or os.environ.get("GITHUB_ACTIONS")!="true" or os.environ.get("RUNNER_OS")!="macOS" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted" or not os.environ.get("NP127_EXPECTED_HOST","").isdigit():
        raise RuntimeError("requires disposable macOS Actions runner")
    rc,probe=call("probe")
    if not isinstance(probe,dict) or not probe.get("ax") or probe.get("locked"):
        result["blocked"]="Accessibility unavailable or user session locked"
        result["preflight"]={"utilityExit":rc,"ax":(probe or {}).get("ax"),"locked":(probe or {}).get("locked")}
    elif not open_settings():result["blocked"]="Music settings not reachable on signed install"
    else:
        result["initial"]={key:row_value(key) for key in [player_id,"标准","大","nearpane-lyrics-translation","nearpane-lyrics-online"]}
        for round_number in range(1,6):
            record("round",number=round_number)
            for labels,v,idx in options[1:]+options[:1]:choose(labels,v,idx)
            for label,target,idx in [("大",True,265),("标准",False,264)]:
                attest(idx,label,1,"largeText",target,label,press(label))
            for key,field,idx in [("nearpane-lyrics-translation","showTranslation",266),("nearpane-lyrics-online","onlineLyrics",267)]:
                for _ in range(2):
                    state=row_value(key)
                    if state not in (0,1):
                        record("control",coverage=idx,target=key,ok=False,reason="switch unavailable")
                        break
                    want=not state
                    attest(idx,key,int(want),field,want,key,press(key))
        press("main-nav-modules")
        left=bool(wait(lambda:hit(tree(),"module-management") and not hit(tree(),player_id),2))
        result["readbackAfterReentry"]=bool(left and open_settings())
        result["final"]={key:row_value(key) for key in [player_id,"标准","大","nearpane-lyrics-translation","nearpane-lyrics-online"]}
        result["finalSaved"]=persisted()
        result["pid"]=int(os.environ["NP127_EXPECTED_HOST"])
except Exception as exc:
    result["blockerOrInterruption"]=str(exc)
finally:save()
