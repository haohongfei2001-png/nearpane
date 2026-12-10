"""Exercise the real system drag before/after insertion on a disposable macOS runner."""
import json, os, pathlib, subprocess as sp, time
e=pathlib.Path(os.environ['E']).resolve()
out=e/'evidence'
out.mkdir(exist_ok=True)
apps=[]
def read(p): return json.loads(p.read_text())
def wait(p,timeout=20):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        if p.exists(): return read(p)
        if any(proc.poll()!=None for proc,a in apps): break
        time.sleep(0.05)
    raise RuntimeError(str(p))
def launch(name,exe,key,env):
    a=e/(name+'.app')
    with (out/(key+'.log')).open('wb') as log:
        proc=sp.Popen([str(a/'Contents/MacOS'/exe),str(out/key)],stdout=log,stderr=log,env=dict(os.environ,**env))
    apps.append((proc,a))
    state=wait(out/key/'state.json',45)
    assert state['pid']==proc.pid
    return state
def send(obj,filename):
    req=out/(filename+'-request.json')
    req.write_text(json.dumps(obj))
    p=sp.run([str(e/'control'),str(req)],stdout=sp.PIPE,stderr=sp.STDOUT,timeout=40)
    (out/(filename+'.log')).write_bytes(p.stdout)
    return p
def accepted():
    return [read(p) for p in sorted((out/'sink').glob('drop-*.json')) if read(p)['accepted']]
results=[]
try:
    sink=launch('NearpaneDropFixture','drop-fixture','sink',dict(NEARPANE_ARCHIVE_TEST_RECEIVER='1'))
    source=launch('HeldDragRefresh','held','src',dict(NEARPANE_DRAG_PRESESSION='1',DYLD_INSERT_LIBRARIES='/usr/lib/libgmalloc.dylib',MALLOC_PROTECT_BEFORE='1',MallocScribble='1',MallocStackLogging='1'))
    assert len(read(out/'src/restored.json')['restoredBeforeInput'])==6
    time.sleep(1)
    for n in range(1,17):
        cancel=n in (3,6,10,13)
        before=len(accepted())
        p=None
        for attempt in range(8):
            source=read(out/'src/state.json')
            sink=read(out/'sink/state.json')
            rec=sink['receiver']['quartz']
            (out/f'available-{n}.json').write_text(json.dumps(source))
            rows=sorted([r for r in source['sources'] if r['nativeCenter']] or source['sources'],key=lambda x:(x['frameQuartz'][1],x['frameQuartz'][0]))
            at=(n-1)%len(rows)
            for row in [rows[at]]:
                req=dict(pid=source['pid'],bundlePath=source['bundlePath'],operation='heldDrag',
                  identifier=row['id'],start=row['start'],destinationPID=sink['pid'],destination=[rec['centerX'],rec['centerY']],
                  cancel=cancel,preSession=True,refreshReceipt=str(out/f'src/held-refresh-{n}.json'))
                p=send(req,f'round-{n}-{attempt}-'+row['assetID'])
                if p.returncode not in (5,7,8): break
            if p and p.returncode not in (5,7,8): break
            time.sleep(.2)
        if not p or p.returncode!=0:
            sp.run(["/usr/sbin/screencapture","-x",str(out/f"trace-{n}.png")])
        assert p and p.returncode==0,(n,p and p.returncode,p and p.stdout[:300])
        down = read(out/f'src/actual-down-{n}.json')
        assert down['hitID']==row['assetID']
        end=wait(out/f'src/ended-{n}.json')
        assert not end['updateStillDeferred']
        r=read(out/f'src/held-refresh-{n}.json')
        assert r['updateDeferredDuringDrag'] and r['sourceBytesMatch'] and r['sourceAssetID']==row['assetID']
        if cancel:
            time.sleep(.4)
            assert len(accepted())==before
        else:
            for _ in range(80):
                if len(accepted())>before and accepted()[-1]['verification']!='pending': break
                time.sleep(.05)
            a=accepted()
            assert len(a)==before+1
            files=a[-1]['files']
            assert len(files)==1 and files[0]['sha256']==row['sha256']==r['sourceSHA256']
        results.append(dict(round=n,sourceNumber=row['sequence'],action='cancel' if cancel else 'copy',sha256=row['sha256']))
        print(results[-1],flush=True)
        time.sleep(.7)
finally:
    for proc,a in reversed(apps):
        if proc.poll() is None:
            send(dict(operation='quit',pid=proc.pid,bundlePath=str(a)),a.stem+'-quit')
            try: proc.wait(12)
            except sp.TimeoutExpired: proc.terminate()
        print(a.stem,proc.poll(),flush=True)
    (out/'rounds.json').write_text(json.dumps(results))
assert len({i['sha256'] for i in results})>=8
assert all(p.poll()==0 for p,a in apps)
assert read(out/'src/closed.json')==dict(rounds=16,clean=True)
assert 'guardmalloc' in (out/'src.log').read_text(errors='replace').lower()
