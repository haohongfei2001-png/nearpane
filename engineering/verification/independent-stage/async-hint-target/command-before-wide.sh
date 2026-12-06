python3 - <<'PY'
import subprocess,time,json,os,hashlib,datetime
from pathlib import Path
root=Path('/tmp/nearpane-pr16-20261129-e070')
manifest=json.loads(Path('/tmp/nearpane-pr16-r4-observation-source.json').read_text())
for f in manifest['files']:assert hashlib.sha256((root/f['path']).read_bytes()).hexdigest()==f['sha256']
log=Path('/tmp/nearpane-pr16-fingerprint-before.log');xml=Path('/tmp/nearpane-pr16-fingerprint-before.xml')
cmd=['/bin/bash','scripts/test.sh','--jobs','4','--xunit-output',str(xml)]
env=os.environ.copy();env['PATH']='/Users/hhf/Documents/GitHub/nearpane/build/window-engine/toolchain/portable/bin:'+env['PATH'];env['NEARPANE_RUN_ID']='pr16-native';env['NEARPANE_FOUNDATION_ONLY']='1'
assert subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip()=='78bf65d7a958cbcde63122bc2111c18464eb0262'
assert not subprocess.check_output(['git','status','--porcelain'],cwd=root,text=True).strip()
started=time.time();stamp=datetime.datetime.now(datetime.timezone.utc).isoformat()
print(json.dumps({'started':stamp,'base':manifest['base'],'files':len(manifest['files']),'log':str(log),'xml':str(xml)}),flush=True)
with log.open('wb') as out:r=subprocess.run(cmd,cwd=root,env=env,stdout=out,stderr=subprocess.STDOUT)
receipt={'started':stamp,'elapsedSeconds':time.time()-started,'exitCode':r.returncode,'command':cmd,'base':manifest['base'],'includedParentCommit':manifest['includedParentCommit'],'files':manifest['files'],'log':str(log),'xml':str(xml)}
if xml.exists():receipt['xmlSHA256']=hashlib.sha256(xml.read_bytes()).hexdigest()
Path('/tmp/nearpane-pr16-fingerprint-before-receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(json.dumps({'exitCode':r.returncode,'elapsedSeconds':receipt['elapsedSeconds'],'xmlExists':xml.exists()}),flush=True)
if r.returncode: print('\n'.join(log.read_text(errors='replace').splitlines()[-100:]))
PY
