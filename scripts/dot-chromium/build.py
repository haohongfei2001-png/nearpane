"""Build the pinned embedded Chromium component for the native host. No installation."""
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import platform
import fcntl

src = Path(__file__).resolve().parent
out = src.parents[1] / '.build' / 'dot'
out.mkdir(parents=True, exist_ok=True)
sys.path.insert(0, str(src.parent))
from dot_bundle import VERSION, BUNDLE_ID, COMPONENT, SOURCES, profile, MICROPHONE_NOTICE, verify

offline = sys.argv[1:] == ['--fixture']
first = sys.argv[1:] == ['--first-login']
host = Path(sys.argv[2]).resolve() if len(sys.argv) == 3 and sys.argv[1] in ('--embed','--distribution','--preview') else None
distribution = host and sys.argv[1] == '--distribution'
preview = host and sys.argv[1] == '--preview'
if not (offline or first or host or distribution or not sys.argv[1:]):
    raise SystemExit('usage: build.py [--fixture | --first-login | --embed STAGE | --preview STAGE | --distribution STAGE]')
identity = os.environ.get('NEARPANE_SIGN_IDENTITY') or '-'
if offline:
    # A loopback fixture must never prompt for a signing key or OS cookie key.
    identity = '-'
if not host and not offline and identity == '-':
    raise SystemExit('Set NEARPANE_SIGN_IDENTITY for standalone or isolated login tests')
if (distribution or preview) and identity == '-':
    raise SystemExit('A distribution identity is required')
# Cache the pinned inputs but serialize writers in this worktree.
lock = (out / 'build.lock').open('a')
fcntl.flock(lock, fcntl.LOCK_EX)
os.chdir(out)
tag = 'v' + VERSION
arch, digest = {
    'arm64': ('arm64', '4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e'),
    'x86_64': ('x64', '5f24b6b10fdc4c40ca1ff4927cc4f7f29a3743f63230a4970d10c282f5b8ab2f')
}[platform.machine()]
archive = Path(f'electron-{tag}-darwin-{arch}.zip')
def archive_digest(file):
    # Stream the archive instead of allocating its entire 116 MiB at build time.
    result = hashlib.sha256()
    with file.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            result.update(block)
    return result.hexdigest()

def matches(file):
    return file.is_file() and archive_digest(file) == digest

if not matches(archive):
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        download = Path(tmp) / archive.name
        subprocess.run(['curl', '--proto', '=https', '--proto-redir', '=https', '-fLsS', '--retry', '2',
                        '--max-time', '300', '-o', download,
                        f'https://github.com/electron/electron/releases/download/{tag}/{archive}'], check=True)
        if not matches(download):
            raise SystemExit('Electron release digest mismatch')
        download.replace(archive)
tools = Path('toolkit')
tools.mkdir(exist_ok=True)
for f in ('package.json','package-lock.json'):
    shutil.copyfile(src / f, tools / f)
subprocess.run(['npm','ci','--ignore-scripts','--no-fund','--no-audit','--prefer-offline'], cwd=tools, check=True)
target = Path('qa' if offline else 'first' if first else 'live')
if host:
    scratch = tempfile.TemporaryDirectory(dir=out)
    target = Path(scratch.name)
target.mkdir(exist_ok=True)
name = 'Nearpane Dot QA' if offline else 'Nearpane Dot First Login' if first else 'Nearpane Dot'
identifier, package = profile(bool(distribution), identity == '-', preview=bool(preview))
if offline or first:
    identifier = BUNDLE_ID + ('.fixture' if offline else '.first-login')
app = target / (name + '.app')
for folder in (app, target / 'unpacked', target / 'code'):
    if folder.exists():
        shutil.rmtree(folder)
dist = target / 'unpacked'
subprocess.run(['ditto','-x','-k',archive,dist], check=True)
(dist / 'Electron.app').rename(app)
resources = app / 'Contents/Resources'
(resources / 'default_app.asar').unlink(missing_ok=True)
for f in ('LICENSE', 'LICENSES.chromium.html'):
    shutil.copyfile(dist / f, resources / f)
code = target / 'code'
code.mkdir()
(code / 'package.json').write_bytes(package)
for f in SOURCES:
    shutil.copyfile(src / f, code / f)
if offline:
    from fixture import prepare
    prepare(code)
if first:
    from first_login import prepare
    prepare(code)
