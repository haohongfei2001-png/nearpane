# 歌词暂停定位、逐句跳转与完整窗口播放跟随：acf4177 签名候选

2026-12-09，使用未修改的 Developer ID 签名 Stable 0.0.9（129）工程候选，在一次性 GitHub Actions Apple Silicon 桌面与真实 Apple Music 完成验证。源码为 `acf4177d1b8826e6dd83f0e0d1a85e8d374f1ec8`。没有操作所有者 Mac 上的播放器或用户音乐库。原始各轮 receipt 的完整数据、候选和产物身份见 [music-acf4177.json](music-acf4177.json)。

## 成品与执行身份

独立未发布工程 Release 为 `474724640`，tag `nearpane-engineering-0.0.9-129-acf4177`，保持 draft/prerelease；原 f31 草稿 `473868093` 未修改。Host asset `853884804`，`Nearpane-0.0.9-129-arm64.zip`，25,829,435 字节，SHA-256 `d4ae0de4b2ab42e76235ac88ff426202c2ad6acf7387b90055afa9c327accb92`；上传后的 GitHub size/digest 与本地完整归档一致。该成品未公证，不是正式发行或更新资格证明。

复用原 `audit-008-system.yml`、`music_use.py` 和 `music_lyrics.py`；隔离分支 `audit/stable-009-lyrics-current-line` 只运行 music。原 workflow 的默认三场景行为保留。本次选择既有签名成品，不把 native-build-input 或 ad-hoc 包冒充同一签名包。

## 真实操作与结果

