"""One bounded run in a fresh Actions login, without changing displays or opening media apps."""
import hashlib
import json
import os
import platform
import plistlib
import subprocess as sp
import sys
import time
from pathlib import Path

base=Path(__file__).resolve().parent
out=Path(os.environ['RUNNER_TEMP'])/'nearpane-music-settings'
out.mkdir(exist_ok=True)
def shell(*args,timeout=7):
    return sp.run(list(map(str,args)),timeout=timeout,capture_output=True,text=True)
def emit(event,**fields):
    with (out/'identity.jsonl').open('a') as f:
        f.write(json.dumps(dict(epoch=time.time(),event=event,**fields),ensure_ascii=False)+'\n');f.flush()
def players():
    names=('Music','Spotify','QQMusic','NeteaseMusic','Google Chrome','Safari','Microsoft Edge')
    return {name:v.stdout.split() for name in names if (v:=shell('/usr/bin/pgrep','-x',name)).returncode==0}
def main():
    assert os.geteuid()!=0 and os.getenv('RUNNER_ENVIRONMENT')=='github-hosted' and os.getenv('RUNNER_OS')=='macOS' and os.getenv('USER')=='runner'
    app=Path('/Applications/Nearpane.app')
    pl=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    sha=hashlib.sha256((app/'Contents/MacOS/NearpaneHost').read_bytes()).hexdigest()
    sig=shell('/usr/bin/codesign','--verify','--deep','--strict',app,timeout=20)
    details=shell('/usr/bin/codesign','-dv','--verbose=4',app)
    ok=sha=='319f25ad2c0fa3e2e8d2fd441a3d385eb80d7d83e883e4ec85cd49998ff4b993' and pl.get('CFBundleShortVersionString')=='0.0.7' and str(pl.get('CFBundleVersion'))=='127' and pl.get('NearpaneSourceRevision')=='454d67e0e26c2c8efcc51f3129ac598c5c95177f' and sig.returncode==0 and 'TeamIdentifier=ZB9D4T66QB' in details.stderr
    emit('identity',ok=ok,sha256=sha,version=pl.get('CFBundleShortVersionString'),build=pl.get('CFBundleVersion'),source=pl.get('NearpaneSourceRevision'),team='ZB9D4T66QB' if ok else None,os=shell('/usr/bin/sw_vers').stdout,arch=platform.machine(),run=os.getenv('GITHUB_RUN_ID'))
    assert ok and shell('/usr/bin/pgrep','-x','NearpaneHost').returncode==1
    before=players()
    initial=shell('/usr/bin/defaults','export','com.holdsnow.nearpane.alpha','-')
    try:prior=plistlib.loads(initial.stdout.encode()).get('LyricTile.settings.v1')
    except (ValueError,plistlib.InvalidFileException):prior=None
    emit('before',listedExternalProcesses=before,lyricPreferenceAlreadyPresent=prior is not None)
    if before or prior is not None:
        emit('blocked',reason='expected empty transient preferences and no external media or browser process');return
    ax=Path(os.environ['RUNNER_TEMP'])/'np-settings-ax'
    rights=json.loads(shell(ax,'probe').stdout);emit('rights',**rights)
    if rights.get('locked') or not rights.get('ax'):return
    opened=shell('/usr/bin/open','-a',app)
    if opened.returncode:emit('blocked',reason='application did not open',code=opened.returncode);return
    for _ in range(40):
        rr=shell('/usr/bin/pgrep','-x','NearpaneHost')
        if len(rr.stdout.split())==1:break
        time.sleep(.15)
    else:emit('blocked',reason='unique release process unavailable');return
    pid=int(rr.stdout.strip());os.environ['NP127_EXPECTED_HOST']=str(pid);emit('started',pid=pid)
    result=sp.run([sys.executable,base/'lyric_options.py',ax,out/'lyric-settings.json'],timeout=152,capture_output=True,text=True)
    after=players();emit('finished',exit=result.returncode,externalProcessesAfter=after,externalBaselinePreserved=after==before,stillSamePID=shell('/usr/bin/pgrep','-x','NearpaneHost').stdout.strip()==str(pid))
if __name__=='__main__':main()
