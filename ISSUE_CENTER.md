# Nearpane 当前问题中心

**职责：** 本文件是唯一的当前状态、优先级和下一步工作入口；不再重复存放长篇巡检日志。
**状态基准：** 2026-12-12；Stable 0.0.12（132）开发线；PR #70，分支 feature/stable-012-continuity，本次整理前 HEAD 4393f15d8767b1ec41f0d9a3ab55b7fea9707353。
**版本边界：** 0.0.12 仍是开发候选，PR #70 尚未合并；当前公开正式版仍为 0.0.9，生产更新源未改变。签名 132 候选的构建提交为 fdc471f；PR HEAD、签名候选和巡检 ad-hoc 构建是不同身份，不得混用。
**完整证据：** [ISSUE_HISTORY.md](ISSUE_HISTORY.md) 保存原始 3,554 行问题中心、完整历史记录和原始证据链接。本次没有删除任何问题记录或证据。

## 1. 当前未关闭的 Stable 问题

下表只列仍需修复、验证或完成发行验收的事项。源码测试通过、某次未复现或单一候选通过，不自动等于问题关闭。

| 优先级 | 问题编号 | 当前判断 | 下一步关闭条件 |
|---|---|---|---|
| P0 | **NP-010-QUIT-UPDATE-BLOCK-001** | 129→132 隔离签名升级、132 新装及 132 正常退出已通过；自动重启、132 主动安装后续版本、公网分发及历史 127 拒绝退出的具体 guard 尚未验证。 | 用真实签名宿主覆盖自动重启、主动安装、取消后普通退出、失败重试、资料恢复及历史 127 故障条件；保留签名、公证和用户资料。 |
| P1 | **NP-TRAY-DRAG-CRASH-001** | 旧版正式宿主发生过 malloc 堆损坏；首次破坏内存的位置仍未定位。132 的拖动、原件身份和独立接收测试通过，不足以证明历史崩溃根因已消除。 | 在真实签名宿主定位首次无效写入或释放；覆盖拖动期间刷新、取消、拒收、源替换和连续拖动，并核对宿主、接收端、原图与队列状态。 |
| P1 | **NP-010-NOTE-BODY-VISIBILITY-001** | 历史上出现过仓库记事本正文单帧被空白窗口遮挡；后续样本未重现，但原始单帧仍缺同一时刻的完整窗口栈配对证据，根因未闭环。 | 取得同一时刻的原始画面、WindowServer 窗口栈、AX 命中和进程身份，区分真实遮挡、短暂绘制与采集误差。 |
| P1 | **NP-011-AVOIDANCE-JOURNAL-001** | 日志边界修订已进入 132；普通退出及 129→132 安装路径通过，自动重启和剩余异常恢复条件尚未完成验证。 | 验证自动重启、非正常终止后重开、旧日志兼容及恢复记录回收；不得丢弃身份未知或仍存活窗口的恢复义务。 |
| P1 | **NP-MODULE-REMOVE-001** | 正常卸载、确认和资料保留已通过 #69；卸载中断并遇到 Cocoa 513 时，标记、残留容器和下次启动安装状态仍可能不一致。 | 对父目录不可写、部分删除、进程中断和重启逐项故障注入；证明状态一致、可安全重试且不误删用户资料。 |
| P1 | **NP-010-LIBRARY-AVAILABILITY-001** | 两个故障分支仍需独立处理：没有启用内容模块时仓库入口回退到设置；停用模块后读取失败可能被误报为没有历史资料。 | 验证零内容入口、停用后的只读历史、主档损坏与备份恢复；读取失败必须与空资料明确区分，不得触发模块自动启用或写入。 |
| P1 | **NP-AVOIDANCE-CROSS-DISPLAY-001** | 单屏几何、全屏和虚拟显示器断开样本已有证据；实体多显示器、真实拔插及不同显示器缩放组合尚未完成验收。 | 在实体多屏环境验证窗口归属屏、预留边缘、跨屏窗口、拔插和恢复；不得以虚拟屏测试替代实机结论。 |
| P1 | **NP-011-OFFLINE-MODULE-001** | 隔离安装目录中 13 个旧包的完整性校验通过；真实签名宿主升级后断网启动的端到端验收仍未完成。 | 用正式签名升级包，在断网、已启用、已停用和已卸载状态下验证模块启动、签名拒绝及资料保留。 |
| P1/P2 | **NP-FILE-IMPORT-001、NP-FILE-AUTO-IMPORT-001、NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001、NP-011-FILE-STALE-URL-001、NP-011-FILE-VERSION-LABEL-001** | 132 的收录、迟到回执和原生副本预览回归已通过；第 36 批真实 Finder/Chrome 验收已有实际收件和摘要一致证据，但不同身份、回投及迟到回调边界仍须按原条目分别销项。 | 分别覆盖同目录其他文件接管身份、批量排队期间源替换、外部改名、失效路径、同名版本、重启后状态；不能用一次成功拖放关闭所有子项。 |
| P1/P2 | **NP-011-LYRICS-TITLE-001、NP-011-LYRICS-VERSION-001、NP-011-LYRICS-CACHE-READ-001、NP-011-LYRICS-INDEX-LIMIT-001、NP-LYRICS-PERSISTENCE-001、NP-011-LYRICS-TIMING-001、NP-011-LYRICS-OFFLINE-MENU-001** | 132 源码回归通过；签名实包中的在线歌词、缓存长期读回及离线菜单行为仍待验证。 | 在签名 132 实包中覆盖在线/离线切换、版本选择、缓存重开、索引边界、写入失败回滚和长期读回。 |
| P2 | **NP-011-LYRICS-RANGE-001** | 131 签名包已确认跨行拖选复制被限制在起始行，剪贴板内容被截短；尚无 132 签名实包修复证据。 | 将完整歌词作为连续文本验证同一行、跨行、反向、重复选择、滚动后复制及旧选区清除；以真实剪贴板读回为准。 |
| P2 | **NP-011-FEEDBACK-ENTRY-001** | 反馈卡片标题文字不能展开，只有左侧箭头有效；两台隔离桌面均已确认。 | 让标题与箭头共享整行开合命中区，并验证键盘、窄窗和常规窗行为。 |
| P2 | **NP-011-FEEDBACK-PREVIEW-001** | 点击预览后正文和确认按钮可能落在窗口下方，用户需要继续滚动才能看到预览内容。 | 在窄窗、常规窗、长短正文下从可视区底部打开预览；正文与确认动作必须进入可见区域，不能自动发送。 |
| P3 | **NP-011-NOTE-SEARCH-INDEX-001** | 132 已验证原有命中序号跳号不再复现；零结果后旧词仍呈灰色选区的相邻视觉问题已确认，不能把它写成原跳号缺陷仍未修复。 | 单独验证零命中、关闭查找、切换新词及手动选区；若仍影响理解，按视觉残留范围修复或另立子项。 |

