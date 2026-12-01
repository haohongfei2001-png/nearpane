#!/usr/bin/env python3
"""Scoped, quiescent 103 trial cleanup; never a profile/database rollback.

  plan  /absolute/request.json /absolute/NEW-plan-directory
  apply /absolute/plan.json REVIEWED_PLAN_SHA256 /absolute/NEW-result-directory
  capture-after VERIFIED_BASELINE_TREE_SHA256 /absolute/preferences-tool /absolute/NEW-after-directory

Both commands require ALL Nearpane Hosts normally exited. Neither quits/launches
apps, replaces a lock, restores an entire generation, nor writes user data.
Output directories must be new children of this trial's private session.

Request schema (paths absolute; SHA256 values from frozen evidence):
  schema: 1
  beforeRoot, beforeTreeSHA256
  afterConfiguration, afterConfigurationSHA256
  beforePreferences, beforePreferencesSHA256
  afterPreferences, afterPreferencesSHA256
  preferencesTool
  ownedModules: {MODULE_ID: {container: PUBLIC_TREE_OR_NULL, removed: SHA256_OR_NULL}}
  ownedConfiguration: ["modules/MODULE_ID/enabled", "surfaceHidden", ...]
  ownedPreferences: {anyHost: [EXPLICIT_TEST_OWNED_KEYS], currentHost: []}

ownedModules describes AFTER, not the baseline or an inferred current state.
All allowlists default empty. Unlisted preferences (including Sparkle automatic
state), configuration, Riftlet settings/queue/media/files and Lyrics are retained.
The beforeRoot is the complete profile copy at session/profile-before/profile.
The preferences helper is compiled from public-000-preferences.swift.
Run this file from the checkout's scripts/acceptance location; its existing helper
imports are repository-relative. Do not copy this one Python file in isolation.
"""
import argparse
import contextlib
import copy
import ctypes
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import stat
import subprocess
import sys

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / "scripts/acceptance/native-spaces"), str(REPO / "scripts")]
spec = importlib.util.spec_from_file_location("cleanup_trial", REPO / "scripts/acceptance/native-spaces/private-installed-trials.py")
trial = importlib.util.module_from_spec(spec)
spec.loader.exec_module(trial)
need = trial.require
ROOT = Path("/Users/hhf/Library/Application Support/Nearpane Alpha Profiles")
SESSION = Path("/Users/hhf/Library/Caches/NearpanePublicAcceptance/final-001-6a071f0")
ACTIVE = "6ee8ee2b-fae4-456f-864c-24a6a7836517"
GENERATION = Path("generations") / ACTIVE
IDS = {"com.holdsnow.nearpane.lyrictile": "LyricTile.nearmodule",
       "com.holdsnow.nearpane.riftlet": "Riftlet.nearmodule"}
CONFIG = GENERATION / "Nearpane/host-configuration.json"
MODULES = GENERATION / "Nearpane/Modules"
SCOPES = ("anyHost", "currentHost")
TOP_FIELDS = {"edge", "preferredDisplayID", "surfaceHidden", "showsMenuBarIcon", "overviewShortcut"}


def canonical(path, directory=False):
    path = Path(path)
    need(path.is_absolute() and path == path.resolve(strict=True), "Noncanonical evidence/profile path")
    s = path.lstat()
    need(s.st_uid == os.getuid(), "Path belongs to another user")
    need(stat.S_ISDIR(s.st_mode) if directory else stat.S_ISREG(s.st_mode) and s.st_nlink == 1,
         "Expected a real directory or single-link regular file")
    return path


def evidence(path):
    path = canonical(path)
    need(SESSION in path.parents, "Evidence must remain inside the bound trial session")
    return path


def fingerprint(path):
    if not os.path.lexists(path):
        return None
    canonical(path, directory=path.is_dir())
    return trial.public_tree(path) if path.is_dir() else trial.sha(path)


def object_at(mapping, key):
    return {"present": key in mapping, "value": mapping.get(key)}


