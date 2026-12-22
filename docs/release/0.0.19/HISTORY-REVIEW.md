# Nearpane 0.0.19 · 历史问题与验收对照

2026-12-21。对照 0.0.0 至 0.0.18 的记录，落实到 0.0.19 应保留或应退出的行为。以下是版本化审查，持续状态以[问题中心](../../../ISSUE_CENTER.md)为准。版本号指向当时的证据，未将旧版通过沿用为新版验收。

## 优先判断

1. **先保护输入和窗口恢复。** 搜索首键误入正文及退出时窗口恢复阻断涉及数据与退出路径。139 的恢复提示和重试通过只覆盖实际测过的路径。启动更新、外部目标关闭、系统拼音跨窗分别复核。
2. **全屏及主动最小化都要有可移动的控制板。** 原实现把全屏拖动限制在外缘 6 pt，普通最小化缺少对应的通用手势。点击与拖动按手势意图区分。先避开可靠识别出的系统与应用控件，允许用户再拖动。不得借此改变全屏应用窗口大小。
3. **保留已观测异常。** 139 在台前调度下退出窗口总览后，测试窗口 x 从 70 变为 246，宽度从 1672 变为 1428。原因仍需切换系统状态及侧栏状态对照。另有历史截图拖出堆损坏、正文单帧空白，后续正常样本不能证明首次故障已消除。
4. **按最新意图处理冲突。** 鼠标可直接使用，保留待办。音乐按播放状态让位和恢复，文件板及其仓库退出构建，截图历史和原有个人资料不随之删减。语音与 R4 保持独立。[工作台规范](../../../design/ADAPTIVE-WORKBENCH-013.md)与[产品宪章](../../../PRODUCT_CONSTITUTION.md)记录了沿革。

## 审查口径

