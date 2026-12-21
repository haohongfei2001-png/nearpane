# 历史快照：CODEX_REMAINDER.md（7f 最终候选收敛前）

**仅作历史记录，不是当前执行指令。** 当前候选、资产和接续边界以 [FINAL_CANDIDATE.md](FINAL_CANDIDATE.md) 及现行入口为准。以下原文完整保留；其中 b0 候选、重新生成/重签 build 101、101 模块尚未公开等表述已失效。

原文件：`CODEX_REMAINDER.md`；归档日期：2026-11-29；原文字节 SHA-256：`7fae215574f87028a3225ac1e095c9b7475cd018384277c59444af1647cfb6ec`。

---

# Nearpane 0.0.0：具体剩余验收与发行操作

**当前 HOLD；唯一产品目标仍为 Nearpane 0.0.0 build 101。最近已签名公证的候选源码为 b0f2deb54e66e85d14d3871fcbb7d8aef3fbc5eb，但发行分支已经纳入新的音乐升级恢复修复，不能将 b0 当成新源码成品。** [本机收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-b0f2deb.json)已记录针对性 88/11、5.789 秒与全量 1,148/182、56.965 秒 PASS；范围为源码编译/单元测试。[实际签名包](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/package-verification-b0f2deb.json)及[本候选公证](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-notarization-b0f2deb.json)已完成 Developer ID、音乐 ZIP / Host ZIP / DMG 三项 Accepted、附票/Gatekeeper PASS；最终归档回读及工程 Draft 保全进行中。干净安装和本候选真实 GUI 尚未通过。

本页更新于 2026-11-29。b0 受测树为 e64e5c45497302a51d57f882235cc41ec98cff11；并行提交 1cd44abf 已修复新 Host 离线刷新已安装音乐包，7f1a3166 合入 main 90784ef 的最新 PR #33 规范。它们已经保留于发行线，新增产品修复需要新的候选验证。**继续以包内 source、可执行文件哈希及实际测试 checkout 绑定结果，不将历史或文档提交改署为新候选。** 当前完整状态与历史索引见[发行页](README.md)。

## 1. 取得新候选并确认可操作时机

先从已整合并行修复的精确源码生成新候选，复用已冻结的 b0 Riftlet 原包；不得重置正在被其他任务使用的 Mac checkout。已签名公证的 b0 原输出为 `/private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-101-b0f2deb/Nearpane.app`。其 [Host SHA](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/resource-freeze-identity-b0f2deb.json)为 `a678459cdc7b5d00c7d0c6dc57afa3c4da360358d710e61c2e0c6270c85c71b6`，CDHash `4fb4bde6fdddc2c10882d683384e876ce745cb49`，团队 ZB9D4T66QB。最终 DMG 为 28,681,492 字节、SHA-256 `8d98d452d08cc6292437d8142eee8e5b23b8a4e39e19a020279adf870d83cb79`；公证请求 ID 与原生音乐/Host/DMG 的 Accepted 均见上述新收据。其最终 ZIP/DMG 提取回读已经完成，见 final-artifact-readback-b0f2deb.json；工程 Draft 资产保全另行登记。该包可供精确版本的安装诊断及 Riftlet 原包复用，新源码成品须重新登记 App 哈希、公证与实际验收，不能继承 b0 或旧 9e/88d 资格。

截至操作者 12:04 的只读观察，用户正在 Edge 中操作；独立 Riftlet PID 18543 与 Music PID 75625 运行，没有 Nearpane/LyricTile。此为当时现场，不是后续动作身份。仅在无用户输入冲突时继续，每次重新绑定准确 PID、kernel birth、bundle path 和 live CDHash；不抢当前浏览器焦点，不把独立 Riftlet 的输出算作 Nearpane 成功，不自动关闭日常应用。已有工具编译和只读检查可以继续，真实输入必须由主控依据新鲜现场决定。

## 2. 音乐：复验已提交的修复及尚缺控制

使用现有合法 CC 音频与自有播放列表 4664（Good To Go → Go，实际完整队列、均 enabled、shuffle/repeat 关闭），从候选正常音乐板操作。无需重新开发 C bridge 缓存或播放器界面。

| 必须完成 | 观察要求 |
| --- | --- |
| next 与 previous | 核对真实目标曲目 ID/标题/进度。88d 首次 next delivered-unconfirmed，第二次在 -600 pre-read 被拒、未发送；外部 AppleScript next 不能替 Host 通过。previous 同曲归零不是上一首换曲。 |
| 暂停、恢复与连续控制 | 确认真实 paused/playing 和进度变化、暂停后板仍存在、长短间隔操作仍有效。旧会话早期成功不能覆盖后续 pre-read 失败；已提交连接缓存修复必须以新包复验。 |
| 播放态与暂停态 seek | 分别操作真实 slider，核对位置与状态；暂停态移动后必须仍暂停。88d 原名带 paused 的文件实际是 playing seek，不补记为暂停态通过。 |
| 生命周期与多播放器 | 无有效会话无占位、真正退出播放器撤板、切换播放器符合定义；未知歌曲竞争不得直接归因或算通过。只公布实际验证的播放器范围。 |
| 封面、歌词与时钟 | 核对真实歌曲/封面、在线来源、合法本地导入、普通句间等待与跨 cue/完整歌段。不要写模拟快照或手工注入缓存。 |

