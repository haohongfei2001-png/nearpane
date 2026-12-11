"""Observe the existing public R4 Host during its second normal start on a disposable hosted Mac."""
import ctypes
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import sys
import time

import r4_install_upgrade as upgrade
from residence import Usage, seconds_per_tick
from session_evidence import process_path

HOST_EXE = upgrade.APP / "Contents/MacOS/NearpaneHost"
REPO = "haohongfei2001-png/nearpane"


def require_hosted():
    upgrade.require(sys.platform == "darwin" and platform.machine() == "arm64" and os.geteuid() > 0
                    and os.environ.get("GITHUB_ACTIONS") == "true"
                    and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
                    and os.environ.get("GITHUB_REPOSITORY") == REPO
                    and os.environ.get("NEARPANE_PUBLIC_PRESET") == "spaces-r4", "Requires the disposable public-upgrade job")


def related_processes(table, pid, profile, resolve=process_path):
    """Keep only Host descendants and executable paths in the two product installation roots."""
    parents, paths = {}, {}
    unidentified = 0
    for line in table.splitlines():
        fields = line.strip().split(None, 3)
        upgrade.require(len(fields) == 4 and all(i.isdigit() for i in fields[:3]), "Incomplete process table")
        child, parent, uid = map(int, fields[:3])
        upgrade.require(child not in parents, "Duplicate process identity")
        parents[child] = parent
        executable = Path(fields[3])
        if uid == os.getuid() and child > 0:
            try:
                executable = resolve(child)
            except ValueError:
                # The ps process itself may already have exited. A short name cannot establish a path.
                if not executable.is_absolute():
                    unidentified += 1
        paths[child] = executable
    upgrade.require(paths.get(pid) == HOST_EXE, "Original executable missing in process table")
    related = {pid}
    while True:
        new = {p for p, parent in parents.items() if parent in related} - related
        if not new:
            break
        related.update(new)
    records = []
    for child, exe in paths.items():
        for label, root in (("application", upgrade.APP), ("profile", profile)):
            if exe.is_relative_to(root):
                relative = str(exe.relative_to(root))
                break
        else:
            if child not in related:
                continue
            label, relative = "descendant", exe.name
        records.append({"pid":child, "parentPID":parents[child], "root":label, "executable":relative})
    return sorted(records,key=lambda row:row["pid"]), unidentified


def bounded_health(session, target, identity, folder):
    tick = seconds_per_tick()
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    samples = []
    with (folder/"resources.jsonl").open("x") as stream:
        for index in range(6):
            if index:
                time.sleep(2)
            upgrade.require(session.live(identity) == target, "Original profile writer changed")
            start = time.monotonic()
            table = upgrade.cmd("/bin/ps", "-Aww", "-o", "pid=,ppid=,uid=,comm=").decode()
            related, unidentified = related_processes(table, target["pid"], session.root)
            usage = Usage()
            upgrade.require(lib.proc_pid_rusage(target["pid"],0,ctypes.byref(usage)) == 0
                            and usage.resident > 0 and usage.footprint > 0 and usage.start > 0,
                            "Original Host resource counters unavailable")
            upgrade.require(session.live(identity) == target, "Original Host changed before closing resource sample")
            row = dict(start=start, end=time.monotonic(), pid=target["pid"], kernelStart=usage.start,
                       cpuUserTicks=usage.user, cpuSystemTicks=usage.system, secondsPerTick=tick,
                       residentBytes=usage.resident, footprintBytes=usage.footprint, related=related, unclassifiedSameUID=unidentified)
            stream.write(json.dumps(row,sort_keys=True)+"\n")
            stream.flush()
            samples.append(row)
    return review_resources(samples,target["pid"])


def review_resources(samples,pid):
    upgrade.require(len(samples)==6 and all(s["pid"]==pid and s["end"]>=s["start"] and s["residentBytes"]>0
                    and s["footprintBytes"]>0 and s["unclassifiedSameUID"]>=0 and
                    [r for r in s["related"] if r["pid"]==pid and r["root"]=="application"
                     and r["executable"]=="Contents/MacOS/NearpaneHost"] for s in samples),
                    "Six bounded readings of the original Host required")
    first,last = samples[0],samples[-1]
    elapsed = last["start"]-first["start"]
    upgrade.require(elapsed >= 10 and all(r["kernelStart"]==first["kernelStart"]>0 and r["secondsPerTick"]==first["secondsPerTick"]>0 for r in samples)
                    and all(a["end"] < b["start"] and a["cpuUserTicks"] <= b["cpuUserTicks"] and a["cpuSystemTicks"] <= b["cpuSystemTicks"]
                            for a,b in zip(samples,samples[1:])), "Resource counter generation or interval changed")
    return dict(samples=len(samples), elapsedSeconds=elapsed,
                cpuSeconds=(last["cpuUserTicks"]+last["cpuSystemTicks"]-first["cpuUserTicks"]-first["cpuSystemTicks"])*first["secondsPerTick"],
                residentRangeBytes=[min(r["residentBytes"] for r in samples), max(r["residentBytes"] for r in samples)],
                onlyOriginalHostObserved=all([i["pid"] for i in r["related"]]==[pid] for r in samples),
                unclassifiedSameUIDMax=max(r["unclassifiedSameUID"] for r in samples),
                scope="Snapshot of Host descendants and executables under canonical application/profile roots during this interval")


