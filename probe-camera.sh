#!/bin/bash
set -euo pipefail
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || exit 77
xcrun clang -fobjc-arc -O1 -framework AppKit -framework ApplicationServices audit/file_ax.m -o "$RUNNER_TEMP/observer"
python3 -B - <<'PY'
import hashlib, json, os, pathlib, subprocess, time, uuid
P=pathlib.Path
app=P(os.environ["APP"])
out=P(os.environ["OUT"])
tool=P(os.environ["RUNNER_TEMP"])/"observer"
report={"events":[]}
def save():
    (out/"camera.json").write_text(json.dumps(report,ensure_ascii=False,indent=2))
def record(*args):
    report['events'].append(args)
    save()
def tool_read(*args):
    return json.loads(subprocess.check_output([tool,*map(str,args)],timeout=10))
def wait(read, label, limit=9):
    end=time.monotonic()+limit
    while time.monotonic()<end:
        value=read()
        if value: return value
        time.sleep(.15)
    raise RuntimeError(label)
def get_host():
    candidates=tool_read('apps','com.holdsnow.nearpane.alpha')
    return candidates[0]['pid'] if len(candidates)==1 and P(candidates[0]['path']).resolve()==app.resolve() else None
def find(key): return tool_read("find",host,"id",key)
def snap(key):
    (out/(key+".json")).write_text(json.dumps(tool_read("dump",host),ensure_ascii=False))
    subprocess.run(["/usr/sbin/screencapture","-x",out/(key+'.png')],timeout=8)
def press(key, physical=False):
    node=wait(lambda:find(key),key)
    if physical:
        x,y,w,h=node['frame']
        hit=tool_read('point',x+w/2,y+h/2)
        record('hit',key,node,hit)
        if hit.get('pid')!=host: raise RuntimeError('Target covered '+key)
        record('click',key,tool_read('click',x+w/2,y+h/2))
    else:
        record('press',key,tool_read('press',host,'id',key))
    time.sleep(.45)
def inspect_module(suffix):
    key="com.holdsnow.nearpane."+suffix
    support=P.home()/'Library/Application Support'
    index=support/'Nearpane Alpha Profiles/profile-index.json'
    if index.is_file():
        support=index.parent/'generations'/str(uuid.UUID(json.loads(index.read_bytes())['active']))
    dirs=list((support/'Nearpane/Modules/Installed').glob('*/install-receipt.json'))
    matches=[p for p in dirs if p.parent.name==key]
    assert len(matches)==1, matches
    receipt=json.loads(matches[0].read_bytes())
    slug='lyrics' if suffix=='lyrictile' else suffix
    archive=app/'Contents/Resources/DevelopmentModules'/('Nearpane-0.0.12-132-'+slug+'.zip')
    assert receipt['version']=='0.0.12' and receipt['id']==key
    assert receipt['archiveSHA256']==hashlib.sha256(archive.read_bytes()).hexdigest()
    installed=next(matches[0].parent.glob('*.nearmodule'))
    subprocess.run(['codesign','--verify','--strict','--deep',installed],check=True)
    record('real installed module',receipt)
camera='nearpane-domain-com.holdsnow.nearpane.riftlet'
cancel='tray-capture-cancel'
mode='tray-capture-mode-'
close='product-permission-guidance-close'
modes=['window','region','fullScreen']
def column(selected):
    wait(lambda:find(cancel),'No cancel button after '+selected,5)
    frame=[find(cancel if x==selected else mode+x).get('frame') for x in modes]
    record('column',selected,frame)
    assert all(frame) and not find(mode+selected)
    assert max(f[0] for f in frame)-min(f[0] for f in frame)<=1
    assert all(a[1]+a[3]<=b[1]+1 for a,b in zip(frame,frame[1:]))
    assert find('tray-content')
    snap('selected-'+selected)
host=None
try:
    caps=tool_read('access')
    record('observer',caps)
    assert all(caps.get(k) for k in ['ax','post','screen'])
    assert not get_host()
    subprocess.run(['open',app],check=True)
    host=wait(get_host,'Launch failed')
    time.sleep(2)
    subprocess.run(['open',app],check=True)
    time.sleep(1)
    if find(close): press(close)
    press('main-nav-modules')
    snap('before-install')
    inspect_module('lyrictile')
    enabled='module-enabled-com.holdsnow.nearpane.riftlet'
    assert not find(enabled)
    action=wait(lambda:next((row['identifier'] for row in tool_read('dump',host)
                    if row.get('identifier','').endswith('.riftlet') and row['identifier'].startswith(('module-download-','module-install-'))),None)
                    or ('module-download-com.holdsnow.nearpane.riftlet' if find('module-download-com.holdsnow.nearpane.riftlet') else None),'No install control')
    press(action)
    state=wait(lambda:find(enabled),'Missing installed state')
    inspect_module('riftlet')
    if str(state.get('value')).lower() in ('0','false'): press(enabled)
    if find(close): press(close)
    snap('after-install')
    if not find(camera) and find('nearpane-domain-more'): press('nearpane-domain-more')
    press(camera,True)
    snap('first-press')
    if find(close):
        record('permission guidance',find(close))
        press(close,True)
        snap('deferred')
        assert not find(close)
        report['guidanceClosed']=True
        # A sheet requesting consent is not an active capture. Check recovery
        # without modifying TCC. Keep successful capture explicitly untested.
        assert find('tray-content') and find('tray-feedback') and not find(cancel)
        press('nearpane-domain-com.holdsnow.nearpane.memo',True)
        wait(lambda:not find('tray-content') and find('nearpane-domain-workspace-com.holdsnow.nearpane.memo'),
             'Cannot switch after deferring permission')
        snap('after-defer-switch')
        press(camera,True)
        wait(lambda:find(close),'No scoped guidance on deliberate camera retry')
        snap('retry')
        press(close,True)
        wait(lambda:not find(close) and find('tray-content') and not find(cancel),'Retry left a capture session active')
        report.update(status='PERMISSION_RECOVERY_PASS',captureModes='NOT_RUN',capture='NOT_RUN')
        raise SystemExit(0)
    column('window')
    for choice in modes[1:]:
        press(mode+choice,True)
        column(choice)
    press(cancel,True)
    wait(lambda:not find(cancel) and find('tray-content') and find(camera),'Cancel did not retain workboard')
    snap('cancelled')
    press(camera,True)
    wait(lambda:find(cancel),'Direct camera retry')
    press('nearpane-domain-com.holdsnow.nearpane.memo',True)
    wait(lambda:not find(cancel) and not find('tray-content'),'Switching domains did not end capture')
    snap('switch')
    report['status']='PASS'
except Exception as e:
    report.update(status='INCOMPLETE',reason=str(e))
    save()
    if host: snap('final-state')
    raise
finally:
    save()
PY
