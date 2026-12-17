#!/usr/bin/env python3
"""Scoped, normal-UI Nearpane → Music Automation withdrawal and recovery.

Imported by signed-online-music-136.py while its authored Music fixture and
verified signed Host are still running. Never reads/writes a TCC database,
resets a service, launches another Host, or saves a whole AX tree/screenshot.
"""
import datetime
import hashlib
import json
import math
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time

HOST = "com.holdsnow.nearpane.alpha"
MUSIC = "com.apple.Music"
SETTINGS = "com.apple.systempreferences"
PERMISSION = "settings-permission-automation-" + MUSIC
LYRICS = "com.holdsnow.nearpane.lyrictile"
NATIVE_CONTROL_BLOB = "ad1688c4c56a3086c55db14e6971b55e143c31dc"
CHECKBOX = {"AXCheckBox", "AXSwitch"}


class Blocked(RuntimeError):
    pass


class NotReady(Blocked):
    """Read-only UI discovery may wait; ambiguous ownership may not."""


def require(value, message):
    if not value:
        raise RuntimeError(message)


def _labels(row):
    return {str(row.get(key, "")).strip() for key in ("AXTitle", "AXDescription", "title", "description", "value")}


def _binary(row):
    value = row.get("value")
    if value in (0, "0", False):
        return 0
    if value in (1, "1", True):
        return 1
    return None


def _frame(row):
    frame = row.get("frame", [])
    if len(frame) != 4 or not all(isinstance(x, (int, float)) and math.isfinite(x) for x in frame) or min(frame[2:]) <= 0:
        raise Blocked("A precisely observed, finite native control rectangle is required")
    return frame


def _hierarchy(rows):
    if isinstance(rows, list) and not rows:
        raise NotReady("System Settings has not exposed its window yet")
    if not isinstance(rows, list) or len(rows) >= 3000:
        raise Blocked("System Settings tree is absent or may be truncated")
    parents, stack = [], []
    for index, row in enumerate(rows):
        depth = row.get("depth")
        if not isinstance(depth, int) or depth < 0 or depth >= 24:
            raise Blocked("System Settings hierarchy exceeds the native observer's proven depth")
        while stack and rows[stack[-1]]["depth"] >= depth:
            stack.pop()
        if stack and depth != rows[stack[-1]]["depth"] + 1:
            raise Blocked("Incomplete native parent hierarchy")
        parents.append(stack[-1] if stack else None)
        stack.append(index)
    return parents


def _descendants(rows, index):
    end = index + 1
    while end < len(rows) and rows[end]["depth"] > rows[index]["depth"]:
        end += 1
    return range(index, end)


def select_music_switch(rows):
    """Prove ownership before returning a checkbox; never select by 'Music' alone.

    System Settings can expose target rows as siblings of the application row.
    In that shape we require an expanded Nearpane disclosure, stop at the next
    application/non-target row, and consider only its contiguous target rows.
    """
    parents = _hierarchy(rows)
    headers = set()
    for index, row in enumerate(rows):
        if not _labels(row).intersection({"Nearpane", "Nearpane.app"}):
            continue
        cursor = index
        while cursor is not None and rows[cursor].get("role") != "AXRow":
            cursor = parents[cursor]
        if cursor is not None:
            ancestor = parents[cursor]
            while ancestor is not None and rows[ancestor].get("role") != "AXOutline":
                ancestor = parents[ancestor]
            if ancestor is not None:
                headers.add(cursor)
    if not headers:
        raise NotReady("The Automation pane has not exposed the Nearpane entry")
    if len(headers) != 1:
        raise Blocked("Expected exactly one Nearpane application row in the Automation outline")
    header = next(iter(headers))
    branch = list(_descendants(rows, header))
    disclosures = [i for i in branch if rows[i].get("role") == "AXDisclosureTriangle"]
    disclosure = disclosures[0] if len(disclosures) == 1 else None
    candidates = []

    def target_controls(indices):
        controls = [i for i in indices if rows[i].get("role") in CHECKBOX]
        result = []
        for i in controls:
            direct = bool(_labels(rows[i]).intersection({"Music", "音乐"}))
            # A sibling static label is sufficient only in a one-checkbox row.
            labelled_row = len(controls) == 1 and any(_labels(rows[j]).intersection({"Music", "音乐"}) for j in indices)
            if (direct or labelled_row) and _binary(rows[i]) is not None:
                result.append(i)
        return result

    candidates.extend((i, "nested-under-Nearpane-row") for i in target_controls(branch))
    if not candidates and disclosure is not None and _binary(rows[disclosure]) == 1:
        siblings = [i for i, parent in enumerate(parents) if parent == parents[header] and i > header]
        for sibling in siblings:
            if rows[sibling].get("role") != "AXRow":
                break
            descendants = list(_descendants(rows, sibling))
            if any(rows[i].get("role") == "AXDisclosureTriangle" for i in descendants):
                break
            controls = [i for i in descendants if rows[i].get("role") in CHECKBOX]
            if len(controls) != 1:
                break
            candidates.extend((i, "contiguous-target-row-after-expanded-Nearpane") for i in target_controls(descendants))
    if len(candidates) > 1:
        raise Blocked("More than one Music permission target belongs to the selected Nearpane entry")
    if not candidates:
        if disclosure is not None and _binary(rows[disclosure]) == 0:
            return {"header": header, "disclosure": disclosure, "control": None, "association": "collapsed-Nearpane"}
        raise NotReady("No uniquely associated Nearpane → Music permission switch is ready")
    control, association = candidates[0]
    _frame(rows[control])
    return {"header": header, "disclosure": disclosure, "control": control, "association": association}


