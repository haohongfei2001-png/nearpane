# 常驻观察链的实际消费方核对

2026-12-09，仅审阅冻结源 **`c909f825bc9879b626ab2f9fb79da266613cd871`**。本次没有新增测试、Mac 操作或源代码修改。核对对象是 `NP-STABLE-BACKGROUND-COST-001` 中“剩余重复观察本身必要性”的表述；最终签名候选的实际上下文与完整进程族样本另见 [75 秒静置记录](family-idle-c909f825.md)。

**结论：350 毫秒系统所有权观察与约 5 秒桌面采样承担不同职责，当前配置下均有真实消费方。没有证据将其中任一整条链认定为无消费的重复后台工作。** 已确认的每次启动重算 helper 完整摘要问题已修复；这不证明现有观察频率最优，也不以当前 CPU 数值作为关闭已确认问题的理由。

## 350 毫秒：系统所有权、呈现接管和侧栏避让

[Sources/NearpaneUI/DisplayPanels.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/DisplayPanels.swift) 的 production initializer 建立 `0.35` 秒 timer，tolerance 为 `0.08` 秒，调用 `pollSystemOwnership()`。该方法包含三类观察：

| 读取 | 条件与内容 | 实际消费方 |
|---|---|---|
| Stage Manager 偏好与 Dock 状态 | `StageManagerPreference.ownsWindowDispatch`；`MissionControlVisibilityReader.read()` 读取签名 Dock 的直接 AX 子节点，区分 ordinary / exposed / unknown | `windowDispatchEligible`、`publishOwnership()`、`navigation.setDispatchAvailable`、WorkRect 的 `systemWindowDispatch` hold；接管时取消窗口手势、收起窗口预览，恢复时重新确认普通上下文 |
| 系统 Stage Manager 缩略条几何 | `pollNativeStageThumbnails()` 仅在系统 Stage Manager 明确开启、会话未暂停时读取 WindowServer 几何 | `setNativeStageThumbnailFrames()` 将结果交给各 `EdgeWindowController`；`StageManagerPanelPlacement.frame(... avoiding:)` 据此移动或收窄侧栏，避免遮挡系统缩略条 |
| 原生壁纸手势返回 | `WallpaperRevealMonitor.poll()` 只有真实点击已经进入 held 状态、至少经过 700 ms 且 AX 可用时才继续读取 | `setWallpaperHeld()` / `publishOwnership()`，暂缓窗口管理和恢复呈现；普通 idle tick 不执行这条完整窗口见证检查 |

Dock 观察的具体读取见 [Sources/NearpaneUI/MissionControlVisibility.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/MissionControlVisibility.swift) 的 `MissionControlVisibilityProbe.sampleDock()`；系统缩略条只读几何见 [StageManagerThumbnailObservation.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/StageManagerThumbnailObservation.swift)；壁纸条件见 [WallpaperRevealMonitor.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/WallpaperRevealMonitor.swift)。

这条链不是每 350 ms 重画整个侧栏：`sampleBegan` 防止重叠 Dock 读取；`setMissionControl()` 对相同状态只更新读数时效，不再次调用状态发布；`setNativeStageThumbnailFrames()` 对等值几何直接返回。`stop()` 会撤销 timer 和相关观察。会话暂停时 Dock、壁纸和缩略条的重活被跳过；轻量 Stage Manager 偏好检查仍在 timer 路径中，不能把暂停描述为 timer 本身彻底停止。

## 约 5 秒：每屏桌面／全屏事实

[Sources/NearpaneCore/HostSession.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneCore/HostSession.swift) 的 `needsDesktopObservation` 明确包含已启用的普通 sidebar tools。原因是全屏呈现属于 Host 的职责，不依赖 Spaces 模块是否安装或启用。

`restartDesktopUpdates()` 在每次读取完成后，正常等待 `desktopRefreshInterval()` 返回的 5 秒；并非无论上次读取是否完成都再启动一份 helper。原生 Space／唤醒等事件可经 `invalidateDesktop(settling: true)` 触发有界 settling 间隔：最多三个 250 ms 间隔，截止时间为 4 秒。Host 停止、侧栏隐藏、睡眠／会话暂停或没有需要观察的模块时，不继续正常采样；普通轮询也会让出正在进行的窗口调度。

具体数据流为：

