# V5 重渲染

完整制作包包含原始屏幕录像、歌曲、专辑封面、字体、原创文稿和声音分轨。Git目录仅保存当前源码、配置、授权记录及资产清单，大媒体从制作包恢复到相同相对路径。

## 环境

Python3.11或更新；FFmpeg/FFprobe需要libx264、fps、perspective、loudnorm。Python依赖见requirements.txt。

## 制作入口

```bash
python src/build_audio_v5.py config/film-zh-v5.json
python src/render_film_v5.py config/film-zh-v5.json --out out/Nearpane-ZH-v5-4K.mp4 --width 3840 --height 2160 --resume
python src/render_film_v5.py config/film-zh-v5.json --out out/Nearpane-ZH-v5-1080p.mp4 --width 1920 --height 1080 --resume
python src/render_film_v5.py config/film-zh-v5.json --out out/Nearpane-ZH-v5-Music-Only-1080p.mp4 --width 1920 --height 1080 --resume --music-only
```

若只需要1080p分发件，可由4K最终母版直接缩小，以保持相同剪辑。

最终H.264流与MP4均显式标记有限范围BT.709。`finalize_metadata_v5.py`可对已渲染文件补齐这些色彩标记，复制现有画面和声音数据而不重编码。当前交付文件已完成此步骤并重新完整解码检查。

## 摄影与时间规则

`render_camera_v5.py`使用原始录屏的PTS从起点先转为30fps，再按帧选取内容。不能先seek后重建起点，否则原生可变帧率中的静止时段可能被压缩。

摄影推拉采用矩形四角一致的等比例变换，perspective滤镜仅作为连续亚像素裁取工具；不产生倾斜、透视或软件界面变形。歌词、专辑图、控制、指针和截图展开均来自原画面。文案叠加与品牌版式属于明确的宣传片编辑层。

`align_native_audio_v5.py`用于匹配每段原生系统音轨与完整原曲。它保留音轨相对首视频帧的延迟，独立匹配多个窗口，检出seek或声音中断。此结果确定时间线；播放器命令的请求值不能代替实际发生值。

## 工作文稿

`create_reading_document_v5.py`生成原创中文三页活动计划，供Preview真实阅读与截图使用。字体子集保留原字形编号，嵌入后逐页渲染检查；不要用重叠字或截图模拟文稿正文。

## 版本管理

当前工程对应中文横版V5。旧版媒体不是本版有效源时，留在旧制作包或固定历史提交中，不并列放入当前Git目录。每个最终文件的SHA-256、画布、时长、帧数和来源写入交付清单与验收记录。
