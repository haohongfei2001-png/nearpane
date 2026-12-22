"""Observe the actual sidebar using the frozen, interactive signed three-window Host."""
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import time

from host_crash import completed_profile, confirm_home_and_workers, readback_configuration
from operator_desktops import snapshot, subject
from operator_mixed import hardware
from physical_gestures import (active, active_generation, fixture_group_controls, home_released,
                               opening_choice, quiet_authority, worker_children)
from signed_cohort import await_file, phase_evidence_names, raw_file, require, write
from r4_sidebar_native_evidence import native_state, verify_native_ownership
from r4_sidebar_evidence import bound_sample, uuid
from signed_gesture_session import GestureSession
from signed_sidebar_geometry import Observer


def frozen_release(checkout, candidate):
    """Use the distribution tools from the clean source sealed in the candidate."""
    root = checkout.resolve(strict=True)
    package = json.loads((candidate/"package-verification.json").read_bytes())
    def git(*args):
        return subprocess.check_output(["/usr/bin/git","-C",root,*args], text=True).strip()
    require(Path(git("rev-parse","--show-toplevel")) == root and git("rev-parse","HEAD") == package["sourceRevision"]
            and not git("status","--porcelain","--untracked-files=all"), "exact clean candidate checkout required")
    scripts = root/"scripts"
    sys.path.insert(0,str(scripts))
    try:
        spec = importlib.util.spec_from_file_location("frozen_nearpane_release",scripts/"public-release.py")
        release = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(release)
        require(release.ROOT == root and release.R4, "frozen R4 release tools required")
        return release
    finally:
        sys.path.pop(0)


def checked_observer(tool, required_hash, *, expected=None):
    require(tool is not None and required_hash, "supply the separately reviewed native sidebar observer and its SHA-256")
    tool = tool.resolve(strict=True)
    measured = subject(tool)
    require(measured["observerSHA256"] == required_hash and (expected is None or measured == expected),
            "different audited native observer or boot session")
    return tool,measured


def checked_card_driver(tool, expected):
    require(tool is not None and expected, "supply the reviewed card driver and its SHA-256")
    tool = tool.resolve(strict=True)
    subprocess.run(["/usr/bin/codesign","--verify","--strict","-R",
                    '=identifier "com.holdsnow.nearpane.ownership-card-driver"',tool],check=True)
    require(hashlib.sha256(tool.read_bytes()).hexdigest()==expected, "different reviewed card driver")
    return tool,expected