def equal(left, right):
    # Unlike Python ==, preserve bool/int and property-list value types.
    if type(left) is not type(right):
        return False
    if isinstance(left, dict):
        return left.keys() == right.keys() and all(equal(left[key], right[key]) for key in left)
    if isinstance(left, list):
        return len(left) == len(right) and all(equal(x, y) for x, y in zip(left, right))
    return left == right


def disposition(before, after, current):
    if equal(before, after):
        return "unchanged"
    if equal(current, before):
        return "alreadyBaseline"
    return "restore" if equal(current, after) else "conflictPreserved"


def module_state(root, module):
    return {"container": fingerprint(root / MODULES / "Installed" / module),
            "removed": fingerprint(root / MODULES / (module + ".removed"))}


def config_slot(config, field):
    parts = field.split("/")
    if len(parts) == 1 and parts[0] in TOP_FIELDS:
        return config, parts[0]
    need(len(parts) == 3 and parts[0] == "modules" and parts[1] in IDS
         and parts[2] in {"enabled", "pinned"}, "Unsupported configuration field: " + field)
    rows = [row for row in config["modules"] if row.get("id") == parts[1]]
    need(len(rows) == 1 and type(rows[0].get(parts[2])) is bool,
         "Module preference missing/ambiguous; preserve it for review")
    return rows[0], parts[2]


def config_value(config, field):
    return object_at(*config_slot(config, field))


def run(*args):
    return subprocess.run(list(map(str, args)), capture_output=True, text=True, timeout=60)


def snapshot(tool, output):
    result = run(tool, "snapshot", output)
    need(result.returncode == 0, "Preference snapshot refused; normally exit ALL Nearpane Hosts")
    return plistlib.loads(evidence(output).read_bytes())


def load_inputs(request):
    need(request.get("schema") == 1, "Unknown request schema")
    before = canonical(request["beforeRoot"], directory=True)
    need(before == SESSION / "profile-before/profile", "Unexpected baseline profile copy")
    need(trial.public_tree(before) == request["beforeTreeSHA256"], "Baseline copy changed")
    for key in ("afterConfiguration", "beforePreferences", "afterPreferences"):
        need(trial.sha(evidence(request[key])) == request[key + "SHA256"], "Frozen evidence changed: " + key)
    tool = canonical(request["preferencesTool"])
    modules = request.get("ownedModules", {})
    need(isinstance(modules, dict) and set(modules) <= IDS.keys(), "Only the two released modules are eligible")
    for state in modules.values():
        need(set(state) == {"container", "removed"} and all(
            value is None or isinstance(value, str) and len(value) == 64 and set(value) <= set("0123456789abcdef")
            for value in state.values()), "After module fingerprints are malformed")
    owned = request.get("ownedPreferences", {})
    need(set(owned) <= set(SCOPES) and all(isinstance(keys, list) and all(
        isinstance(key, str) and key and len(key) < 512 for key in keys) for keys in owned.values()),
        "Preferences require an explicit scope/key allowlist")
    b = json.loads((before / CONFIG).read_bytes())
    a = json.loads(evidence(request["afterConfiguration"]).read_bytes())
    for field in request.get("ownedConfiguration", []):
        config_value(b, field); config_value(a, field)
    return before, tool, b, a


