# 107 原签候选：最小真实音乐验收

状态：**执行准备；未运行 107、未形成实播 PASS。** 入口为 [`music-107-session.py`](../../../scripts/acceptance/music-107-session.py)，复用 `observe-public-music.py` 与已经编译的三个观察助手、一个物理输入助手。不改 App、不注入领域、不重新编译助手，不自动启动播放器。播放器动作由验收负责人逐步执行；源码测试、独立媒体读回与视觉结论分别记录。

## 已确认可复用的本机资源

2026-12-01 只读回查确认以下原文件仍存在，保存的四份 Swift 源 SHA-256 与当前仓库逐字一致。脚本每次运行都会核对下列二进制哈希，变化时停止；临时路径不被当作永久发行资产。

| 助手 | 授权 Mac 路径 | SHA-256 |
| --- | --- | --- |
| UI 观察 | `/private/tmp/nearpane-v001-private/final-observers-l8xwzgh3/public-000-ui` | `315d138db297879cd6a43f958d803f6f365aa4deecaf5a3721d2cfb3e7f3d857` |
| 进程身份 | 同目录 `public-000-session` | `f9d2ca1c7069eb525227a97c6575a9638dc24c9ce37cc996249d0a7fe8bc6c5a` |
| 单窗口截图 | 同目录 `capture-panel` | `67acee58b21af9c18cc7c67eb88e746996d06853553dc6474674d8b7687f3f6d` |
| 物理输入 | `/private/tmp/nearpane-v001-private/public-input-hover-6a-01/public-native-input` | `2ea9acd5dd149594b3560753a4ff2dc6417eddf91ef14c55d18fb6445d41b277` |

QQ 原签 App 为 `/private/tmp/nearpane-v002-player-probe-qq-wq_17_q2/QQMusic.app`。版本、签名、既有访客本地播放能力和正常退出事实见 [第二播放器预检](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.2/development-evidence/qq-second-player-preflight.md)。旧 `music-before.json` / `music-after.json` 及 `probe-result.json` 仍在，原预检的八项 Music 保持检查为 true；**旧状态不是这次验收的还原依据**，`begin` 必须重新读取当前状态。

## 开始条件与身份绑定

候选须已经通过既有 `public-release.py verify`、签名／公证准备及必要安装检查，由负责人正常启动。脚本要求实际包为 `0.0.2/107`、clean 完整源码 SHA、负责人提供的已冻结 Host SHA、产品 Developer ID 签名和当前活体进程身份。每步还核对 Host PID 出生时间／CDHash、实际 profile 的 `writer.lock`、active generation 和媒体 adapter 字节。

Music 当前必须是已暂停且有真实当前歌曲、当前播放列表的原状态；脚本不会为了满足条件先暂停用户音乐。QQ 必须未运行，避免接管一个已有第三方会话。原始 Music ID、歌词、封面、窗口树只存放在新建 `0700` 私有会话目录，不发布到仓库；命令标准输出只包含范围受限的状态。

从当前 checkout 执行。以下 `NP_*` 值由本次真实发行／进程／资料回执填入，不能使用旧 105 或 DEBUG 的值；源码 SHA 与 Host SHA 应取自独立已核实的冻结成品记录。

```sh
NP_MUSIC_SESSION="/private/tmp/nearpane-v002-music107-$(uuidgen)"
python3 -B scripts/acceptance/music-107-session.py begin \
  --session "$NP_MUSIC_SESSION" --app "$NP_PUBLIC_APP" --pid "$NP_HOST_PID" \
  --revision "$NP_RELEASE_REVISION" --binary-sha256 "$NP_RELEASE_HOST_SHA256" \
  --profile-root "$NP_PROFILE_ROOT" --generation "$NP_PROFILE_GENERATION"
```

`begin` 不启动或控制播放器；只保存新鲜原态，并在会话目录创建两份独占的 90 秒静音 PCM WAV：`Nearpane-Owned-107-QQ-A-90s.wav`、`Nearpane-Owned-107-QQ-B-90s.wav`。文件名提供明确测试标题，没有嵌入封面或假歌词。QQ 的无封面状态本身用于检验旧 Music 封面是否被错误沿用；本轮不引入额外音频编码或标签依赖。

## 四个入口

| 入口 | 作用与限制 |
| --- | --- |
| `begin` | 绑定原签 107 与原 Music 状态，生成两份自有本地音频。 |
| `observe` | 独立读 Music、全局 MediaRemote、当前 QQ 的定向 MediaRemote；保存 Host AX 与指定窗口 PNG。`--lyrics` 仅在真实当前源是 Music 时调用原有歌词／封面／时钟观察器。QQ 阶段不会拿暂停 Music 的歌词来源冒充 QQ 来源。 |
| `input` | 对新鲜 AX 树中唯一控件建立身份和几何绑定，默认仅 `preflight`；显式 `--perform` 才执行一次真实悬停或点击，无自动重试。Music 上只允许播放切换与全屏呈现按钮；上一／下一曲只允许 QQ，且须从本会话自有音频开始。 |
| `finish` | 只读检查原歌曲、实际播放列表、原进程、音量、随机、循环、暂停状态、位置与 QQ 正常退出。只有显式 `--restore-position` 才可在其他原态全部一致且仍暂停时恢复原位置；不重建列表、不替换歌曲、不自动播放。 |

每次 `--label` 必须唯一，所有步骤保留成功或失败的私有回执。`input` 的 0 退出码只说明助手完成了输入过程；必须接独立 `observe` 并检查业务结果。若只需观察来源退出、折叠竖条或无歌词板状态，可省略 `--lyrics`，并使用 `--source observe-only`。无 `--window` 只保存状态和 Host 窗口清单，不能计作视觉验证。

