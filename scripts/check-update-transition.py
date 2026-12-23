#!/usr/bin/env python3
"""NP-020-UPDATE-ROLLOUT. Offline comparison of a staged appcast and public snapshots.

Use prepare-update-appcast.py to create a fresh signed directory. Use --rollout hold
with no candidate to stop new offers. Archive the outgoing feed and this command's
JSON before replacing the public feed through the usual release process. To recover,
prepare a verified higher build (default phased or urgent --rollout immediate) and
pass the saved --withdrawn feed and --hold-report JSON. Pass --readback to compare
the bytes retrieved after deployment. Always retain the original --current snapshot.

No signing, publication, network or Keychain access. The input receipts are trusted
outputs of the release tools. This comparison is not independent signature validation.
A HOLD cannot recall previously downloaded installers or disable direct downloads.
"""
import argparse
import importlib.util
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location('appcast', Path(__file__).with_name('prepare-update-appcast.py'))
appcast = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appcast)
require = appcast.require


def digest(path):
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size < 1_000_000,
            'Expected a regular, bounded snapshot or receipt')
    return appcast.sha(path)


def read_report(path):
    digest(path)
    value = json.loads(path.read_bytes())
    require(isinstance(value, dict), 'Invalid report')
    return value


def version_pair(path):
    channel = appcast.parse_feed(path)
    items = list(channel.iter('item'))
    require(len(items) == 1 and items == channel.findall('item'), 'Expected one previous release')
    item = items[0]
    version_tag, build_tag = appcast.NS + 'shortVersionString', appcast.NS + 'version'
    version, build = item.findtext(version_tag) or '', item.findtext(build_tag) or ''
    require(len(item.findall(version_tag)) == len(item.findall(build_tag)) == 1 and
            re.fullmatch(r'(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}', version) and
            re.fullmatch(r'[1-9][0-9]*', build), 'Invalid previous version or build')
    return tuple(map(int, version.split('.'))), int(build)


def prepared_feed(directory, hold):
    feed = directory / 'appcast.xml'
    receipt = read_report(directory / 'appcast-verification.json')
    channel = appcast.runtime.load_channel_config()
    sha = digest(feed)
    require(receipt.get('format') == 1 and receipt.get('scope') == 'signed_feed_preparation_not_publication'
            and receipt.get('feedURL') == channel['feedURL'] and receipt.get('publicKey') == channel['ed25519PublicKey']
            and receipt.get('sparkleVersion') == appcast.runtime.PIN['version']
            and receipt.get('publishingToolsArchiveSHA256') == appcast.TOOLS_SHA256
            and receipt.get('signatureVerification') == 'PASS' and receipt.get('feedSHA256') == sha
            and receipt.get('feedByteCount') == feed.stat().st_size, 'Feed differs from the trusted preparation receipt')
    public = receipt['publicHostReadback']
    mode = receipt['rollout']
    require(receipt['phasedRolloutInterval'] == (appcast.PHASE_SECONDS if mode == 'phased' else None),
            'Rollout metadata mismatch')
    if hold:
        require(mode == 'hold' and receipt['decision'] == 'HOLD' and receipt['itemCount'] == 0
                and public is None and receipt['sourceRevision'] is None and receipt['acceptanceSHA256'] is None,
                'Expected an empty HOLD')
    else:
        url = f'{appcast.PUBLIC_BASE}/Nearpane-{appcast.release.VERSION}-{appcast.release.BUILD}-arm64.zip'
        require(mode in ('phased', 'immediate') and receipt['decision'] == 'READY_FOR_PUBLIC_READBACK'
                and receipt['itemCount'] == 1 and isinstance(public, dict) and public['anonymousReadback'] == 'PASS'
                and public['url'] == url and type(public['byteCount']) is int and public['byteCount'] > 0
                and re.fullmatch('[0-9a-f]{64}', public['sha256']) and re.fullmatch('[0-9a-f]{40}', receipt['sourceRevision'])
                and re.fullmatch('[0-9a-f]{64}', receipt['acceptanceSHA256']), 'Missing release acceptance or public asset')
    appcast.validate_feed(feed, public)
    appcast.validate_rollout(feed, mode)
    return feed, sha, mode, receipt


