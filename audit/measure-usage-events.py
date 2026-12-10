"""Measure one steady-events.jsonl stream; combine only disjoint process time windows.

Elapsed seconds are a qualified span of native activity and response observation.
Do not add a pilot, scans from other processes, screenshot review, setup, or idle time.
"""
import json,sys
from pathlib import Path
from collections import Counter
def measure(path):
 rows=[json.loads(l) for l in path.read_text().splitlines()]
 spans=[]
 anchor=None
 kinds=Counter();unmet=Counter();missing=Counter();reads=Counter(); themes=Counter()
 def event_type(r):
    kind=r['kind']
    if kind=='press':
        if r['method'].startswith('CG mouse'):return 'hit'
        if r.get('ax')==0:return 'ax'
        return 'break'
    if kind=='resize':return 'resize' if r.get('ax')==0 and r.get('before')!=r.get('actual') else 'break'
    if kind=='readback':return 'read' if r['met'] else 'break'
    if kind in ('snapshot','round'):return 'skip'
    return 'break'
 for r in rows:
    kind=event_type(r);kinds[kind]+=1
    if r['kind']=='unavailable':missing[r.get('id') or r.get('input') or r.get('action')]+=1
    if r['kind']=='readback':(reads if r['met'] else unmet)[r['check']]+=1
    if kind=='skip':continue
    if kind=='break':
        anchor=None;continue
    end=r['uptime']; start=end-max(0,r.get('dispatchSeconds',0))
    # Count verified event posting. Bridge native events only within an uninterrupted
    # burst, with two timestamps and at least one matched physical hit or observation.
    if start<end:spans.append((start,end))
    if anchor:
        prior,t=anchor
        if 0<start-t<=2.5 and not (prior=='ax' and kind=='ax'):
            spans.append((t,start));themes[r.get('theme')]+=start-t
    anchor=(kind,end)
 ordered=sorted(spans); merged=[]
 for a,b in ordered:
    if merged and a<=merged[-1][1]:merged[-1][1]=max(merged[-1][1],b)
    else:merged.append([a,b])
 return dict(seconds=round(sum(b-a for a,b in merged),3),kinds=kinds,unmet=unmet,missing=missing,reads=reads,intervals=len(merged),maxPause=2.5)
if __name__=='__main__':
 for name in sys.argv[1:]:
    print(name,json.dumps(measure(Path(name)),ensure_ascii=False))
