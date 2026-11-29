#!/usr/bin/env python3
"""Audio I/O, edge trimming and static dialogue normalization utilities.

No pitch change or time stretching. All placements are explicit sample offsets.
The two stems and processing receipts are retained for future remixing.
"""
import argparse, hashlib, json, re, subprocess
from pathlib import Path
import numpy as np

ROOT=Path(__file__).resolve().parents[1]
SR=48000

def read_audio(path,channels=2,rate=SR):
    data=subprocess.check_output(['ffmpeg','-v','error','-i',str(path),'-f','f32le','-ac',str(channels),'-ar',str(rate),'-'])
    return np.frombuffer(data,np.float32).reshape(-1,channels).copy()

def write_audio(path,data):
    subprocess.run(['ffmpeg','-v','error','-y','-f','f32le','-ar',str(SR),'-ac',str(data.shape[1]),'-i','pipe:0','-c:a','pcm_s24le',str(path)],input=np.asarray(data,np.float32).tobytes(),check=True)

def loudnorm(src,dest,target=-18,pre=''):
    norm=f'loudnorm=I={target}:TP=-2:LRA=7'
    first=subprocess.run(['ffmpeg','-hide_banner','-i',str(src),'-af',pre+norm+':print_format=json','-f','null','-'],capture_output=True,text=True,check=True)
    found=re.findall(r'\{\s*"input_i"[\s\S]*?\}',first.stderr)
    if not found:raise ValueError('Missing loudness measurements')
    m=json.loads(found[-1])
    second=norm+f':measured_I={m["input_i"]}:measured_TP={m["input_tp"]}:measured_LRA={m["input_lra"]}:measured_thresh={m["input_thresh"]}:offset={m["target_offset"]}:linear=true'
    subprocess.run(['ffmpeg','-v','error','-y','-i',str(src),'-af',pre+second,'-ar',str(SR),'-c:a','pcm_s24le',str(dest)],check=True)
    return m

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

