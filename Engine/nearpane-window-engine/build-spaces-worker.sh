#!/bin/bash
# Build the session-owning helper against the exact same Rust archive as the Host.
# The app packager signs it and seals its final signed bytes in Info.plist.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?destination executable}
archive=${2:?compiled product Rust static archive}
# The installed worker and signed Host derive their exact release identity from
# the same source. The runtime parent check never reads a build override.
preset="$(python3 -B scripts/r4_release_versions.py)"
read -r version build <<<"$preset"
xcrun clang -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall -Wextra -Werror \
  "-DNP_R4_RELEASE_VERSION=\"$version\"" "-DNP_R4_RELEASE_BUILD=\"$build\"" \
  -I Engine/nearpane-window-engine/include \
  Engine/nearpane-window-engine/src/spaces/worker/main.m "$archive" \
  -framework AppKit -framework QuartzCore -framework Foundation -framework ApplicationServices \
  -framework CoreGraphics -framework CoreFoundation -framework Carbon \
  -framework Security -framework ImageIO -framework ScreenCaptureKit -lc++ -o "$out"
