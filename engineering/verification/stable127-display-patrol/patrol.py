"""Observe the signed release in a disposable, hosted GUI. Never run on a user workstation."""
from pathlib import Path
import datetime, hashlib, json, os, plistlib, platform, shutil, subprocess as sp, sys, time
base=Path(__file__).resolve().parent
out=Path(os.environ['RUNNER_TEMP'])/'nearpane-display-receipts'
out.mkdir(exist_ok=True)
def record(event,**data):
    with (out/'observations.jsonl').open('a') as f:
        print(json.dumps(dict(event=event,utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),**data),ensure_ascii=False),file=f,flush=True)
def command(args,**opts):return sp.run(list(map(str,args)),text=True,capture_output=True,timeout=opts.pop('timeout',12),**opts)
def main():
    assert os.geteuid()!=0 and os.environ['RUNNER_ENVIRONMENT']=='github-hosted' and os.environ['RUNNER_OS']=='macOS' and os.environ['USER']=='runner'
    app=Path('/Applications/Nearpane.app')
    bundle=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    executable=app/'Contents/MacOS/NearpaneHost'
    digest=hashlib.sha256(executable.read_bytes()).hexdigest()
    sig=command(['codesign','--verify','--deep','--strict',app],timeout=30)
    authority=command(['codesign','-dv','--verbose=4',app]).stderr
    ok=(digest=='319f25ad2c0fa3e2e8d2fd441a3d385eb80d7d83e883e4ec85cd49998ff4b993' and sig.returncode==0 and 'TeamIdentifier=ZB9D4T66QB' in authority and bundle.get('NearpaneSourceRevision')=='454d67e0e26c2c8efcc51f3129ac598c5c95177f' and bundle.get('CFBundleShortVersionString')=='0.0.7' and str(bundle['CFBundleVersion'])=='127')
    record('identity',sha256=digest,verified=ok,architecture=platform.machine(),version=bundle.get('CFBundleShortVersionString'),build=bundle.get('CFBundleVersion'),source=bundle.get('NearpaneSourceRevision'),os=command(['sw_vers']).stdout,deepSigned=sig.returncode==0)
    if not ok:raise RuntimeError('release identity mismatch')
    ax=out.parent/'np-ax';tool=out.parent/'np-display'
    def rows():
        r=command([ax,'tree'],timeout=7)
        return json.loads(r.stdout) if r.returncode==0 else []
    def press(k):return command([ax,'press',k],timeout=6).returncode==0
    def element(es,k):return next((e for e in es if e.get('id')==k),{})
    def choose():
        current=rows()
        if not element(current,'nearpane-main-window'):press('openMainWindow');time.sleep(.3)
        current=rows()
        if not element(current,'main-nav-settings'):
            for text in ['稍后','以后再说','稍后再说']:
                if any(text in (e.get('title'),e.get('desc')) for e in current):press(text);break
        press('main-nav-settings');time.sleep(.25);press('settings-nav-displays');time.sleep(.25)
        before=element(rows(),'sidebar-display')
        if not before or not press('sidebar-display'):return {'reached':False}
        time.sleep(.2)
        options=[r for r in rows() if r.get('role')=='AXMenuItem']
        marker=next((r for r in options if any('864' in str(r.get(k,'')) and '440' in str(r.get(k,'')) for k in ('title','desc','value'))),None)
        if not marker:
            command([out.parent/'np-key',str(pid),'key','53']);return {'reached':True,'options':[r.get('title') or r.get('desc') or str(r.get('value','')) for r in options if '显示器' in str(r)],'picked':False}
        key=marker.get('title') or marker.get('desc')
        changed=bool(key and press(key));time.sleep(.4)
        return {'reached':True,'previous':before.get('value'),'picked':changed,'selected':element(rows(),'sidebar-display').get('value'),'option':key}
    command(['open','-gj','-a',app],check=True)
    pid=0
    for _ in range(50):
        hit=command(['pgrep','-x','NearpaneHost']).stdout.strip().splitlines()
        if len(hit)==1:pid=int(hit[0]);break
        time.sleep(.2)
    if not pid:raise RuntimeError('signed application did not start or was not unique')
    rights=json.loads(command([ax,'probe']).stdout);record('rights',signals=rights)
    for trial in range(1,6):
        for layout in ('landscape','portrait'):
            case=out/(str(trial)+'-'+layout);case.mkdir()
            with (case/'changes.jsonl').open('w') as events:
                proc=sp.Popen([tool,str(pid),layout,case],stdout=events)
                try:
                    for _ in range(42):
                        if (case/'ready').is_file() or proc.poll() is not None:break
                        time.sleep(.15)
                    selection={'reason':'cloud AX permission unavailable'} if not rights.get('ax') else {'reason':'no second display'}
                    if (case/'ready').is_file() and rights.get('ax'):
                        try:selection=choose()
                        except Exception as e:selection={'failed':str(e)[:220]}
                    (case/'continue').touch()
                    code=proc.wait(timeout=20)
                    record('picker',trial=trial,layout=layout,code=code,selection=selection)
                finally:
                    if proc.poll() is None:proc.terminate();proc.wait(timeout=5)
            # The allocating process has exited. Independently re-enumerate the real topology.
            time.sleep(.7)
            probe=command([tool,str(pid),'inspect',case])
            (case/'after-exit.jsonl').write_text(probe.stdout)
            if code in (70,71):
                record('virtual-environment-blocked',code=code);break
        else:continue
        break
    if (base/'lyric_options.py').is_file():
        r=command([sys.executable,base/'lyric_options.py',ax,out/'lyric-settings.json'],timeout=100)
        record('isolated-lyric-settings',code=r.returncode,receipt=(out/'lyric-settings.json').is_file())
if __name__=='__main__':main()