## 2. Beta R4 独立待办

Beta R4 继续独立于 Stable 开发和发行，不得把其问题混入 Stable 发布阻断，也不得因 Stable 合并而关闭。

| 优先级 | 问题编号 | 当前状态 | 下一步 |
|---|---|---|---|
| P1（Beta） | **NP-WINDOW-PREVIEW-STREAM-001** | 八窗口原生场景曾通过，但此前出现 7/8 活动流和首帧缺失；仍需重复压力验收确认瞬态与资源清理修复。 | 保留八个真实窗口，逐窗核对实时帧、身份、尺寸、启动失败、首帧超时及后续变化。 |
| P1（Beta） | **NP-R4-LYRIC-VIEWPORT-001** | 八工作组压力场景中音乐板进度控件缺失，精确 content bounds 与根因尚未确定。 | 在同一原生场景记录滚动前后内容边界、控件矩形和播放器状态；不得弱化断言或删除压力场景。 |

## 3. 0.0.12（132）已验证范围与明确边界

以下是当前候选的范围性结论，不等于所有设备、所有系统状态或正式发行包均已验收。

| 问题范围 | 已验证内容 | 不代表已完成的事项 |
|---|---|---|
| **NP-011-ARCHIVE-QUERY-TARGET-001、NP-011-ARCHIVE-COPY-ORDER-001、NP-011-ARCHIVE-DRAG-READS-001、NP-011-SELECTION-TRANSFER-001** | 查询代次、复制顺序、按需读取和选择集拖出回归通过。 | 不关闭 **NP-TRAY-DRAG-CRASH-001** 的历史堆损坏根因。 |
| **NP-011-NOTE-DATE-UNDO-001、NP-011-NOTE-SELECTION-DRIFT-001、NP-011-NOTE-TASK-SEARCH-001、NP-011-TASK-EMPTY-DRAFT-001、NP-010-TASK-PRESENTATION-001** | 日期撤销、双窗手选、空待办、异常退出恢复和跨页搜索对照通过。 | 不把合成测试扩大解释为所有输入法、长文和系统版本均已覆盖。 |
| **NP-011-MODULE-ENABLE-SAVE-001** | 模块校验中的临时开关不误落盘；常规模块生命周期与仓库恢复回归通过。 | 不关闭 **NP-MODULE-REMOVE-001** 的卸载中断分支，也不关闭 **NP-010-LIBRARY-AVAILABILITY-001** 的读取失败分支。 |
| **NP-011-HORIZONTAL-ANCHOR-001、NP-SIDEBAR-MINIMIZE-001** | 单屏布局、全屏及真实 Chrome 对照范围通过。 | 实体跨屏、台前调度和所有显示器拓扑仍待验证。 |
| **NP-011-TOOLBAR-HIT-001** | 28 pt 点击目标的中心及四向偏移命中已通过。 | 四角边界及 VoiceOver 完整验收未据此完成。 |
| **文件收录与预览相关问题** | 收录、迟到回执和原生副本预览回归通过；第 36 批首段已取得 Finder/Chrome 实际收件。 | 不以一次接收通过关闭所有文件身份、回投和迟到回调子项。 |
| **歌词相关问题** | 源码级回归通过。 | 签名实包在线歌词、缓存长期读回及跨行复制仍按第 1 节追踪。 |
| **NP-010-QUIT-UPDATE-BLOCK-001、NP-011-AVOIDANCE-JOURNAL-001** | 正式 129→签名 132 隔离升级、132 新装和正常退出通过。 | 自动重启、主动安装后续版、公网分发及历史 127 具体拒绝条件仍未验证。 |

