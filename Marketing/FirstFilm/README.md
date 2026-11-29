# Nearpane · V6 中文横版产品预览片

当前交付为32.167秒、16:9、30fps的中文横版。提供3840×2160和1920×1080两种MP4、7.5秒核心片段、4K封面、六张关键帧，以及完整可重渲染工程。

V6完全取消解说，保留Josh Woodward真实歌曲《Good To Go》的人声与器乐。歌曲连续播放，介绍语以简短中文大字呈现。播放器兼容性以Apple Music、QQ音乐、网易云音乐、Spotify的正式图标和名称集中展示；Spotify明确标“测试中”。

## 当前成片

- 开场以真实专辑封面和原生歌词控制区进入，随后拉回实际桌面。
- 实际Preview窗口中的阅读、滚动与歌词并存；阅读宽景被压缩，主视觉回到歌词变化。
- 使用真实悬停发生前后的连续原生画面；未选入暂停片段，保持歌曲连续。
- Riftlet展示真实区域截图和托盘接收：空态一行76pt，有图两行144pt，宽度均为280pt，不拉伸图标。
- 品牌收尾使用真实播放中的两张卡片，Nearpane是唯一主产品名称；不声称需要另下载LyricTile。

## 重渲染

完整ZIP含全部使用到的源影片、原曲、封面、字体、官方图标与原生证据。Git中的同一目录仅保存轻量源码、配置和证据索引，大媒体见docs/DELIVERY-INDEX.json。

```bash
python src/build_audio_v6.py config/film-zh-v6.json
python src/render_film_v6.py config/film-zh-v6.json --out out/Nearpane-ZH-v6-4K.mp4 --width 3840 --height 2160 --resume
python src/render_film_v6.py config/film-zh-v6.json --out out/Nearpane-ZH-v6-1080p.mp4 --width 1920 --height 1080 --resume
python src/export_core_v6.py out/Nearpane-ZH-v6-1080p.mp4 out/Nearpane-v6-core-proof-1080p.mp4
```

Python依赖见requirements.txt，系统需有FFmpeg/FFprobe及libx264。无需语音模型、语音服务或新的生成式素材。帧数固定965；原生VFR按原始PTS转换为30fps后再选取。每段缓存包含实际素材摘要。

## 事实边界

原生基线为825af38cbe7f7dab2155d7f3aaae5518fc1e85c6；捕获提交为3d1aaaf3e6c3422f2898f61e9ad29b2464a37a86。取材使用真实原生产品视图，以及明确记录的未发行专辑图描述符解包修复。

本次管理页拖拽没有成功换位，AI草稿附加也未取得成功素材；成片只展示真实双卡与截图接收，不以动画补造这两项操作。原曲歌词通过核对后的LRC实际导入，不将本片当作任意歌曲在线自动匹配的证明。

官网release.json处于HOLD、下载为空，因此片尾为nearpane.com和“访问官网 · 产品预览”。统一消费发行及首装模块策略仍需产品发行链验证。

## 来源、规范与验收

- docs/ACCEPTANCE.md：本版交付结论及实际核验范围。
- docs/HOLDSNOW-FILM-LANGUAGE.md：可复用视觉、镜头、声音与品牌规则。
- docs/NATIVE-EVIDENCE-V6.json：真实原生录制、成功功能和明确缺口。
- docs/NATIVE-AUDIO-ALIGNMENT-*.json：独立系统音轨与原曲时钟对齐。
- docs/MINIMAL-PRODUCT-FOLLOWUP.md：最小产品后续事项。
- licenses/PUBLISHING_CREDITS.txt：发布时随附的音乐、歌词、封面及字体署名。
- licenses/RIGHTS_LEDGER.json与ICON-SOURCES.json：授权来源和官方图标记录。

历史制作保留在既有提交和旧分支中，本目录只维护当前工程。V5历史提交：1417dcd0c29f787b25dd5777670de85bec02652e。
