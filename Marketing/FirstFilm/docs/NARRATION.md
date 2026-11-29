# V5 声音工程

主片只有一句片尾解说：“让音乐，留在手边。”。使用V4已生成的Kokoro普通话女声通用预设zf_001，原速、无音高变换、无真实人物克隆。原始与处理后WAV、固定模型版本及授权记录均保留。

本版不重新生成这句声音；主要改动是歌曲区间和片尾位置。歌曲采用完整原曲中的更早连续段落，避开上一版末段自然衰减造成的空白。音乐只做全段静态响度处理与一次末端淡出，旁白不会压低歌曲或改变音乐时间线。

## 可修改文件

- `config/film-zh-v5.json`：原曲开始位置、影片长度、片尾旁白位置与单次末端淡出。
- `assets/audio/narration/raw/closing.wav`：原始24kHz合成输出。
- `assets/audio/narration/processed/closing.wav`：48kHz成品短句，边缘留白修整、65Hz高通、静态-20LUFS。
- `assets/audio/v5/music-stem.wav`：连续歌曲分轨。
- `assets/audio/v5/dialogue-stem.wav`：片尾旁白分轨。
- `assets/audio/v5/nearpane-v5-master.wav`：合成母带。
- `assets/audio/v5/mix-receipt.json`：处理与测量回执。

生成或修改混音：

```bash
python src/build_audio_v5.py config/film-zh-v5.json
```

渲染无解说版时直接使用music-stem，不改变画面和音乐。

## 核验范围

自动检查字词、源音轨连续性、响度、峰值和音画时钟；自动转写的错误或重复幻觉不视为歌曲内容证据。模型的主观听感和“像真人”的程度不能由响度或转写分数认证。

模型版本、许可和原始生成回执见licenses与raw目录。当前工程无需下载模型即可重混音和重渲染。若需要重新生成短句，可使用附带的synthesize_voice_v4.py及download_voice_v4.py；文件名保留其原始生成版本，避免混淆来源。
