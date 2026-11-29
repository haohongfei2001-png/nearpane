#!/usr/bin/env python3
"""Audio I/O and measured constant-gain music mastering. No speed/pitch change."""
import argparse, hashlib, json, re, subprocess
from pathlib import Path
import numpy as np

ROOT=Path(__file__).resolve().parents[1]
SR=48000

def read_audio(path,channels=2,rate=SR):
    data=subprocess.check_output(['ffmpeg','-v','error','-i',str(path),'-f','f32le','-ac',str(channels),'-ar',str(rate),'-'])
    return np.frombuffer(data,np.float32).reshape(-1,channels).copy()

def write_audio(path,data,codec='pcm_s24le'):
    subprocess.run(['ffmpeg','-v','error','-y','-f','f32le','-ar',str(SR),'-ac',str(data.shape[1]),'-i','pipe:0','-c:a',codec,str(path)],input=np.asarray(data,np.float32).tobytes(),check=True)

def loudnorm(src,dest,target=-18,pre=''):
    norm=f'loudnorm=I={target}:TP=-2:LRA=7'
    first=subprocess.run(['ffmpeg','-hide_banner','-i',str(src),'-af',pre+norm+':print_format=json','-f','null','-'],capture_output=True,text=True,check=True)
    found=re.findall(r'\{\s*"input_i"[\s\S]*?\}',first.stderr)
    if not found:raise ValueError('Missing loudness measurements')
    m=json.loads(found[-1])
    second=norm+f':measured_I={m["input_i"]}:measured_TP={m["input_tp"]}:measured_LRA={m["input_lra"]}:measured_thresh={m["input_thresh"]}:offset={m["target_offset"]}:linear=true'
    subprocess.run(['ffmpeg','-v','error','-y','-i',str(src),'-af',pre+second,'-ar',str(SR),'-c:a','pcm_s24le',str(dest)],check=True)
    return m

def static_loudness(src,dest,target=-16,peak_ceiling=-1):
    """Measure integrated loudness, then apply one fixed gain to the entire track."""
    first=subprocess.run(['ffmpeg','-hide_banner','-i',str(src),'-af',f'loudnorm=I={target}:TP={peak_ceiling}:LRA=50:print_format=json','-f','null','-'],capture_output=True,text=True,check=True)
    found=re.findall(r'\{\s*"input_i"[\s\S]*?\}',first.stderr)
    if not found:raise ValueError('Missing integrated loudness measurement')
    m=json.loads(found[-1]);gain_db=min(target-float(m['input_i']),peak_ceiling-float(m['input_tp']))
    write_audio(dest,read_audio(src)*10**(gain_db/20))
    return {'measurement':{'input_lufs':float(m['input_i']),'input_true_peak_db':float(m['input_tp']),'input_loudness_range':float(m['input_lra'])},'constant_gain_db':gain_db,'target_lufs':target,'method':'loudnorm runs only as a discarded measurement pass. The saved track uses a single constant multiplier; no compressor, limiter, auto-duck or dynamic loudnorm.'}

def edge_trim(samples):
    # 10 ms RMS windows, -44 dBFS activity, 140 ms breathing margin.
    mono=samples.mean(axis=1);step=480
    n=(len(mono)+step-1)//step
    padded=np.pad(mono,(0,n*step-len(mono)))
    rms=np.sqrt((padded.reshape(n,step).astype(np.float64)**2).mean(axis=1))
    active=np.flatnonzero(rms>10**(-44/20))
    if not len(active):raise ValueError('No voice activity found')
    a=max(0,int(active[0]*step-.14*SR));z=min(len(mono),int((active[-1]+1)*step+.14*SR))
    return a,z

def srt_time(seconds):
    n=round(seconds*1000);h,n=divmod(n,3600000);m,n=divmod(n,60000);s,ms=divmod(n,1000)
    return f'{h:02}:{m:02}:{s:02},{ms:03}'

