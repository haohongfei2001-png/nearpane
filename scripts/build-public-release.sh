#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/build-paths.sh
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo 'The first public candidate requires an Apple silicon Mac.' >&2; exit 2; }
# Keep the public package in an isolated output. This never overwrites /Applications.
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' Resources/Info.plist)"
if [[ "${NEARPANE_PUBLIC_PRESET:-}" == spaces-r4 ]]; then
  candidate="$(python3 scripts/r4_release_versions.py)"
  read -r version build <<<"$candidate"
fi
output="${1:-$product_root/public-$version-$build}"
if (( $# )); then shift; fi
[[ ! -e "$output" ]] || { echo 'Public candidate output already exists. Choose a fresh output path.' >&2; exit 2; }
identity="${NEARPANE_PUBLIC_SIGNING_IDENTITY:--}"
bash scripts/build-app.sh release
python3 scripts/public-release.py prepare "$product_root/release/Nearpane.app" "$output" --identity "$identity" "$@"
# Notarization must precede production DMG creation. An ad-hoc CI DMG is only an engineering artifact.
if [[ "$identity" == - ]]; then
  python3 scripts/public-release.py dmg "$output" --identity -
fi
