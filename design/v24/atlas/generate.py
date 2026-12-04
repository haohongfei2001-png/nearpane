#!/usr/bin/env python3
"""Reproducible V2.4 specification. Authored vectors, never native evidence.
Generate editable SVGs; --pdf uses Inkscape and reportlab to assemble a review PDF.
"""
from pathlib import Path
from html import escape
import argparse, json, subprocess, tempfile

ROOT=Path(__file__).resolve().parent
TOK=json.loads((ROOT.parent/'tokens.json').read_text())
FONT='Noto Sans CJK SC, PingFang SC, sans-serif'
class Page:
 def __init__(self,n,title,subtitle):
  self.n=n;self.title=title;self.b=[]
  self.add('<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="900" viewBox="0 0 1440 900"><defs><linearGradient id="glass" x2="0" y2="1"><stop stop-color="#ffffff" stop-opacity=".93"/><stop offset="1" stop-color="#f6f6f6" stop-opacity=".82"/></linearGradient><linearGradient id="darkglass" x2="0" y2="1"><stop stop-color="#303030" stop-opacity=".96"/><stop offset="1" stop-color="#242424" stop-opacity=".92"/></linearGradient></defs>')
  self.rect(0,0,1440,900,'#f4f4f1')
  self.text(56,47,'NEARPANE  /  PRODUCT DESIGN AUTHORITY',13,'#666',600)
  self.text(56,106,title,35,'#171717',650)
  self.text(56,144,subtitle,16,'#686868')
  self.line(56,167,1384,167,'#d6d6d0')
  self.text(56,862,'V2.4   ·   0.0.2   ·   2026-12-01   /   DESIGN — 非运行截图',12,'#666')
  self.text(1384,862,f'{n:02d} / 12',12,'#666',anchor='end')
 def add(self,x): self.b.append(x)
 def rect(self,x,y,w,h,fill='#fff',r=0,stroke='none',sw=1,opacity=1): self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}" opacity="{opacity}"/>')
 def line(self,x,y,x2,y2,c='#ccc',sw=1): self.add(f'<line x1="{x}" y1="{y}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="{sw}" stroke-linecap="round"/>')
 def text(self,x,y,s,size=16,c='#222',weight=400,anchor='start'): self.add(f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" fill="{c}" text-anchor="{anchor}">{escape(str(s))}</text>')
 def path(self,d,c='#222',fill='none',sw=1.5): self.add(f'<path d="{d}" stroke="{c}" fill="{fill}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"/>')
 def circle(self,x,y,r,fill='#222'): self.add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}"/>')
 def begin(self,x=0,y=0,s=1): self.add(f'<g transform="translate({x} {y}) scale({s})">')
 def end(self): self.add('</g>')
 def caption(self,x,y,title,detail=None):
  self.text(x,y,title,18,'#222',600)
  if detail:self.text(x,y+28,detail,14,'#6a6a6a')
 def icon(self,name,x,y,size=32,dark=False):
  self.begin(x,y,size/32);c='#eee' if dark else '#262626'
  if name=='camera':
   self.path('M7 10 H11 L13 7 H20 L22 10 H25 V24 H7 Z',c);self.circle(16,17,4,c);self.circle(16,17,2.5,'#eee' if not dark else '#303030')
  elif name=='music':
   self.path('M14 23 V9 L24 7 V21 M14 13 L24 11',c);self.add(f'<ellipse cx="10.5" cy="24" rx="3.5" ry="2.5" fill="{c}"/><ellipse cx="20.5" cy="22" rx="3.5" ry="2.5" fill="{c}"/>')
  elif name=='x':self.path('M11 11 L21 21 M21 11 L11 21',c,sw=2)
  elif name=='collapse':self.path('M13 9 L20 16 L13 23',c,sw=2)
  elif name=='window':self.rect(7,8,19,16,'none',3,c,1.5);self.line(7,12,26,12,c)
  elif name=='region':self.path('M12 7 H7 V12 M21 7 H26 V12 M7 21 V26 H12 M21 26 H26 V21',c)
  elif name=='screen':self.rect(5,7,23,17,'none',2,c,1.5);self.path('M12 28 H21 M16.5 24 V28',c)
  elif name=='play':self.path('M12 8 L24 16 L12 24 Z',c,c,0)
  elif name=='pause':self.rect(11,9,4,15,c,1);self.rect(19,9,4,15,c,1)
  elif name=='prev':self.path('M23 10 L14 16 L23 22 Z M11 10 V22',c,c,1.7)
  elif name=='next':self.path('M10 10 L19 16 L10 22 Z M22 10 V22',c,c,1.7)
  self.end()
 def mark(self,x,y,size=18,dark=False):
  self.begin(x,y,size/18);c='#eee' if dark else '#202020';self.add(f'<g transform="translate(1 1.5) scale(.5) translate(-16 -17)"><path d="M16 43V22H22V25C24 22 27 21 30 21C36 21 40 25 40 32V43H34V33C34 29 32 27 29 27C25 27 22 30 22 34V43Z" fill="{c}"/><rect x="45" y="17" width="3" height="30" fill="{c}"/></g>');self.end()
 def rail(self,x,y,dark=False,horizontal=False,capture=False,items=2):
  self.begin(x,y);length=12+items*32+(items-1)*6;w,h=(length,44) if horizontal else (44,length)
  self.rect(0,0,w,h,'url(#darkglass)' if dark else 'url(#glass)',14,'#ffffff' if dark else '#fff',.7)
  for i in range(items):
   xx,yy=(6+i*38,6) if horizontal else (6,6+i*38)
   if capture and i==0:self.rect(xx,yy,32,32,'#494949' if dark else '#dedede',10);self.icon('x',xx,yy,dark=dark)
   else:self.icon('camera' if i==0 else 'music',xx,yy,dark=dark)
  self.end()
 def shot(self,x,y,w=106,h=60,label='一张截图',dark=False):
  self.rect(x,y,w,h,'#e0e0dc',7)
  self.rect(x+7,y+7,w-14,h-14,'#fbfbf8',4,'#bbb',.5)
  self.rect(x+7,y+7,w-14,8,'#d2d2ce',4)
  self.text(x+14,y+31,label,9,'#4a4a4a',500)
  self.line(x+14,y+38,x+w-14,y+38,'#bbb',1);self.line(x+14,y+44,x+w-27,y+44,'#bbb',1)
 def tray(self,x,y,state='empty',dark=False,history=False,feedback=False):
  self.begin(x,y);h=144 if state in ['populated','window','region','screen','history'] else 52
  fill='url(#darkglass)' if dark else 'url(#glass)';self.rect(0,0,240,h+(40 if feedback else 0),fill,18,'#ffffff',.6)
  if h>52:
   for i in range(3 if state!='history' else 4): self.shot(6+(i%2)*116,6+(i//2)*66,label=['研究笔记','产品草图','今日想法','已保存图像'][i])
  if state!='history':
   xx,yy=(122,76) if h>52 else (6,6)
   if state in ['window','region','screen']:
    for i,name in enumerate(['window','region','screen']):
     self.icon(name,xx+3+i*34,yy+8,30,dark)
     if name==state:self.rect(xx+2+i*34,yy+5,32,32,'#555' if dark else '#d8d8d8',9);self.icon('x',xx+2+i*34,yy+5,dark=dark)
   else:self.rect(xx,yy,108,40,'#414141' if dark else '#f5f5f4',10);self.icon('camera',xx+38,yy+4,dark=dark)
  if feedback:self.text(12,h+24,'未能附加。原图已保留，可重试或拖出。',10,'#ccc' if dark else '#555')
  self.end()
 def music(self,x,y,state='playing',dark=False):
  self.begin(x,y);compact=state in ['compact','compacthover'];h=104 if compact else 192
  c='#f2f2f2' if dark else '#25262b';s='#b9b9b9' if dark else '#777';self.rect(0,0,240,h,'url(#darkglass)' if dark else 'url(#glass)',18,'#fff',.6)
  if not compact:
   for yy,t,sz,co,wt in [(37,'把灯光留在窗边',12,s,400),(67,'让思绪慢慢沉淀',14,s,400),(104,'此刻的歌声在身边',20,c,650),(138,'陪我走过每个瞬间',14,s,400),(166,'风吹过安静的长夜',12,s,400)]:self.text(120,yy,t,sz,co,wt,'middle')
  elif state=='compact':self.text(18,36,'此刻的歌声',15,c,600);self.text(18,62,'这首歌暂时没有歌词',12,s);self.text(18,84,'移入显示播放控制',11,s)
  if state in ['hover','compacthover']:
   yy=15 if compact else 128;self.rect(8,yy-4,224,72,'#282828' if dark else '#f5f5f2',12)
   self.rect(18,yy+4,36,36,'#b9beb4',7);self.path(f'M18 {yy+29} Q32 {yy+10} 54 {yy+35}','#66715f',sw=3)
   self.text(64,yy+18,'此刻的歌声',12,c,600);self.text(64,yy+36,'设计示例 · 无真实曲目宣称',9,s)
   for i,n in enumerate(['prev','pause','next']):self.icon(n,77+i*42,yy+39,26,dark)
  if state=='paused':self.text(222,183,'Ⅱ',11,s,500,'end')
  self.end()
 def app(self,x,y,w=740,h=420,title='Nearpane',page='modules'):
  self.begin(x,y);self.rect(0,0,w,h,'#fff',13,'#cfcfc9');self.rect(0,0,148,h,'#eeeeeb',13)
  for i,c in enumerate(['#d4d4cf']*3):self.circle(18+i*17,17,5,c)
  self.text(18,62,'Nearpane',17,'#222',650)
  for i,t in enumerate(['模块','仓库','设置']):
   if ['modules','warehouse','settings'][i]==page:self.rect(10,83+i*36,128,30,'#dcdcd7',7)
   self.text(24,104+i*36,t,13,'#333',500)
  self.text(174,51,{'modules':'让需要的工具留在身边','warehouse':'截图与文件','settings':'显示器与位置'}[page],21,'#222',600)
  if page=='modules':
   self.text(174,81,'启用后即可使用，停用会保留设置和历史内容。',12,'#777')
   self.text(174,128,'已启用',12,'#777',500)
   for i,(t,d,n) in enumerate([('音乐板','播放时出现；暂停保留','music'),('截图与文件板','连续截图，点击附加与拖放','camera')]):
    yy=154+i*83;self.icon(n,173,yy+3,32);self.text(218,yy+18,t,14,'#222',600);self.text(218,yy+41,d,11,'#777');self.rect(w-73,yy+8,34,20,'#777',10);self.circle(w-49,yy+18,7,'#fff');self.line(173,yy+64,w-30,yy+64,'#e4e4e0')
   self.text(174,h-44,'删除模块只移除功能包，历史内容仍可在仓库找到。',11,'#777')
  elif page=='settings':
   for i,(t,d) in enumerate([('停靠位置','左侧     右侧     上方     下方'),('主驻留显示器','跟随菜单栏所在屏幕'),('全屏时显示精简工具','点击展开原工具板；可以随时关闭')]):
    yy=105+i*87;self.text(174,yy,t,12,'#555',500);self.rect(174,yy+13,w-210,35,'#f2f2ef',6);self.text(189,yy+36,d,12,'#333')
   self.text(174,h-32,'已有用户的边缘、宽度与全屏开关保持原选择。',11,'#777')
  else:
   for i in range(6):self.shot(174+(i%3)*145,95+(i//3)*108,130,86,label=['研究笔记','产品草图','今日想法'][i%3])
   self.text(174,h-40,'复制      再次使用      移到废纸篓',12,'#555')
  self.end()
 def desktop(self,x,y,w=850,h=535,mode='normal',dark=False,edge='right'):
  self.begin(x,y);self.rect(0,0,w,h,'#b7b8b5' if dark else '#d9dad5',12)
  self.rect(0,0,w,22,'#c3c4bf' if not dark else '#555653',12)
  self.text(16,15,'Nearpane   文件   编辑   显示',9,'#333' if not dark else '#eee',500);self.mark(w-85,2,18,dark);self.text(w-57,15,'12月1日',8,'#444' if not dark else '#eee')
  self.rect(22,44,w-219,h-75,'#fafaf6' if not dark else '#222322',9,'#b9bab4',.7) if mode=='normal' else self.rect(0,0,w,h,'#fafaf6' if not dark else '#222322',12)
  self.text(49,88,'随手记录 · 工作中的想法',17,'#333' if not dark else '#ddd',600)
  for i,t in enumerate(['一个简单的入口，让工具留在身边。','眼前的内容保持完整，操作在边缘完成。','','写下刚刚想到的事，也留住此刻的歌声。']):self.text(49,129+i*29,t,12,'#777' if not dark else '#aaa')
  if mode=='normal':
   self.begin(w-174,27,.7);self.tray(0,0,'populated');self.music(0,152);self.end()
  elif mode=='rail':self.rail(w-50,28,dark=dark)
  elif mode=='expanded':
   self.begin(w-248,28);self.rect(0,0,240,32,'url(#darkglass)' if dark else 'url(#glass)',12);self.icon('collapse',202,0,32,dark);self.tray(0,32,'populated',dark);self.music(0,184,'playing',dark);self.end()
  self.end()
 def finish(self):
  self.add('</svg>');p=ROOT/'svg'/f'{self.n:02d}.svg';p.parent.mkdir(exist_ok=True);p.write_text('\n'.join(self.b));return p

pages=[]
p=Page(1,'一套工作台，适应两种桌面状态','保留成熟板的主体结构；精简呈现只改变它们出现的方式。')
for i,(mode,t,desc) in enumerate([('normal','普通桌面','完整板组；共同对齐，保持桌面避让'),('rail','原生全屏 · 收起','44 pt 窄条；不自动展开，不显示 Spaces'),('expanded','原生全屏 · 展开','原板直接使用；同一会话、同一份资料')]):
 x=56+i*452;p.begin(x,218,.49);p.desktop(0,0,850,600,mode);p.end();p.caption(x,563,t);p.text(x,593,desc,13,'#666')
p.text(56,684,'所有者确认的原则',16,'#222',600)
for i,t in enumerate(['中性透明主体 · 唯一主窗口','截图三模式与动态取消滑盖','原位操作 · 无模块放大预览','四边位置 · 保留用户偏好']):p.text(56+i*330,729,t,14,'#555')
pages.append(p)
p=Page(2,'普通桌面：紧靠边缘，内容自然出现','保持成熟截图与歌词排版；模块之间透空，没有贯穿侧栏的外壳。')
p.desktop(56,214,1000,580,'normal');p.caption(1102,241,'共同外边缘');p.text(1102,274,'6 pt 安全留距',15,'#666');p.caption(1102,349,'顶部锚点');p.text(1102,382,'可用区以下 4 pt',15,'#666');p.caption(1102,457,'模块间距');p.text(1102,490,'8 pt，保持透空',15,'#666');p.caption(1102,565,'不会因暂停消失');p.text(1102,598,'无歌曲才撤下音乐板',14,'#666');p.caption(1102,673,'原有设计继续生效');p.text(1102,706,'不强行引入实验模块',14,'#666');pages.append(p)
p=Page(3,'精简侧栏：只留下此刻有用的入口','右侧默认纵向；左右镜像，上下横向。每枚入口都指向原来可以直接使用的板。')
for i,d in enumerate([False,True]):
 x=56+i*510;p.rect(x,207,460,380,'#dcded7' if not d else '#1b1c1a',18);p.begin(x+170,246,2.2);p.rail(0,0,d);p.end();p.caption(x+22,634,'浅色' if not d else '深色','中性玻璃，不添加主题底色')
p.caption(1110,229,'精确尺寸');
for i,t in enumerate(['厚度 44 pt','入口 32 × 32 pt','间距 / 内边距 6 pt','圆角 14 pt','两个入口长 82 pt']):p.text(1110,270+i*40,t,16,'#555')
p.caption(1110,527,'上下边缘');p.begin(1110,557,2.2);p.rail(0,0,horizontal=True);p.end();p.text(1110,698,'同一序列，不旋转文字',14,'#666');pages.append(p)
p=Page(4,'展开：原板、原操作、原业务状态','收起只改变可见形态；正在截图时，取消入口始终在原位可达。')
p.begin(78,215,1.4);p.rect(0,0,240,32,'#fff',12);p.icon('collapse',202,0);p.tray(0,32,'window');p.music(0,184);p.end()
p.caption(510,241,'从窄条点开');p.text(510,276,'先展开并定位工具；相机入口不误触发一次截图。',17,'#555')
p.caption(510,365,'截图中收起');p.begin(510,398,2.2);p.rail(0,0,capture=True);p.end();p.text(676,446,'相机位置转换为取消盖片',17,'#333');p.text(676,481,'点击即退出当前截图会话',16,'#666')
p.caption(510,652,'展开与收起');p.text(510,689,'180 ms 原位过渡；减少动态效果时即时切换。',17,'#555');p.text(510,725,'不重置歌词，不切换播放器，不丢截图，不改设置。',17,'#555');pages.append(p)
p=Page(5,'截图：三种模式，一个清楚的退出入口','默认窗口截图；同一次点击开始会话，活动模式上呈现可点击取消滑盖。')
for i,(mode,title) in enumerate([('window','窗口截图'),('region','区域截图'),('screen','全屏截图')]):
 x=56+i*452;p.begin(x,251,1.65);p.tray(0,0,mode);p.end();p.caption(x,559,title);p.text(x,593,'切换方式时，盖片移动到当前槽位。',14,'#666')
p.rect(56,671,1328,107,'#e8e8e2',14);p.text(80,708,'连续取图自然后移 · 第四格相对稳定',18,'#333',600);p.text(80,744,'等待选择、倒计时和在途请求都可退出；取消后迟到结果不能复活。原图与队列仍属于同一个截图领域。',15,'#555');pages.append(p)
p=Page(6,'托盘就是连续仓库','显示期限控制最新端可见内容；原图永久保存，向下滚动即可继续访问历史。')
for i,(state,title) in enumerate([('empty','空托盘'),('populated','最新端'),('history','连续历史')]):
 x=56+i*452;p.begin(x,242,1.65);p.tray(0,0,state,feedback=i==1);p.end();p.caption(x,616,title)
for i,t in enumerate(['只保留真实相机，无文件夹占位。','失败反馈位于独立区域，不盖住操作。','历史没有第二个相机；重新展开保留位置。']):p.text(56+i*452,652,t,14,'#666')
p.text(56,745,'文件拖入：进入接收范围出现中性描边，放下才收录。停用或退出等待已接收的整批复制完成。',17,'#555');pages.append(p)
p=Page(7,'音乐：阅读安静，控制清楚','暂停保留；普通停顿不插入“间奏”；封面只在用户进入控制状态时出现。')
for i,(state,title) in enumerate([('playing','播放'),('paused','暂停'),('hover','悬停控制')]):
 x=56+i*452;p.begin(x,227,1.5);p.music(0,0,state);p.end();p.caption(x,574,title)
p.begin(56,640,1.3);p.music(0,0,'compact');p.end();p.begin(435,640,1.3);p.music(0,0,'compacthover');p.end();p.caption(840,670,'单一实际来源');p.text(840,708,'新的播放替代旧的暂停会话。',17,'#555');p.text(840,744,'延迟回调不能覆盖新的歌曲、进度或状态。',16,'#555');pages.append(p)
p=Page(8,'模块组合：自然长度，不留下空卡','顺序遵从用户设置；停用释放服务，当前没有内容的音乐板不占位。')
for i,(title,kind) in enumerate([('仅截图','tray'),('仅音乐','music'),('两板组合','both')]):
 x=56+i*452;p.rect(x,207,400,564,'#dedfd9',16);p.begin(x+80,235,1);p.tray(0,0,'populated') if kind!='music' else None;p.music(0,152 if kind=='both' else 0,'playing') if kind!='tray' else None;p.end();p.caption(x+22,740,title)
pages.append(p)
p=Page(9,'主窗口：管理集中，日常使用留在侧栏','模块、仓库和设置共享一个窗口；错误和恢复说明放在相关操作旁。')
p.app(56,221,820,498,page='modules');p.begin(946,221,.58);p.app(0,0,740,420,page='settings');p.end();p.begin(946,507,.58);p.app(0,0,740,420,page='warehouse');p.end();p.text(56,780,'新用户：音乐预装启用；截图与文件按需下载。升级保留选择、排序、资料以及明确保存的全屏关闭偏好。',16,'#555');pages.append(p)
p=Page(10,'菜单栏：沿用专属标识与唯一管理入口','继承 0.0.1 的 n＋伴随竖线，18 × 18 pt 单色模板。这里不增加另一套模块操作窗口。')
for i,d in enumerate([False,True]):
 x=56+i*690;p.rect(x,224,638,50,'#2d2e2b' if d else '#e2e3dc',10);p.text(x+24,256,'Finder    文件    编辑    显示',15,'#eee' if d else '#333');p.mark(x+477,239,18,d);p.text(x+514,256,'12月1日',13,'#eee' if d else '#333')
p.rect(793,287,328,316,'#f4f4f0',12,'#d3d3cc');
for i,t in enumerate(['打开 Nearpane…','显示 / 隐藏桌面侧栏','模块','仓库','设置','检查更新…','退出 Nearpane']):p.text(815,324+i*39,t,14,'#333')
p.caption(56,364,'实际尺寸与放大轮廓');p.mark(56,400,18);p.mark(115,398,72);p.mark(262,388,144);p.text(56,597,'不使用通用侧栏图标，不引入持续闪动。',17,'#555');p.text(56,642,'更新状态通过实际菜单/主窗口说明，',17,'#555');p.text(56,678,'不挤坏常驻标识或形成第二个 Logo。',17,'#555');pages.append(p)
p=Page(11,'状态转换：呈现变化，任务持续','全屏观察来自真实系统；短暂曝光与视图交接不能被误当作业务结束。')
nodes=[(56,246,290,150,'普通桌面','完整侧栏 · 持续避让'),(431,246,290,150,'原生全屏 · 收起','窄条 · 无 Spaces · 免避让'),(806,246,290,150,'原生全屏 · 展开','原板直接使用 · 同领域实例')]
for x,y,w,h,t,d in nodes:p.rect(x,y,w,h,'#fff',18,'#d6d6d0');p.text(x+22,y+58,t,20,'#222',600);p.text(x+22,y+98,d,14,'#666')
p.line(352,321,416,321,'#888',2);p.path('M407 315 L416 321 L407 327','#888',sw=2);p.line(727,307,791,307,'#888',2);p.path('M782 301 L791 307 L782 313','#888',sw=2);p.line(791,336,727,336,'#888',2);p.path('M736 330 L727 336 L736 342','#888',sw=2)
p.text(365,283,'进入',13,'#777');p.text(735,281,'点开',13,'#777');p.text(735,366,'收起',13,'#777')
for i,(t,d) in enumerate([('截图曝光','短暂藏板，结束后恢复原展开意图。'),('新屏幕 / 唤醒','重新确认安全区与原生状态，保留偏好。'),('退出 / 更新','等待已接受任务落盘，再正常恢复与关闭。')]):
 y=480+i*100;p.rect(56,y,1328,75,'#e8e8e2',12);p.text(80,y+44,t,17,'#333',600);p.text(320,y+44,d,17,'#555')
pages.append(p)
p=Page(12,'设计与实现，逐项有据可查','这些页面是可编辑的设计规格。原生画面、真实操作与正式发行有独立记录。')
rows=[('所有者已确认','单应用/主窗口、中性主体、三模式滑盖、连续历史、四边与永久资料。'),('本轮专业设计','44pt窄条、32pt入口、6pt间距、14pt圆角、同表面展开和显式收起。'),('继承成熟设计','0.0.1截图与歌词主体、菜单栏专属模板、自动更新及按需模块。'),('原生验证项目','真实全屏进出、点击/取消、动画关键帧、四边与每屏恢复、资料保留。'),('独立未来范围','R4调度资格、语音、其他未发行模块与下载目录自动收录。')]
for i,(t,d) in enumerate(rows):
 y=214+i*98;p.rect(56,y,1328,81,'#fff',11);p.text(80,y+34,t,17,'#222',600);p.text(356,y+34,d,15,'#555')
p.text(56,762,'可编辑源：atlas/svg/ + generate.py    ·    参数：tokens.json    ·    实际状态：docs/release/0.0.2/',15,'#555');pages.append(p)
paths=[p.finish() for p in pages]
(ROOT/'index.html').write_text('<!doctype html><meta charset="utf-8"><title>Nearpane V2.4 设计图册</title><style>body{margin:0;background:#ddd;font:16px sans-serif}img{display:block;width:min(1440px,100%);margin:24px auto;box-shadow:0 1px 12px #0002}@media print{img{width:100%;margin:0;break-after:page}}@page{size:1440px 900px;margin:0}</style>'+''.join(f'<img alt="{escape(p.title)} — design specification, not a native screenshot" src="svg/{p.n:02d}.svg">' for p in pages))
if '--pdf' in __import__('sys').argv:
 from reportlab.pdfgen import canvas
 from reportlab.lib.utils import ImageReader
 out=ROOT/'Nearpane-V2.4-Design-Atlas.pdf'
 c=canvas.Canvas(str(out),pagesize=(1440,900),pageCompression=1);c.setTitle('Nearpane V2.4 — Design Specification, not runtime evidence');c.setAuthor('Nearpane')
 with tempfile.TemporaryDirectory() as td:
  for path in paths:
   png=Path(td)/(path.stem+'.png')
   subprocess.run(['inkscape',str(path),'--export-type=png','--export-width=2160','--export-filename='+str(png)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
   c.drawImage(ImageReader(str(png)),0,0,width=1440,height=900);c.showPage()
 c.save();print(out)
print('Generated',len(paths),'editable vector pages')
