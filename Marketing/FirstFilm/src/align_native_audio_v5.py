#!/usr/bin/env python3
"""Measure each real screen recording's song clock from its system audio.

PTS gaps are preserved. Independent overlapping waveform matches expose seeks
or interruptions; an app's printed playback counter is only corroboration.
"""
import argparse, hashlib, json, subprocess
from pathlib import Path
import numpy as np
from scipy.signal import correlate

ROOT=Path(__file__).resolve().parents[1]
SR=48000;COARSE=12000

def decode(path,rate,video=False):
    cmd=['ffmpeg','-v','error','-copyts','-i',str(path),'-map','0:a:0']
    if video:
        info=json.loads(subprocess.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=start_time','-of','json',str(path)]))
        origin=float(info['streams'][0].get('start_time',0))
        cmd+=['-af',f'asetpts=PTS-({origin})/TB,aresample=async=1:first_pts=0']
    cmd+=['-f','f32le','-ac','1','-ar',str(rate),'-']
    return np.frombuffer(subprocess.check_output(cmd),np.float32).copy()

def best_match(reference,query,exclude=0):
    q=query.astype(np.float64);q-=q.mean();r=reference.astype(np.float64)
    n=len(q);power=np.concatenate(([0.],np.cumsum(r*r)))
    sums=np.concatenate(([0.],np.cumsum(r)))
    var=np.maximum(power[n:]-power[:-n]-(sums[n:]-sums[:-n])**2/n,1e-18)
    c=correlate(r,q,mode='valid',method='fft')/np.sqrt(var*np.sum(q*q))
    i=int(np.argmax(np.abs(c)));score=float(c[i]);fraction=0.
    if 0<i<len(c)-1:
        y=np.abs(c[i-1:i+2]);den=y[0]-2*y[1]+y[2]
        if abs(den)>1e-12:fraction=float(.5*(y[0]-y[2])/den)
    other=None
    if exclude:
        z=np.abs(c);z[max(0,i-exclude):min(len(z),i+exclude+1)]=0
        other=float(z.max())
    return i+fraction,score,other

def align(capture,out,step=3):
    src=ROOT/'assets/music-source/candidates/good-to-go.ogg'
    original=decode(src,SR);actual=decode(capture,SR,True)
    coarse=original[::4];a12=actual[::4];window=2.5;records=[]
    for t in np.arange(0,max(0,len(actual)/SR-window)+.001,step):
        q=a12[round(t*COARSE):round((t+window)*COARSE)]
        rms=float(np.sqrt(np.mean(q.astype(np.float64)**2)))
        if rms<1e-5:records.append({'capture_start':float(t),'accepted':False,'reason':'silence'});continue
        index,cor,comp=best_match(coarse,q,COARSE//4)
        center=round(index*4);a=max(0,center-round(.02*SR));z=min(len(original),center+round((window+.02)*SR))
        fine,score,_=best_match(original[a:z],actual[round(t*SR):round((t+window)*SR)])
        source_start=(a+fine)/SR
        accepted=abs(score)>=.85 and abs(cor)-comp>=.03
        records.append({'capture_start':float(t),'capture_end':float(t+window),
            'source_start':source_start,'offset':source_start-t,'correlation':score,
            'coarse_competitor_margin':abs(cor)-comp,'accepted':accepted})
    groups=[]
    for r in (x for x in records if x.get('accepted')):
        if not groups or abs(r['offset']-np.median([x['offset'] for x in groups[-1]]))>.04:groups.append([])
        groups[-1].append(r)
    segments=[]
    for group in groups:
        med=float(np.median([x['offset'] for x in group]));res=[(x['offset']-med)*1000 for x in group]
        segments.append({'capture_coverage':[group[0]['capture_start'],group[-1]['capture_end']],
            'source_equals_capture_plus':med,'anchors':len(group),
            'max_offset_residual_ms':float(max(abs(x) for x in res)),
            'minimum_correlation':min(abs(x['correlation']) for x in group)})
    report={'revision':5,'capture':str(capture),'source':'assets/music-source/candidates/good-to-go.ogg',
        'capture_sha256':hashlib.sha256(Path(capture).read_bytes()).hexdigest(),
        'source_sha256':hashlib.sha256(src.read_bytes()).hexdigest(),
        'method':'Audio PTS preserved with copyts/aresample first_pts=0. Independent 2.5-second normalized waveform matches at12kHz,48kHz refinement, competing peak check. No time stretch.',
        'segments':segments,'anchors':records}
    Path(out).parent.mkdir(parents=True,exist_ok=True);Path(out).write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({'capture':str(capture),'segments':segments},indent=2),flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('capture',type=Path);p.add_argument('--out',type=Path,required=True);p.add_argument('--step',type=float,default=3)
    a=p.parse_args();align(a.capture,a.out,a.step)
