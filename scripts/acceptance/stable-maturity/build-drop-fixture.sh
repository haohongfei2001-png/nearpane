#!/bin/bash
# Build a local, ad-hoc signed acceptance app; never launches it.
# Usage: build-drop-fixture.sh /absolute/new/path/NearpaneDropFixture.app
set -euo pipefail

if [[ $# != 1 || "$1" != /*.app ]]; then
    printf 'Usage: build-drop-fixture.sh /absolute/new/path/NearpaneDropFixture.app\n' >&2
    exit 2
fi
fixture_app="$1"
if [[ -e "$fixture_app" ]]; then
    printf 'Output already exists: %s\n' "$fixture_app" >&2
    exit 2
fi
fixture_source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$fixture_app/Contents/MacOS"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macosx14.0 \
    "$fixture_source_dir/drop-fixture.swift" -o "$fixture_app/Contents/MacOS/drop-fixture"
cat > "$fixture_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>com.holdsnow.nearpane.acceptance.drop-fixture</string>
    <key>CFBundleName</key><string>NearpaneDropFixture</string>
    <key>CFBundleDisplayName</key><string>Nearpane Drop Fixture</string>
    <key>CFBundleExecutable</key><string>drop-fixture</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$fixture_app"
codesign --verify --deep --strict "$fixture_app"
printf '%s\n' "$fixture_app"
