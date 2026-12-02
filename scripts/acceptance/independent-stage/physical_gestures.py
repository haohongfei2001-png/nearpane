#!/usr/bin/env python3
"""Observe native trackpad gestures on the target Mac, with a human operating an existing isolated R4 session."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import selectors
import subprocess
import sys
import time
import uuid

from profile_return import digest, installed_worker_binding, worker_returns

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
ACTIONS = ("desktopSwitch", "missionControl", "appExpose")
DOMAINS = {"builtin": "com.apple.AppleMultitouchTrackpad", "bluetooth": "com.apple.driver.AppleBluetoothMultitouch.trackpad"}
NAMES = {"desktopSwitch": "切换到相邻普通桌面", "missionControl": "调度中心（桌面栏及所有应用）", "appExpose": "应用程序窗口（仅当前应用）"}


def preference(action, choice, values):
    """The operator reads System Settings on the actual pad. Missing defaults never mean disabled."""
    axis = "Horiz" if action == "desktopSwitch" else "Vert"
    three = values.get("TrackpadThreeFinger" + axis + "SwipeGesture")
    dock_key = {"missionControl": "showMissionControlGestureEnabled", "appExpose": "showAppExposeGestureEnabled"}.get(action)
    dock = values.get(dock_key)
    if choice == "unknown":
        return "UNVERIFIED"
    if choice == "off":
        horizontal_enabled = three not in (None, 0) or values.get("TrackpadFourFingerHorizSwipeGesture") not in (None, 0)
        return "CONFLICT" if (dock_key and dock == 1) or (not dock_key and horizontal_enabled) else "DISABLED_BY_OPERATOR"
    configured = three if choice == "three" else values.get("TrackpadFourFinger" + axis + "SwipeGesture")
    if choice not in ("three", "four") or configured == 0 or (dock_key and dock == 0):
        return "CONFLICT"
    return choice.upper()


def members(row):
    items = row.get("members")
    if (not isinstance(items, list) or len(items) != 3 or not all(isinstance(m, dict) and
            m.get("minimized") is False and m.get("frameMatches") is True for m in items)):
        return None
    return items


def home_released(row, home, onscreen):
    items = members(row)
    return items is not None and all(m.get("atHome") is True and m.get("space") == home and
                                      (onscreen is None or m.get("visible") is onscreen) for m in items)


def active(row, home):
    items = members(row)
    if not items or row.get("onlyEnrolledOrdinaryVisible") is not True or row.get("focusStable") is not True or not row.get("desktop") or row["desktop"]["current"] != home:
        return None
    state = row.get("metrics") or {}
    if state.get("eligible") is not True or state.get("overview") != 0 or state.get("stageManager") is not False:
        return None
    if any(m.get("atHome") != m.get("visible") or m.get("atHome") != (m.get("space") == home) for m in items):
        return None
    held = sorted(m["number"] for m in items if not m["atHome"])
    focused = [m["number"] for m in items if m.get("focused") is True and m["atHome"]]
    return (held, focused[0]) if 0 < len(held) < 3 and len(focused) == 1 else None


def same_inventory(row, initial):
    observed = row.get("desktop")
    return bool(observed and observed["display"] == initial["display"] and observed["ordinary"] == initial["ordinary"])


def yielded(row, before, action, cutoff):
    home = before["current"]
    if not same_inventory(row, before) or not row.get("metrics") or row.get("walReturned") is not True:
        return False
    state, current = row["metrics"], row["desktop"]["current"]
    if state["start"] < cutoff or state["stageManager"] is not False:
        return False
    if action == "desktopSwitch":
        ids = [d["id"] for d in before["ordinary"]]
        return current in ids and abs(ids.index(current) - ids.index(home)) == 1 and home_released(row, home, False)
    return current == home and state["overview"] == 1 and state["eligible"] is False and home_released(row, home, True if action == "missionControl" else None)


def wal_returned(profile):
    try:
        if next(profile.rglob("spaces-owner-visibility-*.jsonl"), None) is not None:
            return False
        records = list(profile.rglob("stage-visibility-v1.json"))
        if len(records) != 1 or records[0].is_symlink():
            return None
        wal = json.loads(records[0].read_bytes())
        if wal.get("version") != 1 or not isinstance(wal.get("owned"), list):
            return None
        return not wal["owned"] and wal.get("pending") is None and not wal.get("releases")
    except (OSError, ValueError):
        return None


def authority_root(profile):
    # Normal active generations point directly at Nearpane. Engineering fixtures
    # can enroll the parent, which is also the layout used by the product runner.
    return profile / "Nearpane" if profile.name == "profile" else profile


def quiet_authority(profile):
    """Persistent pre-worker state; past generations are allowed only with their exact terminal."""
    root = authority_root(profile)
    try:
        if root.is_symlink() or root.resolve(strict=True) != root:
            return None
        files, lifecycles, diagnostics = {}, [], set()
        for path in root.iterdir():
            name = path.name
            if name.startswith((".spaces-lifecycle-", "spaces-owner-visibility-", ".corner-guardians")):
                if name == ".corner-guardians" and not path.is_symlink() and path.is_dir() and not list(path.iterdir()):
                    continue
                return None
            if not (name.startswith(("spaces-lifecycle-", "spaces-worker-")) or name == "stage-visibility-v1.json"):
                continue
            entry = path.lstat()
            if not stat.S_ISREG(entry.st_mode) or entry.st_uid != os.getuid() or entry.st_nlink != 1:
                return None
            if name == "stage-visibility-v1.json":
                wal = json.loads(path.read_bytes())
                if (type(wal.get("version")) is not int or wal["version"] != 1 or wal.get("owned") != [] or
                        any(wal.get(k) is not None for k in ("owner", "pending")) or
                        any(wal.get(k) not in (None, []) for k in ("activeScopes", "releases"))):
                    return None
            elif name.startswith("spaces-lifecycle-"):
                lifecycles.append(path)
            else:
                diagnostics.add(name)
            files[name] = {"sha256": digest(path), "inode": entry.st_ino, "modifiedNS": entry.st_mtime_ns}
        errors, receipts = worker_returns(root, lifecycles, required=False)
        if errors or diagnostics != {w["diagnostic"] for w in receipts}:
            return None
        return {"files": files, "wal": "released" if "stage-visibility-v1.json" in files else "absent",
                "terminalWorkers": len(receipts)}
    except (OSError, ValueError, TypeError, KeyError):
        return None


def worker_children(pid):
    # Query the enrolled Host's children only; preserve no other process paths.
    query = subprocess.run(["/usr/bin/pgrep", "-P", str(pid)], text=True, capture_output=True)
    if query.returncode == 1 and not query.stderr:
        return []
    if query.returncode or query.stderr:
        return None
    children = []
    for line in query.stdout.splitlines():
        child = int(line)
        proc = subprocess.run(["/bin/ps", "-ww", "-p", str(child), "-o", "ppid=,comm="], text=True, capture_output=True)
        fields = proc.stdout.strip().split(maxsplit=1)
        if proc.returncode or len(fields) != 2 or int(fields[0]) != pid:
            return None
        if Path(fields[1]).name in ("NearpaneSpacesEngine", "NearpaneCornerGuardian"):
            children.append(child)
    return children


def never_started(before, after, witnessed, initial, row):
    if (before is None or after != before or witnessed or before.get("liveWorkerOrGuardian") != [] or
            not isinstance(initial.get("additionalOrdinarySurfaces"), list) or
            row.get("additionalOrdinarySurfaces") != initial["additionalOrdinarySurfaces"]):
        return None
    return {"mode": "noWorkerStartedDuringEnrollment", "unchangedAuthority": after}


def fixture_group_controls(profile, initial):
    desk = initial["desktop"]
    current, = [r["uuid"] for r in desk["ordinary"] if r["id"] == desk["current"]]
    original = {(m["pid"], m["birth"], m["number"]) for m in initial["members"]}
    path = authority_root(profile) / "stage-groups-v2.json"
    if path.is_symlink():
        raise ValueError("unreadableOriginalGroupDirectory")
    if not path.exists():
        return {}
    data = json.loads(path.read_bytes())
    if data.get("version") != 2:
        raise ValueError("unreadableOriginalGroupDirectory")
    result = {}
    for display in data["displays"]:
        if uuid.UUID(display["id"]) != uuid.UUID(desk["display"]):
            continue
        for group in display["groups"]:
            if not group.get("nativeSpace") or uuid.UUID(group["nativeSpace"]) != uuid.UUID(current):
                continue
            hints = [m["windowHint"] for m in group["members"]]
            keys = {(h["pid"], h["birth"], h["number"]) for h in hints}
            if keys and len(keys) == len(hints) and keys <= original and not group.get("needsReorganization"):
                result[str(uuid.UUID(group["id"])).upper()] = sorted(k[2] for k in keys)
    return result


def opening_choice(cards, groups, initial):
    # A selected target must have an enrolled counterpart left to hide, with
    # sufficient native controls to choose between real groups in this scope.
    permitted = {}
    for group, nums in groups.items():
        if len(nums) == len(initial["members"]):
            continue
        for prefix in ("stage-group-select:", "native-held-group:"):
            permitted[prefix + group] = (group, nums)
        for member in initial["members"]:
            if member["number"] in nums:
                permitted[f"current-desktop-window:{member['pid']}:{member['number']}"] = (group, nums)
    observed = {c: permitted[c] for c in cards if c in permitted and cards.count(c) == 1}
    if len({v[0] for v in observed.values()}) < 2:
        return None
    return observed


def current_permissions(pid, nonce):
    nonce = str(uuid.UUID(nonce)).upper()
    prefix = f"Permission check {nonce} "
    predicate = (f'processID == {pid} AND subsystem == "com.holdsnow.nearpane.alpha" AND '
                 f'category == "PermissionCheck" AND eventMessage BEGINSWITH "{prefix}"')
    end = time.monotonic() + 4
    while True:
        entries = json.loads(shell("/usr/bin/log", "show", "--last", "1m", "--style", "json", "--predicate", predicate))
        lines = [e.get("eventMessage", "") for e in entries if e.get("processID") == pid]
        if lines or time.monotonic() >= end:
            break
        time.sleep(.25)
    match = re.fullmatch(re.escape(prefix) + r"screen=(true|false) accessibility=(true|false) postEvent=(true|false)(?: listenEvent=(true|false))?", lines[0]) if len(lines) == 1 else None
    if not match:
        return None
    return {"request": nonce, "screenCapture": match[1] == "true", "accessibility": match[2] == "true"}


def active_generation(profile, ready, row, executable):
    """Bind visible/held witnesses to the same running Host, live worker and persisted WAL."""
    try:
        ledgers = list(profile.rglob("stage-visibility-v1.json"))
        if len(ledgers) != 1 or ledgers[0].is_symlink():
            return None
        ledger = json.loads(ledgers[0].read_bytes())
        owner = ledger["owner"]
        generation = str(uuid.UUID(owner["generation"]))
        if (owner["backend"] != "spaces" or ledger.get("version") != 1 or ledger.get("pending") or ledger.get("releases")):
            return None
        held = {(m["pid"], m["birth"], m["number"]) for m in row["members"] if not m["atHome"]}
        owned = {(w["hidden"]["window"]["pid"], w["hidden"]["window"]["birth"], w["hidden"]["window"]["number"])
                 for w in ledger["owned"] if w["owner"] == owner}
        paths = list(profile.rglob("spaces-lifecycle-" + generation + ".json"))
        if not held or held != owned or len(ledger["owned"]) != len(owned) or len(paths) != 1 or paths[0].is_symlink():
            return None
        record = json.loads(paths[0].read_bytes())
        host = record["host"]
        if (record["owner"] != owner or host["pid"] != ready["pid"] or host["birth"] != ready["birth"]
                or Path(host["executable"]).resolve() != executable):
            return None
        if record.get("schema") == 2:
            binding = installed_worker_binding(record, paths[0].parent)
            if binding["measuredWorkerSHA256"] != binding["installedWorkerSHA256"]:
                return None
        return generation
    except (KeyError, OSError, ValueError, TypeError):
        return None


def returned_session(profile, initial_lifecycles, witnessed, ready, executable):
    # A reused generation may also contain terminal records from unrelated old runs.
    # Verify the workers seen owning these windows and all new lifecycle files.
    files = set(profile.rglob("spaces-lifecycle-*.json"))
    current = sorted(path for path in files if path not in initial_lifecycles or
                     path.stem.removeprefix("spaces-lifecycle-") in witnessed)
    recorded = {path.stem.removeprefix("spaces-lifecycle-") for path in current}
    if not witnessed or not witnessed.issubset(recorded) or wal_returned(profile) is not True:
        return None
    ledger_path, = profile.rglob("stage-visibility-v1.json")
    wal = json.loads(ledger_path.read_bytes())
    if wal.get("owner") is not None or wal.get("activeScopes"):
        return None
    failures, workers = worker_returns(profile, current)
    if failures or not all(w["hostPID"] == ready["pid"] and w["hostBirth"] == ready["birth"]
                           and w["hostExecutable"] and Path(w["hostExecutable"]).resolve() == executable for w in workers):
        return None
    return {"workers": workers, "ledger": str(ledger_path.relative_to(profile)), "ledgerSHA256": digest(ledger_path)}


class Cycle:
    def __init__(self, action, origin, initial, neighbor=None):
        self.neighbor = neighbor
        self.action, self.origin, self.initial = action, origin, initial
        self.state, self.anchor, self.selection = "initial", None, None
        self.last_end, self.count = None, 0
        self.witness = {}
        self.destination = None

    def consecutive(self, valid, row):
        end = (row.get("metrics") or {}).get("end")
        if not valid or end is None:
            self.count, self.last_end = 0, None
        elif self.last_end is None or end > self.last_end:
            self.count += 1
            self.last_end = end
        return self.count >= 2

    def update(self, row):
        if self.state == "done":
            return
        home = self.initial["current"]
        original = same_inventory(row, self.initial)
        selected = active(row, home) if original else None
        if self.state == "initial":
            good = selected and row.get("origin") == self.origin
            if selected != self.selection:
                self.count = 0
            if self.consecutive(good, row):
                self.anchor = row["end"]
                self.witness["origin"] = self.anchor
                self.state, self.count, self.last_end = "outbound", 0, None
            self.selection = selected
        elif self.state == "outbound":
            if selected and row.get("origin") == self.origin and selected == self.selection:
                self.anchor = row["end"]
                self.witness["origin"] = self.anchor
            elif selected and row.get("origin") in ("sidebar", "desktop") and row["origin"] != self.origin:
                self.state, self.count, self.last_end = "initial", 0, None
                return
            # Capture the actual desktop/overview edge close to the last proven origin;
            # a later window return can settle after this transition.
            desktop, state = row.get("desktop"), row.get("metrics") or {}
            if self.action == "desktopSwitch" and self.neighbor is not None and desktop and desktop["current"] not in (home, self.neighbor):
                raise ValueError("desktopSwitchLeftTheOperatorPair")
            if original and row["end"] - self.anchor <= 2 and (
                (self.action == "desktopSwitch" and desktop["current"] != home) or
                (self.action != "desktopSwitch" and state.get("overview") == 1 and state["start"] >= self.anchor)):
                self.state, self.count, self.last_end = "yield", 0, None
                self.destination = desktop["current"]
                self.witness["systemTransition"] = row["end"]
        if self.state == "yield":
            distinct = original and row["desktop"]["current"] == self.destination
            if self.consecutive(distinct and yielded(row, self.initial, self.action, self.anchor), row):
                self.witness["windowsReturned"] = row["end"]
                self.state, self.count, self.last_end = "resume", 0, None
        elif self.state == "resume":
            if self.consecutive(selected == self.selection and selected is not None and
                                row["metrics"]["start"] >= self.witness["windowsReturned"], row):
                self.witness["selectionAndFocusRestored"] = row["end"]
                self.state = "done"


def ask(prompt, choices):
    while True:
        answer = input(prompt + " [" + "/".join(choices) + "] ").strip().lower()
        if answer in choices:
            return answer


def shell(*command):
    return subprocess.check_output(command, text=True, stderr=subprocess.STDOUT, timeout=90).strip()


def write(path, value):
    temporary = path.with_suffix(".next")
    temporary.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")
    temporary.replace(path)


def build_observer(target):
    target = target.resolve()
    if target.exists():
        raise ValueError("existingObserverPreserved")
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    reader = ROOT / "Sources/CReadOnlySpaces"
    import tempfile
    with tempfile.TemporaryDirectory(dir=target.parent) as directory:
        obj = Path(directory) / "reader.o"
        shell("xcrun", "clang", "-I", str(reader / "include"), "-c", str(reader / "ReadOnlySpaces.c"), "-o", str(obj))
        census = Path(directory) / "members.o"
        shell("xcrun", "clang", "-fobjc-arc", "-DNEARPANE_CONTRACT_MEMBERS", "-I", str(reader / "include"),
              "-c", str(ROOT / "scripts/acceptance/secondary-occupancy.m"), "-o", str(census))
        shell("xcrun", "swiftc", "-swift-version", "5", "-Xcc", "-I", "-Xcc", str(reader / "include"),
              "-import-objc-header", str(HERE.parent / "native-spaces/contract_members.h"),
              str(HERE / "physical-gesture.swift"), str(ROOT / "Sources/NearpaneUI/WallpaperRevealMonitor.swift"), str(obj), str(census), "-framework", "ColorSync", "-o", str(target))
    shell("codesign", "--force", "--sign", "-", "--timestamp=none", "--identifier", "com.holdsnow.nearpane.physical-gesture-observer", str(target))
    shell("codesign", "--verify", "--strict", str(target))
    return target


def run(args, signed_session=None):
    os.umask(0o077)
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    report = {"status": "INCOMPLETE", "physicalContactSource": "operatorAfterEachRoundTrip",
              "overviewSubtypeSource": "operatorVisualConfirmationWithHostSignedDockOverviewWitness",
              "syntheticInputs": 0, "systemPreferenceWrites": 0, "qualificationGranted": False, "cases": {}}
    actions = ("desktopSwitch", "missionControl") if signed_session else ACTIONS
    origins = ("sidebar",) if signed_session else ("desktop", "sidebar")
    if signed_session:
        report["physicalContactSource"] = "operatorAfterBothNativeRoundTrips"
    observer = None
    raw = None
    witnessed_generations = set()
    children = []
    nonce = str(uuid.uuid4())
    try:
        platform = {"model": shell("sysctl", "-n", "hw.model"), "os": shell("sw_vers", "-productVersion"),
                    "build": shell("sw_vers", "-buildVersion"), "SIP": shell("/usr/bin/csrutil", "status")}
        report["platform"] = platform
        if (platform != {"model": "Mac17,3", "os": "27.0", "build": "26A428", "SIP": "System Integrity Protection status: enabled."}
                or os.getenv("GITHUB_ACTIONS") == "true" or not sys.stdin.isatty()):
            raise ValueError("targetHardwareAndOperatorTerminalRequired")
        app = args.bundle.resolve(strict=True)
        executable = app / "Contents/MacOS/NearpaneHost"
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        workspace = (info.get("CFBundleIdentifier") == "com.holdsnow.nearpane.independent-stage-candidate" and
                     info.get("NearpaneIndependentStageWorkspace") == 1 and not info.get("NearpaneIndependentStageAcceptance"))
        if not workspace and info.get("CFBundleIdentifier") not in ("com.holdsnow.nearpane.alpha", "com.holdsnow.nearpane.host"):
            raise ValueError("hostBundleIdentity")
        with executable.open("rb") as source:
            sha = hashlib.sha256(source.read()).hexdigest()
        if sha != args.expected_host_sha256:
            raise ValueError("candidateDigestMismatch")
        shell("/usr/bin/codesign", "--verify", "--strict", "--deep", str(app))
        signature = dict(line.split("=", 1) for line in shell("/usr/bin/codesign", "-dv", "--verbose=4", str(app)).splitlines() if "=" in line)
        report["host"] = {"bundle": info["CFBundleIdentifier"], "version": info.get("CFBundleShortVersionString"),
                          "build": info.get("CFBundleVersion"), "sha256": sha, "cdhash": signature["CDHash"],
                          "team": signature.get("TeamIdentifier"), "source": info.get("NearpaneStageEngineSourceRevision")}
        if signature.get("TeamIdentifier") != "ZB9D4T66QB" and not (args.acceptance_identity and signature.get("Signature") == "adhoc"):
            raise ValueError("candidateSigningIdentityUnconfirmed")
        config_file = args.fixture_config.resolve(strict=True) if args.fixture_config else args.output.resolve() / "fixture-config.json"
        if signed_session:
            profile = signed_session.profile
        elif args.generation:
            generation = args.generation.resolve(strict=True)
            support = Path.home() / "Library/Application Support"
            container = (support / "Nearpane Independent Stage/Nearpane Independent Stage Profiles" if workspace
                         else support / "Nearpane Alpha Profiles")
            if generation.parent != container / "generations" or (container / "transaction.json").exists():
                raise ValueError("expectedOriginalActiveHostProfileGeneration")
            uuid.UUID(generation.name)
            pointer = json.loads((container / "profile-index.json").read_bytes())
            if pointer.get("format") != 1 or pointer.get("active") != generation.name:
                raise ValueError("activeProfilePointerMismatch")
            profile = (generation / "Nearpane").resolve(strict=True)
        elif args.fixture_config:
            profile = Path(json.loads(config_file.read_bytes())["profile"]).resolve(strict=True)
            if not profile.is_relative_to(config_file.parent) or profile.name != "profile":
                raise ValueError("expectedOriginalIsolatedProfile")
        elif args.test_profile:
            profile = args.test_profile.resolve(strict=True)
            if profile.name != "Nearpane" or profile.parent != Path.home() / "Library/Application Support" or workspace:
                raise ValueError("expectedSignedHostOfDedicatedTestAccount")
        else:
            raise ValueError("isolatedWorkspaceGenerationOrDedicatedTestAccountRequired")
        def idle_authority():
            authority = quiet_authority(profile)
            if authority is not None:
                authority["liveWorkerOrGuardian"] = worker_children(args.pid)
                if authority["liveWorkerOrGuardian"] != []:
                    return None
            return authority

        initial_authority = idle_authority()
        if initial_authority is None:
            raise ValueError("originalIdleAuthorityUnconfirmed")
        report["openingAuthority"] = initial_authority
        initial_lifecycles = set(profile.rglob("spaces-lifecycle-*.json"))
        tool = args.observer.resolve(strict=True) if args.observer else build_observer(args.output / "observer")
        shell("codesign", "--verify", "--strict", "-R", '=identifier "com.holdsnow.nearpane.physical-gesture-observer"', str(tool))
        operator_plan = None
        if signed_session:
            operator_plan = signed_session.plan
            report["operatorWorkspace"] = operator_plan
            report["signedCohort"] = signed_session.binding
        elif args.operator_desktops:
            if not (workspace and args.generation and args.fixture_kit and args.observer):
                raise ValueError("operatorDesktopsNeedPinnedWorkspaceOriginalGenerationAndOwnedFixtureKit")
            from operator_desktops import enroll, receipt
            from operator_mixed import prior_mixed_returns
            report["priorMixedReturns"] = prior_mixed_returns(args.operator_desktops, require_quiet=True)
            operator_plan = enroll(args.operator_desktops, tool)
            report["operatorWorkspace"] = operator_plan
        report["observerSHA256"] = hashlib.sha256(tool.read_bytes()).hexdigest()
        if args.fixture_kit:
            from run import wait_fixture
            kit = args.fixture_kit.resolve(strict=True)
            manifest = json.loads((kit / "build.json").read_bytes())["apps"]
            fixtures = []
            for name, count, offset in (("FixtureA", 2, 0), ("FixtureB", 1, 560)):
                child_app = kit / (name + ".app")
                binary = child_app / "Contents/MacOS" / name
                if hashlib.sha256(binary.read_bytes()).hexdigest() != manifest[name]["sha256"]:
                    raise ValueError("fixtureKitDigestMismatch")
                shell("codesign", "--verify", "--strict", "--deep", str(child_app))
                rendezvous = args.output.resolve() / name
                rendezvous.mkdir(mode=0o700)
                if operator_plan and not children:
                    receipt(args.operator_desktops, "measurement-" + nonce, {
                        "subject": operator_plan["subject"], "fixtureNonce": nonce, "hostPID": args.pid,
                        "generation": generation.name, "hostSHA256": sha, "result": str(args.output.resolve() / "result.json")})
                child = subprocess.Popen([binary, rendezvous, nonce, str(count), str(offset), "physical-gesture"],
                                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                         start_new_session=True)
                children.append((rendezvous, child))
                state = wait_fixture(rendezvous, child, nonce, count)
                if any(set(w) != {"number", "index"} for w in state["windows"]):
                    raise ValueError("expectedGestureOnlyFixtureReceipts")
                fixtures.append({"pid": child.pid, "birth": state["birth"], "executable": str(binary),
                                 "windows": state["windows"]})
            write(config_file, {"schema": 1, "nonce": nonce, "fixtures": fixtures, "profile": str(profile)})
        observer = subprocess.Popen([tool, str(args.pid), executable, signature["CDHash"], config_file, DOMAINS[args.trackpad]],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        raw = (args.output / "samples.jsonl").open("x")

        def sample(command):
            if command:
                observer.stdin.write(command + "\n")
                observer.stdin.flush()
            with selectors.DefaultSelector() as events:
                events.register(observer.stdout, selectors.EVENT_READ)
                if not events.select(timeout=6):
                    raise ValueError("observerReplyTimedOut")
                line = observer.stdout.readline()
            if not line:
                raise ValueError("observerEnded")
            row = json.loads(line)
            if row.get("status") == "SAMPLE":
                row["walReturned"] = wal_returned(profile)
            raw.write(json.dumps(row, separators=(",", ":")) + "\n")
            raw.flush()
            if row.get("status") == "BLOCKED":
                raise ValueError(row.get("reason", "observerBlocked"))
            return row

        ready = sample(None)
        if ready.get("status") != "ENROLLED":
            raise ValueError("observerEnrollmentMissing")
        if signed_session:
            signed_session.confirm_enrolled(ready)
        original, home = ready["initial"]["desktop"], ready["home"]
        report.update(hostPID=args.pid, hostBirth=ready["birth"], fixtureNonce=ready["nonce"],
                      trackpad=args.trackpad, initial=original, preferences=ready["preferences"])
        report["cases"] = {o + "/" + a: {"status": "NOT_RUN"} for o in origins for a in actions}
        write(args.output / "result.json", report)
        opening = ready["initial"]
        if operator_plan:
            expected = operator_plan["cohort"]
            if original != operator_plan["opening"] or home != expected["home"]:
                raise ValueError("operatorOpeningChangedAfterFixtureStart")
            binding = sample("bind-neighbor " + str(expected["neighbor"]))
            if binding.get("bound") != expected["neighbor"]:
                raise ValueError("operatorNeighborBindingRefused")
        if not home_released(opening, home, True):
            raise ValueError("originalWindowsNotAllAtHome")
        permissions = current_permissions(args.pid, sample("permissions")["request"])
        report["hostCurrentPermissions"] = permissions
        if not permissions or not permissions["accessibility"] or not permissions["screenCapture"]:
            raise ValueError("originalHostAccessibilityAndRecordingUnconfirmed")
        config_path = authority_root(profile) / "host-configuration.json"
        if config_path.is_symlink():
            raise ValueError("profileConfigurationUnavailable")
        config = json.loads(config_path.read_bytes())
        saved = [m["enabled"] for m in config["modules"] if m["id"] == "com.holdsnow.nearpane.desktop"]
        report["profileSidebar"] = {"savedSpacesEnabled": saved, "workspaceCoreDefault": workspace and not saved,
                                    "surfaceHidden": config.get("surfaceHidden"), "edge": config.get("edge"),
                                    "thumbnails": config.get("showsWindowThumbnails")}
        if (len(saved) > 1 or any(type(value) is not bool for value in saved)):
            raise ValueError("ambiguousSavedSpacesModule")
        if saved == [False] or config.get("surfaceHidden") is True or config.get("showsWindowThumbnails") is False:
            raise ValueError("normalProfileSpacesSidebarDisabledHiddenOrThumbnailsOff")
        deadline = time.monotonic() + 12
        controls = None
        while True:
            groups = fixture_group_controls(profile, opening)
            observed = sample("opening " + ",".join(groups))
            controls = opening_choice(observed.get("fixtureCards", []), groups, opening)
            report["opening"] = {"groups": groups, "availableCards": observed.get("fixtureCards"),
                                 "ordinaryManagement": observed.get("ordinaryManagement"),
                                 "blankDesktopRegion": observed.get("blankDesktopRegion")}
            if opening["onlyEnrolledOrdinaryVisible"] is not True:
                extras = opening.get("additionalOrdinarySurfaces")
                management = observed.get("ordinaryManagement")
                if isinstance(extras, list) and len(extras) == 1 and extras[0].get("owner") == "originalHost" and management == [extras[0].get("window")]:
                    raise ValueError("originalCandidateManagementWindowMustBeClosedBeforeEnrollment")
                raise ValueError("additionalOrdinarySurfaceBeforeEnrollment")
            if controls and observed.get("blankDesktopRegion"):
                break
            if time.monotonic() >= deadline:
                raise ValueError("visibleFixtureGroupButtonsMissing" if not controls else "verifiedBlankDesktopRegionMissing")
            time.sleep(.25)
        final_opening = sample("observe")
        if (not same_inventory(final_opening, original) or final_opening["desktop"]["current"] != home or
                not home_released(final_opening, home, True) or final_opening.get("onlyEnrolledOrdinaryVisible") is not True or
                idle_authority() != initial_authority):
            raise ValueError("normalOpeningChangedBeforeSelection")
        if operator_plan:
            mode = final_opening.get("metrics") or {}
            if mode.get("stageManager") is not False or mode.get("eligible") is not True or mode.get("overview") != 0:
                raise ValueError("operatorWorkspaceNotInOrdinaryNearpaneDispatch")
        report["opening"]["selectableFixtureGroups"] = controls
        report["operatorPhase"] = "normalOpeningReady"
        write(args.output / "result.json", report)
        prefs = {a: ask("从该触控板的系统设置读取「" + NAMES[a] + "」的现行设置", ("off", "three", "four", "unknown")) for a in actions}
        report["operatorSettings"] = prefs
        if not any(c in ("three", "four") for c in prefs.values()):
            raise ValueError("operatorReportedNoEnabledGestureForMeasurement")
        plan = {a: preference(a, value, ready["preferences"]) for a, value in prefs.items()}
        report["plan"] = plan
        report["operatorPhase"] = "awaitingFixtureSelection"
        write(args.output / "result.json", report)
        current = sample("observe")
        current_groups = fixture_group_controls(profile, opening)
        fresh = sample("opening " + ",".join(current_groups))
        if (current.get("desktop") != original or not home_released(current, home, True) or
                current.get("onlyEnrolledOrdinaryVisible") is not True or idle_authority() != initial_authority or
                opening_choice(fresh.get("fixtureCards", []), current_groups, opening) != controls or
                not fresh.get("blankDesktopRegion") or sample("preferences") != ready["preferences"]):
            raise ValueError("normalOpeningChangedWhileConfirmingSettings")
        labels = {"upper-left": "左上", "upper-right": "右上", "lower-left": "左下", "lower-right": "右下",
                  "upper-center": "上方中部", "lower-center": "下方中部"}
        if signed_session:
            print("请选择一张夹具卡，把指针留在侧栏。依次完成原生桌面切换和调度中心两次往返。", flush=True)
        else:
            print("真实侧栏中的夹具卡已确认。请手动选择其中一张。普通桌面的可用起点在" +
                  labels[fresh["blankDesktopRegion"]] + "空白处。等程序确认起点后再使用触控板。", flush=True)
        for origin in origins:
            for action in actions:
                record = report["cases"][origin + "/" + action] = {"status": plan[action]}
                if plan[action] not in ("THREE", "FOUR"):
                    continue
                if action == "desktopSwitch" and len(original["ordinary"]) < 2:
                    record.update(status="NOT_RUN", reason="twoOriginalOrdinaryDesktopsRequired")
                    continue
                if sample("preferences") != ready["preferences"]:
                    raise ValueError("gesturePreferencesChanged")
                neighbor = operator_plan["cohort"]["neighbor"] if operator_plan else None
                if action == "desktopSwitch" and neighbor is not None:
                    from operator_desktops import empty_pair, twice
                    record["neighborEmptyReads"] = twice(lambda: sample("neighbor " + str(neighbor)),
                        lambda row: empty_pair(row, original, [neighbor]))
                    direction = "右侧" if operator_plan["cohort"]["direction"] == "right" else "左侧"
                    print("本次只切换至" + direction + "相邻的操作者空桌面，然后回到当前夹具桌面。", flush=True)
                cycle = Cycle(action, origin, original, neighbor=neighbor)
                record["status"] = "NOT_RUN"
                print("\n" + origin + " / " + NAMES[action] + "：请先移动指针并等待起点确认。", flush=True)
                limit = time.monotonic() + 70
                while cycle.state != "done" and time.monotonic() < limit:
                    prior = cycle.state
                    row = sample("observe")
                    if row.get("status") == "OUTSIDE_OPERATOR_PAIR":
                        raise ValueError("returnManuallyToOriginalControlledDesktop")
                    # Ownership can start before the pointer reaches its requested origin.
                    # Retain it for cleanup even if this physical case never starts.
                    if not witnessed_generations and active(row, home):
                        generation_seen = active_generation(profile, ready, row, executable)
                        if generation_seen:
                            witnessed_generations.add(generation_seen)
                    cycle.update(row)
                    if prior != "outbound" and cycle.state == "outbound":
                        worker_generation = active_generation(profile, ready, row, executable)
                        if not worker_generation:
                            raise ValueError("heldWindowsNotBoundToHostLedgerAndWorker")
                        witnessed_generations.add(worker_generation)
                        record["ownerGeneration"] = worker_generation
                        fingers = "三" if plan[action] == "THREE" else "四"
                        print("起点和原组已确认。现在用" + fingers + "指执行「" + NAMES[action] + "」，暂留在新界面。", flush=True)
                    if prior != "resume" and cycle.state == "resume":
                        print("已读回全部原窗归还。请用触控板回到原桌面或退出概览，勿再选择工作组。", flush=True)
                    time.sleep(0.12)
                record["witness"] = cycle.witness
                if cycle.state != "done":
                    record.update(status="UNCONFIRMED", lastStage=cycle.state)
                    raise ValueError("returnOrPhysicalObservationUnconfirmed")
                if signed_session:
                    record["status"] = "AWAITING_OPERATOR"
                    write(args.output / "result.json", report)
                    continue
                confirmed = ask("请确认刚才确由本人从指定起点用该触控板按上述手指数操作，看到上述指定系统界面后返回，全程没有按键、合成或其他切换", ("yes", "no"))
                record.update(operatorConfirmed=confirmed == "yes", status="PASS" if confirmed == "yes" else "UNCONFIRMED")
                write(args.output / "result.json", report)
                if confirmed != "yes":
                    raise ValueError("operatorDidNotConfirmPhysicalAction")
        if signed_session:
            observed_cases = [case for case in report["cases"].values() if case["status"] == "AWAITING_OPERATOR"]
            if len(observed_cases) != len(actions):
                raise ValueError("bothNativeGestureRoundTripsRequired")
            confirmed = ask("请确认本人用已登记触控板依次完成桌面切换和调度中心往返，看到相应系统界面，期间均由手势操作", ("yes", "no"))
            for case in observed_cases:
                case.update(operatorConfirmed=confirmed == "yes", status="PASS" if confirmed == "yes" else "UNCONFIRMED")
            if confirmed != "yes":
                raise ValueError("operatorDidNotConfirmPhysicalAction")
        if sample("preferences") != ready["preferences"]:
            raise ValueError("gesturePreferencesChanged")
        report["status"] = "OBSERVED"
    except (EOFError, KeyboardInterrupt, OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as exc:
        report["reason"] = str(exc) or type(exc).__name__
    finally:
        if observer and raw and "ready" in locals() and ready.get("status") == "ENROLLED":
            if signed_session:
                print("请保持或回到原夹具桌面，等待原 Host 归还三窗。", flush=True)
            else:
                print("请手动回到原桌面并使用原宿主的正常功能归还三个验收窗。观察结束前保持原 Host 和 fixtures 存活。", flush=True)
            limit = time.monotonic() + 75
            consecutive = 0
            previous_proof = None
            try:
                while time.monotonic() < limit:
                    row = sample("observe")
                    if signed_session and (row.get("desktop") or {}).get("current") == home:
                        signed_session.request_release()
                    valid = (same_inventory(row, original) and row["desktop"]["current"] == home and home_released(row, home, True))
                    proof = None
                    if valid:
                        proof = returned_session(profile, initial_lifecycles, witnessed_generations, ready, executable)
                        if proof is None:
                            proof = never_started(initial_authority, idle_authority(), witnessed_generations, ready["initial"], row)
                    consecutive = consecutive + 1 if proof and proof == previous_proof else 1 if proof else 0
                    previous_proof = proof
                    if consecutive >= 2:
                        report["return"] = {"physicalTwice": True, "ledgerAndWorkers": proof}
                        break
                    time.sleep(0.2)
                report["preferencesUnchanged"] = sample("preferences") == ready["preferences"]
                if signed_session:
                    report["profileIdentityUnchanged"] = signed_session.profile_matches()
                if args.generation:
                    report["generationUnchanged"] = (not (container / "transaction.json").exists() and
                        json.loads((container / "profile-index.json").read_bytes()).get("active") == generation.name)
            except (EOFError, KeyboardInterrupt, OSError, ValueError, KeyError, TypeError) as exc:
                report["returnError"] = str(exc) or type(exc).__name__
        if observer:
            observer.stdin.close()
            try:
                observer.wait(timeout=2)
            except subprocess.TimeoutExpired:
                observer.terminate()
                observer.wait()
        if raw:
            raw.close()
        if children:
            if report.get("return") and report.get("preferencesUnchanged") and (not args.generation or report.get("generationUnchanged")):
                from run import close_fixture
                report["fixtureExit"] = [close_fixture(folder, child, nonce) for folder, child in children]
            else:
                report["fixtureExit"] = [{"pid": child.pid, "exit": child.poll(), "directory": folder.name}
                                         for folder, child in children]
                print("原窗与原 worker 的归还证据不足；本次仍存活的验收窗已保留用于恢复。", flush=True)
        cases = list(report["cases"].values())
        if (report["status"] == "OBSERVED" and report.get("return") and report.get("preferencesUnchanged")
                and (not args.generation or report.get("generationUnchanged") is True)
                and (not signed_session or report.get("profileIdentityUnchanged") is True)
                and (not children or all(c.get("command") == "ownedWindowQuit" and c.get("exit") == 0 for c in report.get("fixtureExit", [])))
                and len(cases) == len(origins) * len(actions) and any(c["status"] == "PASS" for c in cases)
                and all(c["status"] in ("PASS", "DISABLED_BY_OPERATOR") for c in cases)):
            report["status"] = "GESTURES_OBSERVED" if signed_session else "PASS"
        else:
            report["status"] = "INCOMPLETE"
        write(args.output / "result.json", report)
    return 0 if report["status"] == "PASS" else 1


if __name__ == "__main__":
    if sys.argv[1:2] == ["build-observer"] and len(sys.argv) == 3:
        print(build_observer(Path(sys.argv[2])))
        sys.exit(0)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--expected-host-sha256", required=True)
    enrollment = parser.add_mutually_exclusive_group(required=True)
    enrollment.add_argument("--fixture-config", type=Path, help="Already live independent-stage fixture enrollment")
    enrollment.add_argument("--fixture-kit", type=Path, help="Signed independent-stage build kit supporting physical-gesture")
    parser.add_argument("--test-profile", type=Path, help="Actual Nearpane profile of the dedicated signed-release test account")
    parser.add_argument("--observer", type=Path, help="Previously built physical-gesture observer under its verified AX identity")
    parser.add_argument("--operator-desktops", type=Path, help="Verified private directory created by operator_desktops.py begin/pair")
    parser.add_argument("--generation", type=Path, help="Active generation of the independent workspace or signed Host on the dedicated test account")
    parser.add_argument("--trackpad", choices=DOMAINS, required=True)
    parser.add_argument("--acceptance-identity", action="store_true", help="Allow the explicitly pinned ad-hoc acceptance copy")
    arguments = parser.parse_args()
    if arguments.operator_desktops:
        from operator_desktops import exclusive_activity
        with exclusive_activity(arguments.operator_desktops):
            sys.exit(run(arguments))
    sys.exit(run(arguments))
