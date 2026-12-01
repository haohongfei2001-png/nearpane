#!/usr/bin/env python3
"""Bounded, operator-paced observations of an original signed 0.0.2 (107).

begin/observe/finish are read-only toward applications unless finish explicitly
receives --restore-position. input defaults to preflight; --perform posts ONE
physical interaction through the existing, reviewed public-native-input helper.
No launch, activation, playlist edit, library scan, login or permission request.
All receipts are private evidence, never an automatic visual or release PASS.
"""
import argparse
import importlib.util
import json
import math
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
import wave

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('music_observer', HERE / 'observe-public-music.py')
observer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(observer)
need, sha, file_sha, run = observer.need, observer.sha, observer.file_sha, observer.run
HOST = 'com.holdsnow.nearpane.alpha'
MUSIC = 'com.apple.Music'
QQ = 'com.tencent.QQMusicMac'
TEAM = 'ZB9D4T66QB'
BASE = Path('/private/tmp/nearpane-v001-private/final-observers-l8xwzgh3')
HELPERS = {
    'ui': (BASE / 'public-000-ui', '315d138db297879cd6a43f958d803f6f365aa4deecaf5a3721d2cfb3e7f3d857'),
    'session': (BASE / 'public-000-session', 'f9d2ca1c7069eb525227a97c6575a9638dc24c9ce37cc996249d0a7fe8bc6c5a'),
    'capture': (BASE / 'capture-panel', '67acee58b21af9c18cc7c67eb88e746996d06853553dc6474674d8b7687f3f6d'),
    'input': (Path('/private/tmp/nearpane-v001-private/public-input-hover-6a-01/public-native-input'),
              '2ea9acd5dd149594b3560753a4ff2dc6417eddf91ef14c55d18fb6445d41b277'),
}
QQ_BASE = Path('/private/tmp/nearpane-v002-player-probe-qq-wq_17_q2')
QQ_APP = QQ_BASE / 'QQMusic.app'
QQ_EXECUTABLE_SHA = '97272401f6961929c3c206119008d662386404e636bac532fef4138fe273e9e8'
QQ_INFO_SHA = 'ea7a50ccc3263d81d5ef5dcafd3529d6cc40edf23f3d6b02e936f73e0e10afa5'
QQ_CDHASH = 'b950b0c7ce3dc19f39d846723426bcd5c55fb813'
PIN_FIELDS = ('pid', 'birthSeconds', 'birthMicros', 'bundleID', 'bundlePath', 'executablePath', 'liveCDHash')
PRESERVED = ('persistentID', 'currentPlaylistPersistentID', 'volume', 'shuffle', 'repeat', 'durationSeconds')
CONTEXT = '''if application id "com.apple.Music" is not running then error "Music is not running"
tell application id "com.apple.Music"
    set t to current track
    set p to current playlist
    set sep to ASCII character 31
    return (player state as text) & sep & (player position as text) & sep & (persistent ID of t as text) & sep & (persistent ID of p as text) & sep & (sound volume as text) & sep & (shuffle enabled as text) & sep & (song repeat as text) & sep & (duration of t as text)
end tell'''
RESTORE = '''on run argv
if application id "com.apple.Music" is not running then error "Music is not running"
tell application id "com.apple.Music"
    if player state is not paused then error "Restoration requires the original paused state"
    if (persistent ID of current track as text) is not item 1 of argv then error "Track changed"
    if (persistent ID of current playlist as text) is not item 2 of argv then error "Playlist changed"
    set player position to (item 3 of argv as real)
end tell
end run'''


def write(path, value):
    with path.open('x', encoding='utf-8') as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write('\n')


def helpers():
    result = {}
    for name, (path, digest) in HELPERS.items():
        need(path.is_file() and os.access(path, os.X_OK) and file_sha(path) == digest,
             'Reviewed helper is missing or changed: ' + name)
        result[name] = str(path.resolve())
    return result


def inspect(h, pid):
    value = json.loads(run([h['session'], 'inspect', str(pid)]))
    need(value.get('ok') and value['target'].get('liveSignatureValid'), 'Live process identity unavailable')
    return {key: value['target'][key] for key in PIN_FIELDS}


def pids(name):
    value = subprocess.run(['/usr/bin/pgrep', '-u', str(os.getuid()), '-x', name], capture_output=True, text=True)
    need(value.returncode in (0, 1), 'Process lookup failed')
    return [int(x) for x in value.stdout.split()]