```sh
# WINDOW 必须来自当前 Host 的真实 windows 观察；全屏切换后重新确认。
python3 -B scripts/acceptance/music-107-session.py observe --session "$NP_MUSIC_SESSION" \
  --label 01-music-playing --source music --window "$NP_MUSIC_WINDOW" --lyrics

# 从刚观察到的控件执行一次真实点击；默认去掉 --perform 就只是预检。
python3 -B scripts/acceptance/music-107-session.py input --session "$NP_MUSIC_SESSION" \
  --label 02-pause-input --source music --window "$NP_MUSIC_WINDOW" \
  --action click --identifier lyric-playback-toggle --perform

python3 -B scripts/acceptance/music-107-session.py observe --session "$NP_MUSIC_SESSION" \
  --label 03-music-paused --source music --window "$NP_MUSIC_WINDOW" --lyrics
```

入口不自动让控件出现。负责人先真实悬停歌曲板，或在其 AX 标识确实可达时用 `input --action hover --identifier nearpane-lyrics-card --perform`。悬停封面被产品刻意从 AX 阅读中隐藏，**不能以 marker 是否存在证明封面显示／消失**。静止及悬停状态都要审阅真实 PNG。

## 最小操作与观察序列

| 阶段 | 真正操作 | 观察与判断 |
| --- | --- | --- |
| Music 同曲播放 | 负责人通过真实 Music／Nearpane 控件恢复已保存歌曲，确认真正开始播放。 | `observe --source music --lyrics`：歌词语义、当前行、时钟、标题与 Music 原始封面；原 Up Next 不动。 |
| 静止／悬停 | 移开鼠标，观察静止板；再真实悬停显示控制。 | 分别截图；静止无封面，悬停才显示封面和控制；文字及命中区域稳定。 |
| 暂停→seek→恢复 | 单次播放切换；负责人真实拖动“歌曲进度”滑块，再恢复。 | 各动作前后 `observe`；暂停保留，不重置歌词；seek 后 Music 真时钟对应，恢复向前推进。既有输入助手的 drag 是文件附加专用，**不拿它伪造 slider 拖动**。 |
| 全屏连续性 | 负责人进入真实原生全屏，展开、收起、再展开并退出。 | 用每个状态实际窗口号 `observe`；来源／歌曲／播放时钟连续；折叠不调用要求歌词板的 `--lyrics`。 |
| Music 暂停→QQ 播放 A | 先真实暂停 Music；正常打开精确 QQ App，只向它 Open 本会话 A/B 两个文件，不扫描、不登录。 | `observe --source qq`；系统当前源必须是该原签 QQ 活体 PID；Host 标题转为自有音频，旧 Music 歌词／封面不得残留。 |
| QQ 切歌与暂停 | 在只含自有文件的实际 QQ 播放场景中，Nearpane 上一／下一曲；之后暂停与恢复。 | `input --source qq --description '下一首' --action click --perform`；独立确认 A↔B 标题、真实 QQ 进度与播放状态；Music 始终暂停且时钟未变。无嵌入封面应呈现正常无封面或占位，不能沿用 Music 图像。 |
| QQ 正常退出 | 使用 QQ 的正常退出，或既有 `public-000-session` 对重新 inspect 的精确身份发一次 terminate。 | `observe --source observe-only`；确认 QQ 进程消失；将短暂 MediaRemote 缓存与活体来源区分，截图检查 Host 的退出／暂停保留行为。 |
| Music 恢复及收尾 | 通过实际控件恢复 Music，观察正确旧会话；最后回到原暂停状态。 | 再 `observe --source music --lyrics`；`finish --restore-position` 在全部原态匹配时恢复原位置并重新读回。 |

在负责人取得 GUI、Music 已暂停且确认没有其他 QQ 会话后，精确打开两份自有文件的入口为：

```sh
/usr/bin/open -a /private/tmp/nearpane-v002-player-probe-qq-wq_17_q2/QQMusic.app \
  "$NP_MUSIC_SESSION/Nearpane-Owned-107-QQ-A-90s.wav" \
  "$NP_MUSIC_SESSION/Nearpane-Owned-107-QQ-B-90s.wav"
```

这一步是真实应用启动／Open，不能在其他原生验收仍持有 GUI 时执行。Open 成功不证明正在播放，须随后 `observe --source qq` 并审阅 QQ 的实际本地播放范围。QQ 正常退出后再完成收尾：

```sh
python3 -B scripts/acceptance/music-107-session.py finish --session "$NP_MUSIC_SESSION" \
  --label final-restoration --restore-position
```

`RESTORATION_INCOMPLETE` 必须保留并处理实际差异；不能改回执、重建队列或强制退出把它改成通过。第三方 QQ 的正常首次使用可能写自身缓存；不声称第三方完全无资料写入。全程不向 Music 发送 next／previous、修改随机／循环／音量或重建当前播放列表，因此不以不可完整枚举的 Up Next 冒充“逐项核对通过”。

## 仍需负责人判断

负责人掌握 Mac GUI 时执行真实 slider 拖动、打开自有 QQ 文件、选择其本地播放范围、切换真实全屏和正常退出 QQ；检查歌词语义／同步、旧来源混入、封面及悬停动画、所有实际操作结果。脚本不暴露正式 Host 的内部 source-selection generation，独立 MediaRemote 当前源不是 Host 选择正确的充分证据。只有真实像素、可完成操作和独立业务读回共同满足要求，才能在正式增量验收中记录相应通过项。
