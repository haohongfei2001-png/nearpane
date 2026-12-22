# Nearpane 当前问题中心

**职责：** 本文件是唯一的当前状态、优先级和下一步工作入口；不再重复存放长篇巡检日志。
**当前正式版**　[0.0.19（140）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.19) 于 2026-12-22 发布。见[验收记录及范围](docs/release/0.0.19/VERIFIED.md)。

## 0.0.20（141）开发中

独立分支 dev/stable-020，已合入正式 019 源码 cfe150f9 和主线发行记录 ecd51056。[20 项源码核对及整合顺序](docs/release/0.0.20/DEVELOPMENT.md) · [使用说明](docs/release/0.0.20/INSTALL.md) · [隐私边界](docs/release/0.0.20/PRIVACY.md)。

### P0 · NP-020-EXIT · 普通窗口避让不再恢复旧布局（020 已合入，待签名整包验收）

2026-12-22，139 升级至 140 时，Chrome 窗口位置稳定，但应用路径与运行进程路径不同。身份核对失败被显示成“位置仍在变化”，同一恢复任务反复否决退出。强退旧宿主后完成升级，Chrome 一直运行。140 增加二次观测，仍有同一退出依赖。此次升级不算修复通过。

按[产品宪章](PRODUCT_CONSTITUTION.md)移除 Stable 普通避让的旧位置回写及退出依赖。覆盖暂停、关闭避让、退出、更新和下次启动。停止写入、轮询、重试、弹窗和跨启动补偿，旧记录不再驱动窗口操作。仅放宽路径校验、等待超时或把恢复延后均不足以关闭本项。

验收需在第三方应用保持运行时，覆盖路径不一致、手动移窗、最小化、全屏、权限撤销和旧记录。普通退出、立即更新及退出安装均无位置回写、无恢复弹窗、无阻塞。重启仅按当前边界避让。保留资料保存失败保护，核对记事本、待办、截图及用户偏好。R4 主动调度另计。

### 两轮减法审查 · 2026-12-22

对应 dev/020-simplify，包含 NP-020-EXIT、NP-020-FEEDBACK-EXIT、NP-020-MENU 和 NP-020-PAUSE。以下为开发分支实现与保留范围，未发布。Stable 退出时直接停止避让，只有独立工作组才进入窗口恢复检查。已移除旧恢复状态跟踪。

Mac 专项 254 通过。首轮全量发现 140 测试包不符且旧断言要求音乐板提示排序，换用与发行摘要一致的模块并分别验证一个、两个可排序按钮。合入 d785a36f 后，df568d04 全量回归（20261222-151759-dn6ccxo0）原生 2,088 通过、0 失败、9 项有条件跳过。Chromium 策略 7 通过，调试构建和包校验通过。依赖检查 22 通过，避让验收脚本离线自检通过。独立拖放、真实窗口、全屏等条件场景及签名版退出安装未计通过。

| 项目 | 已处理内容及验收边界 |
|---|---|
| NP-020-PREFLIGHT | P1 · 退出时删去重复的安装检查和一次提前刷盘。保留安装请求失效校验、停止服务前的保存、异步收尾后的最终编辑检查。验安装中止后能继续编辑。 |
| NP-020-STORAGE-EXIT | P1 · 只读空间统计不占用传输状态，不再否决退出或安装。实际备份与取回仍须完成或取消。整包用大目录统计和复制分别验证。 |
| NP-020-HISTORY | P1 · 关闭文字历史只停止新增。单独确认后才清除未改动的自动副本，不触碰用户改过的文件和当前资料。清除操作不立即触发重新生成。 |
| NP-020-RESCUE | P2 · 移除手动预约下次安全启动及对应标记读写。保留同构建连续两次启动中断的自动救援和只读诊断。 |
| NP-020-ORDER | P2 · 可排按钮少于两个就隐藏排序。排除自动音乐板、停用模块与旧文件板。保留跨版本顺序。溢出和收藏仍供多按钮布局使用，不为当前 Stable 增加入口。 |
| NP-020-CAPTURE-STATUS | P2 · 截图仓库省去正常态和成功态标签。失败、结果未知、待用户处理仍可见，底层记录保留。 |
| NP-020-REATTACH | P1 · 去掉重新附加前单独的准备步骤。结果未知时仍须本人明确允许重试并选目标，不自动发送，不取消去重。需用真实草稿核对。 |
| NP-020-PLACEMENT | P2 · 侧栏位置只保留一个图形选择器，去掉重复四选一。保留方向键和辅助功能语义。整包复核键盘与旁白。 |

### 其他跟进项

| 项目 | 进度及关闭条件 |
|---|---|
| NP-020-FEEDBACK-EXIT | P1 · 020 开发版已修复。初始化、回执查询、已入队的发送和删除、清理标记失败均不否决退出。仅保护正在写入的更改和未保存草稿。隔离测试覆盖连续取消安装、草稿保存失败与重试、同一编号及内容的断点重投。签名整包实际升级另验。 |
| NP-020-MENU | P2 · 常态从 10 项减为打开、设置、最小化、更新、退出。数据、帮助、诊断、暂停和演示移入「设置 → 关于与更新」。暂停时最小化换成恢复，演示时只显示结束演示和退出。整包复核隐藏菜单栏图标时的恢复入口。 |
| NP-020-DATA | P1 · 支持备份与独立副本恢复。020 已保留独立时区，覆盖旧值、修改与清空。复制期间复查空间和 SQLite WAL 变化。临时目录 1,024 文件逐个回读、模拟中途空间不足、真实 WAL 并发提交及重试通过。仍需验真实满盘、大体积媒体及跨机器恢复。没有覆盖恢复或自动擦除。 |
| NP-020-START | P1 · 支持首用、权限回读、启动中断救援与诊断文本。020 已区分锁文件异常与另一实例占用，限制索引和版本标记读取。临时资料验证首次创建、竞争、损坏设置保护和重开，未覆盖签名应用干净安装、重装及真实权限操作。 |
| NP-020-PAUSE | P1 · 普通暂停与演示共用隐藏和恢复入口，保留收录区别。演示会停止监听，本机按创建时段排除补收录，不删原图。临时目录已验恢复与重连，仍需验证授权目录、异常退出及时间戳变化。全屏退出提示曾出现在其他屏幕，优先使用活动全屏窗口所在屏。继续验证多屏切换、真实鼠标拖放和台前调度。 |
| NP-020-UPDATE-ROLLOUT | P1 · 136、139、140 基线已接入。140 离线模块与隔离配置保留通过。141 仅有工程包，正式安装、Sparkle 升级及重启后内容回读待验。 |
| NP-020-TASK-FOCUS | P1 · 已修正原生焦点请求被拒后搁置、空草稿再次点加号无响应。见第 3 节。历史偶发失败未留焦点转移轨迹，暂不认定全部同因。真实输入法与快速跨应用切换待复核。 |
| NP-020-OPERATIONS | P2 · 使用统计沿用 019 自愿参与和逐构建验证。141 尚未启用。缺少国内网络分发对照、真实长时功耗、完整英文和无障碍实测。没有开通付费服务。 |

### 0.0.19 遗留项在 0.0.20 的分工与验收

0.0.20 统一接续第 1 节全部未关闭的 Stable 项，沿用原编号、优先级和历史证据。下表只补充本轮分工和验收场景。历史偶发问题保留“待复测”状态。分支实现、原型验证、原生集成和正式包验收分别记录。