暂停定位与逐句跳转的最终 [run 48237767477](https://github.com/haohongfei2001-png/nearpane/actions/runs/48237767477) 的唯一 job `desktop (music)` 成功，原始回执 `COMPLETED`，五项总检查和七项歌词检查均为 true。审查了首屏、滚动后、回当前句后与右键菜单的原图，并与主窗 AX、OCR 和独立 Apple Music 读回对照。

| 操作 | 原生观测 |
| --- | --- |
| 真实曲目暂停在 50.60 秒，通过系统文件选择器导入原创 80 行 LRC，第一次打开完整歌词 | 主窗口显示 LINE 44–56，LINE 50 可见；不靠先点“回到当前句”获得首屏阳性 |
| 点击“回到当前句” | 主窗仍为 44–56，Music 为同曲 paused／50.599998474121 |
| 在主窗歌词正文派发系统 wheel | 主窗变为 LINE 53–65，LINE 50 已真正离屏；侧栏的 LINE 50 不计入主窗判定 |
| 再点“回到当前句” | 主窗恢复 LINE 44–56，Music 仍为同曲 paused／50.599998474121 |
| 右键主窗可见的 LINE 45，点原生“从这一句播放” | 原生行身份为 `lyrics-line-lrc-45-0`，菜单为 `lyrics-play-from-line`；独立 Music 读回 paused／45.0，最后读回仍为 paused／45.0 |
| 两首原创本地音频、宿主暂停／恢复、下一首／上一首 | 每个宿主传输动作实际派发，并由真实 Music 的曲目和状态确认；没有用 Music 自身 UI 兜底充当宿主成功 |

完整歌词首次 AXPress 返回错误的事实保留为 `openFullLyricsAXSuccess=false`；页面已通过其真实按钮、正文像素和主窗身份确认打开。没有重放首次操作，也没有把 AX 错误解释成页面未打开。

## 首轮 PARTIAL 与精确修正

[run 48236704739](https://github.com/haohongfei2001-png/nearpane/actions/runs/48236704739) 使用同一签名成品，首次定位、暂停不变、右键跳转和播放器传输均通过，但 `manualScrollLeavesCurrentLine=false`。三次 wheel(-6) 的主窗依次为 LINE 46–57、47–59、49–60；每次只移动约 60 px，当前句没有离开视口，不能据此确认“滚离后返回”。

隔离验收提交 `309db3313f50e8beb500fdf4287781bf07015b52` 只把滚动输入改为 -36 并记录事件投递，仍以实际主窗像素要求当前句离屏、最多三次，不放宽检查；第一次滚动即取得 LINE 53–65。应用、资产、签名、源码和其余断言均未改变。首轮失败回执完整保留。

## 证据与关闭范围

补充完整窗口独立播放场景的 [run 48240759930](https://github.com/haohongfei2001-png/nearpane/actions/runs/48240759930) 保留前述七项歌词与播放器检查阳性，但新增场景在关闭侧栏或开始播放前被验收驱动阻断：实时语义按钮为 `AXButton`、frame `[810,41,56,56]`，其中心逆向 AX 命中却返回外围 `sidebar-module-scroll`。候选 PID 和 WindowServer 窗口身份正确；过严的祖先 ID 条件拒绝派发点击。因此此轮为 `PARTIAL`／新增场景 `BLOCKED`，不证明产品无法收起或播放跟随失败。原始 artifact `16253144327`，3,082,630 字节，SHA-256 `2f619a5f674b63d90ddf9b22e4f969ae3fdd5436feb59ffeadb09c5f5b87595c`。

隔离验收 `f6680efc` 改用已识别的实时语义按钮和候选窗口身份定位，仍要求点击后歌词正文 AX 消失，并以该 profile 实际按钮包围高度证明只剩按钮板，不预设所有布局都低于 80 pt。播放截图必须在 Music 仍 playing 时、暂停前取得，避免暂停通知补刷造成假阳性。

[run 48242275356](https://github.com/haohongfei2001-png/nearpane/actions/runs/48242275356) 也未进入新增场景。导入按钮一次 AXPress 返回 -25204，原图与 AX 却确认 `open-panel / AXWindow` 已打开、真实 LRC 可见；原验收仅认 `AXSheet`，错误阻断了导入后的流程。该轮保持 PARTIAL，不将实际打开的选择器说成产品没有响应。artifact `16255600855`，1,903,641 字节，SHA-256 `2bac5c5ac76c5808e15be7f0bb115cf36585efe7cb8a6a818c96bfe459506fd9`。验收提交 `cdab6cdd` 只接受已观察到的原生 `open-panel` 表示并保存 AX 返回，不重放导入动作。

## 完整窗口独立播放：新增真实路径通过

[run 48242837066](https://github.com/haohongfei2001-png/nearpane/actions/runs/48242837066)，job `148093916471`，同一未修改签名候选，最终 `COMPLETED`。五项总检查、八项歌词检查及六项完整窗口专项检查全部为 true。完整 raw 已追加同一 JSON；复核了播放前和播放中的两张原图。

| 直接观测 | 实际结果 |
| --- | --- |
| 在完整歌词页暂停于 45 秒并点击回当前句，然后对侧栏音乐按钮派发一次真实 HID 点击 | 歌词 card 的 AX 节点消失；同一侧栏窗口从 `[778,35,240,268]` 收敛至 `[778,35,240,68]`。本 profile 两个按钮的实际内容高 56 pt；结论来自本次几何和正文卸载，不以 68／80 pt 作为其他布局门槛 |
| 侧栏只留按钮板，主窗仍保持完整歌词 | 播放前主窗 OCR 为 LINE 39–51，当前 LINE 45 可见 |
| 对真实 Apple Music 发 play 作为独立刺激 | 同一原创曲目 `NP-B-7ca186` 从 playing／45.14400100708 递进到 playing／61.471000671387；不将 Music.play 计为宿主播放按钮成功 |
| 16 秒后、暂停前截取完整歌词主窗 | 主窗实际显示 LINE 55–67，LINE 61 高亮且居中；新视口已完全越过起始视口。此时歌词 card 仍不存在，侧栏仍为按钮板 |
| OCR 和窗口读回完成后再读播放器并清理 | Music 仍 playing／67.954002380371；随后主动暂停为 paused／67.968002319336，并恢复侧栏正文。没有靠暂停通知补刷得到播放跟随阳性 |

最终 artifact [16254952263](https://github.com/haohongfei2001-png/nearpane/actions/runs/48242837066/artifacts/16254952263)，3,469,593 字节，SHA-256 `e3bd8c3957e4dba3d419ba52195737f7b0dcde229f55636c43654f7246a8d394`，下载后完整摘要与 GitHub 一致。该轮关闭 `NP-LYRICS-FULL-WINDOW-001` 的“主窗可见、侧栏正文卸载后停止逐行跟随”根因范围；此前三次未达到对应前置的记录仍保留，不重写历史为通过。

最终 [artifact 16253860272](https://github.com/haohongfei2001-png/nearpane/actions/runs/48237767477/artifacts/16253860272) 为 2,947,236 字节，SHA-256 `e254d0f9747854da4ab0b61a1df468a0d7f7fc61208a08d20c6692c4579baca4`。首轮 artifact `16251879122` 为 3,274,020 字节，SHA-256 `713fb6ade92430c49262e128aaa8582feedf45b2d01361449e5f49f67c64f9d4`。

这组证据关闭 `NP-LYRICS-CURRENT-LINE-001` 的首次暂停定位与显式返回根因，以及 `NP-LYRICS-LINE-SEEK-001` 的正文原生菜单和真实跳转根因。暂停时选择该菜单保持暂停，与生产 seek 行为一致。

完整窗口独立播放由第五轮单独证明，不倒填为前两轮已经覆盖。整机睡眠／唤醒、其他播放器、所有设备外观及正式发行资格不由本记录推断。`acf4177` 至 `64d8eb38` 的 LyricTile 和 HostLyrics 源码无差异，相关音乐修复证据可按未变实现继承。
