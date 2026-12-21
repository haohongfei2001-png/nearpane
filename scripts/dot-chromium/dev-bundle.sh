#!/bin/bash
# Build a separate local macOS development candidate. No install or publication.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${NEARPANE_SIGN_IDENTITY:?Set the Developer ID Application identity for the local build}"
[[ "$(uname -m)" == arm64 ]] || { echo "The current Chromium test targets Apple silicon."; exit 1; }
export PYTHONDONTWRITEBYTECODE=1
python3 scripts/dot-chromium/build.py
destination="$(mktemp -d "$PWD/.build/dot/candidate.XXXXXXXX")"
bash scripts/build-app.sh debug --candidate-base "$destination"
host="$destination/Nearpane.app"
helper="$host/Contents/Helpers/Nearpane Dot.app"
ditto ".build/dot/live/Nearpane Dot.app" "$helper"
plutil -insert NearpaneDotChromium -bool true "$host/Contents/Info.plist"
codesign --verify --strict --deep "$helper"
# Keep the debug host identity and the existing compiled helper signatures.
codesign --force --sign - --timestamp=none "$host"
codesign --verify --strict "$host"
"$host/Contents/MacOS/NearpaneHost" --verify-bundled-resources
echo "$host"
