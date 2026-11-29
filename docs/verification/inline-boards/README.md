# 侧栏原位板与显式待办展开

2026-11-29（北京时间）。本轮落实所有者最新交互裁决，并继承最新 main 的 V2.1 外观；不发布正式版本，不替换日常安装。

## 当前结果

**完整 macOS CI 通过，原位板与显式待办展开已完成实现及本页所列原生验收。** [PR #26](https://github.com/haohongfei2001-png/nearpane/pull/26) 沿用 V2.1 主线，该次 CI 的 main 基点为 `e90db0fe9a2caa432af81c71d4fec69c5e8f3ea5`；[运行 46233702660](https://github.com/haohongfei2001-png/nearpane/actions/runs/46233702660) 的分支提交为 `bce20fcdc68b2f0b7b35457796672f4698b39ea3`，实际编译 checkout 为 `2315eef86a9a239b3ccb44582e749ee25a735f0a`。实际受测源码树为 `5af82dabd9c3084bbf19f71f384e15af33572b38`；已逐文件核对分支与 checkout 的应用构建输入相同，并分别记录 PR head 与合并预览。两者若存在完整仓库树差异，仅为并行官网更新，详见汇总。

[完整汇总](summary.json) · [原图及证据校验清单](evidence-manifest.json) · [发布时源码一致性](publication-proof.json)。之后的证据归档与入口修订不修改产品源码、测试、依赖、资源或构建脚本。候选构建不是正式发行。

代码已通过 PR #26 合入 main，合并提交为 [`9521ffefdd634ff228854b04a36d4d7723cba042`](https://github.com/haohongfei2001-png/nearpane/commit/9521ffefdd634ff228854b04a36d4d7723cba042)。合并后的完整树与上述实际受测树完全相同。

## 产品裁决与实现

| 所有者规则 | 本轮落实 |
| --- | --- |
| 模块本体就是板／卡 | 语音、截图文件、歌词、随手记直接在所属侧栏位置使用；删除整个模块的预览浮层及对应入口。实际 App 组装统一使用现行产品目录，本地 debug／release 包也不注册旧样例浮层。核心生命周期测试可以显式使用历史样例。 |
| 待办点击小按钮才出现 | 清单按钮只控制列表展开／收起；初始收起，资料恢复、任务增加和类型转换不自动展开。`+` 开始下一条记录，任务创建在展开区域内进行。 |
| 默认向下展开 | 正文与操作行留在同一板中，任务区域在其下方出现；内容较多时内部滚动。横栏仍遵守这个内部顺序。 |
| 使用在侧栏完成 | 正文、任务和语音修订均可原位操作。空间紧张时保留可操作下限，再通过既有滚动访问；没有点击正文放大的路径。 |
| 只有截图和文件内容可预览 | 保留具体内容的原有预览；不为整个截图／文件模块建立第二层操作界面。Spaces 的真实窗口映射仍是调度板本体。 |
| 适应现行视觉权威 | 复用 V2.1 共享中性材质、圆角、厚度、文字颜色和成熟模块结构，保留其语音留距、时钟排版及截图清晰度修正；没有建立 Notes 私有外壳。 |

裁决已写入[产品宪章](../../../PRODUCT_CONSTITUTION.md)、[开发规则](../../../AGENTS.md)、[现行视觉权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md)和[随手记规范](../../../design/QUICK-NOTES.md)。[状态结构图](../../../design/quick-notes-states.svg)是设计示意，不是运行截图。PR #21 与 PR #25 的原始报告保留对应版本，并标明旧模块浮层与待办交互不再适用。

### 最终视觉与交互

正文是约 16 pt 的自然多行纯文本，待办正文约 14 pt。右下清单和 `+` 是两个主要轻量操作；仓库等次要操作后置。展开后的细分隔线、圆形完成控件、任务正文与添加入口连续排在同一板面中，不增加标题、统计、子卡片或分类条。

空闲自然高度 108 pt；受压时闭合板仍保留 80 pt 的直接操作区域。任务展开后的可操作下限为 144 pt，自然高度请求上限为 280 pt。正文和任务各自有界滚动；共同厚度不足以显示恢复操作时，在同一板内滚动访问。窄横栏先为首项待办的实际换行高度留出完整空间，再分配正文视口。以上是对共享布局的内容适配，不改变全局宽度、材质、圆角或 Spaces 卡片尺度。

没有内容的区域自动收缩。点击侧栏外部不关闭已展开的任务区；悬停只显露后置操作，不打开模块。大量工具与 Spaces 超出可用沿轴长度时使用既有侧栏滚动，不能将截取图片的可见视口误解为所有内容必须同时显示。

## 编辑与资料保障

展开／收起是会话展示状态，冷启动恢复为收起；不改变持久化模型、记录身份、正文或完成状态。当前会话内侧栏和全屏临时工具板共享这项选择。关闭前提交正在组合的输入，正文继续使用同一个原生编辑器。类型转换沿用原 UUID，不复制记录；完成事项短暂反馈后离开当前列表，仓库仍保留完成时间并支持重新打开。

语音阅读和编辑复用同一领域实例；进入编辑时原位取得足够高度，保存或取消后释放额外展示需求。各表面的编辑需求按身份聚合，避免侧栏和全屏工作台相互覆盖。没有更改录音生命周期或 Spaces 调度引擎。

唯一主窗口继续管理历史仓库、设置和模块，不作为日常使用的必经步骤。模块停用和个人资料删除仍独立。本轮没有改变已有记录存储格式；继续回归旧单份便签／待办的无损迁移、备份、幂等重开、自动保存及异常恢复。

## 自动化与原生结果

| 项目 | 本次结果 | 原始依据 |
| --- | --- | --- |
| 完整产品源码测试 | **1,054 项／169 个测试组通过**，测试 57.618 秒 | [汇总原文](receipts/source-summary.txt) · [完整日志 gzip](receipts/source-tests.log.gz) |
| 完整 Host 构建与资源验证 | **通过** | [包验证日志](receipts/package-verification.log) · [候选包 SHA-256](receipts/candidate.sha256) |
| 既有主窗口／工作台原生回归 | **57/57 项通过** | [原生收据](receipts/unified-workbench-evidence/native/native-workbench-receipt.json) |
| 随手记原生操作与状态检查 | **104/104 项通过**；按收据区分真实操作、状态读回与标明的内容夹具 | [原生 UI 收据](receipts/quick-notes-evidence/native/ui/native-quick-notes-receipt.json) |
| 完整桌面与实际文档窗口像素 | **22 个场景通过**；原始侧栏及完整桌面均经 WindowServer 捕获 | [桌面收据](receipts/sidebar-desktop-evidence/native/native-desktop-visual-receipt.json) |
| 正常退出、独立进程重启 | **通过**，重启读回 3/3 项 | [真实终止收据](receipts/quick-notes-evidence/native/normal-termination.json) · [读回收据](receipts/quick-notes-evidence/native/readback/native-quick-notes-receipt.json) |
| 强制中断、独立进程恢复 | **通过**，恢复 3/3 项 | [精确进程 SIGKILL 与退出码](receipts/quick-notes-evidence/runner-receipt.json) · [恢复收据](receipts/quick-notes-evidence/native/crash-readback/native-quick-notes-receipt.json) |
| 旧便签／待办迁移 | **6/6 项通过**；原文备份、计算／单词资料保留及二次迁移幂等均通过 | [迁移收据](receipts/quick-notes-evidence/legacy/migration/native-quick-notes-receipt.json) · [进程级核对](receipts/quick-notes-evidence/runner-receipt.json) |

最终编译提交为 `2315eef86a9a239b3ccb44582e749ee25a735f0a`。图像内容、方法、尺寸及 SHA-256 逐项核对；本轮没有将历史失败次数计入通过数量。完整桌面场景是自动化采集；人工视觉复核覆盖下列关键状态与窄横栏，不宣称人工逐张复核全部 22 个场景。

验收使用 macOS 上的实际 AppKit／SwiftUI 界面、AX 按钮动作、原生文字输入、实际窗口位置、WindowServer 截图和独立进程重启。待办开合同时核对原侧栏窗口、上下位置、记录身份与资料；多模块受压状态继续执行真实正文和任务输入。仓库入口核对实际可见、可用的 AX 控件，并定位同一条记录。

正常退出必须经过 `NSApplication.willTerminateNotification` 与生产关闭路径；异常恢复使用外部进程向精确启动的子进程发送 `SIGKILL`，不先调用退出／flush。迁移使用原旧格式、逐字节备份比较，并在第二个独立进程重开后检查文件字节不变。

### 与原验收要求的对应

| 原要求 | 核对的实际证据 |
| --- | --- |
| 1–3：首次使用、连续创建、自动保存 | 新资料冷启动、真实编辑器多行输入、新建保留旧文与组合文字；重新打开生产资料文件比较全部字段。 |
| 4–5：双向转换、完成／取消完成及历史 | 真实上下文菜单和仓库按钮；原 UUID 与正文保留，完成时间写入、已完成筛选和重新打开。 |
| 6–7：退出／中断恢复与旧资料迁移 | 正常应用终止收据、独立进程读回、精确 SIGKILL、旧格式原文备份和二次迁移字节一致。 |
| 8–9：停用保留历史、侧栏／仓库共享 | 停用后原主窗口仍能访问资料，侧栏入口定位同一记录，仓库编辑立即反映到同一领域实例。 |
| 10–11：多模块、深浅色与宽度 | 完整桌面场景、220／420 pt 随手记、横栏、浅深外观，以及 160×160、160×192、240×253 原生编辑器实际文字／视口范围检查；人工复核关键截图。 |
| 12：现有产品回归 | 完整源码测试、完整 Host 打包与资源验证、既有工作台原生回归；不外推未执行的真实外部 IO 或 Spaces 引擎专项。 |

## 原始运行截图

本目录保留 **13 张未经修改的原始图像**，全部来自上列精确受测 checkout；没有拼接浮层或重新绘制界面。语音、歌词和记录文本使用隔离样例，界面来自实际运行的打包应用。逐图捕获方式如下。

| 状态 | 原始图像 | 方法与尺寸 |
| --- | --- | --- |
| 空闲、待办初始收起 | [01-idle.png](native/01-idle.png) | WindowServer screencapture，240×108 px |
| 正在多行输入 | [02-editing.png](native/02-editing.png) | WindowServer screencapture，240×130 px |
| 记录与待办在同一板中共存 | [03-note-and-tasks.png](native/03-note-and-tasks.png) | WindowServer screencapture，240×253 px |
| 再次收起，正文保留 | [03a-note-and-tasks-recollapsed.png](native/03a-note-and-tasks-recollapsed.png) | WindowServer screencapture，240×130 px |
| 220 pt 窄栏与多条待办 | [04-many-tasks-narrow.png](native/04-many-tasks-narrow.png) | WindowServer screencapture，220×269 px |
| 唯一主窗口记录仓库 | [05-library.png](native/05-library.png) | WindowServer screencapture，920×678 px |
| 420 pt 深色记录板 | [07-dark.png](native/07-dark.png) | WindowServer screencapture，420×269 px |
| 全模块浅色侧栏 | [full-sidebar-light.png](native/full-sidebar-light.png) | WindowServer screencapture，240×903 px |
| 浅色完整桌面 | [full-desktop-light.png](native/full-desktop-light.png) | WindowServer screencapture，1920×1080 px |
| 全模块深色侧栏 | [full-sidebar-dark.png](native/full-sidebar-dark.png) | WindowServer screencapture，240×940 px |
| 深色完整桌面 | [full-desktop-dark.png](native/full-desktop-dark.png) | WindowServer screencapture，1920×1080 px |
| 160×192 Notes 所在的深色横栏 | [horizontal-dark.png](native/horizontal-dark.png) | WindowServer screencapture，1888×192 px |
| 全屏临时工具板内的原位展开 | [08a-temporary-tools-tasks-open.png](native/08a-temporary-tools-tasks-open.png) | Native NSView cacheDisplay of visible NSWindow (screen capture unavailable)，240×659 px |

其余完整场景原图保留在该运行的 `Nearpane-quick-notes-evidence` artifact；本目录的清单保留已归档图像与原始路径的对应。所选 13 张中，12 张为 WindowServer 捕获；临时工具板的 1 张是 `NSView.cacheDisplay` 原生视图渲染，不作为 WindowServer 截图或系统级全屏进出证据。

临时工具板的最终滚动检查命中实际外层滚动视图，通过公开 AppKit responder 路径派发一次滚轮事件，视口原点从 `{0, 0}` 移到 `{0, 80}`；窗口大小和全部记录保持不变，清单开关与添加待办均变为可见。该检查是进程内原生事件派发，`systemHIDInjection=false`，没有直接修改滚动偏移、窗口尺寸或模型。

## 本轮发现并修正的问题

| 运行 | 观察与处理 |
| --- | --- |
| `46227739732` | 首轮 macOS SDK 编译暴露 `accessibilityIdentifier()` 的错误可选链调用，已按实际非可选签名修正。未将编译失败计为通过。 |
| `46228158549` | 源码测试的一条旧断言仍要求语音变为 44 pt 入口；改为新的可操作板高度。真实运行又发现库入口在透明空隙上的悬停命中丢失，以及 160×192 横栏中首项两行待办被裁切。修复板面命中形状与真实任务行高预算，并补实际可见性检查。[原始失败证据](investigation-60e08849/summary.json)。 |
| `46230067261` | 1,054 项源码、打包、57 项工作台、22 个桌面场景通过；实际库入口操作和人工图像复核确认上述两个问题已修复。Notes UI 后续在第 69 项停止：前一场景已打开共享列表，测试却因一次暂时缺失的 AX 节点跳过关闭，再要求下一场景初始关闭。用前一可见侧栏中的真实按钮建立前置状态，并等待清单按钮及稳定窗口；没有直接改模型或削弱断言。该轮重启／异常恢复未执行，不称通过。[原始失败收据与修复说明](investigation-c6feaac6/summary.json)。 |
| `46231140123` | 已通过前述多模块关闭／悬停检查及真实正文输入；1,054 项源码、打包、57 项工作台、22 个桌面场景继续通过。Notes UI 在第 78 项发现验收仍用旧活动记录 UUID 比较：此前待办恢复普通记录已激活转换后的同一身份。修正为严格核对该实际活动身份，并新增全部其他记录完整不变的检查；没有修改生产转换行为。普通／异常恢复仍未到达。[原始输入成功与身份断言失败证据](investigation-728b743e/summary.json)。 |
| `46232224014` | 99/100 项 Notes UI 检查通过，完整侧栏的原位输入、记录身份／其他资料保留、下展、外部点击和收起均通过。最后临时工具板达安全区上限：按布局重建估计，716 pt 内容超过 627 pt 视口约 89 pt，原检查却要求离屏添加按钮立即可见。下一轮增加真实滚轮访问并维持窗口／数据断言，最终实测滚动 80 pt 后控件可见。该失败图为原生视图回退渲染，明确不是 WindowServer 截图。[观测与原始失败证据](investigation-5516a6f0/summary.json)。 |

## 原生验收边界

macOS 构建及上述检查均通过。仓库另有 `Vercel` 状态为 failure，指向其账户部署受限说明；本轮分支及合并前最新 main `e90db0fe` 均已存在相同状态。它不是本轮原生构建失败，也未在本轮修改官网或 Vercel 配置来规避；不将本次结果表述为仓库所有外部状态均通过。

完整桌面场景采用正常系统透明度、实际原生文档窗口及其捕获像素；它们证明受测界面的构图、比例与可操作空间。截图中的语音正文、歌词会话、批量任务和部分 Spaces 几何为隔离的验收内容，不能据此宣称物理麦克风、外部播放器、连续 Spaces 隐藏／恢复或精确焦点调度已通过。

本轮覆盖受测宽度、横纵布局、深浅外观、原位控件和临时工具板自身；没有执行用户本机安装、多个物理显示器或系统级原生全屏进入／退出。原生 marked-text 试验验证输入客户端的组合文字行为，不等于完整中文系统输入法会话。上述专项继续按各自证据判断，不借本轮结果扩大资格。