def music_context(h):
    matches = pids('Music')
    need(len(matches) == 1, 'One already-running Music process is required')
    pin = inspect(h, matches[0])
    need(pin['bundleID'] == MUSIC and pin['bundlePath'] == '/System/Applications/Music.app', 'Unexpected Music application')
    values = run(['/usr/bin/osascript', '-e', CONTEXT]).rstrip('\n').split(chr(31))
    need(len(values) == 8, 'Music context is incomplete')
    state, position, track, playlist, volume, shuffle, repeat, duration = values
    result = dict(state=state, positionSeconds=float(position), persistentID=track,
                  currentPlaylistPersistentID=playlist, volume=int(volume), shuffle=shuffle,
                  repeat=repeat, durationSeconds=float(duration), process=pin, observedUnix=time.time())
    need(state in ('playing', 'paused') and track and playlist and
         all(math.isfinite(result[key]) and result[key] >= 0 for key in ('positionSeconds', 'durationSeconds')),
         'Music needs an identifiable current track and actual playlist')
    need(inspect(h, matches[0]) == pin, 'Music process changed during read')
    return result


def unchanged_context(before, after):
    return before['process'] == after['process'] and all(before[key] == after[key] for key in PRESERVED)


def may_restore(before, after):
    return unchanged_context(before, after) and before['state'] == after['state'] == 'paused'


def inactive_music_unchanged(before, after):
    return may_restore(before, after) and abs(after['positionSeconds'] - before['positionSeconds']) <= 0.2


def validate(session, h):
    app = Path(session['app'])
    info_bytes = (app / 'Contents/Info.plist').read_bytes()
    observer.validate_package_identity(plistlib.loads(info_bytes), '0.0.2', 107, session['revision'])
    need(sha(info_bytes) == session['infoSHA256'] and file_sha(app / 'Contents/MacOS/NearpaneHost') == session['binarySHA256'],
         'Pinned public package changed')
    need(inspect(h, session['host']['pid']) == session['host'], 'Pinned Host restarted or changed')
    profile = Path(session['profile'])
    pointer = json.loads((profile / 'profile-index.json').read_bytes())
    need(pointer.get('format') == 1 and pointer.get('active') == session['generation'], 'Profile generation changed')
    generation = profile / 'generations' / session['generation']
    need(generation.is_dir() and generation.resolve() == generation, 'Generation path changed')
    lock = profile / 'writer.lock'
    lines = run(['/usr/sbin/lsof', '-a', '-p', str(session['host']['pid']), '-Fpn', str(lock)]).splitlines()
    need('p' + str(session['host']['pid']) in lines and any(x.startswith('n') and Path(x[1:]).resolve() == lock for x in lines),
         'Host no longer owns the supplied profile writer.lock')
    for relative, digest in session['mediaRemoteFiles'].items():
        need(file_sha(app / relative) == digest, 'Packaged read-only media adapter changed')


def ui(session, h, *args):
    result = json.loads(run([h['ui'], str(session['host']['pid']), HOST, session['app'], *map(str, args)]))
    need(result.get('ok') and result.get('processBirth') ==
         session['host']['birthSeconds'] * 1_000_000 + session['host']['birthMicros'], 'Host UI identity changed')
    return result


def remote(session, bundle=None):
    base = Path(session['app']) / 'Contents/Resources/MediaRemote'
    argv = ['/usr/bin/perl', str(base / 'mediaremote-adapter.pl'), str(base / 'MediaRemoteAdapter.framework'),
            'get', '--micros', '--allow-missing-title', '--no-artwork']
    if bundle:
        argv.append('--bundle-id=' + bundle)
    return json.loads(run(argv, timeout=10))


def remote_rows(value):
    if isinstance(value, list):
        return [row for row in value if isinstance(row, dict)]
    if isinstance(value, dict) and 'bundleIdentifier' in value:
        return [value]
    return []  # Unknown adapter shape is never converted into a current source.


def external_state(session, h):
    qq = [inspect(h, pid) for pid in pids('QQMusic')]
    for pin in qq:
        need(pin['bundleID'] == QQ and Path(pin['bundlePath']).resolve() == QQ_APP.resolve() and
             pin['liveCDHash'] == QQ_CDHASH, 'Unexpected QQ process or original signature changed')
    need(len(qq) <= 1, 'QQ source is ambiguous')
    result = dict(music=music_context(h), qqProcesses=qq, globalMediaRemote=remote(session), observedUnix=time.time())
    if qq:
        result['qqMediaRemote'] = remote(session, QQ)
    return result


