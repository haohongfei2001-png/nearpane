# 完整歌词导航行：文字、留白、箭头三点原生点击

2026-12-09，`NP-LYRICS-ROW-HIT-001` 的实际共享 `HostLyricsManagementView` 完成三点 WindowServer 输入验证，**3/3 均进入完整歌词页**。每次有对应 `NSWindow.mouseDown`、恰好一次管理页面请求及实际渲染歌词读回。见 [紧凑 JSON 回执](lyrics-row-hit-native.json)。

## 构建与范围

独立 app 链接现成 Debug `NearpaneUI` 及其实际依赖，排除了 Host 入口对象；未修改生产源码、行命中范围或回调实现。fixture 使用 `HostLyrics(verificationOnly: true)` 安装合成 paused snapshot 与三行歌词，`ownsPlaybackSession=false` 始终成立。

这轮源树为 `c909f825bc9879b626ab2f9fb79da266613cd871`。`HostLyrics.swift` 的 Git blob 为 `bbb96d6f1dc430f23a8b3e8a76230874e428f059`，与此前 cb6 版本一致；源码、链接对象和 fixture 可执行文件的 SHA-256 均写入回执。没有为测试改写 `model.show`、导航行 action 或 `contentShape`。

## 实际点击

读取生产导航行 `nearpane-lyrics-full` 的真实 AX rect 为 `[98, 646, 684, 14]`，随后向该行不同位置发送真实指针按下／松开。测试行没有使用 AXPress 或直接模型调用。

| 位置 | Quartz 屏幕坐标 | 同一原生窗口中的 mouseDown 序列 | 管理请求累计 | 页面 |
|---|---|---:|---:|---|
| 左端文字 | `(110, 653)` | 1 | 1 | `fullLyrics` |
| 中部弹性留白 | `(440, 653)` | 3 | 2 | `fullLyrics` |
| 右端箭头 | `(778, 653)` | 5 | 3 | `fullLyrics` |

三次的窗口号均为 **21717**，系统事件坐标与目标点一致。每次进入后，独立 AX 读取都实际出现「第一行合成歌词」「第二行合成歌词」「第三行合成歌词」。两次返回使用 fixture 的普通返回按钮，故 mouseDown 序列为 1／3／5；返回动作没有代替被测导航行的点击。

完成后 app 正常退出，进程不再存在。此结果直接验证共享 view 的整行命中几何及其导航回调；播放状态与歌词为合成资料，不能表述成 Developer ID 签名 Host 加真实 Apple Music 的完整会话验收，也不扩大此前已有的真实音乐播放／歌词证据范围。