每次保存实际动作、发送或发送前拒绝、确认阶段和独立 Music 曲目/状态/进度；AX press 或 bridge delivered 单独不构成业务通过，不自动重发切歌。

歌词保留独立边界：[9e 精确读取](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)已证实 Good To Go 本地 LRC 导入即时生效和后续 cue 响应，**不存在待修的“导入后一直旧词”结论**。Go 在线 28963053 两个采样点正确，但并非全曲/听觉同步通过；Good To Go 在线 10481852 的[错正文 FAIL](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)不能被换曲或手工恢复覆盖。接续验证新候选的来源反馈、手工恢复和时钟，原失败保留。

## 3. Riftlet：使用现成自有目标工具完成 SCK 真实验收

源码已同步正式 Riftlet 1.0.12（69），并保留成熟宿主适配、固定物理槽位和取消盖片。沿用[已编译工具与请求说明](../../../scripts/acceptance/public-000-sck-README.md)；[工具收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/sck-acceptance-tooling.json)仅证明准备完成，没有启动目标窗口、执行截图或输入。

在签名 101 中正常下载、启用 Riftlet并选择截图目录，绑定本轮独立资料库后执行：

1. 仅对任务自有不透明目标做系统截图基准和两次真实跨屏区域截图，核对选区、输出尺寸、色标方向、接缝、两张独立资产及首张保留。当前两屏均 2×，不要宣称已验证混合 1×/2×。
2. 同会话切换区域/全屏模式再切回，检查四个槽位不重排、取消盖片跟随实际槽位、连续截图不中断。全屏只捕获被自有目标完整覆盖的屏幕，验证可见 Host 控制板被 SCK 排除。
3. 分别验证选择中、尚未承认的请求执行中、完成后的鼠标 X，以及真实 Escape。撤下选择层、恢复层级，取消后不出现迟到新资产；同时检查本轮 captures 暂存/未承认结果，已完成图片保留。不能用 issued=true、文件数量或源码流停止测试单独宣布成功。
4. 复验正常系统截图收录、历史/仓库/翻页、失败恢复、停用无监听、删除保资料、真实重下及重启恢复。旧 [9e 五连图/生命周期](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)不是新捕获代码的通过记录。

所有 helper 请求使用新鲜的实际 PID/birth/窗口号/边界/层级/live CDHash；参数过期或前台保护拒绝就保留该结果，不自动重放。只读取本轮任务资产，避免把独立应用或用户操作产生的截图混入验收。

## 4. 浏览器草稿附加与拖拽：当前连接上下文阻塞

[实际连接收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/browser-connection-b0f2deb.json)为 **BLOCKED**：Browser 插件要求 originating browser context。尚未读取标签、打开草稿、修改内容或发送消息。需要在同一 Mac 的授权连接上下文继续，不能把另一台云浏览器或本地模拟草稿当成真实附加验收。

连接恢复且用户无冲突后，新建自有 AI 草稿，验证单图和连续多图附加、确认没有自动发送，再验证真实拖拽。分别覆盖目标草稿不存在、不支持浏览器、浏览器授权拒绝及恢复。只宣传实际通过的浏览器/平台；Safari 或其他扩展支持不作为本轮额外强制目标。无需重新集成网站或另造浏览器工具。

## 5. 首次权限、组合、退出与最终安装

