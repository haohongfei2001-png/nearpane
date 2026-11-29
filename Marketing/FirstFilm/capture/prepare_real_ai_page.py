#!/usr/bin/env python3
"""Prepare one owned Chrome window; inspect the real ChatGPT page without input.

Never uploads, edits the webpage, clicks Send, or substitutes a fixture. A
visible composer opener is readiness to ATTEMPT the later real native click,
not proof that an upload is allowed or completed. All blockers exit zero so
the independently valuable native capture can continue.
"""
import argparse,hashlib,json,os,platform,plistlib,subprocess,time,urllib.request,uuid
from pathlib import Path

DOM = r'''(() => {
  const shown=e=>!!e&&e.getClientRects().length>0&&getComputedStyle(e).visibility!=='hidden'&&getComputedStyle(e).display!=='none';
  const rect=e=>{const r=e.getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height}};
  const label=e=>[e.getAttribute('aria-label'),e.getAttribute('data-testid'),e.getAttribute('title'),e.innerText].filter(Boolean).join(' ').trim().slice(0,160);
  const editors=[...new Set(document.querySelectorAll('#prompt-textarea,[contenteditable="true"][role="textbox"],textarea'))].filter(shown).filter(e=>!e.closest('aside,header,nav,[role="search"]'));
  const controls=[...document.querySelectorAll('button,[role="button"]')].filter(shown);
  const candidates=controls.filter(e=>/composer.*(?:plus|attach)|(?:plus|attach).*composer|add photos|add files|attach file|添加照片|添加文件|上传文件|附加文件/i.test(label(e)));
  const explicit=candidates.filter(e=>/add photos|add files|attach file|添加照片|添加文件|上传文件|附加文件/i.test(label(e)));
  const dialogs=[...document.querySelectorAll('[role="dialog"],[aria-modal="true"]')].filter(shown).map(e=>({text:(e.innerText||'').trim().slice(0,500),rect:rect(e)}));
  const body=(document.body?.innerText||'').slice(0,18000);
  const challenge=/just a moment|verify (?:you are|you're) human|checking your browser|security verification|verify you are not a robot|验证您是人类|安全验证/i.test(document.title+' '+body.slice(0,4000));
  const loginBlocker=dialogs.some(e=>/log in|sign in|登录|登入/i.test(e.text))||/log in to (?:continue|upload)|sign in to (?:continue|upload)|登录后.{0,12}(?:上传|继续)/i.test(body);
  return JSON.stringify({url:location.href,title:document.title,readyState:document.readyState,visibility:document.visibilityState,documentHasFocus:document.hasFocus(),composerCandidates:editors.slice(0,4).map(e=>({tag:e.tagName,role:e.getAttribute('role'),editable:!e.disabled&&e.getAttribute('aria-disabled')!=='true',rect:rect(e)})),attachmentControls:candidates.slice(0,8).map(e=>({label:label(e),rect:rect(e),enabled:!e.disabled&&e.getAttribute('aria-disabled')!=='true'})),hasExplicitAttachmentEntry:explicit.length>0,hasComposerAttachmentOpener:candidates.length>0,fileInputCount:document.querySelectorAll('input[type="file"]').length,challenge,loginBlocker,blockingDialogs:dialogs});
})()'''

