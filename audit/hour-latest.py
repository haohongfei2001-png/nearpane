"""Run one hour of varied work against the fixed newest runnable Stable candidate."""
import argparse
import csv
import json
import os
from pathlib import Path
import subprocess
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument("app", type=Path)
parser.add_argument("out", type=Path)
parser.add_argument("sequence", type=int)
parser.add_argument("--seconds", type=int, default=3600)
args = parser.parse_args()
tools = Path(__file__).resolve().parent
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
if set(p.name for p in out.iterdir()) - {"candidate.json"}:
    raise RuntimeError("Native evidence directory contains earlier results")
started = time.monotonic()
deadline = started + args.seconds
flows = []
shutdown = threading.Event()
host_binary = str(args.app / "Contents/MacOS/NearpaneHost")

def sample():
    with (out / "process.csv").open("w") as stream:
        writer = csv.writer(stream)
        writer.writerow(["unix", "monotonic", "pid", "rss_KiB", "ps_cpu_percent"])
        while not shutdown.is_set():
            listing = subprocess.run(["ps", "-axo", "pid=,rss=,%cpu=,command="], capture_output=True, text=True)
            for line in listing.stdout.splitlines():
                row = line.strip().split(None, 3)
                if len(row) == 4 and (row[3] == host_binary or row[3].startswith(host_binary + " ")):
                    writer.writerow([time.time(), time.monotonic(), *row[:3]])
            stream.flush()
            shutdown.wait(15)

def scenario(name, command, env=None, budget=240):
    begin = time.monotonic()
    with (out / (name + ".log")).open("w") as log:
        try:
            status = subprocess.run(command, env={**os.environ, **(env or {})}, stdout=log, stderr=subprocess.STDOUT, timeout=budget).returncode
        except subprocess.TimeoutExpired:
            status = 124
    flows.append({"scenario": name, "exit": status, "startedOffset": begin-started, "spanSeconds": time.monotonic()-begin})
    (out/"sequence.json").write_text(json.dumps({"utcStart": time.time()-(time.monotonic()-started), "elapsed":time.monotonic()-started, "sequence":args.sequence, "flows": flows, "scope":"Scenario wall intervals include preparation and observation. Per-action and no-progress receipts determine coverage."},indent=2))
    print(name,status,round(time.monotonic()-begin,1),flush=True)
    return status