@contextlib.contextmanager
def locked(before, expected=None):
    canonical(ROOT, directory=True)
    with contextlib.ExitStack() as stack:
        held = []
        for relative in (Path("writer.lock"), GENERATION / "Nearpane/Voice/.writer-lock",
                         GENERATION / "Riftlet/instance.lock", GENERATION / "WorkRect/manager.lock"):
            path = ROOT / relative
            if relative == Path("writer.lock") or os.path.lexists(before / relative) or os.path.lexists(path):
                fd = stack.enter_context(trial.free_lock(path, create=False))
                held.append((path, fd, trial.inode(path)))
        binding = {"rootInode": trial.inode(ROOT), "locks": {str(p): i for p, _, i in held}}
        need(expected is None or binding == expected, "Original profile/lock inode changed")
        need(not (ROOT / "transaction.json").exists(), "Pending profile transaction")
        canonical(ROOT / "profile-index.json")
        need((ROOT / "profile-index.json").read_bytes() == (before / "profile-index.json").read_bytes()
             and json.loads((ROOT / "profile-index.json").read_bytes())["active"] == ACTIVE,
             "Profile index/generation changed; no rollback permitted")
        marker = GENERATION / "profile.version"
        canonical(ROOT / marker); canonical(before / marker)
        need((ROOT / marker).read_bytes() == (before / marker).read_bytes() == b"Nearpane P5.3\n",
             "Profile version marker changed; no rollback permitted")
        canonical(ROOT / CONFIG)
        yield binding
        need(trial.inode(ROOT) == binding["rootInode"], "Profile root changed while locked")
        for path, fd, identity in held:
            s = os.fstat(fd)
            need(trial.inode(path) == identity == [s.st_dev, s.st_ino], "Lock inode changed while held")


def assessment(request, before, b, a, current_preferences):
    c = json.loads((ROOT / CONFIG).read_bytes())
    result = {"modules": {}, "configuration": {}, "preferences": {}}
    for module, after in request.get("ownedModules", {}).items():
        original, current = module_state(before, module), module_state(ROOT, module)
        result["modules"][module] = {"before": original, "after": after, "current": current,
                                     "action": disposition(original, after, current)}
    for field in request.get("ownedConfiguration", []):
        values = [config_value(config, field) for config in (b, a, c)]
        result["configuration"][field] = {"before": values[0], "after": values[1], "current": values[2],
                                          "action": disposition(*values)}
    bp = plistlib.loads(evidence(request["beforePreferences"]).read_bytes())
    ap = plistlib.loads(evidence(request["afterPreferences"]).read_bytes())
    for scope in SCOPES:
        result["preferences"][scope] = {}
        for key in request.get("ownedPreferences", {}).get(scope, []):
            values = [object_at(item["scopeValues"][scope], key) for item in (bp, ap, current_preferences)]
            result["preferences"][scope][key] = {"action": disposition(*values)}
    return result, c, bp, ap


def restore_path(source, destination, staging, baseline, expected):
    canonical(destination.parent, directory=True)
    need(fingerprint(source) == baseline, "Baseline path changed before staging")
    need(fingerprint(destination) == expected, "Current path changed immediately before restoration")
    # The displaced payload remains in the result directory; no recursive delete.
    need(staging.parent.stat().st_dev == destination.parent.stat().st_dev, "Atomic restore requires one filesystem")
    if source.exists():
        result = run("/usr/bin/ditto", source, staging)
        need(result.returncode == 0 and fingerprint(staging) == baseline == fingerprint(source), "Baseline staging copy failed")
        need(fingerprint(destination) == expected, "Current path changed during staging")
        rename = ctypes.CDLL(None, use_errno=True).renameatx_np
        rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        rename.restype = ctypes.c_int
        # Darwin RENAME_SWAP=2, RENAME_EXCL=4; keep the paired bundle/receipt intact.
        need(rename(-2, os.fsencode(staging), -2, os.fsencode(destination), 2 if expected is not None else 4) == 0,
             "Atomic module restore failed: " + str(ctypes.get_errno()))
    elif expected is not None:
        need(not staging.exists(), "Preserved payload destination already exists")
        os.rename(destination, staging)
    trial.fsync_dir(destination.parent)
    trial.fsync_dir(staging.parent)


