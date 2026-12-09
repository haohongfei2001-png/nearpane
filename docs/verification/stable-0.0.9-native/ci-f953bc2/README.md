# f953bc2 完整 Stable development CI 回执

**结论：完整 workflow 成功；此前未派发的任务完成按钮已在实际 quick-notes UI 中一次派发成功，正常退出、独立进程重启与 SIGKILL 后恢复均通过。** 本轮仍有六个显式 opt-in 源测试跳过，Stage Manager A/B 为 `NOT_RUN`，这些不记作通过。

## 来源与身份

- Workflow：[Stable development / 48282829634](https://github.com/haohongfei2001-png/nearpane/actions/runs/48282829634)，`push`，attempt **1**，HEAD **`f953bc2065af4039c9a8159ba906b40863e06378`**。
- 唯一 job：`native (macos-26)`，ID `148229616748`，结论 **success**。2026-12-09 北京时间 **18:36:18–18:58:32**，约 22 分 14 秒。
- 实际系统与工具链：**macOS 26.7.2 (25G332)、arm64、Xcode 26.6 (17F113)、Swift 6.3.3、macOS SDK 26.5**。`macos-26` 是 runner 标签，以上版本来自实际进程读数。
- Artifact：[16275215150](https://github.com/haohongfei2001-png/nearpane/actions/runs/48282829634/artifacts/16275215150)，`Nearpane-stable-development-ARM64-f953bc2065af4039c9a8159ba906b40863e06378`，**44,988,003 bytes**。
- 下载 ZIP SHA-256 **`f133992b15f636e38739b04746b94f13f4a73b5c29c8259eaed34c3a7c78c06b`**，与 GitHub artifact digest 一致。GitHub 当时报告到期时间为 2026-12-23 10:58:18 UTC；本目录保存必要回执及完整检查数组，不依赖届时仍可下载。

完整 job 步骤及时间见 [workflow.json](workflow.json)，逐成员原始 SHA-256、字节数及保留方式见 [artifact-manifest.json](artifact-manifest.json)，实际工具链见 [toolchain.json](raw/stable-development/toolchain.json)。本轮只读跟踪既有 run，没有取消、重跑或触发另一个 workflow，也没有操作用户 Mac。

## 完整测试与各原生场景

| 项目 | 本轮实际结果 | 证据与边界 |
|---|---|---|
| 共享 Host / module 源测试 | Swift Testing 最终摘要 **1575 tests / 247 suites passed**，执行 **116.995 秒**；源码编译 **448.13 秒** | [tests-summary.log](tests-summary.log)。另有下述六项 opt-in skipped，不自行从最终摘要减出一个推测的执行数 |
| 源套件内部 Node 子运行 | **18 / 18 pass，0 fail、0 skipped** | 同一 tests.log 中的子运行；不与 Swift 数量相加 |
| 独立反馈协议与持久迁移兼容性 | **30 / 30 pass，0 fail、0 skipped** | [feedback-tests-summary.log](feedback-tests-summary.log) |
| 独立应用构建与 Stable 预设组装 | **success**；应用编译 **259.45 秒** | [build-summary.log](build-summary.log)；workflow 的构建、组装、缓存步骤成功 |
| 主窗口导航与双界面编辑 | **PASS，82 项检查** | 打包原生 UI、隔离资料、真实控件动作／域按钮点击／NSTextInputClient 编辑；不授予真实 Spaces 调度或真实播放器资格 |
| quick-notes 原生 UI | **PASS，13 项检查** | 实际任务完成控件派发、继续书写、域隔离、持久化、原生截图均通过，详情见下一节 |
| 正常退出与正常重启 | **PASS**；退出五个实际状态为 true；重启 **4 项检查** | 实际 `NSApp.terminate` / production delegate，而后新的 Host 进程读回完整状态 |
| 强制终止写入与恢复 | **READY_FOR_SIGKILL，7 项写入检查**；确实 `exit=-9`；新进程恢复 **PASS，4 项检查** | 验证 durable journal，不是自然 heap crash 复现或历史 malloc 根因修复 |
| 旧资料迁移与再次启动 | 两个独立进程均 **PASS / exit=0**；最终 mode 回执 **4 项检查** | 旧文件备份逐字节一致；计算／词汇保留；第二次启动 v6 主文件字节不变 |
| 原生全屏与同界面工具 | **PASS，123 项检查** | 真实 owned window 进入／退出全屏、四边；歌词为 authored paused fixture；截图只验证选择／模式变化／取消，不声称提交截图；未模拟 Mission Control、Dock 或触控板手势 |
| 普通窗口避让与恢复 | **PASS，10 项检查** | engineering 原始 Host、真实 owned window、真实边界与正常退出；receipt 记录 `hostReSigned=false` |
| 实际浏览器普通窗口／原生全屏 | **PASS，19 项检查** | 实际 Chrome **158.0.8127.89**，普通四边避让／恢复后原生全屏，同一窗口生命周期；单真实显示器，不含热插拔、配对 Split View 或网页上传声明 |
| 设置与权限管理 | **PASS，124 项检查** | 实际原生设置窗口、linked Stable domains、隔离资料、native AX 与持久设置；不替代正式签名、网络下载、系统权限授予或真实播放器验证 |
| 模块生命周期 | **PASS，76 项检查** | 实际模块开关、保留仓库 bookmarks、真实菜单／确认及本地 fixture ZIP 安装移除；不授予官方发行签名或网络下载资格 |
| Stage Manager A/B | **NOT_RUN** | workflow step 成功保存事实，但系统设置开关操作后仍 off；缩略条避让标记仍为 `REQUIRES_VISUAL_REVIEW`，未运行 A/B |

各场景**完整 checks 数组**、原始 scope / source 字段、非通过检查列表与来源成员 SHA 保存在 [scenario-checks.json](scenario-checks.json)。六个成功的原生场景集合中没有失败检查。Stage Manager 原件保存在 [runner-receipt.json](raw/stable-development/stage-manager/runner-receipt.json)，其 `restored=true`；不因 workflow step 的 success 将该场景改写成 PASS。

## quick-notes：实际派发与数据生命周期

### 两次真实任务完成动作均只派发一次

普通 UI 模式和 crash-write 模式使用不同的真实任务 UUID，原始 AX 诊断都显示：

- `actionDispatched=true`，`actions.count=1`，`attempt=0`，`returned=true`。
- 精确 ID 匹配的 action target 是 `NearpaneUI.NativeActionButton.Button`，原始 role 仍为 **`AXUnknown`**，enabled=true。
- `identifier-owned-button-cell` 路由记录的 `roleNode` 是真实 **`NSButtonCell` / `AXButton`**，enabled=true。
- 调用的是原 button 的 **`NSAccessibilityProtocol.accessibilityPerformPress`**；目标窗口有范围限定。
- 对应实际业务检查 `task-completion-in-place`、`crash-write-task` 均为 true；并非仅成功找到对象。

两份完整 AX 回执及抽查结果见 [quick-notes-action-check.json](quick-notes-action-check.json)。这证明本轮正式 CI 已越过此前 62eb 的 `actions=[]` 失败点；原 view role 没有被修改或放宽。

### 正常退出 → 独立进程正常重启

UI 进程 **30220** 以 exit 0 结束。[normal-termination.json](raw/quick-notes-evidence/native/normal-termination.json) 同时记录：

`willTerminateNotificationObserved=true`、`productionTerminationCommitted=true`、`hostStopped=true`、`stateUnchanged=true`、`diskMatches=true`。

随后新进程 **30240** 执行 readback 并以 exit 0 结束，重新核对 notebook identity、日期顺序、block identity、原位置、正文、任务状态和完成时间；`normal-restart` 与完整状态读回均通过。恢复后 `readable=true`、`hasUnsavedChanges=false`，记录数仍为 2。完整 mode 回执见 [readback](raw/quick-notes-evidence/native/readback/native-quick-notes-receipt.json)。

### 持久写入 → 确切 SIGKILL → 独立进程恢复

进程 **30243** 实际输入段落、添加并完成任务、继续输入尾段；物理 v2 journal delta 重建最后编辑、无未保存变化等 **7 项检查**通过后，写出 ready marker，mode 状态为 `READY_FOR_SIGKILL`。驱动对这一确切 spawned PID 发送 SIGKILL，实际 exit **-9**，没有走应用关闭／flush 路径。

之后新进程 **30566** 回放 journal 并压实主快照，**4 项恢复检查**通过，exit 0；记录数为 3，完整 notebook / task 状态匹配，`readable=true`、`hasUnsavedChanges=false`。原件见 [crash-write](raw/quick-notes-evidence/native/crash-write/native-quick-notes-receipt.json) 和 [crash-readback](raw/quick-notes-evidence/native/crash-readback/native-quick-notes-receipt.json)。

这条链验证强制终止后的持久化恢复，**不能用于关闭历史拖出 malloc 首次内存破坏仍未定位的问题**。

### 迁移、进程与测试包范围

迁移另用独立 profile，进程 **30570** 与 **30574** 都以 exit 0 结束；旧备份、其他域保留和第二次启动字节幂等检查通过。所有六个子进程的 PID、实际 exit、mode 回执判定及原始包／fixture 可执行摘要见 [quick-notes runner](raw/quick-notes-evidence/runner-receipt.json)。减少透明度设置在 disposable runner 上请求普通材质，并已恢复原值。

本 CI 的 quick-notes 使用复制后 ad-hoc 重签的、nonce 绑定的隔离原生测试包。其原生 marked text 通过 NSTextInputClient 调用；不能扩展成真实中文输入法端到端资格，也不替代 Developer ID / notarization 验收。用户 Mac 上的真实输入法及正式签名样本另有对应记录。

## 六个明确未运行的 opt-in 源测试

日志实际跳过项见 [source-tests-skipped.json](source-tests-skipped.json)。每项在源码中都有显式 `.enabled(if:)` 环境条件，本次未为它们另外触发实验：

| 测试 | 明确 opt-in 条件 |
|---|---|
| `offscreenDictionaryTermUsesProductionContentAndReopensFixtureWord` | `NEARPANE_P4_DICTIONARY_RECEIPT` |
| `observeSignedInactiveSiblingAcrossItsOwnMinimizeAndRestore` | `NEARPANE_NATIVE_MINIMIZE_RECEIPT` |
| `twoRealWindowSurfacesKeepTheirPixelsWhileCaptureIsStopped` | `NEARPANE_OWNED_PREVIEW_EVIDENCE` |
| `observeActualPanelAcrossStageManagerApplications` | `NEARPANE_STAGE_MANAGER_NATIVE=1` |
| `coldFileJournalAndIndependentReopen` | `NEARPANE_P4_FILE_CASE` |
| `recordLocalModelAvailabilityAndReplayThreeSyntheticFilesWhenInstalled` | `NEARPANE_P4_FILE_RECEIPT` |

完整 workflow 没有失败步骤；上述未运行范围保持未运行，不混入通过项目，也不从本轮数字推断未安装模型、真实系统功能或所有外部场景均已验证。

## 与最终文档提交的关系

后续 **`ef3ba8739587fe2cc17217132878a9bd9b20d6f9`** 只改 `docs/release/0.0.9/INSTALL.md`、新增 `RELEASE-NOTES.md`。逐项核对确认 `Sources`、`Tests`、`scripts`、`.github/workflows`、`Dependencies`、`Engine`、`Products`、`Resources` 和 `Package.swift` 的 Git 对象与 f953 完全相同，见 [source-equivalence.json](source-equivalence.json)。

因此本 CI 资格覆盖 ef3ba 的相同代码／构建／测试输入。文档内容和重新封装后的签名包字节不同，包身份与公证结果仍以 ef3ba 正式包原件为准，不将 f953 CI 的开发包摘要冒充正式包摘要。
