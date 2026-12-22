#!/usr/bin/env python3
"""Prepare a signed Nearpane feed using pinned Sparkle tools; never upload it.

An empty HOLD feed contains no downloadable candidate. A release feed requires
the real acceptance gate, an already public final Release, and an anonymous
byte-for-byte readback. Credentials remain in the named macOS Keychain account.
"""
import argparse
import base64
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

spec = importlib.util.spec_from_file_location('public_release', Path(__file__).with_name('public-release.py'))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)
runtime = release.signing.gate.update_runtime
require, sha = release.require, release.sha
REPOSITORY = 'haohongfei2001-png/nearpane'
API = 'https://api.github.com/repos/' + REPOSITORY
PUBLIC_BASE = 'https://github.com/' + REPOSITORY + '/releases/download/' + release.TAG
TOOLS_SHA256 = '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27'
TOOLS_BYTES = 16346336
SPARKLE_NS = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
NS = '{' + SPARKLE_NS + '}'
PHASE_SECONDS = 86_400  # Sparkle uses seven groups for scheduled, noncritical checks.
ALLOWED_DOWNLOAD_HOSTS = {'github.com', 'release-assets.githubusercontent.com', 'objects.githubusercontent.com'}


def stream_sha(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
        digest.update(chunk)
    return digest.hexdigest()


class HTTPSRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        require(urllib.parse.urlsplit(newurl).scheme == 'https', 'Update readback left HTTPS')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def request(url):
    require(urllib.parse.urlsplit(url).scheme == 'https', 'Update readback requires HTTPS')
    response = urllib.request.build_opener(HTTPSRedirect).open(
        urllib.request.Request(url, headers={'Accept': 'application/vnd.github+json',
                                             'User-Agent': 'Nearpane-release-verifier'}), timeout=60)
    require(response.status == 200 and urllib.parse.urlsplit(response.url).scheme == 'https',
            'Update readback did not return HTTPS 200')
    return response


def github_json(path):
    with request(API + path) as response:
        body = response.read(2_000_001)
    require(len(body) <= 2_000_000, 'GitHub metadata exceeds its expected size')
    return json.loads(body)


def run_tool(tools, name, *args):
    result = subprocess.run([str(tools / name), *(str(a) for a in args)], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=300)
    # No private-key arguments are supported by this wrapper. Do not repeat tool
    # output on failure: a Keychain error is sufficient and keeps logs bounded.
    require(result.returncode == 0, name + ' failed; inspect the local Keychain/tool environment')
    return result.stdout.strip()


def verify_tools(tools, archive, channel):
    require(archive.is_file() and not archive.is_symlink() and archive.stat().st_size == TOOLS_BYTES and
            sha(archive) == TOOLS_SHA256, 'Sparkle publishing tools archive differs from pinned 2.10.1')
    with tarfile.open(archive, 'r:xz') as package:
        members = package.getmembers()
        for name in ('generate_keys', 'sign_update', 'generate_appcast'):
            matching = [m for m in members if m.name.removeprefix('./') == 'bin/' + name]
            require(len(matching) == 1 and matching[0].isfile(), 'Missing original Sparkle tool: ' + name)
            installed = tools / name
            require(installed.is_file() and not installed.is_symlink() and installed.stat().st_mode & 0o111,
                    'Missing Sparkle executable: ' + name)
            with package.extractfile(matching[0]) as stream:
                original = stream_sha(stream)
            require(sha(installed) == original, 'Installed Sparkle tool differs from pinned archive: ' + name)
    public_key = run_tool(tools, 'generate_keys', '--account', channel['keychainAccount'], '-p')
    require(public_key == channel['ed25519PublicKey'], 'Signing account does not match the production public key')


def validate_public_release(metadata, expected, source, tag_object):
    require(metadata.get('draft') is False and metadata.get('prerelease') is False and
            metadata.get('tag_name') == release.TAG and metadata.get('target_commitish') == source and
            metadata.get('published_at') and
            metadata.get('html_url') == 'https://github.com/' + REPOSITORY + '/releases/tag/' + release.TAG,
            'Update requires the already published final Host Release at its exact source SHA')
    require(tag_object.get('type') == 'commit' and tag_object.get('sha') == source,
            'The public Host tag does not resolve to the frozen source SHA')
    name = f'Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip'
    assets = [item for item in metadata.get('assets', []) if item.get('name') == name]
    require(len(assets) == 1, 'The formal Release must contain one exact Host ZIP')
    asset = assets[0]
    require(asset.get('state') == 'uploaded' and type(asset.get('size')) is int and
            asset['size'] == expected['byteCount'] and asset.get('browser_download_url') == PUBLIC_BASE + '/' + name,
            'Published Host asset identity differs from the notarized candidate')
    require(asset.get('digest') in (None, 'sha256:' + expected['sha256']), 'GitHub Host asset digest differs')
    return asset


def public_host_asset(report, expected):
    metadata = github_json('/releases/tags/' + release.TAG)
    reference = github_json('/git/ref/tags/' + release.TAG).get('object', {})
    for _ in range(3):
        if reference.get('type') != 'tag':
            break
        require(re.fullmatch(r'[0-9a-f]{40}', reference.get('sha', '')), 'Malformed annotated tag')
        reference = github_json('/git/tags/' + reference['sha']).get('object', {})
    asset = validate_public_release(metadata, expected, report['sourceRevision'], reference)
    count, digest = 0, hashlib.sha256()
    with request(asset['browser_download_url']) as response:
        require(urllib.parse.urlsplit(response.url).hostname in ALLOWED_DOWNLOAD_HOSTS,
                'Host asset redirected outside GitHub distribution')
        for chunk in iter(lambda: response.read(1024 * 1024), b''):
            count += len(chunk)
            require(count <= expected['byteCount'], 'Published Host download exceeds candidate size')
            digest.update(chunk)
    require(count == expected['byteCount'] and digest.hexdigest() == expected['sha256'],
            'Anonymous Host download differs from the signed candidate')
    return {'releaseID': metadata['id'], 'assetID': asset['id'], 'url': asset['browser_download_url'],
            'sha256': digest.hexdigest(), 'byteCount': count, 'anonymousReadback': 'PASS'}


def verify_host_archive(archive, app):
    """Bind the advertised ZIP to the exact verified App, not just its version."""
    expected = release.file_inventory(app)
    actual = {}
    with zipfile.ZipFile(archive) as zipped:
        names = zipped.namelist()
        require(len(names) == len(set(names)), 'Duplicate Host archive entry')
        for entry in zipped.infolist():
            parts = PurePosixPath(entry.filename).parts
            require(parts and '..' not in parts and '\\' not in entry.filename and
                    parts[0] in ('Nearpane.app', '__MACOSX'), 'Unsafe Host archive entry')
            if parts[0] == '__MACOSX' or entry.is_dir():
                continue
            relative = PurePosixPath(*parts[1:]).as_posix()
            require(relative in expected and relative not in actual, 'Unexpected Host archive payload')
            item = expected[relative]
            mode = (entry.external_attr >> 16) & 0o170000
            if mode == stat.S_IFLNK:
                require(entry.file_size < 4096, 'Invalid Host archive link')
                actual[relative] = {'symlink': zipped.read(entry).decode('utf-8')}
            else:
                require(mode in (0, stat.S_IFREG) and entry.file_size == item.get('byteCount'),
                        'Host archive file type/size changed')
                with zipped.open(entry) as stream:
                    digest = stream_sha(stream)
                actual[relative] = {'sha256': digest, 'byteCount': entry.file_size}
        require(actual == expected, 'The update archive does not contain the verified candidate App')


def parse_feed(path):
    raw = path.read_bytes()
    require(len(raw) < 1_000_000 and b'<!DOCTYPE' not in raw.upper() and b'<!ENTITY' not in raw.upper(),
            'Unexpected appcast document')
    root = ET.fromstring(raw)
    require(root.tag == 'rss' and root.get('version') == '2.0' and len(root.findall('channel')) == 1,
            'Unexpected appcast channel')
    return root.find('channel')


def validate_feed(path, expected=None):
    channel = parse_feed(path)
    items = channel.findall('item')
    if expected is None:
        require(not items and not list(channel.iter('enclosure')), 'HOLD feed must not advertise a candidate')
        return None
    require(len(items) == 1, 'First production feed must contain exactly one accepted update')
    item = items[0]
    enclosures = item.findall('enclosure')
    require(len(enclosures) == 1 and len(list(channel.iter('enclosure'))) == 1, 'Unexpected update enclosures/deltas')
    enclosure = enclosures[0]
    require(item.findtext(NS + 'version') == str(release.BUILD) and
            item.findtext(NS + 'shortVersionString') == release.VERSION and
            item.findtext(NS + 'minimumSystemVersion') == '26.0' and
            enclosure.get('url') == expected['url'] and enclosure.get('length') == str(expected['byteCount']),
            'Generated appcast does not bind the accepted build, minimum OS and exact public asset')
    signature = enclosure.get(NS + 'edSignature', '')
    try:
        decoded = base64.b64decode(signature, validate=True)
    except ValueError as error:
        raise ValueError('Malformed update archive signature') from error
    require(len(decoded) == 64 and base64.b64encode(decoded).decode() == signature,
            'Missing update archive Ed25519 signature')
    return signature


def rollout_policy(candidate, mode):
    if candidate is None:
        require(mode in (None, 'hold'), 'An empty HOLD cannot announce a rollout')
        return 'hold'
    require(mode in (None, 'phased', 'immediate'), 'HOLD must not contain a release candidate')
    return mode or 'phased'


def validate_rollout(path, mode, *, now=None):
    """Validate the generator output without ever rewriting a signed feed."""
    channel = parse_feed(path)
    items = list(channel.iter('item'))
    phases = list(channel.iter(NS + 'phasedRolloutInterval'))
    if mode == 'hold':
        require(not items and not phases and not list(channel.iter('enclosure')), 'HOLD is not empty')
        return
    require(len(items) == 1 and items == channel.findall('item'), 'Unexpected update items')
    item = items[0]
    for tag in ('version', 'shortVersionString', 'minimumSystemVersion'):
        require(len(item.findall(NS + tag)) == 1, 'Ambiguous update identity')
    require(not list(channel.iter(NS + 'criticalUpdate')), 'Critical updates bypass phased rollout')
    if mode == 'immediate':
        require(not phases, 'Unexpected rollout interval in immediate update')
        return
    require(mode == 'phased' and len(phases) == 1 and phases == item.findall(NS + 'phasedRolloutInterval')
            and phases[0].text == str(PHASE_SECONDS), 'Missing or incorrect phased rollout interval')
    require(len(item.findall('pubDate')) == 1, 'A phased update requires one publication date')
    try:
        date = parsedate_to_datetime(item.findtext('pubDate') or '')
    except (TypeError, ValueError, OverflowError) as exc:
        raise ValueError('Invalid rollout date') from exc
    require(date.tzinfo is not None, 'Rollout date must include the time zone')
    age = ((now or datetime.now(timezone.utc)) - date).total_seconds()
    require(-300 <= age < PHASE_SECONDS, 'Stale or future rollout date, regenerate the signed feed')


def prepare_feed(output, tools, tools_archive, *, candidate=None, acceptance=None, rollout=None):
    require(sys.platform == 'darwin', 'Feed signing requires the authorized macOS Keychain')
    require(not output.exists(), 'Output already exists; preserve the previous signed feed')
    require((candidate is None) == (acceptance is None), 'Release feed needs both candidate and acceptance')
    mode = rollout_policy(candidate, rollout)
    channel = runtime.load_channel_config()
    report, public = None, None
    if candidate is not None:
        # This reruns the real gate, including all evidence hashes and the new
        # actual automatic-update cycle. Only website readback may remain NOT_RUN.
        report = release.final_gate(candidate, acceptance, prepublish=True)
        require(report['decision'] == 'READY_FOR_PUBLIC_READBACK', 'Candidate is not ready for public readback')
        name = f'Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip'
        expected = report['artifacts'].get(name)
        require(expected is not None, 'Final Host archive is absent')
        verify_host_archive(candidate / name, candidate / 'Nearpane.app')
        public = public_host_asset(report, expected)
    verify_tools(tools, tools_archive, channel)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='nearpane-signed-feed-', dir=output.parent) as directory:
        work = Path(directory)
        feed = work / 'appcast.xml'
        account = channel['keychainAccount']
        if report is None:
            feed.write_text('<?xml version="1.0" encoding="utf-8"?>\n'
                            '<rss version="2.0"><channel><title>Nearpane</title>'
                            '<link>https://nearpane.com</link>'
                            '<description>Nearpane updates. No release is available.</description>'
                            '<language>zh-CN</language></channel></rss>\n')
            run_tool(tools, 'sign_update', '--account', account, feed)
        else:
            archives = work / 'archives'; archives.mkdir()
            archive = archives / name
            shutil.copyfile(candidate / name, archive)
            require(sha(archive) == public['sha256'], 'Staged update archive changed')
            options = ['--phased-rollout-interval', str(PHASE_SECONDS)] if mode == 'phased' else []
            run_tool(tools, 'generate_appcast', '--account', account, *options,
                     '--download-url-prefix', PUBLIC_BASE + '/', '--maximum-versions', '1',
                     '--maximum-deltas', '0', '--versions', str(release.BUILD),
                     '--link', 'https://nearpane.com', '-o', feed, archives)
        signature = validate_feed(feed, public)
        validate_rollout(feed, mode)
        run_tool(tools, 'sign_update', '--account', account, '--verify', feed)
        if report is not None:
            run_tool(tools, 'sign_update', '--account', account, '--verify', archive, signature)
        receipt = {'format': 1, 'scope': 'signed_feed_preparation_not_publication',
                   'decision': 'HOLD' if report is None else 'READY_FOR_PUBLIC_READBACK',
                   'rollout': mode, 'phasedRolloutInterval': PHASE_SECONDS if mode == 'phased' else None,
                   'feedURL': channel['feedURL'], 'feedSHA256': sha(feed), 'feedByteCount': feed.stat().st_size,
                   'itemCount': 0 if report is None else 1, 'signatureVerification': 'PASS',
                   'publicKey': channel['ed25519PublicKey'], 'sparkleVersion': runtime.PIN['version'],
                   'publishingToolsArchiveSHA256': TOOLS_SHA256, 'privateKeyStorage': 'macOS_Keychain',
                   'sourceRevision': None if report is None else report['sourceRevision'],
                   'acceptanceSHA256': None if report is None else report['acceptanceSHA256'],
                   'publicHostReadback': public}
        output.mkdir(mode=0o700)
        shutil.copyfile(feed, output / 'appcast.xml')
        release.write_json(output / 'appcast-verification.json', receipt)
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tools-dir', type=Path, required=True)
    parser.add_argument('--tools-archive', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--candidate', type=Path, help='Omit for a signed empty HOLD feed')
    parser.add_argument('--acceptance', type=Path, help='Candidate acceptance receipt including the independent product review')
    parser.add_argument('--rollout', choices=('phased', 'immediate', 'hold'),
                        help='Candidate default: daily Sparkle phases. Explicit immediate for urgent fixes. '
                             'Omit candidate and acceptance for a signed empty HOLD.')
    args = parser.parse_args()
    result = prepare_feed(args.output.absolute(), args.tools_dir.resolve(), args.tools_archive.absolute(),
                          rollout=args.rollout, candidate=args.candidate.resolve() if args.candidate else None,
                          acceptance=args.acceptance.resolve() if args.acceptance else None)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.SubprocessError, tarfile.TarError, zipfile.BadZipFile) as error:
        sys.exit('Nearpane appcast: ' + str(error))
