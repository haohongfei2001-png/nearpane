"""Validate the installed dot component without launching it or opening a user profile."""
from pathlib import Path
import hashlib
import json
import os
import plistlib
import struct
import subprocess

SOURCE = Path(__file__).resolve().parent / "dot-chromium"
COMPONENT = Path("Contents/Helpers/Nearpane Dot.app")
BUNDLE_ID = "com.holdsnow.nearpane.dot-chromium"
VERSION = "45.8.2"
MICROPHONE_NOTICE = "仅当你允许 dot 使用语音时，麦克风音频才会发送给 ChatGPT。"
SOURCES = ("main.cjs", "controls.cjs", "controls.html", "policy.cjs", "question-row.cjs", "board-input.cjs")
PACKAGE = b'{"main":"main.cjs","name":"nearpane-dot","version":"0.0.22"}'
LOCAL_PACKAGE = b'{"main":"main.cjs","name":"nearpane-dot-local","version":"0.0.22"}'
PREVIEW_PACKAGE = b'{"main":"main.cjs","name":"nearpane-dot-preview","version":"0.0.22"}'
PREVIEW_ID = BUNDLE_ID + ".preview"
LOCAL_ID = BUNDLE_ID + ".development"


def profile(distribution, adhoc, *, preview=False):
    # Signing alone never changes which profile is opened. The caller must
    # expressly select distribution or stable preview; ordinary development
    # remains isolated and uses an ephemeral session even if signed.
    if distribution and preview:
        raise ValueError("Conflicting dot component purposes")
    if distribution:
        if adhoc:
            raise ValueError("Unsigned distribution component")
        return BUNDLE_ID, PACKAGE
    if preview:
        if adhoc:
            raise ValueError("Unsigned preview component")
        return PREVIEW_ID, PREVIEW_PACKAGE
    return LOCAL_ID, LOCAL_PACKAGE


def verify_payload(archive, integrity, package=PACKAGE):
    # Electron ASAR is a length-prefixed JSON file table followed by raw bytes.
    # Check the exact sources, including the absence of the two fixture modes.
    data = archive.read_bytes()
    if len(data) < 16:
        raise ValueError("Truncated dot ASAR")
    size, header_size, payload_size, length = struct.unpack_from("<4I", data)
    start = 8 + header_size
    if size != 4 or payload_size + 4 != header_size or not 16 + length <= start <= len(data):
        raise ValueError("Invalid dot ASAR header")
    header = data[16:16 + length]
    if integrity != {"algorithm": "SHA256", "hash": hashlib.sha256(header).hexdigest()}:
        raise ValueError("Invalid dot ASAR integrity")
    table = json.loads(header)["files"]
    if set(table) != {*SOURCES, "package.json"}:
        raise ValueError("Unexpected dot ASAR inventory")
    for name, item in table.items():
        expected = package if name == "package.json" else (SOURCE / name).read_bytes()
        offset = int(item["offset"])
        if (offset < 0 or item.get("unpacked") or "link" in item or item["size"] != len(expected)
                or data[start + offset:start + offset + len(expected)] != expected):
            raise ValueError("Wrong dot resource: " + name)


def verify(host, *, distribution=False, preview=False):
    host = Path(host).resolve()
    flag = plistlib.loads((host / "Contents/Info.plist").read_bytes()).get("NearpaneDotChromium")
    app = host / COMPONENT
    exe = app / "Contents/MacOS/Electron"
    if flag is not True or exe.resolve() != exe or not exe.is_file() or not os.access(exe, os.X_OK):
        raise ValueError("Expected bundled and enabled Nearpane Dot")
    meta = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    display = subprocess.check_output(["/usr/bin/codesign", "-dv", "--verbose=2", app],
                                      text=True, stderr=subprocess.STDOUT)
    identifier, package = profile(distribution, "Signature=adhoc" in display.splitlines(), preview=preview)
    if meta.get("CFBundleName") != "Nearpane Dot" or meta.get("CFBundleDisplayName") != "Nearpane Dot":
        raise ValueError("Changed dot application name")
    if (meta.get("CFBundleIdentifier"), meta.get("CFBundleExecutable"), meta.get("CFBundleVersion")) != (
            identifier, "Electron", VERSION):
        raise ValueError("Unexpected dot component identity or version")
    if meta.get("NSMicrophoneUsageDescription") != MICROPHONE_NOTICE:
        raise ValueError("Missing dot microphone notice")
    engine = app / "Contents/Frameworks/Electron Framework.framework/Versions/A"
    for locale in ("en", "zh_CN", "zh_TW"):
        if not (engine / "Resources" / (locale + ".lproj") / "locale.pak").is_file():
            raise ValueError("Missing dot language " + locale)
    for bundle in (app, app / "Contents/Frameworks/Electron Helper.app"):
        entitlement = subprocess.check_output(["/usr/bin/codesign", "-d", "--entitlements", ":-", bundle],
                                              stderr=subprocess.DEVNULL)
        if plistlib.loads(entitlement).get("com.apple.security.device.audio-input") is not True:
            raise ValueError("Missing dot audio input entitlement")
    archive = app / "Contents/Resources/app.asar"
    if archive.resolve() != archive:
        raise ValueError("Linked dot payload")
    verify_payload(archive, meta["ElectronAsarIntegrity"]["Resources/app.asar"], package)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=identifier \"" + identifier + "\"", app], check=True)
    def archs(binary):
        return set(subprocess.check_output(["/usr/bin/lipo", "-archs", binary], text=True).split())
    if not archs(host / "Contents/MacOS/NearpaneHost") <= archs(exe):
        raise ValueError("dot lacks a Host architecture")
    return app