def source_matches(state, source):
    bundle = MUSIC if source == 'music' else QQ
    pins = [state['music']['process']] if source == 'music' else state['qqProcesses']
    rows = remote_rows(state['globalMediaRemote'])
    return len(pins) == 1 and len(rows) == 1 and rows[0].get('bundleIdentifier') == bundle and rows[0].get('processIdentifier') == pins[0]['pid']


def allowed_click(source, identifier, description):
    return identifier in ('lyric-playback-toggle', 'np.fullscreen.open.lyrics', 'np.fullscreen.close') or (
        source == 'qq' and description in ('下一首', '上一首', 'Next track', 'Previous track'))


def begin(args, h):
    app, profile, out = args.app.resolve(), args.profile_root.resolve(), args.session.resolve()
    need(re.fullmatch('[0-9a-f]{40}', args.revision) and re.fullmatch('[0-9a-f]{64}', args.binary_sha256), 'Full release revision and binary SHA-256 required')
    need(re.fullmatch('[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', args.generation), 'Exact active generation UUID required')
    need(not out.exists() and out.parent.is_dir() and all(out != p and p not in out.parents for p in (app, profile)), 'New private output must be outside app/profile')
    info = (app / 'Contents/Info.plist').read_bytes()
    observer.validate_package_identity(plistlib.loads(info), '0.0.2', 107, args.revision)
    need(file_sha(app / 'Contents/MacOS/NearpaneHost') == args.binary_sha256, 'Expected frozen release binary differs')
    requirement = 'anchor apple generic and identifier "' + HOST + '" and certificate leaf[subject.OU] = "' + TEAM + '" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '-R=' + requirement, str(app)], timeout=45)
    pin = inspect(h, args.pid)
    need(pin['bundleID'] == HOST and Path(pin['bundlePath']).resolve() == app, 'PID is not the selected public App')
    resource = 'Contents/Resources/MediaRemote/'
    resources = {resource + name: file_sha(app / resource / name) for name in
                 ('mediaremote-adapter.pl', 'MediaRemoteAdapter.framework/MediaRemoteAdapter')}
    session = dict(schema=1, status='PREPARED_NOT_QUALIFIED', app=str(app), revision=args.revision,
                   version='0.0.2', build=107, binarySHA256=args.binary_sha256, infoSHA256=sha(info),
                   host=pin, profile=str(profile), generation=args.generation, mediaRemoteFiles=resources,
                   helpers={key: dict(path=h[key], sha256=value[1]) for key, value in HELPERS.items()},
                   observerSHA256=file_sha(HERE / 'observe-public-music.py'), sessionScriptSHA256=file_sha(Path(__file__)))
    validate(session, h)
    need(not pids('QQMusic'), 'QQ must initially be closed; do not terminate a pre-existing user session')
    qqinfo = QQ_APP / 'Contents/Info.plist'
    need(file_sha(qqinfo) == QQ_INFO_SHA, 'Prepared QQ metadata changed')
    qqexe = QQ_APP / 'Contents/MacOS' / plistlib.loads(qqinfo.read_bytes())['CFBundleExecutable']
    need(file_sha(qqexe) == QQ_EXECUTABLE_SHA, 'Prepared original QQ executable changed')
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(QQ_APP)], timeout=45)
    original = music_context(h)
    need(original['state'] == 'paused', 'This bounded session requires the existing paused Music baseline; it will not pause a user session')
    session['originalMusic'] = original
    out.mkdir(mode=0o700)
    # Two authored local files keep every track change outside the user's Music queue.
    for label in ('A', 'B'):
        audio = out / ('Nearpane-Owned-107-QQ-' + label + '-90s.wav')
        with wave.open(str(audio), 'wb') as stream:
            stream.setnchannels(1); stream.setsampwidth(2); stream.setframerate(44100)
            for _ in range(90):
                stream.writeframes(b'\0' * 88200)
        write(audio.with_suffix('.json'), dict(file=audio.name, sha256=file_sha(audio), durationSeconds=90,
              content='Authored silent PCM; filename is the public test title; no embedded cover or claimed lyric match'))
    write(out / 'session.json', session)
    return dict(status='PREPARED_NOT_QUALIFIED', session=str(out), observedMusicState='paused', qqInitiallyClosed=True)


