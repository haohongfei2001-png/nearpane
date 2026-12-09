import fcntl,json,os,subprocess,sys,time
from pathlib import Path
r=Path('/private/tmp/nearpane009-validation');ui=Path('/Users/hhf/Documents/Codex/2026-12-08/1-nearpane-macos-api-2-nearpane/work/ui')
sys.path.insert(0,str(ui));import profile
marker=ui/'pause-worker';tag='notebook-focus-lifecycle-'+str(os.getpid());guard=(ui/'ui-lease.lock').open('a+');owned=False;prior=None
out={'startedUTC':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime()),'scope':'self-owned offscreen FocusState lifecycle probe, no product actions or system keyboard'}
def action(v,name):
 p=r/(name+'-request.json');p.write_text(json.dumps(v));c=subprocess.run([str(r/'native-control'),str(p)],capture_output=True,text=True,timeout=10);return json.loads(c.stdout or '{}')
try:
 fcntl.flock(guard,fcntl.LOCK_EX|fcntl.LOCK_NB);s=profile.coexist.current()
 out['preflight']={'installed':len(s.get('installed',[])),'other':len(s.get('other',[])),'externalMarker':s.get('externalMarker')}
 assert not s.get('other') and not s.get('externalMarker'),'Another validation is active'
 with marker.open('x') as f:f.write(tag)
 owned=True;prior=action({'operation':'permissions'},'notebook-focus-prior')
 c=subprocess.run([str(r/'notebook-focus-lifecycle')],capture_output=True,text=True,timeout=15)
 out['exitCode']=c.returncode;out['stdout']=c.stdout;out['stderr']=c.stderr
finally:
 if prior and prior.get('frontPID'):out['restore']=action({'operation':'activate','pid':prior['frontPID'],'bundlePath':prior['frontBundle']},'notebook-focus-restore')
 if owned and marker.exists() and marker.read_text()==tag:marker.unlink()
 guard.close();out['finishedUTC']=time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime());(r/'notebook-focus-lifecycle.json').write_text(json.dumps(out,indent=2)+'\n')
print(json.dumps(out))
