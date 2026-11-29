#!/usr/bin/env python3
"""Original, non-private three-page working document for native filming."""
from pathlib import Path
import fitz
from fontTools.ttLib import TTFont
from fontTools import subset
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'assets/workspace/weekend-plan-zh.pdf'
TEXTS=[
 '城市书店','周末开放日','活动提案 / 工作草稿','让一次偶然的停留，成为下一次到来的理由。',
 '把阅读，带回日常。','我们想用一个轻松的周末，邀请附近的人重新走进书店。可以坐下来读一会儿，交换一本读完的书，也可以只留下一句话。',
 '活动不需要安排得很满。留出自由选择的时间，让第一次到访的人也能自在参与。',
 '一天，三种打开方式','慢读一小时','交换一本书','写给未来的一句话','安静地翻开一本书，给自己留一段不被催促的时间。','带来一本读过的书，写下推荐它的理由。','在一张卡片上写下此刻的想法，装进书店准备的信封。',
 '把一天安排得刚刚好','从到场、参与到离开，让每一个环节都简单一些。','时间','内容','准备','阅读角开放','书签、座位标识、饮水','图书交换开始','推荐卡、分类桌签','书写与交流','纸张、笔、回收信封','节奏与动线','入口只保留一张清楚的活动说明，不让来访者先填写长表格。','阅读区与交流区分开，让想安静读书的人不受打扰。','交换区保留空位，避免书籍越堆越高，影响拿取。',
 '从这三件事开始','确认活动动线','走一遍入口、阅读角和交换桌的位置，确保每个区域都容易找到。','准备引导物料','完成入口说明、推荐卡和书签。统一文字样式，减少重复说明。','让离开更轻松','在出口留一张下次活动的小卡片；愿意的人可以带走，不强求登记。','下一步','整理为三条执行建议','这份方案只是一份可修改的工作草稿。先把最重要的体验做好，再根据实际空间调整细节。','周末计划','开放日方案','原创演示文档','01','02','03'
]
ALL=''.join(TEXTS)+''.join(chr(i) for i in range(32,127))+'。；，：、—（）·'
FD=ROOT/'assets/workspace/fonts/v5';FD.mkdir(parents=True,exist_ok=True)
def font_subset(source,dest,number=None):
 f=TTFont(source,fontNumber=number) if number is not None else TTFont(source)
 options=subset.Options(retain_gids=True);s=subset.Subsetter(options=options);s.populate(text=ALL);s.subset(f);f.save(dest)
font_subset(ROOT/'assets/workspace/fonts/NotoSansSC-Regular.otf',FD/'Reading-Regular.otf')
font_subset(ROOT/'assets/fonts/NotoSansCJK-Bold.ttc',FD/'Reading-Bold.otf',2)
font_subset(ROOT/'assets/workspace/fonts/Inter-Regular.ttf',FD/'Reading-Latin.ttf')
fonts={k:fitz.Font(fontfile=str(FD/v)) for k,v in [('cn','Reading-Regular.otf'),('cb','Reading-Bold.otf'),('en','Reading-Latin.ttf')]}
ink=(.14,.16,.15);muted=(.44,.46,.44);warm=(.58,.32,.23);rule=(.84,.84,.81);paper=(.985,.981,.966)
doc=fitz.open()
def page(no,label):
 p=doc.new_page(width=595.276,height=841.89)
 p.draw_rect(p.rect,color=None,fill=paper)
 for k,v in [('cn','Reading-Regular.otf'),('cb','Reading-Bold.otf'),('en','Reading-Latin.ttf')]:p.insert_font(fontname=k,fontfile=str(FD/v))
 text(p,'城市书店',48,49,10,'cb',ink);text(p,label,453,49,8.4,'cn',muted)
 p.draw_line((48,65),(547,65),color=rule,width=.5)
 p.draw_line((48,792),(547,792),color=rule,width=.5)
 text(p,'开放日方案 · 原创演示文档',48,811,8,'cn',muted);text(p,f'{no:02}',531,811,9,'en',muted)
 return p