def checkpoint(args, session, h, folder):
    before = external_state(session, h)
    write(folder / 'external-before.json', before)
    write(folder / 'host-windows.json', ui(session, h, 'windows'))
    if args.window is not None:
        tree = ui(session, h, 'tree', args.window)
        write(folder / 'host-before.json', tree)
        run([h['capture'], str(session['host']['pid']), str(args.window),
             str(Path(session['app']) / 'Contents/MacOS/NearpaneHost'), str(folder / 'host-window.png')])
        last = ui(session, h, 'tree', args.window)
        write(folder / 'host-after.json', last)
        need(tree.get('bounds') == last.get('bounds'), 'Host window moved during capture')
    if args.lyrics:
        need(args.source == 'music' and args.window is not None and source_matches(before, 'music'), 'Music provenance requires the actual current Music source and visible panel')
        argv = [sys.executable, str(HERE / 'observe-public-music.py'), '--app', session['app'], '--ui', h['ui'],
                '--capture-helper', h['capture'], '--profile-root', session['profile'], '--out', str(folder / 'music-provenance'),
                '--revision', session['revision'], '--version', '0.0.2', '--build', '107', '--generation', session['generation'],
                '--pid', str(session['host']['pid']), '--window', str(args.window)]
        observed = subprocess.run(argv, capture_output=True, text=True, timeout=150)
        write(folder / 'music-observer-command.json', dict(exitCode=observed.returncode, stdout=observed.stdout, stderr=observed.stderr))
        need(observed.returncode == 0, 'Bound Music observation did not complete; retain its failure receipt')
    after = external_state(session, h)
    write(folder / 'external-after.json', after)
    need(unchanged_context(session['originalMusic'], after['music']), 'Music track, playlist, preferences or process changed')
    need(args.source == 'observe-only' or (source_matches(before, args.source) and source_matches(after, args.source)), 'Expected live source is not independently confirmed')
    if args.source == 'qq':
        need(inactive_music_unchanged(before['music'], after['music']), 'Inactive Music changed while observing QQ')
    return dict(status='OBSERVED_NOT_QUALIFIED', source=args.source, pixelsCaptured=args.window is not None,
                hostWindow=args.window, hostPNG_SHA256=file_sha(folder / 'host-window.png') if args.window is not None else None,
                hostPID=session['host']['pid'], hostCDHash=session['host']['liveCDHash'], binarySHA256=session['binarySHA256'],
                visualReview='NOT_PERFORMED', lyricSemanticReview='NOT_PERFORMED', hostSelectedSource='NOT_EXPOSED_BY_RELEASE')


def physical_input(args, session, h, folder):
    before = external_state(session, h)
    write(folder / 'external-before.json', before)
    need(source_matches(before, args.source), 'Current source is not the requested live player')
    identifier, description = args.identifier, args.description
    need(bool(identifier) != bool(description), 'Select one observed identifier or exact description')
    if args.action == 'click':
        need(allowed_click(args.source, identifier, description), 'Only playback toggle/fullscreen controls or task-owned QQ track navigation are allowed')
        if description:
            title = remote_rows(before['globalMediaRemote'])[0].get('title')
            need(title in ('Nearpane-Owned-107-QQ-A-90s', 'Nearpane-Owned-107-QQ-B-90s'),
                 'QQ track navigation starts only from this session’s authored local audio')
    tree = ui(session, h, 'tree', args.window)
    write(folder / 'host-before.json', tree)
    matches = [node for node in tree['nodes'] if node.get('identifier') == identifier] if identifier else [
        node for node in tree['nodes'] if node.get('role') == 'AXButton' and node.get('description') == description]
    need(not tree.get('truncated') and len(matches) == 1, 'Selected control must be uniquely present in the fresh AX tree')
    request = dict(schema=1, action=args.action, expiresUptime=ui(session, h, 'preflight')['uptime'] + 45,
                   target=session['host'], window=dict(number=args.window, bounds=tree['bounds']),
                   selector=dict(identifier=identifier) if identifier else dict(role='AXButton', description=description))
    write(folder / 'request.json', request)
    command = 'perform' if args.perform else 'preflight'
    result = subprocess.run([h['input'], command, str(folder / 'request.json')], capture_output=True, text=True, timeout=20)
    write(folder / 'input-result.json', dict(exitCode=result.returncode, stdout=result.stdout, stderr=result.stderr))
    after = external_state(session, h)
    write(folder / 'external-after.json', after)
    need(unchanged_context(session['originalMusic'], after['music']), 'Music track, playlist or preferences changed during input')
    if args.source == 'qq':
        need(inactive_music_unchanged(before['music'], after['music']), 'QQ-targeted control changed inactive Music')
    need(result.returncode == 0, 'Native input refused or was incomplete; do not repeat without reading its receipt')
    return dict(status='INPUT_POSTED_NOT_QUALIFIED' if args.perform else 'PREFLIGHT_NO_EVENTS', businessResult='REQUIRES_SEPARATE_OBSERVATION')


