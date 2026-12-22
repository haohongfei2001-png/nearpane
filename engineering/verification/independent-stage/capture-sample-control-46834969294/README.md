# 一次性显示采样对照

[云端运行 46834969294](https://github.com/haohongfei2001-png/nearpane/actions/runs/46834969294) 在 revision `94f10a43c507deb17a17d86ea435ea873c998913`、job 143301062138 上，仅打开本控制进程自己的临时面板。没有启动 Nearpane Host、引擎、worker 或输入动作。采样与排除面板的两侧都使用 ScreenCaptureKit 的 `captureSampleBuffer`。两次独立过程读取前后完整 Space 清册。

8 对全部返回。4 次亮色标记的显示样本均得到 960/960 个标记像素，对应排除面板样本为 0。4 次暗色状态的两侧均为 0。16 个样本都有各自 PTS，缺少先前流式测量所要求的 `SCStreamFrameInfo.displayTime` 和 `.status`，8 对中均无有效的同显示 tick 证据。一次性采样用于该测量的实证结论为失败。

初始、面板出现、取得 shareable content 之后和第一对截图之前，清册均为 1/4/5/6/7/8/10/11。第一对返回后多出 12，保持至面板关闭及独立进程回读。该探针只记录 Space 号码，12 的类型和持续时长未测。这证明在没有调度产品的独立环境中，本次一次性采样操作已经伴随新增 Space，不能用它解决此前混合测量的原清册归还问题。正式混合结论继续以原完整清册和可归因呈帧为准。

[完整原件](raw-evidence.zip) 为 artifact 15581603733，2255 字节，SHA-256 为 `2b014ca5e8283c7801d83f876743221ceb7f675ffddf71c7c80db9910b8e189a`。
