#!/usr/bin/env python3
"""Re-render the V6 Chinese film. Native product imagery, music and intro copy."""
import argparse,hashlib,json,subprocess
from pathlib import Path
from PIL import Image,ImageDraw,ImageFilter
from render_camera_v6 import render as render_native
from film_style_v6 import brand_frame
ROOT=Path(__file__).resolve().parents[1];FPS=30

def run(cmd):subprocess.run(cmd,check=True)

def render_brand(scene,out,width,height,crf=17):
    """Live native cards on an explicit editorial brand field, without an outer frame."""
    s=width/3840;frames=round(scene['duration']*FPS);first=round(scene['in']*FPS)
    bg=out.with_suffix('.background.png')
    background=brand_frame(Image.new('RGB',(3840,2160)),{'cards':[]},width,height)
    cards=scene['geometry']['cards'];pw=round(1080*s);gap=round(31*s)
    total=sum(round(pw*c['rect'][3]/c['rect'][2]) for c in cards)+gap*(len(cards)-1)
    x=round(2460*s);y=round((height-total)/2)
    shadow=Image.new('RGBA',(width,height));shadow_draw=ImageDraw.Draw(shadow);shadow_y=y
    for c in cards:
        ph=round(pw*c['rect'][3]/c['rect'][2]);radius=c.get('radius',36)*pw/c['rect'][2]
        shadow_draw.rounded_rectangle((x,shadow_y+round(12*s),x+pw,shadow_y+ph+round(12*s)),radius=radius,fill=(15,20,17,23))
        shadow_y+=ph+gap
    background.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(20*s)));background.save(bg)
    inputs=['-threads','1','-i',str(ROOT/scene['file']),'-loop','1','-framerate','30','-i',str(bg)]
    filters=[f'[0:v]fps=30:start_time=0,trim=start_frame={first}:end_frame={first+frames},setpts=N/(30*TB),split={len(cards)}'+''.join(f'[c{i}]'for i in range(len(cards)))]
    last='1:v'
    for i,c in enumerate(cards):
        sx,sy,sw,sh=c['rect'];ph=round(pw*sh/sw);radius=c.get('radius',36)*pw/sw
        mask=Image.new('L',(pw,ph));ImageDraw.Draw(mask).rounded_rectangle((0,0,pw-1,ph-1),radius=radius,fill=255)
        mf=out.with_suffix(f'.mask{i}.png');mask.save(mf)
        inputs+=['-loop','1','-framerate','30','-i',str(mf)]
        filters.append(f'[c{i}]crop={sw}:{sh}:{sx}:{sy},scale={pw}:{ph}:flags=lanczos,format=rgb24[p{i}]')
        filters.append(f'[p{i}][{i+2}:v]alphamerge[a{i}]')
        filters.append(f'[{last}][a{i}]overlay={x}:{y}:shortest=1:format=rgb[o{i}]');last=f'o{i}'
        y+=ph+gap
    filters.append(f'[{last}]scale=iw:ih:out_color_matrix=bt709:out_range=tv,setsar=1,format=yuv420p,setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709[v]')
    run(['ffmpeg','-hide_banner','-loglevel','warning','-y',*inputs,'-filter_complex_threads','2','-filter_complex',';'.join(filters),'-map','[v]','-an','-frames:v',str(frames),'-c:v','libx264','-threads','3','-crf',str(crf),'-preset','fast','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv','-movflags','+faststart',str(out)])

def build(config,out,width,height,resume=False,crf=17):
    cfg=json.loads(Path(config).read_text());out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
    stage=out.parent/f'stages-{width}';stage.mkdir(parents=True,exist_ok=True)
    digest=hashlib.sha256(b''.join((ROOT/'src'/x).read_bytes()for x in ['render_film_v6.py','render_camera_v6.py','film_style_v6.py'])).hexdigest()
    source_hash={};clips=[];boundaries=[];n=0
    for i,scene in enumerate(cfg['scenes']):
        clip=stage/f'{i:02}-{scene["id"]}.mp4';source=ROOT/scene['file']
        if str(source)not in source_hash:source_hash[str(source)]=hashlib.sha256(source.read_bytes()).hexdigest()
        key=hashlib.sha256(json.dumps({'scene':scene,'canvas':[width,height],'renderer':digest,'source':source_hash[str(source)],'crf':crf},sort_keys=True).encode()).hexdigest()
        keyfile=clip.with_suffix('.key')
        if not(resume and clip.exists() and keyfile.exists() and keyfile.read_text()==key):
            if scene.get('type')=='brand':render_brand(scene,clip,width,height,crf)
            else:
                spec=dict(scene);spec['file']=str(source);render_native(spec,clip,width,height,crf)
            keyfile.write_text(key)
        count=round(scene['duration']*FPS);clips.append(clip)
        boundaries.append({'id':scene['id'],'start':n/FPS,'end':(n+count)/FPS,'source':scene['file'],'source_in':scene['in']});n+=count
    if abs(n/FPS-cfg['duration'])>1/FPS:raise ValueError('Timeline duration mismatch')
    playlist=stage/'concat.txt';playlist.write_text(''.join("file '"+str(p.resolve()).replace("'","'\\''")+"'\n"for p in clips))
    audio=ROOT/'assets/audio/v6/nearpane-v6-music.wav'
    run(['ffmpeg','-hide_banner','-loglevel','warning','-y','-f','concat','-safe','0','-i',str(playlist),'-i',str(audio),'-map','0:v:0','-map','1:a:0','-c:v','copy','-bsf:v','h264_metadata=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1:video_full_range_flag=0','-c:a','aac','-b:a','320k','-ar','48000','-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709','-color_range','tv','-t',str(n/FPS),'-movflags','+faststart+write_colr',str(out)])
    r={'revision':6,'scope':'Chinese landscape, no narration','canvas':[width,height],'duration':n/FPS,'frames':n,'fps':FPS,'config':str(Path(config).name),'boundaries':boundaries,'source_sha256':source_hash,'audio':'assets/audio/v6/nearpane-v6-music.wav','sha256':hashlib.sha256(out.read_bytes()).hexdigest()}
    out.with_suffix('.json').write_text(json.dumps(r,ensure_ascii=False,indent=2)+'\n');print(str(out),flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('config');p.add_argument('--out',required=True);p.add_argument('--width',type=int,default=3840);p.add_argument('--height',type=int,default=2160);p.add_argument('--resume',action='store_true');p.add_argument('--crf',type=int,default=17);a=p.parse_args()
    build(a.config,a.out,a.width,a.height,a.resume,a.crf)
