# Nearpane 0.0.13 — 主要产品要求追踪表

**用途：** 将重要产品要求连接到唯一规范、主要实现责任和验证入口。  
**基线：** 0.0.13 Draft PR #75，核对的分支头为 `a376a1a2ff9de548dc66f1cd49f3168cd2109cd9`（2026-12-12）；代码路径按该开发快照核对。
**重要限制：** 下表是责任映射，不是测试通过声明。文件路径可能随合理重构变化；变更实现时同步更新本表。当前实际完成/失败状态以 PR #75、`ISSUE_CENTER.md` 和对应 commit 证据为准。

| 需求 ID | 产品要求与规范 | 主要责任组件/源码（当前映射） | 主要回归验证入口 |
| --- | --- | --- | --- |
| **013-NOTE-001** | 跨日闲置后侧栏呈现今日空白；同一本连续文档向下访问历史；历史编辑、选区和输入法不丢失。ADAPTIVE-013 §1；CONTINUOUS-NOTEBOOK。 | `NotebookDayViewport.swift`、`NotebookWritingPage.swift`、`NotebookTextProjection.swift`、`NotebookTextEditor.swift`、`QuickNoteRecords.swift` | `NotebookDayTests.swift`、`NotebookDayViewportTests.swift`、`IntegratedHostTests.swift`；真实跨日、休眠/重启、历史滚动和原生输入法。 |
| **013-TASK-001** | 待办是持续存在的整体，不按天分割、清空或重置，且与记事本独立。ADAPTIVE-013 §2；PRODUCT_CONSTITUTION §10.1。 | `QuickNoteRecords.swift` 的独立 `Contents.taskRecords`、`TaskBoardCard.swift`、`NotebookLibraryView.swift`。共享存储不改变待办的模块身份。 | `TaskPresentationContinuityTests.swift`；跨日、未完成任务保留、完成状态、排序和独立启停。 |
| **013-CAPTURE-001** | 相机按钮直接启动默认截图并呈现截图板；按钮板原位展开三模式；取消滑盖随当前模式移动；取消/点击缩略图/点击其他功能的退出语义正确。ADAPTIVE-013 §5.1；INTERACTION-SPEC。 | `TrayCaptureSession.swift`、`TrayModule.swift`、`TraySurface.swift`、`DomainButtonBoard.swift`。 | `TrayCaptureSessionTests.swift`、`DomainButtonBoardTests.swift`、`ScreenshotArchiveScrollTests.swift`；真实鼠标命中、连续截图、迟到回调、取消和附加路径。 |
| **013-LAYOUT-001** | 正常双板、共享高度紧凑双板、按钮板最小化；自动紧凑/恢复与用户主动最小化区分。ADAPTIVE-013 §5；INTERACTION-SPEC。 | `AdaptiveWorkbench.swift`、`DualSurface.swift`、`WorkbenchComposition.swift`、`EdgeSurfaceView.swift`、`DisplayPanels.swift`。 | `AdaptiveWorkbenchTests.swift`、`DomainButtonBoardTests.swift`、`WorkspacePanelTests.swift`、`IntegratedHostTests.swift`；连续切换、临界空间、短屏和业务状态保留。 |
| **013-AVOID-001** | 按当前真实占用尺寸更新避让；收起释放空间；调宽即时生效；不发生窗口重排反馈循环。ADAPTIVE-013 §3–4；PRODUCT_CONSTITUTION §5。 | `PublicBoundaryPolicy.swift`、`PublicBoundaryAvoidance.swift`、`StageManagerPanelPlacement.swift`、`StageManagerThumbnailObservation.swift`。 | `PublicBoundaryPolicyTests.swift`、`PublicBoundaryPresentationTests.swift`、`StageManagerPanelPlacementTests.swift`、`StageManagerReadOnlyTests.swift`；真实窗口工作区、系统缩略栏和恢复行为。 |
| **013-FULLSCREEN-001** | 全屏纵向按钮板可见、可沿边缘上下移动，展开功能不移动锚点且退出全屏正确恢复。ADAPTIVE-013 §5。 | `FullscreenToolSettings.swift`、`FullscreenToolPanelController.swift`、`FullscreenPresentation.swift`、`FullscreenColumn.swift`。 | `FullscreenColumnTests.swift`、`NativeStagePanelPlacementTests.swift`；原生全屏进入/退出、拖动位置保存和多显示器。 |
| **013-EDGE-001** | 四边工作台保留正确阅读顺序和图像比例；宽度/高度可直接调整并保存。PRODUCT_CONSTITUTION §4；ADAPTIVE-013 §4。 | `PanelResizeGrip.swift`、`EdgeWindowController.swift`、`DisplayPanels.swift`。 | `PanelResizeGripTests.swift`、`SidebarDesktopVerification.swift`；四边、屏幕旋转、显示器拔插和尺寸恢复。 |

## 当前验证证据

[macOS 27 原生回归](../../ISSUE_HISTORY.md#stable-013-native) 记录了受控时钟、标记文本、待办连续性、布局切换和系统缩略图只读采样。[macOS 26 隔离桌面](../../ISSUE_HISTORY.md#stable-013-desktop) 按需求编号区分控制逻辑、实包操作和仍未执行的系统及交付验证。

[资料保护、首次布局和拖动复验](../../ISSUE_HISTORY.md#stable-013-recovery-edges) 覆盖 013-NOTE-001、013-LAYOUT-001、013-AVOID-001、013-EDGE-001 和 013-FULLSCREEN-001，保留原始失败与分项结论。

## 关闭条件

- 每项需求的源码路径和测试入口必须能对应到同一条产品要求；测试名称存在不等于测试已经通过。
- 关闭状态必须绑定实际 commit 和对应证据，明确证据层级（逻辑测试、原生 UI、真实桌面或正式交付）。
- 同一根因影响多个模块或布局时，在共同机制修复，不以单一场景通过关闭全范围问题。
- 若实现重构导致路径变化，更新责任映射；不要为保持表格不变而保留错误架构。