def apply(plan, request, before, b, a, tool, output, journal):
    current = snapshot(tool, output / "preferences-current.plist")
    state, config, bp, ap = assessment(request, before, b, a, current)
    for section, reviewed in ((state["modules"], plan["assessment"]["modules"]),
                              (state["configuration"], plan["assessment"]["configuration"]),
                              *((state["preferences"][scope], plan["assessment"]["preferences"][scope]) for scope in SCOPES)):
        for key, item in section.items():
            if item["action"] == "restore" and reviewed[key]["action"] != "restore":
                item["action"] = "notInReviewedPlanPreserved"
    journal["assessment"] = state
    def save():
        trial.persist(output / "result.json", journal)
    save()
    for module, item in state["modules"].items():
        if item["action"] != "restore" or plan["assessment"]["modules"][module]["action"] != "restore":
            continue
        journal["pending"] = "module:" + module; save()
        need(module_state(ROOT, module) == item["after"], "Module changed before restoration")
        for name, relative in (("container", MODULES / "Installed" / module),
                               ("removed", MODULES / (module + ".removed"))):
            if item["before"][name] != item["after"][name]:
                restore_path(before / relative, ROOT / relative, output / (module + "-" + name),
                             item["before"][name], item["after"][name])
        need(module_state(ROOT, module) == item["before"], "Module restore readback failed")
        item["action"] = "restored"; journal.pop("pending"); save()
    original_config = (ROOT / CONFIG).read_bytes()
    need(equal(json.loads(original_config), config), "Configuration changed during module restoration")
    changed = False
    for field, item in state["configuration"].items():
        if item["action"] == "restore" and plan["assessment"]["configuration"][field]["action"] == "restore":
            mapping, key = config_slot(config, field)
            if item["before"]["present"]: mapping[key] = item["before"]["value"]
            else: mapping.pop(key, None)
            item["action"] = "restored"; changed = True
    if changed:
        (output / "host-configuration-displaced.json").write_bytes(original_config)
        need((ROOT / CONFIG).read_bytes() == original_config, "Configuration changed before write")
        journal["pending"] = "owned-configuration-fields"; save()
        trial.persist(ROOT / CONFIG, config)
        need(equal(json.loads((ROOT / CONFIG).read_bytes()), config), "Configuration readback failed")
        journal.pop("pending"); save()
    # Project ONLY explicitly owned, reviewed, still-C==A keys. Unknown keys never
    # enter the existing helper's B/A union, even if Sparkle changed them in trial.
    selected = {scope: {key for key, item in state["preferences"][scope].items()
        if item["action"] == "restore" and plan["assessment"]["preferences"][scope][key]["action"] == "restore"}
        for scope in SCOPES}
    if any(selected.values()):
        for label, source in (("before", bp), ("after", ap)):
            projected = copy.deepcopy(source)
            projected["scopeValues"] = {scope: {key: value for key, value in source["scopeValues"][scope].items()
                                               if key in selected[scope]} for scope in SCOPES}
            with (output / ("owned-preferences-" + label + ".plist")).open("xb") as stream:
                plistlib.dump(projected, stream)
        journal["pending"] = "owned-preference-keys"; save()
        result = run(tool, "restore", output / "owned-preferences-before.plist", output / "owned-preferences-after.plist")
        journal["preferenceReceipt"] = json.loads(result.stdout); save()
        need(result.returncode in (0, 3), "Preference helper failed; preserve result and inspect")
        journal.pop("pending")
    journal["status"] = "COMPLETE_WITH_PRESERVED_CONFLICTS" if any(
        item["action"].endswith("Preserved") for section in (state["modules"], state["configuration"], *state["preferences"].values())
        for item in section.values()) or journal.get("preferenceReceipt", {}).get("exitStatus") == 3 else "COMPLETE"
    save()


