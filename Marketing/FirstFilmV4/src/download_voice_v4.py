#!/usr/bin/env python3
"""Download pinned public Mandarin voice weights; no credentials or telemetry."""
import argparse,hashlib,json,urllib.request
from pathlib import Path
REPO='hexgrad/Kokoro-82M-v1.1-zh'
REV='01e7505bd6a7a2ac4975463114c3a7650a9f7218'
FILES={
 'config.json':'bc333efa5ce4ceff433c8c8e5d027a1eca0166001e4e4a62bea2d26ff7a46890',
 'kokoro-v1_1-zh.pth':'b1d8410fa44dfb5c15471fd6c4225ea6b4e9ac7fa03c98e8bea47a9928476e2b',
 'voices/zf_001.pt':'9bdc9a87e13e9bb1ea3e7803259c2ecbfebaeeb2ff80b5d0c76df1a464c1c962'
}
def main():
 p=argparse.ArgumentParser();p.add_argument('destination',type=Path);a=p.parse_args()
 for name,expected in FILES.items():
  path=a.destination/name;path.parent.mkdir(parents=True,exist_ok=True)
  if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest()==expected:continue
  temp=path.with_suffix(path.suffix+'.download')
  with urllib.request.urlopen(f'https://huggingface.co/{REPO}/resolve/{REV}/{name}',timeout=120) as r,temp.open('wb') as f:
   while b:=r.read(1024*1024):f.write(b)
  if hashlib.sha256(temp.read_bytes()).hexdigest()!=expected:raise ValueError('Model digest mismatch: '+name)
  temp.replace(path);print(name,flush=True)
if __name__=='__main__':main()
