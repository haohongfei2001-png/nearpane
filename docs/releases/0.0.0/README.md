# Nearpane 0.0.0 首次公开发行

**发行裁决：HOLD。最近完成实测的是历史 build 100 / 88d623b：Developer ID 签名和源码测试通过，真实首次资料创建、部分音乐控制及 Riftlet 下载启用已有结果；“下一首”、后续控制前读失败、未归因的进程消失及其余发行门禁尚未闭环。下一候选确定为 0.0.0 build 101，尚未构建或公开；正式 App/DMG 下载未开放。**

更新于 2026-11-29。官网展示、发行状态与帮助已经上线；公众目前只能取得 Riftlet 纯资源预发布。应用工作继续在短期分支 release/0.0.0-public-20261129、草稿 [PR #27](https://github.com/haohongfei2001-png/nearpane/pull/27)；main 是唯一永久开发主线。88d 已保留 main 6a3a7ec 的 V2.2 和并行修复。C bridge 缓存、原生菜单验收入口、ScreenCaptureKit 与主窗口边界修正已提交（fd0bce0e / c2715c82）；Riftlet v1.0.12 的源锁与适配核对已完成；新资源目的地为 nearpane-modules-0.0.0-101，**源码 SHA、实际成品和新验收均待登记，不能预填成功**。

**所有者收敛决定（2026-11-29）：** build 100 的两个候选 edd0d0c 与 88d623b 停止作为独立产品或交付版本；它们的代码已包含于当前 build 101 发行线。唯一目标为 Nearpane 0.0.0（101），宿主与官方模块统一使用 build 101；已发布的 build 100 资源字节保留历史不可变性，不再作为 101 资源。旧本机 App 与旧用户可见 DMG 已删除，资料和权限身份保持。禁止在本轮重复并行发行，新的非发行关键功能移出发行线。已存在的预装音乐在宿主更新后从新 App 离线恢复，已删除音乐不复活；旧截图模块须从新资源标签重新安装，保留截图资料。官网继续 HOLD，直到真实发行门禁满足。

执行入口：[具体剩余操作](CODEX_REMAINDER.md) · [正式发行工程与不变门禁](../../release/0.0.0/ENGINEERING.md)。

## 已受测 build 100 身份与下一目标

| 项目 | 实际登记 |
| --- | --- |
| 受测产品源码 | 88d623b0176aa87e29d0d401d295e7b12362fe95 |
| App 身份 | Nearpane 0.0.0 / build 100 / com.holdsnow.nearpane.alpha |
| 实际可执行文件 SHA-256 | 85f3528a6124d18e9ff2fecb47d6d2c1fe3f48eecff1fc44cf9645121fbc035b |
| 受测输出目录 | /private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-100-88d623b |
| 本地未公证 DMG | Nearpane-0.0.0-100-arm64-unnotarized.dmg；28,561,797 字节；SHA-256 ca5ca8697bd1e2ba9a7a6df355b1bd522a032b78820b0d9a56f5e94cf8ab1b1a |
| 签名 / 公证 / Gatekeeper | Developer ID 与嵌套代码验证通过；未公证、无附票；实际 App/DMG Gatekeeper 均以 Unnotarized Developer ID 拒绝 |
| 身份依据 | [包装登记](../../verification/public-release-0.0.0/native/2026-11-29/package-verification-88d623b-pre-notary.json)、[独立回读](../../verification/public-release-0.0.0/native/2026-11-29/native-package-readback-88d623b-pre-notary.json) |
| 下一冻结目标 | Nearpane 0.0.0 build 101 / nearpane-modules-0.0.0-101；尚未构建、公开或完成下载验收 |

这些是未公开工程产物。9e 的旧公证、其他源码的测试和后续证据提交均不改变本表的受测身份。

## 88d 已观察的结果与失败

| 范围 | 结论及证据边界 |
| --- | --- |
| 本机源码与离屏夹具 | [源码收据](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-88d623b.json)：Mac 27 / arm64 / SDK 26.5；全量 **1,132 项 / 179 套件，40.951 秒**，针对性 **72 项 / 8 套件，1.316 秒**，均 PASS。不是业务或安装包验收。 |
| GitHub CI | [CI 收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-88d623b.json)：原 88d 两 run 被文档提交替换而 CANCELLED。接替的 5c 仅改两份文档，其余 5,782 个 tracked records 与 88d 相同。Public SUCCESS，1,132/179、48.271 秒；QuickNotes 源码 1,132/179、53.803 秒通过，但整个 run **FAIL**：原生验收仍查旧 system 按钮，当前菜单第四槽是 defaultMode。该单行入口修正待新源码 CI，原失败不改写；CI 包为 ad-hoc 工程包。 |
| 正常首次启动 | [Phase 4 early](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-early.json)：只含 Downloads、未预建 Library/Application Support 的新 home 经普通 open 正常创建资料目录并进入主窗口。音乐板预装启用，Riftlet 初始只有下载入口。**通过限定的新资料初始化路径；不是干净 OS/TCC 或正常退出验收。** |
| 悬停、播放、暂停、恢复 | 同一 early 收据记录真实鼠标 move 后显控；板上播放后 Music 实际为 playing 60.894/81.972 秒；暂停后两次为 paused 144.039 秒，音乐板保留；恢复后 playing 146.974/178.366 秒。**这些具体操作 PASS，整体控制未通过。** |
| 下一首与后续暂停 | 第一次 Host next 已 bridge_delivered，但未确认，实际仍 Good To Go；完整自有双曲播放队列准备后，第二次 next 在 pre-read 的 entry_missing_application(-600) 被拒绝，**未发送**。后续 pause 亦在发送前被拒绝。单独 AppleScript next 成功到 Go 只作外部诊断，不计 Host PASS。 |
| 上一首与进度 | previous 实际令 Go 回到 2.617 秒，同曲未变，不计“上一首换曲”通过。物理 slider 点击有真实按下/抬起事件与 confirmed trace，随后 Go 为 playing 115.816/143.712 秒，**仅播放状态 seek 通过**；原文件名含 paused 是命名错误，暂停 seek 未测。 |
| Riftlet 下载、启用、连接 | [Phase 4 Riftlet](../../verification/public-release-0.0.0/native/2026-11-29/native-riftlet-88d623b-phase4.json)：普通模块管理下载后为 installed/off，显式启用后为 on，并显示独立资料库“断开资料库”入口。目录面板虽已打开，设置目录的 helper 被选择/前台保护拒绝且未发输入；**目录授权、截图收录及草稿附加均未通过该轮验收。** |
| 会话结束与恢复 | [关闭补充](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-closed-observation.json)：11:12–11:13 绑定检查失败，随后未见 NearpaneHost；操作者未发退出或 kill。原因未明，未观察到匹配该 PID/出生时间的用户 crash report，**两者均不证明正常退出或无 crash**。测试新增的 5 个偏好键已恢复缺省，0 冲突/失败，原 2 键保留。 |
| 主窗口位置 | 初始主窗口左边 91 pt 超出已观察的两屏矩形，原先同名 frame 偏好不存在。源码首次居中及重现路径缺少最终尺寸/可见区 clamp；独立宿主避让明确排除自身 PID。精确越界形成过程与 Open/GoTo 面板移动仍未归因，不冒称已修复。 |

当前仍须处理音乐控制失败、未归因结束、窗口可见性和 ScreenCaptureKit 适配，再冻结新候选并复验受影响路径。早期成功样本不能覆盖后期失败，签名或测试通过也不降低 17 项实际门禁。

## 发行范围与已上线内容

| 模块 | 正式版可下载 | 随 App 预装 | 新装默认启用 |
| --- | --- | --- | --- |
| LyricTile 音乐板 | 是 | 是 | 是 |
| Riftlet 截图与文件板 | 是 | 否 | 否 |
| Saytile / Spaces / 随手记 / 其他未发行模块 | 否 | 否 | 否 |

这是发行契约，不表示 App 已公开。升级保留选择和资料；删除能力包默认保留个人资料；未发行模块源码及休眠设置保留，不启动业务或触发权限。音乐板无有效歌曲时不留空卡片，暂停保留有效歌曲。88d 已同步正式 Riftlet v1.0.11、提交 2598c0004d1f897880951e6c8a38c7503eb61948；任务期间于 09:07:38Z 发布的[正式 v1.0.12](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12)（69 / Release 462210575）已核对并锁定为 51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f。103 份领域原件及 8 份资源保持原字节，独立 UI 改动与现有宿主逐项对照；见[上游收据](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)。独立 1.1.0 QA 仍非正式；上游独立结果不能替代集成验收。

[nearpane.com](https://nearpane.com) 保留原首页设计，在首屏之后新增音乐板展示；展示、发行状态、帮助等由 [PR #28](https://github.com/haohongfei2001-png/nearpane/pull/28) 上线。[线上收据](../../verification/public-release-0.0.0/website/2026-11-29/online-verification.json)记录 12 项资源字节一致、两视口 5 页通过。开发画面标识保留；release.json 仍为 **HOLD / download=null / releaseURL=null**。

[Riftlet 纯资源 prerelease](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)仅有资源 ZIP、校验和和零 Mach-O/验签收据，不含 App、DMG 或原生音乐包。已公开 ZIP 为 **284,535 字节 / SHA-256 0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792**；[匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-publication-readback-5df2029.json)和 [88d 原字节复用](../../verification/public-release-0.0.0/native/2026-11-29/module-reuse-88d623b.json)已登记。v1.0.12 的真实来源 metadata 已确认改变下载包，因此下一候选统一 build 101 / nearpane-modules-0.0.0-101；**101 尚未构建或公开，100 原公开字节保持不变**。新 Host 目录必须指向匹配的新不可变资产。Nearpane 不依赖仓库 latest 选择独立 LyricTile 包。

## 保留的历史证据

- **35be**：[源码/CI](../../verification/public-release-0.0.0/native/2026-11-29/ci-35be86c.json)与签名通过，但[真实首次目录初始化及错误退出失败](../../verification/public-release-0.0.0/native/2026-11-29/first-startup-failure-35be86c.json)。88d 已补到正常首次创建；错误后正常退出仍需实际复验。
- **9e**：[三项 Apple Accepted](../../verification/public-release-0.0.0/native/2026-11-29/native-notarization-9e53cd4.json)、附票/Gatekeeper 与[14 资产工程 Draft](../../verification/public-release-0.0.0/native/2026-11-29/engineering-draft-readback-9e53cd4.json)仅属于旧包。[Riftlet 生命周期](../../verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)的 5 张连图、停用、保资料删除/重下属于该源，不移植为 88d 截图 PASS。
- **歌词与控制历史**：[真实音乐读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)保留 9e resume FAIL、Go 在线两个采样点，以及 Good To Go 本地 LRC 已及时生效和跨 cue 响应。此前“导入后仍旧词”的判断已被哈希证伪，**不是待修 bug**。Good To Go 的 [LRCLIB 10481852 串曲 FAIL](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)仍保留；手工导入或另一首通过不覆盖它，整曲听觉同步尚未完成。
- 更早的 [043 源码失败](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-043708b.json)、[9be 源码记录](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-9be5b94.json)和 [a503 Notes 隔离失败](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-a503fe9.json)均保留。9be 的 Mac wrapper 资源自检失败与其 [CI Release 并发编译失败](https://github.com/haohongfei2001-png/nearpane/actions/runs/46234171073)是两条独立记录。

**下一候选仅登记 build 101 目标，源码与成品待冻结；正式发行继续 HOLD。** 真实播放器/浏览器、首次权限、组合布局、恢复、持续资源、最低系统与最终普通用户安装下载，继续按[剩余操作](CODEX_REMAINDER.md)和原有门禁完成，不以历史包或模拟结果替代。
