#!/usr/bin/env python3
"""Bounded real takes. No fake pages, injected images, message sends or UI redraw."""
import argparse,ast,hashlib,json,os,platform,plistlib,shutil,sqlite3,subprocess,sys,time,uuid
from pathlib import Path

p=argparse.ArgumentParser()
for name in ['repo','app','audio','pdf','page2','wallpaper','recorder','output','native']:
    p.add_argument('--'+name,type=Path,required=True)
p.add_argument('--a-source',type=float,default=138.20)
p.add_argument('--b-source',type=float,default=148.20)
p.add_argument('--a-seconds',type=float,default=40)
p.add_argument('--b-seconds',type=float,default=32)
a=p.parse_args()
assert os.environ.get('GITHUB_ACTIONS')=='true' and platform.system()=='Darwin','Disposable macOS only'
a.repo=a.repo.resolve();a.native=a.native.resolve();base=a.output.resolve();base.mkdir(parents=True,exist_ok=True)
out=base/'preparation';out.mkdir(exist_ok=True);events=[]
sys.path.insert(0,str(a.native));from cloud_ui import start_cloud_ui,stop_cloud_ui
source=(a.native/'proven_music_driver.py').read_text()
defs=ast.Module(body=[n for n in ast.parse(source).body if isinstance(n,ast.FunctionDef)],type_ignores=[])
exec(compile(defs,str(a.native/'proven_music_driver.py'),'exec'),globals())
save('reused-music-functions.json',{'sha256':hashlib.sha256(source.encode()).hexdigest(),'originalSuccessfulEntry':'film-v2 core7/host dynamic take','functionsOnly':True})
host=None;session=None;recorder=None;permission=None;staged=None;initial_verified=None
summary={'status':'PREPARING','productBaseline':'825af38cbe7f7dab2155d7f3aaae5518fc1e85c6','A':{},'B':{},'C':{},'sentMessages':False}

def summary_save():
    (base/'capture-summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')

def input_action(name,*args,report_label=None):
    report=out/('input-'+(report_label or name)+'-'+str(len(events))+'.json')
    try:
        r=subprocess.run([str(Path(os.environ['RUNNER_TEMP'])/'film-host-input'),str(host.pid),name,str(report),*[str(x) for x in args]],capture_output=True,text=True,timeout=14)
        actual=json.loads(report.read_text()) if report.exists() else {'exitCode':r.returncode,'error':r.stderr[-600:]}
        event('actual-input-'+name,report=actual,reportFile=report.name)
        return r.returncode==0
    except (OSError,subprocess.TimeoutExpired,ValueError) as error:
        event('actual-input-unavailable',action=name,error=str(error));return False

def wait_offset(start,offset):
    while time.monotonic()<start+offset:time.sleep(.025)

def state():
    try:return json.loads((out/'host-state.json').read_text())
    except (OSError,ValueError):return {}

def wait_state(predicate,seconds=10):
    deadline=time.monotonic()+seconds;value={}
    while time.monotonic()<deadline:
        value=state()
        if predicate(value):return value
        time.sleep(.1)
    return value

def seek_bounded(seconds):
    deadline=time.monotonic()+10;checks=[]
    while time.monotonic()<deadline:
        try:
            current=apple('tell application "Music" to return {player state,name of current track,persistent ID of current track,player position}',timeout=4,required=False)
            if 'playing' in current and 'Good To Go' in current and initial_verified['persistentID'] in current:
                apple('tell application "Music" to set player position to '+str(seconds),timeout=4)
                actual=float(apple('tell application "Music" to get player position',timeout=4))
                checks.append({'before':current,'actual':actual})
                if abs(actual-seconds)<1.5:
                    event('bounded-real-seek-confirmed',target=seconds,actual=actual,checks=checks);return True
            else:checks.append({'readback':current})
        except (RuntimeError,ValueError,subprocess.TimeoutExpired) as error:checks.append({'error':str(error)})
        time.sleep(.2)
    event('bounded-real-seek-not-confirmed',target=seconds,checks=checks);return False

