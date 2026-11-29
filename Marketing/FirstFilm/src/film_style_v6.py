#!/usr/bin/env python3
"""V6 editorial typography. Product pixels always originate in native footage."""
from pathlib import Path
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT=Path(__file__).resolve().parents[1]
PAPER=(255,255,255,255); INK=(31,36,34,255); MUTED=(101,108,104,255)

@lru_cache(maxsize=64)
def font(size,cn=False,bold=False):
    if cn:
        return ImageFont.truetype(str(ROOT/'assets/fonts'/('NotoSansCJK-Bold.ttc' if bold else 'NotoSansCJK-Regular.ttc')),round(size),index=2)
    f=ImageFont.truetype(str(ROOT/'assets/fonts/InterVariable.ttf'),round(size))
    f.set_variation_by_axes([24,600 if bold else 450]);return f

def text(im,copy,xy,size,color=INK,bold=False,anchor='lm'):
    ImageDraw.Draw(im).text(xy,copy,font=font(size,any(ord(c)>255 for c in copy),bold),fill=color,anchor=anchor)

def copy_layer(width,height,label):
    s=width/3840;im=Image.new('RGBA',(width,height),(0,0,0,0))
    x,y=label.get('xy',[240,1880]);size=label.get('size',112)
    color=tuple(label.get('color',INK));weight=label.get('bold',True)
    if label.get('kicker'):text(im,label['kicker'],(x*s,(y-size*.9)*s),42*s,color)
    for i,line in enumerate(label['text'].split('\n')):
        text(im,line,(x*s,(y+i*size*1.3)*s),size*s,color,weight,label.get('anchor','lm'))
    return im

def crop_native_card(frame,rect,radius):
    """Mask only the real card's existing corner geometry; never redraw its UI."""
    x,y,w,h=rect;photo=frame.crop((x,y,x+w,y+h)).convert('RGBA')
    alpha=Image.new('L',(w,h));ImageDraw.Draw(alpha).rounded_rectangle((0,0,w-1,h-1),radius=radius,fill=255)
    photo.putalpha(alpha);return photo

def put_native_card(im,frame,rect,xy,width,radius=36):
    photo=crop_native_card(frame,rect,radius)
    ph=round(width*photo.height/photo.width);photo=photo.resize((round(width),ph),Image.Resampling.LANCZOS)
    x,y=map(round,xy);r=radius*width/rect[2]
    shadow=Image.new('RGBA',im.size)
    ImageDraw.Draw(shadow).rounded_rectangle((x,y+12,x+width,y+ph+12),radius=r,fill=(15,20,17,23))
    im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(20*im.width/3840)))
    im.alpha_composite(photo,(x,y))

def player_layer(width,height,players):
    """Original brand assets identify compatibility, not an invented app screen."""
    s=width/3840;im=Image.new('RGBA',(width,height),(0,0,0,0))
    text(im,'跟随你常用的播放器。',(240*s,530*s),120*s,INK,True)
    for n,p in enumerate(players):
        cx=(530+670*n)*s;cy=920*s;side=260*s
        icon=Image.open(ROOT/p['icon']).convert('RGBA')
        bbox=icon.getchannel('A').getbbox()
        if bbox:icon=icon.crop(bbox)
        # Fit the complete original artwork; preserve shape/color/alpha.
        icon.thumbnail((round(side),round(side)),Image.Resampling.LANCZOS)
        im.alpha_composite(icon,(round(cx-icon.width/2),round(cy-icon.height/2)))
        text(im,p['name'],(cx,1140*s),72*s,INK,False,'mm')
        if p.get('status'):
            text(im,p['status'],(cx,1230*s),48*s,INK,False,'mm')
    return im

def brand_frame(native,geometry,width=3840,height=2160,cover=False):
    s=width/3840;im=Image.new('RGBA',(width,height),PAPER)
    icon=Image.open(ROOT/'assets/brand/nearpane-app-icon-source.png').convert('RGBA')
    icon.thumbnail((round(240*s),round(240*s)),Image.Resampling.LANCZOS)
    im.alpha_composite(icon,(round(220*s),round(390*s)))
    text(im,'HOLDSNOW',(256*s,710*s),34*s,MUTED)
    text(im,'Nearpane',(244*s,930*s),260*s,INK,True)
    text(im,'让音乐，留在手边。',(256*s,1160*s),98*s,INK)
    text(im,'nearpane.com',(256*s,1510*s),80*s,INK)
    text(im,'访问官网 · 产品预览',(256*s,1620*s),42*s,MUTED)
    cards=geometry['cards']
    pw=1080*s;gap=28*s
    total=sum(pw*c['rect'][3]/c['rect'][2] for c in cards)+gap*(len(cards)-1)
    y=(height-total)/2;x=2460*s
    for c in cards:
        put_native_card(im,native,c['rect'],(x,y),pw,c.get('radius',36))
        y+=pw*c['rect'][3]/c['rect'][2]+gap
    text(im,'“Good To Go” · Josh Woodward · The Simple Life artwork · CC BY 3.0 US',(256*s,2040*s),26*s,MUTED)
    return im
