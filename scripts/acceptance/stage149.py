from pathlib import Path
import os,sys,subprocess,json,time,plistlib,runpy
here=Path(__file__).parent
def stage(mode):
    opts=['./Stage149','stage',mode]
    r=subprocess.run(opts,timeout=110,text=True,capture_output=True)
    state=json.loads(r.stdout.strip().splitlines()[-1])
    state['helperExitCode']=r.returncode
    (out/('system-'+mode+'.json')).write_text(json.dumps(state))
    assert runpy.run_path(str(here/'stage-manager-coexistence.py'))['confirmed_state'](state,mode=='on'),state.get("status")
    return state
def peer_read(key):
    p=json.loads((out/'peer.json').read_bytes())
    assert time.time()-p['time']<3 and proc.poll() is None and p['pid']==proc.pid
    windows=subprocess.check_output(['./Read149',str(proc.pid),'windows'],text=True)
    p['ax']=windows
    p['confirmed']=p['mini'] and not p['controlMini'] and '149 Document minimized=1' in windows and '149 Control minimized=0' in windows
    (out/(key+'.json')).write_text(json.dumps(p))
    print(key,p,flush=True)
    return p
def minimized_check(key):
    p=peer_read(key)
    return p['confirmed'] and p['target']==before['target'] and p['control']==before['control'] and p['events']==before['events']
if __name__=='__main__':
    assert os.environ.get('RUNNER_ENVIRONMENT')=='github-hosted' and os.environ.get('GITHUB_REPOSITORY')=='haohongfei2001-png/nearpane'
    assert sys.argv[sys.argv.index('--baseline-build')+1]=='149'
    assert __debug__ and os.environ.get('GITHUB_REF')=='refs/heads/qa/024-stage-149-1231'
    assert sys.argv[sys.argv.index('--install-mode')+1]=='on-quit'
    assert sys.argv[sys.argv.index('--expected-source')+1]=='b97110822ebded4853881cebc10e56a0bde5a1bd'
    token=os.environ.pop('GH_TOKEN')
    out=Path('build/p0-stage').resolve();out.mkdir(parents=True,exist_ok=False)
    app=out/'Witness.app'/'Contents';(app/'MacOS').mkdir(parents=True)
    (app/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.qa.witness149','CFBundleExecutable':'Witness','CFBundleName':'Witness','CFBundlePackageType':'APPL'}))
    for cmd in [['xcrun','swiftc','-swift-version','5',here/'stage-manager-control.swift','-o','Stage149'],['xcrun','swiftc',here/'peer149.swift','-o',app/'MacOS/Witness'],['codesign','--force','--sign','-',app.parent],['xcrun','clang','-fobjc-arc','-framework','AppKit','-framework','ApplicationServices',here/'read149.m','-o','Read149']]:
        subprocess.run(cmd,check=True,timeout=110)
    proc=None;original=None
    try:
        original=stage('off')['original']
        assert type(original) is bool
        proc=subprocess.Popen([app/'MacOS/Witness',out])
        time.sleep(2)
        (out/'peer.req').write_text('min-before')
        time.sleep(2)
        before=peer_read('off-min')
        assert before['confirmed'],'No preexisting minimized window'
        stage('on')
        time.sleep(1)
        live=peer_read('on-min')
        if not live['confirmed']:
            (out/'peer.req').write_text('min-after')
            time.sleep(2);peer_read('retry-min')
        r=subprocess.run([sys.executable,here/'private-upgrade-smoke.py',*sys.argv[1:]],timeout=1000,env={**os.environ,'GH_TOKEN':token})
        r.check_returncode()
        end=minimized_check('upgrade-complete')
        middle=json.loads((out/'exit-before.json').read_bytes())
        done=middle['confirmed'] and middle['target']==before['target'] and not middle['active'] and end
        for phase in ('ordinary-before','ordinary-stopped','ordinary-reopened','exit-before','after-replacement','updated-active'):
            mid=json.loads((out/(phase+'.json')).read_bytes())
            assert mid['confirmed'] and mid['target']==before['target'] and mid['control']==before['control'] and mid['pid']==before['pid'] and mid['events']==before['events'],phase
            if phase in ('ordinary-before','ordinary-reopened','exit-before','updated-active'):assert not mid['active'],'Background peer became active before new app terminated'
        assert live['confirmed'] and live['events']==before['events'],"Initial state changed"
        assert done,'Replacement finished but minimized state not retained'
    finally:
        if proc is not None:
            (out/'peer.req').write_text('quit')
            proc.wait(timeout=8)
        if original is not None:stage('on' if original else 'off')
