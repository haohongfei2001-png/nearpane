# Nearpane 中文横版 · v4 声音修订

39秒，16:9，4K及1080p，30fps。当前版针对“旁白显老且怪异、不断打断歌声”的反馈重新制作声音。

## 当前声音

- 全部移除上一版的六句男声解说。
- 使用标准普通话女声通用预设，正常速度；片尾只说“让音乐，留在手边。”。
- 声音落在36.05—38.010秒。前36.05秒没有旁白，整首节选连续播放。
- 音乐保持原39秒母带，不作旁白压低、门限切断或反复淡入淡出。PCM逐样本比较显示旁白前与音乐母带完全一致。
- 中段仍由大字文案配合真实界面解释功能。

## 产品画面

画面直接继承经过核对的v3。成片替换音轨时复制原视频流；新旧视频数据包哈希一致。Riftlet空态76pt一行、实际截图进入后144pt两行；两个入口图标比例不变。歌词卡位置、专辑封面、Music与QQ音乐真实录屏、窗口切换和悬停控制均保留。

实际展示的歌曲为Josh Woodward的《Good To Go》，使用原专辑封面和已校对的LRC。统一Nearpane公开安装包和首装预设尚未作为发行完成项核验，片尾沿用nearpane.com及产品预览提示。

## 编辑与重渲染

`config/approved-edit.json`是完整镜头时间线；`config/narration-zh.json`只含当前片尾语音。已生成WAV随包保留，重新混音或渲染无需下载语音模型。

从本目录运行：

```bash
python src/build_audio_v4.py
python src/render_edit.py config/approved-edit.json --out out/Nearpane-ZH-v4-4K.mp4 --width 3840 --height 2160 --lang zh --crf 18
python src/render_edit.py config/approved-edit.json --out out/Nearpane-ZH-v4-1080p.mp4 --width 1920 --height 1080 --lang zh --crf 18
```

如果已有v3定版MP4，只换声音、保留每一帧原编码：

```bash
python src/remux_audio_v4.py /path/to/Nearpane-ZH-v3-4K.mp4 out/Nearpane-ZH-v4-4K.mp4
python src/remux_audio_v4.py /path/to/Nearpane-ZH-v3-1080p.mp4 out/Nearpane-ZH-v4-Music-Only-1080p.mp4 --music-only
```

所有原始macOS录屏、真实截图、歌曲、封面、字体和已合成视觉素材均在assets中。基础依赖见requirements.txt，声音再生成方法见docs/NARRATION.md。授权和发布署名在licenses中。

## 验收边界

本次核对实际音频字词、音乐连续性、混音峰值、成片解码和视频流一致性。没有把自动识别当作人的主观听审；新声线的听感可直接从交付MP4或8秒声音样段判断。

英文及竖版未在本轮更新。Git只保存源码和轻量记录，大媒体保存在独立制作包；不修改产品主源码分支。
