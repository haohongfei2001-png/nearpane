# v4声音制作

## 决策

上一版Uncle_Fu男声被用户指出苍老、怪异；六次音乐下压也破坏了歌曲的连续感。v4完全移除这一音轨，使用常规中文女声zf_001，减少到片尾一句。

当前文字：**让音乐，留在手边。**

当前落点：**36.05—38.010秒**。其余时间无中文旁白。歌曲的音量曲线沿用无旁白母带，不因这句话改变；没有sidechain ducking。

## 可复现生成

使用hexgrad/Kokoro-82M-v1.1-zh，固定revision为01e7505bd6a7a2ac4975463114c3a7650a9f7218。模型和运行时按Apache-2.0发布，官方模型卡及下载哈希随包保存。选用现成普通话女声预设zf_001，没有第三方参考录音或人物克隆。

运行时为CPU PyTorch2.8.0、kokoro0.9.4、misaki0.9.4；完整实际依赖锁定在requirements-voice.lock.txt。

```bash
python -m venv .venv-voice
.venv-voice/bin/pip install torch==2.8.0 --index-url https://download.pytorch.org/whl/cpu
.venv-voice/bin/pip install -r requirements-voice.lock.txt
python src/download_voice_v4.py /path/to/voice-weights
.venv-voice/bin/python src/synthesize_voice_v4.py --weights /path/to/voice-weights
python src/build_audio_v4.py
```

先单独完成CPU版PyTorch安装，再安装其余锁定依赖，避免解析为不需要的GPU运行时。推理前关闭遥测，以本地权重离线合成。

## 声音处理

原始24kHz单声道PCM保存于assets/audio/narration/raw。只裁两端空白、保留140ms边界余量，作65Hz高通及静态响度处理；5ms边缘斜坡避免点击声。不压低音高、不变速、不使用营造年长声线的效果，也不添加气声或夸张表演。

人声目标-20LUFS，放到48kHz双声道时间线上；直接与原歌曲母带相加，不使用整轨动态处理。片尾人声约1.96秒，后面保留近1秒画面停留。

实际WAV、生成参数、处理结果、人声分轨、原歌母带、最终混音和字幕均随制作包保存。模型权重不进入Git或制作包。

## 核验

原始语音与混音后语音分别用独立Whisper模型识别，没有把预期文字作为提示。识别均对应“让音乐留在手边”，只有标点和简繁差异。音乐母带与最终PCM在旁白前逐样本一致；全片不出现旁白触发的音量压低。

这些是内容与技术核对，不等于真人主观试听。完整技术验收见FINAL-VIDEO-QA.json，逐项混音记录见assets/audio/narration/mix-receipt.json。
