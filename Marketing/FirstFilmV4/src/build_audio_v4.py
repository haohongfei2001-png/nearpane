#!/usr/bin/env python3
"""Music-first mix: unchanged song, one spoken closing line, zero ducking."""
import argparse,hashlib,json,subprocess
from pathlib import Path
import numpy as np
from audio_utils import read_audio,write_audio,loudnorm,edge_trim,srt_time,SR
ROOT=Path(__file__).resolve().parents[1]

def main():
    cfg=json.loads((ROOT/'config/narration-zh.json').read_text());c=cfg['clips'][0]
    out=ROOT/'assets/audio/narration';raw=out/'raw/closing.wav';clean=out/'processed'
    clean.mkdir(parents=True,exist_ok=True)
    samples=read_audio(raw,1);a,z=edge_trim(samples);trim=samples[a:z].copy()
    ramp=min(240,len(trim)//10)
    trim[:ramp]*=np.linspace(0,1,ramp,dtype=np.float32)[:,None]
    trim[-ramp:]*=np.linspace(1,0,ramp,dtype=np.float32)[:,None]
    trimmed=clean/'closing-trim.wav';write_audio(trimmed,trim)
    processed=clean/'closing.wav'
    metrics=loudnorm(trimmed,processed,-20,'highpass=f=65,pan=stereo|c0=c0|c1=c0,')
    clip=read_audio(processed);start=c['target_start'];end=start+len(clip)/SR
    if end>c['target_end']:raise ValueError(f'Closing line ends too late: {end}; do not accelerate it')
    music=read_audio(ROOT/'assets/audio/good-to-go-master39.wav')[:39*SR]
    dialogue=np.zeros_like(music);at=round(start*SR);dialogue[at:at+len(clip)]=clip
    mix=music+dialogue
    if np.max(np.abs(mix))>10**(-2/20):raise ValueError('Mix exceeds headroom; adjust dialogue only')
    final=ROOT/'assets/audio/nearpane-zh-narrated39.wav'
    write_audio(out/'dialogue-stem-zh.wav',dialogue)
    write_audio(final,mix)
    decoded=read_audio(final)
    # The first 36 seconds must be exactly the approved music master in PCM.
    residual=float(np.max(np.abs(decoded[:at]-music[:at])))
    if residual>1.3e-7:raise ValueError(f'Unintended music processing: {residual}')
    rec={'version':4,'duration_seconds':39,'sample_rate':SR,
         'music_source':'assets/audio/good-to-go-master39.wav',
         'music_source_sha256':hashlib.sha256((ROOT/'assets/audio/good-to-go-master39.wav').read_bytes()).hexdigest(),
         'music_gain_db':0,'music_ducking':False,'music_cuts':False,
         'music_time_stretch':False,'music_pitch_shift':False,
         'music_pcm_max_difference_before_voice':residual,
         'dialogue_target_lufs':-20,'voice_model':cfg['model'],'speaker':cfg['speaker'],
         'placements':[{'key':'closing','text':c['text'],'timeline_seconds':[start,end],
                        'raw_trim_seconds':[a/SR,z/SR],'music_duck_db':0}],
         'dialogue_processing':'65Hz highpass, static loudness normalization, 5ms edge ramps; no compressor, pitch shift or time stretch',
         'dialogue_normalization_input':metrics,
         'final_sha256':hashlib.sha256(final.read_bytes()).hexdigest(),
         'subjective_audition':'Not claimed. Content and technical checks are recorded separately.'}
    (out/'mix-receipt.json').write_text(json.dumps(rec,ensure_ascii=False,indent=2)+'\n')
    (out/'narration-zh.srt').write_text(f'1\n{srt_time(start)} --> {srt_time(end)}\n{c["text"]}\n')
    print(json.dumps(rec,ensure_ascii=False,indent=2))
if __name__=='__main__':main()
