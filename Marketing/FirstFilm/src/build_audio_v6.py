#!/usr/bin/env python3
"""Original song only. Any recorded playback operation is explicitly timed."""
import argparse,hashlib,json
from pathlib import Path
import numpy as np
from audio_utils import read_audio,write_audio,static_loudness,SR
ROOT=Path(__file__).resolve().parents[1]

def build(path):
    cfg=json.loads(Path(path).read_text());spec=cfg['audio'];duration=cfg['duration']
    out=ROOT/'assets/audio/v6';out.mkdir(parents=True,exist_ok=True)
    source=ROOT/spec['source'];song=read_audio(source);chunks=[];segments=spec.get('segments')
    if not segments:segments=[{'start':spec['source_start'],'duration':duration}]
    for idx,seg in enumerate(segments):
        n=round(seg['duration']*SR)
        if seg.get('silence'):a=np.zeros((n,2))
        else:
            start=round(seg['start']*SR);a=song[start:start+n].copy()
            if len(a)!=n:raise ValueError('Audio source range is not available')
        # Prevent a sample discontinuity at a demonstrated native pause. This
        # is an8ms technical boundary ramp, not a dialogue-triggered gain ride.
        if not seg.get('silence'):
            ramp=min(round(.008*SR),len(a))
            if idx and segments[idx-1].get('silence'):a[:ramp]*=np.linspace(0,1,ramp)[:,None]
            if idx+1<len(segments) and segments[idx+1].get('silence'):a[-ramp:]*=np.linspace(1,0,ramp)[:,None]
        chunks.append(a)
    music=np.concatenate(chunks);count=round(duration*SR)
    if abs(len(music)-count)>len(segments):raise ValueError('Audio segment duration mismatch')
    music=music[:count]
    if len(music)<count:music=np.pad(music,((0,count-len(music)),(0,0)))
    edge=round(spec.get('entrance_fade',.008)*SR);tail=round(spec.get('ending_fade',.8)*SR)
    if edge:music[:edge]*=np.linspace(0,1,edge)[:,None]
    if tail:music[-tail:]*=(np.cos(np.linspace(0,np.pi/2,tail))**2)[:,None]
    # Keep decoded lossy-source overs in floating point until gain is applied.
    raw=out/'prelevel.wav';final=out/'nearpane-v6-music.wav';write_audio(raw,music,codec='pcm_f32le')
    measurement=static_loudness(raw,final,spec.get('music_lufs',-16));raw.unlink()
    result=read_audio(final)[:count];write_audio(final,result)
    receipt={'revision':6,'duration':duration,'sample_rate':SR,'channels':2,'narration':False,'voice_assets_used':[],'source':spec['source'],'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'segments':segments,'music_lufs_target':spec.get('music_lufs',-16),'first_pass':measurement,'method':'Original speed/pitch. No narration or voice-triggered ducking. Only declared source edits/playback operations and endpoint fades.','sample_peak_dbfs':float(20*np.log10(max(np.abs(result).max(),1e-15)))}
    (out/'mix-receipt.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n');print(json.dumps(receipt,indent=2))

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('config');build(p.parse_args().config)
