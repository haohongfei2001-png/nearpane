from pathlib import Path
import datetime, hashlib, json, subprocess, sys, time
session=Path('/private/tmp/nearpane009-validation/ui-ime-e1180795-release-first')
sys.path.insert(0,str(session));import operate as o
state=json.loads((session/'state.json').read_text())
data=Path(state['generation'])/'Nearpane'
result={'source':state['source'],'pid':state['candidatePID'],'input':'real WeType key codes; physical HID page buttons','steps':[]}
def snapshot(stage):
 rows=o.act('tree')
 selected=[{k:r[k] for k in ['id','value','AXFocused','AXSelectedTextRange','AXSelectedText','frame'] if k in r} for r in rows if r.get('id') in ['quick-notes-editor','notebook-editor-document']]
 item={'stage':stage,'at':datetime.datetime.now(datetime.timezone.utc).isoformat(),'ui':selected}
 result['steps'].append(item)
 (session/'ime-escape.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
 return {r['id']:r['value'] for r in selected}
def capture(stage):
 windows=o.act('windows')
 main=[w for w in windows if w.get('kCGWindowOwnerPID')==state['candidatePID'] and w.get('kCGWindowName')=='Nearpane' and w.get('kCGWindowLayer')==0]
 assert len(main)==1,main
 window=main[0];name=stage+'.png'
 subprocess.run(['/usr/sbin/screencapture','-x','-l',str(window['kCGWindowNumber']),str(session/name)],check=True,timeout=15)
 result.setdefault('screenshots',[]).append({'file':name,'window':window,'sha256':hashlib.sha256((session/name).read_bytes()).hexdigest()})
def files():
 return {name:(data/name).read_text() for name in ['sidebar-notebook.json','sidebar-notebook.journal-v2.jsonl'] if (data/name).exists()}
before=snapshot('before-escape-precondition')
assert before['quick-notes-editor']==before['notebook-editor-document']
original=before['notebook-editor-document']
o.act('focus','notebook-editor-document')
o.act('key','notebook-editor-document',keyCode=126,flags=1048576)
for key in [45,34,4,0,31]:
 o.act('key','notebook-editor-document',keyCode=key);time.sleep(.07)
marked=snapshot('composing-at-start-before-escape')
assert marked['notebook-editor-document']=="ni'hao"+original,marked
assert marked['quick-notes-editor']==original
capture('escape-precondition-composing')
o.act('key','notebook-editor-document',keyCode=53);time.sleep(.1)
canceled=snapshot('after-escape-cancel')
assert canceled['quick-notes-editor']==original and canceled['notebook-editor-document']==original,canceled
o.act('key','notebook-editor-document',keyCode=125,flags=1048576)
o.act('type','notebook-editor-document',text='。')
before=snapshot('before-tail-composition')
assert before['quick-notes-editor']==before['notebook-editor-document']
base=before['notebook-editor-document']
for key in [45,34,4,0,31]:
 o.act('key','notebook-editor-document',keyCode=key);time.sleep(.07)
marked=snapshot('composing-at-end')
assert marked['notebook-editor-document']==base+"ni'hao",marked
assert marked['quick-notes-editor']==base
capture('escape-tail-composing')
o.act('click','settings-nav-tasksArchive');time.sleep(.25)
snapshot('after-tasks-page')
o.act('click','settings-nav-memoArchive');time.sleep(.3)
returned=snapshot('after-notebook-return')
expected=base+'nihao'
result['expected']=expected
result['passed']=returned.get('quick-notes-editor')==expected and returned.get('notebook-editor-document')==expected
result['files']=files()
capture('escape-return')
(session/'ime-escape.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'passed':result['passed'],'expected':expected,'returned':returned},ensure_ascii=False))
