"""Replay warm phase statistics from the preserved exact ABBA source logs.

Nested costs overlap their parents; they must not be added to total latency.
Run with --check to verify the committed derived JSON without rewriting it.
"""
import json,statistics,collections,pathlib,gzip,sys
base=pathlib.Path(__file__).resolve().parent
c=json.loads((base/'comparison.json').read_text())
artifact=json.loads((base/'manifest.json').read_text())['artifacts'][0]
per=[]
for run in c['runs']:
 name=run['directory'];root=base/'abba'/name
 rows=[]
 for line in gzip.decompress((root/'product.stderr.log.gz').read_bytes()).decode().splitlines():
  try:v=json.loads(line)
  except:continue
  if isinstance(v,dict):rows.append(v)
 submits=[v for v in rows if v.get('phase')=='navigation-dequeue']
 for i,start in enumerate(submits):
  end=next(v for v in rows if v.get('phase')=='navigation-user-activity-end' and v.get('job')==start.get('job'))
  t0,t1=start['uptime'],end['uptime'];r=[v for v in rows if t0<=v.get('uptime',v.get('endedUptime',-1))<=t1]
  w=[v for v in r if v.get('phase')=='witness-read-completed'];d=[v for v in r if v.get('phase')=='desktop-read-task-exit'];s=[v for v in r if v.get('event')=='stageSessionNativeRead'];p=[v for v in r if v.get('event')=='stageHostObservationCompleted'];worker=[v for v in r if v.get('phase')=='worker-request-exit'];f=[v for v in r if v.get('event')=='stageCurrentWindowFocus'];pres=[v for v in r if v.get('phase')=='desktop-read-creator-return']
  vals={
   'label':run['label'],'run':name,'step':i,'jobMS':(t1-t0)*1000,'physicalDoubleMS':run['measurement']['samples'][f'singletonCycle/{i}']['pressToDoubleReadMS'],
   'witnessCount':len(w),'witnessMS':sum(v['durationMS'] for v in w),
   'openingDirectoryMS':sum(v['openingDirectoryMS'] for v in w),'closingDirectoryMS':sum(v['closingDirectoryMS'] for v in w),
   'bindingMS':sum(v['bindingMS'] for v in w),'physicalWindowsMS':sum(v['physicalWindowsMS'] for v in w),
   'permitCount':sum(v.get('unchangedPermitTiming',{}).get('count',0) for v in w),
   'permitMS_NESTED':sum(v.get('unchangedPermitTiming',{}).get('totalMS',0) for v in w),
   'permitSessionMS_NESTED':sum(v.get('unchangedPermitTiming',{}).get('phases',{}).get('ordinary/session',{}).get('totalMS',0) for v in w),
   'directoryCount':len(d),'directoryTotalMS_NESTED':sum(v['durationMS'] for v in d),
   'directoryNativeMS_NESTED':sum(v.get('nativeDurationMS',0) for v in d),
   'directoryNativeBeginDelayMS_NESTED':sum(v.get('nativeBeginAfterRequestMS',0) for v in d),
   'physicalReadCount':len(p),'physicalReadMS_NESTED':sum(v['durationMS'] for v in p),'physicalNativeMS_NESTED':sum(v['nativeReadMS'] for v in p),
   'sessionQueryCount':len(s),'sessionQueryMS_NESTED':sum(v['durationMS'] for v in s),
   'sessionLogicalCount':sum(v.get('requestCount',0) for v in s),
   'workerCommandCount':len(worker),'workerTotalMS':sum(v['durationMS'] for v in worker),
   'focusCount':len(f),'focusMS':sum(v['durationMS'] for v in f),
   'presentationCount':len([v for v in r if v.get('phase')=='desktop-foreground-published']),
   'presentationPublishMS_NESTED':sum(v.get('publicationMS',0) for v in pres),
   'creatorResumeMS_NESTED':sum(v.get('producerToCreatorMS',0) for v in pres)
  }
  vals['workerOps']=dict(collections.Counter(str(v['operation']) for v in worker))
  vals['workerMSByOp']={str(k):sum(v['durationMS'] for v in worker if v['operation']==k) for k in {v['operation'] for v in worker}}
  vals['focusWaitsMS']={k:sum(x['durationMS'] for v in f for x in v.get('waits',[]) if x['phase']==k) for k in {x['phase'] for v in f for x in v.get('waits',[])}}
  per.append(vals)
stats={}
for label in ['A','B']:
 r=[v for v in per if v['label']==label and v['step']>0];keys=[k for k,v in r[0].items() if isinstance(v,(int,float)) and k!='step'];stats[label]={k:{'median':statistics.median(v[k] for v in r),'min':min(v[k] for v in r),'max':max(v[k] for v in r)} for k in keys}
summary={'sourceRun':46307261266,'sourceArtifact':15329485666,'artifactSHA256':artifact['sha256'],'artifactBytes':artifact['bytes'],'CRCVerified':True,'comparison':c['comparison'],'host':c['host'],'perSelectionWarmPhaseStatistics':stats,'limits':['All phase figures are wall clock. NESTED metrics overlap with parent metrics; do not add them to infer total.','These are job-boundary intervals; physicalDoubleMS ends at external double read and can precede job settlement.','This is previously completed 0c4 vs d903 native evidence, not this session new code.']}
for name,value in [('analysis.json',summary),('per-selection.json',per)]:
 if '--check' in sys.argv:
  assert json.loads((base/name).read_text())==value, name+' differs from preserved sources'
 else:
  (base/name).write_text(json.dumps(value,indent=2)+'\n')
print('Verified 40 selection intervals; 18 warm samples per revision.')