def text(p,s,x,y,size=11,f='cn',color=ink):p.insert_text((x,y),s,fontname=f,fontsize=size,color=color)
def body(p,s,x,y,width=499,size=11.8,leading=21,color=ink,f='cn'):
 line=''
 for ch in s:
  if fonts[f].text_length(line+ch,fontsize=size)>width:
   text(p,line,x,y,size,f,color);y+=leading;line=ch
  else:line+=ch
 if line:text(p,line,x,y,size,f,color);y+=leading
 return y
p=page(1,'活动提案 / 工作草稿')
text(p,'周末',48,145,42,'cb');text(p,'开放日',48,201,42,'cb')
p.draw_line((48,239),(90,239),color=warm,width=2)
body(p,'让一次偶然的停留，成为下一次到来的理由。',48,278,400,15,25)
text(p,'把阅读，带回日常。',48,354,19,'cb')
y=body(p,TEXTS[5],48,390,482,12.2,23)
y=body(p,TEXTS[6],48,y+14,482,12.2,23)
text(p,'一天，三种打开方式',48,550,16,'cb')
rows=[('10:00','慢读一小时','安静地翻开一本书，给自己留一段不被催促的时间。'),('14:00','交换一本书','带来一本读过的书，写下推荐它的理由。'),('16:00','写给未来的一句话','在一张卡片上写下此刻的想法，装进书店准备的信封。')]
for i,(time,title,desc) in enumerate(rows):
 y=591+i*61;text(p,time,48,y,11,'en',warm);text(p,title,118,y,12.5,'cb');body(p,desc,118,y+22,419,10,17,muted)
p=page(2,'周末计划')
text(p,'把一天安排得',48,136,30,'cb');text(p,'刚刚好',48,180,30,'cb');body(p,'从到场、参与到离开，让每一个环节都简单一些。',48,224,480,12,21,muted)
for xx,t in [(48,'时间'),(155,'内容'),(336,'准备')]:text(p,t,xx,299,10,'cb',muted)
p.draw_line((48,315),(547,315),color=rule,width=.6)
rows=[('10:00','阅读角开放','书签、座位标识、饮水'),('14:00','图书交换开始','推荐卡、分类桌签'),('16:00','书写与交流','纸张、笔、回收信封')]
for i,row in enumerate(rows):
 y=353+i*65
 for x,s,f in zip([48,155,336],row,['en','cb','cn']):text(p,s,x,y,12 if f!='cn' else 10.5,f,ink)
 p.draw_line((48,y+25),(547,y+25),color=rule,width=.45)
text(p,'节奏与动线',48,585,17,'cb')
for i,s in enumerate(['入口只保留一张清楚的活动说明，不让来访者先填写长表格。','阅读区与交流区分开，让想安静读书的人不受打扰。','交换区保留空位，避免书籍越堆越高，影响拿取。']):
 y=625+i*47;p.draw_circle((51,y-4),1.5,color=None,fill=warm);body(p,s,65,y,480,11.2,20)
p=page(3,'下一步')
text(p,'从这三件事开始',48,143,30,'cb');body(p,'整理为三条执行建议',48,184,480,12,22,muted)
rows=[('01','确认活动动线','走一遍入口、阅读角和交换桌的位置，确保每个区域都容易找到。'),('02','准备引导物料','完成入口说明、推荐卡和书签。统一文字样式，减少重复说明。'),('03','让离开更轻松','在出口留一张下次活动的小卡片；愿意的人可以带走，不强求登记。')]
for i,(n,h,s) in enumerate(rows):
 y=283+i*137;text(p,n,48,y,14,'en',warm);text(p,h,105,y,19,'cb');body(p,s,105,y+37,431,12,23)
body(p,'这份方案只是一份可修改的工作草稿。先把最重要的体验做好，再根据实际空间调整细节。',48,723,480,10.5,19,muted)
OUT.parent.mkdir(parents=True,exist_ok=True);doc.set_metadata({'title':'城市书店 · 周末开放日','author':'HOLDSNOW · 原创演示文档','subject':'Nearpane宣传片真实阅读与截图素材，无第三方个人资料'})
doc.save(OUT,garbage=4,deflate=True)
check=fitz.open(OUT)
assert len(check)==3
for i,p in enumerate(check):p.get_pixmap(matrix=fitz.Matrix(1.6,1.6)).save(ROOT/'assets/workspace'/f'weekend-plan-preview-{i+1}.png')
print(OUT)