def play_verified():
    script='tell application "Music"\nset filmList to first user playlist whose name is "The Simple Life"\nset shuffle enabled to false\nset song repeat to off\nplay filmList\nend tell'
    apple(script,timeout=12)
    deadline=time.monotonic()+16;next_retry=time.monotonic()+3;attempts=1;observations=[]
    while time.monotonic()<deadline:
        value=apple('tell application "Music" to return {player state,name of current track,persistent ID of current track,player position}',timeout=4,required=False)
        try:good='playing' in value and initial_verified['persistentID'] in value and float(value.split(',')[-1])>=0
        except ValueError:good=False
        observations.append({'uptime':time.monotonic(),'readback':value})
        if good:event('verified-source-playing',readback=value,attempts=attempts);return True
        # Music may accept play immediately after LaunchServices opens it yet
        # still have no current track. Retry the same verified local playlist
        # before recording; never substitute a track or relax the identity gate.
        if time.monotonic()>=next_retry and attempts<3:
            apple(script,timeout=8,required=False);attempts+=1;next_retry=time.monotonic()+3
        time.sleep(.2)
    event('verified-source-not-ready',readback=value,attempts=attempts,observations=observations);return False

def stage_app():
    global staged
    staged=a.repo/'build/film-v6-camera/Nearpane.app';staged.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(['/usr/bin/ditto',str(a.app.resolve()),str(staged)],check=True)
    info=staged/'Contents/Info.plist';values=plistlib.loads(info.read_bytes())
    values.update(CFBundleIdentifier='com.holdsnow.nearpane.alpha',CFBundleDisplayName='Nearpane')
    info.write_bytes(plistlib.dumps(values))
    subprocess.run(['/usr/bin/codesign','--force','--deep','--sign','-',str(staged)],check=True,capture_output=True)

def start_host(scene,directory):
    global out,events,host,session
    out=directory;out.mkdir(parents=True,exist_ok=True);events=[]
    sid=str(uuid.uuid4());session=a.repo/'build/native-acceptance'/sid
    binary=staged/'Contents/MacOS/NearpaneHost';env=os.environ.copy()
    env.update(NEARPANE_ACCEPTANCE_CHECKOUT=str(a.repo),FILM_V6_CAPTURE='1',FILM_V6_SCENE=scene,FILM_V6_OUTPUT=str(out),FILM_V6_LRC=str(a.native/'good-to-go-selected-sourceclock.lrc'),FILM_V6_WALLPAPER=str(a.wallpaper.resolve()))
    r=subprocess.run([str(binary),'--verify-bundled-resources','--native-acceptance-prepare-draft',sid],cwd=a.repo,env=env,capture_output=True,text=True,timeout=45)
    (out/'prepare-empty-profile.log').write_text(r.stdout+r.stderr)
    if r.returncode:raise RuntimeError('Real empty owned Host profile preparation failed')
    host=subprocess.Popen([str(binary),'--verify-bundled-resources','--native-settings-readback',sid],cwd=a.repo,env=env,stdout=(out/'actual-host.log').open('w'),stderr=subprocess.STDOUT)
    prepared=wait_json('host-prepared.json',45);event('real-host-prepared',geometry=prepared)
    return prepared