| 未完成项 | 最小实际闭环 |
| --- | --- |
| 首次 TCC 与恢复 | 真正首次播放器 Automation、截图目录/屏幕录制和浏览器按需授权；拒绝后保留其他能力，再授权与必要重启后的状态准确。工具已有 AX/屏幕权限不替代应用首次授权。未发行模块不得请求麦克风或语音识别。 |
| 模块与资料 | 音乐原装“重新安装”须由明确动作触发，删除记录阻止静默复活；原装恢复不称网络下载。Riftlet 101 正常网络下载安装、启停、删除保资料、重下、失败重试和重启选择持久化。 |
| 四种组合与四边 | 无歌、仅音乐、仅截图、二者同显；浅深色、四边、悬停和空间不足。历史 PR32 的[公开两模块审查](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/pr32-two-module-layout-review-b0f2deb.json)仅说明当时源码路径；现行 PR33 优先级与收起不缩放规则已合入规范。不得因该审查宣称新规则已实现；保留当前两模块自然尺寸及滚动，不为测试开启未发行 Voice/Spaces。 |
| 宿主避让与资源 | 宿主独立避让的按需授权、运行、关闭、退出恢复；Saytile/Spaces/Notes 无业务，模块停用后监听停止；持续资源无明显异常。 |
| 正常启动、退出与窗口 | 复验已提交的父目录初始化、错误退出和主窗口 clamp，在窄副屏/主屏/显示器变化下可访问且保留合法位置。新候选正常退出、writer 释放、重启恢复；旧 88d 未归因消失不能算正常退出。无需再次开发 cache/geometry 修复。 |
| 干净安装与最低系统 | 复用现有 workflow 的 installation-smoke：固定新候选工程 Draft/DMG ID、SHA 和 source，在全新 macOS 26 runner 安装、普通启动、正常退出及重启。[准备收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/install-smoke-tooling-verification.json)不是安装通过。工具用退出前绑定的 kqueue waitStatus==0 区分正常退出，缺状态 BLOCKED、非零 FAIL；它只证明自有可见原生窗与资料路径，不替代音乐/截图业务或网页下载。最终仍核对普通用户 DMG 路径与无开发工具依赖。 |

macOS 26 CI、Mac 27 原生测试、离屏夹具、真实业务和最终包分别登记。最低系统、架构、播放器与浏览器的公开兼容范围只按实际完成证据确定。正常退出缺失或异常时保留事实，不靠强退、清除 quarantine 或关闭 Gatekeeper 制造通过。对已授权隔离测试的偏好只 compare-and-restore 实际变更，不全域重置。

## 6. 继续既有发行链，不重新搭建

按[发行工程](../../release/0.0.0/ENGINEERING.md)和原 17 项门禁接续：

1. **完成同一已公证产物的最终回读与保全。** 签名与三项新公证已完成；核对最终 App ZIP/DMG 实际提取内容、附票和 Gatekeeper，登记工程 Draft ID/各资产 SHA 回读。旧预公证 ZIP/DMG 与附票后的字节不同，使用最终收据指定文件。
2. **提交已登记的 101 资源冻结值后再公开。** 现有 published_riftlet_pin 按标签选择，真实表已有历史 100 与本次 101；[101 真实冻结身份](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/resource-freeze-identity-b0f2deb.json)绑定 b0 原签名 Host，ZIP 为 284,540 字节、SHA-256 `d790aceab3ec4d5f716f9129c9cf52867413c4e81b01cd14a6c80c06bc237161`。公开前确保冻结记录与证据已提交，不能覆盖历史 100。此后同标签 Host 重建必须复用登记的原 Riftlet 包；音乐原生 ZIP 一旦公开，该 build 不再运行 prepare 新签，当前没有音乐原包复用实现，只续原冻结目录公证/DMG或升下一 build。
3. **真实模块网络分发。** 复核 GitHub immutable 设置，创建新资源 prerelease，`make_latest=false`。验签且提取证明零 Mach-O 的 Riftlet 可独立先公开；音乐原生包需 Apple Accepted。资源 Release 不含 App/DMG。匿名 HTTPS 字节回读与 Host 签名目录一致后，执行候选正常模块管理的真实下载验收；本地恢复、认证 Draft 或夹具不替代匿名官方下载。
4. **完成同一最终候选的实际门禁。** 真实业务、首次权限、组合、正常退出与干净安装均绑定最终 source/App hash；已经完成的新签名、公证、附票和 Gatekeeper 保留各自范围。工程 Draft 可持久化未公开成果，不能称普通用户已可下载。
5. **正式发行过渡。** 受测代码进入 main；source/App hash 绑定的其他真实门禁齐备后，运行现有 gate --prepublish。它只允许 website_download_readback 未跑，结果为 READY_FOR_PUBLIC_READBACK，仍不是 GO。随后固定 `nearpane-v0.0.0`、正式 Release 和既有官网清单与最终资产一致。
6. **官网普通下载回读。** 通过 nearpane.com 的真实下载入口取得最终包，核对固定 URL、版本、兼容性、长度、SHA、签名和公证；补收据后运行不带 --prepublish 的原门禁，实际返回 GO 才宣布正式发行。Nearpane 不读取混有 LyricTile 的仓库 latest。

官网 build 101 元数据已经由 [PR #31](https://github.com/haohongfei2001-png/nearpane/pull/31) 发布并[回读通过](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/website/2026-11-29/online-verification-build101.json)，不需重做音乐展示、帮助或托管配置。当前始终 **HOLD / download=null**；只有最终正式过渡才启用经过验证的下载。

交回同一新候选的身份/资产哈希、固定下载地址、17 项真实结果、实测兼容范围与日常环境恢复记录。不可由 Pro 独立替代的部分仅是同机浏览器连接上下文、用户系统授权及无用户冲突的实际操作；其他工程步骤继续由现有 Mac/CI/发行工具完成。