def upgrade_modes(paths, old_build, new_build, receipt):
    """Check private-upgrade-smoke.py reports for the actual previous public build."""
    smoke = importlib.util.spec_from_file_location(
        'upgrade', Path(__file__).parent / 'acceptance/private-upgrade-smoke.py')
    upgrade = importlib.util.module_from_spec(smoke)
    smoke.loader.exec_module(upgrade)
    upgrade.select_baseline(str(old_build))
    modes = set()
    for path in paths:
        evidence = read_report(path)
        mode = evidence.get('installMode')
        require(mode in ('on-quit', 'immediate', 'recovery') and mode not in modes, 'Unexpected or repeated install mode')
        baseline, target = evidence['baseline'], evidence['target']
        require(evidence['sourceBuild'] == baseline['build'] == old_build
                and evidence['targetBuild'] == target['build'] == new_build
                and evidence['productSourceRevision'] == target['source'] == receipt['sourceRevision']
                and target['archiveSHA256'] == receipt['publicHostReadback']['sha256']
                and baseline['source'] == upgrade.BASE_SOURCE and baseline['archiveSHA256'] == upgrade.BASE_SHA
                and baseline['executableSHA256'] == upgrade.BASE_EXE, 'Smoke report is for a different upgrade')
        checks = ['updatedNormalOpenProfileAndNotebookReadback', 'updatedNormalExitAndWriterRelease']
        replacement = f'samePathExactNotarized{new_build}Replacement'
        status = f'PASS_REAL_SPARKLE_PRIVATE_{old_build}_TO_{new_build}'
        if mode == 'on-quit':
            checks.extend(['oldNormalExitAndWriterRelease', replacement + 'AndDataPreserved'])
        else:
            checks.append(replacement)
            status += '_IMMEDIATE'
        if mode == 'recovery':
            status += '_AFTER_CANCEL_AND_HTTP503'
            checks.extend(['realDownloadCancelPreservesPredecessorAndData', 'realHTTP503PreservesPredecessorAndData',
                           'failedUpdateNormalExitAndWriterRelease', 'failedUpdateNormalRestartAndNotebookReadback',
                           'realRetryAfterCancelAndHTTP503CompletesUpgrade'])
        require(evidence['status'] == status and evidence['productOutcome'] == 'PASS'
                and evidence['productionFeedChanged'] is False and evidence['signingPolicyChanged'] is False
                and evidence['forceTerminationUsed'] is False and evidence['finishedAt']
                and all(evidence['checks'].get(key) == 'PASS' for key in checks),
                'Incomplete installation, recovery or notebook readback')
        modes.add(mode)
    require(len(modes) == 3, 'Expected three modes using one predecessor')
    return sorted(modes)


def compare(action, current, prepared, *, withdrawn=None, hold_report=None, readback=None, smoke=None):
    require(action in ('hold', 'release', 'recover'), 'Invalid transition')
    before = digest(current)
    feed, after, mode, receipt = prepared_feed(prepared, action == 'hold')
    require(before != after, 'No change in the feed')
    previous = current
    if action == 'recover':
        require(withdrawn and hold_report, 'Recovery requires the withdrawn feed and HOLD report')
        appcast.validate_rollout(current, 'hold')
        history = read_report(hold_report)
        require(history.get('action') == 'hold' and history.get('currentSHA256') == digest(withdrawn)
                and history.get('nextSHA256') == before, 'HOLD history does not match both snapshots')
        previous = withdrawn
    else:
        require(not withdrawn and not hold_report, 'Only recovery accepts HOLD history')
    # Allow a stop even when the outgoing feed is malformed. Never infer a
    # safe version floor from malformed bytes when offering another update.
    if action != 'hold':
        old_version, old_build = version_pair(previous)
        new_version, new_build = version_pair(feed)
        require(new_version >= old_version and new_build > old_build, 'Recovery or release must advance the build without downgrade')
        modes = upgrade_modes(smoke, old_build, new_build, receipt) if smoke else []
    else:
        require(not smoke, 'HOLD does not require upgrade evidence')
        modes = []
    if readback:
        require(digest(readback) == after, 'Readback does not match the prepared feed')
    return {'scope': 'offline_feed_comparison', 'action': action, 'rollout': mode,
            'checkedUpgradeModes': modes, 'currentSHA256': before, 'nextSHA256': after, 'readback': 'MATCH' if readback else 'NOT_CHECKED'}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('action', choices=('hold', 'release', 'recover'))
    parser.add_argument('--current', type=Path, required=True)
    parser.add_argument('--prepared', type=Path, required=True)
    parser.add_argument('--withdrawn', type=Path)
    parser.add_argument('--hold-report', type=Path)
    parser.add_argument('--readback', type=Path)
    parser.add_argument('--smoke', type=Path, nargs=3, metavar='REPORT',
                        help='Compare immediate, on-quit and recovery upgrade-smoke.json receipts for the actual '
                             'outgoing build. Omit for feed comparison alone (checkedUpgradeModes will be empty).')
    args = parser.parse_args()
    print(json.dumps(compare(**vars(args)), indent=2))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, ET.ParseError) as error:
        sys.exit('Nearpane update transition: ' + str(error))
