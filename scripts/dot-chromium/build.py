"""Build the optional, isolated 0.0.19 arm64 development panel. No installation."""
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

src = Path(__file__).resolve().parent
out = src.parents[1] / '.build' / 'dot'
out.mkdir(parents=True, exist_ok=True)
os.chdir(out)
offline = sys.argv[1:] == ['--fixture']
first = sys.argv[1:] == ['--first-login']
if not (offline or first or not sys.argv[1:]):
    raise SystemExit('usage: build.py [--fixture | --first-login]')
tag = 'v45.8.2'
archive = Path(f'electron-{tag}-darwin-arm64.zip')
digest = '4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e'
if not archive.exists():
    subprocess.run(['curl', '-fLsS', '--retry', '2', '-o', str(archive),
                    f'https://github.com/electron/electron/releases/download/{tag}/{archive}'], check=True)
if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    raise SystemExit('Electron release digest mismatch')
tools = Path('toolkit')
tools.mkdir(exist_ok=True)
for f in ('package.json','package-lock.json'):
    shutil.copyfile(src / f, tools / f)
subprocess.run(['npm','ci','--ignore-scripts','--no-fund','--no-audit','--prefer-offline'], cwd=tools, check=True)
target = Path('qa' if offline else 'first' if first else 'live')
target.mkdir(exist_ok=True)
name = 'Nearpane Dot QA' if offline else 'Nearpane Dot First Login' if first else 'Nearpane Dot'
identifier = 'com.holdsnow.nearpane.dot-chromium' + ('.fixture' if offline else '.first-login' if first else '')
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
(code / 'package.json').write_text('{"main":"main.cjs","name":"nearpane-dot","version":"0.0.19"}')
for f in ('main.cjs','policy.cjs','controls.html','controls.cjs'):
    shutil.copyfile(src / f, code / f)
if offline:
    from fixture import prepare
    prepare(code)
if first:
    from first_login import prepare
    prepare(code)
javascript = """
import { createPackage, getRawHeader } from '@electron/asar'
import { flipFuses, FuseV1Options as F, FuseVersion } from '@electron/fuses'
import { createHash } from 'node:crypto'
const [app, code] = process.argv.slice(1)
const path = app + '/Contents/Resources/app.asar'
await createPackage(code,path)
await flipFuses(app, {
 version: FuseVersion.V1, [F.RunAsNode]: false, [F.EnableCookieEncryption]: true,
 [F.EnableNodeOptionsEnvironmentVariable]: false, [F.EnableNodeCliInspectArguments]: false,
 [F.EnableEmbeddedAsarIntegrityValidation]: true, [F.OnlyLoadAppFromAsar]: true,
 [F.GrantFileProtocolExtraPrivileges]: false
})
console.log(createHash('sha256').update(getRawHeader(path).headerString).digest('hex'))
"""
hash_value = subprocess.check_output(['node','--input-type=module','-e',javascript,
                                      app.absolute(), code.absolute()], cwd=tools, text=True).strip()
assert len(hash_value) == 64
def update(bundle, changes):
    p = bundle / 'Contents/Info.plist'
    info = plistlib.loads(p.read_bytes())
    info.update(changes)
    p.write_bytes(plistlib.dumps(info))

update(app, dict(CFBundleIdentifier=identifier, CFBundleDisplayName=name, LSUIElement=True,
                 CFBundleName=name, ElectronAsarIntegrity={'Resources/app.asar':
                 {'algorithm':'SHA256','hash':hash_value}}))
ent = target / 'jit.plist'
ent.write_bytes(plistlib.dumps({'com.apple.security.cs.allow-jit': True}))
identity = os.environ['NEARPANE_SIGN_IDENTITY']
def sign(path, jit=False):
    subprocess.run(['codesign','--sign',identity,'--force','--options','runtime','--timestamp=none',
                    *(['--entitlements',ent] if jit else []), path], check=True)

frameworks = app / 'Contents/Frameworks'
for binary in frameworks.rglob('*'):
    if binary.is_file() and (binary.suffix == '.dylib' or binary.name in
                             ('ShipIt','chrome_crashpad_handler','app_shim_loader')):
        sign(binary)
for framework in frameworks.glob('*.framework'):
    sign(framework)
for helper in frameworks.glob('*.app'):
    suffix = helper.stem.replace('Electron Helper','').strip(' ()').lower()
    update(helper, {'CFBundleIdentifier': identifier + '.helper' + ('.'+suffix if suffix else '')})
    sign(helper, True)
sign(app, True)
subprocess.run(['codesign','--verify','--deep','--strict',app],check=True)
print('Verified', app)
