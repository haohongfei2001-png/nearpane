python3 - <<'PY'
import subprocess,time,json,os,hashlib,datetime,xml.etree.ElementTree as ET
from pathlib import Path
root=Path('/tmp/nearpane-pr16-20261129-e070')
base='78bf65d7a958cbcde63122bc2111c18464eb0262'
head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip()
assert head==base
assert subprocess.check_output(['git','status','--porcelain'],cwd=root,text=True).strip()
manifest=json.loads(Path('/tmp/nearpane-pr16-revocation-source.json').read_text())
for f in manifest['files']: assert hashlib.sha256((root/f['path']).read_bytes()).hexdigest()==f['sha256']
pattern='|'.join(('IndependentStage','StageGroup','StageWindow','StageHost','EngineABI','NativeMinimize','AppleStageMinimize','OrdinaryDesktopMembership','StageCreationFocus','StagePhysicalReadBatch','SpaceInventoryTests','SpacesWorkerLifecycleTests','NativeSidebarNavigationTests','DesktopPreviewContinuityTests','DesktopReaderFrameTests','DesktopOverviewReaderTests','MissionControlReaderSchedulingTests','SystemWindowDispatchTests'))
log=Path('/tmp/nearpane-pr16-revocation-ci.log'); xml=Path('/tmp/nearpane-pr16-revocation-ci.xml')
cmd=['/bin/bash','scripts/test.sh','--jobs','4','--filter',pattern,'--xunit-output',str(xml)]
env=os.environ.copy(); env['PATH']='/Users/hhf/Documents/GitHub/nearpane/build/window-engine/toolchain/portable/bin:'+env['PATH']; env['NEARPANE_RUN_ID']='pr16-native'; env['NEARPANE_FOUNDATION_ONLY']='1'
assert hashlib.sha256((root/manifest['unchangedOriginalResponseTests']['path']).read_bytes()).hexdigest()==manifest['unchangedOriginalResponseTests']['sha256']
started=time.time(); stamp=datetime.datetime.now(datetime.timezone.utc).isoformat()
print(json.dumps({'started':stamp,'actualTestedHead':head,'scope':'CI original filter','log':str(log)}),flush=True)
with log.open('wb') as out: r=subprocess.run(cmd,cwd=root,env=env,stdout=out,stderr=subprocess.STDOUT)
receipt={'started':stamp,'elapsedSeconds':time.time()-started,'exitCode':r.returncode,'command':cmd,'actualTestedHead':head,'workingTreeClean':False,'includedParentCommit':manifest['includedParentCommit'],'unchangedOriginalResponseTests':manifest['unchangedOriginalResponseTests'],'files':manifest['files'],'log':str(log),'xml':str(xml)}
if xml.exists():
 receipt['xmlSHA256']=hashlib.sha256(xml.read_bytes()).hexdigest()
 cases=ET.parse(xml).findall('.//testcase')
 receipt['tests']={'total':len(cases),'failures':[{'class':c.get('classname'),'name':c.get('name'),'message':c.find('failure').get('message')} for c in cases if c.find('failure') is not None],'errors':sum(c.find('error') is not None for c in cases),'skipped':sum(c.find('skipped') is not None for c in cases)}
Path('/tmp/nearpane-pr16-revocation-ci-receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(json.dumps({k:v for k,v in receipt.items() if k in ('elapsedSeconds','exitCode','actualTestedHead','tests')}),flush=True)
if r.returncode: print('\n'.join(log.read_text(errors='replace').splitlines()[-50:]))
raise SystemExit(r.returncode)
PY