def finish(args, session, h, folder):
    before, original = music_context(h), session['originalMusic']
    write(folder / 'music-before.json', before)
    if args.restore_position:
        need(may_restore(original, before), 'Position restore refused: original paused track, playlist, preferences and process must all match')
        run(['/usr/bin/osascript', '-e', RESTORE, original['persistentID'], original['currentPlaylistPersistentID'], str(original['positionSeconds'])])
    after = music_context(h)
    write(folder / 'music-after.json', after)
    preserved = unchanged_context(original, after) and after['state'] == original['state'] and abs(after['positionSeconds'] - original['positionSeconds']) <= 0.2
    qq_closed = not pids('QQMusic')
    return dict(status='RESTORATION_OBSERVED_NOT_QUALIFIED' if preserved and qq_closed else 'RESTORATION_INCOMPLETE',
                musicContextPreserved=preserved, qqExited=qq_closed, positionWriteIssued=args.restore_position,
                queueScope='No Music next/previous, playlist edits, shuffle or repeat commands are supported; Up Next is not enumerated')


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('begin', 'observe', 'input', 'finish'))
    parser.add_argument('--session', type=Path, required=True)
    parser.add_argument('--label', help='New checkpoint directory, never reused')
    parser.add_argument('--app', type=Path); parser.add_argument('--pid', type=int)
    parser.add_argument('--revision'); parser.add_argument('--binary-sha256')
    parser.add_argument('--profile-root', type=Path); parser.add_argument('--generation')
    parser.add_argument('--window', type=int)
    parser.add_argument('--source', choices=('music', 'qq', 'observe-only'), default='observe-only')
    parser.add_argument('--lyrics', action='store_true')
    parser.add_argument('--action', choices=('hover', 'click'), default='hover')
    parser.add_argument('--identifier'); parser.add_argument('--description')
    parser.add_argument('--perform', action='store_true')
    parser.add_argument('--restore-position', action='store_true')
    args = parser.parse_args()
    h = helpers()
    if args.command == 'begin':
        need(all(getattr(args, name) is not None for name in ('app', 'pid', 'revision', 'binary_sha256', 'profile_root', 'generation')), 'begin requires all public-package and profile pins')
        result = begin(args, h)
    else:
        root = args.session.resolve()
        need(root.is_dir() and (root.stat().st_mode & 0o077) == 0, 'Session must be a private directory')
        session = json.loads((root / 'session.json').read_bytes())
        need(session['sessionScriptSHA256'] == file_sha(Path(__file__)) and session['observerSHA256'] == file_sha(HERE / 'observe-public-music.py'), 'Observation scripts changed; start a separately bound session')
        validate(session, h)
        need(args.label and re.fullmatch('[a-z0-9][a-z0-9-]{0,70}', args.label), 'A new simple checkpoint label is required')
        folder = root / args.label
        folder.mkdir(mode=0o700)
        try:
            if args.command == 'observe':
                result = checkpoint(args, session, h, folder)
            elif args.command == 'input':
                need(args.window is not None and args.source in ('music', 'qq'), 'input requires an observed window and exact current source')
                result = physical_input(args, session, h, folder)
            else:
                result = finish(args, session, h, folder)
            validate(session, h)
            write(folder / 'receipt.json', result)
        except Exception as error:
            write(folder / 'receipt.json', dict(status='INCOMPLETE_NOT_QUALIFIED', error=str(error)))
            raise
    print(json.dumps(result, ensure_ascii=False))
    return 3 if result['status'] == 'RESTORATION_INCOMPLETE' else 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except Exception as error:
        print(json.dumps(dict(status='INCOMPLETE_NOT_QUALIFIED', error=str(error)), ensure_ascii=False), file=sys.stderr)
        raise SystemExit(2)
