#!/bin/bash
# Isolated clean Finder receiver control for a single icon, a label and all three entries.
set -euo pipefail
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || exit 77
[[ "$(git hash-object audit/usage-009-files-filter.py)" == "714c7dfe2d5bf50572a7910c22f8960820c1238c" ]]
open "$APP"
sleep 2
open "$APP"
NP_FINDER_RECEIVER_CONTROL=1 OUT="$OUT/finder" python3 -B audit/usage-009-files-filter.py
python3 - <<'PY'
from pathlib import Path
import json, os
out=Path(os.environ["OUT"])
events=[json.loads(line) for line in (out/"finder/events.jsonl").read_text().splitlines()]
row,=[x for x in events if x["event"]=="comparison"]
(out/'receipt.json').write_text(json.dumps(row,indent=2))
assert row["finderControl"] and row["archive"]==dict(icon=True,label=True,three=True)
assert len(row["originals"])==3 and all(row["originals"].values())
PY
