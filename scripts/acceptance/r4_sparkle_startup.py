"""Observe the enrolled lower Host's startup, original process and management window."""

import json
import os
import re
import subprocess
import time

import r4_install_upgrade as upgrade

EXPECTED_CONTROLS = frozenset(
    (
        "main-nav-settings",
        "settings-nav-app",
        "np.update.status",
        "np.update.check",
        "np.update.install-now",
        "np.update.automatic-download",
        "np.update.daily",
    )
)


def tool_read(binary, *args):
    proc = subprocess.run([str(binary), *map(str, args)], capture_output=True, timeout=12)
    try:
        data = json.loads(proc.stdout)
    except (ValueError, UnicodeError):
        data = {}
    reason = data.get("reason")
    return (
        proc.returncode,
        data,
        reason if isinstance(reason, str) and re.fullmatch("[a-zA-Z0-9_. -]{1,96}", reason) else None,
    )


def selected_tree(data):
    nodes = data.get("nodes", [])
    return {
        "nodes": len(nodes),
        "truncated": data.get("truncated"),
        "controls": [
            {"id": n["identifier"], "role": n.get("role"), "enabled": n.get("enabled")}
            for n in nodes
            if n.get("identifier") in EXPECTED_CONTROLS
        ],
    }


def sample(session, prior):
    hosts = session.state()["hosts"]
    result = {
        "hosts": [
            {"pid": h["pid"], "canonical": h["path"] == str(upgrade.APP), "finished": h["finished"]} for h in hosts
        ]
    }
    lock = session.root / "writer.lock"
    owners = subprocess.run(["/usr/sbin/lsof", "-nP", "-t", str(lock)], capture_output=True)
    result["writerLock"] = {
        "inode": upgrade.inode(lock) if lock.is_file() else None,
        "lsof": owners.returncode,
        "holders": [int(v) for v in owners.stdout.split() if v.isdigit()],
    }
    try:
        live = session.live(prior)
        result["originalLive"] = True
    except ValueError as exc:
        live = None
        result["originalLive"] = False
        result["liveRefusal"] = str(exc)[:130] if "://" not in str(exc) else "unclassified"
    if len(hosts) != 1 or not hosts[0]["finished"] or hosts[0]["path"] != str(upgrade.APP):
        return result, live, None
    pid = hosts[0]["pid"]
    rc, raw, reason = tool_read(session.tools / "session", "inspect", pid)
    observed = raw.get("target", {})
    result["process"] = {
        "rc": rc,
        "reason": reason,
        "target": {
            k: observed.get(k)
            for k in ("pid", "birthSeconds", "birthMicros", "uid", "bundleID", "liveSignatureValid", "liveCDHash")
        },
    }
    if not (
        observed.get("pid") == pid
        and observed.get("uid") == os.getuid()
        and observed.get("bundlePath") == str(upgrade.APP)
        and observed.get("bundleID") == upgrade.HOST
        and observed.get("liveSignatureValid") is True
        and observed.get("liveCDHash") == prior["cdhash"]
    ):
        return result, live, None
    token = (pid, upgrade.HOST, upgrade.APP)
    code, perm, reason = tool_read(session.tools / "ui", *token, "preflight")
    result["uiPermissions"] = {
        "rc": code,
        "reason": reason,
        "accessibility": perm.get("accessibility"),
        "screenCapture": perm.get("screenCapture"),
    }
    code, windows, reason = tool_read(session.tools / "ui", *token, "windows")
    birth = observed["birthSeconds"] * 1_000_000 + observed["birthMicros"]
    result["windows"] = {
        "rc": code,
        "reason": reason,
        "originalBirth": windows.get("processBirth") == birth,
        "surfaces": [],
    }
    nav = None
    if code or windows.get("processBirth") != birth:
        return result, live, None
    for row in windows["windows"]:
        onscreen = bool(row.get("onScreen"))
        number = row["number"]
        trace = {"number": number, "layer": row.get("layer"), "onScreen": onscreen, "bounds": row.get("bounds")}
        if onscreen and row.get("layer") == 0 and type(number) is int:
            code, tree, reason = tool_read(session.tools / "ui", *token, "tree", number)
            trace["tree"] = {
                "rc": code,
                "reason": reason,
                "originalBirth": tree.get("processBirth") == birth,
                "originalWindow": tree.get("windowID") == number,
                **selected_tree(tree),
            }
            ids = {n["id"] for n in trace["tree"]["controls"]}
            if (
                not code
                and tree.get("processBirth") == birth
                and tree.get("windowID") == number
                and "settings-nav-app" in ids
                and "np.update.status" not in ids
            ):
                nav = (number, "settings-nav-app")
            elif (
                not code
                and tree.get("processBirth") == birth
                and tree.get("windowID") == number
                and "main-nav-settings" in ids
                and "settings-nav-app" not in ids
            ):
                nav = (number, "main-nav-settings")
        result["windows"]["surfaces"].append(trace)
    return result, live, nav


def observe(session, prior, output):
    start = time.monotonic()
    result = {
        "scope": "original-engineering-host-startup-only",
        "upgradeQualification": False,
        "lowerHost": prior["host"],
        "lowerCDHash": prior["cdhash"],
        "samples": [],
    }
    try:
        upgrade.require(not session.state()["hosts"], "Diagnostic must start with the original lower Host stopped")
        begin = subprocess.run(["/usr/bin/open", str(upgrade.APP)], capture_output=True, timeout=30)
        result["normalOpenExitCode"] = begin.returncode
        upgrade.require(begin.returncode == 0, "Original open was refused")
        reopened = False
        for offset in (0, 1, 3, 7, 13, 22, 35, 50):
            time.sleep(max(0, start + offset - time.monotonic()))
            reading, live, window = sample(session, prior)
            reading["elapsed"] = round(time.monotonic() - start, 3)
            result["samples"].append(reading)
            if live and not reopened:
                result["reopenAfterLive"] = subprocess.run(
                    ["/usr/bin/open", str(upgrade.APP)], capture_output=True, timeout=12
                ).returncode
                reopened = True
            elif window is not None and live:
                number, identifier = window
                actions = result.setdefault("navigation", {})
                if identifier not in actions:
                    rc, data, reason = tool_read(
                        session.tools / "ui", live["pid"], upgrade.HOST, upgrade.APP, "press", number, identifier
                    )
                    actions[identifier] = {
                        "rc": rc,
                        "reason": reason,
                        "window": number,
                        "issued": data.get("issued"),
                        "axError": data.get("axError"),
                    }
        reading, live, _ = sample(session, prior)
        result["closing"] = reading
        if live:
            result["normalExit"] = session.quit(prior, live)
        else:
            result["noHostAtClose"] = not session.state()["hosts"]
        result["stopped"] = not session.state()["hosts"]
    finally:
        upgrade.dump(output / "startup-readback.json", result)
