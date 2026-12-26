# Nearpane 当前问题

## 1. 当前未关闭的 Stable 问题

**当前正式版**　[0.0.21（143）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.21) 于 2026-12-26 发布。验收限安装和升级，未完成完整产品验收。[验收范围](docs/release/0.0.21/UPDATE-RELEASE.json) · [成品与更新源](docs/release/0.0.21/PUBLICATION.json) · [使用说明](docs/release/0.0.21/INSTALL.md) · [隐私说明](docs/release/0.0.21/PRIVACY.md)

**范围**　按实际候选和上一正式版验证。编号中的版本仅表示首次登记。142 和 144 是隔离测试构建，不是正式版。发行状态以 [Releases](https://github.com/haohongfei2001-png/nearpane/releases) 和对应成品回执为准。

**优先处理**　先排查启动、退出、升级、资料和权限。台前调度开启时对照组也未确认最小化，不能归因于产品。真实账号、授权延续、混合缩放、整屏截图、真实曲库和长期资源仍有证据缺口。语音按授权仅做静音、文件和模拟状态验证。[0.0.21 发行交接][交接] · [141 → 143 升级基线](docs/release/0.0.21/UPDATE-RELEASE.json)

**读表**　待修表示有明确缺陷，已修待验表示改动仍缺目标环境验证，待核表示风险或结果尚不确定，回归表示已有分项证据仍需确认候选，暂缓仅限已授权范围。等级代表后果，状态不自动解除[发行检查](REVIEW_CENTER.md)。同场景可合测，分编号记录实际结果。依据链接标明旧表原始行号，历史结论限于受测版本。

**维护**　同一根因只改原行。只保留当前影响、下一步和可回查的依据。关闭时把编号、版本、提交、成品身份、环境、实测结论和链接移到[历史记录](ISSUE_HISTORY.md)或对应版本记录，保留仍有效的回归。未复现、跳过与未执行均不算通过。

### 0.0.22 新增 · 仅限开发分支

[dev/stable-022][开发022] 从 143（5ecb8d32）及其说明修订 79dce9fd 分出。分支验收仅适用于对应源码和测试资料，不改变 143、R4 或更新源。每项按所列依据复查合并结果，账号、线上附件、真实收音、混合物理屏与正式升级仍需分别核实。

- [首轮及 Dot 复测][首轮022]　27 组 330 项原生专项和离线 Dot 复测通过。操作条超时首次原因仍待跟踪，临时网页与合成信号不代替真实账号。
- [第二轮原始记录][二轮022]　[8440806c 产品审查](https://github.com/haohongfei2001-png/nearpane/actions/runs/51934662403)和[开发包回归](https://github.com/haohongfei2001-png/nearpane/actions/runs/51934664423)通过。Mac 上 13 组记事本输入组合修复前均失败，修复后通过。扩大范围后发现窄窗及宽窗清空搜索偶发回顶，保留 1 pt 误差修复并复测。36 组 251 项通过，另重复 3 轮重点场景。云端主测试实际通过 2,387 项，条件跳过 22 项，失败 0 项。原生全屏 148 项、浏览器全屏 37 项、普通窗口避让 8 项、窗口截图及连续 6 轮区域截图通过，另测退出恢复 4 项通过。两种整屏截图仍未执行，详见 NP-SCREENSHOT-NATIVE-EXPERIENCE-001。该次测试早于空间管理、Dot 紧凑布局及语音侧栏整合。
- [仓库一级交互复测](https://github.com/haohongfei2001-png/nearpane/commit/4867e7fcd01f0f497edcc153f355eff479cac9ff)　macOS 27.0 arm64 临时资料。联合原生测试 27 组 273 项通过，无跳过。另验 9 组 24 项，含重复用例，结果不累加。510 和 850 pt 下核对语音原位修订、撤销后逐条导出、收藏和新转写。核对筛选后保留冲突、采用已存版本后继续撤销、长待办往返定位与清空高亮、截图网格与列表恢复和复制。截图连续到图早期有一次超时，原时限复测和联合测试均通过。未使用麦克风，正式成品另验。
- [第三轮集成 d98abf58](https://github.com/haohongfei2001-png/nearpane/commit/d98abf58922ea0d65dcbe24ea7f0a6da6d290a3d)　2026-12-26，macOS 27.0 arm64，独立测试宿主和临时资料。97 组 986 项通过，失败和跳过均为 0。覆盖分屏重试、固定窗口、侧栏和仓库原位操作、备份恢复、中断退出、签名模块与中文文件回放。重点 9 项再测三轮均通过，次数未累加。空间管理保留默认关闭。另验 [Dot 离线组件](https://github.com/haohongfei2001-png/nearpane/actions/runs/51946729627)，与本次整合的 Dot 脚本一致。仅属开发验证，未替换正在使用的正式应用。
- [新旧版读写保护](https://github.com/haohongfei2001-png/nearpane/commit/ce4e2ec3)　分别编译 140（cfe150f9）、141（8d70b9f5）的原读写组件。给未修改的正文写入一条匹配的外部增量，再使恢复副本不可写并更新待办。两版在修复前都自动回放了外部稿，修复后拒绝写入，按文件逐一比对内容未变。022 修复副本后保留外部稿，确认提示、写完普通快照后两版可回读。每版均与 022 正反各做一次交替写入和冷读，核对 UTF-8 正文、编号查找、待办完成状态、显示偏好和时区。未运行旧应用安装器。
- [中文文件回放](https://github.com/haohongfei2001-png/nearpane/commit/d98abf58)　获准后通过系统准备中文模型。只检查状态时不下载。同一测试进程使用 `NEARPANE_P4_PREPARE_ZH_ASSETS=1` 和 `NEARPANE_P4_FILE_RECEIPT` 开启准备与回放。使用 Tingting 生成三份 16 kHz 音频，各用独立数据库及控制器，忽略标点和空白后匹配 6/6、6/6、8/8 个字，终态、帧数及音频和转写摘要重开一致。回放不完整或回读不一致时保留回执并报错。未启用麦克风。
- [同版开发包](https://github.com/haohongfei2001-png/nearpane/actions/runs/51956906968)　d98abf58，云端主测试 320 组，实际通过 2,431 项，条件跳过 23 项。原生全屏 148 项、普通避让 8 项、窗口截图与 6 轮区域截图通过。浏览器进程未确认，两种整屏截图未执行。Mac 校验下载摘要和应用签名后，使用隔离目录复测历史签名模块、断网恢复及移除 55 项，另测只读词典与受保护配置 2 项、保存失败和资料恢复等 39 项，均通过。各轮有重叠，不累计。开发包保持 HOLD。
- [补测语音与窗口](scripts/acceptance/native-spaces/p4-file-corpus.py)　Mac 上用 6 对独立进程分别回放和重开。3 句各测清晰版及 10 dB 加噪版，6 份文字匹配，首帧偏移均为 0，整段 PCM 字节及重开记录一致。资源由各测试程序按需准备。另测自有两窗口变色和卡片返回，未重新采集，另一窗口未被替换。Mac 已开启台前调度，右侧 3 次取样，面板展开、收起、重开与缩略图均无交叠。独立签名程序两次请求最小化自身后台窗口，均未读到最小化状态，已关闭测试窗口，前台应用未变。
- [条件用例复查](https://github.com/haohongfei2001-png/nearpane/actions/runs/51956906968)　按用例名逐项比对 23 项跳过记录。Mac 单独通过 20 项，另有跨进程语音和云端台前调度画面 2 项取得独立证据。余下的后台窗口最小化未通过。浏览器全屏和整屏截图场景另计。Mac 上实测临时窗口进入原生全屏，恢复面板两个按钮均可见，程序点按继续使用和重试均返回预期动作。全屏已退出，测试窗口关闭，前台已还原。未触发实际更新。

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-022-NOTE-UNDO-REPLAY | P0 | 已修待验 | 跨日相接的「甲乙」「丙」，以同名目录阻断恢复副本写入时，删「乙」再撤销。Mac 隔离实测保存返回成功，主快照为「甲乙丙」，只读和可写重开却都变「甲丙」，救援读取也将缺字内容标为完整。结构撤销还原旧时间，本机已撤销的删除增量仍可重放。让快照一并标记已吸收的本机增量，核对副本失败、写快照后中断、撤销后改字、冷读和导出。修好副本再试也未找回，撤销后把「乙」改成「戊」仍丢字。副本可写及删除首字的对照正常。 145 修订。保存快照前核查两份日志，已撤销而仍能重放的增量随快照隔离。副本受阻时保护未保存状态。 | [交界删除](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookTextProjection.swift#L380-L387) [撤销](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/SidebarNotebook.swift#L405-L415) [快照](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookPersistence.swift#L496-L531) [回放](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookPersistence.swift#L674-L694) |
| NP-022-VOICE-CUT-RANGES | P1 | 已修待验 | 语音仓库多选剪切只复制第一段，却删除所有选区。Mac 隔离原生编辑器和临时库实测「甲乙丙丁戊己」选「甲」和「丁戊」后剪切，正文和数据库均剩「乙丙己」，独立剪贴板仅「甲」。撤销一次只还原「甲」，两次才完整。写入失败也未阻止删除。复制与删除须使用同一组范围，写入成功才删除。复测单选、多选、不可写、跨录音撤销及重开。 145 修订。以同一组选区生成剪贴板文字和反向替换，确认写入、编辑器及选区后才删，一次撤销恢复多段。 | [剪切](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveInlineEditor.swift#L551-L562) [剪贴板](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveInlineEditor.swift#L325-L333) |
| NP-022-VOICE-EDIT-COPY | P1 | 已修待验 | 侧栏右键修改一段转写，仅选几个字再点左下复制。源码确认编辑时跳过选区，转而复制整段草稿及同段其他录音的文字，可能把未选内容带到其他应用。编辑与阅读都优先取实际选区，仅在无选区时复制完整自然段。测中文、表情、跨页及复制期间新转写到达。 145 修订。编辑和阅读时都优先取真实选区，不再回退到未选录音。 | [选择](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceSurface.swift#L246-L258) [编辑](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceSurface.swift#L457-L467) [整段](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceModule.swift#L416-L448) |
| NP-022-VOICE-PLAYBACK-NOTICE | P1 | 已修待验 | 语音仓库回听失败时没有提示。源码确认读取或播放失败先清空播放段号，唯一提示却要求该段正在播放。部分音频跳过的说明也会随短音结束消失。失败提示按请求归属到原段，停止、重试或换段时清理。验缺音、解码失败、短音结束和旧回调，核对用户实际看见的文字。 145 修订。提示绑定发起回听的段落与请求，音频结束后仍可读，换段或重试清理。 | [回听](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceModule.swift#L878-L903) [呈现](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveView.swift#L777-L779) |
| NP-022-SPLIT-RAIL-OCCLUSION | P1 | 已修待验 | 空间管理开启，上下停靠的最小化竖板向内拖后仍按原停靠位置避让。Mac 隔离几何复现，可用区 1440 × 900 pt、居中竖板 68 × 240 pt、留白 8 pt，内移 86 pt 后与两扇均分窗口各相交 30 × 78 pt，原位均无相交。松手后要同时保住窗口可用区和真实板位，避免整段行程都留空。实窗复核换边、重开、展开和拖动结束时相交面积。 145 修订。拖动结束按实际板位修正每扇窗口，同时保留最小尺寸和间隔。 | [边界](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/EdgeWindowController.swift#L125-L130) [发布](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/DisplayPanels.swift#L522-L539) [现有测试](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Tests/NearpaneUITests/CompactRailPlacementTests.swift#L173-L210) |
| NP-022-VOICE-INTERRUPTED-STOP | P1 | 已修待验 | 收音中进入截图取景，输入设备断开，仍允许自动恢复但右键停止入口消失。源码确认取景板按是否正在听决定语音键和菜单，忽略了中断时仍可停止的状态。分开判断波形与停止能力，模拟断连后检查两至五键布局，右键停止再重连须保持暂停，不显示虚假声波。 145 修订。取景时按可停止状态保留入口，少键布局放在取景菜单，断连时不显示收音波形。 | [中断状态](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceModule.swift#L365-L390) [取景板](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/DomainButtonBoard.swift#L245-L265) [已有单板测试](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Tests/NearpaneUITests/SidebarVisualV2RenderTests.swift#L1154-L1167) |
| NP-022-VOICE-BOARD-BASE | P1 | 已修待验 | 侧栏改稿期间仓库先保存，侧栏再保存时不核对起始版本。Mac 临时库实测从「原始转写」改起，仓库先存「仓库新稿」，侧栏再存「原始转写侧栏」返回成功，重开后仓库新稿只在历史里，无冲突提示。侧栏也要带上起始版本，冲突时保留两稿供核对。交换保存次序，核对跨录音、草稿恢复及退出。 145 修订。侧栏草稿保留编辑起点，在数据库事务中比对并处理冲突，重开仍须复核。 | [读稿](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceModule.swift#L1175-L1186) [提交](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceModule.swift#L1220-L1228) |
| NP-022-VOICE-SEARCH-EMPTY | P1 | 已修待验 | 语音仓库首批候选被二次过滤完，显示无匹配，无法翻到真正命中的旧段。Mac 临时库先存一段 cafe，再存 24 段 cafe 末尾附组合重音 U+0301。搜 cafe 得零行且仍有更早页，取 48 段即命中旧段，搜 café 得 24 段。数据库与界面匹配规则须一致，空批继续取到命中或耗尽。复测双向翻页、收藏及历史。 145 修订。在记入分页数之前按原生正文匹配复核候选，跨空页继续找。 | [候选](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneSaytileBridge/NearpaneArchiveSearch.swift#L82-L110) [终筛](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveView.swift#L197-L212) [空页](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveView.swift#L131-L134) [续取](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneVoice/VoiceArchiveView.swift#L535-L546) |
| NP-022-PARTIAL-WRITING-COPY | P1 | 已修待验 | 日志末行损坏触发部分恢复后，若主文件也不可写，连可见的待办新稿都不能另存。Mac 隔离实测新增待办后保存失败，未存修改阻止确认恢复，「另存文字副本」报 Cocoa 259，未生成文件。完整日志对照可导出两条待办。允许导出明确标注不完整的当前可见文字，保留原件、损坏提示与退出保护，复核退出和更新入口。 145 修订。允许另存可见文字，明确标记恢复不完整，原件及正常退出保护不变。 | [拒绝导出](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookRecoveryText.swift#L66-L67) [生成副本](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookRecoveryText.swift#L92-L98) [确认限制](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/SidebarNotebook.swift#L216-L218) [界面](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/QuickNotesCard.swift#L162-L168) [更新](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneHost/ApplicationUpdater.swift#L605-L608) |
| NP-022-SPLIT-EMPTY-RAIL | P1 | 已修待验 | 仅保留空间管理并关闭 Dot，停用最后一个展示工具后两窗仍给空侧栏留位。Mac 隔离布局实测可用宽 1440 pt、右板 240 pt、间距 8 pt，面板转为隐藏后连续两轮仍只分 1192 pt，每窗 592 pt，释放后应为 716 pt。区分无内容和截图等临时隐藏。用实窗核对冷启动、停用、再启用及切换空间。 145 修订。最后一个展示来源停用后释放占位，临时隐藏及全屏仍保留原有边界。 | [显示条件](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/DisplayPanels.swift#L844-L847) [隐藏](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/DisplayPanels.swift#L876-L881) [沿用旧框](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/PublicBoundaryAvoidance.swift#L31-L57) [默认占位](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneCore/PublicBoundaryPolicy.swift#L185-L197) |
| NP-022-AVOIDANCE-OFF | P1 | 已修待验 | 空间管理关闭、普通避让开启时，若偏好写入失败，用户点关闭仍会继续调整其他窗口。源码和现有测试都保留开启状态，与关闭行为约定相反。本次先停止调整并提示重启可能恢复，保留重试入口。模拟写入失败，实窗检查后续焦点切换、重试和重启，另验空间管理联动。 145 修订。先停止本次避让，保存失败保留重试和重启风险说明。 | [约定](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/DEVELOPMENT_STANDARD.md#L24) [关闭](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/PublicBoundaryAvoidance.swift#L282-L301) [失败](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/PublicBoundaryAvoidance.swift#L436-L455) [已有断言](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Tests/NearpaneUITests/PublicBoundaryRecoveryTests.swift#L261-L279) |
| NP-022-SHOT-BATCH-REBUILD | P2 | 已修待验 | 截图仓库批量删除每成功一张都在主线程过滤全部余项、重建索引并按天分组。全删 1600 张累计重分组 1279200 条。Mac 优化构建合成数据两轮，仅过滤与重建累计约 3.7–4.3 秒，不含磁盘和绘制。合并同批更新，复测 400、800、1600 张的刷新次数与交互延迟，保留失败项、选区和拖动保护。 145 修订。按同批成功集合一次更新选区、锚点、索引和日期，保留失败项，提交期间不发起新拖动。 | [逐项回调](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneTray/ScreenshotArchiveView.swift#L1021-L1037) [索引](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneTray/ScreenshotArchiveView.swift#L208-L222) [分日](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneTray/ScreenshotArchive.swift#L464-L466) |
| NP-022-LYRICS-TRANSPORT | P2 | 已修待验 | 播放器有当前歌曲但不支持播放或暂停时，侧栏按能力禁用，歌词仓库仍可点，命令失败也没有原位反馈。按实际播放状态和播放器能力统一控件，命令被拒时在仓库显示并朗读原因。复测暂停且不可播放、播放且不可暂停、支持命令但执行失败。 145 修订。两处共用播放状态和能力判断，仓库显示命令失败并沿用朗读。 | [仓库](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/HostLyrics.swift#L462-L470) [侧栏](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Products/LyricTile/Sources/LyricUI/LyricPanelView.swift#L375-L402) [失败](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Products/LyricTile/Sources/LyricUI/LyricAppModel.swift#L377-L410) |
| NP-022-LYRICS-TYPE | P2 | 已修待验 | 歌词当前句标准字号随宿主外观标志固定为 18 pt，即使 240 pt 或拉宽也达不到 20 pt 设计基准。把字号适配与材质选择分开，复核窄板、标准板、拉宽及大字模式下的句间层次、长句滚动与裁切。 145 修订。标准和宽板当前句 20 pt，窄板 18 pt，大字 22 pt，独立于材质。 | [设计基准](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/design/NEARPANE-VISUAL-AUTHORITY.md#L152) [接入](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Products/LyricTile/Sources/NearpaneLyricsModule/NearpaneLyricsModule.swift#L104) [字号](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Products/LyricTile/Sources/LyricUI/LyricPanelView.swift#L162-L170) |
| NP-022-TASK-FIND-CONTROLS | P2 | 已修待验 | 待办有命中时，恢复副本警告也会隐藏计数和前后定位。新增不匹配项后，若在四秒内从侧栏删掉或改成匹配，「查看」按钮消失并取消其计时，残留编号仍可挡住定位。按提示是否实际显示安排控件，独立清理过期编号。核对警告、搜索不变时跨入口增删及键盘定位。 145 修订。定位仅在新增提示可见时让位，独立计时，恢复副本警告不挡查找。 | [工具栏](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookLibraryView.swift#L531-L557) [状态](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookLibraryView.swift#L627) |
| NP-022-TASK-SEARCH-SCAN | P2 | 已修待验 | 待办每次改搜索词或资料版本都在主线程同步扫描。Mac 优化构建、高负载下用合成短待办搜「周报」，两轮各五次，中位耗时千条 124、181 毫秒，五千条 583、784 毫秒。仅计匹配循环，非界面延迟。复核空闲和连续输入，取消过期搜索并按资料版本核对结果，避免旧高亮覆盖新词。 145 修订。检索改为可取消的后台扫描，交付前核对查询、资料、筛选和版本。 | [扫描](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookLibraryView.swift#L406-L424) [触发](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookLibraryView.swift#L444-L459) |
| NP-022-NOTE-HISTORY-BREAK | P2 | 已修待验 | 停用记事本后查看保留资料，展示、复制和搜索直接使用原始文字，漏掉编辑器补出的跨日换行。前日「到款 10」和次日「20 元待核」可能连成「到款 1020 元待核」。只读入口沿用编辑器的日期分隔，不改原始存储。核对手输换行、空白日期、复制与跨日搜索。 145 修订。只读展示、搜索和复制复用编辑器的跨日换行。 | [保留资料](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/RetainedModuleHistory.swift#L85-L96) [展示和复制](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/RetainedModuleHistory.swift#L183-L202) [日期投影](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookTextProjection.swift#L23-L34) [正常编辑器](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/NotebookTextEditor.swift#L740-L771) |
| NP-022-TRAY-COLLAPSE-HIT | P2 | 已修待验 | 截图托盘收起按钮有 6 pt 伸入可拖动按钮板。拖动处理先接收按下事件，排除项未覆盖该原生按钮，可能悬停可见却点不动或误拖。待用实体指针分别点入板 3 pt、正中和另一端，比较横竖布局及不可拖区域，核对轻点和拖动。辅助功能直接按下不能证明鼠标命中。 145 修订。拖动和指针区域排除收起按钮实际矩形。原生事件测试之外仍需实屏指针操作。 | [按钮](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/EdgeSurfaceView.swift#L555-L590) [事件](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/EdgeWindowController.swift#L492-L502) [拖动](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/BoardDragGesture.swift#L78-L107) [按钮类型](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneCore/BoardKeyButton.swift#L78-L86) |
| NP-022-LYRICS-READER-REFRESH | P2 | 已修待验 | 仓库正读纯文本歌词时，同曲的延迟匹配可能替换内容并重置查找位置、滚动锚点及跟随状态。仓库可见标志与自动替换检查使用的全文可见标志不同。待让结果在查找前后分别到达，核对同曲手动浏览不跳位、真正换曲时正常重置及关闭再开。 145 修订。阅读仓库全文时延后同曲自动替换，保留手选与切歌响应。 | [仓库可见](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/HostLyrics.swift#L174-L187) [内容变化](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/HostLyrics.swift#L490-L497) [重置](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneUI/HostLyrics.swift#L608-L613) [自动替换](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Products/LyricTile/Sources/LyricUI/LyricAppModel.swift#L761-L795) |
| NP-022-DOT-NOTICE-CLIP | P2 | 已修待验 | Dot 窄板把麦克风授权提示末行裁掉，无法直接读到重开步骤。Mac 离线 Chrome 加载实际操作条，184 × 172 下条高 56 px，三行需 45 px，实显 30 px 且不可滚动。宽 185 也裁切，186 可读，条高 55 时能滚动。让操作说明无需悬停即可读全，复测宽 184 至 186、高 55 与 56、大字及按钮空间。 145 修订。让窄板提示独立滚动并保留操作键。Mac 离线 Chrome 实测 98 组尺寸字号，失败从 38 降至 0。 | [样式](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/scripts/dot-chromium/controls.html#L34-L52) [提示](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/scripts/dot-chromium/main.cjs#L129-L132) [布局](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/scripts/dot-chromium/main.cjs#L389-L398) |
| NP-022-DOT-ABORT-LOADING | P2 | 已修待验 | Dot 已显示网页后主导航取消，可能持续提示「加载较慢」并建议重载，误点有丢草稿风险。离线事件模拟主导航报 −3 后停止，四秒前后取消均已不在加载，慢提示仍在。成功及 −105 失败对照正常。待以真实内嵌页确认事件次序，仅清除对应导航计时和提示，核对紧接下一次跳转且不重载原草稿。 145 修订。停止加载后仅清除已绘制页面的过期慢提示，不主动重载，仍需在线验证连续导航。 | [导航事件](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/scripts/dot-chromium/main.cjs#L666-L686) [慢提示](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/scripts/dot-chromium/main.cjs#L773-L776) |
| NP-022-SHOT-PRIVATE-SOURCE | P1 | 已修待验 | 仓库删除内置截图后，应用私有 captures 中仍有完整 PNG，界面已无清理入口。Mac 临时库用普通和隐藏两种文件名，替代废纸篓为临时移位，两次删除均成功，历史清空、media 原图移走，重开后 captures 仍有两份源图。收录成功后核验归属并处理临时原件，失败时保留。验重开、文件被替换、外部系统原图及已交付附件不受影响。 145 修订。删除内置截图时核对应用私有原件，保留不匹配或仍被引用的文件。 | [原件](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayOwner.swift#L360-L369) [导入](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayOwner.swift#L517-L536) [删除](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayModule.swift#L1578-L1593) [归属要求](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/design/INTERACTION-SPEC.md#L47) |
| NP-022-WRITING-BACKUP-SCOPE | P1 | 已修待验 | 完整备份失败后改选「仅备份笔记和待办」，实际按文件名前缀复制，范围超出提示。Mac 临时备份取回后在正文和恢复快照中读到计算草稿、生词本标记，另带出损坏旧稿及同前缀无关 JSON。按承诺生成只含目标记录的可读副本，原件救援单独说明范围。验源文件不变、额外标记不外带、跨日正文和待办能加入。 145 修订。按允许字段重建文字快照，不向目标盘复制混合资料原件。 | [承诺](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L334-L336) [选择](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L478-L489) [收集](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/PersonalArchive.swift#L140-L152) [混合快照](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/QuickNoteRecords.swift#L159-L166) |
| NP-022-BACKUP-WRITING-HEALTH | P1 | 已修待验 | 完整备份能通过文件校验，却未告知其中的笔记不能加入。Mac 临时库只损坏主快照并保留完整镜像，完整备份、预览和取回均成功，加入前核对失败；同一资料的仅文字备份直接拒绝。未载入记事本也可进入此路径。区分原件已保全和可直接加入，提示不可读项且保留健康资料。验坏主文件、部分日志及未来格式。 145 修订。区分归档字节校验和笔记是否可加入，保留原件并单列说明。 | [保存前检查](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/EmbeddedModules.swift#L362-L374) [校验分支](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/PersonalArchive.swift#L544-L550) [显示依据](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L576-L586) [加入核对](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L541-L546) |
| NP-022-BACKUP-PENDING-SHOT | P1 | 已修待验 | 内置截图收录失败提示「原文件已保留」，这些可能仅存于 captures 的图片不在备份清单内，也未提醒用户另存。Mac 合成库有无索引各一轮，统计、完整备份、预览及取回均只有 media 对照图。识别未入库原件，提示位置、遗漏范围和另存办法，避免自动带出取消或未经确认的图片。验补录后不重复。 145 修订。备份前比对私有截图与入库原件，提醒另存未收录的资料。 | [保留](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayOwner.swift#L517-L536) [识别原件](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ExistingLibrary.swift#L89-L111) [清单](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/PersonalArchive.swift#L166-L172) [完成提示](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L512-L518) |
| NP-022-SETTINGS-SELECTION | P1 | 已修待验 | 从设置返回仓库会用旧坐标覆盖已重新定位的选区。Mac 离屏原生编辑器运行导航回调，「甲乙丙」选乙，模拟侧栏前插「新」并正确重定位后返回，选中甲，退格得「新乙丙」。未改正文时多选甲和丙也只剩甲。按文档版本保留当前有效选区，含多选，勿重放失效坐标。整窗复测前插、替换、撤销、中文组字及用户重新点击。 145 修订。返回时保留正文编辑器已调整的选区，字段编辑器另核对目标、文字和组字。 | [保留编辑器](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/SettingsView.swift#L133-L153) [恢复选区](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/MainWindowNavigation.swift#L148-L184) [正文重定位](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/NotebookTextEditor.swift#L1487-L1526) |
| NP-022-COPY-BETWEEN-MODULES | P1 | 已修待验 | 语音整段与截图原图异步复制各自记录点击顺序。先点语音再点原图，语音先返回时原图复制静默放弃，粘贴得到旧文字。Mac 独立剪贴板运行原图复制并模拟语音写入，两种次序均可让先发请求胜出，同模块对照后点生效。按剪贴板统一记录意图，核对两种完成次序、后次失败和外部应用插入复制，避免误贴私人内容。 145 修订。共用每块剪贴板的请求顺序，后续操作和外部变更会阻止迟到写入。 | [语音意图](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneVoice/VoiceModule.swift#L406-L415) [文字写入](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneVoice/VoiceSurface.swift#L246-L274) [原图意图](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveActions.swift#L32-L56) [结果](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L948-L958) |
| NP-022-TRAY-RESTORE-SOURCE | P1 | 已修待验 | 原图已缺失，仓库仍显示「恢复到托盘」并报成功。Mac 临时库收起合成图后将 media 原图移出，恢复返回成功，托盘出现该编号却读不出原图。恢复前核实对应文件仍可用，区分缺失、替换和暂时不可读，失败不改变可见性。验恢复文件后重试、到期和删除并发。 145 修订。恢复操作先核查原件可用性，拒绝缺件时的假成功。 | [准入](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayModule.swift#L1596-L1624) [返回值](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayModule.swift#L1625-L1631) [界面](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L981-L990) |
| NP-022-AUTOMATION-RETRY | P1 | 已修待验 | 首次申请自动化权限时若播放器或浏览器恰好退出，程序已记作申请过。Mac 隔离状态机模拟未询问、目标退出、目标重开后仍未询问，重试只打开设置，原生请求累计仍为一次。按重新读取的状态区分未询问与明确拒绝，保留首次申请入口。复测退出时点、连续点击、已授权和拒绝后跳转。未改真实权限。 145 修订。目标重开后按实时未询问或明确拒绝分别处理，不因重试重复申请已授权项目。 | [入口](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/MainWindowPermissions.swift#L103-L113) [旧标志](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductPermissions.swift#L465-L467) [申请](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductPermissions.swift#L518-L535) [目标退出](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductPermissions.swift#L618-L646) |
| NP-022-SHOT-BURST-NOTICE | P1 | 已修待验 | 同一取景会话连续拍两张，第一张入库前第二张已交付，两次收录共用提示版本。Mac 隔离实测真实区域取景控制器，替换权限和图像来源，两次独立选区交付合成图。临时库先阻塞第一张，再只拒绝第二张。第一张成功清空提示后，第二张失败被忽略，仓库只有一张。串行对照有警告，故障解除重开可补录。按交付顺序区分结果，验正逆完成、连续失败和后续权限提示。 145 修订。按图像实际交付顺序归属收录提示，不让较早结果盖住新一张。 | [交付](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Dependencies/riftlet-filtered-InteractiveScreenshotController.patch#L296-L304) [连续取景](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayOwner.swift#L423-L456) [提示版本](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TrayOwner.swift#L511-L536) |
| NP-022-SHOT-PREVIEW-QUEUE | P2 | 已修待验 | 截图仓库快速翻过大图再打开详情，已经离屏的缩略图仍可能排在详情前面。源码确认视图取消后独立任务和串行队列仍整图读取、核验、解码和写缓存。只保留仍有使用者的排队任务，优先当前大图。阻塞首项后排队 50 张并取消 49 张，核对读取次序及同图双请求只取消一方。 145 修订。撤掉离屏请求，优先派发当前详情，同图多订阅互不打断。 | [视图](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L1359-L1373) [串行队列](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchive.swift#L151-L155) [解码](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchive.swift#L307-L335) |
| NP-022-SHOT-PAGE-RETRY | P2 | 已修待验 | 载入更早截图失败后原位重试，读到最后一页仍提示「暂时无法读取更早截图，请重试」，重试按钮却已消失。源码确认成功只追加内容和更新分页状态。让分页错误随对应重试成功清除，保留更新的复制、导出提示。验末页、切换搜索和重复失败。 145 修订。分页重试成功时只清除本次分页错误。 | [显示](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L408-L410) [续载](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L719-L740) [按钮](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/ScreenshotArchiveView.swift#L790-L794) |
| NP-022-RESTORE-REFRESH | P2 | 已修待验 | 取回副本后在「可备份资料」点刷新，会清掉上次结果和可加入的文字来源，统计结束后「加入当前笔记和待办」及「在访达中查看」都消失。刷新只更新统计，保留已有副本入口，加入前重新校验。验刷新成功、失败、文件被移动及再次取回。 145 修订。刷新统计保留已取回的副本，加入前再核对状态。 | [刷新](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L302-L317) [清空](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L340-L351) [入口](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L786-L809) |
| NP-022-RESTORE-SNAPSHOT-DATE | P2 | 已修待验 | 把取回的副本再次作为来源，预览唯一日期会变为取回日。Mac 临时清单原日期为 2021 年 2 月 1 日，内容未改，取回后再预览却成了本次操作日，容易把旧资料当新备份。分别保留并标注原备份时间和取回时间。核对旧清单、仅取文字以及多次中转。 145 修订。分别记录原始快照时间和取回时间，兼容旧清单。 | [预览](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/PersonalArchive.swift#L392-L396) [新清单](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/PersonalArchive.swift#L549-L551) [日期](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/NearpaneDataPanel.swift#L623-L631) |
| NP-022-MODULE-PROTECTED-TOGGLE | P2 | 已修待验 | 配置受保护时全局有只读提醒，卡片仍允许点启用，开关弹回且具体失败原因被隐藏，卸载也到确认后才拒绝。源码确认把拒绝视作已改未存，随后因两份值相同隐藏提示。预先禁用不允许的动作并说明恢复方式，保留可用操作。验损坏配置、新格式、内置项和已安装项。 145 修订。按配置保护状态禁用写操作，保留允许的停用、浏览和恢复。 | [只读](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneCore/HostSession.swift#L215-L230) [控件](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ModuleManagementView.swift#L760-L787) [失败分类](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ModuleSwitchCoordinator.swift#L159-L168) [提示过滤](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ModuleSwitchCoordinator.swift#L23-L29) |
| NP-022-CAMERA-CANCEL-ORIGIN | P2 | 已修待验 | 最小化竖板只留截图键，关闭 Dot，默认区域取景。Mac 隔离几何实测长轴 240 pt、可见高 124 pt，原相机中心纵坐标 62。取景后两档滚动位置的取消键范围分别为 63 至 119 和 5 至 61，原位再点均落在缝隙。182 和 240 高对照命中。保持切换前后中心可点，以实鼠标验单键、双键、两侧和各默认模式。 145 修订。最短分页单相机布局让原相机与取消按钮的中心重合。 | [原位要求](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/design/NEARPANE-VISUAL-AUTHORITY.md#L13) [布局](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneCore/AdaptiveWorkbench.swift#L58-L98) [滚动](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/DomainButtonBoard.swift#L133-L169) [取消](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneTray/TraySurface.swift#L322-L353) |
| NP-022-GLASS-EDIT-DISPLAY | P2 | 已修待验 | 主窗口在 B 屏、侧栏首选 A 屏时，窗口材质使用 B 的值，外观滑块读写 A，界面没有标明正在改哪块屏。首选屏断开后还会改用首屏。明确标出编辑对象及预览位置，允许不移动侧栏直接选屏。源码已核，待接双屏用不同透明度验证跨屏、拔插和重新打开。 145 修订。主窗口编辑按窗口当前所在显示器处理。 | [窗口](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/SettingsView.swift#L74-L87) [选屏](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/WorkspaceDisplaySettings.swift#L38-L49) [保存](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/PaneAppearanceSettings.swift#L47-L61) [预览](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/SettingsPreviewExposure.swift#L30-L37) |
| NP-022-VOICE-SETTINGS-HANDOFF | P2 | 已修待验 | 麦克风被拒后，语音板和权限页直接打开系统设置，忽略打开结果，也没有通知侧栏临时让位。源码确认单独从这里进入时，跳转失败没有反馈，展开侧栏可能遮住权限开关。复用权限页的让位和失败恢复。用模拟授权验两个入口、打开失败、系统认证、返回及无关的设置访问。 145 修订。打开权限页时沿用设置交接与返回路径。 | [侧栏](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneVoice/VoiceSurface.swift#L351-L358) [权限页](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneVoice/VoiceInputSettings.swift#L191-L207) [状态](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductPermissions.swift#L78-L97) [让位](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/DisplayPanels.swift#L40-L48) |
| NP-022-UPDATE-PREFERENCE-TEXT | P2 | 已修待验 | 启动后尚未检查更新时切换每日检查或自动下载，设置下方会出现反向说明。Mac 用本地替身驱动原更新逻辑，关闭检查后仍显示每天自动下载，起始关闭再开启则显示检查已关闭，三组开关均复现。用实时偏好生成说明，保留真正的检查结果和已暂存更新提示。验双向切换、重开和下载中改选。 145 修订。尚无检查结果时随偏好动态生成说明，保留实际下载和暂存状态。 | [初始文案](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/ApplicationUpdater.swift#L104-L113) [切换](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/ApplicationUpdater.swift#L181-L195) [刷新](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/ApplicationUpdater.swift#L429-L436) [显示](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneHost/ApplicationUpdater.swift#L582-L600) |
| NP-022-FEEDBACK-RETRY-BLOCKED | P2 | 已修待验 | 已确认发送的反馈首次投递前若暂时读不到本机凭据，恢复后仍无重试正文入口。Mac 临时库、内存凭据和本地接收器实测，首次受阻且尝试数为零，刷新只有查状态，重开仍受阻，下一条可送达。保留原编号，区分首次未发、已尝试与删除中，提供明确的重试或取回草稿操作。无真实发送。 145 修订。仅允许首次尝试前受阻的已确认反馈按原编号重试，数据库原子校验，取消和删除优先。 | [投递和查询](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductFeedbackSettings.swift#L256-L286) [可用操作](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Sources/NearpaneUI/ProductFeedbackSettings.swift#L510-L524) [依赖版本](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Dependencies/domains.lock.json#L181-L185) [队列组件](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/Dependencies/domains.lock.json#L300-L305) |
| NP-022-DOT-DOWNLOAD-CONTEXT | P2 | 已修待验 | Dot 在同一个网页内从会话 A 切到 B，A 的附件下载结果可能出现在 B 顶部，提示重新下载却没有对应附件。离线模拟两个不同的 Dot 编号，旧下载中断后 B 收到提示；完整换页对照无提示。区分会话切换与同会话消息定位，验成功、中断、返回与并发。待用内嵌页核对实际路由。 145 修订。区分切换 Dot 与同会话消息定位，离开后过期下载结果不再显示，保留在线实测。 | [归属](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/scripts/dot-chromium/main.cjs#L504-L534) [提示](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/scripts/dot-chromium/main.cjs#L537-L544) [会话切换](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/scripts/dot-chromium/main.cjs#L698-L710) |
| NP-022-RAIL | P1 | 回归 | 缩略图悬停与空间变化使侧栏反复缩放，竖排两板不齐，短栏截断按键。缩略图预留、竖向共用档位、完整键滚动和紧凑间距。按可用区过滤无关窗口。双列宽度不足改为单列，上下停靠按实占高度避让。核对连续悬停、截图接管、无相机双键、受限拖宽和解除限额恢复。 | [L12][迭代022] |
| NP-022-BOARD-DRAG | P1 | 回归 | 普通按钮板无法纵移，竖板与呈现板出现多余短条。留白拖动、分屏保存、无明示短条的边缘缩放。检查手势取消、误点与重新打开。 | [L13][迭代022] |
| NP-022-SCREEN | P1 | 已修待验 | 切换屏幕时面板缩小或局部闪现。统一提交原生外框、玻璃与内容布局。系统状态未知时保留有效预留，切换桌面丢弃旧读取，同屏 Dock 显隐保留展开工具。复测不同缩放、负坐标与连续往返，真实多屏和 Space 转场需现场核对。 | [L14][迭代022] |
| NP-022-MODULES | P1 | 回归 | 模块页丢失卡片层次，启停和移除后的分组难辨，向后拖一位不生效。复核卡片排布、真实安装状态、奇偶与相邻移动，检查示意图隐私和语音准备入口。缺包恢复键计入序号，支持直接停用。复测窄卡片、恢复与历史入口互不误触。 | [L15][迭代022] |
| NP-022-ARCHIVE-SCROLL | P1 | 回归 | 语音滚动反复刷新导航，清空搜索偶发回顶。510 pt 云端窄窗进入搜索后还曾偏移 2 pt。850 pt 长段的首次匹配也曾在布局后回顶。由列表在同一轮布局中优先恢复阅读位置，其次按首个匹配的字形定位，编辑器仅标色。没有书签且首处命中在首屏时对齐起点，手动查找才播放定位提示。截图仓库滚动扫描全部记录。导航与滚动位置分开，首帧恢复段内位置，按可见标识查询截图。复测连续搜索、滚动后立刻筛选和长列表定位。 | [L16][迭代022] |
| NP-022-VOICE-DAYS | P1 | 回归 | 同日时间组有线，跨日反而无分隔，收藏、搜索与设置混杂。分隔随自然日期，日内保留时间层次，核对明暗色、窄窗、空态、检索和收藏。 | [L17][迭代022] |
| NP-022-WRITE-TODAY | P1 | 回归 | 回到末尾仍在历史日期或旧选区输入，末尾换行与空段让新一天不可见。续写直接恢复真实输入焦点并显示新日位置，不提前写入空白段，不重标历史日期。复测首个回车、中文输入、撤销和历史编辑。 | [L18][迭代022] |
| NP-022-RAIL-PROOF | P1 | 回归 | 原验收用旧间距判断两键和三键，提前终止后续全屏检查。按现行紧凑布局逐一比对两个方向的实际中心、56 pt 命中区和相机位置。d98abf58 云端台前调度 8 张展开画面逐张核对未见遮挡，测试后设置已恢复。Mac 上用真实缩略图位置核对未显示面板的 AppKit 外框，9 次交叠数均为 0。 | [L19][迭代022] [画面](https://github.com/haohongfei2001-png/nearpane/actions/runs/51956906968) |
| NP-022-BOARD-HELP | P2 | 回归 | 截图等功能键的辅助名称在帮助文字中又出现一次。模块、更多、Dot 和取景键移除重复项，保留图标、辅助名称和动作。Mac 验证名称、按钮角色、命中范围及开关行为，未替用户开启旁白。 | [功能键](https://github.com/haohongfei2001-png/nearpane/commit/814c56ef) [Dot 与复测](https://github.com/haohongfei2001-png/nearpane/commit/951fc14b) |
| NP-022-JOURNAL-TAIL | P0 | 回归 | 恢复副本写入失败后，外部程序补完半行或继续追加，重开会把已隔离的修改重新写入正文或待办。记住原始字节长度与摘要，连同依赖它的后续记录一起隔离。正常打开、只读查看、救援导出和重试保存沿用相同判断。独立的新编辑仍可恢复。复测追加、缺末尾换行、补完半行、镜像失败重开及救援导出。 145 修订。补查日志末尾换行变化、主文件损坏而旧副本仍可读、随后独立编辑恢复。 | [L20][迭代022] |
| NP-022-NOTE-BASE | P0 | 回归 | 另一窗口整理日志后，显示相同的组合字符可能占用不同数量的 UTF-16 单元，沿用旧位置会写错字。在重新接受外部整理结果前逐条比对原始文字单元，有差异则保留本地未保存内容和磁盘原件。 | [L21][迭代022] |
| NP-022-NOTE-NOTICE | P1 | 回归 | 外部稿已另存，紧接的重试或重开却会让提示消失。让提示随快照保存，用户确认后才清除，保留另存文件。 | [L22][迭代022] |
| NP-022-WRITING-REPLACE | P1 | 回归 | 两处同时输入，输入法或系统纠错替换光标以外的词时，可能改到旧位置。同步后重定位指定范围，目标已被改写时停止。正在组字时保留系统的输入坐标。已测重复词的前插和后插，仅记录区间与长度。变动链中断或超过 64 次时停止旧范围替换。 | [L23][迭代022] |
| NP-022-VOICE-JOIN | P1 | 回归 | 同一段话由多次录音组成，直接复制显示的文字却搜不到，英文自动空格也会漏查。按段核对显示文本，默认只查正文。收藏和可选历史使用相同匹配规则。忽略大小写、首尾空白及全半角，按原文位置高亮。检查中英文、跨段排除、双向翻页和大量近似候选。 | [L24][迭代022] [检索](https://github.com/haohongfei2001-png/nearpane/commit/df524d86) |
| NP-022-VOICE-UNDO | P0 | 回归 | 采用已存版本或读到外部改写会重置撤销管理器。再次输入时重复开启登记触发原生异常，编辑和退出验收中断。两种重置均恢复登记状态，仅在记录可还原录音归属的编辑时开启。跨录音边界删字或整段清空再撤销，屏幕文字正确，重开与导出却把正文分给了错误的录音。按录音恢复文字归属，近期编辑跨搜索保留。核对保存、撤销、重做、外部改写、重新读取和逐条导出。 | [仓库验收][仓库022] |
| NP-022-VOICE-CONFLICT | P0 | 回归 | 仓库修改保存冲突会阻止退出，但另存草稿漏掉这段文字。筛选后丢失入口，退出重试清空已核对的版本。未保存的修改始终可见并可另存，重试保留核对结果。可采用已存版本或保存本次修改，只处理冲突片段，保留其他修订和独立草稿。新输入或仓库再次变化时停止采用。 | [仓库验收][仓库022] |
| NP-022-VOICE-BROWSE | P1 | 回归 | 编辑时收藏和新转写迟迟不更新。翻页中断阅读，搜索会把旧稿当正文并自动展开历史。保持正在编辑的行，独立更新其他内容。按需续载，默认只查正文，历史另选并按条展开。检查长文定位、中文组字、连续刷新和清空搜索。 | [仓库验收][仓库022] |
| NP-022-TASK-FIND | P1 | 回归 | 清空后旧编辑器可能保留高亮，移除行时同步清理并核对当前可见行。搜索长待办只能筛出整行，后半段重复出现的词仍要手动寻找。与记事本共用匹配规则，显示计数并逐处定位，不改光标和正文。检查全角、跨行、清空搜索和返回位置。 | [仓库验收][仓库022] |
| NP-022-SHOT-ACTIONS | P1 | 回归 | 截图的常用动作依赖放大或菜单。网格和列表直接提供复制、放回托盘和导出。核对拖拽、预览、失效原图及删除中的记录。 | [仓库验收][仓库022] |
| NP-022-TRAY-RESTORE | P1 | 回归 | 删除等待拖动释放原图时，旧的恢复入口仍可把同一图片放回托盘。从确认到删除结束停用恢复，异步查询返回再核对同一记录与会话，取消删除后可重新恢复。 | [L26][迭代022] |
| NP-022-JOURNAL | P0 | 回归 | 外部增量与未编辑记录匹配，恢复副本写失败时，退出曾误报成功并在重开后覆盖原文。保留外部原件、隔离原日志及其追加内容，镜像失败保留重试。旧版遇到新隔离快照会拒写，确认保存后恢复兼容。另见 NP-022-JOURNAL-TAIL 与 NP-020-DOWNGRADE。 | [L27][迭代022] |
| NP-022-WRITING-DELETE | P0 | 回归 | 主窗与侧栏同时编辑，旧选区已被另一端替换，此时退格或删除可能删掉邻字或回写旧全文。删除前同步到当前版本，选区消失即停止。验证直接删除、按词删除及原选区前新增文字。 | [L28][迭代022] |
| NP-022-NOTE-DATE | P1 | 回归 | 跨日原文原样替换会改变日期归属和撤销历史。以原生文本单元核对等值替换，保留日期、会话和撤销。 | [L29][迭代022] |
| NP-022-NOTE-CALENDAR | P2 | 回归 | 已清空日期仍可跳入下一天，首字符是回车时定位偏一行。日历按有效正文建索引，光标与日期标题共用换行定位。 | [L30][迭代022] |
| NP-022-NOTE-COPY-FIND | P2 | 回归 | 复制跨日文字后原样搜索，显示换行与存储正文不一致而漏查。同时识别两种文本，去重并映射回实际选区。覆盖真实回车、虚拟换行和多单元文字。 | [L31][迭代022] |
| NP-022-PANEL-EDIT | P1 | 回归 | 快速把宽高、透明度改回原值，先前异步写入可能覆盖最后操作或清除新预览。尺寸在串行保存时比较，拖动预览和释放分开，透明度编辑识别未完成保存。对照四边反向拖动、取消和恢复默认。 | [L32][迭代022] |
| NP-022-PANEL-HEIGHT | P1 | 回归 | 顶部或底部停靠时最小化后开板，已设高度被竖向按钮板的默认高度替代。保留停靠轴上的实际板高，单独约束按键。核对 192、170、100 pt 以及解除约束。 | [L33][迭代022] |
| NP-022-CAPTURE-DRAG | P1 | 回归 | 取景中拖出已有截图，目标应用仍被取景层覆盖。系统接管拖动后退出原取景，提前松手不退出，目标拒收不消耗原图。 | [L34][迭代022] |
| NP-022-PREVIEW | P2 | 回归 | 长图或超宽图在预览空白处也能放大，短轴可拖出无意义空白。以实际成像区域命中，只有超出视口的轴能平移。 | [L35][迭代022] |
| NP-022-TRAY-DEADLINE | P2 | 回归 | 浏览图片时跨过保存期限、改变保留时长后仍可点失效的恢复键。按记录、时限和操作刷新，失败重新核对资格，不更改原图或选择。 | [L36][迭代022] |
| NP-022-DOT-ACTION | P1 | 回归 | 长按回车关闭提示，按键连发可能触发同位置新出现的撤权重载。抑制状态按钮的重复键，保留新按键、鼠标和辅助操作。 | [L37][迭代022] |
| NP-022-SPLIT-RETRY | P1 | 回归 | 在两扇窗口的创建顺序与出现顺序相反时，重试曾让先出现的窗口换边。保留出现顺序和已确认比例，写入失败可重试，存在外部改写时不覆盖。Mac 临时原生窗口验证重试、重启、固定窗口及延迟采样。真实拖动另见 NP-022-SPLIT-RATIO。 | [41e9f189](https://github.com/haohongfei2001-png/nearpane/commit/41e9f189) |
| NP-022-SPLIT-RATIO | P1 | 已修待验 | 空间管理在首次读取延迟超过 2 秒时可能丢失分界拖动，窗口弹回均分。独立分支 1490203d 已修复。短拖动不再误记同向的大幅尺寸变更。延迟读数须与同一组合的边缘位移吻合，确认双窗位置后才保存。临时原生双窗延迟 2.15 秒、重启恢复及固定窗口分区通过。松手由测试回调模拟，真实鼠标拖动和第三方应用待现场验证。 | [L14][空间022] |
| NP-022-VOICE-LINES | P1 | 回归 | 长转写露半行，段间留白挤掉整行，缩小后看不到最新一句。实际视口扣除段高和段间距，跟随最新时重新定位，选字或翻阅时保留阅读位置。Mac 合成转写核对变窄、变矮、选字、长段后接短句和双键位置，未用麦克风。 | [L17][语音022] |

### 启动、权限与模块边界

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-021-GRANT | P0 | 已修待验 | 预览曾把录屏授权绑到旧签名。分清调用组件、旧副本和用户首次确认，覆盖更新、重开、撤权后实际截图。 | [L174][双板] |
| NP-021-START | P1 | 回归 | 首次打开可跳过、补开，升级不重放。测一分钟内用鼠标完成并找回一项内容，授权不反复弹出。 | [L183][双板] |
| NP-020-START | P1 | 已修待验 | 首次安装、重装、双副本与登录启动受限时，区分占用、损坏、拒绝。计冷开到可操作时间，追踪 NP-016-STARTUP-RESPONSIVENESS-001。 | [L259][系统] |
| NP-020-EARLY-RESCUE | P1 | 已修待验 | 配置或库在启动前损坏时，仍能从界面隔离故障模块并只读取回健康资料。 | [L222][风险] |
| NP-020-START-OPTIN | P1 | 已修待验 | 主配置缺失、版本过新或部分资料残存，重开不能重放首装预设或覆盖旧文件。 | [L314][启动] |
| NP-020-RETIRED-CONFIG | P1 | 回归 | 仅隔离无效的已退役外观字段。有效旧值、原件及现行严格校验应保留。 | [L313][启动] |
| NP-020-CLOCK-ORPHAN | P1 | 回归 | 主配置丢失或损坏时，核对独立时区的读取、保存、主动清空与重开。 | [L360][偏好] |
| NP-021-MODULES | P1 | 回归 | 模块页仅做启停、安装、排序和定位。检查无私人内容预览、播放或完成待办入口。 | [L181][双板] |
| NP-020-ISOLATION | P1 | 待核 | 分别模拟浏览器、播放器、索引、模型、后台服务故障和撤权。健康模块可写可退，恢复不重启已关闭项。 | [L223][风险] |
| NP-MODULE-REMOVE-001 | P1 | 已修待验 | Mac 临时环境已核对历史签名音乐模块移除，中断后重开不自动安装，可重试。仍需在候选签名宿主验证启停、归档连续读取及重装。 | [L422][回归] |
| NP-011-OFFLINE-MODULE-001 | P1 | 已修待验 | Mac 临时环境读取 132、133、134、136、139、140、141 的签名截图模块，离线有效包可用，改动资源被拒。141 使用合成 142 目录。另验恢复后单击切换。保留正式候选升级后断网冷开及提示核对。 145 修订。补上 143 正式截图资源的字节数和摘要，升级时校验旧签名、原包与资源，不放宽完整性验证。 | [L423][回归] |
| NP-013-AX-GRANT-OCCLUSION-001 | P2 | 已修待验 | 拒绝、撤销和重授权时侧栏不遮住系统权限页，返回后恢复工作。 | [L425][回归] |
| NP-020-RESCUE | P2 | 回归 | 移除手动预约后，同构建连续两次启动中断仍可自动救援并只读诊断。 | [L246][减法] |

### 退出、升级与窗口

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-020-EXIT | P0 | 已修待验 | d98abf58 在两套系统中，全屏返回和关闭目标分别通过 6 项，退出清理完成。Mac 原生全屏恢复控件另测通过。保留外部应用移窗或换路径、权限撤销和实际升级后的重开复核。 | [L204][退出] [26.7.3](https://github.com/haohongfei2001-png/nearpane/actions/runs/51961088519) [27.0.1](https://github.com/haohongfei2001-png/nearpane/actions/runs/51963452141) |
| NP-010-QUIT-UPDATE-BLOCK-001 | P0 | 待核 | 云端 macOS 26.7.3 和 27.0.1 关闭台前调度时，最小化和退出各通过 8 项。开启后，不启动 Nearpane 时 AppKit 和辅助功能均未确认最小化，启动后同样失败，两组清理均完成。Mac 独立程序的两次后台窗口对照也失败。当前证据不足以归因于 Nearpane。需在开启状态下确认真实最小化后复测退出和升级。 | [L414][回归] [26.7.3](https://github.com/haohongfei2001-png/nearpane/actions/runs/51961088519) [27.0.1](https://github.com/haohongfei2001-png/nearpane/actions/runs/51963452141) |
| NP-020-QUIT-UNCHANGED | P0 | 回归 | Mac 已验偏好写入被拒后退出不会强写，真实模块修改仍保存。另验暂存安装与普通退出相互独立、失败重试、迟到的保存完成不会误关宿主。保留候选退出安装复核。 | [L347][用户选择] |
| NP-020-FEEDBACK-LIMIT | P0 | 回归 | Mac 复测含头部的 UTF-8 草稿在 131,072 字节时可保存，多 1 字节时连续两次退出均保留编辑。中文和表情长文可完整复制，旧的丢弃确认无效，缩短可保存，未发请求。 | [L348][用户选择] [边界用例](Tests/NearpaneUITests/ProductFeedbackTests.swift) |
| NP-020-UPDATE-ROLLOUT | P1 | 待核 | 以实际正式包升级到候选，再用候选退出升到私有后继。覆盖跨版、满盘、中断、取消、失败重试及资料与授权回读。 145 修订。加入正式 143 签名基线和关闭且未固定的新增空间管理项校验，拒绝覆盖旧偏好。 | [L261][系统] |
| NP-020-INCIDENT | P1 | 待核 | 用隔离源模拟启动事故，区分分批、手动、直下与已暂存包。验证停推、告知和更高版本修复。 | [L219][风险] |
| NP-020-PREFLIGHT | P1 | 已修待验 | 去掉重复预检后，核对请求失效、异步收尾期间的新增编辑及取消安装后继续编辑。 | [L243][减法] |
| NP-020-STORAGE-EXIT | P1 | 已修待验 | 大目录只读统计不挡退出或安装。真实备份和取回仍需完成或安全取消。 | [L244][减法] |
| NP-020-FEEDBACK-EXIT | P1 | 已修待验 | 反馈排队、查询、删除失败不否决退出。保护未保存草稿与正在写入的更改。 | [L256][系统] |
| NP-AVOIDANCE-CROSS-DISPLAY-001 | P1 | 待核 | 单屏临时桌面通过应用窗口总览和调度中心后正常退出，两窗保留当前位置，未回写旧布局。macOS 27.0.1 开启与关闭台前调度均通过，26.7.3 仅完成关闭场景，开启场景三次未分到执行机。真实混合缩放、跨屏及拔插另验。 | [L416][回归] [27.0.1](https://github.com/haohongfei2001-png/nearpane/actions/runs/51963456072) [26.7.3](https://github.com/haohongfei2001-png/nearpane/actions/runs/51961084355) |
| NP-014-EDGE-CLEARANCE-AND-ANCHOR-001 | P1 | 已修待验 | 核对四边切换、顶部贴合、全屏避障和缩略图动态间距，保留用户宽度与锚点。 | [L419][回归] |
| NP-020-UPDATE-FOCUS | P2 | 回归 | 主动检查只定位一次，发现、准备及失败提示不抢走当前页面或焦点。 | [L372][恢复] |

### 备份、取回与历史

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-020-DOWNGRADE | P0 | 已修待验 | 手动用 140、141 打开 022 未解决的冲突副本会把隔离稿回放进正文。此类快照采用旧版可识别为不支持的格式，阻止误写。先在新版修复副本、确认提示并完成正常快照，再交给旧版。已核对读写组件往返及原件保护。完整应用及独立截图索引仍需另验。 | [L218][风险] [修复](https://github.com/haohongfei2001-png/nearpane/commit/ce4e2ec3) |
| NP-020-RESTORE | P1 | 待核 | 临时资料已验取回到独立副本、已有笔记不被覆盖、截图索引含已提交的 WAL 数据。仍需在两台 Mac 间核对目标冲突预览、继续编辑和恢复范围。 | [L220][风险] |
| NP-020-DATA | P1 | 已修待验 | 验低空间、复制中数据库写入、重试与完整回读。核对独立时区、修改和主动清空。 | [L258][系统] |
| NP-020-BACKUP-PREFS | P1 | 已修待验 | 跨机取回避让、截图时长与默认模式，不继承旧窗口位置、权限、登录或演示时段。 | [L304][截图] |
| NP-020-ERASE | P1 | 待核 | 区分停用、清空、卸载和退出账号。用标记样本逐类核查原件、派生文件、录音、会话与缓存。 | [L225][风险] |
| NP-020-HISTORY | P1 | 回归 | Mac 临时目录复测默认关闭、同日去重、跨 UTC 日期留三份。停用不删已有文件，清理保留手改副本和无关文件。保留停用后重开不再生成的复核。 | [L245][减法] [清理用例](Tests/NearpaneHostTests/PersonalArchiveTests.swift) |
| NP-020-HISTORY-OPT-OUT | P1 | 回归 | 无权访问历史目录时，暂停与关闭应可区分。核对恢复权限后仍保持用户已关闭的选择。 | [L331][资料] |
| NP-020-HISTORY-VERIFY | P1 | 回归 | 同名手改、自动副本去重、跨日过期与重开只影响可确认的自动副本。 | [L369][恢复] |
| NP-020-BACKUP-ISOLATION | P2 | 已修待验 | 区分旧目录占用与截图索引故障，验证完整备份失败后可单独导出文字并说明排除项。 | [L332][资料] |
| NP-020-HISTORY-DAY | P2 | 回归 | 按 UTC 分日，覆盖跨时区与七日保留边界，不改旧文件名。 | [L305][截图] |
| NP-020-BACKUP-CANCEL | P2 | 回归 | 等待保存时取消备份，区分取消与保存失败，释放传输状态并允许立即重试。 | [L373][恢复] |

### 记事本与待办

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-NOTE-SEARCH-FOCUS-001 | P0 | 回归 | d98abf58 开发包在系统拼音下直接进入和切回搜索各 5 次，首击焦点均留在搜索框。与文本编辑交替输入后，退出再启动进程，全文与退出前一致。保留真实组词、选区及切板复核，待办另计。 | [L415][回归] [拼音](https://github.com/haohongfei2001-png/nearpane/actions/runs/51961079739) |
| NP-021-FOCUS | P1 | 已修待验 | 侧栏与仓库双向首击、搜索、切板和中文组词联验，沿用 NP-NOTE-IME-COMPOSITION-001。 | [L185][双板] |
| NP-020-TASK-FOCUS | P1 | 已修待验 | 联合测试曾出现待办延迟挂载、连续新增两项首键仍落在原行。d98abf58 联合验收及三轮复测均通过。保留切应用、真实组字、清空搜索再新增、撤销和重开后的首键与落盘核对。 | [L262][系统] |
| NP-010-NOTE-BODY-VISIBILITY-001 | P1 | 待核 | 主窗口往返时同步采样窗口层级、编辑焦点和可见正文，排除帧间空白。 | [L421][回归] |
| NP-020-TASK-SAVE-ROUTE | P1 | 回归 | Mac 临时资料中阻断主文件写入，退出与更新均检测到未保存待办。另存包含已存及未写入两条，未清除待保存状态。修复路径后重试并重开，两条都在。 | [L349][用户选择] [拒写用例](Tests/NearpaneUITests/QuickNotesShutdownTests.swift) |
| NP-020-NOTE-LEGACY | P1 | 回归 | v6 旧字段缺失或类型异常时，只读导出可核验的笔记和待办，原件与日志不回写。 | [L327][资料] |
| NP-020-NOTE-ISOLATION | P1 | 回归 | 笔记和待办任一组损坏时只导出另一完整组，归属不明的增量不送入编辑。 | [L328][资料] |
| NP-020-TASK-REDO | P2 | 回归 | 重做删除不删撤销后重新编辑的待办，无关编辑也不应阻断原重做。 | [L351][用户选择] |

### 截图、原件与草稿

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-SCREENSHOT-NATIVE-EXPERIENCE-001 | P1 | 待核 | d98abf58 窗口截图和连续 6 轮区域截图通过。整屏仍有未确认归属的光标层，单显示器整屏无法稳定定位选择器，两个场景均发出 0 个事件。保留整屏、混合缩放、跨屏拖动、帧间停顿和系统级鼠标操作验收。 | [L417][回归] [实测][二轮022] [复测](https://github.com/haohongfei2001-png/nearpane/actions/runs/51956906968) |
| NP-TRAY-DRAG-CRASH-001 | P1 | 待核 | 拖动持有原件时连拍刷新，覆盖取消、目标拒收和延迟回调。保留旧堆损坏诊断，未复现不视为查明。 | [L420][回归] |
| NP-WAREHOUSE-SCREENSHOT-001 | P1 | 已修待验 | 在签名包实做连拍、手动滚动、新图到达与放大原图后收起，保持原浏览位置。 | [L424][回归] |
| NP-020-REATTACH | P1 | 已修待验 | 结果未知时由本人确认重试并重新选目标，真实草稿不重复附加、不误投、不自动发送。 | [L249][减法] |
| NP-020-CAPTURE-STOP | P1 | 已修待验 | 停止或取消监听时目录与授权文件可能同时不可写。复测重连、重启风险提示、恢复和原图保留。 | [L300][截图] |
| NP-020-SHOT-DELETE-RETRY | P1 | 已修待验 | 临时截图混合批次中只重试移动失败的原件，筛选往返未扩大删除范围。跨页失败后追加全选、换查询或收起原图仍需连贯复测。 | [L301][截图] |
| NP-020-TRAY-DURATION | P1 | 回归 | 截图时长与退役文件板字段隔离。核对限时、不限时、截断和未来格式，保留旧值与原件。 | [L302][截图] |
| NP-020-DRAFT-MODULE | P1 | 已修待验 | 草稿附两图后停用、重连和切库，核对附件顺序、撤销、原图缺失提示与不自动上传。 | [L303][截图] |
| NP-020-SHOT-START | P1 | 已修待验 | 截图库损坏不挡主资料。整包启停时核对锁、模式及索引校验，拒绝第二写者。 | [L318][启动] |
| NP-020-SHOT-ENTRY | P1 | 回归 | 升级保留已关闭的内置取景。修改模式或开启拍摄不连带打开系统收录。 | [L329][资料] |
| NP-020-SHOT-ARCHIVE-PREF | P1 | 已修待验 | 拍摄偏好异常时历史可浏览，重装、签名升级和主动恢复均保留原件。 | [L330][资料] |
| NP-020-SHOT-REPAIR | P1 | 回归 | 空、缺字段及截断文件可先保留再恢复。未知格式或不可写时不覆盖。 | [L371][恢复] |
| NP-020-CAPTURE-STATUS | P2 | 回归 | 正常态不堆叠状态标签。失败、未知结果及待用户处理的动作可见可恢复。 | [L248][减法] |
| NP-020-TRAY-LEGACY-SOURCE | P2 | 回归 | 只从历史认可的配置来源迁移时长，现行关闭值优先，不误读无关文件。 | [L361][偏好] |

### 语音、隐私与跨板操作

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-021-RAIL | P0 | 已修待验 | 143 内置中英文引导漏写取景板右键暂停。核对模拟收音时两、三、四键的状态提示、菜单命中与键位稳定。 022 中英文内置引导补充取景键占用波形时的暂停菜单，保留 143 原始验收记录。 | [L175][双板] [L30][复用022] |
| NP-021-VOICE | P0 | 已修待验 | macOS 27.0 不同进程的中文模型就绪状态有差异。主测试和单独编译的回放进程分别准备后通过。清晰、加噪和冷重开已验。正式宿主首次准备、真实输入及设备切换待验。 | [L176][双板] [L27][复用022] [回放](https://github.com/haohongfei2001-png/nearpane/commit/d98abf58) |
| NP-020-VOICE-DRAFT | P0 | 已修待验 | 在 Mac 临时库拒绝草稿写入，第二段保存成功未清掉第一段失败的新稿。另存、更新重试、重开两段和核对原文通过。保留完整签名应用切换资料和退出受阻后的恢复核验。 145 修订。退出期间仓库写入可能带入第二份草稿，归档提交后再次等候草稿落盘。 | [L316][启动] [拒写用例](Tests/NearpaneUITests/QuickNotesShutdownTests.swift) |
| NP-020-SAYTILE | P1 | 回归 | Mac 仅用静音和合成文件。清晰、加噪各 3 份，6 次文字与音频开头核对及独立进程重开通过。原音重试、分页整段复制及草稿另有分项覆盖。未启用麦克风。 | [L317][启动] |
| NP-020-VOICE-BACKUP | P1 | 已修待验 | 跨机复核默认排除、按次选转写或原音、未完成转写、缺音及截断标记。草稿另存只含文字。 | [L221][风险] |
| NP-020-VOICE-RESIDUE | P1 | 回归 | 主库缺失时不加载、重建或删除孤立日志。异常路径应保留原件并允许取回健康内容。 | [L315][启动] |
| NP-020-PAUSE | P1 | 已修待验 | 普通暂停与演示分别检查隐藏、收录、采集和恢复。锁屏、睡眠及重连后不补录演示期间的内容。 | [L260][系统] |
| NP-020-PRIVATE-RECOVERY | P1 | 已修待验 | 演示模式恢复操作不暴露私密内容。退出检查前后均可结束演示再重试。 | [L350][用户选择] |

### dot、登录与附件

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-021-DOT | P0 | 待核 | 143 登录后头像在 236 × 153 pt 盖住输入框。022 分开操作区与输入区，消息和草稿调整至 14 px。Mac 签名组件沿用原会话，七档实测输入和九个按钮命中，消息可滚动。236 × 153、236 × 134 pt 下消息净高各 69、50 pt，58 pt 高时原提示条可能只给网页留下 2 pt。限制提示条高度，给网页保留至少 32 pt。多行草稿仅验隔离页。022 专项统一同文档导航与登录/同意页的 CSS 生命周期，避免重复样式或污染站内其他页面；Mac Electron 45.8.2 六档输入、消息滚动、单键提示条、同文档切换回归通过。真实账号发送、附件上传与网页收音仍分开签收。 | [L178][双板] [紧凑模式][紧凑022] [提示条](scripts/dot-chromium/fixture.py) |
| NP-021-DOT-KEYCHAIN | P1 | 已修待验 | 已在主线隔离登录资料并处理宿主退出后的进程清理。正式、预览和测试身份共存时仍需核对签名整包升级后的钥匙串归属、续聊和退出，不迁移或删除旧资料。 | [L200][钥匙串] · [原提案 #116](https://github.com/haohongfei2001-png/nearpane/pull/116) · [主线实现](https://github.com/haohongfei2001-png/nearpane/commit/126a9bcc8ac2d5a10709235ab5a06677c538bd44) |
| NP-020-DOT-UNSENT | P1 | 待核 | 分开核验保留登录、原页面、文字和附件。网页获麦权限后收起会关页，必须停止采集，风险提示不能证明保稿。 022 此前 Mac 隔离页验证带附件草稿在模拟失败、休眠、收起中保留，撤权或收起关页仍可能丢稿，重开明确提示。新增反例，离线模拟从普通页不刷新进入 Dot，下一次导航在提交前失败，旧页被隐藏，点重开未询问即重载。直接打开对话则保留旧页、询问一次，取消后不重载。复查同页切入、无恢复地址、菜单返回、后退、慢加载及卡顿时的确认和过期检查。 | [L224][风险] [L26][复用022] [保护条件](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/scripts/dot-chromium/main.cjs#L472-L501) [转场与失败](https://github.com/haohongfei2001-png/nearpane/blob/42f478e1ab56f156e27de458861e3c3bf92457be/scripts/dot-chromium/main.cjs#L698-L750) |
| NP-020-DOT-VOICE | P1 | 待核 | 022 仅允许可见且已就绪的 Dot 对话主框架申请音频，登录和加载时拒绝。Mac Electron 45.8.2 隔离测试（假设备、禁实际麦克风）完成 WebRTC 回环有解码包及录制字节、撤销/收起/模拟锁屏终止页面与恢复原安全链接。拒绝后续权限仍不能结束已存活的轨道，保留关闭授权页面的安全边界。真实服务收音、自然结束与打断待实测。 | [L288][主窗] |
| NP-020-DOT-LOGIN | P1 | 待核 | 实测 Apple 登录、必要确认、取消重试、通行密钥、重开及跨版续聊，主动退出后不自动登录。 | [L289][主窗] |
| NP-020-DOT-FILES | P1 | 待核 | 本地草稿与网页分测。真实上传、下载、取消、失败重试和落盘核验，未选择附件不误传。 022 并发成功不覆盖中断，随后独立重试可显示成功。 | [L290][主窗] [L26][复用022] |
| NP-020-DOT-BOARD | P2 | 已修待验 | 四边、多屏、最小化和全屏切换时只用内嵌网页，核对焦点、输入和独立本地草稿。 | [L287][主窗] |

### 播放器与歌词

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-011-LYRICS-TITLE-001 | P1 | 待核 | 中英文真实曲库按语种统计正确、错配和未匹配数量，接续 NP-015-LYRICS-COVERAGE-001。 | [L418][回归] |
| NP-011-LYRICS-VERSION-001 | P1 | 已修待验 | 区分录音版本及不同客串，复查切歌时稀疏元数据、封面与控件，不拼接前后曲。 | [L418][回归] |
| NP-011-LYRICS-CACHE-READ-001 | P1 | 已修待验 | 真实缓存断网重读，核对简体默认、原文切换与时间轴，拒绝错版绑定。 | [L418][回归] |
| NP-011-LYRICS-INDEX-LIMIT-001 | P1 | 待核 | 大曲库反复查询与切歌，对照索引上限附近的命中、遗漏和资源开销。 | [L418][回归] |
| NP-LYRICS-PERSISTENCE-001 | P1 | 已修待验 | 重开核对手选结果、来源和绑定，切换播放器或编辑歌词后保留用户选择。 | [L418][回归] |
| NP-011-LYRICS-TIMING-001 | P1 | 已修待验 | 核对播放、跳转和切歌时的逐行同步、空格与缩进，区分真正无时间轴的曲目。 022 悬停进度刷新服从下一歌词边界，短句不再等到下次固定刷新。 | [L418][回归] [L28][复用022] |
| NP-011-LYRICS-OFFLINE-MENU-001 | P1 | 待核 | 验断网菜单、离线阅读与恢复联网，不反复查询、误覆盖手选来源或卡住。 | [L418][回归] |
| NP-020-LYRIC-OPTIN | P1 | 回归 | 缺旧字段时保留关闭联网的选择，未知格式不覆盖，检查实际查询次数。 | [L326][资料] |
| NP-020-LYRIC-SAVE | P1 | 已修待验 | 格式未知时保留可核验的播放器与字号，不确定的目标暂停跟随，实测主动切换和重开。 | [L370][恢复] |
| NP-020-PLAYER-GUIDE | P2 | 回归 | 主动权限引导仅列适用目标，手动管理仍能看到已安装的播放器。 | [L333][资料] |

### 双板、设置与仓库

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-021-MATERIAL | P0 | 回归 | 阅读底色与描边已统一。对照同背景下的记事本、待办与侧栏，复核对比度与用户透明度。 | [L177][双板] |
| NP-021-INK | P1 | 已修待验 | 深浅外观和辅助模式下对照图标、选中、焦点与动效，实测系统偏好切换。 | [L179][双板] |
| NP-021-CONTENT | P1 | 回归 | 同板幅检查空白、长文、紧凑和编辑状态。正文留白统一，复制与收音仍可达。 | [L180][双板] |
| NP-021-LIBRARY | P1 | 已修待验 | 仓库一级原位读写，已核对长段落定位、原位编辑、撤销、逐条导出、收藏与截图恢复。默认只查正文。主动纳入历史修订与草稿后，命中仍须点按展开。补验真实输入法组字期间筛选、批选与缺图占位。 | [L182][双板] [L27][复用022] |
| NP-021-FRAME | P1 | 回归 | 四边均以四图满板为基准，比较两个轴、板间隙和贴边，不重用历史固定厚度。 | [L184][双板] |
| NP-021-SETTINGS | P2 | 回归 | 核对设置分组、语音备份路径、日期和空值，切页重开保留偏好。 | [L186][双板] |
| NP-020-ORDER | P2 | 回归 | 仅可排按钮参与排序。少于两个时隐藏排序，跨版保留顺序。 | [L247][减法] |
| NP-020-PLACEMENT | P2 | 已修待验 | 单一位置选择器覆盖四边，核对键盘和旁白操作。 | [L250][减法] |
| NP-020-MENU | P2 | 已修待验 | 核对隐藏菜单栏图标后帮助、诊断与恢复入口，分别检查正常、暂停和演示。 | [L257][系统] |
| NP-020-SETTINGS | P2 | 已修待验 | 设置复用同一窗口，返回原处保留滚动、选择、查询、光标与未提交编辑。 | [L284][主窗] |
| NP-020-ARCHIVES | P2 | 已修待验 | 仓库复核批量范围、撤销、停用后读取及返回设置时的焦点，保留各自编辑方式。 | [L285][主窗] |
| NP-020-ERROR-UX | P2 | 已修待验 | 取消无价值的确认，授权、升级或模块异常时明确影响、保留内容和恢复动作。 | [L292][主窗] |

### 常驻资源与服务

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-020-SOAK | P1 | 待核 | 同配置对照上版与候选，覆盖 M1 8 GB 与新机、空闲 8 小时、连续 72 小时和睡眠唤醒。联测 NP-STABLE-BACKGROUND-COST-001。 022 空托盘或全部过期时撤销分钟轮询，有图时按期限调度，时钟变更、唤醒、激活重新核对。 | [L226][风险] [L29][复用022] |
| NP-020-SERVICE-LOSS | P1 | 待核 | 不同网络下模拟外部服务中断、变更和恢复。保留本地能力，可取消有界重试，不重传、不反复弹窗。 | [L227][风险] |
| NP-020-FEEDBACK-AREAS | P2 | 回归 | 新反馈分类不出现退役入口，历史草稿保持原始字段。 | [L334][资料] |
| NP-020-USAGE-FREQUENCY | P2 | 已修待验 | 北京时间每日最多一次尝试。022 Mac 隔离时钟和本地接收器实测，当天尝试后重启模拟回拨一天，关闭统计，再回到当天启用，接收器得到同日两次尝试。不回拨仅一次。撤销仍须立即清除标识和行为记录，仅保留必要限频。核对回拨、跨日及多次开关，不启用真实服务。 145 修订。回拨并撤回同意时只保留最早允许再尝试的日期，调度和实际发送前均核对。 | [L352][用户选择] [回拨](https://github.com/haohongfei2001-png/nearpane/blob/50afdb8620ad4c42c546816da36c5b124125710e/Sources/NearpaneCore/UsageMeter.swift#L192-L210) |
| NP-020-SUPPORT | P2 | 已修待验 | 核对反馈重试、送达、处理结果及删除边界，统一私有反馈与公开求助的说明。 022 投递进度跟随本条回执，查询显示对应记录，投递中请求的刷新在发送结束后继续。旧回执不覆盖新草稿。只用本地替身，不发真实反馈。 | [L229][风险] [L31][复用022] |

### 已明确顺延至 0.0.22

| 编号 | 等级 | 状态 | 影响与下一步 | 依据 |
|---|---|---|---|---|
| NP-020-FOOTPRINT | P2 | 暂缓 | 区分资料、资源与缓存占用，核对实际差值，不按年龄清除原件、草稿或登录。 | [L228][风险] |
| NP-020-DOT-SIZE | P2 | 暂缓 | 同架构对照下载、安装和 Chromium 常驻开销，减包后复验身份、登录、附件与语音。022 避免重复 view 尺寸更新；三次 Mac 隔离场景收起 7 s 的 Electron 工作集之和约 153–362 MiB，四进程、保留原页面；非独占内存、非同负载正式服务对比，不能据此宣称性能提升。 | [L291][主窗] |
| NP-020-VISUAL | P2 | 暂缓 | 继续非阻塞视觉精修。用户尺寸、主要操作及跨板连续性出现实际退化时另按风险处理。 | [L286][主窗] |
| NP-020-OPERATIONS | P2 | 暂缓 | 补英文、可访问性及长期指标，统计继续按构建和用户意愿控制。 | [L263][系统] |

## 2. Beta R4 独立待办

Beta R4 继续独立于 Stable 开发和发行，不得把其问题混入 Stable 发布阻断，也不得因 Stable 合并而关闭。

| 优先级 | 问题编号 | 当前状态 | 下一步 |
|---|---|---|---|
| P1（Beta） | **NP-WINDOW-PREVIEW-STREAM-001** | 八窗口原生场景曾通过，但此前出现 7/8 活动流和首帧缺失；仍需重复压力验收确认瞬态与资源清理修复。 | 保留八个真实窗口，逐窗核对实时帧、身份、尺寸、启动失败、首帧超时及后续变化。 |
| P1（Beta） | **NP-R4-LYRIC-VIEWPORT-001** | 八工作组压力场景中音乐板进度控件缺失，精确 content bounds 与根因尚未确定。 | 在同一原生场景记录滚动前后内容边界、控件矩形和播放器状态；不得弱化断言或删除压力场景。 |

## 3. 归档与旧链接

[历次问题与关闭证据](ISSUE_HISTORY.md) · [迁移前全本][全本] · [原始联验场景][联验] · [旧编号索引][旧索引]

[文件板和文件仓库的退役范围][退役]只适用于正式产品入口与服务。保留已有资料和截图历史，不因入口移除删除用户资料。

<a id="np-010-domain-entry-001"></a>
[NP-010-DOMAIN-ENTRY-001](ISSUE_HISTORY.md#np-010-domain-entry-001)

<a id="stable-010-product-review"></a>
[0.0.10 审查](ISSUE_HISTORY.md#stable-010-product-review)

<a id="stable-011-product-review"></a>
[0.0.11 审查](ISSUE_HISTORY.md#stable-011-product-review)

[全本]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md
[交接]: https://github.com/haohongfei2001-png/nearpane/blob/875b68ee833c1fd4e893dda6632fb933431b8ac9/ISSUE_CENTER.md#L153-L164
[双板]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L174-L186
[钥匙串]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L200-L202
[退出]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L204-L210
[风险]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L218-L229
[减法]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L243-L250
[系统]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L256-L263
[主窗]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L284-L292
[截图]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L300-L305
[启动]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L313-L318
[资料]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L326-L334
[用户选择]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L347-L352
[偏好]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L360-L361
[恢复]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L369-L373
[回归]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L414-L425
[联验]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L268-L276
[退役]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L429-L431
[旧索引]: https://github.com/haohongfei2001-png/nearpane/blob/79dce9fd694bf4e3e51904bfcf0e4abef59333c8/ISSUE_CENTER.md#L625-L997
[开发022]: https://github.com/haohongfei2001-png/nearpane/blob/837b2543c45d29fb525fd9a6402e0882d69da48c/ISSUE_CENTER.md#L6-L33
[复用022]: https://github.com/haohongfei2001-png/nearpane/blob/837b2543c45d29fb525fd9a6402e0882d69da48c/ISSUE_CENTER.md#L24-L33
[迭代022]: https://github.com/haohongfei2001-png/nearpane/blob/f874711526db19c14137d8954d74b281d1007425/ISSUE_CENTER.md#L12-L37
[首轮022]: https://github.com/haohongfei2001-png/nearpane/blob/f874711526db19c14137d8954d74b281d1007425/ISSUE_CENTER.md#L485-L498
[二轮022]: https://github.com/haohongfei2001-png/nearpane/blob/f874711526db19c14137d8954d74b281d1007425/ISSUE_CENTER.md#L39-L45
[空间022]: https://github.com/haohongfei2001-png/nearpane/blob/ecd92cd8d805fe9f245f8b72550d80d7befdcc90/ISSUE_CENTER.md#L14
[语音022]: https://github.com/haohongfei2001-png/nearpane/blob/d3fc49d7dc8b5a03dcca7794d6ae99cc6f802095/ISSUE_CENTER.md#L17
[紧凑022]: https://github.com/haohongfei2001-png/nearpane/blob/ab7020f49f8855f17c5acef5e548c278b8d50831/ISSUE_CENTER.md#L33
[仓库022]: https://github.com/haohongfei2001-png/nearpane/blob/daccd2f0f7a8010c61fd501101db9173b2ab8827/ISSUE_CENTER.md