def management(session, target, identity, args, folder):
    from r4_public_upgrade_cloud import module_window
    check = lambda: upgrade.require(session.live(identity) == target, "Original signed profile writer changed")
    check()
    upgrade.cmd("/usr/bin/open", upgrade.APP)
    window, ids = upgrade.until(lambda: module_window(session, target), 25)
    check()
    nav = None
    if "module-management" not in ids:
        nav = session.ui(target,window,"press","main-nav-modules")
        upgrade.require(nav.get("issued") and nav["axError"] == 0, "Public manager did not accept the original navigation")
    check()
    upgrade.dump(folder/"navigation.json",dict(window=window,target=target,navigation=nav))
    raw = folder/"management"
    cmd = [sys.executable, "-B", upgrade.SCRIPTS/"r4_management_evidence.py", "--candidate",args.candidate,
           "--candidate-source",args.candidate_source,"--output",raw]
    with (folder/"management.stdout").open("xb") as out, (folder/"management.stderr").open("xb") as err:
        with subprocess.Popen(cmd,stdout=out,stderr=err,start_new_session=True) as reader:
            try:
                drive_viewport(reader,session,target,identity,window,raw,folder)
                upgrade.require(reader.wait(timeout=10) == 0, "Independent public management observer did not complete")
            finally:
                if reader.poll() is None:
                    os.killpg(reader.pid,signal.SIGTERM)
                    try:
                        reader.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(reader.pid,signal.SIGKILL)
    check()
    closing = upgrade.document(raw/"closing-seal.json")
    upgrade.require(closing["hostPID"] == target["pid"]
                    and closing["hostBirth"]==target["birthSeconds"]*1_000_000+target["birthMicros"]
                    and closing["hostCDHash"] == identity["cdhash"] and closing["window"]==window,
                    "Public manager observations came from different window/Host")
    return {"window":window,"index":"management/management-index.json"}


def drive_viewport(reader, session, target, identity, window, raw, folder):
    # The independent reader remains passive. Only the hosted navigator scrolls the enrolled page.
    deadline = time.monotonic()+145
    requested = set()
    previous = 0
    seen = set()
    latest = None
    while reader.poll() is None:
        upgrade.require(time.monotonic() < deadline, "Timed out waiting for public management observation")
        time.sleep(.25)
        stream = raw/"management-reads.jsonl"
        if not stream.exists():
            continue
        rows = stream.read_bytes().split(b"\n")[:-1]
        for line in rows[previous:]:
            row = json.loads(line)
            if row["event"] != "ordinaryManagementRead":
                continue
            upgrade.require(row["hostPID"]==target["pid"] and row["window"]==window
                            and row["hostBirth"]==target["birthSeconds"]*1_000_000+target["birthMicros"]
                            and row["hostCDHash"]==identity["cdhash"], "Navigator lost original management page")
            latest = row
            seen.update(c["module"] for c in row["controls"])
        previous = len(rows)
        if seen == {upgrade.MUSIC,upgrade.SPACES,upgrade.TRAY}:
            continue
        if latest:
            candidates = latest["visibleCandidates"]
            missing = {upgrade.MUSIC,upgrade.SPACES,upgrade.TRAY} - seen
            covered = {c["module"] for c in candidates if not c["originalTopWindow"]}
            if missing <= covered:
                # All missing controls are inside this exact window but covered by another surface.
                # Reopen only our own ordinary Host once if a different app has taken the foreground.
                if previous>=3 and latest["frontPID"] not in (0,target["pid"]) and "reopen" not in requested:
                    requested.add("reopen")
                    upgrade.require(session.live(identity) == target, "Host changed before reopening management")
                    upgrade.cmd("/usr/bin/open", upgrade.APP)
                    upgrade.dump(folder/"reopen.json",dict(window=window,target=target,priorFrontPID=latest["frontPID"]))
                continue
        position = next((value for n,value in ((3,"middle"),(10,"end")) if previous>=n and value not in requested),None)
        if position:
            requested.add(position)
            upgrade.require(session.live(identity) == target, "Host changed before navigation")
            action = session.ui(target,window,"management-scroll",position)
            upgrade.dump(folder/("scroll-"+position+".json"),action)
            upgrade.require(action.get("issued") is True and action["axError"]==0, "Original management scrollbar refused")


def observe(session, target, args, base, folder):
    require_hosted()
    upgrade.require(base["kind"]=="upgrade" and base["prior"]["build"]==105, "Requires original public 105 upgrade")
    identity = base["candidate"]["identity"]
    upgrade.require(session.live(identity) == target, "Original live target unavailable")
    folder.mkdir(mode=0o700)
    record=dict(run=base["run"],candidate=base["candidate"],target=target, measurements={})
    upgrade.dump(folder/"opening.json",record)
    # Preserve each independent result, including partial original samples, before normal exit.
    for name, read in (("resources",lambda: bounded_health(session,target,identity,folder)),
                       ("management",lambda: management(session,target,identity,args,folder))):
        try:
            record["measurements"][name] = {"observed":True,"facts":read()}
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as error:
            record["measurements"][name] = {"observed":False,"reason":str(error)}
    upgrade.dump(folder/"observations.json",record)
