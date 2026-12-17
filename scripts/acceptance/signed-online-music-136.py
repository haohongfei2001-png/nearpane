#!/usr/bin/env python3
"""Real Music → signed Host → online lyrics using self-authored metadata fixtures.

The audio/cover are authored here. Catalog titles, artists and duration exercise
the integration; they are not the corresponding commercial recordings. Online
lyric bodies stay in the product's private cache and this process' memory only.
"""
import argparse
import array
import base64
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import tempfile
import time
import uuid
import wave
import zlib

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("signed_business", HERE / "signed-stable-136.py")
business = importlib.util.module_from_spec(spec)
spec.loader.exec_module(business)
require, digest = business.require, business.digest
MUSIC = "com.apple.Music"
LYRICS = "com.holdsnow.nearpane.lyrictile"
SAMPLES = [
    {"title": "有何不可", "artist": "许嵩", "album": "自定義", "durationMS": 240039,
     "expectedProvider": "netease", "simplified": True, "catalogEvidence": "iTunes US metadata; NetEase 167876 independently observed"},
    {"title": "The Less I Know The Better", "artist": "Tame Impala", "album": "Currents", "durationMS": 218880,
     "expectedProvider": None, "simplified": False, "catalogEvidence": "NetEase 33004499 metadata; default repository LRCLIB 309184 independently observed"}]