1. `refreshDesktop()` 调用 `NativeDesktopProvider.snapshot(experimentalSpaces:)`。
2. 签名包内 DesktopReader 读取显示拓扑、CG 窗口、AX 窗口身份与全屏状态，并作前后稳定性校验，形成 `DesktopSnapshot`。这条 helper 路径不采集屏幕像素。
3. `bus.acceptDesktop(snapshot)` 后调用 `presentationChanged`。Host 将它接到 `updatePanels()`。
4. `DisplayPanels.update()` 从 `host.bus.desktop` 取得 `presentationDemand(for:)`，并调用 `FullscreenPresentation.sample()`。
5. `FullscreenPresentation.sample()` 使用 `fullscreenObservation(for:)`，决定本屏普通侧栏收起、全屏工具呈现、返回普通桌面和空桌面时恢复。

实现分别见 [NativeDesktopProvider.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/NativeDesktopProvider.swift)、[NearpaneDesktopReader/Reader.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneDesktopReader/Reader.swift)、[NearpaneApp.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneHost/NearpaneApp.swift)、[DesktopPreview.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneCore/DesktopPreview.swift)、[DesktopFullscreenObservation.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneCore/DesktopFullscreenObservation.swift) 和 [FullscreenPresentation.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/FullscreenPresentation.swift)。

## 当前 idle 配置：缩略图偏好开启，Spaces 关闭

这两个条件不能推导出“普通工具没有桌面观察消费者”，也不能推导出“后台正在采集缩略图”。在 `DisplayPanels.update()` 中：

- `canDispatch` 还要求 Spaces enabled；本配置使 `configureSplitObservation(allowed:)` 为 false。
- `allowsPictures` 同样要求 Spaces enabled；本配置不提供该分支的 picture eligibility。
- 普通工具栏的每屏全屏检测与返回恢复仍使用 Host snapshot，不受 Spaces 关闭取消。

`WindowContentPreview.setVisible()` 与 `CurrentDesktopWindows.updateObservation()` 另以实际可见面板、管理请求、Stage 恢复或 split 观察需求控制其自身生命周期；不能把单个 `showsWindowThumbnails` 偏好等同于所有预览观察与采图路径已经运行。对应实现见 [WindowContentPreview.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/WindowContentPreview.swift) 和 [CurrentDesktopWindows.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/CurrentDesktopWindows.swift)。

## 重叠读取与已确认问题的边界

两条链确实都可能读取 Stage Manager 偏好，并接触 Dock／WindowServer。但是它们的结果不能直接互换：

- DisplayPanels 的 Dock 判断用于实时 ordinary / exposed / unknown，接受观察时要求其整体读数年龄不超过 **0.75 秒**。
- helper 的 `DockPresentationOwner` 为“空桌面上的普通 Dock 画布”提供更严格的实时进程身份、AX 结构及采样前后同一代证明。它不只是前一条链的 ordinary 布尔值。
- helper 的 snapshot 还包含每屏窗口和全屏信息，其原生事实有效期为 **12 秒**。把它直接代替系统所有权循环会改变后者的时效条件。

严格的空桌面证明见 [DockPresentationOwner.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneDesktopReader/DockPresentationOwner.swift)、[EmptyDesktopPresentation.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneDesktopReader/EmptyDesktopPresentation.swift)；snapshot 时效见 [DesktopReadEvidence.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneCore/DesktopReadEvidence.swift) 的 `nativeIsFresh`。

局部条件裁剪仍有研究空间。例如，库存已证明某屏被普通 layer-0 窗口占据时，该屏不会产生空桌面结果，额外 Dock／截图平面排除证据不会改变这个结果。但本次没有测其命中比例、独立成本，也没有验证改变读取顺序后能否保留同一代证据；不能把它写成当前样本中已经量化的无用 CPU，更不能据此认定整个周期无消费者。

此前已确认的重复完整摘要是另一项具体问题：[DesktopReaderIntegrity.swift](https://github.com/haohongfei2001-png/nearpane/blob/c909f825bc9879b626ab2f9fb79da266613cd871/Sources/NearpaneUI/DesktopReaderIntegrity.swift) 已在保持每次物理文件身份检查的前提下复用未变 helper 的完整摘要，并对替换／同长度变化重新校验；既有原生回归已验证这一范围。本次消费核对不扩大该修复的收益声明。

因此本条应分别记录：**重复完整摘要缺陷已修复并验证；当前完整进程族成本已有实测；两条整链均有具体消费方，没有整链冗余证据。** 频率调整、底层读数合并或更细条件裁剪属于尚待证明收益与行为等价的优化机会，不自动成为已确认缺陷或新增验收门槛。没有等条件跨版本对照，就不声明因果节省；当前约 1.85% 单核 family CPU 也不能代替上述源码和消费关系判断。
