#!/usr/bin/env python3
"""Observe an already running, unmodified public Nearpane and Music, once.

Requires existing Automation/Accessibility/Screen Recording access. No launch,
playback command, click, hover, permission request, or profile write is issued.
Supply compiled public-000-ui.swift and capture-panel.swift helpers, the actual
Host PID/window, and its active profile generation. Only a NEW --out is written.
Repeat into separate directories around authorized pause/track/source changes.

The receipt binds Music metadata/artwork/clock, indexed lyric provenance, AX line
hashes, and a native PNG of the specified Host window. Indexed sources are not
proof of the Host's in-memory selection; its selection generation is not exposed.
Exit 0 means observations completed, NEVER a visual/semantic or release PASS.
"""
import argparse
import base64
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import time
import zipfile

TARGETS = frozenset({('0.0.1', 103), ('0.0.1', 104), ('0.0.1', 105), ('0.0.2', 107)})
TEAM = 'ZB9D4T66QB'
LYRICS = 'com.holdsnow.nearpane.lyrictile'
LYRICS_BUNDLE = 'com.holdsnow.nearpane.module.lyrics'

MUSIC = '''if application id "com.apple.Music" is not running then error "Music is not running"
tell application id "com.apple.Music"
    set t to current track
    set sep to ASCII character 31
    return (player state as text) & sep & (player position as text) & sep & (persistent ID of t as text) & sep & (name of t as text) & sep & (artist of t as text) & sep & (album of t as text) & sep & (duration of t as text)
end tell'''
ARTWORK = '''on run argv
if application id "com.apple.Music" is not running then error "Music is not running"
tell application id "com.apple.Music"
    set t to current track
    if (persistent ID of t as text) is not (item 1 of argv) then error "Track changed"
    if (count of artworks of t) is 0 then return "missing"
    set imageBytes to raw data of artwork 1 of t
end tell
set outputFile to open for access (POSIX file (item 2 of argv)) with write permission
try
    write imageBytes to outputFile
    close access outputFile
on error messageText number errorNumber
    try
        close access outputFile
    end try
    error messageText number errorNumber
end try
return "saved"
end run'''


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def file_sha(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest()


def validate_package_identity(info, version, build, revision):
    need((version, build) in TARGETS, 'Unreviewed public version/build pair')
    need(info['CFBundleIdentifier'] == 'com.holdsnow.nearpane.alpha' and info['CFBundleShortVersionString'] == version
         and str(info['CFBundleVersion']) == str(build), f'Expected public Nearpane {version} ({build})')
    need(info.get('NearpaneSourceRevision') == revision and info.get('NearpaneSourceState') == 'clean',
         'Public packaged source identity mismatch')
    need(info['CFBundleExecutable'] == 'NearpaneHost', 'Unexpected public executable')


def read_json(path, limit=4 * 1024 * 1024):
    need(path.resolve() == path, 'Profile input must not be a symlink')
    with path.open('rb') as stream:
        data = stream.read(limit + 1)
    need(len(data) <= limit, 'Evidence input exceeds its size bound')
    return json.loads(data), sha(data)


def run(args, timeout=20):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    need(result.returncode == 0, result.stderr.strip()[:500] or 'Command failed: ' + Path(args[0]).name)
    return result.stdout


def installed_lyric_resources(app, profile, generation_id, version, build):
    """Bind the one installed module to its Host-sealed official archive.

    Public packaging moves MediaRemote out of the Host into LyricTile. Never
    search another profile, use an unpacked staging bundle, or add a Host copy.
    Framework entry-point symlinks are normal, but must resolve inside this
    module and to exact regular-file bytes in the authenticated bundled ZIP.
    """
    need(re.fullmatch(r'[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}', generation_id),
         'Expected exact active profile generation UUID')
    active, _ = read_json(profile / 'profile-index.json')
    need(active.get('format') == 1 and active.get('active') == generation_id,
         'Active profile generation changed')
    generation = profile / 'generations' / generation_id
    need(generation.is_dir() and generation.resolve() == generation, 'Unexpected generation directory')
    requirement = ('anchor apple generic and identifier "{}" and '
                   'certificate leaf[subject.OU] = "' + TEAM + '" and '
                   'certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict',
         '-R=' + requirement.format('com.holdsnow.nearpane.alpha'), str(app)], timeout=45)
    catalog, catalog_sha = read_json(app / 'Contents/Resources/OfficialModules.json')
    need(catalog.get('format') == 1 and catalog.get('hostBuild') == build,
         'Official module catalog differs from the selected Host build')
    matches = [item for item in catalog.get('modules', []) if item.get('id') == LYRICS]
    need(len(matches) == 1, 'Expected one official music module')
    item = matches[0]
    need(item.get('bundleIdentifier') == LYRICS_BUNDLE and item.get('bundleName') == 'LyricTile.nearmodule'
         and item.get('version') == version and item.get('teamID') == TEAM and item.get('preinstalled') is True
         and isinstance(item.get('minimumHostBuild'), int) and isinstance(item.get('maximumHostBuild'), int)
         and item['minimumHostBuild'] <= build <= item['maximumHostBuild'],
         'Official music module identity or Host compatibility differs')
    archive_name = item.get('archiveName', '')
    need(isinstance(archive_name, str) and archive_name.endswith('.zip') and
         '/' not in archive_name and '\\' not in archive_name and
         re.fullmatch('[0-9a-f]{64}', item.get('sha256', '')) and
         isinstance(item.get('byteCount'), int) and 0 < item['byteCount'] <= 128 * 1024 * 1024,
         'Invalid official music archive pin')
    modules = generation / 'Nearpane/Modules'
    removed = modules / (LYRICS + '.removed')
    need(not removed.exists() and not removed.is_symlink(), 'Music module is marked removed')
    container = modules / 'Installed' / LYRICS
    module = container / item['bundleName']
    need(module.is_dir() and module.resolve() == module, 'Installed music module path is not canonical')
    receipt, receipt_sha = read_json(container / 'install-receipt.json')
    need(receipt.get('format') == 1 and receipt.get('id') == LYRICS and
         receipt.get('archiveSHA256') == item['sha256'] and receipt.get('version') == item['version'],
         'Installed music receipt differs from the signed catalog')
    info_path = module / 'Contents/Info.plist'
    need(info_path.resolve() == info_path and info_path.is_file() and info_path.stat().st_size <= 64 * 1024,
         'Invalid installed music manifest path')
    info_bytes = info_path.read_bytes()
    info = plistlib.loads(info_bytes)
    need(info.get('CFBundleIdentifier') == LYRICS_BUNDLE and info.get('NearpaneModuleID') == LYRICS
         and info.get('CFBundleShortVersionString') == item['version']
         and info.get('NearpaneMinimumHostBuild') == item['minimumHostBuild']
         and info.get('NearpaneMaximumHostBuild') == item['maximumHostBuild'],
         'Installed music manifest differs from the signed catalog')
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict',
         '-R=' + requirement.format(LYRICS_BUNDLE), str(module)], timeout=45)
    archive = app / 'Contents/Resources/BundledModules' / archive_name
    need(archive.resolve() == archive and archive.is_file() and archive.stat().st_size == item['byteCount']
         and file_sha(archive) == item['sha256'], 'Bundled music archive differs from the signed catalog')
    media = module / 'Contents/Resources/MediaRemote'
    need(media.is_dir() and media.resolve() == media, 'Installed MediaRemote directory is not canonical')
    resources = {}
    with zipfile.ZipFile(archive) as packed:
        entries = packed.infolist()
        for path in [info_path, *(media / name for name in
                     ('mediaremote-adapter.pl', 'MediaRemoteAdapter.framework/MediaRemoteAdapter', 'SOURCE.json'))]:
            resolved = path.resolve()
            need(resolved.is_relative_to(module) and resolved.is_file(), 'Music resource escapes the installed module')
            relative = str(resolved.relative_to(module))
            name = item['bundleName'] + '/' + relative
            found = [entry for entry in entries if entry.filename == name]
            need(len(found) == 1 and stat.S_ISREG(found[0].external_attr >> 16)
                 and 0 < found[0].file_size <= 16 * 1024 * 1024,
                 'Music archive resource must be one bounded regular file')
            expected = sha(packed.read(found[0]))
            need(file_sha(resolved) == expected, 'Installed music resource differs from the Host-sealed archive')
            resources[str(path.relative_to(module))] = dict(resolvedRelativePath=relative, sha256=expected)
    return dict(layout='official-installed-lyrics-module', generation=generation_id, modulePath=str(module),
                mediaRemoteDirectory=str(media), catalogSHA256=catalog_sha, installReceiptSHA256=receipt_sha,
                moduleInfoSHA256=sha(info_bytes), archiveSHA256=item['sha256'], resources=resources,
                signature='HOST_AND_MODULE_DEVELOPER_ID_DEEP_STRICT')