APPLE = '''on run argv
tell application id "com.google.Chrome"
if (count of windows) is 0 then return "NO_WINDOW"
return execute active tab of front window javascript (item 1 of argv)
end tell
end run'''

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--output',type=Path,required=True);p.add_argument('--native-window',type=Path,required=True)
    p.add_argument('--x',type=int,default=2040);p.add_argument('--y',type=int,default=112)
    p.add_argument('--width',type=int,default=1352);p.add_argument('--height',type=int,default=838)
    p.add_argument('--display-index',type=int,default=2);p.add_argument('--page-seconds',type=float,default=22)
    a=p.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=True)
    status={'status':'BLOCKED','realPage':'https://chatgpt.com/','writesToPage':False,'uploads':False,'messagesSent':False,'events':[]}
    def save(name,obj): (out/name).write_text(json.dumps(obj,ensure_ascii=False,indent=2)+'\n')
    def event(kind,**data): status['events'].append({'event':kind,'monotonic':time.monotonic(),**data})
    def run(args,timeout=15):
        try:
            r=subprocess.run([str(x) for x in args],capture_output=True,text=True,timeout=timeout)
            return r.returncode,r.stdout,r.stderr
        except subprocess.TimeoutExpired:return 124,'','bounded subprocess timeout'
    def snapshot(name):
        code,_,err=run(['/usr/sbin/screencapture','-x','-D',str(a.display_index),out/name],12)
        event('actual-display-snapshot',file=name,exitCode=code,error=err[-300:])
    try:
        if platform.system()!='Darwin' or os.environ.get('GITHUB_ACTIONS')!='true':
            status['reason']='ISOLATED_MACOS_ACTIONS_REQUIRED';return
        temp=Path(os.environ['RUNNER_TEMP']).resolve();owned=temp/('film-ai-'+uuid.uuid4().hex);owned.mkdir()
        status['ownedDirectory']=str(owned)
        code,pids,_=run(['pgrep','-x','Google Chrome'],5)
        if code==0 and pids.strip():
            status['reason']='CHROME_ALREADY_RUNNING_OUTSIDE_THIS_HELPER';return
        chrome=Path('/Applications/Google Chrome.app')
        requirement='anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV"'
        installed_rc,_,installed_error=run(['/usr/bin/codesign','--verify','--strict','--deep','-R','='+requirement,chrome],30) if chrome.exists() else (1,'','not installed')
        if installed_rc:
            event('installed-chrome-not-usable',error=installed_error[-600:],action='Download a fresh official signed app into owned temp directory; keep the installed app unchanged')
            dmg=owned/'googlechrome.dmg';mount=owned/'mount';mount.mkdir()
            url='https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg'
            event('official-chrome-download',url=url)
            with urllib.request.urlopen(url,timeout=90) as response,dmg.open('wb') as destination:
                while block:=response.read(1024*1024): destination.write(block)
            event('official-chrome-dmg',sha256=hashlib.sha256(dmg.read_bytes()).hexdigest(),bytes=dmg.stat().st_size)
            rc,_,error=run(['hdiutil','attach','-nobrowse','-readonly','-mountpoint',mount,dmg],45)
            if rc:status['reason']='CHROME_DMG_MOUNT_FAILED';status['error']=error[-600:];return
            try:
                chrome=owned/'Google Chrome.app'
                rc,_,error=run(['/usr/bin/ditto',mount/'Google Chrome.app',chrome],60)
                if rc:status['reason']='CHROME_COPY_FAILED';status['error']=error[-600:];return
            finally:run(['hdiutil','detach',mount],20)
        requirement='anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV"'
        rc,_,error=run(['/usr/bin/codesign','--verify','--strict','--deep','-R','='+requirement,chrome],30)
        if rc:status['reason']='OFFICIAL_CHROME_SIGNATURE_NOT_VERIFIED';status['error']=error[-600:];return
        info=plistlib.loads((chrome/'Contents/Info.plist').read_bytes())
        status['chrome']={'app':str(chrome),'version':info.get('CFBundleShortVersionString'),'signatureVerified':True}
        menu=out/'film-chrome-menu';source=Path(__file__).with_name('FilmChromeMenu.swift')
        rc,std,error=run(['swiftc','-swift-version','5','-O',source,'-framework','AppKit','-framework','ApplicationServices','-o',menu],45)
        (out/'chrome-menu-build.log').write_text(std+error)
        if rc:status['reason']='NATIVE_MENU_HELPER_BUILD_FAILED';return
        profile=owned/'profile';profile.mkdir()
        log=(out/'chrome-process.log').open('w')
        # Normal LaunchServices opening registers an app copied into owned temp
        # storage; the later product permission checker can resolve its bundle.
        launcher=subprocess.Popen(['/usr/bin/open','-a',str(chrome),'--args','--user-data-dir='+str(profile),'--no-first-run','--no-default-browser-check','--new-window','https://chatgpt.com/'],stdout=log,stderr=subprocess.STDOUT)
        launch_deadline=time.monotonic()+8;actual_pid=None
        while time.monotonic()<launch_deadline:
            rc,pids,_=run(['pgrep','-x','Google Chrome'],2)
            ids=[int(v) for v in pids.split() if v.isdigit()]
            if rc==0 and len(ids)==1:actual_pid=ids[0];break
            time.sleep(.25)
        status['chrome'].update({'pid':actual_pid,'launcherPID':launcher.pid,'profile':str(profile),'securityBypassFlags':False})
        if actual_pid is None:status['reason']='ONE_OWNED_CHROME_PROCESS_DID_NOT_APPEAR';return
        time.sleep(1.0)
        rc,_,err=run([a.native_window,'com.google.Chrome',out/'chrome-window-placement.json',a.x,a.y,a.width,a.height],12)
        event('native-window-placement',exitCode=rc,error=err[-400:])
        # This is a real native menu action, not a browser-preference/TCC write.
        rc,_,err=run([menu,out/'chrome-javascript-menu.json'],15)
        event('native-javascript-menu',exitCode=rc,error=err[-400:])
        snapshot('real-ai-page-initial.png')
        menu_state=json.loads((out/'chrome-javascript-menu.json').read_text()) if (out/'chrome-javascript-menu.json').exists() else {}
        if menu_state.get('status')!='READY':
            status['reason']='CHROME_JAVASCRIPT_MENU_UNAVAILABLE';status['menu']=menu_state;return
        deadline=time.monotonic()+max(15,min(25,a.page_seconds));samples=[]
        while time.monotonic()<deadline:
            rc,result,error=run(['/usr/bin/osascript','-e',APPLE,DOM],min(5,max(.5,deadline-time.monotonic())))
            facts=None
            if rc==0:
                try:facts=json.loads(result)
                except ValueError:pass
            if facts:
                facts['observedAtMonotonic']=time.monotonic();samples.append(facts);status['page']=facts
                if facts.get('challenge'):
                    status['reason']='REAL_PAGE_CHALLENGE';break
                if facts.get('loginBlocker'):
                    status['reason']='REAL_PAGE_REQUIRES_SIGN_IN';break
                usable=[e for e in facts.get('composerCandidates',[]) if e.get('editable')]
                available=any(e.get('enabled') for e in facts.get('attachmentControls',[]))
                if facts.get('url','').split('?')[0].rstrip('/')=='https://chatgpt.com' and len(usable)==1 and available:
                    status['status']='READY_FOR_NATIVE_ATTEMPT'
                    status['reason']='Real editable composer and observed attachment opener; later actual upload remains unverified'
                    break
            else: event('readonly-page-read-unavailable',exitCode=rc,error=error[-500:])
            time.sleep(.4)
        else:status['reason']='NO_USABLE_COMPOSER_OR_ATTACHMENT_OPENER_WITHIN_BOUND'
        save('real-ai-page-observations.json',samples)
    except Exception as e:
        status['reason']='PREPARATION_BLOCKED';status['error']=str(e)[:800]
    finally:
        if platform.system()=='Darwin' and os.environ.get('GITHUB_ACTIONS')=='true':snapshot('real-ai-page-final.png')
        status['retainedBrowserForCapture']=status.get('chrome',{}).get('pid') is not None
        save('ai-page-status.json',status)
        print(json.dumps({'status':status['status'],'reason':status.get('reason'),'manifest':str(out/'ai-page-status.json')},ensure_ascii=False))

if __name__=='__main__':main()
