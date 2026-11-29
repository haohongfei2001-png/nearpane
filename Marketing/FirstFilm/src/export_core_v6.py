#!/usr/bin/env python3
"""Export the approved 7.5s opening sample from the completed film."""
import argparse,json,subprocess,hashlib
from pathlib import Path

def export(master,out):
    out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(['ffmpeg','-v','error','-y','-threads','1','-i',str(master),'-t','7.5','-map','0:v:0','-map','0:a:0','-frames:v','225','-c:v','libx264','-threads','3','-crf','17','-preset','fast','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv','-af','afade=t=out:st=7.2:d=0.3','-c:a','aac','-b:a','320k','-ar','48000','-movflags','+faststart+write_colr',str(out)],check=True)
    receipt={'master':Path(master).name,'duration':7.5,'video':'First225 decoded frames of the finished1080p film, encoded atCRF17 to guarantee the exact endpoint','audio':'Same music mix with a300ms endpoint fade for the standalone sample','sha256':hashlib.sha256(out.read_bytes()).hexdigest()}
    out.with_suffix('.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n');print(str(out))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('master',type=Path);p.add_argument('out',type=Path);a=p.parse_args();export(a.master,a.out)