| 负责范围 | 0.0.20 需要完成的验证 |
|---|---|
| 退出与更新 | NP-020-EXIT 同时跟进 NP-010-QUIT-UPDATE-BLOCK-001。区分从 140 升入和以 141 为退出方两种情况。后者应在第三方应用仍运行、普通窗口保持原状时一次正常退出，分别验证立即安装与退出时安装。与 NP-020-FEEDBACK-EXIT 联测安装取消后继续编辑和重试，确认未保存资料仍受保护。 |
| 记事本与待办 | NP-NOTE-SEARCH-FOCUS-001、NP-010-NOTE-BODY-VISIBILITY-001 和 NP-020-TASK-FOCUS 联测中文组词、查找、切应用、设置返回与首键归属。同步记录正文、选区、焦点和重开内容，排除旧视图覆盖新输入。复查第 4 节的清空查询后新增待办，核对新行、稳定 ID、筛选可见性与落盘。 |
| 侧栏与系统窗口 | NP-AVOIDANCE-CROSS-DISPLAY-001 与 NP-014-EDGE-CLEARANCE-AND-ANCHOR-001 联测台前调度开关、最小化与还原、总览、全屏、双屏拔插和四边切换。对照未运行 Nearpane 时的系统重排，核对动态间距和用户手调宽度。 |
| 截图与拖放 | NP-SCREENSHOT-NATIVE-EXPERIENCE-001、NP-TRAY-DRAG-CRASH-001 和 NP-WAREHOUSE-SCREENSHOT-001 由截图模块跟进。连测混合缩放跨屏取景、连续拖动与取消、持有原图时连拍刷新、跨应用拒收、详情返回和新图到达时的滚动位置。旧崩溃保留诊断，未复现时不得写成已查明原因。 |
| 音乐与歌词 | 沿用 [#83](https://github.com/haohongfei2001-png/nearpane/issues/83)、NP-015-LYRICS-COVERAGE-001 和第 1 节歌词子项。用真实中英文曲库分组给出样本数、正确匹配、错版和未匹配数，实测简体优先、切歌时间轴、断网菜单和重启缓存。 |
| 模块、权限与启动 | NP-MODULE-REMOVE-001、NP-011-OFFLINE-MODULE-001 接入 NP-020-DATA 和 NP-020-UPDATE-ROLLOUT，核对升级、卸载重装、断网冷启后的真实归档。NP-013-AX-GRANT-OCCLUSION-001 和 NP-016-STARTUP-RESPONSIVENESS-001 接入 NP-020-START，连续验证拒绝、撤销、重新授权、侧栏恢复及不遮挡系统页，记录冷启动至首次可操作耗时与卡顿证据。 |

### 0.0.20 主窗口、dot 与交互精简

主窗口沿用[独立设计原型及接入说明](https://github.com/haohongfei2001-png/nearpane/blob/fc09683ddeac0a05b5707f4b3c982393ea5f360c/design/prototypes/main-window-020/README.md)，待原生集成。dot 由 `dev/020-dot-board` 跟进，沿用 019 已验证的登录、草稿和附件能力。集成时核对共用的按钮板、设置、焦点和暂停行为，避免各分支重复实现。

| 编号 | 当前范围与关闭条件 |
|---|---|
| NP-020-SETTINGS | P2 · 主窗口设计。设置与仓库分层，工作区及菜单栏打开设置均复用同一窗口。设置覆盖期间底层不可点击或聚焦。切换设置分类后一次返回原内容，保留滚动、选择、查询、光标和未完成编辑。来源失效时回到可用内容。 |
| NP-020-ARCHIVES | P2 · 主窗口设计。统一截图、记事本、待办和歌词的标题、检索、选择、详情返回、空态与错误重试。保留各自的编辑方式和浏览位置。核对批量操作范围、撤销、停用模块后历史读取及设置切换时的输入法状态。 |
| NP-020-VISUAL | P2 · 主窗口设计。统一仓库、模块、设置和按钮板的图标、排版、列表、材质及交互反馈。按原型对照原生窄窗和常规窗口，检查浅深色、减少透明度、增强对比度、减少动态效果、键盘及 VoiceOver 焦点。 |
| NP-020-DOT-BOARD | P2 · dot 呈现板已合入 020，点按只打开或收起内嵌网页版，右键进入本地截图草稿。已移除桌面端入口、唤起及回退逻辑。四边、最小化、多屏和全屏切换时验证板面适配、焦点、键盘输入及会话连续性。 |
| NP-020-DOT-VOICE | P1 · dot 语音开发中。核验真机麦克风首次授权、拒绝、撤销和重新授权，实测录入、播放、打断和结束。收起、切板或退出后停止采集并检查未发送内容。模拟音频只计组件测试。 |
| NP-020-DOT-LOGIN | P1 · dot 登录待实证。核对 Apple 首次登录的图片、必要确认、等待与取消，以及重开、重启后的会话。系统通行密钥按实际支持情况记录，入口不可用时不得无限转圈，应有可用的替代登录路径。保留已有登录状态。 |
| NP-020-DOT-FILES | P1 · dot 附件与草稿。验证截图进入本地草稿、预览、移除、切板返回、用户主动附加和取消。明确会话内草稿的保留范围，防止误传或静默丢弃。真实账号下载需核对另存、取消、失败重试和落盘文件，不以打开选址框代替下载完成。 |
| NP-020-DOT-SIZE | P2 · dot 体积与资源。用相同架构及打包口径对照 019 与 020 的下载体积、安装占用、Chromium 增量及闲置资源。精简后复核签名、登录、语音、附件和中英文显示。 |
| NP-020-ERROR-UX | P2 · 交互精简。结合 NP-020-MENU 核对重复入口与无用户价值的选项。逐项检查退出、升级、授权和模块异常提示，后台可重试工作不打断用户。确需处理时说明影响、保留的内容和直接可执行的操作，技术诊断留在详情。 |

### 0.0.20 补查 · 截图、草稿与资料连续性（2026-12-22）

以下六项由 0.0.20 接续。前四项沿用 140（`cfe150f9`）已有路径，后两项来自 141（`1a10550a`）开发版。Mac 临时样本只验证相应组件和状态变化，未对用户资料执行删除、收录或恢复。整包交互仍待复核。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-CAPTURE-STOP | P1 · 020 开发版已修复。停止和取消选择先停监听，无法移除授权时在原文件验证后撤销。授权也不可写时保留本次停用意图，提示重启风险，提供重试。 | 隔离权限测试覆盖文件夹不可写、授权同时不可写、重连、恢复写入、新建模块、主动重新选择和原图保留。链接与未知内容不原位改写。完全无法写入时须重试成功才能保证下次启动不恢复。 |
| NP-020-SHOT-DELETE-RETRY | P1 · 020 已把重试限制在仍被选中的原失败项。新增选中和全选不会扩大重试范围，切换查询后旧操作失效。 | 临时资料原生面板验证部分失败、追加全选、重试、详情和查询切换。新选中的原图和记录均保留。跨页及整包仍待验。 |
| NP-020-TRAY-DURATION | P1 · 020 已将截图时长与旧文件板字段分开读取。019 遇到无效 fileSeconds 读取失败，020 保留截图 300 秒。仅改动 v1 截图时长，保留休眠字段。截断文件提示用户重新选择，先另存原件再重建，拒绝替换新版本设置。 | 隔离验证 30 秒、300 秒、不限时及重开，损坏原件、未知格式和未启用文件板均有覆盖。整包设置页待复核。 |
| NP-020-DRAFT-MODULE | P1 · 停用截图板曾清除草稿附件和撤销记录。现保留同一资料库的引用和顺序，重连复核原图，缺失时提示。添加后仍显示保留时限。 | LocalScreenshotDraftTests 通过。与 NP-020-DOT-FILES 一并复核两张截图、停用、重连和切库，不自动上传。网页真实附件链路待验。 |
| NP-020-BACKUP-PREFS | P1 · 020 备份与取回已补入普通窗口避让开关、截图显示时长和默认截图方式。仅复制指定偏好文件，排除旧窗口布局、截图目录授权、演示时段、登录及设备权限。 | 临时样本核对备份与取回的三份文件、排除项及链接拒绝。跨机器整包使用仍待验。 |
| NP-020-HISTORY-DAY | P2 · 020 在数据与存储明确标注文字历史按 UTC 分日，保留原有文件命名和七天规则。 | 以北京 07:55、08:05、次日 00:15 及 UTC−8 表示的时间顺次生成，逐次核对文件日期和数量 1、2、2、2。 |

### 0.0.20 补查 · 废弃设置与停用状态（2026-12-22）

接入 NP-020-START。019（`cfe150f9`）和 020（`ae28cfa2`）均有下列路径。Mac 临时资料使用 020 核心组件、正式版开关与替身音乐模块，截图库预检按正式版分支单独执行。以下均待处理和签名整包复核，未操作日用资料。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-RETIRED-CONFIG | P1 · 020 仅在活动资料中隔离失效的旧外观值，保留原件和有效旧值。现行字段、主格式版本、导入和写入仍严格校验。 | 坏 retiredGlassOverrides 导致 019 解码失败，020 保留菜单栏与模块关闭。临时配置验证旧透明度 101、负边距、四模块关闭、菜单栏关闭、布局及修改后重开。待真实迁移复核。 |
| NP-020-START-OPTIN | P1 · [02964585](https://github.com/haohongfei2001-png/nearpane/commit/0296458594e52e0fd9aed65a071521de8125be21) 冷开仍拒绝缺主配置的资料代。通过资料锁检查后主文件丢失、旧资料仅余独立时区、设置损坏或版本过新时，Stable 不重放首装预设，不重建主文件。独立时区仍可修复。[576f6fde](https://github.com/haohongfei2001-png/nearpane/commit/576f6fde469d7745b8e549dcd2105ae7b99c18bc) 全屏按钮板、设置和权限引导采用同一有效值。 | Mac 先复现再验证首装、连续重开、还原后音乐仍关、原生开关关闭且不可点、无避让时不自动引导辅助功能，保留手动权限页。损坏时从应用图标进入与签名升级待验。 |
| NP-020-VOICE-RESIDUE | P1 · 020 已隔离正式预设下旧 Saytile 主库缺失时的单链接普通日志。对 -wal、-shm、-journal 原样保留，不加载、不重建。 | 已验证无库、旧库路径、孤立日志、硬链接及符号链接。路径异常仍拒绝打开，具体来源提示和健康资料只读救援待与恢复流程联验。 |
| NP-020-VOICE-DRAFT | P0 · 3b526377 按录音保留写入失败的最新文字。退出、更新和切换资料前重试，失败可单独另存文字。5a3f4fe0 复查等待期间新输入的记事本内容。 | 临时库注入拒写，先复现后修复，覆盖后续成功、取消、停用、另存及恢复重读。待签名升级和实际拒写后的退出重试。 |
| NP-020-SAYTILE | P1 · 语音板按需启用。打开只读文字，点收音键才采集。切板时波形留在按钮板，右键可暂停。点复制取当前完整自然段，无跨板拖放。 | 本地已验证原生双板、独立剪贴板、跨分页复制和新旧资料结构。发行前用真实麦克风复核长句、静音 30 秒、跨板暂停、拒绝权限后恢复和升级后的录音回读。模拟输入不能替代实录。当前便携备份不含录音和转写，已在说明和选择器明示。安全导出需单独验证，不夹带设备绑定或云端授权。 |
| NP-020-SHOT-START | P1 · 020 已将正式预设的截图内容校验移至资料库打开时。保留主资料锁、路径和旁文件检查。在截图模块持锁并确认格式、模式、assets 表可读后才允许写入。 | 隔离冷开覆盖损坏数据库和缺 assets 表，主资料可用且拒绝第二写者，连续两次连接故障库均未收录或改写。缺库、有库和缺索引遗留资料有对照。整包启停仍待验。 |

### 0.0.20 补查 · 模块停用、旧字段与故障隔离（2026-12-22）

对照 019（`cfe150f9`）和 020（`a6431d0f`，复核至 `2598ece3`）。前七项用 Mac 临时数据做组件对照，后两项及末尾两条按源码登记。文字历史与资料备份为 020 新路径，同时检查精简分支 `02b0a2a5`。未测签名整包，未连接播放器、收发消息或更改系统权限。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-LYRIC-OPTIN | P1 · 020 已按字段读取歌词设置。缺少旧显示字段不重置已关闭的在线查询。首次安装保持原默认值，已有设置缺失联网选择或不可读时保持离线，未知格式不覆盖。 | 临时偏好域、实际播放模型与隔离歌词源回归覆盖重开、切歌、字号变更和缺失旧字段。查询调用为零，损坏及未来格式原件保留。 |
| NP-020-NOTE-LEGACY | P1 · 020 支持从 v6 旧计算草稿或生词本字段缺失、类型异常的原件分别只读导出记事本与待办。正常文档仍走严格解码，救援不写回。 | 已验证两类字段缺失及格式异常、完整文档对照、重复打开、增量文字和新文件导出，原件及日志字节保持一致。 |
| NP-020-NOTE-ISOLATION | P1 · 020 分组核验 v6 记事本、待办和增量。待办 ID 损坏时可导出健康笔记，日期段损坏时可导出健康待办。仅提供经核验的整组，不将残缺内容送入编辑。 | 已通过双向损坏、完成状态异常、跨组重号、缺失记录及损坏增量保护和重开对照。增量无法确认归属时不提供部分导出。 |
| NP-020-SHOT-ENTRY | P1 · 020 保留旧版关闭内置截图的选择，默认模式与开关分离。提供单独开启入口，不会连带开启收录。 | 原生回归覆盖关闭状态改模式、断开重连、主动开启和新模块重开。未向日用系统请求截屏权限。 |
| NP-020-SHOT-ARCHIVE-PREF | P1 · 020 历史仓库不再依赖拍摄偏好。异常时禁止内置拍摄，主动恢复先备份损坏原件，未知版本拒绝替换。 | 已验证截断偏好下只读仓库打开及分页、模块连接、两条拍摄入口均不启动、原件与资料保留。真实卸装重装及整包导出待验。 |
| NP-020-HISTORY-OPT-OUT | P1 · 020 权限异常时区分暂停和已关闭。关闭只移除本人目录下的启用标记，不读取、清除文字或放宽权限。正常目录的停用与清理已分离并合入。 | 实测 0700→0755 停用，确认权限与原件保留，恢复 0700 并重开后次日不读正文、不生成副本。 |
| NP-020-BACKUP-ISOLATION | P2 · 020 整包失败区分旧文件板目录被占用与截图索引不可读。数据面板报错可单独另存当前笔记和待办，明示不包含截图、文件、歌词与设置。 | 独立目录实测两种故障均不产出残包，故障源未改。另测文字导出及排除项，移开故障后整包备份取回验证通过。未验跨机。 |
| NP-020-PLAYER-GUIDE | P2 · 020 主动权限引导仅列当前跟随的运行中播放器，自动选择保留两者。手动管理仍可检查安装的目标。 | 通过双目标、QQ 音乐、网易云、Apple Music、Spotify、自动、拒绝和停用再启用的隔离权限回读。未操作日用播放器或真实授权。 |
| NP-020-FEEDBACK-AREAS | P2 · 020 新反馈提供语音板、dot 和侧栏与窗口避让分类，不再列旧文件和工作空间。历史草稿保留自身分类和原始字段。 | Swift 原生分类、预览、草稿及队列回归和隔离接收端 v1/v2 解析通过。未部署接收端；旧服务可能归入整体体验，投产前联验。 |

以下沿用现有编号，不另开开发任务。

- **NP-020-STORAGE-EXIT**　已分离统计与传输。离开页面可以取消只读统计，正在备份或恢复时保留退出保护，包括演示隐藏时。待用真实慢卷验证拔盘与恢复。
- **NP-020-DOT-BOARD**　8c3b3c59 将隐藏按钮改走收起路径，正常状态保留网页和草稿，退出宿主才终止助手。已授权网页收音的页面为停止收音仍会关闭，已提示例外。待官方账号检查草稿、附件和真实通话。

### 0.0.20 补查 · 退出、恢复与用户选择（2026-12-22）

以 `bf794414` 为审查基线。Mac 临时目录使用现有调试组件，反馈禁用网络，统计使用内存接收器。只验证下述路径，签名应用的退出、更新、焦点及演示模式仍需整包复查。沿用[开发规范 §7.2](DEVELOPMENT_STANDARD.md#72-尊重用户选择与故障隔离)。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-QUIT-UNCHANGED | P0 · 020 开发版已修复。停靠边、dot 按钮和菜单栏图标写入失败后保持旧值并提示失败，退出和安装检查不重写旧配置。 | 原生回归覆盖连续两次检查、零额外写入和原文件字节不变。停用记事本和工作区草稿的真实更改仍须保存，失败留在应用内，恢复可写后重试。 |
| NP-020-FEEDBACK-LIMIT | P0 · 020 开发版已修复。按含头部的 UTF-8 字节数判断本机上限，超限保留原文、提示超出量，停止无效重试。可复制、缩短或确认恢复已保存的草稿。 | 隔离 SQLite 与独立剪贴板覆盖 131072/131073 字节、中英文粘贴、重复退出检查、安装延期后继续编辑和过期确认。预览与发送仍用原限制，未确认零发送。 |
| NP-020-TASK-SAVE-ROUTE | P1 · 020 退出和延迟安装提供共享的另存文字副本入口。取当前记事本与待办，含未保存内容，不依赖仓库是否开启。另存不清除未保存状态，恢复后仍可重试。 | 隔离待办实际写入失败，独立导出包含两条待办，仍阻止退出。恢复可写后重开两条均在。系统另存对话框与真包安装待联验。 |
| NP-020-PRIVATE-RECOVERY | P1 · 020 演示模式下，恢复面板点击详情与另存会提示先结束演示并保留重试。主窗口不再因退出检查仍在执行而绕过隐私开关。 | 原生面板覆盖检查收尾前后、结束演示、普通重试与过期安装入口。未使用日用会话实测全屏演示。 |
| NP-020-TASK-REDO | P2 · 020 已修复。重做删除前比对撤销时恢复的完整记录，旧操作不能再删除后来编辑的待办。编辑其他条目不影响原重做。 | 已通过普通和全屏工具面板原生文本编辑、失焦、菜单重做、保存重开，以及无改动正常重做。跨筛选和切板沿用原撤销回归，尚未做整包组合操作。 |
| NP-020-USAGE-FREQUENCY | P2 · 020 按北京时间每日最多一次尝试。撤销清除标识与行为记录，仅在当日已尝试时保留下次允许发送日期，不上传。更新设置和隐私说明。 | 独立偏好域及测试回调覆盖当日两次重入、重启、跨日、清理与新标识，不向服务端发送，未启用 141 统计。 |

### 019 → 020 对照复核（2026-12-22）

在同一台 Mac 分别编译 `cfe150f9` 与 `7f08fa88` 的 NearpaneCore、WindowGeometryCore 和截图设置读写代码，用临时目录和样例模块调用真实 HostSession。拒绝音乐模块启动或显式关闭音乐时，两版均仅启动记事本且可正常结束会话。既有条目按原编号补证。020 的只读存储统计仍能否决更新，精简分支已在 NP-020-STORAGE-EXIT 处理，合入时复测。反馈测试中移除的是要求已入队发送阻塞退出等旧断言，新测试仍保护真实未保存草稿。签名应用安装、真实窗口、播放器和升级另验。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-CLOCK-ORPHAN | P1 · 020 主配置缺失时也读取并校验独立时区，损坏后先保留原件再按用户明确选择写入。 | 通过全新资料、独立保存上海时区、宿主重开、显式清空、恢复旧主配置、损坏提示与原件逐字节对照。 |
| NP-020-TRAY-LEGACY-SOURCE | P2 · 020 只从 lifecycle-settings.json 的旧字段或嵌套 lifecycle 读取截图时长，当前配置优先。 | 90 秒、无关文件 480 秒或 null、旧值关闭、仅剩无关文件和当前明确关闭已通过。旧文件保留。 |

### 0.0.20 全审补查 · 设置、更新与恢复（2026-12-22）

对照 019（`cfe150f9`），020 复核至 `ff710f4e`。以下由 020 统一处理。Mac 隔离组件测试使用临时资料和模拟回调，未运行安装或替换日用应用。跨窗口焦点、真实播放器授权与签名成品升级仍待实测。

| 编号 | 现象与证据 | 关闭条件 |
|---|---|---|
| NP-020-HISTORY-VERIFY | P1 · 020 对内容与文件名相符的自动副本去重并执行保留规则，保留手改文件。同日同名占用报错，次日允许补存。 | 实测手改原件、同名占用、第 1、7、8、10 天重开及过期重建，始终保留手改件及一份有效原文。 |
| NP-020-LYRIC-SAVE | P1 · 020 对未知音乐设置保留可核验的原播放器和字号，保持离线并提示仅本次有效。不能确认播放器时暂停跟随及相关引导，等待明确选择。 | 隔离验证网易云、切至 QQ 音乐、字号变更与重开、显式自动、未知版本和原件字节不变。未连接用户真实播放器。 |
| NP-020-SHOT-REPAIR | P1 · 020 空对象、缺版本及截断设置均允许主动保留原件再开启，未知版本拒绝写入并提示。不可写时禁用默认模式选择。 | 隔离验证缺版本旧关闭值、完整关闭值、损坏后恢复及重开、未知版本、仓库读取和收录互不联动。 |
| NP-020-UPDATE-FOCUS | P2 · 020 由主动检查开始时定位更新页一次，发现更新、准备完成、报错均只更新原页面，保留显式返回入口。 | 原生 Sparkle 驱动验证检查→发现→准备完成只定位一次，报错不重复跳转，后台发现零跳转。已测取消、重试和继续安装控制，不触发线上安装。真实慢网跨应用切换待整包验。 |
| NP-020-BACKUP-CANCEL | P2 · 020 等待写入时取消且保存成功，面板明确显示已取消，释放传输状态。若未能写入，仍单独告知。 | 原生面板测试替代目录选择器，验证等待保存时取消、保存失败与立即重试。129 文件分别在复制中和最终校验时取消，无残包。退出和更新走回归测试，未执行真实安装。 |

以下补到原编号，合入对应分支时一并验收。

- **NP-020-SHOT-ENTRY**　020 允许单独关闭内置截图，保留默认方式和系统截图收录。只浏览或设置异常时，按钮点按展开、复点收起。隔离 AppKit 按钮、真实目录监听和重开读回通过。另用现有 141 开发包中的离线模块补验恢复后首次切换，非正式升级验收。
- **NP-020-ERROR-UX**　020 无更新直接结束并保留状态，不再要求点“知道了”。原生驱动实测回执一次、立即再查、回执内重入、停止后回执，以及真实报错仍需确认。安装选择保持独立。
- **NP-020-MENU**　初始显示图标时，窗口构建的 AnyView 不含帮助与恢复。窗口内隐藏图标后，菜单消失，原视图未重建。等价 SwiftUI 小样复现，重建后出现。沿用精简分支固定设置入口，同窗反复切换图标，无须关窗重开。
- **NP-020-PAUSE**　09167369 允许普通暂停时从菜单打开主窗，保持侧栏暂停。演示期间继续隐藏私密内容。待实际跨桌面演示时复核。
- **NP-020-VISUAL**　记事本与待办读取失败时已用自绘图标，保留恢复操作。6e9f517e 将歌词来源空页改为复用阅读页的状态和有效操作，移除系统无法加载的图标。Mac 复查 Sources 和产品歌词代码中 52 个直接使用的系统图标名均可用。原生面板先复现无歌曲时缺少状态，修复后确认不会提示导入、重试或选择版本。歌词及该面板专项 160 项通过。
- **NP-020-SAYTILE**　b2d07b8d 修复所有重试键集中在文末、纯文字也能触发识别。现按自然段和录音时间定位，保留尚无文字的可恢复录音，重查原音与识别资源。先复现零帧和原音丢失仍创建输入或请求识别，后验证点按前移走文件不改写文字、不借用麦克风，另一条正常录音仍可选中。Mac 开发包工作台 109 项通过。

## 0.0.19（140）正式版及 0.0.20 跟进项

0.0.20 跟进台前调度开启时的最小化与多屏避让、真实输入法跨应用回切、dot 附件下载、系统通行密钥可用性与视觉细节。已有问题编号和优先级继续保留。

[精修界面的原生实现](design/NEARPANE-VISUAL-AUTHORITY.md) 已随本版发行。右键点按 dot 可打开仅在本次运行内保留的本地截图草稿，普通点按仍进入原来的 dot。草稿不会上传或代发。设置、按钮操作和未完成的焦点验证见[分项记录](docs/release/0.0.19/DEVELOPMENT.md#visual-019-gui)。macOS 26 的宽度、强调色读回已修复，设置 139 项、模块生命周期 81 项均通过。

**已修复 · 顶部和底部停靠时末键被截断**　四个按钮最小化后按 248 pt 完整排列，恢复时保留原先设置。只留 dot 时也有可用按钮。[四边和受限窗口复核](docs/release/0.0.19/DEVELOPMENT.md#rail-019-final)通过。

**已修复 · 收起记事本后点击相机穿透**　5608cfc8 在透明面板的圆角按键内保留 1.2% 不透明度的底色。系统命中检查与[云端原位点击、取景、取消和全屏回归](https://github.com/haohongfei2001-png/nearpane/actions/runs/50936181223)通过。详见[开发核验](docs/release/0.0.19/DEVELOPMENT.md#input-019)。

本轮聚焦[同宽按键、整板截图、播放时自动出现的音乐板](design/ADAPTIVE-WORKBENCH-013.md)。保留待办，文件板和文件仓库退出正式构建，旧资料不删除。语音尚未接入。官网与应用内更新源已切换到 0.0.19。

可在「通用」的「按钮板」分组开启 dot。桌面端优先，桌面端不可用时只打开内嵌网页。桌面菜单栏定位及离线弹窗回传通过。已修复刷新意外关闭登录弹窗的问题，离线跨进程持久化测试通过。WebKit 的 Apple 登录仍受阻。Chromium 开发包已通过 Apple 登录及应用完全退出重开后回到原 dot 的实机测试。新版单窗口面板已验证原登录状态、输入和收起。独立首次登录测试中 Apple 首屏显示正常，官网仍显示暂不可用的通行密钥按钮。在隔离环境复现并修正了通行密钥请求长时间不返回、跳转空白页及首屏早于图片显示。官方通行密钥入口仍可能出现。当前内嵌组件缺少网站关联授权和浏览器专用权限，不能使用现有系统通行密钥。隔离试验确认仅打开平台开关会产生可用性误判。新版完整认证、网站缺图与确认步骤、整机重启仍待实证。0.0.19 常规开发构建和 Stable 打包均要求内置 Chromium，缺失组件、开关或源码不一致时停止打包。多屏和全屏切换待验证。见[开发核验](docs/release/0.0.19/DEVELOPMENT.md)。

最小化与全屏的按钮板均可从留白拖动并按屏记住位置。副屏验证覆盖原生全屏出现、避开独立应用按钮、拖动、回到普通位置。历史 121 个编号的来源和判断见[历史问题对照](docs/release/0.0.19/HISTORY-REVIEW.md)，本轮实测及未通过条件见[开发核验](docs/release/0.0.19/DEVELOPMENT.md)。

7f02510b 的[系统拼音与查找焦点复核](https://github.com/haohongfei2001-png/nearpane/actions/runs/50946654355)通过，原机窗口切换时的查找焦点风险按 P0 继续跟踪。台前调度开关两种状态均通过单屏总览返回后普通退出。退出升级、本地 Chrome 草稿附加和播放中切换已分项通过。双屏窗口恢复、混合缩放截图和中文歌词覆盖继续跟踪。台前调度开启时单屏专项未观察到目标最小化，无 Nearpane 的对照也出现同样结果。

## 0.0.18（139）正式版

整合 136 正式主线、137 和 138 的成果。记事本实测拖动后保持高度。窗口和区域截图完成本机成图，系统截图保存及拖放、模块重装保留历史、文件复制恢复、待办、Apple Music 切歌及歌词完成对应回归。继续跟踪 NP-AVOIDANCE-CROSS-DISPLAY-001 关联现象，开启台前调度时从应用窗口总览返回，第二个测试窗口的实际位置和宽度出现变化。保留此前未覆盖场景的记录。

[清理前逐项记录与原关闭条件](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L214-L242) · [0.0.14 至 0.0.17 开发记录](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L10-L213) · [历史巡检明细](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L252-L540)

## 1. 当前未关闭的 Stable 问题

同一编号仅列一次。历史风险待复测与 139 已观察到的异常分别说明。保留原优先级，不把旧版的复现记录视为新版结论。

| 优先级 | 问题编号 | 当前判断 | 下一步关闭条件 |
|---|---|---|---|
| P0 | **NP-010-QUIT-UPDATE-BLOCK-001** | [#82](https://github.com/haohongfei2001-png/nearpane/issues/82) 的 140 工程包已通过全屏返回后重试、关闭目标、单屏两次总览后正常退出，d0ae59cd 中断重开后稳定位置首次退出通过，台前调度关闭时最小化退出通过，开启时未观察到目标进入最小化 | 验证退出升级、安装失败或取消、异常恢复和资料保留。 |
| P0 | **NP-NOTE-SEARCH-FOCUS-001** | 一次原生面板复测在打开查找后仍将输入送往正文。另实证旧视图覆盖新输入。46b83047 防止重复交接与覆盖，隔离面板 50 轮 300 次输入及正文落盘通过 | 7f02510b 云端两条路径首击后共 10 次焦点读回正确，重开正文一致。ae19b8d0 原机 10 项窗口焦点、组合态与首键测试通过。仍需真实输入法跨应用失焦和回切复测。 |
| P1 | **NP-AVOIDANCE-CROSS-DISPLAY-001** | 140 已过滤台前调度缩略图及自身写入的短暂画面延迟。双屏普通退出恢复通过。总览返回后仍未精确复原，对外只读的测试窗口也从横坐标 70、宽度 1672 变成 246、1428 | 继续核对台前调度开关、无宿主、混合缩放及拔插。区分系统重排与用户调整。按 NP-020-EXIT 验证退出不再回写旧位置。 |
| P1 | **NP-SCREENSHOT-NATIVE-EXPERIENCE-001** | 140 单屏七次成图与系统一致。ea182871 修正开始及清空选区的亮度跳变。120/155 Hz 外部遮罩采样稳定，双 2× 屏双向跨屏 8/8 通过 | 真鼠标连续拖动、帧间停顿、全屏和混合缩放跨屏取景。 |
| P1/P2 | **NP-011-LYRICS-TITLE-001、NP-011-LYRICS-VERSION-001、NP-011-LYRICS-CACHE-READ-001、NP-011-LYRICS-INDEX-LIMIT-001、NP-LYRICS-PERSISTENCE-001、NP-011-LYRICS-TIMING-001、NP-011-LYRICS-OFFLINE-MENU-001** | [#83](https://github.com/haohongfei2001-png/nearpane/issues/83) 及 NP-015-LYRICS-COVERAGE-001。140 两次离线读回 9 份自动缓存，简体呈现保留时间轴，旧错版绑定被拦截。侧栏状态测试通过，云端真实音乐测试停在系统授权弹窗。自动匹配率未测定 | 真实中英文曲库分组统计匹配、错版、简体优先、缓存、断网和时间轴。 |
| P1 | **NP-014-EDGE-CLEARANCE-AND-ANCHOR-001** | 四边拖动、顶底边及副屏恢复通过。140 修正外沿起拖、20 点按钮漏检及多处障碍导致的往返。双屏四侧原生按钮识别 16/16 | 台前调度单屏 16 张静帧最小间距 71 像素。复查四边切换、顶部贴合及缩略图动态变化时的实际间距。 |
| P1 | **NP-TRAY-DRAG-CRASH-001** | 140 已修复隐藏后迟到的拖放。独立接收应用多图拖放、按住时刷新及 71 项内存检测通过，未定位旧版堆损坏原因 | 覆盖持有原件、列表刷新、取消和拒收并保留崩溃诊断。 |
| P1 | **NP-010-NOTE-BODY-VISIBILITY-001** | 140 云端主窗口切换后 0、1、2、4 秒的中文正文均可见，采样间隙仍可能漏检 | 检查窗口层级、焦点和可见正文的同步记录。 |
| P1 | **NP-MODULE-REMOVE-001** | 140 在隔离目录实测 139 签名截图与音乐模块中断卸载、清理失败、离线重开及重试，未误启。132 的两份模块卸载重装保留测试资料通过 | 验证正式宿主关闭、重装后真实归档的连续读取。 |
| P1 | **NP-011-OFFLINE-MODULE-001** | 140 已验证 132、133、134、136、139 截图模块离线兼容及改动资源拒绝。另在独立工程包验证 132 的两份签名模块卸载、重装及保留资料 | 升级后断网冷启，检查模块恢复、提示与资料。 |
| P1 | **NP-WAREHOUSE-SCREENSHOT-001** | 有滚动定位回归测试 | 签名实包复查连拍、详情返回、手动滚动后新图到达。 |
| P2 | **NP-013-AX-GRANT-OCCLUSION-001** | 旧包可遮挡授权页面，局部路径已修复 | 验证权限拒绝、重新授权及侧栏恢复。 |

另保留 NP-016-STARTUP-RESPONSIVENESS-001 的启动响应复测，旧版系统诊断尚未归因。

### 140 已退出的旧版功能

**NP-FILE-IMPORT-001、NP-FILE-AUTO-IMPORT-001、NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001、NP-011-FILE-STALE-URL-001、NP-011-FILE-VERSION-LABEL-001** 随文件板和文件仓库退出 140 及后续正式构建。139 的历史记录保留。仍须保证旧资料不被删除、截图历史可用、正式包不随附文件板服务。

## 2. Beta R4 独立待办

Beta R4 继续独立于 Stable 开发和发行，不得把其问题混入 Stable 发布阻断，也不得因 Stable 合并而关闭。

| 优先级 | 问题编号 | 当前状态 | 下一步 |
|---|---|---|---|
| P1（Beta） | **NP-WINDOW-PREVIEW-STREAM-001** | 八窗口原生场景曾通过，但此前出现 7/8 活动流和首帧缺失；仍需重复压力验收确认瞬态与资源清理修复。 | 保留八个真实窗口，逐窗核对实时帧、身份、尺寸、启动失败、首帧超时及后续变化。 |
| P1（Beta） | **NP-R4-LYRIC-VIEWPORT-001** | 八工作组压力场景中音乐板进度控件缺失，精确 content bounds 与根因尚未确定。 | 在同一原生场景记录滚动前后内容边界、控件矩形和播放器状态；不得弱化断言或删除压力场景。 |

## 3. 已验证范围与明确边界

**020 并行审查**　[51113453350](https://github.com/haohongfei2001-png/nearpane/actions/runs/51113453350) 固定 64 层截断共同祖先。Mac 用 a25ff235 浅克隆重现 dot、语音、精简三支均找不到基线。42ffb063 改取受审提交及同版分支的完整历史，按需取文件。三支祖先均核对，完整审查和 9 项离线测试通过，含未合入分支。

**NP-020-ARCHIVES**　[51103772244](https://github.com/haohongfei2001-png/nearpane/actions/runs/51103772244) 仅设置失败，附件显示前 60+48 项无失败，页签已切换时未读到截图。72bd5eb3 删除从列表重选的兜底，沿用原等待界限，进仓库和重新启用均须同一帧读到原 UUID、标题和复制按钮。错图同名、分帧及错标题均拒绝。Mac 原生 2180 项含跳过 5，dot 17，整窗 142/142（含生命周期 82），待云端复验。

**NP-020-ARCHIVES / TASK-FOCUS**　[c945354e](https://github.com/haohongfei2001-png/nearpane/commit/c945354e6a58b775e6c1bd29e74c6636443a5a4f) 截图与语音仓库清空检索时，未提交的拼音会把旧查询带回。刷新保留候选，明确清空才取消组字并保留焦点。Mac 原生 NSTextView 组字注入、语音页清除按钮通过，原生 2179 项含跳过 5，dot 17，整窗 141 项通过，台前调度只读 9 个采样无交叠。真实系统拼音仍待验。[云端 ff969e1d](https://github.com/haohongfei2001-png/nearpane/actions/runs/51103772244) 编译、原生套件、工作台、全屏、普通与 Chrome 通过，设置步骤仍失败，待核对回执。

**NP-020-DOT-FILES**　[dff89b0a](https://github.com/haohongfei2001-png/nearpane/commit/dff89b0a9a74184692208f527385668b17541e2f) 下载在收起时完成或中断，回原页面提示一次。隐藏时不新开提示渲染器，只在当前文档保留结果标记。退出、登录页、切换文档和主动取消不补提示。Mac 复现后源码与工程包 ASAR 抽取脚本各 17/17，含中断恢复和并发结果。仅模拟 Electron 事件，未连接账号、传文件或改动登录。

**NP-020-PRIVATE-RECOVERY / STORAGE-EXIT**　[80405a70](https://github.com/haohongfei2001-png/nearpane/commit/80405a702c3c3acb1d2f75c1f5654ff01688ecb5) 演示中复制资料时退出不再无声拒绝，已有面板和晚到的状态也隐藏详情。[ebc91efc](https://github.com/haohongfei2001-png/nearpane/commit/ebc91efc697b4277e273d1235ab1495a22ac1bc4) 离页或演示后旧目录选择不能启动复制、重开或覆盖新选择。Mac 原生面板及延迟回调注入，已开始的复制不取消。原生 2179 项含跳过 5，dot 12 项通过，另验全屏恢复两项操作。系统目录选择器真人点击与实际升级待验。

**NP-020-EXIT / SETTINGS**　576f6fde 在 Mac 独立全屏空间实测恢复面板同屏，「继续使用」和「重试」均可见并响应。原生 2176 项含跳过 5（上述全屏单独补验），dot 12、整窗 141 项通过。未执行真实安装。[前轮云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51097797199) 再因 ARM 运行器不足零步骤。

**NP-020-HISTORY / DATA**　[1d7356d2](https://github.com/haohongfei2001-png/nearpane/commit/1d7356d2cd01d2c7dd0df7ad24e99f796a243674) 拒绝将同名非空文件或多链接当作文字历史授权，不再读取、清理或删除它们。[10d11b42](https://github.com/haohongfei2001-png/nearpane/commit/10d11b4255c51a54744e7f7764b0afc7d0e18443) 备份与取回对暂存索引做 SQLite 完整性校验，实测页损坏但摘要相符的旧包也拒绝。[5d9885ef](https://github.com/haohongfei2001-png/nearpane/commit/5d9885efa24b8ac6a4cc39813152f3a812039702) 分块释放备份和语音回读缓存。Mac 同盘独立进程 256 MiB 与十万行 WAL 源、备份、取回逐块核验，峰值驻留 1059 → 23 MiB。128 MiB 三次峰值增量均 < 3 MiB。原生 2174 项含跳过 5，dot 12 项通过，跨机和真实满盘未验。

**NP-020-SETTINGS / TASK-FOCUS**　[1daa04d5](https://github.com/haohongfei2001-png/nearpane/commit/1daa04d546d839df870d8322b105903c292a12e8) 设置覆盖后，原生编辑器仍接受直接和排队的焦点请求。Mac 两场景先失败 6 处，修后焦点、选区恢复和新请求等 58 项通过。全量 2172 项含跳过 5，dot 12 项通过，隔离整窗 141/141。[上轮云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51093627178) 未分到 macOS 运行器，Swift 6.3.3 编译与云端整窗仍待验。

**NP-020-SETTINGS / ARCHIVES**　[ac83f270](https://github.com/haohongfei2001-png/nearpane/commit/ac83f2701657869ce62cb16a28e6f70ea7e49fe4) 从设置打开内容曾把设置页串入仓库返回路径。Mac 整窗 AX 前后对照，截图库由“返回关于与更新”恢复为“返回模块”，记事本由“返回音乐板”恢复为“返回截图”。保留记录、选中截图及模块管理的原返回路径。整窗 141 项、开发包、dot 12 项通过，原生 2171 项含 5 跳过、0 失败。当前拼音输入源下本地合成按键只产生拉丁字符，真实候选回切仍未验。

**NP-020-EXIT / ARCHIVES / SETTINGS**　[7d64892c](https://github.com/haohongfei2001-png/nearpane/actions/runs/51089226304) 测试及构建均在 Swift 6.3.3 生成语音搜索 String setter 时崩溃。[aec6104a](https://github.com/haohongfei2001-png/nearpane/commit/aec6104ad0bed3eddadd7473f42a519c0a6846de) 换属性绑定，6.4 本机对应符号消失；截图和语音共用原生搜索，组合态不重置选择、提交后查询通过，待云端复核。[b99d2dba](https://github.com/haohongfei2001-png/nearpane/commit/b99d2dba6a3c8c71cea641828581d5bb92f638c6) dot 退出先结束授权页采集，模拟持久化抛错及挂起不阻塞正常退出。Mac 两轮 2169 项含 5 跳过、0 失败，dot 12 项及开发包通过。[06be0421](https://github.com/haohongfei2001-png/nearpane/commit/06be0421c1305f63bd809361929578737f312904) Mac 同条件 regular 三次不在当前空间、accessory 三次可见。验收按产品 accessory 模式运行，隔离整窗 141/141（含模块 81），首次 174 ms、重开 41 ms；确认卸载仅用临时模块，资料保留，安装键可见，未安装。

**NP-020-VOICE-DRAFT / SETTINGS**　[f807bccb](https://github.com/haohongfei2001-png/nearpane/commit/f807bccbe4ed4d1ec84667b56d628b99f214a711) SQLite 拒写时档案曾在停用前后都读到旧稿，现读回新稿，取消、保存、换段、重开通过。[62152969](https://github.com/haohongfei2001-png/nearpane/actions/runs/51079819609) 已通过工作台 109 项，设置 59 项与模块前 78 项后，卸载卡片移入下方可安装区，未读到安装键。[0b357f20](https://github.com/haohongfei2001-png/nearpane/commit/0b357f204355f115b411e67de4d64687ea8f730f) 两档窗口复现并验证重新定位，未执行安装。Mac 2168 项含 5 跳过、0 失败，dot 9 项、开发包通过。另跑隔离整窗未过，首窗 66 次采样未在 WindowServer 列出，待复核前台空间和云端回执。

**NP-010-QUIT-UPDATE-BLOCK-001 / SETTINGS**　[e9e3bb79](https://github.com/haohongfei2001-png/nearpane/commit/e9e3bb79d4cce533c71decae30fcd70b83ee1c43) 复现 dot 管道写满阻塞主线程，改后验证两轮背压、隐藏顺序、断读和退出 EOF。对 [62152969 云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51079819609) 窄窗历史键移出视口，[ca8ef3ec](https://github.com/haohongfei2001-png/nearpane/commit/ca8ef3ecb9e2c2a62c9496f1478d2a77564bcfcc) 本机强制二次布局先失败，重新定位后连续三轮四组原生点按通过。Mac 2167 项含 5 跳过、0 失败，dot 9 项及开发包通过。待云端复验、真实会话与签名更新。

**NP-020-SETTINGS / ARCHIVES · [6b7b3a52](https://github.com/haohongfei2001-png/nearpane/commit/6b7b3a528b299f00d7a581919b84245ff1613537)**　Mac 740 × 520、920 × 660 原生离屏，记事本单独停用与记事本、待办同时停用共四组。经真实按钮打开六次历史表单，核验正文只读可选、独立剪贴板不串内容、完成后仍停用，记事本与增量文件字节不变。全套 2165 项含 5 跳过、0 失败，dot 9 项及开发包通过。

**NP-020-ARCHIVES / SAYTILE · [82872677](https://github.com/haohongfei2001-png/nearpane/commit/82872677dcb60ad65086be1c895db96b21493931)**　同一资料内保留语音检索、列表页、段落和详情页，切换后重读内容。Mac 510 / 850 pt 离屏原生点开、重挂、复制、返回和清空检索通过；独立剪贴板验证迟到复制不覆盖新内容。专项 61 项，全套 2165 项含 5 跳过、0 失败，dot 9 项及开发包通过。

**NP-020-START · [a91605c8](https://github.com/haohongfei2001-png/nearpane/commit/a91605c8aa7693c21fc085ecbbfcdb96b0356229)**　复现权限回读期间点“稍后”或退出再进仍触发旧授权。按页面取消未交给系统的请求，保留已发出的授权回读。Mac 注入未授权、拒绝两种状态，专项 41 项，新场景再跑 5 遍，全套 2164 项含 5 跳过、0 失败。未弹真实授权框，签名升级的权限归属待验。

**NP-020-VOICE-DRAFT · [0e9f6bf8](https://github.com/haohongfei2001-png/nearpane/commit/0e9f6bf88f1ebce63d6a323deb0ee40bf0ea69c7)**　Mac 临时库 130 条转写，先复现编辑行及整段滚出后复制回旧文、无法保存。按录音和段落位置修正，复验含草稿的整段复制、独立重开、拒绝无效编号。专项 72 项，全套 2162 项含 5 跳过、0 失败，dot 9 项与开发包通过。[83da9d78 云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51075942970) 未获 macOS arm64 执行器，零步骤，设置生命周期仍待云端复核。

**NP-020-SAYTILE · [f4952221](https://github.com/haohongfei2001-png/nearpane/commit/f49522219dfc4abb5318920f34aceb96785e3a90)**　Mac 隔离库与脚本输入复现并修正启动失败仍等重连、迟到错误覆盖全屏暂停、已暂停却不能回放。首帧前及断线时右键可停，重复停止不重启。专项 76 项，全套 2161 项含 5 跳过、0 失败，dot 9 项与开发包通过。真实麦克风及热插拔待验。

**NP-020-SETTINGS / ARCHIVES / STORAGE-EXIT · [5f253c6d](https://github.com/haohongfei2001-png/nearpane/commit/5f253c6df4cf990844541960f29ec4390609caaa)**　[3339e913 云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51067673846) 工作台 109 项通过，设置前 59 项通过，后续停用记事本找不到历史按钮。Mac 两种尺寸均复现，滚动后才创建按钮。验收先滚动再核对原控件、可见范围和操作，未放宽判据。四边、宽度、全屏开关及停用后配置回读通过。退出期间阻止新复制并等候已受理的文字历史更改，失败、重试通过。全量 2158 项含 5 项跳过，开发包通过。待云端完整模块往返、升级实测。

**NP-020-PAUSE / DATA / SAYTILE · [65171c70](https://github.com/haohongfei2001-png/nearpane/commit/65171c702bb0b10e675052a392ba918fe3eb6def)**　Mac 27 隔离目录先复现后修正演示记录失败后漏排、撤销收录后误排，按原图身份复核无结束回调重开、修改时间变化和再次授权。备份与取回拦截等长改写、临时副本和清单损坏，6 例及重试通过。全量 2155 项含 5 项跳过，开发包通过。其中语音另以 12 个进程补测 6 组文件，首音、完整 PCM、重开一致。本机缺默认转写模型，未验识别和真麦。待验真实授权目录、无法落盘期间进程中断、跨机及满盘。

**NP-020-TASK-FOCUS / NP-020-SETTINGS · [b7915573](https://github.com/haohongfei2001-png/nearpane/commit/b79155732fccca3454f073d227e2ead6edc57e69)**　[4c4690df 云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51058704338) Chrome 37 项通过，工作台和设置仍失败。Mac 27.0 arm64 离屏复现后修正全窗装饰、隐藏工作区遮挡和通用开关操作，740/920 点窗口实测进出仓库、设置往返、单次保存与模块停用。105786e8 修正焦点重试打断组词、续写、等长替换或改选区，原生编辑器 7 种情形通过。开发包构建通过，全量 2152 项含 5 项跳过，dot 9/9。待 macOS 26 云端复核及真实输入法切应用验证。

**020 · [5a3f4fe0](https://github.com/haohongfei2001-png/nearpane/commit/5a3f4fe0181a6eae0bbfe1125af2fb65e98953f6)**　macOS 27.0 arm64 隔离测试 2,146 通过、0 失败、5 项跳过（同 edc461b6），dot 策略 9/9，开发包构建通过。[8f377ac1 云端](https://github.com/haohongfei2001-png/nearpane/actions/runs/51049760416)三处待复测。c928679a 按每次提交后的窗口宽度验证收起不回拉，拖过空隙仍须实缩 32 点。815561f0 补查滚动文档可见区的辅助功能控件，实测拒绝他窗按钮并仅触发本窗一次。macOS 26.7.3 的工作台、设置及 Chrome 尚未签收。

**020 续验 · 6e9f517e**　合并语音重试与歌词来源空页修复后，Mac arm64 全量 2,147 项，2,142 通过，0 失败，5 个环境条件跳过项与 edc461b6 相同。

**020 合并验收 · 2026-12-22**　edc461b6 在 Mac arm64 全量 2,145 项，2,140 通过，跳过真实全屏、跨应用拖放、签名兄弟窗口、台前调度及独立冷启动。原生开发包工作台 109/109、设置 140/140、模块生命周期 81/81，各范围有重叠。修复停靠四向选择控件越界和隔离验收缺失更新入口接线，补查 420 与 613 pt 下的辅助功能边界。未执行签名版 140→141 安装。前两次云端任务 51042246704、51045445681 未获分配运行器，不能据此判定代码结果。

**语音与 dot**　合成 v5 旧库迁移 18/18。另跑 6 组音频、12 个独立进程，首段及全文 PCM 和重新打开均通过。本机未安装中文转写模型，真实识别计分 0 组。dot 策略测试 9/9。均未操作日常账号、实录或真实上传。

**NP-020-VISUAL**　关联 NP-020-SETTINGS、NP-020-ARCHIVES。独立分支 `feature/native-workbench-020` 的 `02dcdba9` 对照确认稿 `77747a5`。macOS 27.0 原生窗口离屏对照 26 个页面及状态，另核对设置返回前后的编辑器和选区。保留 68 pt 竖排按钮板、56 pt 命中区、宽窗缩略图列与原生设置控件。52 组原生测试共 388 项，387 项通过、1 项跳过、0 项失败。跳过的跨应用真实拖放需要隔离桌面及事件投递权限。覆盖模块预览点按和待办撤销、筛选后结束多选、短窗缩略图完整显示、窄栏待办、长文本和同窗返回。可用 `NativeWorkbenchTests` 与 `NativeWorkbenchServicesTests` 复验，设置 `NEARPANE_VISUAL_V2_SAMPLE_DIR` 导出 PNG，选填 `NEARPANE_REFERENCE_MEDIA` 目录内的 0–6.png 截图和 7.png 封面。已由 `60ed7b26` 集成至 `dev/stable-020`，未发布。待复核前台材质、真实播放器和授权、跨应用拖放、系统保存面板、多屏、中文输入法与 VoiceOver 全流程。

**NP-020-SETTINGS / NP-020-TASK-FOCUS**　`bc93721f` 修复同窗返回的延迟回调覆盖新编辑器或光标。Mac 上先复现两个断言失败，修复后验证原选区恢复、换编辑器、同编辑器重新定位、连续进出设置。另一次侧栏普通模式新增待办未取得键盘焦点（TaskAdditionFocusTests），专项连续 8 轮及全量均通过。保留 P1，未证实两者同因，失败时仅记录挂载、键盘归属及草稿存在性。

**0.0.20 工作台集成回归**　macOS 27.0，原生 306 组共 2149 项，2131 通过、18 条件跳过、0 失败。另用已验工程夹具与历史签名包补验 9 项离线升级及移除恢复、1 项系统词典正文。Chromium 策略 7 项通过，本次 debug 构建和 56 项资源校验通过。6 组语音文件在 12 个独立进程写入与重开，音频逐字节一致，起音检查通过。本地中文语音模型未安装，识别效果未验。全屏空间、跨应用拖放、签名辅助窗口、真实屏幕采集、台前调度与系统窗口几何仍需独立桌面复核。

**NP-020-TASK-FOCUS · 续验**　`eaa3cf7d`。焦点请求原来只由挂载和状态更新触发。首次转移被拒后，在相同视图内没有后续触发。侧栏复用空草稿的 UUID 和常量 1，重复添加也没有新的请求。以真实 NSTextView 配合测试面板拒绝一次转移，修复前无后续输入时失败。现按请求代次检查编辑器、窗口及当前响应者，只在原上下文内补尝试一次。收到原生焦点即确认，不等待首字符。再次点加号使用新代次，仍复用同一空草稿。覆盖切到另一个编辑器、组字提交、重复添加及重开验证。旧版 35 轮专项待办均未自然复现，1 轮笔记搜索测试在同时切换全屏时超时，后续串行专项与全量通过。本轮修复后待办专项 20 轮，每轮 13 项，全通过。

**NP-020-VISUAL · 原生细化**　`483dab48`。与确认稿 `77747a5` 对照，收轻按钮板底色和边沿，统一待办行分隔线和悬停操作，按两行实际高度排截图，保留托盘顺序。调整正文行距、模块卡片、仓库数量提示和工具按钮。常规音乐板用三行左对齐歌词与轻进度条，保留长句滚动、补充文本、大字号和悬停控制。没有把样例壁纸放进产品。测试宿主不含安装包图标和原生标题栏。

**Mac 验收 · 483dab48**　原生 306 组 2151 项，2145 通过、6 条件跳过、0 失败。另验 Chromium 策略 7 项、debug 包与 56 项资源。历史签名模块使用隔离工程夹具。真实跨进程截图拖放通过，独立接收端核对内容。两扇自有窗口画面回读通过。台前调度右侧 3 次只读采样，工作台、竖排、重开共 9 组未相交，完整切应用仍待验。全屏恢复面板位于正确显示器，按钮尺寸正常，但前方存在 24 层窗口，同桌面观察到系统截屏覆盖全屏，持续等待 3 秒仍有遮挡，未签收。测试退出全屏并还原前台。签名最小化夹具完成双窗口验证，未观察到目标最小化，已自行关闭，未改变原前台。未关闭系统截屏、未修改台前调度设置或授权。

**NP-020-TASK-FOCUS · f4e46371**　首次请求被拒后切到另一扇窗口，旧重试仍调用 makeKey。修复前另一窗口失去键盘、原窗口改写响应者两项均失败。现在保留主动点击非键窗口的编辑意图，发现后续换窗或换行即放弃旧重试。另修复云端 6084071d 在已完成列表深处切回未完成时首条长正文上方裁去 24 pt。仅手动切换筛选重置列表，退出返回仍读原书签。往返用例另跑 6 次通过。真实系统输入法候选窗和跨应用焦点仍待验。

**NP-020-VISUAL · f4e46371**　复核云端 [61eb058f](https://github.com/haohongfei2001-png/nearpane/actions/runs/51030245091) 和 [6084071d](https://github.com/haohongfei2001-png/nearpane/actions/runs/51034975539)。悬停底色让竖栏及相机的实际辅助功能边框从 56 变为 58 pt，窗口已收回仍判错。将装饰限制在按键内，保留独立选中底片与原验收尺寸。Mac 隔离包实点窗口、区域两态，三键均为 56 × 56 pt。取消后再次点相机恢复默认截图，内置截图关闭时仍只切换浏览。取消复点、真实浏览器及全屏竖栏整段待验。用自建色带与本进程窗口复核 7 种板面，统一第四键闲置色、记事本与待办字号、留白和材质。隔离设置及模块流程 140 项通过，包含截图编号与标题、设置返回、模块停用和重新启用。另两次窗口被桌面系统移出可见列表，未当作通过。最终代码定向 44 项通过。云端 macOS 26 复测待回。

**实机补验 · f4e46371**　独占测试全屏内的恢复面板在 24 层窗口下，通过两轮、每轮两键的九点原生命中和有无上层窗口的逐像素核对，仅比较自有按钮区域，不保存桌面。两次 performClick 路径及清理通过，未替代物理点击或正式升级。台前调度只读几何测试通过。签名非活动最小化测试回执保留同一会话的关闭事件，miniSeen 为假，焦点保持、两窗关闭，最小化及还原未签收。

**NP-011-AVOIDANCE-JOURNAL-001**　140 在隔离目录验证超限日志、保留未知所有者、四阶段中断及重开恢复。两扇真实自建窗口在测试进程中断后，权限或日志写入受阻仍保留记录，恢复条件后退出成功。持续移动时继续保留记录。总览重排和退出升级单独跟踪。

**NP-010-LIBRARY-AVAILABILITY-001**　140 设置窗口实测全关、无清单安装失败、部分恢复、记事本恢复、再次停用。空仓库可进入模块管理，未安装截图时无截图仓库入口。

**NP-013-MODULE-RECOVERY-SWITCH-001**　140 配合 132 签名截图模块，恢复弹窗实际出现，安装后自行消失，首次操作切到记事本，之后开关截图时配置一致。另有本机原生鼠标事件单击通过。原文件板与音乐按钮组合已退出，正式签名整包、全屏与四边实点未覆盖。

**NP-011-FEEDBACK-PREVIEW-001** 的小窗口回归通过。140 在 360、600 点宽的原生表单上分别从底部预览短文和 120 行内容，首行与确认按钮可见，返回编辑后焦点和草稿保留，未发出请求。

正式版以 [139 分项实测](docs/release/0.0.18/VERIFIED.md) 为准。窗口恢复测试中清理成功只代表退出清理动作完成。该轮普通窗口几何检查失败，退出后的几何恢复未验完。分环境的权限测试不能代替同一次拒绝、重新授权和恢复。

**NP-NOTE-SEARCH-FOCUS-001**（关联 NP-NOTE-IME-COMPOSITION-001）在 140 临时签名工程包 163f456b、macOS 26.7.3 arm64 上完成[系统简体拼音验证](https://github.com/haohongfei2001-png/nearpane/actions/runs/50753677040/artifacts/17417262420)。查找首键、重开与已有查询单击焦点通过，正文组词结果与 TextEdit 对照一致，退出再启动保留全文。此系统拼音范围通过。重开查找后的辅助功能读数已另列复查，保留第三方输入法、跨窗组合态撤销及数字选词的边界。

## 4. 其他明确的状态边界

- **NP-010-NOTE-UNDO-001**　第 36 批按撤销时拼音尚未上屏。[后续已提交输入对照](https://github.com/haohongfei2001-png/nearpane/actions/runs/48832817004/artifacts/16549192293)在 macOS 26.7.2 arm64、132 工程包 `1dc6528` 打开查找，仓库→侧栏→仓库三次撤销和重做均还原预期全文，双面 15 次读回一致，重开后 1,892 字符相同。拼音组合中跨窗切换仍需独立观察。第 70 批在正式签名/公证 Stable 0.0.13（133，源码 `405fd899283e47745b845076f3f5529ff9565a0b`，公开 ZIP SHA-256 `6ef1d07ac8f8dcbb2eea01c78b57ca2f07ed328d151c51b801366abbadf1a346`，macOS 26.7.3 arm64）补得[跨仓库/侧栏撤销分组证据](https://github.com/haohongfei2001-png/nearpane/actions/runs/49076617422/artifacts/16661275923)：用程序化 CGEvent 鼠标经系统命中与候选 PID 验证后分别聚焦侧栏 `quick-notes-editor` 与仓库 `notebook-editor-document` 并实际输入两段令牌后，从侧栏撤销使双面同时回到第一段、重做使双面同时恢复第二段；另在仓库双面同步、侧栏双面同步、仅仓库单面三种输入路径中均只需一次撤销便恢复各自基线。由此把“共享撤销历史、跨表面撤销/重做与单次输入分组”在正式包上的状态提升为已确认；输入法组合态进行中切换窗口仍为待验证边界，不据此整体关闭本项。
- **NP-STAGE-MANAGER-AVOIDANCE-001：** 同侧系统缩略图实际点击与应用切换已有 10/10 证据；132 本轮台前调度开关未开启，不重开已验证范围，也不扩大为所有副屏和锚点均已覆盖。
- **NP-FEEDBACK-001：** 所有者已明确暂缓全面迁移；现有离线协议检查不等于真实网络投递与接收端端到端通过。没有真实用户反馈记录被发送。
- **第 36 批的待办新增观察：** 一次清空查询后点击新增，1.204 秒内未读到新 UUID；相邻轮次成功，但该轮缺少当时焦点和画面证据。作为待验证观察保留，不先创建新缺陷，也不推断数据丢失。

## 5. 当前候选、发行和巡检基线

本轮开发基线为 0.0.19（140），本机及云端已分项核验工程提交 d1fcc7f0，见[本轮实测](docs/release/0.0.19/DEVELOPMENT.md#native-019-d1)及[前轮云端原生复测](https://github.com/haohongfei2001-png/nearpane/actions/runs/50750038996)。前一版回退包为 0.0.18（139），产品提交 `24bb441600b13345165098d745dd059327728ec6`。历史巡检仅用于原版本回溯。Beta R4 保持独立。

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

<a id="stable-011-131-followup"></a>
- [旧章节锚点 stable-011-131-followup](ISSUE_HISTORY.md#stable-011-131-followup)

<a id="stable-011-development"></a>
- [旧章节锚点 stable-011-development](ISSUE_HISTORY.md#stable-011-development)

<a id="stable-011-product-review"></a>
- [旧章节锚点 stable-011-product-review](ISSUE_HISTORY.md#stable-011-product-review)

<a id="stable-009-usage"></a>
- [旧章节锚点 stable-009-usage](ISSUE_HISTORY.md#stable-009-usage)

<a id="stable-010-product-review"></a>
- [旧章节锚点 stable-010-product-review](ISSUE_HISTORY.md#stable-010-product-review)

<a id="stable-latest-usage"></a>
- [旧章节锚点 stable-latest-usage](ISSUE_HISTORY.md#stable-latest-usage)