class NativeObserver(Observer):
    def collect_native(self, session, config, engine, controller, env, plan, observer, initial_hid, card_driver=None):
        folder = self.folder
        def signal_read(name, seconds):
            return json.loads(await_file(folder/f"physical-gesture-{name}.json", self.child, time.monotonic()+seconds))

        ready = signal_read("session", 35)
        live = GestureSession(session,folder,self.child,config,engine,plan,app=self.host.parents[2])
        original = json.loads((folder/"sidebar-observer-enrollment.json").read_bytes())
        live.confirm_enrolled(original)
        require(all(ready.get(k) == v for k,v in live.binding.items()) and ready["status"] == "READY"
                and ready["programmaticR4Inputs"] == 0 and len(ready["windows"]) == 3 and
                set(ready["windows"]) == {n for _,_,n in self.windows} and ready["home"] == self.home,
                "original frozen Host opening did not confirm three enrolled windows")

        def returned():
            live.request_release()
            r = signal_read("released", 25)
            require(all(r.get(k) == v for k,v in live.binding.items()) and r["status"] == "RETURNED"
                    and r["stageReleased"] is True and r["holdsDispatch"] is False, "original gesture Host did not release its worker")

        toggle_requested = False
        try:
            opening = original["initial"]
            require(opening["desktop"] == plan["opening"] and home_released(opening,self.home,True) and
                    quiet_authority(live.profile) is not None and worker_children(self.child.pid) == [],
                    "original idle worker, home or authority unavailable")
            groups = fixture_group_controls(live.profile,opening)
            controls = self.read("opening "+",".join(groups),"native-original-controls.json")
            choices = opening_choice(controls.get("fixtureCards",[]),groups,opening)
            require(len(groups)==3 and choices and set(groups) == {g.upper() for g in ready["groups"]} and hardware()==initial_hid,
                    "actual selection controls, original fixture groups or quiet console unavailable")
            action = None
            if card_driver:
                tool,digest = checked_card_driver(*card_driver)
                view = self.read("sidebar-groups","native-card-opening.json")
                bound_sample(view,self.scope,self.session)
                focused = {f"current-desktop-window:{r['pid']}:{r['number']}" for r in opening["members"] if r["focused"]}
                options = [r for r in view["cards"] if r["identifier"] in choices and
                           r["identifier"].startswith("current-desktop-window:") and r["identifier"] not in focused]
                require(options and hardware()==initial_hid and self.child.poll() is None, "no quiet original selection available")
                target = options[0]
                intention = dict(nonce=self.session,challenge=folder.name.removeprefix("host."),**self.scope,
                                 identifier=target["identifier"],panel=target["panel"],frame=target["frame"],driverSHA256=digest)
                write(folder/"native-card-intent.json",intention)
                result = subprocess.run([tool,"ownership-card",str(self.child.pid),str(self.scope["hostBirth"]),
                    self.scope["hostCDHash"],str(target["panel"]),target["identifier"],self.session,intention["challenge"],
                    json.dumps(initial_hid)],capture_output=True,timeout=10)
                (folder/"native-card-driver.stdout").write_bytes(result.stdout)
                (folder/"native-card-driver.stderr").write_bytes(result.stderr)
                require(result.returncode==0,"original card driver failed")
                action=json.loads(result.stdout)
                write(folder/"native-card-action.json",action)
                require(action["issued"] is True and action["ax"]==0 and hardware()==initial_hid,
                        "original AXPress reply or quiet hardware unavailable")
            else:
                print("请在现有侧栏单击其中一个夹具窗口卡片，保持指针在侧栏，等候归还确认。",flush=True)
            deadline = time.monotonic()+60
            count = 0
            while time.monotonic()<deadline:
                count += 1
                name = f"native-selection-{count}.json"
                sample = self.read("observe",name)
                hid = hardware()
                single_click = (initial_hid[0]+1,*initial_hid[1:])
                require(hid in ((initial_hid,) if card_driver else (initial_hid,single_click)), "hardware takeover during card selection")
                selected_input = hid == (initial_hid if card_driver else single_click)
                if selected_input and sample.get("origin") == "sidebar" and active(sample,self.home):
                    path, = list(live.profile.rglob("stage-visibility-v1.json"))
                    wal = raw_file(path,limit=2*1024*1024)
                    generation = active_generation(live.profile,original,sample,self.host)
                    focused_card = [f"current-desktop-window:{m['pid']}:{m['number']}" for m in sample["members"] if m["focused"]]
                    exact_focus = not action or focused_card == [action["identifier"]]
                    if generation and exact_focus and wal==raw_file(path,limit=2*1024*1024) and hardware()==hid:
                        (folder/"native-active-wal.json").write_bytes(wal)
                        write(folder/"native-selection-hid.json",dict(before=initial_hid,after=hid,source="controlledAXPress" if card_driver else "physicalLeftButton"))
                        self.selected = name
                        break
                time.sleep(.15)
            else:
                raise ValueError("actual original sidebar selection and worker ownership were not observed")
            returned()
            proof = completed_profile(config,self.scope,self.host)
            require(len(proof["workers"])==1 and proof["matchingHostWorkers"]==proof["workers"] and
                    confirm_home_and_workers(controller,readback_configuration(engine,{},self.host,"home"),proof,folder,"native-opening",env),
                    "worker terminal or independent original home return missing")
            self.worker, = proof["workers"]
            require(Path(self.worker["path"]).name == f"spaces-lifecycle-{generation}.json", "selected worker generation changed")
            self.points = {}
            mode_hardware = {}
            panel = None
            for stage,mode in (("off",False),("on",True),("offAgain",False)):
                if stage == "on":
                    toggle_requested = True
                    print(("Codex：以系统辅助功能操作打开台前调度，收起控制中心并露出原夹具的系统缩略图。" if card_driver else
                           "请用系统控件打开台前调度，收起系统控件，露出原夹具中的一个系统缩略图。"),flush=True)
                elif stage == "offAgain":
                    print(("Codex：以原系统控件关闭台前调度并验证回到原桌面。" if card_driver else "请用系统控件关闭台前调度，回到原桌面。"),flush=True)
                deadline = time.monotonic()+(15 if stage=="off" else 90)
                last = "no sample"
                while time.monotonic()<deadline:
                    count += 1
                    name = f"native-{stage}-{count}.json"
                    if card_driver:
                        require(hardware()==initial_hid,"hardware takeover during controlled system mode observation")
                    row = self.read("sidebar-native",name)
                    try:
                        bound_sample(row,self.scope,self.session)
                        require(row["home"] == self.home, "left original desktop")
                        panel = native_state(row,mode,self.windows,panel)
                    except (KeyError,TypeError,ValueError) as e:
                        last = str(e)
                        time.sleep(.3)
                    else:
                        if card_driver:
                            closing_hid = hardware()
                            require(closing_hid==initial_hid,"hardware takeover during controlled mode transition")
                            mode_hardware[stage] = {"sample":name,"hid":closing_hid,"uptime":time.monotonic()}
                        self.points[stage] = name
                        break
                else:
                    raise ValueError(f"unconfirmed {stage} presentation: {last}")
            if card_driver:
                write(folder/"native-mode-hid.json",mode_hardware)
            self.controlled_card = bool(card_driver)
            toggle_requested = False
        finally:
            if toggle_requested and not self.await_original_mode(observer,plan,controlled=bool(card_driver)):
                print("原系统开关或桌面未确认归还；保留原始观察。",flush=True)
            if self.child.poll() is None:
                try:
                    returned()
                finally:
                    if self.child.poll() is None:
                        live.signal("stop")

    @staticmethod
    def await_original_mode(observer, plan, *, controlled=False):
        limit = time.monotonic()+75
        print(("Codex：复核原桌面并使用原系统控件归还台前调度开关。" if controlled else
               "请确认系统台前调度已关闭，并返回本次验收原桌面。"),flush=True)
        while time.monotonic()<limit:
            try:
                state = snapshot(observer)
                if state["stageManagerPreference"] == 0 and state["desktop"] == plan["opening"]:
                    return True
            except (OSError, ValueError, KeyError, subprocess.SubprocessError):
                pass
            time.sleep(.5)
        return False


