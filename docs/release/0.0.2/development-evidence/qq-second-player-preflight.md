# QQ 真实第二播放器：隔离准备与本地播放预检

日期：2026-12-01（以下时间为 UTC）。状态：**`PREFLIGHT_COMPLETED`，仅证明第二播放器可用于后续真实验收。**

本记录不构成 Nearpane 0.0.2（107）的音乐验收通过，也不改变候选或正式发行资格。预检期间既有 Nearpane 0.0.1（105）继续运行；没有向它发送命令、改写其资料或将其自然观察到的媒体变化计作 107 结果。没有使用伪播放器、合成 Now Playing 发布或 Host 领域注入。

## 1. 官方来源与原签身份

从 [QQ 音乐官方下载元数据](https://y.qq.com/download/download.js) 当次返回的 **ID=2、Ftype=2、Ftitle=Mac** 条目取得 11.11.1 下载入口。实际通过该条目的腾讯 `c.y.qq.com/cgi-bin/file_redirect.fcg` 链接下载；响应最终来自 `dldir.y.qq.com`，HTTP 200，内容类型为 `application/x-apple-diskimage`。临时下载签名参数留存在本机原始收据，不作为仓库中的长期下载地址。

当次下载对象路径为 `ecosfile/music_clntupate/mac/other/mwejkbzw-5e214dcd248f1b2e.dmg`。官方下载元数据 SHA-256 为 `1297ecc3557da579488247a7b66bc5d10ab5e16fa85f0888a73013dbb949b3e0`。

| 检查项 | 实际结果 |
| --- | --- |
| 应用 | QQMusic 11.11.1，构建 73285 |
| Bundle ID | `com.tencent.QQMusicMac` |
| 架构 | `x86_64`、`arm64` |
| 签名主体 | `Developer ID Application: Tencent Technology (Shanghai) Company Limited (FN2V63AD2J)` |
| TeamIdentifier | `FN2V63AD2J` |
| 实际 CDHash | `b950b0c7ce3dc19f39d846723426bcd5c55fb813` |
| DMG 大小 | 102,777,407 bytes |
| DMG SHA-256 | `cd77d79a27bc93d5b068f838d69997635f21c412052ebd57e27cc618f4053c0f` |
| 主可执行文件 SHA-256 | `97272401f6961929c3c206119008d662386404e636bac532fef4138fe273e9e8` |
| Info.plist SHA-256 | `ea7a50ccc3263d81d5ef5dcafd3529d6cc40edf23f3d6b02e936f73e0e10afa5` |
| 原签验证 | `codesign --verify --deep --strict` 退出码 0 |
| Gatekeeper | 退出码 0，`accepted`，`source=Notarized Developer ID` |

DMG 以只读、不开 Finder 的方式附加；只复制原始 `.app` 到本次私有临时目录，然后分离本次磁盘映像。复制后的主可执行文件与 Info.plist 哈希和映像原文件一致。没有重新签名，没有写入全局 `/Applications`，没有更改 Gatekeeper 或 TCC。准备阶段于 12:37:58 完成；`preparation.json` 中的 `PREPARED_NOT_LAUNCHED` 是该阶段的历史状态，之后的实际启动由独立预检收据记录。

## 2. 真实本地播放事实

先只读保存正在运行的 Music 状态，再生成本次独占的 90 秒 PCM WAV：44,100 Hz、16 bit、单声道、静音采样。文件有真实音频流，不模拟系统媒体状态。

| 音频检查项 | 实际结果 |
| --- | --- |
| 文件名 | `Nearpane-Owned-QQ-Source-B-90s.wav` |
| 大小 | 7,938,044 bytes |
| SHA-256 | `28e146dd2adc2340e43a2875b21c5153eb984093144e169e08328530f3b23f72` |
| 打开动作 | 12:43:09，经 Launch Services 对精确 QQ `.app` 执行 Open，仅传入该文件，退出码 0 |
| 实际 QQ 进程 | PID 92292；运行时 Bundle ID、可执行文件及原签 CDHash 与上述应用一致 |

实际 QQ 窗口 132575 的专属截图已在 Mac 上保存并完成视觉审阅：左上显示“点击登录”，左侧显示“本地 ·1”，底部显示本次专用音频标题、绿色暂停按钮及 `01:03 / 01:30`。因此，在本次观察到的客户端和环境中，访客状态能够直接播放这一个本地文件，没有登录阻断。没有点击登录、选择扫描音乐资料或打开用户其他文件。应用首次运行可能写入其自身正常状态；本记录不声称第三方应用完全不产生本地缓存或偏好。

实际 MediaRemote 全局与 `--bundle-id=com.tencent.QQMusicMac` 定向读取一致返回：

| 字段 | 实际值 |
| --- | --- |
| `bundleIdentifier` | `com.tencent.QQMusicMac` |
| `processIdentifier` | `92292` |
| `playing` / `playbackRate` | `true` / `1` |
| `durationMicros` | `90000000` |
| 首次 `elapsedTimeMicros` | `57000000` |
| `title` | `Nearpane-Owned-QQ-Source-B-90s`，本次专用文件名 |

后续读取出现更新的 0 秒时间锚点，实际单文件继续循环。这里只证明真实播放器正在播放且取得当前系统媒体来源；不把跨循环采样写成严格单调的进度验证，不据此宣称暂停、跳转或上一曲／下一曲已经通过。

MediaRemote 读取调用了既有开发包内的真实 adapter 的只读 `get --micros --allow-missing-title --no-artwork`，没有执行 `send` 或 `seek`。该读取不是由候选 107 Host 发出，因此也不能证明 107 的来源选择、界面或控制路由。

## 3. 正常退出与 Music 字段保持

QQ 完成预检后只收到一次带 PID、进程出生时间、Bundle ID、规范化应用路径及 live CDHash 检查的正常退出请求；请求被接受，随后确认进程退出。没有重复退出请求或强制终止。

前后只读核对结果如下。原始歌曲与播放列表 ID 仅保留在 Mac 私有证据中，本记录不发布这些值、歌曲名、歌词或 Music 封面。

| Music 字段 | 结果 |
| --- | --- |
| 播放状态 | 原暂停状态保持 |
| 当前歌曲持久 ID | 一致 |
| **实际当前播放列表**持久 ID | 一致，没有用音乐资料库替代当前列表 |
| 音量 | 一致 |
| 随机播放、循环模式 | 一致 |
| 当前曲目时长 | 一致 |
| 播放位置 | 前后差不超过 0.2 秒 |

没有发送任何 Music 播放、暂停、跳转或音量命令，因此未通过重新构造播放队列来“恢复”状态。原始“接下来播放”队列没有枚举，不能声称逐项核对了队列。收尾收据于 **12:48:33** 记录 `qqProcessExited=true` 及全部上述保持检查为 `true`；静态截图于 **12:53:19** 完成视觉审阅。此前回执延迟来自远程工具结果和图片传输；落盘证据确认正常退出完成。

## 4. 精确 Mac 证据与复用入口

以下为授权 Mac 上的本次私有路径；仓库仅保存此脱敏文字记录，不复制原始截图或个人 Music 状态。临时路径不是公开发行资产，也没有永久保存保证。

**目录：** `/private/tmp/nearpane-v002-player-probe-qq-wq_17_q2`

| 用途 | 相对于上述目录的文件 |
| --- | --- |
| 原始官方包及应用 | `QQMusic-official-Mac.dmg`、`QQMusic.app` |
| 来源、原签和准备阶段收据 | `preparation.json`、`image-readonly.json` |
| 真实专用音频 | `Nearpane-Owned-QQ-Source-B-90s.wav`、`owned-audio.json` |
| 打开动作与实际进程身份 | `open-owned-audio.json`、`qq-session.json` |
| 实际窗口清单 | `qq-windows-01.json` |
| QQ 窗口专属截图 | `qq-window-01.png`，2,236,446 bytes，SHA-256 `c9cce64e3c1bca536c3c36eb1bccda148c9f1d4cb3d7c5312f803d606ebe80e2` |
| 真实系统媒体数据 | `mediaremote-01-global.json`、`mediaremote-01-qq.json`、`mediaremote-02-global.json`、`mediaremote-03-global.json` |
| 正常退出 | `qq-normal-quit.json` |
| Music 前后只读保存 | `music-before.json`、`music-after.json`，不纳入仓库 |
| 预检结论 | `probe-result.json`、`probe-summary.md` |

实际运行时 Foundation 返回的应用路径为 `/tmp/nearpane-v002-player-probe-qq-wq_17_q2/QQMusic.app`，与上述 `/private/tmp` 路径指向同一应用。之后重开必须重新读取真实 PID、进程出生时间及签名身份，不能复用本次 PID 92292 或旧进程绑定。

本次只读 MediaRemote adapter 的精确位置：

`/private/tmp/nearpane-v002-debug.bc0bd5b5.HwY8WZ/Nearpane.app/Contents/Resources/MediaRemote`

正常退出与进程检查 helper 位于：

`/private/tmp/nearpane-v001-private/final-observers-l8xwzgh3/public-000-session`

该 helper 的既有编译来源已核对；SHA-256 为 `f9d2ca1c7069eb525227a97c6575a9638dc24c9ce37cc996249d0a7fe8bc6c5a`。路径包含旧发行工作目录，不赋予它所观察应用的版本资格。

## 5. 仍须由真实 107 完成的最小验收

候选 107 必须独立满足源码、成品签名、实际进程、资料根目录及写入租约的身份门禁。使用现有 `observe-public-music.py` 时显式指定 `--version 0.0.2 --build 107` 和实际成品 revision；不得以 105 参数或开发夹具代替。

1. 先保存实际 Music 上下文。在真实 107 上观察 Music 正在播放与暂停保留；通过真实界面执行暂停／恢复、进度跳转和切曲，核对控制结果与音乐板画面。
2. Music 保持暂停时，重新启动上述原签 QQ 并打开同一专用 WAV；核对 107 切换至实际 QQ 来源，旧 Music 的歌词、封面及迟到异步结果不混入新会话。静默 WAV 只能验证来源与无歌词状态，不能验证另一首有歌词曲目的匹配准确性。
3. 通过 Nearpane 原生控件验证控制作用于实际当前 QQ，保留操作、系统媒体数据和可见状态证据；不要仅凭 AX 标识或 adapter 单独读取判定控制成功。
4. 在普通桌面、真实原生全屏展开及收起之间切换，核对同一音乐领域、播放位置与来源保持；同时验证非悬停隐藏封面及悬停控制时显示封面。
5. 正常退出本次 QQ，观察 107 的当前来源退出处理，再通过真实 Music 操作恢复播放，核对旧暂停会话恢复及最终用户上下文保持。退出后的短暂系统缓存不能被误写成活跃播放器。

上述步骤仍需独立的真实候选 107 证据。**本预检的发行计数为 0 个 107 PASS；它仅移除了“没有可用真实第二播放器”的准备阻碍。**
