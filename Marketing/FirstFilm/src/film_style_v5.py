#!/usr/bin/env python3
"""Editorial typography and camera framing around authentic recorded pixels.

No application interface is drawn. The exact desktop/UI always comes from a
recorded native frame, transformed uniformly as an editorial camera move.
"""
from pathlib import Path
from functools import lru_cache
from PIL import Image,ImageDraw,ImageFont,ImageFilter
ROOT=Path(__file__).resolve().parents[1]
PAPER=(247,247,243,255);INK=(33,38,36,255);MUTED=(110,114,111,255)
BASE=(128,72,3840,2160)
@lru_cache(maxsize=50)
def font(size,cn=False,bold=False):
 if cn:return ImageFont.truetype(str(ROOT/'assets/fonts'/('NotoSansCJK-Bold.ttc' if bold else 'NotoSansCJK-Regular.ttc')),round(size),index=2)
 f=ImageFont.truetype(str(ROOT/'assets/fonts/InterVariable.ttf'),round(size));f.set_variation_by_axes([24,550 if bold else 450]);return f
def text(im,s,xy,size,color=INK,bold=False,anchor='lm'):
 ImageDraw.Draw(im).text(xy,s,font=font(size,any(ord(c)>255 for c in s),bold),fill=color,anchor=anchor)
def layer(width,height,copy,kicker='',position='bottom',dark=False):
 im=Image.new('RGBA',(width,height),(0,0,0,0));s=width/3840
 color=INK if dark else (250,250,247,255)
 if position=='macro_left':
  x,y,size=256,1340,116
 elif position=='macro_right':
  x,y,size=2210,1340,116
 elif position=='right_bottom':
  x,y,size=2210,1760,104
 else:
  x,y,size=240,2010,104
 lines=copy.split('\n');lineheight=size*1.35
 if kicker:text(im,kicker,(x*s,(y-100)*s),40*s,color)
 for i,line in enumerate(lines):text(im,line,(x*s,(y+i*lineheight)*s),size*s,color,True)
 return im
def camera_frame(src,width,height,zoom=1,ax=1,ay=0,base=BASE):
 im=src.crop(base);w,h=im.size;cw,ch=w/zoom,h/zoom
 x=(w-cw)*ax;y=(h-ch)*ay
 return im.transform((width,height),Image.Transform.EXTENT,(x,y,x+cw,y+ch),Image.Resampling.BICUBIC).convert('RGBA')
def end_frame(native,width=3840,height=2160,photo_box=(3152,72,3840,1092)):
 s=width/3840;im=Image.new('RGBA',(width,height),PAPER)
 text(im,'HOLDSNOW',(256*s,594*s),32*s,MUTED)
 text(im,'Nearpane',(244*s,850*s),260*s,INK,True)
 text(im,'让音乐，留在手边。',(256*s,1080*s),82*s,INK)
 text(im,'nearpane.com',(256*s,1410*s),56*s,INK)
 text(im,'访问官网 · 产品预览',(256*s,1500*s),34*s,MUTED)
 text(im,'“Good To Go” / The Simple Life artwork · Josh Woodward · CC BY 3.0 US',(256*s,2032*s),24*s,MUTED)
 # A framed crop of the real desktop. Its dimensions are explicitly editorial.
 photo=native.crop(photo_box).convert('RGBA');pw=1120*s;ph=pw*photo.height/photo.width
 photo=photo.resize((round(pw),round(ph)),Image.Resampling.LANCZOS)
 px,py=round(2448*s),round((2160*s-ph)/2)
 mask=Image.new('L',photo.size);ImageDraw.Draw(mask).rounded_rectangle((0,0,photo.width-1,photo.height-1),radius=46*s,fill=255)
 shadow=Image.new('RGBA',im.size);sd=ImageDraw.Draw(shadow)
 sd.rounded_rectangle((px,py+20*s,px+pw,py+ph+20*s),radius=46*s,fill=(0,0,0,32))
 im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(32*s)))
 im.paste(photo,(px,py),mask)
 return im

def detail_layers(width,height,photo,headline,kicker='Nearpane'):
 """Editorial stage and alpha mask; every product pixel comes from the video."""
 s=width/3840;px,py,pw,ph=[round(v*s) for v in photo]
 bg=Image.new('RGBA',(width,height),PAPER)
 shadow=Image.new('RGBA',bg.size)
 ImageDraw.Draw(shadow).rounded_rectangle((px,py+20*s,px+pw,py+ph+20*s),radius=46*s,fill=(0,0,0,28))
 bg.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(32*s)))
 mask=Image.new('L',(pw,ph));ImageDraw.Draw(mask).rounded_rectangle((0,0,pw-1,ph-1),radius=46*s,fill=255)
 copy=Image.new('RGBA',bg.size)
 text(copy,kicker,(256*s,710*s),42*s,MUTED)
 for i,line in enumerate(headline.split('\n')):text(copy,line,(250*s,(940+i*205)*s),148*s,INK,True)
 return bg,mask,copy