def capture_after(baseline_tree, tool, output):
    before = canonical(SESSION / "profile-before/profile", directory=True)
    before_preferences = evidence(SESSION / "profile-before/preferences-before.plist")
    need(trial.public_tree(before) == baseline_tree, "Baseline tree differs from its original verified receipt")
    with locked(before) as binding:
        snapshot(tool, output / "after-preferences.plist")  # Also requires ALL Hosts exited.
        configuration = (ROOT / CONFIG).read_bytes()
        modules = {module: module_state(ROOT, module) for module in IDS}
        (output / "after-host-configuration.json").write_bytes(configuration)
        need((ROOT / CONFIG).read_bytes() == configuration and
             {module: module_state(ROOT, module) for module in IDS} == modules, "After state changed while captured")
        request = {"schema": 1, "beforeRoot": str(before), "beforeTreeSHA256": baseline_tree,
            "beforePreferences": str(before_preferences), "beforePreferencesSHA256": trial.sha(before_preferences),
            "afterConfiguration": str(output / "after-host-configuration.json"),
            "afterConfigurationSHA256": trial.sha(output / "after-host-configuration.json"),
            "afterPreferences": str(output / "after-preferences.plist"),
            "afterPreferencesSHA256": trial.sha(output / "after-preferences.plist"),
            "preferencesTool": str(tool), "afterBinding": binding, "ownedModules": modules,
            "ownedConfiguration": ["modules/" + module + "/enabled" for module in IDS],
            "ownedPreferences": {scope: [] for scope in SCOPES}}
        trial.persist(output / "request.json", request)
    return {"status": "AFTER_CAPTURED_NO_RESTORE", "request": str(output / "request.json"),
            "sha256": trial.sha(output / "request.json")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("plan", "apply"):
        command = sub.add_parser(name)
        command.add_argument("input", type=Path)
        if name == "apply": command.add_argument("reviewed_plan_sha256")
        command.add_argument("output", type=Path)
    capture = sub.add_parser("capture-after")
    capture.add_argument("baseline_tree_sha256")
    capture.add_argument("preferences_tool", type=Path)
    capture.add_argument("output", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    output, journal = None, {"status": "INCOMPLETE"}
    try:
        canonical(SESSION, directory=True)
        need(args.output.is_absolute() and args.output.parent == args.output.parent.resolve(strict=True)
             and SESSION in args.output.parents, "New output must be inside the bound session")
        if args.command == "capture-after":
            tool = canonical(args.preferences_tool)
            args.output.mkdir(mode=0o700); output = args.output
            report = capture_after(args.baseline_tree_sha256, tool, output)
            print(json.dumps(report)); return 0
        source = evidence(args.input)
        plan = json.loads(source.read_bytes())
        if args.command == "apply":
            need(trial.sha(source) == args.reviewed_plan_sha256 and plan.get("schema") == 1
                 and plan["scriptSHA256"] == trial.sha(Path(__file__)), "Reviewed plan/script changed")
            request = plan["request"]
        else: request = plan
        before, tool, b, a = load_inputs(request)
        if args.command == "apply": need(trial.sha(tool) == plan["preferencesToolSHA256"], "Preferences helper changed")
        args.output.mkdir(mode=0o700)
        output = args.output
        with locked(before, plan["binding"] if args.command == "apply" else request.get("afterBinding")) as binding:
            if args.command == "plan":
                current = snapshot(tool, output / "preferences-current.plist")
                state, _, _, _ = assessment(request, before, b, a, current)
                trial.persist(output / "plan.json", {"schema": 1, "request": request, "binding": binding,
                    "scriptSHA256": trial.sha(Path(__file__)), "preferencesToolSHA256": trial.sha(tool), "assessment": state,
                    "scope": "Only listed module payloads/tombstones, host fields and preference keys; all user data retained"})
                report = {"status": "PLAN_ONLY", "plan": str(output / "plan.json"), "sha256": trial.sha(output / "plan.json")}
            else:
                apply(plan, request, before, b, a, tool, output, journal)
                report = {"status": journal["status"], "result": str(output / "result.json")}
        print(json.dumps(report))
    except Exception as error:
        journal["status"] = "INCOMPLETE"
        journal["error"] = str(error)
        if output is not None: trial.persist(output / "result.json", journal)
        print(json.dumps({"status": "REFUSED_OR_INCOMPLETE", "reason": str(error)}), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