def music():
    pids = run(['/usr/bin/pgrep', '-u', str(os.getuid()), '-x', 'Music']).split()
    need(len(pids) == 1, 'Expected one already running, current-user Music process')
    started = run(['/bin/ps', '-p', pids[0], '-o', 'lstart=']).strip()
    begin = time.monotonic()
    fields = run(['/usr/bin/osascript', '-e', MUSIC]).rstrip('\n').split(chr(31))
    need(len(fields) == 7, 'Unexpected Music metadata format')
    state, position, track, title, artist, album, duration = fields
    position, duration = float(position), float(duration)
    need(track and math.isfinite(position) and position >= 0 and math.isfinite(duration), 'Invalid Music identity or clock')
    return dict(pid=int(pids[0]), processStart=started, state=state, positionSeconds=position,
                persistentID=track, title=title, artist=artist, album=album, durationSeconds=duration,
                readBeginMonotonic=begin, readEndMonotonic=time.monotonic(), observedAtUnix=time.time())


def panel_observation(tree, pid, window, birth):
    need(tree.get('ok') and not tree.get('truncated') and tree.get('pid') == pid
         and tree.get('windowID') == window and tree.get('processBirth') == birth, 'Host/window identity changed')
    # The existing Host scroll area owns the actual whole-card frame. Older
    # builds also expose the inner lyric-panel group; retain that fallback.
    cards = [node for node in tree['nodes'] if node.get('identifier') == 'nearpane-lyrics-card'
             and node.get('role') == 'AXScrollArea']
    panels = cards or [node for node in tree['nodes'] if node.get('identifier') == 'lyric-panel']
    need(len(panels) == 1, 'Expected one actual lyric panel in the specified window')
    window_bounds, panel_bounds = tree.get('bounds'), panels[0].get('bounds')
    for bounds in (window_bounds, panel_bounds):
        need(isinstance(bounds, list) and len(bounds) == 4
             and all(isinstance(value, (int, float)) and math.isfinite(value) for value in bounds)
             and bounds[2] > 0 and bounds[3] > 0, 'Actual lyric/window bounds unavailable')
    need(panel_bounds[0] >= window_bounds[0] - 0.75 and panel_bounds[1] >= window_bounds[1] - 0.75
         and panel_bounds[0] + panel_bounds[2] <= window_bounds[0] + window_bounds[2] + 0.75
         and panel_bounds[1] + panel_bounds[3] <= window_bounds[1] + window_bounds[3] + 0.75,
         'Actual lyric card lies outside the specified Host window')
    included, labels = {panels[0]['index']}, []
    for node in tree['nodes']:
        if node.get('parent') in included:
            included.add(node['index'])
        if node['index'] in included and node.get('role') == 'AXStaticText' and node.get('description'):
            labels.append(node['description'])
    return dict(windowID=window, bounds=window_bounds, panelBounds=panel_bounds,
                panelIdentifier=panels[0]['identifier'], panelRole=panels[0].get('role'),
                axTextSHA256=[sha(label.encode()) for label in labels],
                possibleAXTextTruncation=any(len(label) >= 256 for label in labels),
                interludeLabelPresent=any(label.strip() in ('间奏', 'Interlude', 'Instrumental') for label in labels),
                sampledAtMonotonic=time.monotonic())


