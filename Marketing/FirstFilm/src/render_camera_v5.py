#!/usr/bin/env python3
"""Render native VFR video with a continuous, subpixel editorial camera.

Conform from the original PTS origin before selecting frames. Perspective is
used only as a uniform 2D crop/scale, never to distort an interface or add UI.
"""
import argparse,json,subprocess,hashlib
from pathlib import Path
from film_style_v5 import layer
ROOT=Path(__file__).resolve().parents[1];FPS=30
def smooth(u):return f'(({u})*({u})*({u})*(10+({u})*(-15+6*({u}))))'
def curve(keys,variable='in/30'):
 if not keys:return '1'
 result=str(keys[-1][1])
 for i in reversed(range(len(keys)-1)):
  t0,v0=keys[i];t1,v1=keys[i+1];u=f'min(1,max(0,(({variable})-{t0})/{t1-t0}))'
  value=f'({v0}+({v1-v0})*{smooth(u)})'
  result=f'if(lt({variable},{t1}),{value},{result})'
 return result
def render(scene,out,width,height):
 src=Path(scene['file']);frames=round(scene['duration']*FPS);first=round(scene.get('in',0)*FPS)
 out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
 z=curve(scene.get('zoom',[[0,1]]));ax=curve(scene.get('anchor_x',[[0,1]]));ay=curve(scene.get('anchor_y',[[0,0]]))
 base=scene.get('base_crop',[128,72,3712,2088]);x,y,w,h=base
 vf=f'[0:v]fps={FPS}:start_time=0,trim=start_frame={first}:end_frame={first+frames},setpts=N/({FPS}*TB),crop={w}:{h}:{x}:{y},'
 x0=f'((W-W/({z}))*({ax}))';y0=f'((H-H/({z}))*({ay}))'
 x1=f'({x0}+W/({z}))';y1=f'({y0}+H/({z}))'
 vf+=f"perspective=x0='{x0}':y0='{y0}':x1='{x1}':y1='{y0}':x2='{x0}':y2='{y1}':x3='{x1}':y3='{y1}':sense=source:eval=frame:interpolation=cubic,scale={width}:{height}:flags=lanczos:in_color_matrix=bt709:out_color_matrix=bt709:out_range=tv,setsar=1,format=yuv420p[v0]"
 inputs=['-threads','1','-i',str(src)];last='v0';filters=[vf]
 for i,c in enumerate(scene.get('labels',[])):
  overlay=out.parent/(out.stem+f'-label{i}.png')
  layer(width,height,c['text'],c.get('kicker',''),c.get('position','bottom'),c.get('dark',False)).save(overlay)
  inputs+=['-loop','1','-framerate','30','-i',str(overlay)]
  start=c.get('start',0);end=c.get('end',scene['duration']);fade=c.get('fade',.35)
  filters.append(f'[{i+1}:v]format=rgba,fade=t=in:st={start}:d={fade}:alpha=1,fade=t=out:st={end-fade}:d={fade}:alpha=1[txt{i}]')
  filters.append(f'[{last}][txt{i}]overlay=0:0:shortest=1[v{i+1}]');last=f'v{i+1}'
 command=['ffmpeg','-hide_banner','-loglevel','warning','-y',*inputs,'-filter_complex_threads','2','-filter_complex',';'.join(filters),'-map',f'[{last}]','-an','-frames:v',str(frames),'-r','30','-c:v','libx264','-threads','3','-crf','17','-preset','fast','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv','-movflags','+faststart',str(out)]
 subprocess.run(command,check=True)
 receipt={'source':str(src),'in':scene.get('in',0),'duration':scene['duration'],'frames':frames,'canvas':[width,height],'camera':scene.get('zoom'),
 'method':'Original VFR PTS conformed before trim; subpixel uniform crop and scale; original speed; native cursor and UI.','sha256':hashlib.sha256(out.read_bytes()).hexdigest()}
 out.with_suffix('.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n');print(out,flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('scene',type=Path);p.add_argument('--out',type=Path,required=True);p.add_argument('--width',type=int,default=1920);p.add_argument('--height',type=int,default=1080);a=p.parse_args();render(json.loads(a.scene.read_text()),a.out,a.width,a.height)
