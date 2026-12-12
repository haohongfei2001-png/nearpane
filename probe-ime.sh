#!/bin/bash
# Run in a disposable macOS job. The normal patrol fixtures retain their own
# desktop captures, physical-event stream, TextEdit controls, and restart data.
set -euo pipefail
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || exit 77
: "${APP:?}" "${OUT:?}" "${USAGE_SOURCE:?}" "${USAGE_VERSION:?}" "${USAGE_BUILD:?}"
[[ "$OUT" == /* && -d "$OUT" && ! -e "$OUT/startup" && ! -e "$OUT/ime" ]] || exit 78
unset NP_MENU_MINI NP_BELOW

# Check just the four fixture inputs from 4460051b6730f92bbd6a1dcfa6bd4c0f2fd3e02e.
while read -r expected path; do
    [[ "$(git hash-object "$path")" == "$expected" ]] || { echo "Unexpected fixture $path" >&2; exit 78; }
done <<'BLOBS'
7a8adbee1945c84e71fd107229e2f246d614155b audit/ui.sh
cbf37e498ceccac9fd685eec7b0f1b3670ca6112 audit/ime.sh
a05b4647569244bbe3bb34ccca236543d236df1b audit/ime-textedit.h
f0892e1d3575bf72c8f1cebbdf3c65d7c7c4ec2a audit/native-quit.h
BLOBS
python3 - <<'PY'
import os, plistlib, re
from pathlib import Path
env = os.environ
with (Path(env["APP"])/"Contents"/"Info.plist").open("rb") as source:
    info = plistlib.load(source)
identity = info["NearpaneSourceRevision"], info["CFBundleShortVersionString"], str(info["CFBundleVersion"])
if (not re.fullmatch(r"[0-9a-f]{40}", env["USAGE_SOURCE"])
        or identity != (env["USAGE_SOURCE"], env["USAGE_VERSION"], env["USAGE_BUILD"])
        or identity[1:] != ("0.0.13", "133")):
    raise SystemExit("Not the requested 133 candidate")
print("Testing", *identity)
PY
codesign --verify --deep --strict "$APP"

# The /startup/setup suffix activates freshSearchControl(), which types a
# query and navigates away. The test must subsequently find the restore button.
open "$APP"
sleep 2
open "$APP"
OUT="$OUT/startup/setup" bash audit/ui.sh >"$OUT/setup.log" 2>&1
rc=0
OUT="$OUT/ime" bash audit/ime.sh >"$OUT/ime.log" 2>&1 || rc=$?

# The stock fixture records observations BEFORE its diagnostic second click.
# Do not infer a first-click pass from its final focus or process exit code.
python3 - "$OUT" "$rc" <<'PY'
import json, os, sys
from pathlib import Path
root, status = Path(sys.argv[1]), int(sys.argv[2])
log = root / "ime" / "ime-events.jsonl"
events = [json.loads(s) for s in log.read_text().splitlines() if s] if log.exists() else []
def rows(kind):
    return [r for r in events if r["kind"] == kind]
failures = []
def check(condition, reason):
    if not condition:
        failures.append(reason)

check(status == 0, f"IME fixture exited {status}")
check(not rows("resumeRetry"), "restore button needed a second click")
check(any(t["positiveHanControls"] > 0 and t["skippedTrials"] == 0 and
          t["original"] == t["actualRestored"] for t in rows("finish")),
      "Chinese control, complete trials or keyboard restoration missing")
controls = {t["after"] for t in rows("textEditReference") if t["mode"] == "same-window-search"
            and t["verifiedGesture"] and t["during"] == "ni hao"}
check(controls == {"nihao"}, "TextEdit did not confirm the expected native commit")
summary = {}
for index, entry in [(6, "notebook-resume-search"), (7, "notebook-search")]:
    trials = [t for t in rows("trial") if t["index"] == index]
    check(len(trials) == 1 and all(t["route"] == "same-window-search" and
          t["source"] == "com.apple.inputmethod.SCIM.ITABC" and t["physicalLetterSequence"] == "nihao"
          and t["duringSuffix"] == "ni hao" and t["afterSuffix"] in controls and
          t["issuedFinalActionAndVerifiedNavigationWhenApplicable"] for t in trials),
          f"{entry}: missing composition, return to document or matching final text")
    samples = [s for s in rows("resumeObservation") if s["index"] == index]
    check([s["sample"] for s in samples] == list(range(5)) and
          all(s["front"] and s["entry"] == entry and s["editable"] and not s["resume"]
              and s["focus"] == "notebook-search" and s["suffix"] in ("ni hao", "nihao")
              for s in samples), f"{entry}: first click did not hand off focus in all five samples")
    if samples:
        clicks = [s["id"] for s in rows("realPointer") if s["uptime"] <= samples[-1]["uptime"]]
        check(clicks and clicks[-1] == entry, f"{entry}: physical click missing")
    summary[entry] = [s["focus"] for s in samples]

check(any(r["wholeTextEqualsBeforeQuit"] and r["wholeTextEqualsLastTrial"] and
          r["newPID"] != r["previousPID"] and r["beforeLength"] == r["afterLength"] > 0
          for r in rows("reopenedComposition")), "new process did not confirm the full original document")
result = dict(source=os.environ["USAGE_SOURCE"], firstClickFocus=summary,
              reopens=rows("reopenedComposition"), failures=failures, passed=not failures)
(root / "ime-summary.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
print(json.dumps(result, ensure_ascii=False))
sys.exit(int(bool(failures)))
PY
