#!/usr/bin/env python3
"""One continuous original song excerpt; one separate closing voice, no ducking."""
import argparse, hashlib, json, subprocess
from pathlib import Path
import numpy as np
from audio_utils import read_audio, write_audio, loudnorm, SR, srt_time

ROOT = Path(__file__).resolve().parents[1]

def build(config):
    cfg=json.loads(Path(config).read_text())
    audio=cfg['audio']; duration=cfg['duration']; first=audio['source_start']
    out=ROOT/'assets/audio/v5';out.mkdir(parents=True,exist_ok=True)
    source=ROOT/audio['source']
    full=read_audio(source)
    count=round(duration*SR);a=round(first*SR)
    raw=full[a:a+count].copy()
    if len(raw)!=count:raise ValueError('Source interval exceeds actual song')
    edge=round(audio.get('entrance_fade',.008)*SR)
    raw[:edge]*=np.linspace(0,1,edge)[:,None]
    tail=round(audio.get('ending_fade',1.2)*SR)
    # A single intentional endpoint fade, not voice-dependent gain control.
    raw[-tail:]*=(np.cos(np.linspace(0,np.pi/2,tail))**2)[:,None]
    temp=out/'music-before-level.wav';write_audio(temp,raw)
    musicfile=out/'music-stem.wav'
    music_measure=loudnorm(temp,musicfile,audio.get('music_lufs',-17))
    temp.unlink()
    music=read_audio(musicfile)
    if len(music)<count:music=np.pad(music,((0,count-len(music)),(0,0)))
    music=music[:count]
    voice=np.zeros_like(music)
    placement=audio.get('closing_voice_start')
    voice_input=ROOT/'assets/audio/narration/processed/closing.wav'
    if placement is not None:
        utterance=read_audio(voice_input)
        at=round(placement*SR)
        if at+len(utterance)>count:raise ValueError('Closing voice exceeds timeline')
        voice[at:at+len(utterance)]=utterance
    write_audio(out/'dialogue-stem.wav',voice)
    mix=music+voice
    peak=float(np.abs(mix).max())
    if peak>10**(-1/20):raise ValueError(f'Excess mix peak {peak}; fix static levels, do not auto-duck')
    write_audio(out/'nearpane-v5-master.wav',mix)
    write_audio(out/'music-stem.wav',music)
    receipt={
        'revision':5,'duration':duration,'sample_rate':SR,'channels':2,
        'song':'Good To Go','artist':'Josh Woodward','source_start':first,
        'source_end':first+duration,'music_lufs_target':audio.get('music_lufs',-17),
        'music_first_pass':music_measure,'voice_start':placement,
        'voice_duration':len(utterance)/SR if placement is not None else 0,
        'method':'Continuous original recording at original speed/pitch. Static loudness normalization. One endpoint fade. No dialogue ducking; no internal edit, pause, loop or restart.',
        'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),
        'mix_sample_peak_dbfs':float(20*np.log10(max(peak,1e-15))),
        'subjective_audition':'Not independently certified by this runtime; automatic recognition is not treated as human listening.'
    }
    (out/'mix-receipt.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n')
    if placement is not None:
        (out/'closing-voice.srt').write_text(f'1\n{srt_time(placement)} --> {srt_time(placement+len(utterance)/SR)}\n让音乐，留在手边。\n')
    print(json.dumps(receipt,ensure_ascii=False,indent=2))

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('config');a=p.parse_args();build(a.config)
