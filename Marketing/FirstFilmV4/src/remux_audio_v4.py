#!/usr/bin/env python3
"""Replace soundtrack without re-encoding or changing any video packet."""
import argparse,hashlib,json,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def packet_hash(path):
    b=subprocess.check_output(['ffmpeg','-v','error','-i',str(path),'-map','0:v:0','-c','copy','-f','hash','-hash','sha256','-'])
    return b.decode().strip()
def main():
    p=argparse.ArgumentParser();p.add_argument('picture',type=Path);p.add_argument('output',type=Path)
    p.add_argument('--music-only',action='store_true');a=p.parse_args()
    audio=ROOT/'assets/audio'/('good-to-go-master39.wav' if a.music_only else 'nearpane-zh-narrated39.wav')
    a.output.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(['ffmpeg','-v','error','-y','-i',str(a.picture),'-i',str(audio),
      '-map','0:v:0','-map','1:a:0','-map_metadata','0','-c:v','copy','-c:a','aac',
      '-b:a','320k','-ar','48000','-ac','2','-t','39','-movflags','+faststart',str(a.output)],check=True)
    old,new=packet_hash(a.picture),packet_hash(a.output)
    if old!=new:raise ValueError('Picture stream unexpectedly changed')
    rec={'file':a.output.name,'source_picture':a.picture.name,'source_picture_sha256':hashlib.sha256(a.picture.read_bytes()).hexdigest(),
         'audio':str(audio.relative_to(ROOT)),'video_packet_hash':new,'video_packets_unchanged':True,
         'music_only':a.music_only,'sha256':hashlib.sha256(a.output.read_bytes()).hexdigest()}
    a.output.with_suffix('.json').write_text(json.dumps(rec,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(rec,ensure_ascii=False,indent=2))
if __name__=='__main__':main()