def line_clock(document, advance, before, after, displays):
    """Conservative comparison for simple line lyrics; does not infer browsing state."""
    lanes = [lane for lane in document['lanes'] if lane['kind'] == 'lead']
    timing = document['sourceTiming']
    if document['timingLevel'] != 'line' or len(lanes) != 1 or timing['interpretation'] == 'unresolved':
        return dict(status='NOT_EVALUATED', reason='Requires one lead lane with resolved line timing')
    cues = [cue for cue in lanes[0]['cues'] if cue['text'].strip()]
    if not cues or any(not isinstance(cue.get('sourceStartMS'), int) for cue in cues):
        return dict(status='NOT_EVALUATED', reason='Missing timed readable lead cues')
    cues.sort(key=lambda cue: cue['sourceStartMS'])
    if any(left['sourceStartMS'] >= right['sourceStartMS'] or
           (left.get('sourceEndMS') is not None and left['sourceEndMS'] > right['sourceStartMS'])
           for left, right in zip(cues, cues[1:])):
        return dict(status='NOT_EVALUATED', reason='Overlapping or simultaneous lead cues')
    if before['state'] != after['state'] or before['state'] not in ('playing', 'paused'):
        return dict(status='NOT_EVALUATED', reason='Playback state changed or is not playing/paused')
    delta = after['positionSeconds'] - before['positionSeconds']
    elapsed = after['readEndMonotonic'] - before['readBeginMonotonic']
    if delta < -0.2 or delta > elapsed + 0.5 or (before['state'] == 'paused' and abs(delta) > 0.2):
        return dict(status='NOT_EVALUATED', reason='Clock discontinuity during observation')
    total = advance + ((timing.get('sourceAdvanceMS') or 0) if timing['interpretation'] == 'normalizedKnownFormat' else 0)

    def expected(sample):
        eligible = [cue for cue in cues if cue['sourceStartMS'] <= sample['positionSeconds'] * 1000 + total]
        cue = eligible[-1] if eligible else cues[0]  # Product holds the last line and previews the first.
        return dict(id=cue['id'], startMS=cue['sourceStartMS'], textSHA256=sha(cue['text'].encode()))

    first, last = expected(before), expected(after)
    stable = first == last and not any(display['possibleAXTextTruncation'] for display in displays)
    return dict(status='COMPARED' if stable else 'NOT_EVALUATED', totalAdvanceMS=total,
                expectedBefore=first, expectedAfter=last, stableCueAcrossRead=stable,
                expectedTextInBothAXSamples=all(first['textSHA256'] in display['axTextSHA256'] for display in displays) if stable else None,
                limitation='AX/source-clock comparison only; native pixels, source correctness and manual lyric browsing require review')


