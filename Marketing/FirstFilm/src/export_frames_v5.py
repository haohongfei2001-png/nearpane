#!/usr/bin/env python3
"""Export genuine encoded film frames and a compact review contact sheet."""
import argparse,json,subprocess,hashlib
from pathlib import Path
from PIL import Image,ImageDraw
from film_style_v5 import font,PAPER,INK
def export(video,out,times):
 out=Path(out);out.mkdir(parents=True,exist_ok=True);rows=[]
 for i,t in enumerate(times):
  target=out/f"{i+1:02d}-at-{t:05.2f}s.png"
  subprocess.run(["ffmpeg","-v","error","-y","-i",str(video),"-vf",f"select='eq(n,{round(t*30)})'","-frames:v","1",str(target)],check=True)
  rows.append({"frame":round(t*30),"seconds":t,"file":target.name,"sha256":hashlib.sha256(target.read_bytes()).hexdigest()})
 cols=2;tilew=960;tileh=540;bar=44;count=(len(rows)+1)//2
 board=Image.new("RGB",(cols*tilew,count*(tileh+bar)),PAPER[:3]);d=ImageDraw.Draw(board)
 for i,row in enumerate(rows):
  x=(i%cols)*tilew;y=(i//cols)*(tileh+bar)
  im=Image.open(out/row["file"]).convert("RGB").resize((tilew,tileh),Image.Resampling.LANCZOS);board.paste(im,(x,y))
  d.text((x+20,y+tileh+bar/2),f"{i+1:02d}   /   {row['seconds']:.2f}s",font=font(20),fill=INK[:3],anchor="lm")
 board.save(out/"Nearpane-v5-keyframes.jpg",quality=94)
 (out/"frames.json").write_text(json.dumps(rows,ensure_ascii=False,indent=2)+"\n");print(out,flush=True)
if __name__=="__main__":
 p=argparse.ArgumentParser();p.add_argument("video");p.add_argument("--out",required=True);p.add_argument("--times",required=True)
 a=p.parse_args();export(a.video,a.out,[float(x) for x in a.times.split(",")])
