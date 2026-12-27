#!/usr/bin/env python3
"""Qualify a Stable development artifact for *isolated* module use.

The expected source and outer SHA-256 must come from the successful Actions
run's metadata, not from a ZIP's own claims. This verifies recorded native
qualification and exact bytes; it does not perform macOS signature verification
or grant release/installation permission. Never use this for a production feed.
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import sys
import zipfile

# Bound the carrier separately from the embedded app. The debug
# build includes Chromium, the voice runtime and native evidence images.
MAX_APP_ZIP = 256 * 1024 * 1024
MAX_CARRIER = MAX_APP_ZIP + 64 * 1024 * 1024
PREFIX = 'stable-development/'
APP = 'Nearpane.app/Contents/'
MODULES = {
    'com.holdsnow.nearpane.lyrictile': 'lyrics',
    'com.holdsnow.nearpane.riftlet': 'riftlet',
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def member(archive, name, limit=128 * 1024 * 1024):
    matches = [entry for entry in archive.infolist() if entry.filename == name]
    require(len(matches) == 1, 'Missing or ambiguous member: ' + name)
    entry = matches[0]
    require(not entry.is_dir() and 0 < entry.file_size <= limit, 'Unexpected member size: ' + name)
    return archive.read(entry)


def qualify(path, source, expected_outer_sha, release_record, version='0.0.16', build=137):
    require(re.fullmatch(r'[0-9a-f]{40}', source), 'Expected a full source revision')
    require(re.fullmatch(r'\d+\.\d+\.\d+', version), 'Expected a source-defined release version')
    require(type(build) is int and build > 0, 'Expected a source-defined positive build number')
    expected_outer_sha = expected_outer_sha.removeprefix('sha256:')
    require(re.fullmatch(r'[0-9a-f]{64}', expected_outer_sha), 'Expected the Actions artifact digest')
    require(0 < path.stat().st_size <= MAX_CARRIER, 'Artifact too large')
    data = path.read_bytes()
    require(sha(data) == expected_outer_sha, 'Actions artifact digest mismatch')
    published = next(item for item in release_record['publicReleases']
                     if item['tag'] == 'nearpane-modules-0.0.12-132')['assets']
    with zipfile.ZipFile(io.BytesIO(data)) as outer:
        require(member(outer, PREFIX + 'source-revision.txt', 100).decode().strip() == source,
                'Source revision mismatch')
        report = json.loads(member(outer, PREFIX + 'development-modules.json', 64 * 1024))
        require((report['sourceRevision'], report['hostBuild'], report['fixtureBuild']) == (source, build, 132),
                'Unexpected development module receipt identity')
        require(set(report['archives']) == set(MODULES), 'Missing or unexpected module receipt')
        package = json.loads(member(outer, PREFIX + 'package/package-verification.json', 128 * 1024))
        require((package['sourceRevision'], package['sourceState'], package['version'], package['build'],
                 package['signing'], package['decision']) ==
                (source, 'clean', version, build, 'ADHOC_ENGINEERING_ONLY', 'HOLD'),
                'Not the expected isolated engineering candidate')
        current = tuple(map(int, version.split('.'))) >= (0, 0, 23)
        log_name = 'conditional-recovery.log' if current else 'development-modules.log'
        log = member(outer, PREFIX + log_name, 1024 * 1024).decode()
        extra = ('firstSwitchAfterOfflineRecoveryAcceptsOnePressAndKeepsTheRestoredModule',
                 'recoveryControlsStayVisibleOnTheOwnedNativeFullscreenSpace') if current else (
                 'signed133CanStartOfflineAndAChangedResourceCannot',
                 'signed134CanStartOfflineAndAChangedResourceCannot')
        for test in ('isolatedDevelopmentModulesKeepTheirPublishedSeals',
                     'signed132CanStartOfflineAndAChangedResourceCannot', *extra):
            require(re.search(r'(?m)^✔ Test ' + test + r'\(\) passed after ', log), 'No passing module test: ' + test)
        suites = r'[1-9][0-9]*' if current else '2'
        require(re.search(r'(?m)^✔ Test run with 4 tests in ' + suites + r' suites passed after ', log),
                'Module qualification did not complete')
        binary = member(outer, PREFIX + 'Nearpane-Stable-development-only.zip', MAX_APP_ZIP)
        fact = package['artifacts'][f'Nearpane-{version}-{build}-arm64.zip']
        require((len(binary), sha(binary)) == (fact['byteCount'], fact['sha256']), 'Inner app ZIP mismatch')
        with zipfile.ZipFile(io.BytesIO(binary)) as app:
            info = plistlib.loads(member(app, APP + 'Info.plist', 128 * 1024))
            require((info['CFBundleIdentifier'], info['CFBundleShortVersionString'], info['CFBundleVersion'],
                     info['NearpaneSourceRevision'], info['NearpaneSourceState']) ==
                    ('com.holdsnow.nearpane.alpha', version, str(build), source, 'clean'), 'App identity mismatch')
            executable = member(app, APP + 'MacOS/NearpaneHost')
            host_sha = sha(executable)
            require(host_sha == package['app']['executableSHA256'], 'Host executable mismatch')
            require(package['app']['binaries']['Contents/MacOS/NearpaneHost']['architectures'] == ['arm64'],
                    'Unexpected Host architecture')
            verified = {}
            for module, slug in MODULES.items():
                preinstalled = slug == 'lyrics' or current
                name = 'Nearpane-0.0.12-132-' + slug + '.zip'
                pin = published[name]
                sealed = report['archives'][module]
                require((sealed['archive'], sealed['sha256'], sealed['developerID'], sealed['inputs'], sealed['preinstalled']) ==
                        (name, pin['sha256'], 'PASS', 'PASS', preinstalled), 'Unqualified module receipt: ' + module)
                seed = member(app, APP + 'Resources/DevelopmentModules/' + name, 8 * 1024 * 1024)
                require((len(seed), sha(seed)) == (pin['byteCount'], pin['sha256']), 'Signed seed differs: ' + name)
                verified[module] = {'archive': name, 'sha256': sha(seed), 'byteCount': len(seed)}
    return {'status': 'PASS', 'scope': 'recorded isolated DEBUG module qualification; not release approval',
            'sourceRevision': source, 'version': version, 'build': build,
            'fixtureBuild': 132, 'signing': 'ADHOC_ENGINEERING_ONLY',
            'artifactSHA256': expected_outer_sha, 'appZipSHA256': sha(binary),
            'appZipBytes': len(binary), 'hostSHA256': host_sha, 'modules': verified}, binary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('artifact', type=Path)
    parser.add_argument('--source', required=True)
    parser.add_argument('--artifact-sha256', required=True)
    parser.add_argument('--version', default='0.0.16', help='Expected version from the checked-out source, not the artifact')
    parser.add_argument('--build', type=int, default=137, help='Expected build from the checked-out source, not the artifact')
    parser.add_argument('--output', type=Path, help='Write the verified inner ZIP to a new file, never overwrite')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    try:
        record = json.loads((root / 'docs/release/0.0.12/UPDATE-RELEASE.json').read_bytes())
        result, binary = qualify(args.artifact, args.source, args.artifact_sha256, record, args.version, args.build)
        if args.output:
            with args.output.open('xb') as stream:
                stream.write(binary)
        print(json.dumps(result, indent=2, sort_keys=True))
        return 0
    except (OSError, ValueError, KeyError, TypeError, StopIteration, zipfile.BadZipFile) as exc:
        print(json.dumps({'status': 'FAIL', 'reason': str(exc)}), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
