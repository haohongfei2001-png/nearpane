#!/bin/bash
set -euo pipefail
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || exit 77
open "$APP"
sleep 2
open "$APP"
OUT="$OUT/startup/setup" bash audit/ui.sh > "$OUT/startup.log"
NP_TEST_LYRIC_RANGE=1 python3 -B audit/music_use.py "$APP" "$OUT/music" --expected-source "$USAGE_SOURCE" --version "$USAGE_VERSION" --build "$USAGE_BUILD" --lyrics
