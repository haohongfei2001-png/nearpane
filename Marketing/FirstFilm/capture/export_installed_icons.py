#!/usr/bin/env python3
"""Copy official installed app artwork only; never fabricate product icons."""
import hashlib,json,os,platform,plistlib,shutil,subprocess,sys
from pathlib import Path
assert platform.system()=='Darwin' and os.environ.get('GITHUB_ACTIONS')=='true'
out=Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=True)
records=[]
for slug,candidates in [('apple-music',['/System/Applications/Music.app','/Applications/Music.app']),('qq-music',['/Applications/QQMusic.app','/Applications/QQ音乐.app']),('netease-cloud-music',['/Applications/NeteaseMusic.app','/Applications/网易云音乐.app'])]:
 app=next((Path(x) for x in candidates if Path(x).exists()),None)
 if not app:records.append({'slug':slug,'status':'NOT_INSTALLED'});continue
 info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
 name=info.get('CFBundleIconFile','');res=app/'Contents/Resources'
 icon=res/name if name else None
 if icon and not icon.exists():icon=res/(name+'.icns')
 if not icon or not icon.exists():
  choices=list(res.glob('*.icns'));icon=choices[0] if len(choices)==1 else None
 if not icon or not icon.exists():records.append({'slug':slug,'status':'NO_UNAMBIGUOUS_ICNS','app':str(app),'iconField':name});continue
 copied=out/(slug+'.icns');shutil.copyfile(icon,copied)
 png=out/(slug+'.png');r=subprocess.run(['sips','-s','format','png',str(copied),'--out',str(png)],capture_output=True,text=True)
 if r.returncode==0:subprocess.run(['sips','-Z','512',str(png)],check=True,capture_output=True)
 records.append({'slug':slug,'status':'EXPORTED','app':str(app),'bundleID':info.get('CFBundleIdentifier'),'version':info.get('CFBundleShortVersionString'),'source':str(icon),'icnsSHA256':hashlib.sha256(copied.read_bytes()).hexdigest(),'pngSHA256':hashlib.sha256(png.read_bytes()).hexdigest() if png.exists() else None,'usage':'Actual compatibility identification only; no endorsement'})
(out/'icons.json').write_text(json.dumps(records,ensure_ascii=False,indent=2)+'\n')
