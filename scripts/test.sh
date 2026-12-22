#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/build-paths.sh
NEARPANE_ENGINE_ARCHIVE="$(bash scripts/build-window-engine.sh)"
export NEARPANE_ENGINE_ARCHIVE
python3 scripts/prepare-domains.py
if [ "${NEARPANE_FOUNDATION_ONLY:-0}" != 1 ]; then
  python3 scripts/prepare-update-runtime.py
fi
# Native fixtures own and close their test windows; focus and layout scenarios
# may put them on screen or make them key. SwiftPM caches stay in this worktree.
# CLT 6.4 ships Testing as a framework. Its native SwiftPM engine needs the explicit
# framework/plugin paths; it builds a CLI test runner instead of signing XCTest bundles.
developer_dir="$(xcode-select -p)"
toolchain_bin="$(dirname "$(xcrun --find swiftc)")"
testing_frameworks="$developer_dir/Library/Developer/Frameworks"
testing_flags=(--disable-xctest --enable-swift-testing)
if [ -d "$testing_frameworks/Testing.framework" ]; then
  testing_flags+=(-Xswiftc -F -Xswiftc "$testing_frameworks"
    -Xlinker -F -Xlinker "$testing_frameworks"
    -Xlinker -rpath -Xlinker "$testing_frameworks"
    -Xswiftc -external-plugin-path
    -Xswiftc "$toolchain_bin/../lib/swift/host/plugins/testing#$toolchain_bin/swift-plugin-server")
fi
scratch="$build_root/native"
# Only the CLI Swift Testing host needs the AppKit tracking loop.
export NEARPANE_SWIFTPM_TEST_LOOP=1
if [ "${NEARPANE_FOUNDATION_ONLY:-0}" = 1 ]; then scratch="$build_root/native-foundation"; fi
# The package manifest reads an external domain lock; neither manifest cache
# may silently retain a source directory from the previous adaptation digest.
swift test --build-system native --manifest-cache none --disable-build-manifest-caching --disable-sandbox \
  --scratch-path "$scratch" --cache-path "$build_root/cache" --config-path "$build_root/config" \
  --security-path "$build_root/security" "${testing_flags[@]}" "$@"