def exercise(host_pid, music_pid, app, output, qa, script):
    """Return PASS only after real withdrawal, product handoff and Host control.

    qa is the pinned file_ax JSON callback; script is the caller's normal Music
    AppleScript callback. The latter supplies independent state observations
    and final fixture restoration, never evidence of a Nearpane control action.
    """
    app, output = Path(app).resolve(), Path(output)
    report = {"status": "RUNNING", "schema": 1, "service": "AppleEvents Automation", "clientBundleID": HOST,
              "targetBundleID": MUSIC, "hostPID": host_pid, "musicPID": music_pid,
              "scope": "Existing Nearpane to Music grant: normal System Settings revoke/regrant, current product permission UI, actual Host controls",
              "checks": {}, "actions": [], "states": [], "musicReadbacks": [],
              "firstConsentDialogTested": False, "allPermissionsTested": False,
              "TCCDatabaseAccess": False, "securityPolicyChanged": False,
              "rawAXTreesSaved": False, "screenshotsSaved": False, "lyricTextSaved": False}
    original = None
    original_grant = False
    grant_revoked = False
    settings = None
    temporary = None
    created_output = False

    def save():
        (output / "receipt.json").write_text(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n")

    def event(kind, **values):
        report["actions"].append({"kind": kind, "uptime": round(time.monotonic(), 6), **values})
        save()

    def until(fn, message, seconds=12):
        deadline = time.monotonic() + seconds
        while True:
            try:
                value = fn()
            except NotReady:
                value = None
            if value:
                return value
            if time.monotonic() >= deadline:
                raise Blocked(message)
            time.sleep(.35)

    def same_processes():
        hosts = qa("apps", HOST)
        players = qa("apps", MUSIC)
        require(len(hosts) == 1 and hosts[0]["pid"] == host_pid and Path(hosts[0]["path"]).resolve() == app,
                "The parent's selected signed Host process changed")
        require(len(players) == 1 and players[0]["pid"] == music_pid, "The owned Music fixture process changed")

    def node(identifier):
        return qa("find", host_pid, "id", identifier)

    def navigate(identifier):
        same_processes()
        until(lambda: node(identifier), "Normal Host navigation control is unavailable: " + identifier)
        require(qa("press", host_pid, "id", identifier).get("press") == 0, "Normal Host AXPress failed: " + identifier)
        event("Host navigation AXPress", identifier=identifier)

    def permission_state():
        row = node(PERMISSION)
        labels = _labels(row)
        known = [label for label in ("已授权", "系统未允许", "尚未授权", "暂时无法读取状态", "应用未运行") if label in labels]
        return known[0] if len(known) == 1 else None

    def record_state(stage, expected):
        label = until(lambda: permission_state() == expected and expected, "Host did not report the expected Music permission state: " + expected)
        report["states"].append({"stage": stage, "identifier": PERMISSION, "label": label, "uptime": round(time.monotonic(), 6)})
        save()

    def permission_page():
        same_processes()
        qa("activate", host_pid)
        navigate("main-nav-settings")
        navigate("settings-nav-permissions")
        until(permission_state, "Current Music permission row is unavailable")

    def read_music(stage):
        text = script('tell application id "com.apple.Music" to return (player state as text) & tab & (player position as text) & tab & (persistent ID of current track as text)')
        parts = text.split("\t")
        require(len(parts) == 3 and parts[0] in ("playing", "paused") and parts[2], "Music did not confirm a stable playable fixture")
        position = float(parts[1].replace(",", "."))
        require(math.isfinite(position) and position >= 0, "Music position is invalid")
        identity = hashlib.sha256(parts[2].encode()).hexdigest()
        if original is not None:
            require(identity == original["recordingSHA256"], "Music changed recording during the permission exercise")
        return {"stage": stage, "state": parts[0], "positionSeconds": position, "recordingSHA256": identity,
                "uptime": round(time.monotonic(), 6)}

    def observe_music(stage, expected, after=None):
        def observe():
            row = read_music(stage)
            if row["state"] != expected or (after is not None and row["positionSeconds"] < after + .2):
                return None
            return row
        row = until(observe, "Music did not confirm the actual Host playback action")
        report["musicReadbacks"].append(row)
        save()
        return row

    def owned_point(pid, row, label, precise_role=False):
        frame = _frame(row)
        point = [frame[0] + frame[2] / 2, frame[1] + frame[3] / 2]
        hit = qa("rowhit", *point, label)
        native = hit.get("nativeWindow", {})
        require(hit.get("rc") == 0 and hit.get("pid") == pid and native.get("pid") == pid
                and isinstance(native.get("number"), int) and native["number"] > 0,
                "Observed native control is covered or belongs to another process")
        if precise_role:
            matching = [x for x in hit.get("ancestors", []) if x.get("role") == row.get("role")
                        and len(x.get("frame", [])) == 4
                        and all(abs(a - b) <= 1 for a, b in zip(x["frame"], frame))]
            require(len(matching) == 1 and _binary(matching[0]) == _binary(row),
                    "Checkbox/disclosure identity or state changed at the observed pointer position")
        else:
            require(any(x.get("id") == label for x in hit.get("ancestors", [])), "Pointer does not hit the exact Host control")
        return point

    def host_toggle(stage):
        same_processes()
        qa("activate", host_pid)
        card = node("nearpane-lyrics-card")
        if not card.get("frame"):
            navigate("nearpane-domain-" + LYRICS)
            card = until(lambda: node("nearpane-lyrics-card"), "Mounted music card is unavailable")
        # The card is an NSScrollView. Content and overlay controls may be AX siblings.
        # Hover only over its verified Host surface. Re-read and hit-test the
        # actual playback button independently before sending a click.
        x,y,w,h = _frame(card)
        hover = [x+w/2,y+h/2]
        hit = qa("rowhit",*hover,"nearpane-lyrics-card")
        require(hit.get("rc")==0 and hit.get("pid")==host_pid and hit.get("nativeWindow",{}).get("pid")==host_pid,
                "Music hover is outside Host")
        qa("hover", *hover)
        toggle = until(lambda: node("lyric-playback-toggle"), "Actual Host playback toggle is unavailable")
        def verified_toggle():
            current = node("lyric-playback-toggle")
            if not current or not current.get("frame"): return None
            try: return owned_point(host_pid, current, "lyric-playback-toggle")
            except Exception as error:
                if "Pointer does not hit" in str(error): return None
                raise
        point = until(verified_toggle, "Pointer does not hit the exact Host playback control")
        require(qa("click", *point).get("posted") is True, "Host playback mouse click was not posted")
        event("Host physical playback click", stage=stage, identifier="lyric-playback-toggle", frame=toggle["frame"])

    def native_tree():
        same_processes()
        apps = qa("apps", SETTINGS)
        require(len(apps) == 1 and settings is not None and apps[0] == settings, "Observed System Settings process changed")
        request = Path(temporary.name) / "request.json"
        request.write_text(json.dumps({"operation": "tree", "pid": settings["pid"], "bundlePath": settings["path"]}))
        result = subprocess.run([str(controller), str(request)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=25)
        require(result.returncode == 0, "System Settings native observation failed")
        rows = json.loads(result.stdout)
        _hierarchy(rows)
        return rows

    def settings_target():
        def observed_target():
            rows = native_tree()
            return rows, select_music_switch(rows)
        rows, selected = until(observed_target, "Normal System Settings Automation pane did not become ready")
        if selected["control"] is None:
            row = rows[selected["disclosure"]]
            point = owned_point(settings["pid"], row, "Nearpane", precise_role=True)
            require(qa("click", *point).get("posted") is True, "Nearpane disclosure did not receive a normal click")
            event("System Settings disclosure mouse click", frame=row["frame"])
            rows = until(lambda: expanded_rows(), "Nearpane Automation entry did not expand")
            selected = select_music_switch(rows)
        return rows, selected

    def expanded_rows():
        rows = native_tree()
        return rows if select_music_switch(rows)["control"] is not None else None

    def open_settings(action):
        nonlocal settings
        navigate(PERMISSION + action)
        apps = until(lambda: qa("apps", SETTINGS), "Product did not open normal System Settings")
        require(len(apps) == 1, "System Settings process identity is ambiguous")
        settings = apps[0]
        qa("activate", settings["pid"])
        return settings_target()

    def switch_to(expected_before, after, stage):
        qa("activate", settings["pid"])
        rows, selected = settings_target()
        row = rows[selected["control"]]
        require(_binary(row) == expected_before, "Automation switch is not in the expected pre-action state")
        point = owned_point(settings["pid"], row, "Music", precise_role=True)
        require(qa("click", *point).get("posted") is True, "Normal Automation checkbox click was not posted")
        def changed():
            current, target = settings_target()
            control = current[target["control"]]
            return (control, target) if _binary(control) == after else None
        control, target = until(changed, "Automation switch did not confirm the requested normal UI change")
        event("System Settings Music checkbox mouse click", stage=stage, before=expected_before, after=after,
              target="Music", client="Nearpane", frame=control["frame"], association=target["association"])

    try:
        require(not output.exists(), "Use a fresh permission evidence directory")
        output.mkdir(parents=True, mode=0o700)
        created_output = True
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        require((info.get("CFBundleIdentifier"), info.get("CFBundleShortVersionString"), str(info.get("CFBundleVersion")))
                == (HOST, "0.0.15", "136"), "Unexpected signed Host identity")
        require(info.get("NearpaneSourceState") == "clean" and info.get("NearpaneNativeAcceptanceSchema") is None,
                "Expected ordinary unmodified release Host")
        report["sourceRevision"] = info.get("NearpaneSourceRevision")
        report["hostExecutableSHA256"] = hashlib.sha256((app / "Contents/MacOS/NearpaneHost").read_bytes()).hexdigest()
        same_processes()
        temporary = tempfile.TemporaryDirectory(prefix="nearpane-136-permission-")
        source = Path(__file__).resolve().parent / "stable-maturity/native-control.m"
        content = source.read_bytes()
        actual = hashlib.sha1(b"blob " + str(len(content)).encode() + b"\0" + content).hexdigest()
        require(actual == NATIVE_CONTROL_BLOB, "Reviewed native-control source changed")
        controller = Path(temporary.name) / "native-control"
        compiled = subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "ApplicationServices",
                                   "-framework", "Carbon", str(source), "-o", str(controller)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90)
        require(compiled.returncode == 0, "Read-only native Settings observer did not compile")
        report["nativeObserverGitBlob"] = actual
        permission_page()
        initial = permission_state()
        if initial != "已授权":
            raise Blocked("An existing Nearpane-to-Music grant is required; this exercise does not reset or manufacture first consent")
        record_state("before", "已授权")
        original_grant = True
        original = read_music("before")
        report["musicReadbacks"].append(original)
        if original["state"] == "playing":
            host_toggle("baseline pause")
            observe_music("baseline paused", "paused")
        permission_page()
        rows, selected = open_settings("-settings")
        require(_binary(rows[selected["control"]]) == 1, "Nearpane Music grant is not on in normal System Settings")
        report["checks"]["existingProductAndSystemGrant"] = True
        # Mark restoration responsibility before issuing the reversible click.
        grant_revoked = True
        switch_to(1, 0, "withdraw")
        report["checks"]["normalUIWithdrawal"] = True
        permission_page()
        record_state("withdrawn", "系统未允许")
        action = node(PERMISSION + "-action")
        require("打开系统设置" in _labels(action), "The current denied-state recovery action is not the expected product control")
        report["checks"]["currentProductDeniedState"] = True
        rows, selected = open_settings("-action")
        require(_binary(rows[selected["control"]]) == 0, "Product recovery handoff did not retain the withdrawn grant")
        report["checks"]["currentProductRecoveryHandoff"] = True
        switch_to(0, 1, "regrant")
        grant_revoked = False
        report["checks"]["normalUIRegrant"] = True
        permission_page()
        record_state("restored", "已授权")
        report["checks"]["currentProductGrantedState"] = True
        paused = read_music("before recovery control")
        require(paused["state"] == "paused", "Fixture did not remain paused during the permission change")
        host_toggle("recovered play")
        observe_music("recovered playing", "playing", after=paused["positionSeconds"])
        host_toggle("recovered pause")
        observe_music("recovered paused", "paused")
        report["checks"]["actualHostPlaybackRecovered"] = True
        report["checks"]["sameRecordingAndProcesses"] = True
        report["status"] = "PASS"
    except Exception as error:
        report["status"] = "BLOCKED" if isinstance(error, Blocked) else "FAIL"
        report["failure"] = str(error)
    except BaseException:
        report["status"] = "INTERRUPTED"
        raise
    finally:
        # A failed observation must still attempt to restore the one grant this
        # exercise withdrew, through the same visible UI. No database fallback.
        if original_grant and grant_revoked and temporary is not None:
            try:
                permission_page()
                suffix = "-action" if permission_state() == "系统未允许" else "-settings"
                rows, selected = open_settings(suffix)
                if _binary(rows[selected["control"]]) == 0:
                    switch_to(0, 1, "failure cleanup regrant")
                permission_page()
                record_state("cleanup", "已授权")
                grant_revoked = False
            except Exception as error:
                report["grantRestoreFailure"] = str(error)
                report["status"] = "FAIL"
        if original is not None:
            try:
                same_processes()
                read_music("before fixture restoration")
                # This is explicit fixture cleanup, not Host-control evidence.
                position = format(original["positionSeconds"], ".6f")
                command = 'tell application id "com.apple.Music"\nset player position to ' + position
                command += '\n' + ("play" if original["state"] == "playing" else "pause") + '\nend tell'
                script(command)
                restored = observe_music("fixture restored by normal Music scripting", original["state"])
                require(abs(restored["positionSeconds"] - original["positionSeconds"]) < 2,
                        "Original fixture position was not restored")
                report["checks"]["fixturePlaybackRestored"] = True
            except Exception as error:
                report["playbackRestoreFailure"] = str(error)
                report["status"] = "FAIL"
        report["originalGrantRestored"] = original_grant and not grant_revoked
        if report["status"] == "PASS" and not report["originalGrantRestored"]:
            report.update(status="FAIL", failure="Permission restoration is not proven")
        if temporary is not None:
            temporary.cleanup()
        report["finishedAtUTC"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        if created_output:
            save()
    return report


def _self_test():
    """Authored selector fixtures only: no app, subprocess, TCC or network."""
    def row(role, depth, label="", value=None):
        result = {"role": role, "depth": depth, "AXTitle": label, "frame": [10, 20, 80, 20]}
        if value is not None:
            result["value"] = value
        return result
    outline = [row("AXWindow", 0), row("AXOutline", 1)]
    header = [row("AXRow", 2), row("AXDisclosureTriangle", 3, "Nearpane", 1)]
    music = [row("AXRow", 2), row("AXCheckBox", 3, "Music", 1)]
    chrome = [row("AXRow", 2), row("AXCheckBox", 3, "Google Chrome", 1)]
    other = [row("AXRow", 2), row("AXDisclosureTriangle", 3, "Terminal", 1)]
    assert select_music_switch(outline + header + music)["control"] == 5
    assert select_music_switch(outline + header + chrome + music + other + music)["control"] == 7
    nested = outline + [row("AXRow", 2), row("AXStaticText", 3, "Nearpane"), row("AXCheckBox", 3, "音乐", 0)]
    assert select_music_switch(nested)["control"] == 4
    collapsed = outline + [row("AXRow", 2), row("AXDisclosureTriangle", 3, "Nearpane", 0)] + other + music
    assert select_music_switch(collapsed)["control"] is None
    failures = [outline + header + other + music, outline + header + music + music,
                outline + header + music + header + music,
                outline + header + [row("AXRow", 2), row("AXCheckBox", 3, "Music", 2)],
                outline + header + [row("AXGroup", 24)]]
    for fixture in failures:
        try:
            select_music_switch(fixture)
        except Blocked:
            continue
        raise AssertionError("Unsafe or incomplete target selection was accepted")
    print(json.dumps({"status": "PASS_SELECTOR_FIXTURES_ONLY", "cases": 9, "nativeUIExecuted": False}))


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", required=True)
    parser.parse_args()
    _self_test()
