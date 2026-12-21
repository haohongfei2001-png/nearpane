#!/bin/bash
# Install only the standalone viewer, never the public product.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
base="$HOME/Applications"
mkdir -p "$base"
app="$base/Nearpane 统计.app"
id=com.holdsnow.nearpane.owner
if [ -e "$app" ]; then
    test ! -L "$app"
    test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = "$id"
    test "$(plutil -extract OwnerUID raw "$app/Contents/Info.plist")" = "$(id -u)"
fi
tmp="$(mktemp -d "$base/.nearpane-owner.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
out="$tmp/Owner.app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
swiftc -parse-as-library -O Owner.swift -o "$out/MacOS/Owner"
cp ../../Resources/Nearpane.icns "$out/Resources/"
cp owner-query.py summary.sql "$out/Resources/"
if [ -f wrangler.production.json ]; then
    cp wrangler.production.json "$out/Resources/"
fi
python3 - "$out/Info.plist" "$id" <<'PY'
import os,sys,plistlib
with open(sys.argv[1],"wb") as f:
    plistlib.dump(dict(CFBundleExecutable="Owner",CFBundleIdentifier=sys.argv[2],OwnerUID=os.getuid(),
        CFBundleName="Nearpane 统计",CFBundleIconFile="Nearpane.icns",CFBundlePackageType="APPL",
        CFBundleShortVersionString="0.0.19",CFBundleVersion="140",LSMinimumSystemVersion="26.0",
        NSHighResolutionCapable=True,NSQuitAlwaysKeepsWindows=False),f)
PY
chmod -R go-rwx "$tmp/Owner.app"
codesign --sign - --identifier "$id" "$tmp/Owner.app"
codesign --verify --strict --deep "$tmp/Owner.app"
if [ -e "$app" ]; then mv "$app" "$tmp/previous.app"; fi
if ! mv "$tmp/Owner.app" "$app"; then
    if [ -e "$tmp/previous.app" ]; then mv "$tmp/previous.app" "$app" || { trap - EXIT; exit 1; }; fi
    exit 1
fi
echo "$app"