monitor = threading.Thread(target=sample, daemon=True)
monitor.start()
try:
    identity = ["--expected-source", os.environ["USAGE_SOURCE"], "--version", os.environ["USAGE_VERSION"], "--build", os.environ["USAGE_BUILD"]]
    theme = args.sequence % 4
    if theme == 0:
        if (args.sequence // 4 == 59 and os.environ["USAGE_SOURCE"] != "51ccc28d2309e53c81920c591ab7e52113d6969c"):
            scenario("deliver-by-visible-latest-label", ["python3", tools/"version-filter-removal.py"],
                     {"APP":str(args.app), "OUT":str(out/"visible-latest"), "NP_VISIBLE_LATEST_DELIVERY":"1"}, budget=190)
        elif args.sequence // 4 in (43, 44, 45):
            scenario("finder-receiver-control", ["python3", tools/"usage-009-files-filter.py"],
                     {"APP":str(args.app), "OUT":str(out/"finder-receiver-control"),
                      "NP_FINDER_RECEIVER_CONTROL":"1",
                      "NP_FINDER_REPLACED_SOURCE":"1" if args.sequence // 4 == 45 else "0"}, budget=140)
        elif (tuple(map(int, os.environ["USAGE_VERSION"].split("."))) >= (0, 0, 11)
                and args.sequence // 4 not in (18, 21, 48) and ((args.sequence // 4) % 3 == 0 or args.sequence // 4 in (13, 14))):
            scenario("archive-multi-delivery", ["python3", tools/"usage-009-files-filter.py"],
                     {"APP":str(args.app), "OUT":str(out/"multi-delivery"),
                      "NP_MULTI_DELIVERY":"1", "NP_THREE_SELECTED":"1" if args.sequence // 4 in (30, 60) else "0"}, budget=135)
        elif args.sequence // 4 in (19, 20, 21):
            scenario("pdf-preview-delivery", ["python3", tools/"usage-009-files-filter.py"],
                     {"APP": str(args.app), "OUT": str(out/"pdf-delivery"),
                      "NP_PDF_DELIVERY": "1", "NP_PDF_RENDER": "1" if args.sequence // 4 in (20, 21) else "0"}, budget=205)
        elif args.sequence // 4 in (17, 18):
            scenario("saved-file-preview", ["python3", tools/"usage-009-files-filter.py"],
                     {"APP": str(args.app), "OUT": str(out/"saved-preview"),
                      "NP_SAVED_PREVIEW":"1"}, budget=140)
        elif (args.sequence // 4) % 3 == 2 or args.sequence // 4 == 48:
            scenario("filtered-deletion", ["python3", tools/"usage-009-files-filter.py"],
                     {"APP":str(args.app), "OUT":str(out/"filtered-deletion"),
                      "NP_SIBLING_RESTORE":"1" if args.sequence // 4 in (26, 48) else "0"}, budget=180)
        file_options = ["--warehouse"]
        if (args.sequence // 4) % 2 == 0:
            file_options.append("--changed-source")
        scenario("file", ["python3", tools/"file_use.py", args.app, out/"file", *identity, *file_options], budget=330)
        if (args.sequence // 4) % 3 == 1 or args.sequence // 4 in (11, 14):
            scenario("cross-surface-undo", ["python3", tools/"usage-009-native-undo.py"],
                     {"APP":str(args.app), "OUT":str(out/"cross-surface-undo"),
                      "NP_CROSS_ONLY":"1"}, budget=100)
    elif theme == 1 and args.sequence // 4 == 66:
        scenario("music-lyrics-range-recheck", ["python3", tools/"music_use.py", args.app, out/"music", *identity, "--lyrics"],
                 {"NP_TEST_LYRIC_RANGE": "1"}, budget=330)
    elif theme == 1 and args.sequence // 4 == 61:
        scenario("remove-group-latest-then-deliver-surviving-files", ["python3", tools/"version-filter-removal.py"],
                 {"APP":str(args.app), "OUT":str(out/"group-survivors"), "NP_DISTINCT_ORIGIN":"1"}, budget=190)
        if json.loads((out/"candidate.json").read_text()).get("moduleQualification"):
            scenario("qualified-music-player-and-lyrics", ["python3", tools/"music_use.py", args.app, out/"music", *identity, "--lyrics"], budget=310)
    elif theme == 1 and args.sequence // 4 == 60 and os.environ["USAGE_SOURCE"] != "51ccc28d2309e53c81920c591ab7e52113d6969c":
        scenario("recovery-popover-to-notebook-on-updated-host", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"popover-return"), "NP_RECOVERY_SINGLE_CLICK":"1"}, budget=170)
    elif theme == 1 and args.sequence // 4 == 59:
        scenario("feedback-raw-preview-local-draft", ["bash", tools/"feedback.sh"],
                 {"APP":str(args.app), "OUT":str(out/"feedback-draft"), "NP_RAW_FEEDBACK_DRAFT":"1"}, budget=180)
    elif theme == 1 and args.sequence // 4 == 58:
        scenario("file-latest-version-after-removal", ["python3", tools/"version-filter-removal.py"],
                 {"APP":str(args.app), "OUT":str(out/"latest-revision"), "NP_LATEST_REELECTION":"1"}, budget=210)
    elif theme == 1 and args.sequence // 4 == 57:
        scenario("notebook-interrupted-reopen", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"interrupted-note"), "NP_NOTE_INTERRUPTED_REOPEN":"1"}, budget=150)
    elif theme == 1 and args.sequence // 4 == 56:
        scenario("filtered-revision-delivery", ["python3", tools/"version-filter-removal.py"],
                 {"APP":str(args.app), "OUT":str(out/"filtered-delivery"), "NP_FILTERED_DELIVERY":"1"}, budget=210)
    elif theme == 1 and args.sequence // 4 == 55:
        scenario("search-visible-file-version", ["python3", tools/"version-filter-removal.py"],
                 {"APP":str(args.app), "OUT":str(out/"version-search"), "NP_SEARCH_VISIBLE_HINT":"1"}, budget=200)
    elif theme == 1 and args.sequence // 4 == 54:
        scenario("task-filter-undo-relaunch", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"task-recovery"), "NP_TASK_RECOVERY":"1"}, budget=150)
    elif theme == 1 and args.sequence // 4 == 53:
        scenario("notebook-export-replacement", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"note-export"),
                  "NP_NOTE_EXPORT":"1", "NP_EXPORT_COLLISION":"1"}, budget=165)
    elif theme == 1 and args.sequence // 4 == 52:
        scenario("finder-trash-restore-deliver", ["python3", tools/"usage-009-files-filter.py"],
                 {"APP": str(args.app), "OUT": str(out/"finder-trash-restore"),
                  "NP_FINDER_PAIR": "1", "NP_SIBLING_RESTORE": "1", "NP_RESTORED_DRAG": "1"}, budget=320)
    elif theme == 1 and args.sequence // 4 == 51:
        scenario("file-history-four-edges", ["python3", tools/"file-history.py"],
                 {"APP": str(args.app), "OUT": str(out/"file-history")}, budget=290)
    elif theme == 1 and args.sequence // 4 in (45, 46):
        scenario("camera-cancel-return", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"camera-cancel"), "NP_CAMERA_CANCEL_RETURN":"1"}, budget=125)
    elif theme == 1 and args.sequence // 4 in (44, 47):
        scenario("accessibility-fullscreen", ["python3", tools/"usage-009-accessibility-fullscreen.py"],
                 {"APP":str(args.app), "OUT":str(out/"accessibility-fullscreen")}, budget=155)
    elif theme == 1 and args.sequence // 4 in (22, 26, 36, 50):
        scenario("display-wake-notebook", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"wake-notebook"), "NP_WAKE_NOTE": "1"},
                 budget=150)
    elif theme == 1 and args.sequence // 4 == 28:
        scenario("native-fullscreen", ["python3", tools/"usage-009-native-fullscreen.py"],
                 {"APP": str(args.app), "OUT": str(out/"fullscreen"),"NP_FS_RESUME":"1"}, budget=180)
    elif theme == 1 and args.sequence // 4 == 18:
        scenario("music", ["python3", tools/"music_use.py", args.app, out/"music", *identity, "--lyrics"], budget=330)
    elif theme == 1 and args.sequence // 4 in (15, 16, 17, 27, 35, 49):
        scenario("dual-display", ["python3", tools/"displays.py"],
                 {"APP": str(args.app), "OUT": str(out/"dual-display"),
                  "NP_SCREEN_NOTE": "1" if args.sequence // 4 in (27, 35, 49) else "0"}, budget=200)
    elif theme == 1 and args.sequence // 4 == 14 and tuple(map(int, os.environ["USAGE_VERSION"].split("."))) >= (0, 0, 11):
        scenario("retained-notebook-history", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"retained-history"), "NP_RETAINED_HISTORY":"1"}, budget=180)
    elif (theme == 1 and (args.sequence // 4) % 2 == 0
          and json.loads((out / "candidate.json").read_text())["packageType"] == "engineering candidate"):
        scenario("native-fullscreen", ["python3", tools/"usage-009-native-fullscreen.py"],
                 {"APP": str(args.app), "OUT": str(out/"fullscreen"), "NP_RIGHT_GRIP": "1"}, budget=180)
    elif (theme == 1 and json.loads((out / "candidate.json").read_text())["packageType"] == "engineering candidate"):
        scenario("physical-find", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"physical-find")}, budget=190)
    elif theme == 1:
        scenario("music", ["python3", tools/"music_use.py", args.app, out/"music", *identity, "--lyrics"],
                 {"NP_TEST_LYRIC_RANGE": "1"}, budget=330)
    elif theme == 2:
        scenario("ime", ["bash", tools/"ime.sh"], {"APP":str(args.app), "OUT":str(out/"ime")}, budget=330)
    elif theme == 3 and args.sequence // 4 == 61 and json.loads((out/"candidate.json").read_text()).get("moduleQualification"):
        scenario("screenshot-install-mode-cancel-and-return-to-notebook", ["bash", tools/"steady-use.sh"],
                 {"APP":str(args.app), "OUT":str(out/"screenshot-board"), "NP_MODULE_VISIT":"1",
                  "NP_CAPTURE_BOARD_RETURN":"1", "STEADY_SECONDS":"95"}, budget=150)
    elif theme == 3 and args.sequence // 4 == 58:
        scenario("music-panel-recovery-destination", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP":str(args.app), "OUT":str(out/"music-recovery"),
                  "NP_MODULE_RECOVERY_LINK":"1", "NP_PANEL_RECOVERY_LINK":"1"}, budget=130)
    elif theme == 3 and args.sequence // 4 == 56:
        scenario("permission-cancel-resume-editing", ["python3", tools/"usage-009-accessibility-fullscreen.py"],
                 {"APP":str(args.app), "OUT":str(out/"cancel-permission"), "NP_CANCEL_PERMISSION":"1",
                  "NP_PERMISSION_WITH_MEMO":"1","NP_PERMISSION_LONG_NOTE":"1"}, budget=205)
    elif theme == 3 and args.sequence // 4 == 55:
        scenario("permission-with-expanded-notebook", ["python3", tools/"usage-009-accessibility-fullscreen.py"],
                 {"APP":str(args.app), "OUT":str(out/"permission-return"),
                  "NP_PERMISSION_WITH_MEMO":"1","NP_PERMISSION_LONG_NOTE":"1"}, budget=180)
    elif theme == 3 and args.sequence // 4 == 53:
        scenario("music-reinstall-return", ["bash",tools/"steady-use.sh"],
                 {"APP":str(args.app), "OUT":str(out/"music-reinstall"),
                  "NP_MODULE_VISIT":"1", "NP_MUSIC_REINSTALL":"1", "STEADY_SECONDS":"75"}, budget=110)
    elif theme == 3 and args.sequence // 4 == 45:
        scenario("accessibility-fullscreen-retry", ["python3", tools/"usage-009-accessibility-fullscreen.py"],
                 {"APP": str(args.app), "OUT": str(out/"accessibility-fullscreen")}, budget=155)
    elif theme == 3 and (args.sequence // 4 == 44 or (args.sequence // 4 >= 42 and args.sequence // 4 % 8 == 2)):
        scenario("screenshot-module-install", ["bash", tools/"steady-use.sh"],
                 {"APP": str(args.app), "OUT": str(out/"screenshot-module-install"),
                  "NP_MODULE_VISIT": "1", "STEADY_SECONDS": "65"}, budget=110)
    elif theme == 3 and args.sequence // 4 == 23:
        scenario("notebook-export-replacement", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"note-export"), "NP_NOTE_EXPORT": "1",
                  "NP_EXPORT_COLLISION": "1"}, budget=150)
    elif theme == 3 and args.sequence // 4 == 21:
        scenario("notebook-export", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"note-export"),
                  "NP_NOTE_EXPORT": "1"}, budget=125)
    elif theme == 3 and args.sequence // 4 == 20:
        scenario("task-delete-recovery", ["python3", tools/"usage-009-physical-search.py"],
                 {"APP": str(args.app), "OUT": str(out/"task-recovery"),
                  "NP_TASK_RECOVERY": "1"}, budget=115)
    elif theme == 3 and ((args.sequence // 4) % 3 == 0 or args.sequence // 4 == 14):
        scenario("notebook-undo", ["python3",tools/"usage-009-native-undo.py"],
                 {"APP":str(args.app), "OUT":str(out/"notebook-undo"),
                  "NP_CROSS_ONLY":"1" if args.sequence // 4 in (12, 14) else "0"},budget=175)
    else:
        if theme == 3 and (args.sequence // 4) % 3 == 1:
            scenario("permission-return", ["python3", tools/"usage-009-physical-search.py"],
                     {"APP":str(args.app), "OUT":str(out/"permission-return"),
                      "NP_PERMISSION_RETURN":"1"}, budget=125)
        scenario("external-ui", ["bash",tools/"ui.sh"], {"APP":str(args.app),"OUT":str(out/"ui")}, budget=180)
    if theme == 3 and args.sequence // 4 == 13:
        subprocess.run(["open", str(args.app)], timeout=12, check=True)
        scenario("display-sleep-wake", ["xcrun", "swift", tools/"display-power.swift",
                 args.app, out/"display-power"], budget=120)
    subprocess.run(["open", str(args.app)],timeout=12,check=True)
    step = 0
    while time.monotonic() < deadline - 3:
        budget = min(1200, max(1,int(deadline-time.monotonic())))
        label = "interactions-" + str(step + 1)
        result = scenario(label, ["bash",tools/"steady-use.sh"], {
            "APP":str(args.app), "OUT":str(out/label), "STEADY_SECONDS":str(budget),
            "STEADY_SEED":str(args.sequence*3+step)}, budget=budget+110)
        p=out/label/"steady-summary.json"
        counts=json.loads(p.read_text()) if p.exists() else {}
        if result or not counts.get("positiveReadbacks") or (budget > 15 and not counts.get("deliveredActions")):
            raise SystemExit("No confirmed ongoing interaction; inspect the recorded state before allocating further time")
        step += 1
finally:
    shutdown.set()
    monitor.join(timeout=5)