## 4. 其他明确的状态边界

- **NP-010-NOTE-UNDO-001：** 第 36 批的撤销/重做操作发生时，拼音仍处于候选组合状态；AX 值包含未提交组合文本，不能据此判定已提交正文的撤销回归，也不能据此宣称撤销通过。下一次必须先明确上屏，再验证跨窗撤销、重做和重开读盘。
- **NP-STAGE-MANAGER-AVOIDANCE-001：** 同侧系统缩略图实际点击与应用切换已有 10/10 证据；132 本轮台前调度开关未开启，不重开已验证范围，也不扩大为所有副屏和锚点均已覆盖。
- **NP-FEEDBACK-001：** 所有者已明确暂缓全面迁移；现有离线协议检查不等于真实网络投递与接收端端到端通过。没有真实用户反馈记录被发送。
- **第 36 批的待办新增观察：** 一次清空查询后点击新增，1.204 秒内未读到新 UUID；相邻轮次成功，但该轮缺少当时焦点和画面证据。作为待验证观察保留，不先创建新缺陷，也不推断数据丢失。

## 5. 当前候选、发行和巡检基线

- **Stable 开发 PR：** [PR #70](https://github.com/haohongfei2001-png/nearpane/pull/70)，本次整理前 HEAD 4393f15d8767b1ec41f0d9a3ab55b7fea9707353，仍为开放 Draft。
- **签名候选：** 0.0.12（132），产品源码提交 [fdc471f](https://github.com/haohongfei2001-png/nearpane/commit/fdc471f33cbab820242b787a5016f707f38182c8)。应用、音乐模块和 DMG 已公证；129→132 隔离升级与独立新装通过。未发布，生产更新源未改变。
- **公开发行边界：** 当前公开正式版仍为 0.0.9。不得将 132 签名候选、PR #70 HEAD 和巡检 ad-hoc 构建混为一谈。
- **第 36 批持续使用巡检：** [原作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48814093254)使用 0.0.12（132）ad-hoc 候选 42b9fc0。四段累计 2,496.557 秒，达到该批 2,400 秒门槛；文件交付、显示器休眠/唤醒、输入法和退出、记事本操作均有分段证据。显示器休眠不等于整机睡眠；本批未完成授权全屏、实体多屏、整机睡眠、截图交付和歌词交付验收。
- **下一批巡检：** [第 37 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48832862843)已排队，运行分支 audit/stable-latest-usage-20261210，候选头 8f9239b。该运行与 PR #70 的 HEAD 不同。
- **Beta R4：** 保持 [PR #16](https://github.com/haohongfei-png/nearpane/pull/16) 独立开发。

## 6. 维护规则

1. 本文件只维护当前状态、优先级、下一步和验收剩余项；完整复现过程与原始证据进入 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。
2. 问题 ID 永久稳定。相同根因补证沿用原 ID；不同根因不得为了减少编号而合并。
3. 「已验证」必须写明版本、commit、构建身份（签名/公证/ad-hoc）、macOS、真实操作、结果和证据链接；只关闭被证据覆盖的范围。
4. 未复现不等于已修复；源码测试通过不等于真实签名产品验收；一次候选通过不等于正式发行。
5. 关闭问题时，从第 1 节移至第 3 节或历史归档索引，保留 ID 和证据，不删除原始记录。
6. 明确暂缓的事项标为「暂缓」，不伪装成已关闭；Beta R4 不进入 Stable 发布阻断。
7. 当前巡检批次、版本和候选身份变化时，先更新本节基线，再继续追加证据。

## 7. 历史证据与旧链接兼容

原始完整记录见 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。下列锚点只用于兼容旧的 ISSUE_CENTER.md#... 链接，不代表对应问题仍未解决；点击后应以本文件第 1–6 节的当前状态为准。

### 问题编号锚点

<a id="np-010-archive-selection-input-001"></a>
- [NP-010-ARCHIVE-SELECTION-INPUT-001](ISSUE_HISTORY.md#np-010-archive-selection-input-001)

<a id="np-010-auto-presentation-001"></a>
- [NP-010-AUTO-PRESENTATION-001](ISSUE_HISTORY.md#np-010-auto-presentation-001)

<a id="np-010-capture-entry-001"></a>
- [NP-010-CAPTURE-ENTRY-001](ISSUE_HISTORY.md#np-010-capture-entry-001)

<a id="np-010-domain-entry-001"></a>
- [NP-010-DOMAIN-ENTRY-001](ISSUE_HISTORY.md#np-010-domain-entry-001)

<a id="np-010-file-inspection-001"></a>
- [NP-010-FILE-INSPECTION-001](ISSUE_HISTORY.md#np-010-file-inspection-001)

<a id="np-010-library-availability-001"></a>
- [NP-010-LIBRARY-AVAILABILITY-001](ISSUE_HISTORY.md#np-010-library-availability-001)

<a id="np-010-library-context-001"></a>
- [NP-010-LIBRARY-CONTEXT-001](ISSUE_HISTORY.md#np-010-library-context-001)

<a id="np-010-main-window-ia-001"></a>
- [NP-010-MAIN-WINDOW-IA-001](ISSUE_HISTORY.md#np-010-main-window-ia-001)

<a id="np-010-note-body-visibility-001"></a>
- [NP-010-NOTE-BODY-VISIBILITY-001](ISSUE_HISTORY.md#np-010-note-body-visibility-001)

<a id="np-010-note-export-001"></a>
- [NP-010-NOTE-EXPORT-001](ISSUE_HISTORY.md#np-010-note-export-001)

<a id="np-010-note-undo-001"></a>
- [NP-010-NOTE-UNDO-001](ISSUE_HISTORY.md#np-010-note-undo-001)

<a id="np-010-quit-update-block-001"></a>
- [NP-010-QUIT-UPDATE-BLOCK-001](ISSUE_HISTORY.md#np-010-quit-update-block-001)

<a id="np-010-task-presentation-001"></a>
- [NP-010-TASK-PRESENTATION-001](ISSUE_HISTORY.md#np-010-task-presentation-001)

<a id="np-010-task-recovery-001"></a>
- [NP-010-TASK-RECOVERY-001](ISSUE_HISTORY.md#np-010-task-recovery-001)

<a id="np-010-tray-feedback-001"></a>
- [NP-010-TRAY-FEEDBACK-001](ISSUE_HISTORY.md#np-010-tray-feedback-001)

<a id="np-010-tray-hit-001"></a>
- [NP-010-TRAY-HIT-001](ISSUE_HISTORY.md#np-010-tray-hit-001)

<a id="np-011-archive-copy-order-001"></a>
- [NP-011-ARCHIVE-COPY-ORDER-001](ISSUE_HISTORY.md#np-011-archive-copy-order-001)

<a id="np-011-archive-delete-ux-001"></a>
- [NP-011-ARCHIVE-DELETE-UX-001](ISSUE_HISTORY.md#np-011-archive-delete-ux-001)

<a id="np-011-archive-drag-reads-001"></a>
- [NP-011-ARCHIVE-DRAG-READS-001](ISSUE_HISTORY.md#np-011-archive-drag-reads-001)

<a id="np-011-archive-query-target-001"></a>
- [NP-011-ARCHIVE-QUERY-TARGET-001](ISSUE_HISTORY.md#np-011-archive-query-target-001)

<a id="np-011-avoidance-journal-001"></a>
- [NP-011-AVOIDANCE-JOURNAL-001](ISSUE_HISTORY.md#np-011-avoidance-journal-001)

<a id="np-011-feedback-entry-001"></a>
- [NP-011-FEEDBACK-ENTRY-001](ISSUE_HISTORY.md#np-011-feedback-entry-001)

<a id="np-011-feedback-preview-001"></a>
- [NP-011-FEEDBACK-PREVIEW-001](ISSUE_HISTORY.md#np-011-feedback-preview-001)

<a id="np-011-file-drop-identity-001"></a>
- [NP-011-FILE-DROP-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-drop-identity-001)

<a id="np-011-file-restore-identity-001"></a>
- [NP-011-FILE-RESTORE-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-restore-identity-001)

<a id="np-011-file-stale-url-001"></a>
- [NP-011-FILE-STALE-URL-001](ISSUE_HISTORY.md#np-011-file-stale-url-001)

<a id="np-011-file-version-label-001"></a>
- [NP-011-FILE-VERSION-LABEL-001](ISSUE_HISTORY.md#np-011-file-version-label-001)

<a id="np-011-horizontal-anchor-001"></a>
- [NP-011-HORIZONTAL-ANCHOR-001](ISSUE_HISTORY.md#np-011-horizontal-anchor-001)

<a id="np-011-lyrics-cache-read-001"></a>
- [NP-011-LYRICS-CACHE-READ-001](ISSUE_HISTORY.md#np-011-lyrics-cache-read-001)

<a id="np-011-lyrics-index-limit-001"></a>
- [NP-011-LYRICS-INDEX-LIMIT-001](ISSUE_HISTORY.md#np-011-lyrics-index-limit-001)

<a id="np-011-lyrics-offline-menu-001"></a>
- [NP-011-LYRICS-OFFLINE-MENU-001](ISSUE_HISTORY.md#np-011-lyrics-offline-menu-001)

<a id="np-011-lyrics-range-001"></a>
- [NP-011-LYRICS-RANGE-001](ISSUE_HISTORY.md#np-011-lyrics-range-001)

<a id="np-011-lyrics-timing-001"></a>
- [NP-011-LYRICS-TIMING-001](ISSUE_HISTORY.md#np-011-lyrics-timing-001)

<a id="np-011-lyrics-title-001"></a>
- [NP-011-LYRICS-TITLE-001](ISSUE_HISTORY.md#np-011-lyrics-title-001)

<a id="np-011-lyrics-version-001"></a>
- [NP-011-LYRICS-VERSION-001](ISSUE_HISTORY.md#np-011-lyrics-version-001)

<a id="np-011-module-enable-save-001"></a>
- [NP-011-MODULE-ENABLE-SAVE-001](ISSUE_HISTORY.md#np-011-module-enable-save-001)

<a id="np-011-note-date-undo-001"></a>
- [NP-011-NOTE-DATE-UNDO-001](ISSUE_HISTORY.md#np-011-note-date-undo-001)

<a id="np-011-note-first-click-001"></a>
- [NP-011-NOTE-FIRST-CLICK-001](ISSUE_HISTORY.md#np-011-note-first-click-001)

<a id="np-011-note-search-index-001"></a>
- [NP-011-NOTE-SEARCH-INDEX-001](ISSUE_HISTORY.md#np-011-note-search-index-001)

<a id="np-011-note-selection-drift-001"></a>
- [NP-011-NOTE-SELECTION-DRIFT-001](ISSUE_HISTORY.md#np-011-note-selection-drift-001)

<a id="np-011-note-task-search-001"></a>
- [NP-011-NOTE-TASK-SEARCH-001](ISSUE_HISTORY.md#np-011-note-task-search-001)

<a id="np-011-offline-module-001"></a>
- [NP-011-OFFLINE-MODULE-001](ISSUE_HISTORY.md#np-011-offline-module-001)

<a id="np-011-selection-transfer-001"></a>
- [NP-011-SELECTION-TRANSFER-001](ISSUE_HISTORY.md#np-011-selection-transfer-001)

<a id="np-011-task-empty-draft-001"></a>
- [NP-011-TASK-EMPTY-DRAFT-001](ISSUE_HISTORY.md#np-011-task-empty-draft-001)

<a id="np-011-toolbar-hit-001"></a>
- [NP-011-TOOLBAR-HIT-001](ISSUE_HISTORY.md#np-011-toolbar-hit-001)

<a id="np-011-tray-drag-original-001"></a>
- [NP-011-TRAY-DRAG-ORIGINAL-001](ISSUE_HISTORY.md#np-011-tray-drag-original-001)

<a id="np-avoidance-001"></a>
- [NP-AVOIDANCE-001](ISSUE_HISTORY.md#np-avoidance-001)

<a id="np-avoidance-cross-display-001"></a>
- [NP-AVOIDANCE-CROSS-DISPLAY-001](ISSUE_HISTORY.md#np-avoidance-cross-display-001)

<a id="np-capture-window-target-001"></a>
- [NP-CAPTURE-WINDOW-TARGET-001](ISSUE_HISTORY.md#np-capture-window-target-001)

<a id="np-dev-001"></a>
- [NP-DEV-001](ISSUE_HISTORY.md#np-dev-001)

<a id="np-dual-surface-001"></a>
- [NP-DUAL-SURFACE-001](ISSUE_HISTORY.md#np-dual-surface-001)

<a id="np-dual-surface-label-contrast-001"></a>
- [NP-DUAL-SURFACE-LABEL-CONTRAST-001](ISSUE_HISTORY.md#np-dual-surface-label-contrast-001)

<a id="np-dual-surface-overflow-state-001"></a>
- [NP-DUAL-SURFACE-OVERFLOW-STATE-001](ISSUE_HISTORY.md#np-dual-surface-overflow-state-001)

<a id="np-edit-menu-localization-001"></a>
- [NP-EDIT-MENU-LOCALIZATION-001](ISSUE_HISTORY.md#np-edit-menu-localization-001)

<a id="np-exit-update-001"></a>
- [NP-EXIT-UPDATE-001](ISSUE_HISTORY.md#np-exit-update-001)

<a id="np-feedback-001"></a>
- [NP-FEEDBACK-001](ISSUE_HISTORY.md#np-feedback-001)

<a id="np-feedback-cancel-001"></a>
- [NP-FEEDBACK-CANCEL-001](ISSUE_HISTORY.md#np-feedback-cancel-001)

<a id="np-feedback-draft-001"></a>
- [NP-FEEDBACK-DRAFT-001](ISSUE_HISTORY.md#np-feedback-draft-001)

<a id="np-feedback-quit-resume-001"></a>
- [NP-FEEDBACK-QUIT-RESUME-001](ISSUE_HISTORY.md#np-feedback-quit-resume-001)

<a id="np-file-auto-import-001"></a>
- [NP-FILE-AUTO-IMPORT-001](ISSUE_HISTORY.md#np-file-auto-import-001)

<a id="np-file-click-attach-001"></a>
- [NP-FILE-CLICK-ATTACH-001](ISSUE_HISTORY.md#np-file-click-attach-001)

<a id="np-file-display-time-001"></a>
- [NP-FILE-DISPLAY-TIME-001](ISSUE_HISTORY.md#np-file-display-time-001)

<a id="np-file-drag-001"></a>
- [NP-FILE-DRAG-001](ISSUE_HISTORY.md#np-file-drag-001)

<a id="np-file-filter-delete-001"></a>
- [NP-FILE-FILTER-DELETE-001](ISSUE_HISTORY.md#np-file-filter-delete-001)

<a id="np-file-import-001"></a>
- [NP-FILE-IMPORT-001](ISSUE_HISTORY.md#np-file-import-001)

<a id="np-file-trash-name-001"></a>
- [NP-FILE-TRASH-NAME-001](ISSUE_HISTORY.md#np-file-trash-name-001)

<a id="np-file-warehouse-001"></a>
- [NP-FILE-WAREHOUSE-001](ISSUE_HISTORY.md#np-file-warehouse-001)

<a id="np-file-warehouse-002"></a>
- [NP-FILE-WAREHOUSE-002](ISSUE_HISTORY.md#np-file-warehouse-002)

<a id="np-file-warehouse-003"></a>
- [NP-FILE-WAREHOUSE-003](ISSUE_HISTORY.md#np-file-warehouse-003)

<a id="np-login-item-guidance-001"></a>
- [NP-LOGIN-ITEM-GUIDANCE-001](ISSUE_HISTORY.md#np-login-item-guidance-001)

<a id="np-lyrics-current-line-001"></a>
- [NP-LYRICS-CURRENT-LINE-001](ISSUE_HISTORY.md#np-lyrics-current-line-001)

<a id="np-lyrics-detail-insets-001"></a>
- [NP-LYRICS-DETAIL-INSETS-001](ISSUE_HISTORY.md#np-lyrics-detail-insets-001)

<a id="np-lyrics-empty-reader-001"></a>
- [NP-LYRICS-EMPTY-READER-001](ISSUE_HISTORY.md#np-lyrics-empty-reader-001)

<a id="np-lyrics-full-window-001"></a>
- [NP-LYRICS-FULL-WINDOW-001](ISSUE_HISTORY.md#np-lyrics-full-window-001)

<a id="np-lyrics-import-001"></a>
- [NP-LYRICS-IMPORT-001](ISSUE_HISTORY.md#np-lyrics-import-001)

<a id="np-lyrics-line-seek-001"></a>
- [NP-LYRICS-LINE-SEEK-001](ISSUE_HISTORY.md#np-lyrics-line-seek-001)

<a id="np-lyrics-persistence-001"></a>
- [NP-LYRICS-PERSISTENCE-001](ISSUE_HISTORY.md#np-lyrics-persistence-001)

<a id="np-lyrics-row-hit-001"></a>
- [NP-LYRICS-ROW-HIT-001](ISSUE_HISTORY.md#np-lyrics-row-hit-001)

<a id="np-lyrics-session-lifecycle-001"></a>
- [NP-LYRICS-SESSION-LIFECYCLE-001](ISSUE_HISTORY.md#np-lyrics-session-lifecycle-001)

<a id="np-main-window-icon-001"></a>
- [NP-MAIN-WINDOW-ICON-001](ISSUE_HISTORY.md#np-main-window-icon-001)

<a id="np-main-window-zoom-001"></a>
- [NP-MAIN-WINDOW-ZOOM-001](ISSUE_HISTORY.md#np-main-window-zoom-001)

<a id="np-module-remove-001"></a>
- [NP-MODULE-REMOVE-001](ISSUE_HISTORY.md#np-module-remove-001)

<a id="np-module-repository-001"></a>
- [NP-MODULE-REPOSITORY-001](ISSUE_HISTORY.md#np-module-repository-001)

<a id="np-music-unavailable-surface-001"></a>
- [NP-MUSIC-UNAVAILABLE-SURFACE-001](ISSUE_HISTORY.md#np-music-unavailable-surface-001)

<a id="np-note-001"></a>
- [NP-NOTE-001](ISSUE_HISTORY.md#np-note-001)

<a id="np-note-cross-surface-001"></a>
- [NP-NOTE-CROSS-SURFACE-001](ISSUE_HISTORY.md#np-note-cross-surface-001)

<a id="np-note-ime-composition-001"></a>
- [NP-NOTE-IME-COMPOSITION-001](ISSUE_HISTORY.md#np-note-ime-composition-001)

<a id="np-note-journal-recovery-001"></a>
- [NP-NOTE-JOURNAL-RECOVERY-001](ISSUE_HISTORY.md#np-note-journal-recovery-001)

<a id="np-note-recovery-001"></a>
- [NP-NOTE-RECOVERY-001](ISSUE_HISTORY.md#np-note-recovery-001)

<a id="np-note-search-001"></a>
- [NP-NOTE-SEARCH-001](ISSUE_HISTORY.md#np-note-search-001)

<a id="np-note-search-focus-001"></a>
- [NP-NOTE-SEARCH-FOCUS-001](ISSUE_HISTORY.md#np-note-search-focus-001)

<a id="np-note-undo-input-001"></a>
- [NP-NOTE-UNDO-INPUT-001](ISSUE_HISTORY.md#np-note-undo-input-001)

<a id="np-permission-guidance-001"></a>
- [NP-PERMISSION-GUIDANCE-001](ISSUE_HISTORY.md#np-permission-guidance-001)

<a id="np-r4-lyric-viewport-001"></a>
- [NP-R4-LYRIC-VIEWPORT-001](ISSUE_HISTORY.md#np-r4-lyric-viewport-001)

<a id="np-screenshot-scroll-001"></a>
- [NP-SCREENSHOT-SCROLL-001](ISSUE_HISTORY.md#np-screenshot-scroll-001)

<a id="np-session-wake-readback-001"></a>
- [NP-SESSION-WAKE-READBACK-001](ISSUE_HISTORY.md#np-session-wake-readback-001)

<a id="np-settings-perf-001"></a>
- [NP-SETTINGS-PERF-001](ISSUE_HISTORY.md#np-settings-perf-001)

<a id="np-sidebar-entry-001"></a>
- [NP-SIDEBAR-ENTRY-001](ISSUE_HISTORY.md#np-sidebar-entry-001)

<a id="np-sidebar-minimize-001"></a>
- [NP-SIDEBAR-MINIMIZE-001](ISSUE_HISTORY.md#np-sidebar-minimize-001)

<a id="np-stable-background-cost-001"></a>
- [NP-STABLE-BACKGROUND-COST-001](ISSUE_HISTORY.md#np-stable-background-cost-001)

<a id="np-stage-manager-avoidance-001"></a>
- [NP-STAGE-MANAGER-AVOIDANCE-001](ISSUE_HISTORY.md#np-stage-manager-avoidance-001)

<a id="np-task-accessibility-001"></a>
- [NP-TASK-ACCESSIBILITY-001](ISSUE_HISTORY.md#np-task-accessibility-001)

<a id="np-task-add-focus-001"></a>
- [NP-TASK-ADD-FOCUS-001](ISSUE_HISTORY.md#np-task-add-focus-001)

<a id="np-task-persistence-001"></a>
- [NP-TASK-PERSISTENCE-001](ISSUE_HISTORY.md#np-task-persistence-001)

<a id="np-task-warehouse-001"></a>
- [NP-TASK-WAREHOUSE-001](ISSUE_HISTORY.md#np-task-warehouse-001)

<a id="np-tray-attach-critical-001"></a>
- [NP-TRAY-ATTACH-CRITICAL-001](ISSUE_HISTORY.md#np-tray-attach-critical-001)

<a id="np-tray-drag-crash-001"></a>
- [NP-TRAY-DRAG-CRASH-001](ISSUE_HISTORY.md#np-tray-drag-crash-001)

<a id="np-tray-drag-readiness-001"></a>
- [NP-TRAY-DRAG-READINESS-001](ISSUE_HISTORY.md#np-tray-drag-readiness-001)

<a id="np-tray-orientation-001"></a>
- [NP-TRAY-ORIENTATION-001](ISSUE_HISTORY.md#np-tray-orientation-001)

<a id="np-tray-refresh-001"></a>
- [NP-TRAY-REFRESH-001](ISSUE_HISTORY.md#np-tray-refresh-001)

<a id="np-ui-scroll-001"></a>
- [NP-UI-SCROLL-001](ISSUE_HISTORY.md#np-ui-scroll-001)

<a id="np-warehouse-screenshot-001"></a>
- [NP-WAREHOUSE-SCREENSHOT-001](ISSUE_HISTORY.md#np-warehouse-screenshot-001)

<a id="np-warehouse-screenshot-002"></a>
- [NP-WAREHOUSE-SCREENSHOT-002](ISSUE_HISTORY.md#np-warehouse-screenshot-002)

<a id="np-window-preview-stream-001"></a>
- [NP-WINDOW-PREVIEW-STREAM-001](ISSUE_HISTORY.md#np-window-preview-stream-001)

### 旧章节锚点

<a id="stable-012-progress"></a>
- [旧章节锚点 stable-012-progress](ISSUE_HISTORY.md#stable-012-progress)

<a id="stable-011-131-audit"></a>
- [旧章节锚点 stable-011-131-audit](ISSUE_HISTORY.md#stable-011-131-audit)

<a id="np-011-archive-query-target-001"></a>
- [旧章节锚点 np-011-archive-query-target-001](ISSUE_HISTORY.md#np-011-archive-query-target-001)

<a id="stable-011-131-followup"></a>
- [旧章节锚点 stable-011-131-followup](ISSUE_HISTORY.md#stable-011-131-followup)

<a id="stable-011-development"></a>
- [旧章节锚点 stable-011-development](ISSUE_HISTORY.md#stable-011-development)

<a id="stable-011-product-review"></a>
- [旧章节锚点 stable-011-product-review](ISSUE_HISTORY.md#stable-011-product-review)

<a id="stable-009-usage"></a>
- [旧章节锚点 stable-009-usage](ISSUE_HISTORY.md#stable-009-usage)

<a id="np-note-search-focus-001"></a>
- [旧章节锚点 np-note-search-focus-001](ISSUE_HISTORY.md#np-note-search-focus-001)

<a id="np-010-quit-update-block-001"></a>
- [旧章节锚点 np-010-quit-update-block-001](ISSUE_HISTORY.md#np-010-quit-update-block-001)

<a id="stable-010-product-review"></a>
- [旧章节锚点 stable-010-product-review](ISSUE_HISTORY.md#stable-010-product-review)

<a id="np-010-domain-entry-001"></a>
- [旧章节锚点 np-010-domain-entry-001](ISSUE_HISTORY.md#np-010-domain-entry-001)

<a id="np-010-main-window-ia-001"></a>
- [旧章节锚点 np-010-main-window-ia-001](ISSUE_HISTORY.md#np-010-main-window-ia-001)

<a id="np-010-library-availability-001"></a>
- [旧章节锚点 np-010-library-availability-001](ISSUE_HISTORY.md#np-010-library-availability-001)

<a id="np-010-note-undo-001"></a>
- [旧章节锚点 np-010-note-undo-001](ISSUE_HISTORY.md#np-010-note-undo-001)

<a id="np-010-task-recovery-001"></a>
- [旧章节锚点 np-010-task-recovery-001](ISSUE_HISTORY.md#np-010-task-recovery-001)

<a id="np-010-library-context-001"></a>
- [旧章节锚点 np-010-library-context-001](ISSUE_HISTORY.md#np-010-library-context-001)

<a id="np-010-task-presentation-001"></a>
- [旧章节锚点 np-010-task-presentation-001](ISSUE_HISTORY.md#np-010-task-presentation-001)

<a id="np-010-tray-hit-001"></a>
- [旧章节锚点 np-010-tray-hit-001](ISSUE_HISTORY.md#np-010-tray-hit-001)

<a id="np-010-tray-feedback-001"></a>
- [旧章节锚点 np-010-tray-feedback-001](ISSUE_HISTORY.md#np-010-tray-feedback-001)

<a id="np-010-capture-entry-001"></a>
- [旧章节锚点 np-010-capture-entry-001](ISSUE_HISTORY.md#np-010-capture-entry-001)

<a id="np-010-file-inspection-001"></a>
- [旧章节锚点 np-010-file-inspection-001](ISSUE_HISTORY.md#np-010-file-inspection-001)

<a id="np-010-note-export-001"></a>
- [旧章节锚点 np-010-note-export-001](ISSUE_HISTORY.md#np-010-note-export-001)

<a id="np-010-auto-presentation-001"></a>
- [旧章节锚点 np-010-auto-presentation-001](ISSUE_HISTORY.md#np-010-auto-presentation-001)

<a id="stable-latest-usage"></a>
- [旧章节锚点 stable-latest-usage](ISSUE_HISTORY.md#stable-latest-usage)
