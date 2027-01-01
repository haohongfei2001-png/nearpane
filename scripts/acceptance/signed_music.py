"""Isolated signed Apple Music transport and local lyric exercise on hosted QA only."""
import json
from pathlib import Path
import subprocess
import os

def run(case,u):
    u.hosted()
    case.prepare()
    require=u.require
    root=Path('qa/audit')
    require(subprocess.check_output(['git','-C','qa','rev-parse','HEAD'], text=True).strip()=='86279b36806c84053492d826c0e4d54605da767b','Wrong observer')
    patch=Path('scripts/acceptance/reader-022.patch').resolve()
    subprocess.run(['git','-C','qa','apply','--check',patch], check=True)
    subprocess.run(['git','-C','qa','apply',patch], check=True)
    env=dict(os.environ,NP_TEST_LYRIC_RANGE='1', NP_TEST_LYRIC_EDGE='1',NP_LYRIC_OCR_BINARY=str(case.work/'lyric-ocr'))
    env.pop('GH_TOKEN',None)
    env.pop('GITHUB_TOKEN',None)
    case.receipt.update(readerPatch=u.install.digest(patch))
    subprocess.run(['python3','-B',root/'prepare_lyric_ocr.py','--binary',env['NP_LYRIC_OCR_BINARY'],'--output',case.work/'ocr'],env=env,check=True,timeout=155)
    profile=case.launch('ordinary',require_window=True)
    case.verify_installed_signatures(profile)
    out=case.work/'player'
    result=subprocess.run(['python3','-B',root/'music_use.py',case.app,out,'--expected-source',case.args.expected_source,
        '--version','0.0.24','--build','151','--lyrics'],timeout=540,env=env)
    report=case.read_json(out/'receipt.json')
    require(report['host']['executableSHA256']==case.receipt['executableSHA256'] and
            report['host']['pid']==case.active_identity['pid'] and report['source']==case.args.expected_source,'Wrong running Music host')
    case.write('player.json',report)
    print(json.dumps(dict(checks=report.get("checks"),reason=report.get("fullLyrics",{}).get("reason"))),flush=True)
    case.receipt.update(playerChecks=report.get('checks',{}),playerStatus=report['status'],playerReason=report.get('reason'))
    case.save()
    case.terminate('after-music')
    if report.get("exitExpectedTitle"):
        pid=int(report["musicPID"])
        active=subprocess.check_output(["/bin/ps","-p",str(pid),"-o","comm="],text=True).strip()
        require(active.endswith("/Music.app/Contents/MacOS/Music") or active=="Music","Original player did not survive host exit")
        script='tell application id "com.apple.Music" to return (name of current track as text) & linefeed & (player state as text) & linefeed & (player position as text)'
        player=subprocess.check_output(["osascript","-e",script],text=True).strip().splitlines()
        require(player[0]==report["exitExpectedTitle"] and player[1]=="playing" and float(player[2])>=float(report["seek"]["after"]["seconds"]),"Changed track or playback on host exit")
        case.passed("playerUnaffectedByHostExit",playerPID=pid,afterSeconds=float(player[2]))
        subprocess.run(["osascript","-e",'tell application id "com.apple.Music" to quit'],check=True)
    require(result.returncode==0 and report['status']=='COMPLETED','Player or reader observations incomplete')
    require(report['checks'].get('nativeSeekConfirmed') and case.receipt['checks'].get('playerUnaffectedByHostExit')=='PASS','No complete seek / exit observation')
    case.passed('hostedLocalPlayback',**report['checks'])
    subprocess.run(['python3','-I','scripts/acceptance/verify-lyric-selection.py',out/'receipt.json'],check=True,env=env)
    case.passed('localLyricSelection')
    case.receipt.update(status='PASS_SCOPED_MUSIC',scope='Two local test signals in real Music on hosted macOS, no commercial catalog or account.')
