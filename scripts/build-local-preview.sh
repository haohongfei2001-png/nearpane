#!/bin/bash
# Private Mac preview only. Never publish, install, or modify the running app.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
name="Nearpane $version 预览版"
installed="$HOME/Applications/$name.app"
stage=$(mktemp -d "$PWD/.build/preview.XXXXXXXX")
app="$stage/$name.app"
identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application: .*\(ZB9D4T66QB\)/ {print $2;exit}')
test -n "$identity" || { echo 'Missing Nearpane signing identity' >&2; exit 1; }
# Use the engineering recipe for the development module catalog, not an update build.
bash scripts/build-app.sh debug
python3 scripts/public-release.py prepare build/debug/Nearpane.app "$stage/engineering" --identity - > "$stage/engineering.log"
mv "$stage/engineering/Nearpane.app" "$app"
res="$app/Contents/Resources"
mkdir -p "$res/DevelopmentModules"
for module in lyrics riftlet; do
    file="Nearpane-0.0.12-132-$module.zip"
    seed="$installed/Contents/Resources/DevelopmentModules/$file"
    if [[ ! -f "$seed" ]]; then seed="$HOME/Applications/Nearpane 0.0.22 预览版.app/Contents/Resources/DevelopmentModules/$file"; fi
    cp "$seed" "$res/DevelopmentModules/"
done
(
    cd "$res/DevelopmentModules"
    shasum -a 256 -c <<'PIN'
d22a88865806bdb35af149452d3555b83244037ffcc94847bf3e170675d1fc1e  Nearpane-0.0.12-132-lyrics.zip
8fa6e43931b4d9adc4cb2c35a9cf89b6b08577d2c8158a91907bb03095ffb93f  Nearpane-0.0.12-132-riftlet.zip
PIN
)
mv "$app/Contents/Helpers/Nearpane Dot.app" "$stage/engineering/old-dot"
plutil -remove NearpaneDotChromium "$app/Contents/Info.plist"
NEARPANE_SIGN_IDENTITY="$identity" python3 scripts/dot-chromium/build.py --preview "$app"
# A stable Developer ID requirement must survive a change in executable hash.
python3 - "$app" "$installed" "$name" "$stage" <<'PY'
import plistlib,sys,subprocess
from pathlib import Path
app, installed, name, stage = sys.argv[1:]
p = Path(app)/'Contents/Info.plist'
meta = plistlib.loads(p.read_bytes())
source = plistlib.loads(Path('Resources/Info.plist').read_bytes())
assert meta['NearpaneReleasePreset'] == source['CFBundleShortVersionString']
assert meta['CFBundleVersion'] == source['CFBundleVersion']
meta.update(CFBundleIdentifier='com.holdsnow.nearpane.preview020', CFBundleName=name,
            CFBundleDisplayName=name,
            LSEnvironment={'NEARPANE_DEVELOPMENT_APP':installed},
            SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False)
meta.pop('NearpaneUsageChannel',None)
p.write_bytes(plistlib.dumps(meta))
(Path(stage)/'host.plist').write_bytes(plistlib.dumps({
    'com.apple.security.device.audio-input': True, 'com.apple.security.automation.apple-events': True}))
PY
seal() {
    codesign --force --sign "$identity" --options runtime --timestamp=none "$@"
}
framework="$app/Contents/Frameworks/Sparkle.framework"
sparkle="$framework/Versions/B"
seal "$sparkle/XPCServices/Installer.xpc"
seal "$sparkle/XPCServices/Downloader.xpc"
seal "$sparkle/Autoupdate"
seal "$sparkle/Updater.app"
seal "$framework"
# Preserve the original, independently signed Saytile worker libraries.
for library in "$app"/Contents/Frameworks/*.dylib; do
    codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "ZB9D4T66QB"' "$library"
done
seal --entitlements "$stage/host.plist" "$app"
codesign --verify --strict --deep "$app"
codesign --verify -R='anchor apple generic and identifier "com.holdsnow.nearpane.preview020" and certificate leaf[subject.OU] = "ZB9D4T66QB"' "$app"
"$app/Contents/MacOS/NearpaneHost" --verify-bundled-resources
printf 'Local preview ready: %s\n' "$app"