def archive(session, folder, report, package, release, observer, product):
    from signed_selection import copy_original
    require(report["physicalReturn"] and len(report["returnedDesktops"]) == len(report["fixtureExit"]) == 2
            and all(f["exit"]==0 and f["command"]=="ownedWindowQuit" for f in report["fixtureExit"])
            and product["originalProfileReturn"]["workers"] == [observer.worker], "original worker, desktops or fixtures did not return")
    dest = session/"native-ownership-evidence"
    dest.mkdir(mode=0o700)
    files = {}
    def keep(path):
        name = str(path.relative_to(session))
        if name not in files:
            files[name] = copy_original(path,dest/name,session,release)
        return name
    write(folder/"native-custody-return.json",{key:report[key] for key in ("nonce","sourceRevision","hostCDHash","hostExit",
          "physicalReturn","fixtureExit","returnedDesktops","hidBefore","hidAfter")})
    keep(session/"operator-opening.json")
    keep(folder/"native-observer-identity.json")
    for name in phase_evidence_names(report["phases"]):
        keep(session/name)
    packet = dict(nonce=report["nonce"],worker=observer.worker)
    names = dict(config="config.json",ready="physical-gesture-session.json",released="physical-gesture-released.json",
                 product="product-result.json",selected=observer.selected,activeWAL="native-active-wal.json",selectionHID="native-selection-hid.json",
                 homeBefore="native-opening-0.json",homeAfter="gesture-home-and-worker-0.json",custody="native-custody-return.json",**observer.points)
    if observer.controlled_card:
        names.update(cardIntent="native-card-intent.json",cardAction="native-card-action.json",cardOpening="native-card-opening.json",modeHID="native-mode-hid.json")
    packet.update({key:keep(folder/value) for key,value in names.items()})
    for name in ("sidebar-observer-enrollment.json","native-original-controls.json","physical-gesture-release.json","physical-gesture-stop.json",
                 "native-opening-released-wal.json","gesture-home-and-worker-released-wal.json","before-delivery/engine-result.json"):
        keep(folder/name)
    for key in ("path","diagnostic"):
        keep(session/observer.worker[key])
    verify_native_ownership(packet,dest,set(files),package,release.verify_installed_worker)
    write(dest/"native-ownership.json",packet)
    files["native-ownership.json"] = release.sha(dest/"native-ownership.json")
    write(session/"native-ownership-index.json",dict(nativeMutualExclusion={"status":"PASS","raw":"native-ownership.json"},
          evidence=[dict(path=k,sha256=v) for k,v in sorted(files.items())]))
