# V6 重渲染

环境：Python3.11或更新、FFmpeg/FFprobe（libx264、fps、perspective、loudnorm），Python依赖见requirements.txt。完整制作包提供全部使用到的原生录像、歌曲、字体、文稿与官方图标。Git仅保留轻量源码与资产索引。

## 入口

```bash
python src/build_audio_v6.py config/film-zh-v6.json
python src/render_film_v6.py config/film-zh-v6.json --out out/Nearpane-ZH-v6-4K.mp4 --width 3840 --height 2160 --resume
python src/render_film_v6.py config/film-zh-v6.json --out out/Nearpane-ZH-v6-1080p.mp4 --width 1920 --height 1080 --resume
```

音轨只有歌曲，无旁白或合成语音依赖。音乐段落和实际暂停以配置中的source-clock片段定义；没有隐藏的自动音乐下压。片尾实际卡片继续播放，编辑层只做品牌、官网与完整原始卡片的等比例摄影呈现。

原生可变帧率先从原始PTS起点转为30fps，再按帧选取。不可先seek后丢弃静止帧期间的时间。相机仅作矩形等比例裁取；perspective滤镜在这里不扭曲界面。输出显式指定有限范围BT.709的H.264及48kHz双声道AAC。

每段渲染缓存包含时间线、尺寸、渲染器源码摘要和实际素材SHA-256。更改素材或源码会自动失效；无须删掉其他已完成素材。

完整最终验收见docs/ACCEPTANCE.md；原始拍摄条件与来源见docs/NATIVE-EVIDENCE-V6.json；玩家适配范围见docs/PLAYER-COMPATIBILITY.json。
