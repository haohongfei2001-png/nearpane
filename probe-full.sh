#!/bin/bash
# External UI probe for a disposable macos-26 Actions runner. The observer, not
# Nearpane, needs AX, event posting and capture. No TCC changes or test flags.
set -euo pipefail
[[ ${RUNNER_ENVIRONMENT:-} == github-hosted && ${GITHUB_ACTIONS:-} == true && $(uname -s) == Darwin ]] || exit 2
: "${APP:?}" "${OUT:?}" "${USAGE_SOURCE:?}" "${USAGE_VERSION:?}" "${USAGE_BUILD:?}"
[[ $OUT == /* && -d "$OUT" && -x "$APP/Contents/MacOS/NearpaneHost" ]]
[[ $USAGE_SOURCE =~ ^[0-9a-f]{40}$ && $USAGE_VERSION == 0.0.13 && $USAGE_BUILD == 133 ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export INPUT_TOOL="$tmp/observer"
python3 - <<'PY'
import json, os, plistlib, pathlib
out=pathlib.Path(os.environ['OUT'])
if any(out.iterdir()): raise SystemExit("Use a fresh evidence directory")
p=plistlib.loads((pathlib.Path(os.environ['APP'])/'Contents/Info.plist').read_bytes())
actual={k:str(p.get(k)) for k in ('NearpaneSourceRevision','NearpaneReleasePreset','CFBundleShortVersionString','CFBundleVersion')}
(out/'candidate.json').write_text(json.dumps(actual,indent=2))
if list(actual.values()) != [os.environ['USAGE_SOURCE'],'0.0.13','0.0.13','133']:
    raise SystemExit("Candidate identity mismatch")
PY
# Pin the shared harness, even if this launcher is on a later verification commit.
shasum -a 256 -c - <<'SUMS' | tee "$OUT/harness.txt"
335bfd661f59ca29dd37fbcd1e4025cb15515c0f58ae50e9359fc4c977334983  audit/ui.sh
1b52d36d76249c4e2a4d9cc4061cc8b9032bdffa99a604d4a97fc7d22df6577b  audit/file_ax.m
b103417e5dcba79060e5aa416db2b999bc3852914c6815a44eae247324a3c723  audit/usage-009-native-fullscreen.py
SUMS
sw_vers >> "$OUT/harness.txt"
xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices audit/file_ax.m -o "$INPUT_TOOL"
"$INPUT_TOOL" access | tee "$OUT/observer.json" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if all(d.get(k) for k in ("ax","post","screen")) else "Observer access incomplete")'
open "$APP"
sleep 2
open "$APP"
OUT="$OUT/startup/setup" bash audit/ui.sh > "$OUT/setup.log" 2>&1

# The pinned audit already inventories and hit-tests domain buttons, but only
# clicks legacy restore buttons. Exercise the actual notebook button on 133.
sed -e '/^available=/c\
available=[c for c in controls if c["hit"] and c["id"]=="nearpane-domain-com.holdsnow.nearpane.memo"]
' -e '/^    snapshot("05-clicked-entry")/a\
    event("entry-readback",selected=selected,editor=node("quick-notes-editor"))
' audit/usage-009-native-fullscreen.py > "$tmp/textedit.py"
diff -u audit/usage-009-native-fullscreen.py "$tmp/textedit.py" > "$OUT/observer.diff" || [[ $? == 1 ]]
unset NP_FS_RESUME NP_RIGHT_GRIP
rc=0
OUT="$OUT/fullscreen" python3 "$tmp/textedit.py" > "$OUT/textedit.log" 2>&1 || rc=$?
if [[ $rc != 0 ]]; then tail -30 "$OUT/textedit.log"; fi

# The legacy script exits zero even when no product panel was present. Require
# both the independent TextEdit AX witness and actual system hit tests.
verdict=0
python3 - "$rc" <<'PY' || verdict=$?
from pathlib import Path
import json, os, sys
out=Path(os.environ['OUT'])
root=out/'fullscreen'
events=root/'events.jsonl'
rows=[json.loads(s) for s in events.read_text().splitlines()] if events.exists() else []
def event(name):
    return next((r for r in rows if r['event']==name),{})
ident=event('identity')
pref=event('preference')
pid=ident.get('pid')
memo='nearpane-domain-com.holdsnow.nearpane.memo'
notice=pref.get('permissionNotice') or {}
checks={'scenarioCompleted':int(sys.argv[1])==0,
        'candidate':bool(pid and ident.get('source')==os.environ['USAGE_SOURCE']),
        'fullscreenEnabled':str(pref.get('enabled')).lower() in ('true','1'),
        'hostLacksAX':bool(notice.get('id')=='np.fullscreen.permission-needed' and notice.get('frame'))}
scenes={}
for row in rows:
    if row['event']!='scene': continue
    stage=row['stage']
    cg=row['cg']
    hit=next((c for c in row['controls'] if c['id']==memo and c['hit'] and c.get('hitPID')==pid),None)
    panels=[]
    if hit:
        x,y=hit['point']
        for w in cg['visible']:
            r=w['rect']
            if w['pid']==pid and w['layer']>0 and r['X']<=x<r['X']+r['Width'] and r['Y']<=y<r['Y']+r['Height']:
                panels.append(w)
    p=panels[0] if len(panels)==1 else {}
    fs=stage not in ('01-normal','06-exit-fullscreen')
    scenes[stage]={'witness':bool(row['textEditVisible'] and cg.get('fixtureFullscreen') is fs
                                  and row['textEditFullscreen']==str(fs).lower()),
                   'screenshot':(root/(stage+'.png')).is_file(),'hit':bool(p),
                   'panel':p.get('num'),'width':p.get('rect',{}).get('Width',0)}
before,early,settled,late,opened,back=[scenes.get(s,{}) for s in
    ('01-normal','02-fullscreen','03-settled','04-recheck','05-clicked-entry','06-exit-fullscreen')]
for key,scene in [('before',before),('settled',settled),('recheck',late),('expanded',opened),('returned',back)]:
    checks[key]=all(scene.get(k) for k in ('witness','hit','screenshot'))
checks['sameCompactRail']=bool(settled and late and settled['panel']==late['panel']
    and settled['width']==late['width'] and 0<late['width']<before.get('width',0))
checks['clickExpandedNotebook']=bool(opened and late and opened['panel']==late['panel']
    and opened['width']>late['width'] and event('entry-readback').get('selected',{}).get('id')==memo)
checks['ordinaryWidthRestored']=bool(back and before and abs(before['width']-back['width'])<=1)
report={'status':'PASS' if all(checks.values()) else 'NOT_VERIFIED','checks':checks,'scenes':scenes,
        'firstSampleHit':early.get('hit'),'source':os.environ['USAGE_SOURCE'],'pid':pid}
(out/'fullscreen-summary.json').write_text(json.dumps(report,indent=2))
print(json.dumps(report))
sys.exit(0 if all(checks.values()) else 1)
PY

# Keep the independent two-marker desktop round trip separate. Neither a
# shortcut nor an empty Mission Control inventory proves that a Space changed.
if [[ ${RUN_SPACES:-1} == 1 && $rc == 0 ]]; then
    (
        echo 'ecf456d399971baf4d2dc603b0dadcecd37dc36b61ada01e322e7d7e5b5c19b2  audit/spaces.swift' | shasum -a 256 -c - &&
        xcrun swiftc -swift-version 5 audit/spaces.swift -o "$tmp/spaces" &&
        "$tmp/spaces" "$APP" "$OUT/spaces"
    ) > "$OUT/spaces.log" 2>&1 || echo 'Ordinary desktop probe could not complete, see spaces.log'
    python3 - <<'PY'
from pathlib import Path
import os, json
out=Path(os.environ['OUT'])
src=out/'spaces/summary.json'
s=json.loads(src.read_text()) if src.exists() else {}
witness='VERIFIED_BY_TWO_MARKERS_AND_CLOSED_OVERVIEW'
switched=s.get('spaceStatus')==witness and s.get('returnStatus')==witness
buttons={k:any(i.startswith('nearpane-domain-com.') for i in s.get(k,[]))
         for k in ('controlsOnA','controlsOnB','controlsAfterReturn')}
result={'roundTrip':switched,'domainButtons':buttons,
        'status':'PASS' if switched and all(buttons.values()) else 'NOT_VERIFIED'}
(out/'spaces-summary.json').write_text(json.dumps(result,indent=2))
print('Secondary desktop probe',result)
PY
fi
exit "$verdict"
