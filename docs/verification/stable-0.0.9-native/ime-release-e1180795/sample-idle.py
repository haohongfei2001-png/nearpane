from pathlib import Path
import datetime, json, os, subprocess, time
session=Path('/private/tmp/nearpane009-validation/ui-ime-e1180795-release-restart')
state=json.loads((session/'state.json').read_text())
pid=state['candidatePID'];app=state['app'];home=state['testHome']
env=dict(os.environ,LC_ALL='C')
def cpu_seconds(value):
 parts=value.split(':')
 return sum(float(part)*60**i for i,part in enumerate(reversed(parts)))
def processes():
 rows={}
 text=subprocess.check_output(['/bin/ps','-A','-o','pid=,ppid=,time=,rss=,lstart=,comm='],text=True,env=env)
 for line in text.splitlines():
  parts=line.split(None,9)
  if len(parts)!=10:continue
  p=int(parts[0]);rows[p]={'pid':p,'ppid':int(parts[1]),'cpuSeconds':cpu_seconds(parts[2]),'rssKiB':int(parts[3]),'started': ' '.join(parts[4:9]),'executable':parts[9]}
 return rows
initial=processes()
assert initial[pid]['executable']==app+'/Contents/MacOS/NearpaneHost'
expected=json.loads((session/'after-normal-restart.json').read_text())['expected']
data=Path(state['generation'])/'Nearpane'
record={'source':state['source'],'app':app,'hostPID':pid,'scope':'60-second no-input sample after real IME/restart; management window closed; memo sidebar visible; Chrome frontmost; isolated synthetic home','intervalSeconds':1,'cpuMethod':'Delta of ps TIME cumulative user+system CPU; percentages are CPU seconds / wall seconds * 100 (one logical core = 100%). ps TIME precision is 0.01 seconds.','processCountScope':'New PID/start-time identities observed at one-second snapshots through exact bundle/home paths or descendant PPIDs. Very short processes between snapshots can be missed; not an exhaustive exec count.','taskRecords':len(json.loads((data/'sidebar-notebook.json').read_text())['taskRecords']),'notebookUTF16Length':len(expected.encode('utf-16-le'))//2,'logicalCPUCount':int(subprocess.check_output(['/usr/sbin/sysctl','-n','hw.logicalcpu'],text=True)),'power':subprocess.check_output(['/usr/bin/pmset','-g','batt'],text=True).strip(),'samples':[]}
assert record['taskRecords']==7
known={pid};seen={};start=time.monotonic()
record['startedUTC']=datetime.datetime.now(datetime.timezone.utc).isoformat()
record['loadAverageStart']=os.getloadavg()
for i in range(61):
 delay=start+i-time.monotonic()
 if delay>0:time.sleep(delay)
 rows=processes()
 selected={p for p,r in rows.items() if p==pid or r['executable'].startswith(app+'/') or r['executable'].startswith(home+'/')}
 changed=True
 while changed:
  added={p for p,r in rows.items() if r['ppid'] in selected}
  changed=bool(added-selected);selected.update(added)
 elapsed=time.monotonic()-start
 items=[rows[p] for p in sorted(selected)]
 builds=[{'pid':r['pid'],'name':Path(r['executable']).name} for r in rows.values() if Path(r['executable']).name in ['swift','swift-frontend','swift-build','clang','clang++','rustc','cargo','xcodebuild','ninja','make','ld']]
 for r in items:
  key=str(r['pid'])+'|'+r['started']
  if key not in seen:seen[key]={'first':dict(r),'firstSeenSeconds':elapsed,'initial':i==0,'rssMinKiB':r['rssKiB'],'rssMaxKiB':r['rssKiB']}
  s=seen[key];s['last']=dict(r);s['lastSeenSeconds']=elapsed;s['rssMinKiB']=min(s['rssMinKiB'],r['rssKiB']);s['rssMaxKiB']=max(s['rssMaxKiB'],r['rssKiB'])
 record['samples'].append({'offsetSeconds':elapsed,'processes':items,'buildProcesses':builds})
 if i in [0,30,60]:print(json.dumps({'sample':i,'elapsed':elapsed,'ownedProcesses':len(items),'buildProcesses':builds}),flush=True)
record['elapsedSeconds']=record['samples'][-1]['offsetSeconds']-record['samples'][0]['offsetSeconds']
record['loadAverageEnd']=os.getloadavg()
record['finishedUTC']=datetime.datetime.now(datetime.timezone.utc).isoformat()
summary=[]
for s in seen.values():
 r=s['last'];delta=r['cpuSeconds']-(s['first']['cpuSeconds'] if s['initial'] else 0)
 summary.append({'pid':r['pid'],'started':r['started'],'executable':r['executable'],'presentAtFirstSample':s['initial'],'firstSeenSeconds':s['firstSeenSeconds'],'lastSeenSeconds':s['lastSeenSeconds'],'observedCPUSeconds':delta,'meanCPUPercentOfOneCore':delta/record['elapsedSeconds']*100,'rssMinKiB':s['rssMinKiB'],'rssMaxKiB':s['rssMaxKiB']})
record['processSummary']=summary
record['newObservedProcessIdentities']=sum(not s['initial'] for s in seen.values())
record['observedBuildProcesses']=any(s['buildProcesses'] for s in record['samples'])
record['observedTotalCPUSeconds']=sum(s['observedCPUSeconds'] for s in summary)
record['meanObservedTotalCPUPercentOfOneCore']=record['observedTotalCPUSeconds']/record['elapsedSeconds']*100
(session/'idle-60s.json').write_text(json.dumps(record,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({k:record[k] for k in ['elapsedSeconds','observedBuildProcesses','newObservedProcessIdentities','observedTotalCPUSeconds','meanObservedTotalCPUPercentOfOneCore','processSummary']},ensure_ascii=False),flush=True)