def authored_cover(path):
    size = 64
    colors = ((235, 35, 30), (25, 200, 35), (25, 35, 220), (235, 210, 35))
    raw = b"".join(b"\0" + b"".join(bytes(colors[(y >= size // 2) * 2 + (x >= size // 2)]) for x in range(size)) for y in range(size))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def authored_audio(path, milliseconds, frequency):
    rate = 8000
    motif = array.array("h", (int(200 * min(1, i / 200, (rate - i) / 200) * math.sin(2 * math.pi * frequency * i / rate)) for i in range(rate)))
    if sys.byteorder != "little":
        motif.byteswap()
    frames = round(rate * milliseconds / 1000)
    with wave.open(str(path), "wb") as output:
        output.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        block = motif.tobytes()
        for _ in range(frames // rate):
            output.writeframesraw(block)
        output.writeframesraw(block[:(frames % rate) * 2])


def lead_lines(document):
    cues = [cue for lane in document.get("lanes", []) if lane.get("kind") == "lead"
            for cue in lane.get("cues", []) if cue.get("text", "").strip()]
    return [cue["text"] for cue in sorted(cues, key=lambda value: value.get("sourceStartMS") if value.get("sourceStartMS") is not None else 2**63 - 1)]


def read_document(root, sample):
    index_path = root / "index-v1.json"
    if not index_path.is_file():
        return None
    index = json.loads(index_path.read_bytes())
    require(not index.get("bindings"), "Fresh online qualification must not use local lyric bindings")
    for key, entry in index.get("automatic", {}).items():
        name = entry.get("file", "")
        require(name.endswith(".json") and Path(name).name == name, "Unexpected cache filename")
        path = root / "Automatic" / name
        if not path.is_file() or path.is_symlink() or path.stat().st_size > 32 * 1024 * 1024:
            continue
        envelope = json.loads(path.read_bytes())
        document = envelope.get("document", {})
        recording = document.get("recording", {})
        if recording.get("title") != sample["title"] or sample["artist"] not in recording.get("artists", []):
            continue
        require(recording.get("fingerprint") == key and document.get("instrumental") is False, "Wrong recording or instrumental classification")
        source = document.get("source", {})
        require(source.get("providerID") in ("netease", "lrclib") and source.get("providerRecordID"), "Unproven online provenance")
        if sample["expectedProvider"]:
            require(source["providerID"] == sample["expectedProvider"], "Chinese sample did not exercise the added provider")
        raw = base64.b64decode(envelope["raw"]["bytes"], validate=True)
        require(hashlib.sha256(raw).hexdigest() == document["contentHash"], "Source byte hash differs from stored provenance")
        require(len(lead_lines(document)) >= 3, "No usable original lead lyric content")
        return path, document
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--expected-source", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--qa-dir", type=Path, required=True)
    parser.add_argument("--host-pid", type=int, required=True)
    parser.add_argument("--profile-root", type=Path, required=True)
    args = parser.parse_args()
    business.up.hosted()
    require((args.version, args.build) == (business.VERSION, business.BUILD), "Only frozen 0.0.15 build 136 is supported")
    require(not args.out.exists(), "Choose a new evidence directory")
    args.out.mkdir(parents=True, mode=0o700)
    scratch = Path(tempfile.mkdtemp(prefix="nearpane-136-online-", dir=os.environ["RUNNER_TEMP"])).resolve()
    app, profile = args.app.resolve(), args.profile_root.resolve()
    report = {"status": "RUNNING", "sourceRevision": args.expected_source, "version": args.version, "build": args.build,
              "scope": "Self-authored audio and cover with catalog metadata through actual Music and the unmodified signed Host",
              "commercialRecordingPlayed": False, "onlineLyricTextExported": False, "onlineLyricScreenshots": False,
              "nativeReaderEditingRequalification": False, "samples": [], "checks": {},
              "permissionScope": "Same-service Nearpane to Music Automation revoke/regrant via the observed companion; no all-TCC or first-denial claim"}
    music_pid = None
    def save():
        (args.out / "receipt.json").write_text(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    def run(command, timeout=15, input=None):
        result = subprocess.run([str(x) for x in command], input=input, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                timeout=timeout, env={k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "GITHUB_TOKEN")})
        require(result.returncode == 0, "Independent command failed: " + Path(str(command[0])).name + " (exit " + str(result.returncode) + ")")
        return result.stdout
    ax, probe, projection = scratch / "input", scratch / "probe", scratch / "projection"
    def qa(*command):
        return json.loads(run([ax, *command]))
    def node(pid, mode, key):
        return qa("find", pid, mode, key)
    def press(pid, mode, key):
        value = node(pid, mode, key)
        require(value.get("frame"), "Normal native control unavailable: " + key)
        point = business.center(value["frame"])
        hit = qa("rowhit", *point, key)
        if business.owns_point(hit, pid):
            return qa("click", *point).get("posted") is True
        # Setup navigation/normal consent can use AXPress; business text is
        # independently read from the actual NSTextView, never injected here.
        return qa("press", pid, mode, key).get("press") == 0
    def wait(fn, message, seconds=15):
        return business.up.until(fn, seconds, message)
    def consent(host_only=False):
        if music_pid and not host_only:
            for title in ("Start Listening", "开始聆听", "开始收听", "Not Now", "暂不", "以后再说"):
                if node(music_pid, "text", title).get("role") == "AXButton":
                    press(music_pid, "text", title)
        for bundle in ("com.apple.SecurityAgent", "com.apple.CoreServicesUIAgent", "com.apple.UserNotificationCenter"):
            for process in qa("apps", bundle):
                rows = qa("dump", process["pid"])
                words = " ".join(str(row.get(key, "")) for row in rows for key in ("title", "description", "value"))
                target = any(value in words for value in ('control “Music”', 'control "Music"', '控制“音乐”'))
                if host_only:
                    # Require the actual requestor and target in the same
                    # observed prompt, not two unrelated windows' combined text.
                    prompts = {str(row.get(key, "")) for row in rows for key in ("title", "description", "value")}
                    exact_prompt = any(any(client in text for client in ('“Nearpane”', '"Nearpane"'))
                                       and any(target in text for target in ('control “Music”', 'control "Music"', '控制“音乐”'))
                                       for text in prompts)
                    if not exact_prompt:
                        continue
                    require(len(rows) < 180, "Native Music consent observation may be truncated")
                    buttons = [(row, title) for row in rows if row.get("role") == "AXButton"
                               for title in ("Allow", "允许")
                               if title in {str(row.get(key, "")) for key in ("title", "description", "value")}]
                    if not buttons:
                        continue
                    require(len(buttons) == 1, "Nearpane Music consent has no unique Allow button")
                    title = buttons[0][1]
                    button = node(process["pid"], "text", title)
                    if button.get("role") != "AXButton" or not button.get("frame"):
                        continue
                    point = business.center(button["frame"])
                    hit = qa("rowhit", *point, title)
                    if not (business.owns_point(hit, process["pid"]) and any(
                        row.get("role") == "AXButton" and len(row.get("frame", [])) == 4
                        and all(abs(a - b) <= 1 for a, b in zip(row["frame"], button["frame"]))
                        and title in {str(row.get(key, "")) for key in ("title", "description", "value")}
                        for row in hit.get("ancestors", []))):
                        continue
                    require(qa("click", *point).get("posted") is True, "Normal Nearpane Music Allow click was not posted")
                    report.setdefault("normalConsentActions", []).append({"client": "com.holdsnow.nearpane.alpha",
                        "target": MUSIC, "button": title, "scope": "initial setup only", "promptProcess": process["pid"]})
                    return True
                if target and any(value in words for value in ("Nearpane", "osascript", "Terminal", "hosted-compute-agent")):
                    for title in ("Allow", "允许"):
                        if node(process["pid"], "text", title).get("role") == "AXButton":
                            press(process["pid"], "text", title)
                            report.setdefault("normalConsentActions", []).append({"target": MUSIC, "button": title})
        return False
    def establish_host_music_access():
        # A new runner has no historical Host grant. Request it through the
        # current product page before online lookup; withdrawal/regrant remains
        # the separate permission companion's evidence.
        permission_id = "settings-permission-automation-" + MUSIC
        run(["/usr/bin/open", app])
        qa("activate", args.host_pid)
        for identifier in ("main-nav-settings", "settings-nav-permissions"):
            wait(lambda: node(args.host_pid, "id", identifier), "Normal permission navigation is unavailable")
            require(press(args.host_pid, "id", identifier), "Normal permission page navigation failed")
        def state():
            row = node(args.host_pid, "id", permission_id)
            labels = {str(row.get(key, "")) for key in ("title", "description", "value")}
            known = [value for value in ("已授权", "尚未授权", "系统未允许", "暂时无法读取状态", "应用未运行") if value in labels]
            return known[0] if len(known) == 1 else None
        initial = wait(lambda: value if (value := state()) in ("已授权", "尚未授权", "系统未允许") else None,
                       "The current Host Music permission row did not become ready for the running player")
        setup = {"status": "RUNNING", "scope": "Initial grant setup; not withdrawal/regrant evidence",
                 "client": "com.holdsnow.nearpane.alpha", "target": MUSIC, "initialState": initial,
                 "authorizationActionPressed": False, "normalAllowObserved": False}
        report["initialHostMusicAuthorization"] = setup
        save()
        if initial == "尚未授权":
            action = wait(lambda: node(args.host_pid, "id", permission_id + "-action"),
                          "The current initial Music authorization action did not load")
            require(action.get("role") == "AXButton" and "允许…" in
                    {str(action.get(key, "")) for key in ("title", "description", "value")},
                    "The current initial Music authorization action is unavailable")
            require(press(args.host_pid, "id", permission_id + "-action"), "Normal initial Music authorization request failed")
            setup["authorizationActionPressed"] = True
            save()
            def granted():
                if state() == "已授权":
                    return True
                if not setup["normalAllowObserved"] and consent(host_only=True):
                    setup["normalAllowObserved"] = True
                    save()
                return False
            wait(granted, "Normal Nearpane-to-Music consent did not establish the Host grant", 25)
        elif initial != "已授权":
            raise business.install.Blocked("Initial Host Music authorization is not a fresh request or an existing grant: " + initial)
        setup.update(status="READY", finalState=state())
        require(setup["finalState"] == "已授权", "Host Music grant was not independently confirmed")
        save()
    def script(source):
        process = subprocess.Popen(["/usr/bin/osascript", "-e", source], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                   env={k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "GITHUB_TOKEN")})
        deadline = time.monotonic() + 20
        while True:
            try:
                stdout, err = process.communicate(timeout=.5)
                require(process.returncode == 0, "Normal Music scripting command failed: " + err.decode(errors="replace")[:350])
                return stdout.decode().strip()
            except subprocess.TimeoutExpired:
                consent()
                if time.monotonic() >= deadline:
                    process.kill()  # Only our blocked osascript child, never Music/Host.
                    process.communicate()
                    raise business.install.Blocked("Normal Music scripting consent did not complete")
    quote = lambda value: json.dumps(str(value), ensure_ascii=False)
    code = 1
    try:
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        require((info.get("CFBundleShortVersionString"), str(info.get("CFBundleVersion")), info.get("NearpaneSourceRevision"),
                 info.get("NearpaneSourceState"), info.get("NearpaneReleasePreset")) ==
                (args.version, args.build, args.expected_source, "clean", args.version), "Unexpected signed Host identity")
        require(info.get("NearpaneNativeAcceptanceSchema") is None and profile.is_dir(), "No product fixture or missing normal profile")
        report["host"] = {"pid": args.host_pid, "executableSHA256": digest(app / "Contents/MacOS/NearpaneHost")}
        for name, binary in (("file_ax.m", ax), ("capture_probe.m", probe)):
            source = args.qa_dir / name
            require(business.git_blob(source) == business.QA_BLOBS[name], "Pinned native helper changed")
            run(["xcrun", "clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "ApplicationServices", "-framework", "ImageIO", source, "-o", binary], 90)
        run(["xcrun", "swiftc", "-parse-as-library", HERE / "lyric-projection-observe-136.swift", "-o", projection], 90)
        hosts = qa("apps", "com.holdsnow.nearpane.alpha")
        require(len(hosts) == 1 and hosts[0]["pid"] == args.host_pid and Path(hosts[0]["path"]).resolve() == app,
                "Parent's actual signed Host is not the sole running instance")
        require(not qa("apps", MUSIC), "Music is already running; no existing playback will be changed")
        cache = profile / "Nearpane/Lyrics"
        require(not list((cache / "Automatic").glob("*.json")), "Expected fresh online cache before native metadata fixtures")
        for guide in ("product-permission-guidance-close",):
            if node(args.host_pid, "id", guide):
                press(args.host_pid, "id", guide)
        cover = scratch / "authored-cover.png"
        authored_cover(cover)
        files = []
        for index, sample in enumerate(SAMPLES):
            path = scratch / ("NP136-authored-" + str(index) + "-" + uuid.uuid4().hex[:8] + ".wav")
            authored_audio(path, sample["durationMS"], 220 + 110 * index)
            audio = path.with_suffix(".m4a")
            run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac@44100", str(path), str(audio)], 60)
            files.append(audio)
        run(["/usr/bin/open", "-a", "Music"])
        music = wait(lambda: qa("apps", MUSIC), "Real Music did not launch")
        require(len(music) == 1, "Music process identity is not unique")
        music_pid = music[0]["pid"]
        report["musicPID"] = music_pid
        consent()
        for index, sample in enumerate(SAMPLES):
            path = files[index]
            tagged = script('''tell application id "com.apple.Music"
set imported to add (POSIX file ''' + quote(path) + ''' as alias) to library playlist 1
if class of imported is list then
set t to item 1 of imported
else
set t to imported
end if
if t is missing value then error "Music import returned no track"
set tid to database ID of t
set t to first file track of library playlist 1 whose database ID is tid
set name of t to ''' + quote(sample["title"]) + '''
set artist of t to ''' + quote(sample["artist"]) + '''
set album of t to ''' + quote(sample["album"]) + '''
set artOK to false
try
set pictureBytes to read POSIX file ''' + quote(cover) + ''' as «class PNGf»
set data of artwork 1 of t to pictureBytes
set artOK to (count of artworks of t) > 0
end try
play t
return (persistent ID of t as text) & tab & (duration of t as text) & tab & (artOK as text)
end tell''').split("\t")
            require(len(tagged) == 3 and abs(float(tagged[1]) * 1000 - sample["durationMS"]) < 1000,
                    "Real Music fixture duration differs from requested metadata")
            result = {**sample, "authoredAudioSHA256": digest(path), "authoredCoverSHA256": digest(cover),
                      "musicPersistentID": tagged[0], "musicDurationMS": round(float(tagged[1]) * 1000),
                      "musicArtworkAssigned": tagged[2] == "true"}
            report["samples"].append(result)
            save()
            def current():
                text = script('tell application id "com.apple.Music" to return (player state as text) & tab & (name of current track as text) & tab & (artist of current track as text)')
                parts = text.split("\t")
                return parts if len(parts) == 3 and parts[0] in ("playing", "paused") and parts[1:] == [sample["title"], sample["artist"]] else None
            result["musicReadback"] = wait(current, "Music did not confirm the actual fixture metadata")
            if index == 0:
                establish_host_music_access()
            # Polling uses the production provider and its normal private cache.
            envelope_path, document = wait(lambda: read_document(cache, sample), "Host did not automatically obtain an online lyric document", 50)
            before_hash = digest(envelope_path)
            source = document["source"]
            result["online"] = {"provider": source["providerID"], "recordID": source["providerRecordID"],
                "contentHash": document["contentHash"], "timingLevel": document["timingLevel"],
                "cueCount": len(lead_lines(document)), "matchedRecording": document.get("matchedRecording"),
                "rawHashVerified": True}
            run(["/usr/bin/open", app])
            qa("activate", args.host_pid)
            wait(lambda: node(args.host_pid, "id", "main-nav-modules"), "Normal Host management page unavailable")
            press(args.host_pid, "id", "main-nav-modules")
            require(press(args.host_pid, "id", "module-open-" + LYRICS), "Normal lyric module entry failed")
            def reader():
                control = node(args.host_pid, "id", "lyrics-full-text")
                return control if control.get("role") == "AXTextArea" and control.get("value") else None
            display = wait(reader, "Actual native complete-lyrics reader did not present", 15)
            # All copyrighted text is confined to this anonymous pipe/memory.
            input_bytes = json.dumps({"lines": lead_lines(document), "observed": display["value"],
                                      "simplified": sample["simplified"]}, ensure_ascii=False).encode()
            result["display"] = json.loads(run([projection], input=input_bytes))
            require(result["display"]["fullTextMatches"] is True, "Actual displayed lyrics differ from the expected script projection")
            require(digest(envelope_path) == before_hash, "Reading/simplifying changed source cache bytes")
            result["sourceEnvelopeUnchanged"] = True
            result["status"] = "PASS_METADATA_ONLINE_DISPLAY"
            save()
        # Observe the real mounted card before testing its retirement. A missing
        # card both before and after quit would not prove an exit transition.
        card = node(args.host_pid, "id", "nearpane-lyrics-card")
        if not card.get("frame"):
            require(press(args.host_pid, "id", "nearpane-domain-" + LYRICS), "Native music board could not be opened")
            card = wait(lambda: node(args.host_pid, "id", "nearpane-lyrics-card"), "Native music card unavailable")
        card_point = business.center(card["frame"])
        require(business.owns_point(qa("rowhit", *card_point, "nearpane-lyrics-card"), args.host_pid), "Native music card is covered")
        qa("hover", *card_point)
        def current_card():
            values = qa("subtree", args.host_pid, "nearpane-lyrics-card")
            return any(SAMPLES[-1]["title"] in str(row.get(key, "")) for row in values
                       for key in ("title", "description", "value"))
        require(wait(current_card, "Live music card did not expose the confirmed recording"), "Current card not observed")
        report["mountedCurrentCardObserved"] = True
        artwork = next((node(args.host_pid, "text", label) for label in ("打开Apple Music", "Open Apple Music")
                        if node(args.host_pid, "text", label).get("role") == "AXButton"), None)
        if artwork and report["samples"][-1]["musicArtworkAssigned"]:
            frame = artwork.get("frame", [])
            require(len(frame) == 4 and 16 <= frame[2] <= 72 and 16 <= frame[3] <= 72,
                    "Artwork-only evidence rectangle is not bounded to its observed button")
            require(business.owns_point(qa("rowhit", *business.center(frame), "Open Apple Music"), args.host_pid),
                    "Observed artwork button is covered")
            image = args.out / "self-authored-artwork-only.png"
            run(["/usr/sbin/screencapture", "-x", "-R" + ",".join(str(round(value)) for value in frame), image])
            pixels = json.loads(run([probe, "image", image]))
            report["artwork"] = {"observedButtonFrame": frame, "pixels": pixels, "sha256": digest(image),
                                 "selfAuthoredCover": True, "lyricTextCaptured": False}
            report["artwork"]["coloredCoverRendered"] = all(pixels[key] > .12 for key in ("redFraction", "blueFraction", "greenFraction"))
        else:
            report["artwork"] = {"coloredCoverRendered": False, "reason": "No observed cover button or Music rejected cover assignment"}
        permission_source = HERE / "signed-music-permission-136.py"
        require(permission_source.is_file(), "Normal Music permission recovery companion is not installed")
        permission_spec = importlib.util.spec_from_file_location("music_permission", permission_source)
        permission = importlib.util.module_from_spec(permission_spec)
        permission_spec.loader.exec_module(permission)
        report["permissionRecovery"] = permission.exercise(host_pid=args.host_pid, music_pid=music_pid,
            app=app, output=args.out / "music-permission", qa=qa, script=script)
        save()
        require(report["permissionRecovery"].get("status") == "PASS", "Normal Music permission recovery did not qualify")
        # A normal quit of only this newly created Music process must remove the
        # old recording from the actual Host, while the standalone idle remains.
        script('tell application id "com.apple.Music" to quit')
        wait(lambda: not qa("apps", MUSIC), "Owned Music did not quit normally", 15)
        music_pid = None
        def retired():
            title_nodes = qa("subtree", args.host_pid, "nearpane-lyrics-card")
            strings = [str(row.get(key, "")) for row in title_nodes for key in ("title", "description", "value")]
            return not any(sample["title"] in value for sample in SAMPLES for value in strings)
        require(wait(retired, "Host retained an exited player's recording", 15), "Player exit did not retire the old card")
        report["checks"] = {"realMusicReadback": True, "bothAutomaticOnlineDocuments": True,
            "addedChineseSourceExercised": True, "actualSimplifiedAndEnglishReaderText": True,
            "sourceBytesUnchanged": True, "normalPlayerExitAndOldCardRetirement": True,
            "selfAuthoredCoverRendered": report["artwork"]["coloredCoverRendered"], "normalMusicPermissionRecovery": True}
        require(all(report["checks"].values()), "Metadata/lyrics passed but self-authored cover rendering is not proven")
        report["status"] = "PASS_METADATA_INTEGRATION"
        code = 0
    except Exception as error:
        report.update(status="BLOCKED" if isinstance(error, business.install.Blocked) else "FAIL", reason=str(error))
    finally:
        if music_pid:
            try:
                script('tell application id "com.apple.Music" to quit')
                wait(lambda: not qa("apps", MUSIC), "Music cleanup did not finish", 10)
            except Exception as error:
                report["cleanupIssue"] = str(error)
                report["status"] = "FAIL_CLEANUP"
                code = 1
        report["finishedAt"] = business.install.now()
        save()
        print(json.dumps({"status": report["status"], "samples": len(report["samples"]), "checks": report["checks"],
                          "onlineLyricTextExported": False}, ensure_ascii=False))
    raise SystemExit(code)


if __name__ == "__main__":
    main()
