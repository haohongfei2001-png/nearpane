#!/usr/bin/env python3
"""Re-render the locked Chinese landscape edit from authentic native sources."""
import argparse, hashlib, json, subprocess
from pathlib import Path
from PIL import Image
from render_camera_v5 import render
from film_style_v5 import end_frame,detail_layers

ROOT=Path(__file__).resolve().parents[1]; FPS=30

def run(cmd):subprocess.run(cmd,check=True)

def render_brand(scene,out,width,height):
    original=ROOT/scene['file']; frame=out.with_suffix('.source.png')
    run(['ffmpeg','-hide_banner','-loglevel','error','-y','-i',str(original),'-vf',
         f"fps=30:start_time=0,select='eq(n,{round(scene['in']*FPS)})'",'-frames:v','1',str(frame)])
    poster=out.with_suffix('.png')
    end_frame(Image.open(frame),width,height,tuple(scene['photo_box'])).convert('RGB').save(poster)
    run(['ffmpeg','-hide_banner','-loglevel','warning','-y','-loop','1','-framerate','30','-i',str(poster),'-vf','scale=iw:ih:out_color_matrix=bt709:out_range=tv,setsar=1,format=yuv420p,setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709',
         '-frames:v',str(round(scene['duration']*FPS)),'-an','-c:v','libx264','-threads','3',
         '-crf','17','-preset','fast','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709',
         '-color_trc','bt709','-color_range','tv','-movflags','+faststart',str(out)])

def render_detail(scene,out,width,height):
    source=ROOT/scene['file'];s=width/3840
    geometry=scene.get('photo',[2448,250,1120,1660]);px,py,pw,ph=[round(v*s) for v in geometry]
    bg,mask,copy=detail_layers(width,height,geometry,scene['headline'],scene.get('kicker','Nearpane'))
    background=out.with_suffix('.background.png');alpha=out.with_suffix('.mask.png');caption=out.with_suffix('.caption.png')
    bg.save(background);mask.save(alpha);copy.save(caption)
    first=round(scene['in']*30);frames=round(scene['duration']*30)
    x,y,w,h=scene['source_crop']
    if abs(pw/ph-w/h)>.005:raise ValueError('Native product photo must remain uniformly scaled')
    filters=f'[0:v]fps=30:start_time=0,trim=start_frame={first}:end_frame={first+frames},setpts=N/(30*TB),crop={w}:{h}:{x}:{y},scale={pw}:{ph}:flags=lanczos,format=rgb24[photo];'
    filters+='[photo][2:v]alphamerge[rounded];[1:v][rounded]overlay='+f'{px}:{py}:shortest=1[stage];'
    filters+='[3:v]format=rgba,fade=t=in:st=0.12:d=0.4:alpha=1[caption];[stage][caption]overlay=0:0:shortest=1:format=rgb,scale=iw:ih:out_color_matrix=bt709:out_range=tv,setsar=1,format=yuv420p,setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709[v]'
    run(['ffmpeg','-hide_banner','-loglevel','warning','-y','-threads','1','-i',str(source),
        '-loop','1','-framerate','30','-i',str(background),'-loop','1','-framerate','30','-i',str(alpha),
        '-loop','1','-framerate','30','-i',str(caption),'-filter_complex_threads','2','-filter_complex',filters,
        '-map','[v]','-an','-frames:v',str(frames),'-r','30','-c:v','libx264','-threads','3','-crf','17','-preset','fast',
        '-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv','-movflags','+faststart',str(out)])

def build(config,out,width,height,resume=False,music_only=False):
    cfg=json.loads(Path(config).read_text()); out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
    stage=out.parent/f'stages-{width}';stage.mkdir(parents=True,exist_ok=True)
    renderer_digest=hashlib.sha256(b''.join((ROOT/'src'/name).read_bytes() for name in ['render_film_v5.py','render_camera_v5.py','film_style_v5.py'])).hexdigest()
    clips=[];boundaries=[];framecount=0
    for i,scene in enumerate(cfg['scenes']):
        clip=stage/f'{i:02}-{scene["id"]}.mp4'
        key=hashlib.sha256(json.dumps({'scene':scene,'size':[width,height],'renderer':renderer_digest},sort_keys=True).encode()).hexdigest()
        keyfile=clip.with_suffix('.key')
        if not(resume and clip.exists() and keyfile.exists() and keyfile.read_text()==key):
            if scene.get('type','native')=='brand':render_brand(scene,clip,width,height)
            elif scene.get('type')=='detail':render_detail(scene,clip,width,height)
            else:
                spec=dict(scene);spec['file']=str(ROOT/scene['file']);render(spec,clip,width,height)
            keyfile.write_text(key)
        clips.append(clip);frames=round(scene['duration']*FPS)
        boundaries.append({'id':scene['id'],'start_frame':framecount,'end_frame':framecount+frames,'source':scene['file'],'source_in':scene['in']})
        framecount+=frames
    if abs(framecount/FPS-cfg['duration'])>1/FPS:raise ValueError('Duration mismatch')
    playlist=stage/'concat.txt'
    playlist.write_text(''.join("file '"+str(p.resolve()).replace("'","'\\''")+"'\n" for p in clips))
    audio=ROOT/'assets/audio/v5'/('music-stem.wav' if music_only else 'nearpane-v5-master.wav')
    run(['ffmpeg','-hide_banner','-loglevel','warning','-y','-f','concat','-safe','0','-i',str(playlist),'-i',str(audio),
         '-map','0:v:0','-map','1:a:0','-c:v','copy','-bsf:v','h264_metadata=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1:video_full_range_flag=0','-c:a','aac','-b:a','320k','-ar','48000',
         '-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709','-color_range','tv',
         '-t',str(framecount/FPS),'-movflags','+faststart+write_colr',str(out)])
    receipt={'revision':5,'duration':framecount/FPS,'frames':framecount,'canvas':[width,height],'fps':FPS,
        'source_config':str(Path(config).name),'boundaries':boundaries,'audio':str(audio.relative_to(ROOT)),
        'picture_method':'Uniform crop and subpixel camera only; native PTS conformed before trimming; no synthetic interface, cursor, artwork, card expansion or reorder.',
        'sha256':hashlib.sha256(out.read_bytes()).hexdigest()}
    out.with_suffix('.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n');print(out,flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('config');p.add_argument('--out',required=True)
    p.add_argument('--width',type=int,default=3840);p.add_argument('--height',type=int,default=2160)
    p.add_argument('--resume',action='store_true');p.add_argument('--music-only',action='store_true')
    a=p.parse_args();build(a.config,a.out,a.width,a.height,a.resume,a.music_only)