def close_host():
    global host,session
    if host:
        (out/'stop').touch()
        try:host.wait(timeout=15)
        except subprocess.TimeoutExpired:host.terminate();host.wait(timeout=8)
    if session and session.exists():
        root=session/'support/Riftlet'
        for f in root.rglob('*'):
            if f.is_file() and (f.suffix.lower() in ('.png','.jpg','.jpeg','.json','.sqlite') or f.name.endswith(('.sqlite-wal','.sqlite-shm'))):
                target=out/'actual-riftlet-intake'/f.relative_to(root);target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(f,target)
        db=out/'actual-riftlet-intake/queue.sqlite'
        if db.exists():
            try:
                conn=sqlite3.connect('file:'+str(db)+'?mode=ro',uri=True)
                tables=[r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")]
                receipt={}
                for table in tables:
                    if table.startswith('sqlite_'):continue
                    rows=conn.execute('SELECT * FROM "'+table.replace('"','""')+'" LIMIT 100').fetchall()
                    cols=[r[1] for r in conn.execute('PRAGMA table_info("'+table.replace('"','""')+'")')]
                    receipt[table]=[dict(zip(cols,[v.hex() if isinstance(v,bytes) else v for v in row])) for row in rows]
                save('actual-queue-readback.json',receipt);conn.close()
            except Exception as error:save('queue-readback-error.json',{'error':str(error)})
    host=None;session=None

def start_recording(name,seconds):
    global recorder
    for previous in ['capture-first-frame.json','capture-started.json','capture-completed.json','capture-sample-pts.jsonl','media-probe.json','recorder.log']:
        old=out/previous
        if old.exists():old.rename(out/('previous-'+previous))
    env=os.environ.copy();env['FILM_CAPTURE_STOP_FILE']=str(out/'stop-recorder')
    recorder=subprocess.Popen([str(a.recorder),os.environ['NEARPANE_FILM_DISPLAY_ID'],str(seconds),str(out/name)],env=env,stdout=(out/'recorder.log').open('w'),stderr=subprocess.STDOUT)
    first=wait_json('capture-first-frame.json',15);event('native-first-recorded-frame',readback=first)
    return time.monotonic()

def finish_recording(name):
    global recorder
    if not recorder:return {}
    # The writer owns its duration and finishWriting. Never kill it at nominal
    # duration or manufacture missing container metadata.
    recorder.wait(timeout=max(a.a_seconds,a.b_seconds)+25)
    complete=wait_json('capture-completed.json',8)
    r=subprocess.run(['ffprobe','-v','error','-show_streams','-show_format','-of','json',str(out/name)],capture_output=True,text=True,timeout=20)
    if r.returncode:raise RuntimeError('Recorded container did not decode: '+r.stderr[-500:])
    (out/'media-probe.json').write_text(r.stdout)
    event('native-recording-completed',recorderExit=recorder.returncode,readback=complete)
    recorder=None;return complete

def chrome_js(js,timeout=6):
    script='on run argv\ntell application id "com.google.Chrome"\nif (count of windows) is 0 then return "NO_WINDOW"\nreturn execute active tab of front window javascript (item 1 of argv)\nend tell\nend run'
    r=subprocess.run(['/usr/bin/osascript','-e',script,js],capture_output=True,text=True,timeout=timeout)
    if r.returncode:raise RuntimeError(r.stderr[-600:])
    return json.loads(r.stdout)

def draft_snapshot(name):
    js='''(() => {const e=document.querySelector('#prompt-textarea,[contenteditable="true"][role="textbox"],textarea');const shown=x=>x.getClientRects().length>0;return JSON.stringify({url:location.href,title:document.title,composerText:e?(e.innerText||e.value||''):null,userMessageCount:document.querySelectorAll('[data-message-author-role="user"]').length,images:[...document.querySelectorAll('img')].filter(shown).map(x=>({src:x.src.startsWith('blob:')?'blob':x.src.slice(0,240),alt:x.alt,width:x.naturalWidth,height:x.naturalHeight})),buttons:[...document.querySelectorAll('button')].filter(shown).map(x=>({label:x.getAttribute('aria-label')||x.innerText||'',disabled:x.disabled})).filter(x=>/remove|删除|移除|send|发送|上传|upload/i.test(x.label))});})()'''
    try:
        value=chrome_js(js);value['uptime']=time.monotonic();value['messagesSentByDriver']=False;save(name,value);return value
    except Exception as error:
        value={'status':'READBACK_UNAVAILABLE','error':str(error),'messagesSentByDriver':False};save(name,value);return value

def fill_actual_draft(text):
    focus=chrome_js('''(() => {if(location.hostname!=='chatgpt.com')return JSON.stringify({focused:false});const e=document.querySelector('#prompt-textarea,[contenteditable="true"][role="textbox"],textarea');if(!e||e.disabled||!e.getClientRects().length)return JSON.stringify({focused:false});e.focus();return JSON.stringify({focused:document.activeElement===e,existingText:e.innerText||e.value||''});})()''')
    if not focus.get('focused') or focus.get('existingText'):return False
    subprocess.run(['/usr/bin/pbcopy'],input=text.encode(),check=True)
    apple('tell application "System Events" to keystroke "v" using command down',timeout=6)
    time.sleep(.4);proof=draft_snapshot('actual-unsent-draft.json')
    return proof.get('composerText')==text and proof.get('userMessageCount')==0

def show_preview(document,label,actual_size=False):
    subprocess.run(['open','-a','Preview',str(document.resolve())],check=True);time.sleep(.6)
    for attempt in range(3):
        native_window('com.apple.Preview',label+'-position.json',window_x,112,1352,838,'--focused')
        try:
            placement=json.loads((out/(label+'-position.json')).read_text())
            if document.stem in placement.get('chosenWindowTitle',''):break
        except (OSError,ValueError):pass
        time.sleep(.4)
    native_window('com.apple.Preview',label+'-sidebar.json','--key','hide-sidebar')
    native_window('com.apple.Preview',label+'-size.json','--key','actual-size' if actual_size else 'fit')
    event('real-preview-front',document=document.name)

try:
    if subprocess.run(['pgrep','-x','Music'],capture_output=True,text=True).stdout.strip():raise RuntimeError('Unexpected pre-existing Music session on disposable runner')
    permission=start_cloud_ui(out/'permission-ui','music',seconds=600)
    subprocess.run(['open','-a','Music'],check=True)
    native_window('com.apple.Music','music-onboarding.json')
    end=time.monotonic()+18
    while time.monotonic()<end:
        try:
            ui=json.loads((out/'permission-ui/native-permission-ui.json').read_text())
            if any(x.get('button')=='Not Now' for x in ui.get('actions',[])):break
        except (OSError,ValueError):pass
        time.sleep(.2)
    playlist='The Simple Life'
    apple('tell application "Music"\nset sound volume to 72\nset filmList to make new user playlist with properties {name:'+quote(playlist)+'}\nadd POSIX file '+quote(a.audio.resolve())+' to filmList\nend tell',timeout=50)
    for attempt in range(3):
        try:initial_verified=verified_import(playlist);break
        except RuntimeError:
            failed=json.loads((out/'verified-music-import.json').read_text());save('import-attempt-'+str(attempt+1)+'.json',failed)
            reads=[r.get('readback') for r in failed.get('observations',[]) if r.get('readback')]
            if attempt==2 or not reads or any(x!='COUNT\t0' for x in reads):raise
            apple('tell application "Music"\nset filmList to first user playlist whose name is '+quote(playlist)+'\nadd POSIX file '+quote(a.audio.resolve())+' to filmList\nend tell',timeout=30);time.sleep(1)
    if not play_verified():raise RuntimeError('Verified real recording did not become active')
    seek_real(a.a_source)
    display=json.loads((base/'display/capture-display.json').read_text())
    screen=json.loads((base/'display'/display['selectedReport']).read_text())['selected']['nsFrame'];window_x=int(screen['x']+120)
    native_window('com.apple.Music','music-main-position.json',window_x,112,1352,838)
    apple('tell application "Music" to reveal current track',required=False);time.sleep(1.5);snap('actual-music-cover-prepared.png')
    show_preview(a.pdf,'reading-warmup');snap('reading-prepared.png')
    try:
        subprocess.run([sys.executable,str(a.native/'prepare_real_ai_page.py'),'--output',str(base/'ai-page'),'--native-window',str(Path(os.environ['RUNNER_TEMP'])/'film-native-window'),'--x',str(window_x),'--y','112','--width','1352','--height','838','--display-index',os.environ['NEARPANE_FILM_SCREEN_INDEX']],check=False,timeout=240)
    except (OSError,subprocess.TimeoutExpired) as error:
        blocked=base/'ai-page';blocked.mkdir(exist_ok=True)
        (blocked/'ai-page-status.json').write_text(json.dumps({'status':'BLOCKED','reason':'Optional real browser preparation exceeded its bound','error':str(error),'messagesSent':False})+'\n')
    ai=json.loads((base/'ai-page/ai-page-status.json').read_text()) if (base/'ai-page/ai-page-status.json').exists() else {'status':'BLOCKED','reason':'No real-page readiness report'}
    ai_ready=ai.get('status')=='READY_FOR_NATIVE_ATTEMPT';summary['realAIPage']=ai;summary_save()
    # Actual quit, not visual hiding. The next native Host starts without a
    # running Music session and derives card visibility from production state.
    seek_bounded(a.a_source);apple('tell application "Music"\npause\nquit\nend tell',timeout=12,required=False)
    deadline=time.monotonic()+12
    while time.monotonic()<deadline and subprocess.run(['pgrep','-x','Music'],capture_output=True,text=True).stdout.strip():time.sleep(.2)
    save('actual-music-quit.json',{'remainingPIDs':subprocess.run(['pgrep','-x','Music'],capture_output=True,text=True).stdout.strip(),'uptime':time.monotonic(),'forceQuitUsed':False})
    stage_app()

    # A: recorder begins before Music actually opens. The production visibility
    # policy remains authoritative; no hidden panel, opacity or fake snapshot.
    start_host('lyrics',base/'A-appearance-reading-control')
    initial=wait_state(lambda s:s.get('lyricsHeight')==0 and not s.get('cameraVisible'),8)
    event('actual-no-session-before-opening',state=initial)
    snap('before-player-start-4k.png')
    if initial.get('lyricsHeight')!=0 or initial.get('cameraVisible'):
        raise RuntimeError('No-session initial state did not verify; first-appearance take rejected')
    show_preview(a.pdf,'opening-reading')
    start=start_recording('A-fullscreen.mov',a.a_seconds)
    wait_offset(start,1.0)
    subprocess.run(['open','-a','Music'],check=True)
    played=play_verified();seeked=seek_bounded(a.a_source)
    event('A-source-started-in-real-recording',played=played,seekConfirmed=seeked,readback=apple('tell application "Music" to return {player state,name of current track,persistent ID of current track,player position}',required=False))
    if not played or not seeked:raise RuntimeError('Actual Music failed in-take start; retain rejected evidence')
    native_window('com.apple.Music','music-take-position.json',window_x,112,1352,838)
    apple('tell application "Music" to reveal current track',required=False)
    ready=wait_state(lambda s:s.get('artworkBytes',0)>0 and s.get('lyricsHeight',0)>0 and s.get('state')=='playing' and s.get('title')=='Good To Go',8)
    if not (ready.get('artworkBytes',0)>0 and ready.get('lyricsHeight',0)>0 and ready.get('state')=='playing'):
        raise RuntimeError('A real source/artwork not ready after launch')
    event('A-actual-visible-playing-state',state=ready)
    input_action('hover-lyrics',report_label='opening-real-cover');time.sleep(1.0);input_action('leave')
    show_preview(a.pdf,'reading-take');time.sleep(1.0)
    input_action('scroll-reading',window_x+850,560,-400,report_label='reading-scroll-1')
    time.sleep(2.5);input_action('scroll-reading',window_x+850,560,-300,report_label='reading-scroll-2')
    # Use the actual source clock rather than guessed launch latency.
    deadline=time.monotonic()+12
    while time.monotonic()<deadline:
        try:position=float(apple('tell application "Music" to get player position',timeout=3))
        except (ValueError,RuntimeError):position=0
        if position>=155.0:break
        time.sleep(.15)
    input_action('hover-lyrics',report_label='actual-controls');time.sleep(.4)
    event('before-actual-pause-resume',state=state(),music=apple('tell application "Music" to return {player state,player position}',required=False))
    operated=input_action('pause-resume')
    time.sleep(.6)
    event('after-actual-pause-resume',inputPosted=operated,state=state(),music=apple('tell application "Music" to return {player state,player position}',required=False))
    snap('actual-hover-cover-controls-4k.png');time.sleep(1.0);input_action('leave')
    if ai_ready:
        native_window('com.google.Chrome','real-ai-working-position.json',window_x,112,1352,838)
        event('real-ai-page-front-during-playback');time.sleep(5)
    complete=finish_recording('A-fullscreen.mov')
    summary['A']={'status':'CAPTURED','noSessionBeforeOpening':True,'mainTakeStartedBeforePlayerLaunch':True,'cardFirstAppearanceRequiresTimelineReview':True,'seekConfirmed':seeked,'actualPauseResumeInputPosted':operated,'systemAudio':True,'requestedSource':a.a_source,'writer':complete,'finalState':state(),'realAIPageShown':ai_ready}
    close_host();summary_save()

    # D: actual clean desktop with native lyric surface, for editorial icon overlay.
    # Only owned disposable app windows are hidden; music keeps playing.
    seek_bounded(159.0)
    start_host('lyrics',base/'D-clean-desktop')
    apple('tell application "System Events"\nif exists process "Preview" then set visible of process "Preview" to false\nif exists process "Music" then set visible of process "Music" to false\nif exists process "Google Chrome" then set visible of process "Google Chrome" to false\nend tell',required=False)
    wait_state(lambda s:s.get('lyricsHeight',0)>0 and s.get('state')=='playing',8)
    input_action('leave');seek_bounded(159.0);apple('tell application "Music" to pause')
    start=start_recording('D-fullscreen.mov',9)
    apple('tell application "Music" to play');event('D-source-resumed',readback=apple('tell application "Music" to return {player state,player position}',required=False))
    snap('actual-clean-desktop-4k.png')
    complete=finish_recording('D-fullscreen.mov')
    summary['D']={'status':'CAPTURED','requestedSource':159.0,'realNativeLyrics':True,'writer':complete}
    close_host();summary_save()

    # B: fresh actual tray, real page-2 screenshot and optional real AI draft.
    if not play_verified():raise RuntimeError('B source was not ready')
    seek_bounded(a.b_source);apple('tell application "Music" to pause')
    start_host('dual',base/'B-screenshot-draft')
    show_preview(a.page2,'actual-document-page2',actual_size=True)
    if ai_ready:
        native_window('com.google.Chrome','draft-browser-position.json',window_x,112,1352,838)
        (out/'command.json').write_text(json.dumps({'id':str(uuid.uuid4()),'action':'authorize-attachments'}))
        auth=wait_json('attachment-authorization.json',20)
        event('real-product-attachment-authorization',readback=auth)
        draft_ready=auth.get('mayAttach') and fill_actual_draft('请把这页活动方案整理为三条执行建议。')
    else:draft_ready=False;event('real-ai-attachment-blocked',readiness=ai.get('reason'))
    show_preview(a.page2,'capture-page2',actual_size=True)
    snap('actual-document-before-capture-4k.png');input_action('inspect')
    apple('tell application "Music" to play');b_seeked=seek_bounded(a.b_source);apple('tell application "Music" to pause')
    start=start_recording('B-fullscreen.mov',a.b_seconds)
    apple('tell application "Music" to play');event('B-actual-source-resumed',readback=apple('tell application "Music" to return {player state,player position}',required=False))
    wait_offset(start,2);input_action('camera');input_action('region');time.sleep(.5)
    # Page 2 at native Actual Size, inside the verified Preview window. This
    # captures its actual schedule table; the output PNG itself is preserved.
    # Bounds measured from the first actual 4K take: include the header,
    # time column and all three complete rows, without changing the PDF.
    input_action('select-region',window_x+250,290,850,390)
    shot=wait_state(lambda s:bool(s.get('trayVisibleIDs')),8)
    event('actual-screenshot-in-store',state=shot);input_action('leave');time.sleep(.6)
    snap('actual-screenshot-in-tray-4k.png')
    attached_attempt=False;draft_after={}
    if draft_ready and shot.get('trayVisibleIDs'):
        native_window('com.google.Chrome','attachment-destination-position.json',window_x,112,1352,838)
        before=draft_snapshot('actual-draft-before-thumbnail-click.json');snap('before-actual-attach-4k.png')
        attached_attempt=input_action('thumbnail')
        time.sleep(2);draft_after=draft_snapshot('actual-draft-after-thumbnail-click.json')
        event('actual-draft-after-native-click',readback=draft_after,hostState=state());snap('actual-draft-after-click-4k.png')
    complete=finish_recording('B-fullscreen.mov');input_action('inspect',report_label='after-shot')
    summary['B']={'status':'CAPTURED','actualScreenshotInStore':bool(shot.get('trayVisibleIDs')),'actualAssetIDs':shot.get('trayVisibleIDs',[]),'requestedSource':a.b_source,'seekConfirmed':b_seeked,'actualNativeAttachmentClick':attached_attempt,'draftReadback':draft_after,'attachmentSuccessClaimed':False,'messagesSent':False,'writer':complete,'finalState':state()}
    summary_save()

    # C: real reorder. The lower lyric row is moved BEFORE the upper tray,
    # unlike the v5 no-op that moved the tray before its existing successor.
    seek_bounded(163.0)
    (out/'command.json').write_text(json.dumps({'id':str(uuid.uuid4()),'action':'show-management'}))
    wait_json('management-shown.json',8)
    time.sleep(.5);input_action('inspect',report_label='before-reorder')
    before_order=state().get('hostOrder',[]);snap('actual-order-before-4k.png')
    start=start_recording('C-fullscreen.mov',12)
    wait_offset(start,1.0);reordered=input_action('reorder')
    actual=wait_state(lambda s:s.get('hostOrder',[])!=before_order,5)
    event('actual-order-after-drag',before=before_order,after=actual.get('hostOrder'),inputPosted=reordered)
    snap('actual-order-after-drag-4k.png');input_action('close-management')
    time.sleep(.4);input_action('leave');snap('actual-dual-reordered-desktop-4k.png')
    complete=finish_recording('C-fullscreen.mov')
    summary['C']={'status':'CAPTURED','beforeOrder':before_order,'afterOrder':actual.get('hostOrder'),'actualOrderChanged':bool(reordered and actual.get('hostOrder')!=before_order),'writer':complete,'noSyntheticOrderChange':True}
    close_host();summary['status']='CAPTURED';summary_save()

except Exception as error:
    summary['status']='PARTIAL_OR_BLOCKED';summary['error']=str(error);summary_save()
    try:snap('failure-desktop-4k.png')
    except Exception:pass
    # Preserve a still-running real stream through normal stop/finalization.
    if recorder and recorder.poll() is None:
        (out/'stop-recorder').touch()
        try:recorder.wait(timeout=20)
        except subprocess.TimeoutExpired:summary['recorderStillRunningAtFailure']=True;summary_save()
    raise
finally:
    if host:
        try:close_host()
        except Exception as error:summary['hostShutdownError']=str(error)
    if permission:
        try:(base/'permission-result.json').write_text(json.dumps(stop_cloud_ui(permission),ensure_ascii=False,indent=2)+'\n')
        except Exception:pass
    apple('tell application "Music" to pause',required=False);summary_save()
