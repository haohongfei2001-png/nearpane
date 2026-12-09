# 0.0.9 自动更新的增量资格与证据继承

2026-12-09，北京时间。本文是源码及既有回执的只读复核，不是一次新的自动安装回执。沿用《开发规范》第 10、13 节的按变化验证原则：**继承已验证的更新机制，采用本轮真实业务释放与保存证据；本候选 `actualAutomaticUpgrade = NOT_RUN`。** 不扩展旧私有升级脚本、不重签工程前驱、不修改发行 gate，也不把尚未执行的 127→129 自动安装写成通过。

## 候选与比较范围

| 身份 | 精确源码／范围 |
|---|---|
| 正式 0.0.7（127） | `454d67e0e26c2c8efcc51f3129ac598c5c95177f` |
| 本轮已实测的未插桩签名 0.0.9（129） | `c909f825bc9879b626ab2f9fb79da266613cd871`；Host SHA-256 `38990504416d12651219da2be2a441fa89a3c891c434abe24f06997481eaef79` |
| 本轮最终源码验收基线 | `f953bc2065af4039c9a8159ba906b40863e06378` |
| 嵌入发行说明后的最终打包源 | `ef3ba8739587fe2cc17217132878a9bd9b20d6f9` |

`c909 → f953` 的唯一 `Sources` 差异是 `UnifiedWorkbenchAcceptance.swift` 的原生按钮发现；该文件受 `#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)` 限定。`f953 → ef3ba` 仅改变 `docs/release/0.0.9/INSTALL.md` 和 `RELEASE-NOTES.md`。本记录不预先赋予 ef3ba 包签名、公证、安装或下载资格；最终成品须另绑定实际来源、可执行文件和归档摘要。c909 的原生回执继续保留自身身份，不改写成另一个包的实际运行。

## 更新核心：四份源码中的 Git blob 完全相同

逐文件比较上述四个提交，以下六个文件的 Git blob 全部一致：

| 文件 | 四份源码共同的 Git blob |
|---|---|
| `Sources/NearpaneHost/ApplicationUpdater.swift` | `2a61644f8e7756240d14a073a1a43387f10a5d38` |
| `Sources/NearpaneCore/ApplicationUpdatePolicy.swift` | `428d7f5e506412252ef7d52efa157a48c671d8c0` |
| `Dependencies/update-runtime.json` | `a2b7ec4580ae409caf9785dd8724fb7fb6ee373f` |
| `Dependencies/nearpane-update-channel.json` | `777d1a0ee615fd5eef41067eaa5d503cc69f8979` |
| `scripts/prepare-update-runtime.py` | `ebcb4ca8b64cf6ea4d1b7b2b0e2d37d9918db894` |
| `scripts/prepare-update-appcast.py` | `e9d89b540ee9a423a66df1e54a2bf2ea4218f9b9` |

因此，生产 feed 选择、版本与 build 比较、签名要求、下载前后验证、正常退出安装注册、安装／重启委托及所用 Sparkle 运行时没有在本轮重写。运行时仍锁定 Sparkle 2.10.1、上游 revision `ab7d71291238df6e0492143b120c9b696a35f603` 与归档 SHA-256 `4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a`。这证明源码与固定依赖的对应关系，不代替新成品的实际签名与资产读回。

## 有变化的业务边界及已有验证

不能把 127→129 的更新相关差异概括为“只有拖拽”或“所有代码均未变”。变化集中在更新前须完成的业务状态与应用保存：

| 变化 | 已有依据与范围 |
|---|---|
| `TrayModule.updateRequiresTrayToFinish()` 纳入 `dragOriginalUses` | `nativeDragDefersUpdateUntilItsAcceptedRejectedOrCancelledSessionEnds` 的 copy／none／move 三案，验证真实原生视图开始拖动、原视图拆卸后仍忙、会话结束后释放。属于已执行 cb6 的 50 tests／3 suites；不声称执行了新 Sparkle 安装。 |
| `FileTrayModule.isBusy` 从仅 `imports` 扩为 `imports || mutations || attachments`，`finishStopping()` 等待对应任务完成 | 保存、删除与文件附加进入共同业务等待条件；已有文件原生回归、aaf 实际单击网页附加及筛选删除读回分别证明各自范围。不是下载验证、更新包替换或签名机制变化，也不冒称每一种在途文件操作都另跑了完整升级。 |
| 记事本原生编辑／保存修复，以及最终保存失败时恢复反馈服务 | c909 未插桩签名包明确确认中文后正常退出、重新打开全文一致，15 条原任务逐字读回；aaf 的双表面撤销重做及 J1/J2/J3 新增重启结果继承。`QuickNotesShutdownTests` 保留健康保存不阻塞、失败草稿在重试成功前阻止释放与更新的回归。反馈恢复是取消退出分支，不是外部投递。 |
| `EmbeddedUpdateUserDriver` 的 `.scrollIndicators(.hidden)` 改为 `.scrollIndicators(.never)` | 展示策略；`ApplicationUpdater` 本体无差异。 |
| 新版本、模块目录与成品说明 | 必须核对最终包及实际下载资源；不能从旧 127 的 URL、签名、公证或安装结果推出新资产已经合格。 |

