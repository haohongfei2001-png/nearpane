#!/usr/bin/env python3
"""Synthesize the short closing line with an ordinary Mandarin preset.

Only pinned, local model weights are used. No personal reference audio,
voice cloning, artificial aging, pitch shift or theatrical style prompt.
"""
import os
os.environ['ORT_DISABLE_TELEMETRY']='1'
os.environ['HF_HUB_DISABLE_TELEMETRY']='1'
os.environ['DO_NOT_TRACK']='1'
os.environ['HF_HUB_OFFLINE']='1'
os.environ['GRADIO_ANALYTICS_ENABLED']='False'
import argparse,hashlib,json,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

def main():
    p=argparse.ArgumentParser();p.add_argument('--weights',type=Path,required=True)
    p.add_argument('--voice');p.add_argument('--out',type=Path);a=p.parse_args()
    import torch,numpy as np,soundfile as sf
    from kokoro import KModel,KPipeline
    torch.set_num_threads(4);torch.set_num_interop_threads(1);torch.manual_seed(1129)
    cfg=json.loads((ROOT/'config/narration-zh.json').read_text())
    voice=a.voice or cfg['speaker'];clip=cfg['clips'][0]
    model=KModel(repo_id=cfg['model'],config=str(a.weights/'config.json'),
                 model=str(a.weights/'kokoro-v1_1-zh.pth')).to('cpu').eval()
    pipe=KPipeline(lang_code='z',repo_id=cfg['model'],model=model)
    preset=torch.load(a.weights/'voices'/(voice+'.pt'),map_location='cpu',weights_only=True)
    t=time.monotonic()
    with torch.inference_mode():
        results=list(pipe(clip['text'],voice=preset,speed=1.0))
    wav=np.concatenate([r.audio.cpu().numpy() for r in results]).astype(np.float32)
    if not np.all(np.isfinite(wav)) or max(abs(wav))<1e-5:raise ValueError('Invalid voice output')
    path=a.out or ROOT/'assets/audio/narration/raw/closing.wav'
    path.parent.mkdir(parents=True,exist_ok=True);sf.write(path,wav,24000,subtype='PCM_24')
    rec={'text':clip['text'],'voice':voice,'model':cfg['model'],'revision':cfg['revision'],
         'sample_rate':24000,'samples':len(wav),'duration':len(wav)/24000,
         'speed':1.0,'pitch_shift':False,'voice_cloning':False,'seed':1129,
         'phonemes':[r.phonemes for r in results],'generation_seconds':time.monotonic()-t,
         'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),
         'subjective_audition':'Not claimed; separately check transcript and mix.'}
    path.with_suffix('.json').write_text(json.dumps(rec,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(rec,ensure_ascii=False,indent=2))
if __name__=='__main__':main()