- [历史台账](../../../ISSUE_HISTORY.md)有 **114** 个不同的 NP 编号。[清理前问题中心](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md)再补 **7** 个，合计 **121** 个。按完整编号逐个保留，去掉重复引用。同一现象的不同根因仍各自跟踪。每个编号在下文表格出现一次，点击可查看原记录。
- [清理分支 #111](https://github.com/haohongfei2001-png/nearpane/pull/111) 的 Stable 未结段共涉及 **31** 个不同编号，含表内关联的输入法、歌词覆盖与另列的启动响应。其中 **6** 个属于退出的文件板，余下 **25** 个列为优先复核，含直接问题和关联项。此数不表示已复现 25 个缺陷。旧版关闭后重开的条目以新的证据范围为准。
- 核对两个台账中形如 `第 N 批` 的历史记录，文本共出现 75 个不同批号。明确指向同一问题的多轮巡检沿用该编号。旧选择器失配、预期上限不能继续缩小、权限或目标窗口不满足等只记录复验条件。第 36 批清空查询后新增待办有一次 1.204 秒内未读到标识，保留为观察，未据此断言丢失。第 70 批跨表面撤销通过不能替代组合输入未提交时的检查。
- 另有七项 013 专项。LAYOUT、EDGE、FULLSCREEN 对应控制板与定位，AVOID 对应窗口恢复，CAPTURE 对应截图，NOTE 和 TASK 分别落到记事本和待办。[来源](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L3720-L3787)。GOV-001 和 GOV-002 落在[开发规范](../../../DEVELOPMENT_STANDARD.md)与问题中心。管理窗遮挡的无序号引用归入主窗口几何。测试窗口名、版本简称、架构决策不计作新问题。
- GitHub [#82](https://github.com/haohongfei2001-png/nearpane/issues/82) 和 [#83](https://github.com/haohongfei2001-png/nearpane/issues/83) 分别对应退出恢复与歌词覆盖。早期 #1、#2、#3、#12 的原生空间技术研究与 #4 的宿主基础工作按范围分开，窗口身份与坐标转换仍要验证，未把空间调度并入 Stable。
- **25 项优先复核** 包括 P0、P1、P2、实机异常、关联和跟踪。另有 **67 项回归、9 项新规、1 项共用、1 项常设、1 项暂缓、15 项退役、2 项 Beta**。回归覆盖历史已修与仍需排除的风险，新规以最新用户意图取代冲突的旧期望。测试名是现有定位入口，实际运行结果须按提交、系统与设备记录。

## 各版需要留下的行为

| 版本及证据 | 应继承与应更新的要求 |
|---|---|
| [0.0.0](../../../PRODUCT_CONSTITUTION.md) | 普通歌词间隙不替换占位，删除模块后能主动恢复，菜单栏图标可辨。三模式、取消、连续截图保留，暂停常驻规则已更新。 |
| [0.0.1](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.1/README.md) | 截图失败可重试、模块重装和退出升级保留个人资料，旧浏览器证据不得冒充新版本实测。 |
| [0.0.2](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.2/README.md) | 107 留有物理触控板手感的部分验收，滚动事件回放无法替代真实慢滑、急停和反向。 |
| [0.0.3](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.3/README.md) | 草稿中的缩放预览仍要绑定原操作与原图。可见预览不等于上传完成，未知结果不自动重放。该来源记录早期候选。 |
| [0.0.4](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.4/README.md) | 内置连续记事本保留输入法、异常中断重开和用户已有选择。 |
| [0.0.5](https://github.com/haohongfei2001-png/nearpane/pull/49) | 单一截图序列、连续截图、手动重复附加和取消保留。相机改在按钮板，停止普通文件业务。 |
| [0.0.6 设置](https://github.com/haohongfei2001-png/nearpane/pull/50)与[宿主](https://github.com/haohongfei2001-png/nearpane/pull/51) | 设置往返保留上下文、开关保存失败能恢复、最小化保留入口、普通窗口避让独立于 R4。旧全屏固定尺寸让位于自适应竖排。 |
| [0.0.7](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L636-L715) | 检查统一按钮、历史滚动、模块启停、待办焦点、系统台前调度和窗口恢复，保留触控板及多屏证据缺口。 |
| [0.0.8](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L1371-L1553) | 沿用按钮板与工作板分离、快捷入口稳定原则。选中对比改按图标与读屏检查。 |
| [0.0.9](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L1554-L1664) | 保留笔记撤销、反馈草稿、播放会话、常驻成本与退出恢复回归。历史拖动崩溃保留单独证据标准。 |
| [0.0.10](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L2401-L2675) | 仓库可用性、查询上下文、任务恢复、导出与托盘点击面积沿用。自动播放不取代用户正在使用的内容。 |
| [0.0.11](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L85-L424) | 重点保护切换查询后的操作对象、复制顺序、撤销日期、选区、歌词版本和离线记录。 |
| [0.0.12](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L52-L83) | 日志迁移、进程恢复责任、模块状态持久化继续核对。旧冻结发行裁决只适用于原版。 |
| [0.0.13](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_HISTORY.md#L3720-L3787) | 跨天书写、历史选区、四边布局、竖排控制板与退出恢复继续执行。 |
| [0.0.14](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L160-L207) | 用户宽度、顶部贴合、对称间隔与拖动后保存保留。单槽小相机已由三键整板替代。 |
| [0.0.15](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L71-L159) | 默认简体、版本身份与错配控制、权限恢复、长笔记和签名升级各自验证。 |
| [0.0.16](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L14-L70) | 取消取景时不留下延迟输出或误删已完成图片。设置首开测实际可见窗口，空托盘可打开过期历史。 |
| [0.0.17](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.17/DEVELOPMENT.md) | 空待办入口、窄栏换行、深色截图批量操作、误判纯音乐后继续检索。 |
| [0.0.18](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.18/VERIFIED.md) | 139 签名实测覆盖部分截图、笔记高度、播放器、重装及 136 升级。云端直接选择、普通窗口几何、全部站点、异倍率多屏和逐帧手感仍要分开复核。 |

## 本轮优先操作路径

| 场景 | 动作与判定 |
|---|---|
| 误触与失去鼠标松开 | 分别从键中心、四周留白、键缝与外缘按下。轻点仅执行一次，拖过阈值后移回原点和跨窗口松开都不得再触发按钮。下一次轻点可用。 |
| 自动避让与手动覆盖 | 在左右边缘放置顶部关闭、侧边浮动及底部控制。切换全屏、撤销辅助功能权限、移动目标和拖动按钮板。无授权时不弹窗，自动调整不反复覆盖用户位置。 |
| 展开与截屏 | 先拖到边缘，再开笔记、截图、待办。键位不随内容伸缩跳动，截图 × 始终可达，工作区滚动和文本选择不应拖动控制板。 |
| 切屏与恢复 | 单屏与实体异倍率双屏，分别试台前调度开关、应用窗口总览、睡眠、拔插、重开。读回目标窗口与控制板位置，区分系统回排及应用写入。 |
| 长时与性能 | 空闲、视频播放和反复出入全屏分别测。统计实际窗口变化、辅助功能调用、主线程等待和错移次数。高刷新率下用连续帧核对跳动，末帧静态图不足以验收。 |

## 逐项核查表

### 控制板与全屏

相关测试入口为 `AdaptiveWorkbenchTests`、`DomainButtonBoardTests`、`FullscreenColumnTests`、`FullscreenRuntimeTransitionTests`、`WorkspacePanelTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-SIDEBAR-MINIMIZE-001](../../../ISSUE_HISTORY.md#np-sidebar-minimize-001) | 新规 | 缩成可见竖排，沿边上下拖动。按键外缘拖动不激活，轻点仍执行，移回起点能结束手势 |
| [NP-SIDEBAR-ENTRY-001](../../../ISSUE_HISTORY.md#np-sidebar-entry-001) | 新规 | 手动按钮不因空内容、无图或后台加载消失。音乐不占键，文件入口不再出现 |
| [NP-DUAL-SURFACE-001](../../../ISSUE_HISTORY.md#np-dual-surface-001) | 新规 | 同一时刻只显示一个手动工作板。三、四键同宽同字号，截图整板替换 |
| [NP-DUAL-SURFACE-LABEL-CONTRAST-001](../../../ISSUE_HISTORY.md#np-dual-surface-label-contrast-001) | 新规 | 纯图标设计同时检查选中、悬停、深浅与高对比，保留可朗读名称 |
| [NP-DUAL-SURFACE-OVERFLOW-STATE-001](../../../ISSUE_HISTORY.md#np-dual-surface-overflow-state-001) | 回归 | 展开更多后手动选中与收起一致，播放不会抢占或撑开菜单 |
| [NP-010-DOMAIN-ENTRY-001](../../../ISSUE_HISTORY.md#np-010-domain-entry-001) | 新规 | 240 pt 可排四个 56 pt 键，紧缩先减间距。旧音乐置顶不消耗名额 |
| [NP-010-AUTO-PRESENTATION-001](../../../ISSUE_HISTORY.md#np-010-auto-presentation-001) | 新规 | 播放中手动切板，结束后依当前播放状态恢复，暂停及停止时收起 |
| [NP-011-HORIZONTAL-ANCHOR-001](../../../ISSUE_HISTORY.md#np-011-horizontal-anchor-001) | 回归 | 上下停靠时按原屏幕坐标再点同一键，不误选相邻工具 |
| [NP-UI-SCROLL-001](../../../ISSUE_HISTORY.md#np-ui-scroll-001) | 回归 | 浅深外观检查各面板滚动提示，区分控件与内容，历史可连续到达 |

### 窗口、避让与退出

相关测试入口为 `OrdinaryWindowManagerTests`、`StageManagerPanelPlacementTests`、`TerminationRecoveryDesktopTests`、`ApplicationTerminationPreparationTests`、`UpdateRelaunchTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-010-QUIT-UPDATE-BLOCK-001](../../../ISSUE_HISTORY.md#np-010-quit-update-block-001) | P0 | 全屏目标回桌面、关窗、重试退出、正常退出时安装和重开。不丢未恢复记录，不因陈旧记录循环阻止退出 |
| [NP-EXIT-UPDATE-001](../../../ISSUE_HISTORY.md#np-exit-update-001) | 回归 | 保留旧签名宿主退出被拒的独立证据，核对更新下载后正常关闭、取消重试和资料读回 |
| [NP-AVOIDANCE-CROSS-DISPLAY-001](../../../ISSUE_HISTORY.md#np-avoidance-cross-display-001) | 实机异常 | 窗口总览前后配对原始位置与写入记录，对照台前调度开关、不同缩放、跨屏、拔插后退出 |
| [NP-AVOIDANCE-001](../../../ISSUE_HISTORY.md#np-avoidance-001) | 回归 | 普通窗口按实际占用保留可用空间。用户手动调过的尺寸不被旧恢复值覆盖 |
| [NP-011-AVOIDANCE-JOURNAL-001](../../../ISSUE_HISTORY.md#np-011-avoidance-journal-001) | P1 | 重开旧日志、超限日志、中断写入后恢复，未知窗口不提前销账，已关闭的窗口释放记录 |
| [NP-014-EDGE-CLEARANCE-AND-ANCHOR-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L171) | P1 | 四边停靠、顶部贴合、主副屏和菜单栏变化。读回内侧 8 pt 间隔和拖宽后的实际位置 |
| [NP-STAGE-MANAGER-AVOIDANCE-001](../../../ISSUE_HISTORY.md#np-stage-manager-avoidance-001) | 回归 | 系统缩略栏出现、悬停、移动、消失后重复测量，不把 Apple 台前调度等同 R4 |
| [NP-SESSION-WAKE-READBACK-001](../../../ISSUE_HISTORY.md#np-session-wake-readback-001) | 回归 | 唤醒首轮尚未就绪时可再次恢复，不重复启动观察或遗失当前屏 |

### 截图选择、历史与交付

相关测试入口为 `TrayCaptureSessionTests`、`FilteredScreenshotCaptureTests`、`TrayThumbnailTests`、`TrayOriginalPreparationTests`、`BrowserReceiverTests`、`TrayAttachmentPreparationTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-SCREENSHOT-NATIVE-EXPERIENCE-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L26) | P1 | 窗口、区域、全屏及跨倍率屏连续切换，逐帧核对闪烁、高亮位置、最终像素、自身窗口排除与取消 |
| [NP-010-CAPTURE-ENTRY-001](../../../ISSUE_HISTORY.md#np-010-capture-entry-001) | 新规 | 从任一相机位置直接进入默认模式，× 取代图标。切换、快速取消与附加均不误触原键 |
| [NP-CAPTURE-WINDOW-TARGET-001](../../../ISSUE_HISTORY.md#np-capture-window-target-001) | 回归 | 核对被点窗口、内部采样、遮挡高亮和落盘原图，避免选中一窗却采到另一窗 |
| [NP-SCREENSHOT-SCROLL-001](../../../ISSUE_HISTORY.md#np-screenshot-scroll-001) | 回归 | 真实触控板慢滑、惯性和快速反向切换，返回最新端无闪烁、跳位和提前收窄 |
| [NP-TRAY-ORIENTATION-001](../../../ISSUE_HISTORY.md#np-tray-orientation-001) | 回归 | 四个方向都能纵向看更早截图，确认新旧顺序、最新四项、过期后历史入口 |
| [NP-TRAY-REFRESH-001](../../../ISSUE_HISTORY.md#np-tray-refresh-001) | 回归 | 列表刷新临时失败保留现有图，恢复后去重，不用空数组覆盖历史 |
| [NP-010-TRAY-HIT-001](../../../ISSUE_HISTORY.md#np-010-tray-hit-001) | 回归 | 用极宽与极高截图点击卡片边缘及拖出，热区不随图片内容变窄 |
| [NP-010-TRAY-FEEDBACK-001](../../../ISSUE_HISTORY.md#np-010-tray-feedback-001) | 回归 | 首次授权、拒绝、重试和目标不支持时有可读提示。授权完成不自行重试附加 |
| [NP-TRAY-ATTACH-CRITICAL-001](../../../ISSUE_HISTORY.md#np-tray-attach-critical-001) | 回归 | 点一次只附加指定原图，目标草稿保留已有内容，不受全表刷新阻塞，不代发消息 |
| [NP-014-ATTACHMENT-LIFETIME-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L201) | 共用 | 移除旧文件业务后仍检查截图目标。成功、取消、来源失效均释放草稿，切换目标不得重放 |
| [NP-TRAY-DRAG-CRASH-001](../../../ISSUE_HISTORY.md#np-tray-drag-crash-001) | P1 | 保留原始堆损坏未定位事实。持拖时插图、替换、取消和拒收，核对进程、原件与接收端身份 |
| [NP-TRAY-DRAG-READINESS-001](../../../ISSUE_HISTORY.md#np-tray-drag-readiness-001) | 回归 | 刚出现缩略图立即拖动，原图未就绪时不静默丢操作或误交另一张 |
| [NP-011-TRAY-DRAG-ORIGINAL-001](../../../ISSUE_HISTORY.md#np-011-tray-drag-original-001) | 回归 | 预读与开始拖动之间同路径替换，读原件前重新校验身份和摘要 |

### 截图仓库与多选

相关测试入口为 `ScreenshotArchiveBrowsingTests`、`ScreenshotArchiveScrollTests`、`ArchiveSelectionInputTests`、`ArchiveNativeTransferTests`、`ScreenshotArchiveDeletionTests`、`ScreenshotArchiveDragLifetimeTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-WAREHOUSE-SCREENSHOT-001](../../../ISSUE_HISTORY.md#np-warehouse-screenshot-001) | P1 | 大量历史中打开详情后返回，手动向上浏览时连拍，新图到达不强制拉回。主动回到最新仍有效 |
| [NP-WAREHOUSE-SCREENSHOT-002](../../../ISSUE_HISTORY.md#np-warehouse-screenshot-002) | 回归 | 清理失效条目不删其他原图或操作记录，展开同一预览不反复读取 |
| [NP-010-ARCHIVE-SELECTION-INPUT-001](../../../ISSUE_HISTORY.md#np-010-archive-selection-input-001) | 回归 | 原生辅助功能点击、多选和普通鼠标点击的范围一致，不继承无关的全局按键 |
| [NP-011-ARCHIVE-COPY-ORDER-001](../../../ISSUE_HISTORY.md#np-011-archive-copy-order-001) | 回归 | 先复制慢图再复制快图，较早结果不得覆盖最后一次复制或外部剪贴板 |
| [NP-011-ARCHIVE-DELETE-UX-001](../../../ISSUE_HISTORY.md#np-011-archive-delete-ux-001) | 回归 | 同一删除意图保留单一入口，按项回执，失败项仍可重试，废纸篓可还原 |
| [NP-011-ARCHIVE-DRAG-READS-001](../../../ISSUE_HISTORY.md#np-011-archive-drag-reads-001) | 回归 | 多选后立即取消不预读整批。接收端已请求的原图在关窗后仍可读 |
| [NP-011-ARCHIVE-QUERY-TARGET-001](../../../ISSUE_HISTORY.md#np-011-archive-query-target-001) | 回归 | 换词后立即全选、删除，目标必须属于当前筛选，过期结果不可操作 |
| [NP-011-SELECTION-TRANSFER-001](../../../ISSUE_HISTORY.md#np-011-selection-transfer-001) | 回归 | 从不同选中行拖出，接收端内容和顺序一致，右键菜单明确当前项或整组选项 |

### 连续记事本

相关测试入口为 `NotebookSearchFocusTests`、`NotebookCompositionHandoffTests`、`NotebookCompositionRebaseTests`、`NotebookUndoRoutingTests`、`NotebookDocumentHistoryTests`、`NotebookIncrementalPersistenceTests`、`NotebookExportNativeTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-NOTE-SEARCH-FOCUS-001](../../../ISSUE_HISTORY.md#np-note-search-focus-001) | P0 | 仓库查找首次展开、关闭重开、已有查询、快速切窗时直接用拼音输入。首键只到搜索框，正文、选区和落盘不变 |
| [NP-NOTE-IME-COMPOSITION-001](../../../ISSUE_HISTORY.md#np-note-ime-composition-001) | 关联 | 未上屏候选中切到待办、查找、侧栏，比较确认与取消后正文，不生成假撇号，不吞用户合法撇号 |
| [NP-010-NOTE-BODY-VISIBILITY-001](../../../ISSUE_HISTORY.md#np-010-note-body-visibility-001) | P1 | 正文短暂空白时配对同帧原图、窗口栈、焦点和目标进程，区分遮挡和绘制缺失 |
| [NP-NOTE-001](../../../ISSUE_HISTORY.md#np-note-001) | 回归 | 连续编辑、跨日空页、历史选区与固定高度。空间临时不足后恢复用户设定高度 |
| [NP-NOTE-CROSS-SURFACE-001](../../../ISSUE_HISTORY.md#np-note-cross-surface-001) | 回归 | 侧栏与仓库交替编辑，卸载旧编辑器时不覆盖另一个表面的新正文 |
| [NP-NOTE-JOURNAL-RECOVERY-001](../../../ISSUE_HISTORY.md#np-note-journal-recovery-001) | 回归 | 截断增量后续写并重开，部分恢复须明确提示且原资料可追溯 |
| [NP-NOTE-RECOVERY-001](../../../ISSUE_HISTORY.md#np-note-recovery-001) | 回归 | 主档损坏时侧栏与仓库都能进入恢复。确认前不覆盖唯一有效副本 |
| [NP-NOTE-SEARCH-001](../../../ISSUE_HISTORY.md#np-note-search-001) | 回归 | 正向反向逐个命中相同词，包含中文、标点、长文本与标题无关的正文 |
| [NP-NOTE-UNDO-INPUT-001](../../../ISSUE_HISTORY.md#np-note-undo-input-001) | 回归 | 通过菜单和键盘分别撤销与重做，核对输入分组及另一表面读回 |
| [NP-010-NOTE-UNDO-001](../../../ISSUE_HISTORY.md#np-010-note-undo-001) | 回归 | 同一段跨表面输入后从任一面撤销、重做，重开保持预期全文 |
| [NP-010-NOTE-EXPORT-001](../../../ISSUE_HISTORY.md#np-010-note-export-001) | 回归 | 导出取消、覆盖同名拒绝与确认，检查目标内容、旧文件和原书写日期 |
| [NP-011-NOTE-DATE-UNDO-001](../../../ISSUE_HISTORY.md#np-011-note-date-undo-001) | 回归 | 跨日期编辑与撤销同时恢复文字及日期归属，不按撤销时间重分日 |
| [NP-011-NOTE-FIRST-CLICK-001](../../../ISSUE_HISTORY.md#np-011-note-first-click-001) | 回归 | 从侧栏返回仓库，首次点击即可正确定位插入点，无须二次激活 |
| [NP-011-NOTE-SEARCH-INDEX-001](../../../ISSUE_HISTORY.md#np-011-note-search-index-001) | 回归 | 关闭后换查询从正确命中开头遍历，不沿用旧命中序号 |
| [NP-011-NOTE-SELECTION-DRIFT-001](../../../ISSUE_HISTORY.md#np-011-note-selection-drift-001) | 回归 | 侧栏在仓库选区前插入和删除字符，核对选区内容与光标偏移 |
| [NP-011-NOTE-TASK-SEARCH-001](../../../ISSUE_HISTORY.md#np-011-note-task-search-001) | 回归 | 持续编辑待办时，记事本正文检索和选中项不失效 |

### 待办与草稿

相关测试入口为 `TaskAdditionFocusTests`、`TaskCompletionDraftRegressionTests`、`TaskRecoveryTests`、`TaskPresentationContinuityTests`、`QuickNotesPersistenceTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-TASK-ACCESSIBILITY-001](../../../ISSUE_HISTORY.md#np-task-accessibility-001) | 回归 | 用原生辅助功能添加时核对结果和返回状态，不因异常回执重复创建 |
| [NP-TASK-ADD-FOCUS-001](../../../ISSUE_HISTORY.md#np-task-add-focus-001) | 回归 | 空列表、长列表和筛选下新增，首键进入新草稿。清空查询后核对新标识与重开读回 |
| [NP-TASK-PERSISTENCE-001](../../../ISSUE_HISTORY.md#np-task-persistence-001) | 回归 | 停用任一模块不打断另一模块保存。慢盘下持续输入不阻塞，重启内容一致 |
| [NP-TASK-WAREHOUSE-001](../../../ISSUE_HISTORY.md#np-task-warehouse-001) | 回归 | 查询中新增、清空、完成与恢复可达，保留用户可预期的筛选上下文 |
| [NP-010-TASK-PRESENTATION-001](../../../ISSUE_HISTORY.md#np-010-task-presentation-001) | 回归 | 窄栏换行和长任务展开正确，同日完成状态切换不产生歧义的重复日期 |
| [NP-010-TASK-RECOVERY-001](../../../ISSUE_HISTORY.md#np-010-task-recovery-001) | 回归 | 误删后可恢复原内容和状态，撤销完成不丢编辑中的任务草稿 |
| [NP-011-TASK-EMPTY-DRAFT-001](../../../ISSUE_HISTORY.md#np-011-task-empty-draft-001) | 回归 | 新增后放弃不落空白记录，反复操作与重启后不累积幽灵待办 |

### 音乐和歌词

相关测试入口为 `HostLyricsPresentationTests`、`FullscreenLyricMountTests`、`ChineseLyricCoverageTests`、`EnglishLyricFallbackTests`、`LyricSourceIdentityTests`、`LyricScriptPresentationTests`、`LyricReaderInteractionTests`、`PlaybackSessionLifetimeTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-015-LYRICS-COVERAGE-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L27) | 关联 | 按中英文、合作艺人、原唱和不同录音分组抽样统计自动命中、错配、缺词、简体显示与纯音乐误判 |
| [NP-011-LYRICS-TITLE-001](../../../ISSUE_HISTORY.md#np-011-lyrics-title-001) | 跟踪 | 同字不同序及重复字不同的歌名不得共用歌词，离线重听复核身份 |
| [NP-011-LYRICS-VERSION-001](../../../ISSUE_HISTORY.md#np-011-lyrics-version-001) | 跟踪 | 同版演唱会、伴奏和重制的等价标注可匹配，真正不同录音不得自动套用 |
| [NP-011-LYRICS-CACHE-READ-001](../../../ISSUE_HISTORY.md#np-011-lyrics-cache-read-001) | 跟踪 | 访问时间写失败仍保留有效离线歌词，重开可再次读取 |
| [NP-011-LYRICS-INDEX-LIMIT-001](../../../ISSUE_HISTORY.md#np-011-lyrics-index-limit-001) | 跟踪 | 恰好达到写入上限后重开，读写容量一致，不连带丢失历史 |
| [NP-LYRICS-PERSISTENCE-001](../../../ISSUE_HISTORY.md#np-lyrics-persistence-001) | 跟踪 | LRC 和纯文本之间切换后模拟写失败，重开保留上次已提交的绑定和格式 |
| [NP-011-LYRICS-TIMING-001](../../../ISSUE_HISTORY.md#np-011-lyrics-timing-001) | 跟踪 | 无时间轴不提供无效偏移。逐字、逐行校准、拖进度和恢复播放后时间正确 |
| [NP-011-LYRICS-OFFLINE-MENU-001](../../../ISSUE_HISTORY.md#np-011-lyrics-offline-menu-001) | 跟踪 | 离线时不提供无法使用的在线查找，已有候选和本地导入可用 |
| [NP-011-LYRICS-RANGE-001](../../../ISSUE_HISTORY.md#np-011-lyrics-range-001) | 回归 | 从正文跨多行拖选并复制，核对文字、换行和起止位置 |
| [NP-LYRICS-CURRENT-LINE-001](../../../ISSUE_HISTORY.md#np-lyrics-current-line-001) | 新规 | 暂停时隐藏自动板。完整歌词页可保留当前句，恢复后跳到实际播放位置 |
| [NP-LYRICS-DETAIL-INSETS-001](../../../ISSUE_HISTORY.md#np-lyrics-detail-insets-001) | 回归 | 窄窗和大字号下详情正文、导航和右侧操作边距不互相覆盖 |
| [NP-LYRICS-EMPTY-READER-001](../../../ISSUE_HISTORY.md#np-lyrics-empty-reader-001) | 回归 | 无歌词或纯音乐给出有效状态，不留下空白整页和无意义跳转 |
| [NP-LYRICS-FULL-WINDOW-001](../../../ISSUE_HISTORY.md#np-lyrics-full-window-001) | 回归 | 手动工具抢占侧栏后，完整歌词页仍按播放时钟同步 |
| [NP-LYRICS-IMPORT-001](../../../ISSUE_HISTORY.md#np-lyrics-import-001) | 回归 | 错误 LRC 偏移给出准确的中文错误信息，不覆盖当前可用歌词 |
| [NP-LYRICS-LINE-SEEK-001](../../../ISSUE_HISTORY.md#np-lyrics-line-seek-001) | 回归 | 有时间轴的普通行和选中文本均可从该句播放，结果由实际播放器读回 |
| [NP-LYRICS-ROW-HIT-001](../../../ISSUE_HISTORY.md#np-lyrics-row-hit-001) | 回归 | 管理页整行文字、留白和箭头均进入同一详情，不依赖某个小图标 |
| [NP-LYRICS-SESSION-LIFECYCLE-001](../../../ISSUE_HISTORY.md#np-lyrics-session-lifecycle-001) | 回归 | 睡眠、唤醒、切歌和快速重连后，旧封面与旧歌词回调不得越过当前会话 |
| [NP-MUSIC-UNAVAILABLE-SURFACE-001](../../../ISSUE_HISTORY.md#np-music-unavailable-surface-001) | 新规 | 不可用模块不生成空白板。仅有效播放、无手动板时自动呈现，管理页提供恢复入口 |

### 安装、模块和权限

相关测试入口为 `OfficialModulesTests`、`PublicReleasePresetTests`、`ModuleSwitchCoordinatorTests`、`ModuleRecoveryPopoverTests`、`RetainedHistoryAvailabilityTests`、`ProductPermissionsTests`、`ProductPermissionGuidanceTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-MODULE-REMOVE-001](../../../ISSUE_HISTORY.md#np-module-remove-001) | P1 | 卸载中断或部分删除后重启，状态一致，可重试，歌词、截图及个人资料不误删 |
| [NP-011-OFFLINE-MODULE-001](../../../ISSUE_HISTORY.md#np-011-offline-module-001) | P1 | 已启用、停用、卸载分别升级后断网冷启，旧有效资源可复用，无效资源拒绝且可恢复 |
| [NP-010-LIBRARY-AVAILABILITY-001](../../../ISSUE_HISTORY.md#np-010-library-availability-001) | P1 | 停用、零内容、部分恢复与安装失败四态下历史入口和可用恢复操作一致 |
| [NP-013-MODULE-RECOVERY-SWITCH-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L235) | P2 | 恢复完成后首次切换直接可用，不留过期的弹窗或错误选中态 |
| [NP-013-AX-GRANT-OCCLUSION-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L204) | P2 | 窄屏打开系统权限页面，授权开关不被侧栏挡住。拒绝、返回、重新授权后恢复原状态 |
| [NP-MODULE-REPOSITORY-001](../../../ISSUE_HISTORY.md#np-module-repository-001) | 回归 | 启停影响可用工作板与仓库操作，历史资料不因停用消失 |
| [NP-011-MODULE-ENABLE-SAVE-001](../../../ISSUE_HISTORY.md#np-011-module-enable-save-001) | 回归 | 一个模块校验中切换另一个，重启只读回成功提交的选择 |
| [NP-PERMISSION-GUIDANCE-001](../../../ISSUE_HISTORY.md#np-permission-guidance-001) | 回归 | 首次授权只请求当前能力所需权限，不唤醒无关浏览器。撤销单项权限不瘫痪其他模块 |
| [NP-LOGIN-ITEM-GUIDANCE-001](../../../ISSUE_HISTORY.md#np-login-item-guidance-001) | 回归 | 已在应用程序目录的签名包能注册、取消、重开后读回，不反复提醒移动 |

### 主窗口、性能与反馈

相关测试入口为 `MainWindowGeometryTests`、`MainWindowNavigationTests`、`SettingsExperienceTests`、`NativeActionButtonTests`、`ProductFeedbackTests`、`ProductPreviewProgramTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-011-FEEDBACK-PREVIEW-001](../../../ISSUE_HISTORY.md#np-011-feedback-preview-001) | P2 | 小窗从底部打开短文与长文预览，首行和确认可见。返回继续编辑时焦点与草稿不丢失 |
| [NP-016-STARTUP-RESPONSIVENESS-001](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L31) | 跟踪 | 分别测空配置和升级配置下启动、设置首次打开、再次打开。区分窗口真正可见和内部回调 |
| [NP-SETTINGS-PERF-001](../../../ISSUE_HISTORY.md#np-settings-perf-001) | 回归 | 连续切页、拖滑块和持久化期间不冻结，旧回执不覆盖最后一次编辑 |
| [NP-STABLE-BACKGROUND-COST-001](../../../ISSUE_HISTORY.md#np-stable-background-cost-001) | 回归 | 分别测空闲、播放、全屏及切换前台的 CPU 与调用频率。自动避让不得持续遍历完整窗口树 |
| [NP-MAIN-WINDOW-ICON-001](../../../ISSUE_HISTORY.md#np-main-window-icon-001) | 回归 | 首次绘制不等图标服务，异步图标返回时校验目标仍在 |
| [NP-MAIN-WINDOW-ZOOM-001](../../../ISSUE_HISTORY.md#np-main-window-zoom-001) | 回归 | 放大和还原后左栏不挡红黄绿窗控。小屏同时检查侧栏和管理窗的交叠 |
| [NP-010-MAIN-WINDOW-IA-001](../../../ISSUE_HISTORY.md#np-010-main-window-ia-001) | 回归 | 打开与设置复用同一管理窗，入口指向正确内容，侧栏不额外塞管理快捷键 |
| [NP-010-LIBRARY-CONTEXT-001](../../../ISSUE_HISTORY.md#np-010-library-context-001) | 回归 | 切仓库后返回，恢复筛选和可见上下文，失效项目不会继续被操作 |
| [NP-011-TOOLBAR-HIT-001](../../../ISSUE_HISTORY.md#np-011-toolbar-hit-001) | 回归 | 缩窗后工具栏文字、留白和图标可稳定点击，邻键不误触 |
| [NP-EDIT-MENU-LOCALIZATION-001](../../../ISSUE_HISTORY.md#np-edit-menu-localization-001) | 回归 | 简体中文下菜单与读屏的撤销、重做文案一致 |
| [NP-FEEDBACK-001](../../../ISSUE_HISTORY.md#np-feedback-001) | 暂缓 | 保留 Nearpane 自身反馈入口与确认，后端身份迁移沿用既有暂缓裁决，不发送真实反馈 |
| [NP-011-FEEDBACK-ENTRY-001](../../../ISSUE_HISTORY.md#np-011-feedback-entry-001) | 回归 | 点击反馈整行文字可展开，箭头与读屏语义一致 |
| [NP-FEEDBACK-CANCEL-001](../../../ISSUE_HISTORY.md#np-feedback-cancel-001) | 回归 | 未投递草稿允许直接取消，已提交反馈才进入服务端撤销语义 |
| [NP-FEEDBACK-DRAFT-001](../../../ISSUE_HISTORY.md#np-feedback-draft-001) | 回归 | 磁盘不可写时预览不抹掉未保存状态，恢复可写后补存并读回 |
| [NP-FEEDBACK-QUIT-RESUME-001](../../../ISSUE_HISTORY.md#np-feedback-quit-resume-001) | 回归 | 因资料保存阻止退出后，返回应用还能再次打开反馈 |
| [NP-DEV-001](../../../ISSUE_HISTORY.md#np-dev-001) | 常设 | 修同一触发机制，覆盖正反例、用户意图冲突及恢复路径，不按某台机器或资料路径分支 |

### 已退出正式构建的文件板

以下各行只回查退役边界。旧源码与已有资料保留，前台、设置、拖入、仓库、权限和后台服务均不加载。用打包检查核对实际输入和旧配置迁移，另测截图仓库与截图附加不受影响。

相关测试入口为 `PublicReleasePresetTests`、`QuickNotesModuleMigrationTests`。

| 原编号 | 处置 | 退役的旧业务 |
|---|---|---|
| [NP-010-FILE-INSPECTION-001](../../../ISSUE_HISTORY.md#np-010-file-inspection-001) | 退役 | 旧文件内容辨认与快速查看 |
| [NP-011-FILE-DROP-IDENTITY-001](../../../ISSUE_HISTORY.md#np-011-file-drop-identity-001) | 退役 | 排队拖入时同路径源被替换 |
| [NP-011-FILE-RESTORE-IDENTITY-001](../../../ISSUE_HISTORY.md#np-011-file-restore-identity-001) | 退役 | 恢复时同目录其他文件冒名 |
| [NP-011-FILE-STALE-URL-001](../../../ISSUE_HISTORY.md#np-011-file-stale-url-001) | 退役 | 保存副本移走后仍导出失效路径 |
| [NP-011-FILE-VERSION-LABEL-001](../../../ISSUE_HISTORY.md#np-011-file-version-label-001) | 退役 | 同名不同版本标签 |
| [NP-FILE-AUTO-IMPORT-001](../../../ISSUE_HISTORY.md#np-file-auto-import-001) | 退役 | 下载目录观察、暂停、改名和续传 |
| [NP-FILE-CLICK-ATTACH-001](../../../ISSUE_HISTORY.md#np-file-click-attach-001) | 退役 | 普通文件卡片点击附加 |
| [NP-FILE-DISPLAY-TIME-001](../../../ISSUE_HISTORY.md#np-file-display-time-001) | 退役 | 外部改名重置保存时间 |
| [NP-FILE-DRAG-001](../../../ISSUE_HISTORY.md#np-file-drag-001) | 退役 | 普通文件仓库连续拖出失败 |
| [NP-FILE-FILTER-DELETE-001](../../../ISSUE_HISTORY.md#np-file-filter-delete-001) | 退役 | 文件筛选后删除误伤外部原件 |
| [NP-FILE-IMPORT-001](../../../ISSUE_HISTORY.md#np-file-import-001) | 退役 | 普通文件收录及错误提示覆盖 |
| [NP-FILE-TRASH-NAME-001](../../../ISSUE_HISTORY.md#np-file-trash-name-001) | 退役 | 文件副本移到废纸篓后的显示名与恢复 |
| [NP-FILE-WAREHOUSE-001](../../../ISSUE_HISTORY.md#np-file-warehouse-001) | 退役 | 文件仓库清理与原件标识 |
| [NP-FILE-WAREHOUSE-002](../../../ISSUE_HISTORY.md#np-file-warehouse-002) | 退役 | 目录元数据隐藏有效的保存文件 |
| [NP-FILE-WAREHOUSE-003](../../../ISSUE_HISTORY.md#np-file-warehouse-003) | 退役 | 单一不可读目录阻塞全部普通文件 |

### 独立开发线

仅在 [R4 独立开发线](https://github.com/haohongfei2001-png/nearpane/pull/16) 验证，不占用 Stable 交付范围。

相关测试入口为 `StageWindowEngineTests`、`R4ToolTests`。

| 原编号 | 处置 | 核查目标 |
|---|---|---|
| [NP-WINDOW-PREVIEW-STREAM-001](../../../ISSUE_HISTORY.md#np-window-preview-stream-001) | Beta | 八个窗口逐个核对首帧、身份、更新、失败超时及资源释放 |
| [NP-R4-LYRIC-VIEWPORT-001](../../../ISSUE_HISTORY.md#np-r4-lyric-viewport-001) | Beta | 八工作组下进度控件、内容边界、滚动前后尺寸与播放状态 |