def indexed_sources(lyrics, fingerprint, index):
    documents = []
    entries = [('Bindings', index.get('bindings', {}).get(fingerprint)),
               ('Automatic', index.get('automatic', {}).get(fingerprint, {}).get('file'))]
    for folder, filename in entries:
        if not filename:
            continue
        need(re.fullmatch(r'[0-9a-f]{64}\.json', filename), 'Unexpected lyric document filename')
        path = lyrics / folder / filename
        envelope, digest = read_json(path, 32 * 1024 * 1024)
        document = envelope['document']
        need(document['schemaVersion'] == 1 and document['recording']['fingerprint'] == fingerprint,
             'Indexed document schema/recording mismatch')
        raw = envelope.get('raw')
        raw_hash = sha(base64.b64decode(raw['bytes'], validate=True)) if raw else None
        need(raw_hash is None or raw_hash == document['contentHash'], 'Raw lyric content hash mismatch')
        key = sha((fingerprint + '|' + document['contentHash']).encode())
        source = document['source']
        rejection = dict(providerID=source['providerID'], recordID=source.get('providerRecordID'), contentHash=document['contentHash'])
        receipt = dict(folder=folder, file=filename, envelopeSHA256=digest, contentHash=document['contentHash'],
                       rawPayloadSHA256=raw_hash, providerID=source['providerID'], providerRecordID=source.get('providerRecordID'),
                       recording=document['recording'], matchedRecording=document.get('matchedRecording'),
                       originalFormat=document['originalFormat'], timingLevel=document['timingLevel'], sourceTiming=document['sourceTiming'],
                       userAdvanceMS=index.get('adjustments', {}).get(key, 0),
                       explicitlyRejected=rejection in (index.get('rejections') or {}).get(fingerprint, []),
                       selectionScope='Indexed provenance only; may be cached, expired or rejected rather than currently displayed')
        documents.append((path, document, receipt))
    return documents


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ('app', 'ui', 'capture-helper', 'profile-root', 'out'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--revision', required=True, help='Expected 40-character public NearpaneSourceRevision')
    parser.add_argument('--version', choices=('0.0.1', '0.0.2'), default='0.0.1',
                        help='Expected public package version; 107 requires explicit --version 0.0.2')
    parser.add_argument('--build', type=int, choices=(103, 104, 105, 107), default=103,
                        help='Reviewed package build; use --version 0.0.2 --build 107 for this release')
    parser.add_argument('--generation', required=True, help='Active UUID from the launch profile-index.json')
    parser.add_argument('--pid', type=int, required=True, help='Already running public Host PID')
    parser.add_argument('--window', type=int, required=True,
                        help='Observed WindowServer window ID containing nearpane-lyrics-card (legacy lyric-panel supported)')
    args = parser.parse_args()
    need((args.version, args.build) in TARGETS, 'Unreviewed public version/build pair')
    app, profile, out = args.app.resolve(), args.profile_root.resolve(), args.out.resolve()
    need(re.fullmatch(r'[0-9a-f]{40}', args.revision), 'Expected full source revision')
    need(re.fullmatch(r'[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}', args.generation), 'Expected profile generation UUID')
    need(not out.exists() and out.parent.is_dir() and all(out != path and path not in out.parents for path in (profile, app)),
         'Output must be new, with an existing parent, outside both app and profile')
    info_path = app / 'Contents/Info.plist'
    info_bytes = info_path.read_bytes()
    info = plistlib.loads(info_bytes)
    validate_package_identity(info, args.version, args.build, args.revision)
    executable = app / 'Contents/MacOS/NearpaneHost'
    executable_sha = file_sha(executable)
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)], timeout=45)
    pointer = profile / 'profile-index.json'
    active, _ = read_json(pointer)
    need(active['format'] == 1 and active['active'] == args.generation, 'Active profile generation changed')
    generation = profile / 'generations' / args.generation
    need(generation.is_dir() and generation.resolve() == generation, 'Unexpected generation directory')
    # ProfileLease holds writer.lock throughout Host lifetime. Inspect only this PID/file.
    lease = profile / 'writer.lock'
    open_files = run(['/usr/sbin/lsof', '-a', '-p', str(args.pid), '-Fpn', str(lease)]).splitlines()
    need('p' + str(args.pid) in open_files and any(line.startswith('n') and Path(line[1:]).resolve() == lease for line in open_files),
         'Specified Host does not have the supplied profile writer.lock open')
    media_module = installed_lyric_resources(app, profile, args.generation, args.version, args.build)
    ui = [str(args.ui.resolve()), str(args.pid), info['CFBundleIdentifier'], str(app)]
    preflight = json.loads(run(ui + ['preflight']))
    need(preflight.get('ok') and preflight.get('accessibility') and preflight.get('screenCapture'), 'Required existing observation access unavailable')
    out.mkdir(mode=0o700, parents=False, exist_ok=False)
    result = dict(schema=1, status='OBSERVING', sourceRevision=args.revision, version=args.version, build=args.build,
                  pid=args.pid, processBirth=preflight['processBirth'], executableSHA256=executable_sha,
                  infoSHA256=sha(info_bytes), codesignVerification='PASSED_READ_ONLY',
                  profileGeneration=args.generation, profileRootSHA256=sha(str(profile).encode()),
                  profileBinding='Host has supplied writer.lock open; active generation checked before/after',
                  installedMusicModule=media_module,
                  inMemorySelectionGeneration='NOT_EXPOSED', visualReview='NOT_PERFORMED', lyricSemanticReview='NOT_PERFORMED',
                  uiHelperSHA256=file_sha(args.ui.resolve()), captureHelperSHA256=file_sha(args.capture_helper.resolve()))
    try:
        before = result['musicBefore'] = music()
        fingerprint = result['recordingFingerprint'] = 'com.apple.Music:id:' + before['persistentID']
        lyrics = generation / 'Nearpane/Lyrics'
        index_path = lyrics / 'index-v1.json'
        index, index_hash = read_json(index_path) if index_path.exists() else ({'version': 1}, None)
        need(index['version'] == 1, 'Unexpected lyric index schema')
        documents = indexed_sources(lyrics, fingerprint, index)
        result.update(lyricIndexSHA256=index_hash, indexedRejections=(index.get('rejections') or {}).get(fingerprint, []), indexedSources=[])
        first = panel_observation(json.loads(run(ui + ['tree', str(args.window)])), args.pid, args.window, result['processBirth'])
        result['displayBefore'] = first
        image_path = out / 'window.png'
        run([str(args.capture_helper.resolve()), str(args.pid), str(args.window), str(executable), str(image_path)])
        last = panel_observation(json.loads(run(ui + ['tree', str(args.window)])), args.pid, args.window, result['processBirth'])
        need(first['bounds'] == last['bounds'] and first['panelBounds'] == last['panelBounds'], 'Selected panel moved during capture')
        need(first['panelIdentifier'] == last['panelIdentifier'] and first['panelRole'] == last['panelRole'],
             'Actual lyric card identity changed during capture')
        result.update(displayAfter=last, windowPNG_SHA256=file_sha(image_path))
        artwork = out / 'music-artwork.bin'
        artwork_status = run(['/usr/bin/osascript', '-e', ARTWORK, before['persistentID'], str(artwork)]).strip()
        need(artwork_status in ('saved', 'missing'), 'Unexpected Music artwork result')
        result['musicArtwork'] = dict(status=artwork_status, persistentID=before['persistentID'])
        if artwork_status == 'saved':
            data = artwork.read_bytes()
            need(data, 'Music artwork was empty')
            suffix = '.jpg' if data.startswith(b'\xff\xd8') else '.png' if data.startswith(b'\x89PNG\r\n\x1a\n') else '.bin'
            destination = artwork.with_suffix(suffix)
            if destination != artwork:
                artwork.rename(destination)
            result['musicArtwork'].update(file=destination.name, bytes=len(data), sha256=sha(data))
        after = result['musicAfter'] = music()
        identity = ('pid', 'processStart', 'persistentID', 'title', 'artist', 'album', 'durationSeconds')
        need(all(before[key] == after[key] for key in identity), 'Music restarted or recording changed inside observation')
        for path, document, receipt in documents:
            receipt['matchedLeadCues'] = [dict(id=cue['id'], startMS=cue.get('sourceStartMS'), textSHA256=sha(cue['text'].encode()))
                                         for lane in document['lanes'] if lane['kind'] == 'lead' for cue in lane['cues']
                                         if sha(cue['text'].encode()) in first['axTextSHA256'] and sha(cue['text'].encode()) in last['axTextSHA256']]
            receipt['lineClock'] = line_clock(document, receipt['userAdvanceMS'], before, after, (first, last))
            need(file_sha(path) == receipt['envelopeSHA256'], 'Indexed lyric document changed during read')
            result['indexedSources'].append(receipt)
        need((file_sha(index_path) if index_path.exists() else None) == index_hash, 'Lyric index changed during read')
        final_active, _ = read_json(pointer)
        need(final_active['format'] == 1 and final_active['active'] == args.generation, 'Profile generation changed')
        final = json.loads(run(ui + ['preflight']))
        need(final.get('ok') and final['processBirth'] == result['processBirth'], 'Host restarted during observation')
        need(info_path.read_bytes() == info_bytes and file_sha(executable) == executable_sha, 'App changed during observation')
        need(installed_lyric_resources(app, profile, args.generation, args.version, args.build) == media_module,
             'Installed music module changed during observation')
        result['status'] = 'OBSERVED_NOT_QUALIFIED'
    except Exception as error:
        result.update(status='INCOMPLETE', error=str(error))
    with (out / 'snapshot.json').open('x') as stream:
        json.dump(result, stream, ensure_ascii=False, indent=2)
        stream.write('\n')
    print(json.dumps({'status': result['status'], 'receipt': str(out / 'snapshot.json')}))
    return 0 if result['status'] == 'OBSERVED_NOT_QUALIFIED' else 1


if __name__ == '__main__':
    raise SystemExit(main())
