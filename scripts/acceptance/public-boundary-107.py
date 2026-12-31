#!/usr/bin/env python3
"""Observe Stable ordinary avoidance on two owned standard windows.

The Host is never re-signed, injected, or launched with an acceptance argument.
Only a new CFFIXED_USER_HOME is supplied. The default uses Launch Services;
--engineering-candidate retains the original Host as a Python child, so the OS
can apply the cloud runner's existing authorization to that process chain.
This is not a Finder first-launch authorization qualification. Real Dock overviews,
AX/WindowServer geometry and a normal kernel exit are required. Builds through
140 must restore their journal. Starting at 141, quitting must leave windows alone. A fixture command never restores a window's geometry.

Default: refuse other visible ordinary windows. --temporarily-hide-other-apps
permits bounded hide/unhide of the exact application generations recorded here.
No user profile, journal, browser window, permission or public update feed is edited.
"""
import argparse
from contextlib import closing
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import select
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "scripts/acceptance"
HOST_ID = "com.holdsnow.nearpane.alpha"
TARGET_ID = "com.nearpane.acceptance.boundary107"
PROFILE = Path("Library/Application Support/Nearpane Alpha Profiles")


class Blocked(RuntimeError):
    pass


class ScopeChanged(Blocked):
    pass


def require(condition, message, exception=RuntimeError):
    if not condition:
        raise exception(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def same_file(first, second):
    try:
        first, second = Path(first), Path(second)
        return first.resolve(strict=True) == second.resolve(strict=True) and first.samefile(second)
    except (OSError, TypeError, ValueError):
        return False


def original_host_matches(identity, app, hashes):
    # Launch Services may report /tmp while Python resolves /private/tmp.
    # Admit the same physical bundle and executable, never another signed copy.
    try:
        binary = app / "Contents/MacOS/NearpaneHost"
        return (identity.get("bundleID") == HOST_ID and identity.get("liveSignatureValid") is True
                and same_file(identity.get("bundlePath"), app)
                and same_file(identity.get("executablePath"), binary)
                and digest(binary) == hashes["binary"]
                and digest(app / "Contents/Info.plist") == hashes["info"])
    except (OSError, KeyError, TypeError, ValueError):
        return False


def settings_navigation(nodes, page, ready_identifier):
    identifiers = [node.get("identifier") for node in nodes]
    if ready_identifier in identifiers:
        return None
    for identifier in ("settings-nav-" + page, "main-nav-settings"):
        if identifier in identifiers:
            require(identifiers.count(identifier) == 1, "Ambiguous settings navigation: " + identifier, Blocked)
            return identifier
    raise Blocked("Observed settings navigation unavailable")


def cleanup_navigation(nodes):
    return settings_navigation(nodes, "displays", "settings-public-boundary-enabled")


def permission_navigation(nodes):
    return settings_navigation(nodes, "permissions", "settings-permission-accessibility")


def host_permission_readback(nodes):
    statuses = [node.get("value") for node in nodes
                if node.get("identifier") == "settings-permission-accessibility"]
    state = "unknown"
    if len(statuses) == 1:
        if statuses[0] == "已授权":
            state = "granted"
        elif statuses[0] in ("尚未授权", "系统未允许"):
            state = "notGranted"
    return {"state": state, "visiblePermissionStatus": statuses}


def write_json(path, value):
    temporary = path.with_name(path.name + ".new")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    os.replace(temporary, path)


def rectangle(value):
    if isinstance(value, dict):
        value = [value.get(key) for key in ("x", "y", "width", "height")]
    require(isinstance(value, list) and len(value) == 4 and
            all(type(n) in (int, float) and math.isfinite(n) for n in value)
            and value[2] > 0 and value[3] > 0, "Invalid observed geometry")
    return value


def near(first, second, tolerance=1.01):
    return all(abs(a-b) <= tolerance for a, b in zip(rectangle(first), rectangle(second)))


def recovery_buttons_visible(nodes):
    for suffix in ("keep", "retry"):
        found = [node for node in nodes if node.get("identifier") == "np.quit.window-recovery." + suffix]
        if len(found) != 1:
            return False
        button = found[0]
        if (button.get("role") != "AXButton" or button.get("enabled") is not True
                or button.get("unobstructed") is not True or "AXPress" not in button.get("actions", [])):
            return False
    return True


def recovery_tree_diagnostic(panel, returncode, tree):
    """Preserve enough evidence to distinguish AX refusal from ownership or disabled controls.

    Only include explicit recovery identifiers and window geometry, never unrelated AX content.
    """
    probe = {"window": panel["number"], "bounds": panel.get("bounds"), "returncode": returncode}
    for key in ("ok", "reason", "truncated", "geometryWitness"):
        if key in tree:
            probe[key] = tree[key]
    fields = ("identifier", "role", "enabled", "bounds", "actions", "unobstructed", "visibilityWitness")
    nodes = tree.get("nodes", [])
    if isinstance(nodes, list):
        probe["recoveryNodes"] = [
            {key: node[key] for key in fields if key in node}
            for node in nodes if isinstance(node, dict) and (
                node.get("identifier") == "np.quit.window-recovery" or
                str(node.get("identifier", "")).startswith("np.quit.window-recovery."))
        ]
    return probe


def journal_records(value, identity, window_ids):
    require(value.get("format") == 1 and isinstance(value.get("windows"), list), "Malformed production journal")
    result = {}
    for record in value["windows"]:
        require(record["pid"] == identity["pid"] and record["launch"] == identity["birth"]
                and record["bundle"] == TARGET_ID and record["window"] in window_ids,
                "Journal contains a window outside this owned target; stop the controlled run", ScopeChanged)
        require(record["window"] not in result, "Duplicate owned journal entry")
        rectangle(record["original"])
        rectangle(record["applied"])
        result[record["window"]] = record
    return result


def observed_frames(observation, expected, *, minimized_index=None):
    require(observation.get("geometryMutatorsAfterInitialPlacement") == 0,
            "The target performed a post-placement geometry mutation")
    result = {}
    for index, row in enumerate(observation["windows"]):
        require(row["windowID"] in expected and row["axFullscreen"] is False, "Owned ordinary window changed")
        require(near(row["axFrame"], expected[row["windowID"]]), "AX geometry differs from the expected business result")
        if index == minimized_index:
            require(row["axMinimized"] is True and row["appKitMinimized"] is True,
                    "The real target window is not minimized")
        else:
            require(row["axMinimized"] is False and row["cgPresent"] is True,
                    "A restored ordinary window is not observable")
            require(near(row["cgFrame"], expected[row["windowID"]]), "WindowServer geometry differs from the expected result")
        result[row["windowID"]] = row
    require(set(result) == set(expected), "Owned window set changed")
    return result


def current_adjustment(observation, original):
    # Both fixture windows start flush with the right edge. Require independent
    # AX and WindowServer evidence of adjustment before testing preservation.
    applied = {row["windowID"]: rectangle(row["axFrame"]) for row in observation["windows"]}
    require(original and set(applied) == set(original) and len(applied) == len(observation["windows"]),
            "Expected exactly the owned window set")
    observed_frames(observation, applied)
    for window, frame in applied.items():
        previous = rectangle(original[window])
        require(frame[0] + frame[2] < previous[0] + previous[2] - 1.01,
                "Owned window did not move clear of the right edge")
    return applied


def preserved_sibling_geometry(before, after, command):
    expected = {row["windowID"]: rectangle(row["frameAppKit"]) for row in before["windows"][1:]}
    samples = []
    for event in after["events"]:
        if event["command"] != command:
            continue
        for row in event["windows"]:
            if row["windowID"] not in expected:
                continue
            samples.append({"windowID": row["windowID"], "kind": event["kind"],
                            "uptime": event["uptime"], "frameAppKit": row["frameAppKit"]})
            require(row["minimized"] is False and row["nativeFullscreen"] is False
                    and near(row["frameAppKit"], expected[row["windowID"]]),
                    "Minimizing one window changed a sibling's already-correct visible geometry")
    require(samples, "No actual sibling geometry events were observed during miniaturization")
    return {"expectedAppKitFrames": expected, "samples": samples}


def owned_fullscreen_frames(rows, owned_ids, fullscreen_id=None):
    """Read the exact fixture windows, not a historical avoidance rectangle."""
    result = {}
    for row in rows:
        window = row["windowID"]
        require(window in owned_ids and window not in result
                and row["identifier"] == "nearpane-boundary-owned-" + str(row["index"])
                and row["minimized"] is False and row["visible"] is True
                and row["nativeFullscreen"] is (window == fullscreen_id)
                and row["fullscreenTransition"] is None
                and (window != fullscreen_id or row["onActiveSpace"] is True)
                and (fullscreen_id is not None or row["onActiveSpace"] is True),
                "The exact owned window or its settled native state changed")
        result[window] = {key: row[key] for key in (
            "identifier", "index", "minimized", "visible", "onActiveSpace",
            "nativeFullscreen", "fullscreenTransition")}
        result[window]["frameAppKit"] = rectangle(row["frameAppKit"])
    require(set(result) == set(owned_ids), "The owned window set changed")
    require({v["index"] for v in result.values()} == set(range(len(result))),
            "The owned window indices changed")
    return result


def same_native_frames(actual, expected):
    require(set(actual) == set(expected), "The owned window set changed")
    for window, frame in expected.items():
        require(all(actual[window][key] == value for key, value in frame.items() if key != "frameAppKit")
                and near(actual[window]["frameAppKit"], frame["frameAppKit"]),
                "Quit or post-transition activity changed current native window geometry/state")


def validate_fullscreen_quit_manifest(before, after, owned_ids, fullscreen_id):
    require(all(after.get(key) == before.get(key) for key in (
                "nonce", "pid", "birth", "bundleID", "bundlePath", "command"))
            and before["geometryMutatorsAfterInitialPlacement"] == 0
            and after["geometryMutatorsAfterInitialPlacement"] == 0,
            "The original target/command or fixture mutation guard changed during Quit")
    require(after["events"][:len(before["events"])] == before["events"],
            "The original native event history changed during Quit")
    expected = owned_fullscreen_frames(before["windows"], owned_ids, fullscreen_id)
    same_native_frames(owned_fullscreen_frames(after["windows"], owned_ids, fullscreen_id), expected)
    for event in after["events"][len(before["events"]):]:
        require(event["command"] == before["command"], "An unexpected target command occurred during Quit")
        same_native_frames(owned_fullscreen_frames(event["windows"], owned_ids, fullscreen_id), expected)
    return expected


def native_fullscreen_return_frames(after_quit, returned, original):
    """Native fullscreen exit chooses its own ordinary frames after the Host is gone.

    Corroborate the unique native didExit event against AppKit, then independent
    AX and WindowServer observations, without asserting pre-fullscreen avoid geometry.
    """
    require(all(returned.get(key) == after_quit.get(key) for key in (
                "nonce", "pid", "birth", "bundleID", "bundlePath"))
            and after_quit["geometryMutatorsAfterInitialPlacement"] == 0
            and returned["geometryMutatorsAfterInitialPlacement"] == 0
            and returned["command"] and returned["command"] != after_quit["command"],
            "The native return did not belong to the same untouched target")
    history = after_quit["events"]
    require(returned["events"][:len(history)] == history, "Native event history changed before return")
    new_events = returned["events"][len(history):]
    fullscreen_ids = [row["windowID"] for row in after_quit["windows"] if row["nativeFullscreen"]]
    require(len(fullscreen_ids) == 1, "No unique settled fullscreen window before native return")
    still_fullscreen = owned_fullscreen_frames(after_quit["windows"], original, fullscreen_ids[0])
    # Native move notifications can arrive between reading the post-Quit
    # receipt and the target handling its leave command. They must still
    # preserve the actual fullscreen and hidden sibling frames.
    while new_events and new_events[0]["command"] == after_quit["command"]:
        same_native_frames(owned_fullscreen_frames(new_events.pop(0)["windows"],
                                                   original, fullscreen_ids[0]), still_fullscreen)
    exits = [i for i, event in enumerate(new_events)
             if event["command"] == returned["command"] and event["kind"] == "didExitFullScreen"]
    require(len(exits) == 1, "No unique native didExitFullScreen event for the return command")
    require(all(event["command"] == returned["command"] for event in new_events),
            "Unexpected target commands during native return")
    initial = [event for event in history if event["kind"] == "initial-placement"]
    require(len(initial) == 1, "No unique initial AppKit/AX coordinate witness")
    first = owned_fullscreen_frames(initial[0]["windows"], original)
    # AppKit and global AX/CG use opposite Y origins. Derive the same menu-bar
    # screen top from both initial actual windows; do not guess a display size.
    tops = []
    for window, native in first.items():
        x, y, w, h = native["frameAppKit"]
        ax = rectangle(original[window])
        require(near([x, ax[1], w, h], ax), "Initial AppKit and AX geometry disagree")
        tops.append(y + h + ax[1])
    require(tops and all(abs(top - tops[0]) <= 1.01 for top in tops),
            "Inconsistent AppKit/AX coordinate witness")
    expected = owned_fullscreen_frames(new_events[exits[0]]["windows"], original)
    for event in new_events[exits[0] + 1:]:
        same_native_frames(owned_fullscreen_frames(event["windows"], original), expected)
    same_native_frames(owned_fullscreen_frames(returned["windows"], original), expected)
    # Each owned identity/index is preserved across the native transition.
    previous_ids = {row["windowID"]: (row["identifier"], row["index"]) for row in after_quit["windows"]}
    require(all(previous_ids.get(window) == (row["identifier"], row["index"]) for window, row in expected.items()),
            "The returned native window identity changed")
    return {window: [frame[0], tops[0] - frame[1] - frame[3], frame[2], frame[3]]
            for window, row in expected.items() for frame in [row["frameAppKit"]]}


class Runner:
    def __init__(self, args):
        self.args = args
        self.app = args.app.resolve()
        self.output = args.output.resolve()
        self.output.mkdir(mode=0o700, parents=True, exist_ok=False)
        self.nonce = str(uuid.uuid4())
        cache = (Path.home() / "Library/Caches").resolve()
        self.stage = Path(tempfile.mkdtemp(prefix="nearpane-native-acceptance.boundary107.", dir=cache)).resolve()
        self.home = self.stage / "home"
        self.home.mkdir(mode=0o700)
        self.kit = self.stage / "kit"
        self.kit.mkdir(mode=0o700)
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith("NEARPANE_") and key != "CFFIXED_USER_HOME"}
        self.host = None
        self.host_process = None
        self.host_launch_requested = False
        self.target = None
        self.target_identity = None
        self.target_manifest = self.stage / "target.json"
        self.generation = None
        self.hidden = []
        self.original_front = None
        self.overview = None
        self.quit_attempted = False
        self.host_exited = False
        self.serial = 0
        self.receipt = {"schema": 1, "status": "RUNNING", "nonce": self.nonce,
                        "scope": "Ordinary signed Host; real owned-window boundary and normal-exit increment only",
                        "sourceApp": str(self.app), "isolatedHome": str(self.home), "checks": [],
                        "hostAcceptanceArguments": [], "hostReSigned": False,
                        "launchScope": ("engineering-original-host-via-python-child" if args.engineering_candidate
                                        else "original-host-via-launch-services"),
                        "launchSourceProcess": {"pid": os.getpid(), "parentPID": os.getppid(),
                                                "executable": str(Path(sys.executable).resolve()),
                                                "method": "Popen" if args.engineering_candidate else "NSWorkspace.openApplication"},
                        "hostEnvironmentOverrides": ["CFFIXED_USER_HOME"],
                        "hostAccessibility": {"state": "unknown", "source": "not-yet-observed-in-host",
                                              "helperPermissionIsHostPermission": False},
                        "manualAXGeometryRestoration": False, "journalEdited": False,
                        "normalQuitRequests": [],
                        "temporarilyHideOtherApps": args.temporarily_hide_other_apps,
                        "hiddenApplications": self.hidden, "cleanup": {}}
        self.save()

    def save(self):
        write_json(self.output / "receipt.json", self.receipt)

    def record(self, label, value):
        self.serial += 1
        path = self.output / (f"{self.serial:03d}-" + label + ".json")
        write_json(path, value)
        return value

    def passed(self, label):
        self.receipt["checks"].append({"name": label, "status": "PASS", "unix": time.time()})
        self.save()

    def command(self, arguments, *, timeout=30):
        result = subprocess.run([str(value) for value in arguments], capture_output=True, text=True,
                                env=self.env, timeout=timeout)
        require(result.returncode == 0, "Command failed: " + str(arguments[0]) + ": " + result.stderr[-3000:], Blocked)
        return result

    def native(self, action, label=None, **payload):
        request = self.kit / "request.json"
        write_json(request, dict(schema=1, action=action, **payload))
        result = subprocess.run([str(self.kit / "native"), str(request)], capture_output=True, text=True,
                                env=self.env, timeout=20)
        try:
            value = json.loads(result.stdout)
        except ValueError as error:
            raise Blocked("Native observation did not return JSON: " + result.stderr[-1000:]) from error
        self.record(label or action, value)
        require(result.returncode == 0 and value.get("ok") is True,
                "Native action/observation unavailable: " + str(value.get("reason")), Blocked)
        return value

    def session(self, action, pin=None):
        if action == "inspect":
            arguments = [pin]
        else:
            arguments = [pin[key] for key in ("pid", "birthSeconds", "birthMicros", "bundleID", "bundlePath", "liveCDHash")]
        result = subprocess.run([str(self.kit / "session"), action, *map(str, arguments)],
                                capture_output=True, text=True, env=self.env, timeout=15)
        value = self.record("session-" + action, json.loads(result.stdout))
        require(result.returncode == 0 and value.get("ok") is True, "Exact application session operation refused", Blocked)
        return value

    def build(self):
        require(self.app.is_dir() and self.app.name == "Nearpane.app", "An original signed Nearpane.app is required", Blocked)
        info = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())
        require(info.get("CFBundleIdentifier") == HOST_ID and str(info.get("CFBundleVersion")) == self.args.build
                and info.get("CFBundleShortVersionString") == self.args.version,
                "The candidate is not the requested version/build", Blocked)
        revision = info.get("NearpaneStageEngineSourceRevision") or info.get("NearpaneSourceRevision")
        require(isinstance(revision, str) and re.fullmatch(r"[0-9a-f]{40}", revision), "Candidate source revision missing", Blocked)
        if self.args.expected_source:
            require(revision == self.args.expected_source, "Candidate source revision differs", Blocked)
        self.command(["/usr/bin/codesign", "--verify", "--deep", "--strict", self.app])
        signature = subprocess.run(["/usr/bin/codesign", "-dv", "--verbose=4", str(self.app)],
                                   capture_output=True, text=True, env=self.env, timeout=15)
        developer_id = "Authority=Developer ID Application:" in signature.stderr
        require(signature.returncode == 0 and (developer_id or
                (self.args.engineering_candidate and "Signature=adhoc" in signature.stderr)),
                "The Host must retain its requested original signature", Blocked)
        if self.args.engineering_candidate:
            require(self.args.expected_source == revision and revision == subprocess.check_output(
                ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                "The engineering candidate must match the explicitly selected checkout source", Blocked)
        self.binary = self.app / "Contents/MacOS" / info["CFBundleExecutable"]
        self.initial_hashes = {"binary": digest(self.binary), "info": digest(self.app / "Contents/Info.plist")}
        self.receipt.update(build=self.args.build, version=self.args.version, sourceRevision=revision,
                            sourceHashes=self.initial_hashes,
                            signing="original Developer ID" if developer_id else "original ad-hoc engineering candidate")
        for source, binary in [("public-boundary-107-native.swift", "native"),
                               ("public-000-session.swift", "session"), ("public-000-ui.swift", "ui")]:
            self.command(["xcrun", "swiftc", "-parse-as-library", SCRIPTS / source, "-o", self.kit / binary], timeout=90)
        target_app = self.kit / "NearpaneBoundaryTarget.app"
        self.target_binary = target_app / "Contents/MacOS/NearpaneBoundaryTarget"
        self.target_binary.parent.mkdir(parents=True)
        metadata = {"CFBundleIdentifier": TARGET_ID, "CFBundleExecutable": self.target_binary.name,
                    "CFBundleName": "Nearpane Boundary Acceptance", "CFBundlePackageType": "APPL",
                    "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0", "NSPrincipalClass": "NSApplication",
                    "NSHighResolutionCapable": True, "NearpaneAcceptanceNonce": self.nonce,
                    "NearpaneAcceptanceSourceRevision": revision}
        (target_app / "Contents/Info.plist").write_bytes(plistlib.dumps(metadata))
        self.command(["xcrun", "swiftc", SCRIPTS / "public-boundary-107-target.swift", "-o", self.target_binary], timeout=90)
        self.command(["/usr/bin/codesign", "--force", "--sign", self.args.fixture_identity,
                      "--timestamp=none", target_app])
        self.command(["/usr/bin/codesign", "--verify", "--strict", target_app])
        self.receipt["helperSourceSHA256"] = {name: digest(SCRIPTS / name) for name in
            ("public-boundary-107-native.swift", "public-boundary-107-target.swift", "public-000-session.swift", "public-000-ui.swift")}
        self.receipt["targetBinarySHA256"] = digest(self.target_binary)
        self.passed("original-signed-host-and-owned-helper-identities")

    def scene(self):
        allowed = [value for value in (self.target.pid if self.target else None, self.host["pid"] if self.host else None) if value]
        tracked = [item["target"]["pid"] for item in self.hidden]
        return self.native("scene", allowedPIDs=allowed, trackedPIDs=tracked)

    def isolate_desktop(self):
        scene = self.scene()
        require(scene["accessibility"] is True and scene["postEvent"] is True,
                "Existing accessibility and event-posting permissions are required; no request is made", Blocked)
        require(not scene["hostProcesses"], "A Nearpane Host is already running; this runner never stops a daily Host", Blocked)
        self.original_front = scene["frontmost"]
        foreign_pids = {row["pid"] for row in scene["foreignVisibleOrdinaryWindows"]}
        require(foreign_pids.issubset({app["pid"] for app in scene["applications"]}),
                "A visible ordinary-window owner has no verified application identity", Blocked)
        require(not foreign_pids or self.args.temporarily_hide_other_apps,
                "Other ordinary windows are visible; use an exclusive desktop or the explicit hide option", Blocked)
        for app in scene["applications"]:
            if app["pid"] not in foreign_pids or app["hidden"]:
                continue
            # Native macOS 27 returned false from hide()/unhide() while the
            # requested transition completed later. Save the original process
            # before requesting it; the Bool is diagnostic, never ownership.
            item = dict(target=app, requested=True, confirmed=False)
            self.hidden.append(item)
            self.save()
            result = self.native("visibility", target=app, hidden=True)
            item["request"] = result
            require(result["issued"] and result["beforeHidden"] is False,
                    "The controlled hide was not issued from the recorded visible state", Blocked)
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            current = self.scene()
            by_pid = {app["pid"]: app for app in current["applications"]}
            for item in self.hidden:
                app = by_pid.get(item["target"]["pid"])
                if app and app["birth"] == item["target"]["birth"] and app["hidden"]:
                    item["confirmed"] = True
            if not current["foreignVisibleOrdinaryWindows"] and all(item["confirmed"] for item in self.hidden):
                self.passed("external-visible-ordinary-windows-excluded-before-host-start")
                return
            time.sleep(.25)
        raise Blocked("The desktop did not reach the owned-window-only scope")

    def target_action(self, action):
        if action != "minimize-first" or int(self.args.build) < 141:
            return self.send_target_action(action)
        # The overview leaves the second window key. Confirm the first has
        # an enabled native minimize button, then require an actual invocation.
        self.send_target_action("front-first")
        value = self.send_target_action("perform-minimize-first")
        require(any(event["command"] == value["command"] and event["kind"] == "performMiniaturize"
                    for event in value["events"]), "Owned minimize control lost focus or eligibility", Blocked)
        return value

    def send_target_action(self, action):
        identifier = str(uuid.uuid4())
        write_json(self.stage / "target-command.json", {"nonce": self.nonce, "id": identifier, "action": action})
        if action == "finish":
            return
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            value = json.loads(self.target_manifest.read_text())
            if value.get("nonce") == self.nonce and value.get("command") == identifier:
                if action == "front-first" and value.get("canMinimizeFirst") is not True:
                    time.sleep(.1)
                    continue
                self.record("target-command-" + action, value)
                return value
            time.sleep(.1)
        raise Blocked("Owned target did not accept its standard command: " + action)

    def observe(self):
        return self.native("observe-target", manifest=str(self.target_manifest), nonce=self.nonce)

    def assert_no_legacy_layout(self):
        require(self.generation is not None, "No verified isolated generation", Blocked)
        path = self.generation / "Nearpane/PublicBoundary/recovery.json"
        require(path.resolve() == path and not path.exists() and not path.is_symlink(),
                "Ordinary avoidance created a recovery journal in a fresh profile")

    def await_preserved(self, minimized_index=None):
        deadline = time.monotonic() + 8
        while True:
            try:
                observed_frames(self.observe(), self.applied, minimized_index=minimized_index)
                break
            except ScopeChanged:
                raise
            except RuntimeError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(.2)
        self.assert_no_legacy_layout()

    def journal(self):
        require(self.generation is not None, "No verified isolated generation", Blocked)
        path = self.generation / "Nearpane/PublicBoundary/recovery.json"
        require(path.resolve() == path and path.is_file(), "Production recovery journal unavailable", Blocked)
        data = path.read_bytes()
        require(len(data) <= 512 * 1024, "Unexpected journal size", Blocked)
        value = json.loads(data)
        self.record("production-journal", {"sha256": hashlib.sha256(data).hexdigest(), "value": value})
        return value

    def start_target_and_host(self):
        log = (self.output / "target.log").open("wb")
        self.target = subprocess.Popen([str(self.target_binary), str(self.stage), self.nonce],
                                       env=self.env, stdout=log, stderr=subprocess.STDOUT)
        deadline = time.monotonic() + 15
        while not self.target_manifest.is_file() and self.target.poll() is None and time.monotonic() < deadline:
            time.sleep(.1)
        require(self.target_manifest.is_file(), "Independent owned target did not open", Blocked)
        manifest = json.loads(self.target_manifest.read_text())
        require(manifest["pid"] == self.target.pid and manifest["nonce"] == self.nonce
                and manifest["bundleID"] == TARGET_ID and manifest["activationPolicy"] == 0,
                "Target regular application identity differs", Blocked)
        self.target_identity = self.observe()["target"]
        self.session("inspect", self.target.pid)
        baseline = self.observe()
        self.original = {row["windowID"]: rectangle(row["axFrame"]) for row in baseline["windows"]}
        observed_frames(baseline, self.original)
        require(not self.scene()["foreignVisibleOrdinaryWindows"], "External ordinary window appeared before Host launch", Blocked)
        self.host_launch_requested = True
        if self.args.engineering_candidate:
            # Keep the actual original candidate in the runner's process chain.
            # The Host still performs its own AXIsProcessTrusted checks. Neither
            # this launcher nor a helper's permission can override that result.
            with (self.output / "host.log").open("wb") as log:
                self.host_process = subprocess.Popen([str(self.binary)],
                    env=dict(self.env, CFFIXED_USER_HOME=str(self.home)), stdout=log, stderr=subprocess.STDOUT)
            self.receipt["launchSourceProcess"]["childPID"] = self.host_process.pid
            self.save()
            deadline = time.monotonic() + 15
            last = "The child has not registered as an application"
            while self.host_process.poll() is None and time.monotonic() < deadline:
                try:
                    candidate = self.session("inspect", self.host_process.pid)["target"]
                except Blocked as error:
                    last = str(error)
                    time.sleep(.25)
                    continue
                require(candidate["pid"] == self.host_process.pid
                        and original_host_matches(candidate, self.app, self.initial_hashes),
                        "The launched child is not the original signed candidate", Blocked)
                self.host = candidate
                break
            require(self.host is not None, "Engineering Host did not become observable: " + last, Blocked)
            parent = self.command(["/bin/ps", "-p", self.host["pid"], "-o", "ppid="]).stdout.strip()
            require(parent == str(os.getpid()), "The engineering Host no longer belongs to its launch process", Blocked)
            self.receipt["launchSourceProcess"]["observedHostParentPID"] = int(parent)
        else:
            launch = self.native("launch-host", app=str(self.app), home=str(self.home), build=self.args.build)
            self.host = self.session("inspect", launch["target"]["pid"])["target"]
        require(original_host_matches(self.host, self.app, self.initial_hashes),
                "The launched Host is not the original signed candidate", Blocked)
        root = self.home / PROFILE
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            index = root / "profile-index.json"
            if index.is_file():
                value = json.loads(index.read_text())
                active = value["active"]
                require(str(uuid.UUID(active)) == active, "Invalid isolated generation", Blocked)
                lock = subprocess.run(["/usr/sbin/lsof", "-a", "-p", str(self.host["pid"]), "-t", str(root / "writer.lock")],
                                      capture_output=True, text=True, env=self.env, timeout=5)
                if lock.returncode == 0 and lock.stdout.strip() == str(self.host["pid"]):
                    self.generation = root / "generations" / active
                    require(self.generation.resolve() == self.generation, "Aliased isolated generation", Blocked)
                    self.receipt.update(hostIdentity=self.host, targetIdentity=self.target_identity,
                                        isolatedGeneration=str(self.generation), originalGeometry=self.original)
                    self.passed("normal-no-argument-host-owns-the-new-private-profile")
                    return
            time.sleep(.25)
        raise Blocked("Ordinary Host did not acquire the isolated profile writer lock")

    def observe_host_permission(self):
        # This is the actual Host's normal UI, derived from its own system
        # permission check. An inaccessible UI is unknown, never permission
        # denial; absence of an authorize button alone is not proof of a grant.
        result = {"state": "unknown", "source": "host-product-permissions-page",
                  "hostPID": self.host["pid"], "helperPermissionIsHostPermission": False}
        try:
            _, _, nodes = self.navigate_host_settings(permission_navigation, label="permission")
            result.update(host_permission_readback(nodes))
        except (Blocked, ValueError, KeyError) as error:
            result["observationIssue"] = str(error)
        self.receipt["hostAccessibility"] = result
        self.save()
        return result["state"]

    def await_avoidance(self):
        deadline = time.monotonic() + 25
        last = ""
        next_permission_observation = 0
        while time.monotonic() < deadline:
            require(not self.scene()["foreignVisibleOrdinaryWindows"], "External ordinary window entered the active avoidance scope", Blocked)
            if time.monotonic() >= next_permission_observation:
                state = self.observe_host_permission()
                require(state != "notGranted",
                        "The original Host reports Accessibility permission is not granted; no boundary scenario ran", Blocked)
                next_permission_observation = time.monotonic() + 3
            try:
                if int(self.args.build) >= 141:
                    self.assert_no_legacy_layout()
                    self.applied = current_adjustment(self.observe(), self.original)
                    time.sleep(.35)
                    observed_frames(self.observe(), self.applied)
                    self.receipt["hostAccessibility"].update(state="granted",
                        source="production-host-confirmed-AX-CG-window-adjustment")
                    self.passed("actual-window-avoidance-without-recovery-journal")
                    return
                journal = self.journal()
                records = journal_records(journal, self.target_identity, set(self.original))
                require(set(records) == set(self.original), "Waiting for both normal windows to be avoided")
                for window, record in records.items():
                    require(near(record["original"], self.original[window]), "Host did not retain the real original geometry")
                    require(not near(record["applied"], record["original"]), "Window has not actually avoided the reserved edge")
                    require(record.get("pendingFrames", []) == [], "Avoidance write is still in flight")
                applied = {window: record["applied"] for window, record in records.items()}
                observed_frames(self.observe(), applied)
                self.applied = applied
                self.managed_journal = journal
                self.receipt["hostAccessibility"].update(state="granted",
                    source="production-host-journal-and-confirmed-AX-CG-window-adjustment")
                self.passed("actual-window-avoidance-and-original-journal-agree")
                return
            except ScopeChanged:
                raise
            except (RuntimeError, FileNotFoundError) as error:
                last = str(error)
            time.sleep(.35)
        raise RuntimeError("Actual boundary avoidance did not complete: " + last)

    def await_ordinary(self, timeout=12, *, exiting=None):
        deadline = time.monotonic() + timeout
        stable = exposed = 0
        while time.monotonic() < deadline:
            state = self.native("dock")
            # One Escape can leave the signed Dock in the same overview. Only
            # recover a continuously observed owned session. The native helper
            # rechecks the target generation, foreground and marker before input.
            if exiting and state["visibility"] == "exposed" and state.get("marker") == exiting:
                exposed += 1
                if exposed == 4:
                    self.native("exit-overview", label="confirmed-exit-overview",
                                manifest=str(self.target_manifest), nonce=self.nonce, mode=exiting)
                    self.receipt.setdefault("overviewExitRecovery", []).append(exiting)
                    exiting = None
            else:
                exiting = None
            if state["visibility"] == "ordinary":
                stable += 1
                if stable == 2:
                    return
            else:
                stable = 0
            time.sleep(.65)
        raise Blocked("Real system overview did not return to a stable ordinary desktop")

    def overview_cycle(self, mode):
        self.await_ordinary()
        self.target_action("front")
        require(not self.scene()["foreignVisibleOrdinaryWindows"], "External ordinary window appeared before overview", Blocked)
        self.overview = mode
        entered = self.native("enter-overview", manifest=str(self.target_manifest), nonce=self.nonce, mode=mode)
        require(entered.get("issued") and entered.get("accepted"), "The real system overview action was refused", Blocked)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            state = self.native("dock")
            if state["visibility"] == "exposed" and state["marker"] == mode:
                break
            time.sleep(.1)
        else:
            raise Blocked("The requested real overview was not observed: " + mode)
        began = time.monotonic()
        samples = 0
        while time.monotonic() - began < 1.4:
            state = self.native("dock")
            require(state["visibility"] == "exposed" and state["marker"] == mode,
                    "Overview did not remain observable across two boundary polling rounds", Blocked)
            if int(self.args.build) >= 141:
                self.assert_no_legacy_layout()
            else:
                journal = self.journal()
                journal_records(journal, self.target_identity, set(self.original))
                require(journal == self.managed_journal, "Production journal changed or retired records during the real overview")
            self.observe()
            samples += 1
            time.sleep(.15)
        require(samples >= 2, "Insufficient physical overview observations", Blocked)
        self.native("exit-overview", manifest=str(self.target_manifest), nonce=self.nonce, mode=mode)
        self.await_ordinary(exiting=mode)
        self.overview = None
        for _ in range(2):
            observed_frames(self.observe(), self.applied)
            if int(self.args.build) >= 141:
                self.assert_no_legacy_layout()
            else:
                require(self.journal() == self.managed_journal, "Overview return lost or changed the saved original geometry")
            time.sleep(.65)
        self.passed("real-" + mode + "-preserved-window-geometry" +
                    ("-and-recovery-records" if int(self.args.build) < 141 else "-without-journal"))

    def fullscreen_transition(self, enter):
        action = "enter-fullscreen" if enter else "leave-fullscreen"
        command = self.target_action(action)["command"]
        expected = "didEnterFullScreen" if enter else "didExitFullScreen"
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            manifest = json.loads(self.target_manifest.read_text())
            require(manifest["nonce"] == self.nonce and manifest["pid"] == self.target.pid
                    and self.target.poll() is None, "Fullscreen target changed", ScopeChanged)
            if (manifest["windows"][-1]["nativeFullscreen"] is enter
                    and manifest["windows"][-1].get("fullscreenTransition") is None
                    and (not enter or any(e["command"] == command and e["kind"] == expected for e in manifest["events"]))):
                self.record(expected, manifest)
                return manifest["windows"][-1]
            time.sleep(.15)
        raise Blocked("The system did not finish " + action)

    def recovery_controls(self, label):
        base = [self.kit / "ui", self.host["pid"], self.host["bundleID"], self.host["bundlePath"]]
        deadline = time.monotonic() + 15
        attempts, last_valid = {}, {}
        listing = {"windows": []}
        while time.monotonic() < deadline:
            time.sleep(.25)
            listing = json.loads(self.command([*base, "windows"]).stdout)
            panels = [w for w in listing["windows"] if w["onScreen"] and w["layer"] > 0
                      and 405 <= w.get("bounds", [0]*4)[2] <= 450]
            matches = []
            for panel in panels:
                number = panel["number"]
                try:
                    result = subprocess.run([str(x) for x in [*base, "tree", number]], env=self.env,
                                            capture_output=True, text=True, timeout=6)
                    tree = json.loads(result.stdout)
                    if not isinstance(tree, dict):
                        tree = {"ok": False, "reason": "malformed-tree"}
                except subprocess.TimeoutExpired:
                    attempts[number] = recovery_tree_diagnostic(panel, None, {"ok": False, "reason": "tree-timeout"})
                    continue
                except json.JSONDecodeError:
                    attempts[number] = recovery_tree_diagnostic(panel, result.returncode, {"ok": False, "reason": "invalid-tree-json"})
                    continue
                receipt = recovery_tree_diagnostic(panel, result.returncode, tree)
                attempts[number] = receipt
                nodes = tree.get("nodes")
                if (result.returncode == 0 and tree.get("ok") and not tree.get("truncated")
                        and isinstance(nodes, list) and all(isinstance(node, dict) for node in nodes)):
                    last_valid[number] = receipt
                    if recovery_buttons_visible(nodes):
                        matches.append((panel, tree))
            if len(matches) > 1:
                self.record(label + "-candidate-probes", {"lastAttempts": list(attempts.values()),
                                                           "lastValidTrees": list(last_valid.values())})
                raise ScopeChanged("Ambiguous recovery panels")
            if matches:
                panel, tree = matches[0]
                self.record(label, tree)
                return base, panel["number"]
        self.record(label + "-windows", listing)
        self.record(label + "-candidate-probes", {"lastAttempts": list(attempts.values()),
                                                   "lastValidTrees": list(last_valid.values())})
        raise RuntimeError("No unobstructed, actionable recovery panel: " + label)

    def leave_owned_fullscreen(self):
        if not self.target or self.target.poll() is not None or not self.target_manifest.is_file():
            return
        manifest = json.loads(self.target_manifest.read_text())
        require(manifest["nonce"] == self.nonce and manifest["pid"] == self.target.pid
                and manifest["birth"] == self.target_identity["birth"],
                "Fullscreen cleanup target changed", ScopeChanged)
        owned = manifest["windows"][-1]
        if owned["nativeFullscreen"] or owned.get("fullscreenTransition") is not None:
            self.fullscreen_transition(False)

    def fullscreen_quit(self, route):
        self.receipt["scope"] = "Native fullscreen quit refusal, then " + route
        try:
            owned = self.fullscreen_transition(True)
            window = owned["windowID"]
            if window in self.original and int(self.args.build) >= 141:
                self.receipt["scope"] = "Normal quit with live fullscreen target, then " + route
                before_quit = json.loads(self.target_manifest.read_text())
                self.record("fullscreen-current-before-quit", before_quit)
                self.normal_quit("fullscreen-live-target")
                manifest = json.loads(self.target_manifest.read_text())
                self.record("fullscreen-current-after-quit", manifest)
                validate_fullscreen_quit_manifest(before_quit, manifest, self.original, window)
                now = manifest["windows"][-1]
                require(self.target.poll() is None and manifest["nonce"] == self.nonce
                        and manifest["pid"] == self.target.pid and manifest["birth"] == self.target_identity["birth"]
                        and now["nativeFullscreen"] and now["windowID"] == window and now["onActiveSpace"]
                        and near(now["frameAppKit"], owned["frameAppKit"]), "Quit disturbed fullscreen target")
                self.assert_no_legacy_layout()
                if route == "return":
                    self.fullscreen_transition(False)
                    returned = json.loads(self.target_manifest.read_text())
                    expected = native_fullscreen_return_frames(manifest, returned, self.original)
                    self.record("native-return-ordinary-expectation", {"expectedAXCG": expected,
                        "source": "owned-native-didExitFullScreen", "targetCommand": returned["command"]})
                    observed_frames(self.observe(), expected)
                    time.sleep(.35)
                    latest = json.loads(self.target_manifest.read_text())
                    require(native_fullscreen_return_frames(manifest, latest, self.original) == expected,
                            "Native return geometry did not remain stable")
                    observed_frames(self.observe(), expected)
                    self.assert_no_legacy_layout()
                else:
                    self.target_action("finish")
                    require(self.target.wait(timeout=10) == 0, "Target did not close normally")
                    self.receipt["cleanup"]["targetExitedNormally"] = True
                self.passed("normal-quit-before-fullscreen-target-" + route)
                return
            require(window in self.original and window in journal_records(self.journal(), self.target_identity,
                    set(self.original)), "Fullscreen target had no recovery obligation", Blocked)
            action = self.session("terminate", self.host)
            self.receipt["normalQuitRequests"].append({"label": "fullscreen-quit", "issued": action.get("issued"),
                "accepted": action.get("accepted"), "unix": time.time()})
            self.save()
            require(action.get("issued"), "Quit request missing", Blocked)
            self.recovery_controls("fullscreen-recovery")
            manifest = json.loads(self.target_manifest.read_text())
            now = manifest["windows"][-1]
            require(manifest["nonce"] == self.nonce and manifest["pid"] == self.target.pid
                    and now["nativeFullscreen"] and now["windowID"] == window and now["onActiveSpace"]
                    and near(now["frameAppKit"], owned["frameAppKit"])
                    and window in journal_records(self.journal(), self.target_identity, set(self.original)),
                    "Fullscreen changed, moved off Space or lost its journal")
            self.passed("fullscreen-preserved-and-recovery-controls-unobstructed")
            if route == "close-target":
                self.target_action("finish")
                require(self.target.wait(timeout=10) == 0, "Target did not close normally")
                self.receipt["cleanup"]["targetExitedNormally"] = True
        finally:
            self.leave_owned_fullscreen()
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if not journal_records(self.journal(), self.target_identity, set(self.original)):
                break
            time.sleep(.4)
        require(self.journal()["windows"] == [], "Window recovery never settled")
        if route == "return":
            # Preserve the real owned AX/CG geometry even if the next recovery
            # panel check fails. The strict post-retry geometry check remains.
            try:
                self.record("return-ordinary-geometry-before-retry", self.observe())
            except ScopeChanged:
                raise
            except Exception as error:
                self.record("return-ordinary-geometry-before-retry", {"error": str(error)})
        base, number = self.recovery_controls(route + "-recovery")
        if route == "return":
            self.normal_quit("retry-button", button=[*base, "press", number, "np.quit.window-recovery.retry"])
            observed_frames(self.observe(), self.original)
        else:
            self.normal_quit("new-normal-quit-while-panel-visible")
        require(self.journal()["windows"] == [], "Recovery journal not empty after retry")
        self.passed("normal-retry-after-" + route + "-zero-exit-and-empty-journal")

    def normal_quit(self, label, button=None):
        require(self.host is not None, "No exact Host identity", Blocked)
        self.quit_attempted = True
        flags = 0x80000000 | 0x04000000  # NOTE_EXIT | NOTE_EXITSTATUS; same-user, no signal.
        with closing(select.kqueue()) as queue:
            queue.control([select.kevent(self.host["pid"], filter=select.KQ_FILTER_PROC,
                flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=flags)], 0, 0)
            if button:
                press = subprocess.run([str(x) for x in button], capture_output=True,
                                       text=True, env=self.env, timeout=15)
                action = self.record("retry-press", json.loads(press.stdout))
                # AX may lose its reply when the pressed button terminates its own process.
                # Require one issued press, independently verified normal exit and empty journal.
                require(action.get("identifier") == "np.quit.window-recovery.retry"
                        and (press.returncode == 0 and action.get("ok") or
                             press.returncode == 3 and action.get("axError") == -25204),
                        "Recovery button press failed")
            else:
                action = self.session("terminate", self.host)
            self.receipt["normalQuitRequests"].append({"label": label, "issued": action.get("issued"),
                "accepted": action.get("accepted"), "unix": time.time()})
            self.save()
            # Keep the synchronous AppKit result as evidence; completion is the
            # identity-bound kernel exit below, not the request's Boolean return.
            require(action.get("issued"), "Normal Host Quit request was not issued", Blocked)
            events = queue.control([], 1, 30)
            require(len(events) == 1, "The normal Host Quit did not finish; no force quit is used")
            event = events[0]
            self.record(label + "-kernel-exit", {"pid": event.ident, "filter": event.filter,
                        "flags": event.flags, "fflags": event.fflags, "waitStatus": event.data})
            require(event.ident == self.host["pid"] and event.filter == select.KQ_FILTER_PROC
                    and not event.flags & select.KQ_EV_ERROR and event.fflags & flags == flags
                    and event.data == 0, "Host did not produce a verified normal zero-status exit")
        self.host_exited = True
        if self.host_process is not None:
            require(self.host_process.wait(timeout=5) == 0, "Owned Host child did not exit normally")
            self.receipt["cleanup"]["ownedHostChildReaped"] = True

    def minimized_quit(self):
        before = json.loads(self.target_manifest.read_text())
        command = self.target_action("minimize-first")["command"]
        if int(self.args.build) >= 141:
            self.await_preserved(minimized_index=0)
            sibling = preserved_sibling_geometry(before, json.loads(self.target_manifest.read_text()), command)
            self.record("minimize-sibling-geometry", sibling)
            self.normal_quit("single-normal-quit")
            require(self.target.poll() is None, "Quit ended the target")
            observed_frames(self.observe(), self.applied, minimized_index=0)
            self.assert_no_legacy_layout()
            self.target_action("deminimize-first")
            self.await_preserved()
            self.passed("normal-quit-preserved-minimized-state-and-both-current-frames")
            return
        deadline = time.monotonic() + 8
        failures = []
        managed = journal_records(self.managed_journal, self.target_identity, set(self.original))
        while time.monotonic() < deadline:
            try:
                observation = self.observe()
                first = observation["windows"][0]
                minimized = first["windowID"]
                require(minimized in self.original, "The minimized window is outside the owned original set")
                expected = dict(self.applied)
                already_restored = near(first["axFrame"], self.original[minimized])
                if already_restored:
                    expected[minimized] = self.original[minimized]
                observed_frames(observation, expected, minimized_index=0)
                records = journal_records(self.journal(), self.target_identity, set(self.original))
                expected_records = {key: value for key, value in managed.items()
                                    if not already_restored or key != minimized}
                # A real Dock work-area change may legitimately restore a
                # minimized window before Quit. Accept that only with the actual
                # original AX frame and its completed journal retirement. A
                # still-adjusted window must retain its exact original record.
                require(records == expected_records,
                        "The minimized window's actual restore frame and production recovery obligation disagree")
                self.receipt["minimizedRecoveryBeforeQuit"] = {
                    "state": "alreadyRestored" if already_restored else "awaitingNormalQuit",
                    "windowID": minimized, "axFrame": first["axFrame"],
                    "appKitMinimized": first["appKitMinimized"], "axMinimized": first["axMinimized"],
                    "journalRetainsWindow": minimized in records}
                break
            except RuntimeError as error:
                failures.append(str(error))
                time.sleep(.2)
        else:
            # A native observation refusal is not proof that AppKit failed to
            # minimize. Preserve the precise last failure and all refusal reasons.
            self.receipt["minimizedObservationFailure"] = {
                "attempts": len(failures), "reasons": sorted(set(failures)),
                "lastError": failures[-1] if failures else "No observation was obtained"}
            raise RuntimeError("The owned minimized window could not be verified: " +
                               self.receipt["minimizedObservationFailure"]["lastError"])
        sibling = preserved_sibling_geometry(before, json.loads(self.target_manifest.read_text()), command)
        self.record("minimize-sibling-geometry", sibling)
        self.passed("minimizing-one-window-keeps-the-other-correct-window-still")
        self.passed("real-minimized-window-has-original-geometry-or-an-intact-recovery-obligation")
        self.normal_quit("single-normal-quit")
        require(self.journal()["windows"] == [], "Host exited with remaining production recovery records")
        self.target_action("deminimize-first")
        deadline = time.monotonic() + 8
        last = ""
        while time.monotonic() < deadline:
            try:
                observed_frames(self.observe(), self.original)
                self.passed("single-normal-quit-restored-both-windows-including-the-minimized-restore-frame")
                return
            except RuntimeError as error:
                last = str(error)
                time.sleep(.2)
        raise RuntimeError("Real restored geometry is incorrect after Host exit: " + last)

    def host_tree(self, label="cleanup-host-tree"):
        base = [self.kit / "ui", self.host["pid"], self.host["bundleID"], self.host["bundlePath"]]
        listing = json.loads(self.command([*base, "windows"]).stdout)
        for window in listing["windows"]:
            if window.get("onScreen") and window.get("layer") == 0:
                tree = json.loads(self.command([*base, "tree", window["number"]]).stdout)
                if tree.get("ok") and not tree.get("truncated"):
                    self.record(label, tree)
                    return base, window["number"], tree["nodes"]
        raise Blocked("The sole Host settings window is not observable for safe cleanup")

    def navigate_host_settings(self, navigation, label):
        base, window, nodes = self.host_tree(label=label + "-host-tree")
        for _ in range(2):
            identifier = navigation(nodes)
            if identifier is None:
                break
            action = json.loads(self.command([*base, "press", window, identifier]).stdout)
            self.record(label + "-open-" + identifier, action)
            require(action.get("issued") and action.get("ok"), "Normal settings navigation was refused", Blocked)
            deadline = time.monotonic() + 3
            changed = False
            while time.monotonic() < deadline:
                time.sleep(.15)
                base, window, nodes = self.host_tree(label=label + "-host-tree")
                try:
                    changed = navigation(nodes) != identifier
                except Blocked:
                    continue  # Read-only settling; never press an unobserved control.
                if changed:
                    break
            require(changed, "The observed settings navigation did not finish", Blocked)
        return base, window, nodes

    def disable_for_cleanup(self):
        self.await_ordinary(timeout=5)
        self.session("activate", self.host)
        base, window, nodes = self.navigate_host_settings(cleanup_navigation, label="cleanup")
        matches = [node for node in nodes if node.get("identifier") == "settings-public-boundary-enabled"]
        require(len(matches) == 1 and matches[0].get("value") in (0, 1), "Unique real boundary toggle unavailable", Blocked)
        if matches[0]["value"] == 1:
            result = json.loads(self.command([*base, "press", window, "settings-public-boundary-enabled"]).stdout)
            self.record("cleanup-explicit-boundary-disable", result)
            require(result.get("issued") and result.get("ok"), "Normal boundary-disable action was refused", Blocked)
        preference = self.generation / "Nearpane/PublicBoundary/preferences.json"
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if preference.is_file() and json.loads(preference.read_text()).get("enabled") is False:
                self.receipt["cleanup"]["avoidanceDisabledThroughSettings"] = True
                if self.journal()["windows"] == []:
                    return
            time.sleep(.35)
        raise Blocked("Owned-window journal has not finished normal recovery after explicit disable")

    def cleanup(self):
        result = self.receipt["cleanup"]
        safe_to_unhide = not self.host_launch_requested or self.host_exited
        try:
            if self.args.fullscreen_quit and self.target_identity:
                self.leave_owned_fullscreen()
            if self.overview and self.target and self.target.poll() is None:
                state = self.native("dock")
                if state["visibility"] == "exposed" and state["marker"] == self.overview:
                    self.native("exit-overview", manifest=str(self.target_manifest), nonce=self.nonce, mode=self.overview)
                self.await_ordinary(timeout=6)
                self.overview = None
            host_gone = self.host_exited
            if self.host_launch_requested and not host_gone:
                actual = self.scene()["hostProcesses"]
                if not actual:
                    host_gone = True
                    result["hostNoLongerRunning"] = True
                else:
                    require(self.host is not None and len(actual) == 1 and actual[0]["pid"] == self.host["pid"]
                            and actual[0]["birth"] == self.host["birthSeconds"] * 1_000_000 + self.host["birthMicros"],
                            "A launched or replacement Host is not fully identified; no external unhide", Blocked)
            if self.host and not host_gone:
                require(original_host_matches(self.host, self.app, self.initial_hashes),
                        "The cleanup Host is not the original signed candidate", Blocked)
                # Cleanup is separately labelled and can never rescue a failed
                # qualification. It changes only this new isolated profile's UI.
                journal = self.generation / "Nearpane/PublicBoundary/recovery.json" if self.generation else None
                if self.receipt["hostAccessibility"]["state"] == "notGranted" and journal is not None and not journal.exists():
                    # An OS-denied Host never begins avoidance and may never
                    # create a journal. Confirm the owned windows are untouched,
                    # then use ordinary Quit; a missing journal is not a reason
                    # to leave this known child running or to alter permissions.
                    require(not journal.is_symlink(), "Unexpected recovery journal alias", Blocked)
                    observed_frames(self.observe(), self.original)
                    result["noAvoidanceBeforeHostPermission"] = True
                elif int(self.args.build) < 141:
                    self.disable_for_cleanup()
                self.normal_quit("cleanup-normal-quit")
                host_gone = True
                if result.get("noAvoidanceBeforeHostPermission"):
                    observed_frames(self.observe(), self.original)
                    result["permissionBlockedWindowsRemainUnchanged"] = True
            safe_to_unhide = not self.host_launch_requested or host_gone or result.get("avoidanceDisabledThroughSettings") is True
            require(safe_to_unhide, "Active avoidance is not proven stopped; external windows remain protected", Blocked)
            if self.target and self.target.poll() is None and (not self.host_launch_requested or host_gone):
                self.target_action("finish")
                self.target.wait(timeout=8)
                require(self.target.returncode == 0, "Owned target did not end normally", Blocked)
                result["targetExitedNormally"] = True
            self.restore_hidden()
            if self.original_front:
                # The exact original process is revalidated by the helper.
                state = self.native("visibility-state", target=self.original_front)
                if state["sameProcess"]:
                    self.native("activate", target=self.original_front)
                    result["originalForegroundRequested"] = True
            result["complete"] = True
        except Exception as error:
            result["complete"] = False
            result["reason"] = str(error)
            result["retainedOwnedWindowsAndProfile"] = True
            # If disabling succeeded but an inaccessible owned window still
            # prevents exit, it is safe to return only our hidden app generations.
            if safe_to_unhide or result.get("avoidanceDisabledThroughSettings"):
                try:
                    self.restore_hidden()
                except Exception as restore_error:
                    result.setdefault("unhideIssues", []).append(str(restore_error))
        finally:
            result["hostExitConfirmed"] = self.host_exited
            if self.target_manifest.is_file():
                self.record("final-owned-target-manifest", json.loads(self.target_manifest.read_text()))
            self.save()

    def restore_hidden(self):
        # Settle the whole batch, so one slow application cannot prevent the
        # other original-visible processes from receiving their restoration.
        items = list(reversed(self.hidden))
        began = time.monotonic()
        late_hide_possible = any(not item["confirmed"] for item in items)
        last_request, failures = {}, {}
        restored, ended = set(), set()
        visible_since = None
        while items and time.monotonic() - began < 20:
            all_visible = True
            for item in items:
                pid = item["target"]["pid"]
                try:
                    state = self.native("visibility-state", target=item["target"])
                    if not state["sameProcess"]:
                        ended.add(pid)
                        failures.pop(pid, None)
                        continue
                    now = time.monotonic()
                    # Include false synchronous returns and late hide delivery.
                    if pid not in last_request or (state["hidden"] and now - last_request[pid] >= 1):
                        self.native("visibility", target=item["target"], hidden=False)
                        last_request[pid] = now
                    if state["hidden"]:
                        all_visible = False
                        restored.discard(pid)
                    else:
                        restored.add(pid)
                    failures.pop(pid, None)
                except Exception as error:
                    all_visible = False
                    failures[pid] = str(error)
            now = time.monotonic()
            if all_visible:
                visible_since = visible_since or now
                if now - visible_since >= .6 and now - began >= (8 if late_hide_possible else .6):
                    break
            else:
                visible_since = None
            time.sleep(.2)
        else:
            if items:
                failures[-1] = "The batch did not reach stable visible-or-original-process-ended readback"
        self.receipt["cleanup"].update(unhiddenPIDs=sorted(restored), originalProcessEndedPIDs=sorted(ended),
                                        externalVisibilityIssues=failures)
        self.record("external-visibility-readback", self.scene())
        require(not failures, "Some external applications still need visibility restoration: " + str(failures), Blocked)

    def run(self):
        try:
            self.build()
            self.isolate_desktop()
            self.start_target_and_host()
            self.await_avoidance()
            if self.args.fullscreen_quit:
                self.fullscreen_quit(self.args.fullscreen_quit)
            else:
                for mode in ("appexpose", "mc"):
                    self.overview_cycle(mode)
                self.minimized_quit()
            require(self.initial_hashes == {"binary": digest(self.binary), "info": digest(self.app / "Contents/Info.plist")},
                    "The original signed candidate changed during the run")
            self.passed("original-signed-host-bytes-unchanged")
            self.receipt["status"] = "PASS"
        except Exception as error:
            self.receipt["status"] = "BLOCKED" if isinstance(error, Blocked) else "FAIL"
            self.receipt["error"] = str(error)
        finally:
            self.cleanup()
        if not self.receipt["cleanup"].get("complete") and self.receipt["status"] == "PASS":
            self.receipt["status"] = "BLOCKED"
        self.save()
        print(json.dumps({"status": self.receipt["status"], "checks": len(self.receipt["checks"]),
                          "error": self.receipt.get("error"), "cleanup": self.receipt["cleanup"],
                          "receipt": str(self.output / "receipt.json")}, ensure_ascii=False))
        return 0 if self.receipt["status"] == "PASS" else 2


def fullscreen_native_return_self_test():
    from copy import deepcopy

    def row(window, index, frame, *, fullscreen=False, active=True):
        return dict(windowID=window, index=index, identifier=f"nearpane-boundary-owned-{index}",
                    frameAppKit=frame, minimized=False, visible=True, onActiveSpace=active,
                    nativeFullscreen=fullscreen, fullscreenTransition=None)

    def event(kind, command, windows):
        return dict(kind=kind, command=command, windows=deepcopy(windows))

    identity = dict(nonce="nonce", pid=42, birth=123, bundleID=TARGET_ID, bundlePath="/fixture")
    initial = [row(30, 0, [0, 63, 1024, 674]), row(31, 1, [70, 153, 954, 514])]
    entered = [row(30, 0, [0, 63, 1024, 674], active=False),
               row(31, 1, [0, 0, 1024, 768], fullscreen=True)]
    before = dict(identity, command="enter", windows=entered, geometryMutatorsAfterInitialPlacement=0,
                  events=[event("initial-placement", "", initial), event("didEnterFullScreen", "enter", entered)])
    after = deepcopy(before)
    original = {30: [0, 31, 1024, 674], 31: [70, 101, 954, 514]}
    validate_fullscreen_quit_manifest(before, after, original, 31)
    returned = dict(deepcopy(after), command="leave", windows=deepcopy(initial),
                    events=after["events"] + [event("didExitFullScreen", "leave", initial)])
    expected = native_fullscreen_return_frames(after, returned, original)
    require(expected == original, "Native reflow must use the event, not pre-fullscreen avoidance frames")
    observations = dict(geometryMutatorsAfterInitialPlacement=0, windows=[
        dict(windowID=window, axFrame=frame, cgFrame=frame, axFullscreen=False,
             axMinimized=False, appKitMinimized=False, cgPresent=True, cgOnScreen=True)
        for window, frame in expected.items()])
    observed_frames(observations, expected)

    def rejects(call, explanation):
        try:
            call()
        except RuntimeError:
            return
        raise RuntimeError(explanation)

    changed = deepcopy(after)
    changed["windows"][0]["frameAppKit"][2] = 776
    rejects(lambda: validate_fullscreen_quit_manifest(before, changed, original, 31),
            "Quit changed the hidden sibling frame")
    changed = deepcopy(after)
    changed["windows"][1]["windowID"] = 999
    rejects(lambda: validate_fullscreen_quit_manifest(before, changed, original, 31),
            "Quit replaced the fullscreen target")
    changed = deepcopy(after)
    changed["events"] += [event("windowDidResize", "enter", deepcopy(entered))]
    changed["events"][-1]["windows"][0]["frameAppKit"][2] = 776
    rejects(lambda: validate_fullscreen_quit_manifest(before, changed, original, 31),
            "A temporary quit frame mutation cannot be hidden by the final state")
    changed = deepcopy(returned)
    changed["events"].pop()
    rejects(lambda: native_fullscreen_return_frames(after, changed, original),
            "A regular window without a native exit event cannot pass")
    changed = deepcopy(returned)
    changed["events"].append(event("didExitFullScreen", "leave", initial))
    rejects(lambda: native_fullscreen_return_frames(after, changed, original),
            "Ambiguous native exit cannot pass")
    changed = deepcopy(returned)
    changed["events"][-1]["windows"][1]["windowID"] = 999
    rejects(lambda: native_fullscreen_return_frames(after, changed, original),
            "An exit event for the wrong window cannot pass")
    changed = deepcopy(returned)
    changed["windows"][1]["frameAppKit"][0] = 100
    rejects(lambda: native_fullscreen_return_frames(after, changed, original),
            "Native exit and actual returned frames must agree")
    changed = deepcopy(returned)
    changed["geometryMutatorsAfterInitialPlacement"] = 1
    rejects(lambda: native_fullscreen_return_frames(after, changed, original),
            "A target geometry repair cannot qualify native return")
    for key in ("axFrame", "cgFrame"):
        changed = deepcopy(observations)
        changed["windows"][1][key] = [0, 101, 776, 514]
        rejects(lambda: observed_frames(changed, expected),
                key + " not matching the native returned frame cannot pass")


def self_test():
    from unittest.mock import patch
    fullscreen_native_return_self_test()
    from unittest.mock import Mock
    runner = object.__new__(Runner)
    runner.args = argparse.Namespace(build="141")
    for event_id, kind in [("stale", "performMiniaturize"), ("live", "minimizeRefused")]:
        runner.send_target_action = Mock(return_value={"command": "live", "events": [
            {"command": event_id, "kind": kind}]})
        try:
            runner.target_action("minimize-first")
        except Blocked:
            pass
        else:
            raise AssertionError("Stale or refused minimize accepted")
        assert [c.args[0] for c in runner.send_target_action.call_args_list] == ["front-first", "perform-minimize-first"]
    for sequence, retries in [(["mc"] * 5, 1), (["mc"], 0), (["appexpose"] * 5, 0),
                              (["mc", None, "mc", "mc", "mc", "mc"], 0)]:
        runner = object.__new__(Runner)
        runner.receipt = {}
        runner.target_manifest, runner.nonce = "fixture", "nonce"
        markers = iter(sequence + [None, None])
        issued = []
        def observe(action, **kw):
            if action == "exit-overview":
                issued.append(kw["mode"])
                return {"issued": True}
            marker = next(markers)
            return {"visibility": "exposed" if marker else "ordinary", "marker": marker}
        runner.native = observe
        with patch("time.sleep"):
            runner.await_ordinary(exiting="mc")
        require(issued == ["mc"] * retries, "Overview retry lost scope or repeated")
    fullscreen_cleanup_cases = 0
    for fail_during_entry in (False, True):
        runner = object.__new__(Runner)
        runner.receipt = {}
        runner.original = {}
        cleanup_calls = []
        runner.leave_owned_fullscreen = lambda: cleanup_calls.append(True)
        def enter(_):
            if fail_during_entry:
                raise Blocked("entry-observation-timeout")
            return {"windowID": 7}
        runner.fullscreen_transition = enter
        try:
            runner.fullscreen_quit("return")
        except Blocked as error:
            expected = "entry-observation-timeout" if fail_during_entry else "Fullscreen target had no recovery obligation"
            require(str(error) == expected, "Fullscreen cleanup replaced the original failure")
            require(cleanup_calls == [True], "Fullscreen failure did not run its cleanup")
            fullscreen_cleanup_cases += 1
        else:
            raise RuntimeError("A failed fullscreen precondition cannot qualify the product")
    nodes = [{"identifier": "np.quit.window-recovery." + name, "role": "AXButton", "actions": ["AXPress"],
              "enabled": True, "unobstructed": True} for name in ("keep", "retry")]
    require(recovery_buttons_visible(nodes), "The visible controls must be recognized")
    probe = recovery_tree_diagnostic({"number": 7, "bounds": [0, 0, 420, 126]}, 2,
        {"ok": False, "reason": "AXWindowAmbiguousOrChanged", "geometryWitness": "geometry", "nodes":
         [dict(nodes[0], title="unneeded", visibilityWitness={"topmostWindowMatches": True}),
          {"identifier": "unrelated", "value": "must not be retained"}]})
    require(probe["returncode"] == 2 and probe["reason"] == "AXWindowAmbiguousOrChanged"
            and probe["geometryWitness"] == "geometry" and len(probe["recoveryNodes"]) == 1
            and probe["recoveryNodes"][0]["visibilityWitness"]["topmostWindowMatches"]
            and "title" not in probe["recoveryNodes"][0], "Scoped recovery diagnostics must retain refusal and hit evidence without unrelated content")
    for invalid in (nodes[:1], nodes + nodes, [nodes[0], dict(nodes[1], enabled=False)],
                    [nodes[0], dict(nodes[1], unobstructed=False)], [dict(nodes[0], actions=[]), nodes[1]]):
        require(not recovery_buttons_visible(invalid), "Incomplete or obstructed UI cannot pass")
    with tempfile.TemporaryDirectory(prefix="nearpane-boundary-path-test-") as directory:
        root = Path(directory)
        app = root / "Nearpane.app"
        binary = app / "Contents/MacOS/NearpaneHost"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"offline host identity test")
        info = app / "Contents/Info.plist"
        info.write_bytes(b"offline bundle identity test")
        alias = root / "same-app-alias"
        alias.symlink_to(app, target_is_directory=True)
        hashes = {"binary": digest(binary), "info": digest(info)}
        identity = dict(bundleID=HOST_ID, bundlePath=str(alias),
                        executablePath=str(alias / "Contents/MacOS/NearpaneHost"), liveSignatureValid=True)
        require(original_host_matches(identity, app, hashes), "physical path alias acceptance")
        other = root / "Another.app"
        (other / "Contents/MacOS").mkdir(parents=True)
        (other / "Contents/MacOS/NearpaneHost").write_bytes(binary.read_bytes())
        (other / "Contents/Info.plist").write_bytes(info.read_bytes())
        require(not original_host_matches(dict(identity, bundlePath=str(other)), app, hashes),
                "another byte-identical bundle must not match")
        require(not original_host_matches(dict(identity, executablePath=str(other / "Contents/MacOS/NearpaneHost")), app, hashes),
                "another byte-identical executable must not match")
        require(not original_host_matches(dict(identity, liveSignatureValid=False), app, hashes),
                "unvalidated live signature must not match")
        info.write_bytes(b"changed bundle metadata")
        require(not original_host_matches(identity, app, hashes), "changed original bundle metadata rejection")
        info.write_bytes(b"offline bundle identity test")
        binary.write_bytes(b"changed executable")
        require(not original_host_matches(identity, app, hashes), "changed original executable rejection")
    require(cleanup_navigation([{"identifier": "main-nav-settings"}]) == "main-nav-settings",
            "module-page navigation must enter observed Settings first")
    require(cleanup_navigation([{"identifier": "main-nav-settings"}, {"identifier": "settings-nav-displays"}])
            == "settings-nav-displays", "settings-page navigation must enter observed Sidebar")
    require(cleanup_navigation([{"identifier": "settings-public-boundary-enabled"}]) is None,
            "existing Sidebar page needs no navigation")
    require(permission_navigation([{"identifier": "main-nav-settings"}, {"identifier": "settings-nav-permissions"}])
            == "settings-nav-permissions", "permission readback must enter observed unified Permissions")
    require(permission_navigation([{"identifier": "settings-permission-accessibility"}]) is None,
            "visible unified permission status needs no navigation")
    denied_status = {"identifier": "settings-permission-accessibility", "value": "尚未授权"}
    require(host_permission_readback([denied_status])["state"] == "notGranted", "actual Host permission denial")
    require(host_permission_readback([dict(denied_status, value="系统未允许")])["state"] == "notGranted",
            "actual system denial remains distinct from unreadable state")
    require(host_permission_readback([dict(denied_status, value="已授权")])["state"] == "granted",
            "shared Host permission service reports an existing grant")
    for nodes in ([], [dict(denied_status, value="正在等待窗口")], [denied_status, denied_status],
                  [{"identifier": "settings-permission-accessibility-action"}],
                  [dict(denied_status, value="暂时无法读取状态")],
                  [{"identifier": "settings-public-boundary-status", "value": "窗口避让需要辅助功能授权。"}]):
        require(host_permission_readback(nodes)["state"] == "unknown", "missing or ambiguous Host permission is unknown")
    for navigation, nodes in ((cleanup_navigation, [{"identifier": "main-nav-modules"}]),
                  (cleanup_navigation, [{"identifier": "main-nav-settings"}, {"identifier": "main-nav-settings"}]),
                  (permission_navigation, [{"identifier": "settings-nav-permissions"}, {"identifier": "settings-nav-permissions"}])):
        try:
            navigation(nodes)
        except Blocked:
            pass
        else:
            raise RuntimeError("Unknown or ambiguous cleanup navigation must refuse")
    identity = dict(pid=42, birth=12345)
    original = [0, 33, 1470, 923]
    applied = [0, 33, 1224, 923]
    item = dict(pid=42, launch=12345, bundle=TARGET_ID, window=99, original=original, applied=applied)
    require(journal_records(dict(format=1, windows=[item]), identity, {99})[99] == item, "journal positive control")
    rejected = 0
    for changed in (dict(item, pid=43), dict(item, launch=12346), dict(item, window=100)):
        try:
            journal_records(dict(format=1, windows=[changed]), identity, {99})
        except RuntimeError:
            rejected += 1
    require(rejected == 3, "journal ownership rejection")
    row = dict(windowID=99, axFrame=original, cgFrame=original, axFullscreen=False,
               axMinimized=False, cgPresent=True, cgOnScreen=True, appKitMinimized=False)
    observed_frames(dict(windows=[row], geometryMutatorsAfterInitialPlacement=0), {99: original})
    for changed in (dict(row, axFrame=applied), dict(row, cgFrame=applied), dict(row, axFullscreen=True)):
        try:
            observed_frames(dict(windows=[changed], geometryMutatorsAfterInitialPlacement=0), {99: original})
        except RuntimeError:
            rejected += 1
    require(rejected == 6, "actual geometry rejection")
    adjusted = dict(row, axFrame=applied, cgFrame=applied)
    sample = dict(windows=[adjusted], geometryMutatorsAfterInitialPlacement=0)
    require(current_adjustment(sample, {99: original}) == {99: applied}, "Actual adjustment missing")
    for rows in ([row], [adjusted, adjusted], [dict(adjusted, cgFrame=original)], [dict(adjusted, windowID=100)]):
        try:
            current_adjustment(dict(sample, windows=rows), {99: original})
        except RuntimeError:
            rejected += 1
    require(rejected == 10, "Current-only avoidance negative controls")
    print(json.dumps({"status": "PASS", "scope": "Offline runner predicates only; no native product qualification",
                      "fullscreenFailureCleanupCases": fullscreen_cleanup_cases, "recoveryButtonCases": 6, "negativeControls": rejected, "pathIdentityCases": 6, "navigationCases": 8, "hostPermissionCases": 9}))
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, nargs="?")
    parser.add_argument("--output", type=Path, default=ROOT / "build/public-boundary-107/native")
    parser.add_argument("--build", default="107")
    parser.add_argument("--version", default="0.0.2")
    parser.add_argument("--expected-source")
    parser.add_argument("--engineering-candidate", action="store_true",
                        help="Run the original cloud candidate as a retained Python child, bound to --expected-source; not release or Finder first-launch qualification")
    parser.add_argument("--fixture-identity", default="-", help="Signs only the new independent target; never the Host")
    parser.add_argument("--temporarily-hide-other-apps", action="store_true")
    parser.add_argument("--fullscreen-quit", choices=["return", "close-target"],
                        help="Observe normal quit during native fullscreen (legacy builds require refusal and retry)")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--plan", action="store_true", help="Print the bounded execution path without building or launching anything")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.plan:
        print(json.dumps({"host": ("Original source-bound candidate; retained Python child; no acceptance arguments" if args.engineering_candidate
                                  else "Original Developer ID candidate; normal Launch Services; no acceptance arguments"),
                          "isolation": "New private CFFIXED_USER_HOME; live writer.lock ownership",
                          "desktop": "Refuse other ordinary windows, or explicitly hide and restore exact app generations",
                          "sequence": (["actual avoidance", "native fullscreen", "normal Host quit with live target",
                                        args.fullscreen_quit] if args.fullscreen_quit else
                                       ["actual avoidance", "App Expose and Mission Control", "minimize first window",
                                        "normal Host quit", "verify current frames and minimized state without journal"])
                                      if int(args.build) >= 141 else ["actual avoidance", "native fullscreen", "quit refused with visible controls",
                                       args.fullscreen_quit, "explicit retry and empty journal"] if args.fullscreen_quit else
                                      ["two owned ordinary windows", "actual avoidance and original journal", "real App Expose",
                                       "real Mission Control", "minimize first window", "one normal Host Quit",
                                       "empty journal and original AX/CG geometry after owned deminiaturize"],
                          "failure": "No journal edit, geometry repair or force quit. Legacy builds may disable avoidance in isolated cleanup."}, indent=2))
        return 0
    if sys.platform != "darwin" or args.app is None:
        parser.error("Provide the signed candidate on native macOS, or use --plan / --self-test")
    from desktop_policy import require_isolated
    require_isolated()
    return Runner(args).run()


if __name__ == "__main__":
    raise SystemExit(main())