对应原件：[aaf 实机与 cb6 定向套件](native-aaf79a-and-cb6-targeted-20261209.json)、[c909 最终原生输入／正常退出重启](native-c909-final-20261209.json)、[真实 Chrome 文件点击附加](file-click-chatgpt-aaf79aae.json)、[原生输入法对照与明确确认](apple-pinyin-native-comparison-20261209.json)。这些记录中的旧失败、无效控制、验收驱动失败和未执行分支均继续保留。

## 正式 127 回执说明了什么

已匿名读取正式 Release `472484534` 的四份 JSON，并与 GitHub 资产 digest 核对。与本结论直接相关的最终原件为：

- [release-verification.json](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.7/release-verification.json)，asset `846138852`，SHA-256 `514cf05c0b5b548975b498265835c06916fdfca66a307ac0c88981c6f7037d79`。
- [release-readiness.json](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.7/release-readiness.json)，asset `846114971`，SHA-256 `c336c1d22cd5f4b3b3b26bd6377c6949f34db16111dddfb807412a3af454c0c8`。

最终回执是 `decision = GO`，并明确采用增量资格；`website.actualAutomaticUpgrade = NOT_RUN`，说明当时没有新跑实际旧版自动安装周期。其 `qualificationScope.inherited` 说明 updater 当时只涉及设置／展示变化，没有新传输机制。

**127 的 JSON 没有直接按文件名／SHA 链接工程 100→101 的实际升级回执。** 不能把两者说成该文件已经存在的直接引用。本轮映射补明来源链：127 的正式增量发行裁决，加上仓库中保留的 [工程 100→101 原生自动升级回执](../public-release-0.0.0/automatic-update/2026-11-29/native-automatic-update-51e81b8-verified.json)。后者来源 `51e81b81f07c683ff26b2f68cb7abdf07932e38e`，确实记录后台自动下载、正常退出安装、正常重新打开、目标可执行文件／目录树一致与资料保留；它始终是工程前驱试验，不是公开 127→129 的实际升级。

## 本轮采用的最小资格范围

更新项采用 `inheritance_plus_changed_business_boundary_evidence`；新实际自动安装周期保持 `NOT_RUN`。按已有发行 gate 确认最终 129 的来源、归档摘要、版本／build、Developer ID、公证、Gatekeeper、原生产公钥签名、feed 和下载字节，以及既有干净安装／正常启动退出的必要事实。普通文档或公证贴票不要求重新进行所有音乐、浏览器和编辑业务。

不因旧 [`stage-private-upgrade-103.py`](../../../scripts/acceptance/stage-private-upgrade-103.py) 的硬编码增加工作：它只登记 103／104／105／107，始终使用私有工程 build 100，`--stage` 仅生成命令。扩到 129 也不能变成官方 127→129 的证明，且会额外依赖旧脚本固定字节、旧编译输出、临时 feed 和工程前驱重新 seal／签名／公证。正式 127 的生产 feed 在代码中固定，偏好不能切换；不得修改已签名 App 后继续沿用其资格。本轮不采用这条额外流程，也没有改动脚本的限制或签名规则。

具体 19 项映射见 [acceptance-plan.json](../../releases/0.0.9/acceptance-plan.json)。其正式验收状态保持草稿；实际新包事实齐备后再据实填写，不将本说明当作新循环的 PASS 回执。

## 问题中心的当前计数与未结项

按 f953／ef3ba 的 [ISSUE_CENTER.md](../../../ISSUE_CENTER.md) 中 **66 个独立问题 ID** 计数，包含 59 个三级标题条目及 7 个巡检中内嵌条目；旧复现段不覆盖同一条目的最新状态。

| 分类 | 数量 | 准确范围 |
|---|---:|---|
| Stable／共享产品范围已验证或完成原生验收 | **61** | 60 条明确记为已验证／修复已验证；`NP-DUAL-SURFACE-001` 记为专项实现及对应原生验收完成。均保留各条证据的版本、架构和操作范围，不表示 61 条全部在 ef3ba 重跑。 |
| Stable 历史故障仍开放 | **1** | `NP-TRAY-DRAG-CRASH-001`：127 的 malloc 损坏根因未定位；当前无崩溃样本和旧 view 对照不能证明历史首次破坏者或修复因果。 |
| 常设工程规则 | **1** | `NP-DEV-001`：持续执行共享根因修复原则；不另设无限场景验收。 |
| 所有者已允许暂缓的后端迁移 | **1** | `NP-FEEDBACK-001`：允许沿用现有可用服务；完整 Nearpane 后端身份迁移暂缓，未将未执行的真实投递／删除端到端写为通过。 |
| Beta R4 独立问题 | **2** | `NP-WINDOW-PREVIEW-STREAM-001`（8 窗口首帧／活动流待验证）；`NP-R4-LYRIC-VIEWPORT-001`（8 工作组音乐视口回归待定位）。不冒称解决，也不混入 Stable 成品。 |

7 个内嵌且已验证的 ID 为：`NP-DUAL-SURFACE-OVERFLOW-STATE-001`、`NP-FILE-FILTER-DELETE-001`、`NP-FILE-TRASH-NAME-001`、`NP-LYRICS-ROW-HIT-001`、`NP-NOTE-SEARCH-FOCUS-001`、`NP-NOTE-UNDO-INPUT-001`、`NP-TASK-ADD-FOCUS-001`。因此，当前可以说明具体缺陷与证据已收敛到上述范围，不能表述为“问题中心全部完成”。