javascript = """
import { createPackage, getRawHeader } from '@electron/asar'
import { flipFuses, getCurrentFuseWire, FuseState, FuseV1Options as F, FuseVersion } from '@electron/fuses'
import { createHash } from 'node:crypto'
const [app, code, mode] = process.argv.slice(1)
const path = app + '/Contents/Resources/app.asar'
await createPackage(code,path)
await flipFuses(app, {
 version: FuseVersion.V1, [F.RunAsNode]: false,
 // Only the synthetic loopback fixture has no OS cookie key.
 [F.EnableCookieEncryption]: mode !== 'fixture',
 [F.EnableNodeOptionsEnvironmentVariable]: false, [F.EnableNodeCliInspectArguments]: false,
 [F.EnableEmbeddedAsarIntegrityValidation]: true, [F.OnlyLoadAppFromAsar]: true,
 [F.GrantFileProtocolExtraPrivileges]: false
})
const wire = await getCurrentFuseWire(app)
if (wire[F.EnableCookieEncryption] !== (mode === 'fixture' ? FuseState.DISABLE : FuseState.ENABLE)) throw Error('Unexpected cookie encryption setting')
console.log(createHash('sha256').update(getRawHeader(path).headerString).digest('hex'))
"""
hash_value = subprocess.check_output(['node','--input-type=module','-e',javascript,
                                      app.absolute(), code.absolute(), 'fixture' if offline else 'encrypted'], cwd=tools, text=True).strip()
assert len(hash_value) == 64
def update(bundle, changes):
    p = bundle / 'Contents/Info.plist'
    info = plistlib.loads(p.read_bytes())
    info.update(changes)
    p.write_bytes(plistlib.dumps(info))

update(app, dict(CFBundleIdentifier=identifier, CFBundleDisplayName=name, LSUIElement=True,
                 NSMicrophoneUsageDescription=MICROPHONE_NOTICE,
                 CFBundleName=name, ElectronAsarIntegrity={'Resources/app.asar':
                 {'algorithm':'SHA256','hash':hash_value}}))
ent = target / 'jit.plist'
ent.write_bytes(plistlib.dumps({'com.apple.security.cs.allow-jit': True}))

voice_ent = target / 'voice.plist'
voice_ent.write_bytes(plistlib.dumps({'com.apple.security.cs.allow-jit': True,
                                       'com.apple.security.device.audio-input': True}))

def sign(path, jit=False):
    subprocess.run(['codesign','--sign',identity,'--force',
                    *(['--options','runtime'] if identity != '-' else []),
                    '--timestamp' if distribution else '--timestamp=none',
                    *(['--entitlements',voice_ent if path == app or path.name == 'Electron Helper.app' else ent] if jit else []), path], check=True)

frameworks = app / 'Contents/Frameworks'
# Keep the product languages and Chromium's English fallback. Do not
# touch ICU, codecs, snapshot, accessibility assets or licensing notices.
engine = frameworks / 'Electron Framework.framework/Versions/A'
for locale in (engine / 'Resources').glob('*.lproj'):
    if locale.stem.split('_')[0] not in ('en', 'zh'):
        shutil.rmtree(locale)
# macOS uses native Metal. The software Vulkan fallback is not linked by
# Chromium and is not needed for this panel on Apple silicon.
if arch == 'arm64':
    for extra in ('libvk_swiftshader.dylib', 'vk_swiftshader_icd.json'):
        (engine / 'Libraries' / extra).unlink()
for binary in frameworks.rglob('*'):
    if binary.is_file() and (binary.suffix == '.dylib' or binary.name in
                             ('ShipIt','chrome_crashpad_handler','app_shim_loader')):
        sign(binary)
for framework in frameworks.glob('*.framework'):
    sign(framework)
for helper in frameworks.glob('*.app'):
    # Chromium requests this bundle directory when opening a native menu.
    # Create it before signing, without adding files or relaxing the sandbox.
    (helper / 'Contents/Resources').mkdir(exist_ok=True)
    suffix = helper.stem.replace('Electron Helper','').strip(' ()').lower()
    update(helper, {'CFBundleIdentifier': identifier + '.helper' + ('.'+suffix if suffix else '')})
    sign(helper, True)
sign(app, True)
subprocess.run(['codesign','--verify','--deep','--strict',app],check=True)
print('Verified', app)

if host:
    destination = host / COMPONENT
    if distribution:
        # Only replace the verified component in the private output stage.
        verify(host)
        shutil.rmtree(destination)
    elif os.path.lexists(destination):
        raise SystemExit('Refusing to replace an existing dot component')
    subprocess.run(['ditto', app, destination], check=True)
    if not distribution:
        subprocess.run(['plutil', '-insert', 'NearpaneDotChromium', '-bool', 'true', host / 'Contents/Info.plist'], check=True)
    verify(host, distribution=bool(distribution), preview=bool(preview))
    scratch.cleanup()
