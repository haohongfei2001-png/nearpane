#!/usr/bin/env python3
"""Make SDR709 container/VUI metadata explicit without re-encoding any picture."""
import argparse,hashlib,json,subprocess
from pathlib import Path
def finalize(path):
    path=Path(path);temp=path.with_name(path.stem+'.metadata-temp.mp4')
    before=hashlib.sha256(path.read_bytes()).hexdigest()
    subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-y','-i',str(path),'-map','0','-c','copy',
        '-bsf:v','h264_metadata=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1:video_full_range_flag=0',
        '-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709','-color_range','tv',
        '-movflags','+faststart+write_colr',str(temp)],check=True)
    temp.replace(path)
    return {'file':path.name,'before_sha256':before,'after_sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'operation':'SDR709 metadata normalization only; no picture or audio re-encoding.'}
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('files',nargs='+');p.add_argument('--receipt',required=True);a=p.parse_args()
    data=[finalize(f) for f in a.files];Path(a.receipt).write_text(json.dumps(data,indent=2)+'\n');print(json.dumps(data,indent=2))
