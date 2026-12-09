# 桌面交互、截图、音乐与系统融合：0.0.10 预研子报告

## 基线与证据边界

- 正式审查版本为 **Nearpane Stable 0.0.9（129）**，正式 Release 发布于 **2026-12-09 19:24:45（北京时间，UTC 11:24:45）**，源码固定为 `ef3ba8739587fe2cc17217132878a9bd9b20d6f9`。这些发行身份由主审核验后提供。
- 本分册作者负责源码、现行设计权威及 Apple 原始设计文档审查；**没有亲自操作 Mac**。主审在正式成品的 clean profile 中完成真实操作，并回传截图与原生 AX 读回；本分册明确区分主审实测、源码复核和未验证设计推演。
- 主审已确认：五模块、240 pt 宽度时按钮板高 128 pt，记事本工作板高 112 pt、正文视口高 94 pt；20×340 pt 区域截图的原生 AX 按钮 frame 为 `[1643,222,3,59]`，外格为 `[1589,220,111,63]`。实际点击图像中心后只有角落感叹号提示；对象为自建 TextEdit 测试资料，非支持网页附加目标，**传输失败本身不登记为缺陷**。
- 主审保留了[窄长截图目标](evidence/03-narrow-screenshot-target.png)、[失败反馈](evidence/04-screenshot-failure-feedback.png)与原生 AX 证据；[五模块与记事本](evidence/02-five-modules-note.png)用于界面空间对照。Browser 插件在本会话缺少来源上下文，真实网页附加未在本轮重新复核。
- 已阅读 AGENTS.md、DEVELOPMENT_STANDARD.md、PRODUCT_CONSTITUTION.md 与双板/设置/视觉权威相关内容；ISSUE_CENTER 按问题标题和相关记录查重。没有修改设计权威、产品代码、发行或 Beta。
- 以下主题是研究资料，不创建独立任务系统。`NP-010-DOMAIN-ENTRY-001` 为主审已创建的统一入口；截图命中与反馈分别归入 `NP-010-TRAY-HIT-001`、`NP-010-TRAY-FEEDBACK-001`。未实测的研究假设不冒称已确认体验缺陷。

源文件链接统一前缀：
https://github.com/haohongfei2001-png/nearpane/blob/ef3ba8739587fe2cc17217132878a9bd9b20d6f9/

## 1. NP-010-TRAY-HIT-001 — 截图比例不应同时决定交互目标大小

**模块/范围：** 截图侧栏、原生拖出和主动附加；普通与全屏共享相同视图。

**当前行为（源码确认）：** TraySurface 单元高度固定 63 pt。图像先按原比例 fitted 到单元，ThumbnailHit 原生交互视图放在 fitted 图像的 overlay 内，而不是 63 pt 网格单元内。TrayLayout.fitted 还采用 max scale=1，不放大小像素图。

**场景：** 截取窄长聊天条、终端列、论文页的一条侧边，或只截一行公式；返回侧栏点击、拖出。

**问题与影响：** 原图比例正确，但操作区域可能缩到几 pt。60×900 的原图在约 59 pt 高的内部视口下只有约 3.9 pt 宽；1200×30 的原图在约 110 pt 宽时只有约 2.8 pt 高。这是几何推算，不是实测值。空白网格区域不属于该 ThumbnailHit，用户需要精细瞄准，拖拽首次命中也变困难。图像显示保持真实比例，并不要求交互目标也小到同一比例。

**根因：** 图像呈现几何与交互几何共用同一个 frame。HitView 没有扩大的 hitTest，mouseUp 还限定本身 bounds。

**建议：** 图像继续等比完整显示，点击、拖拽、悬停准备和选中反馈挂到整格或至少平台合理的最小命中矩形；拖动预览继续使用原图比例。邻格命中区不能重叠，不引入裁切或悬停放大。

**建议优先级：** P1；高频核心附加链路，成本集中在一个共享呈现层。

**证据：**
- Sources/NearpaneTray/TraySurface.swift L39–42：列数和 63 pt 单元。
- 同文件 L131–158：fitted → image frame → ThumbnailHit overlay → 外层 cell frame。
- 同文件 L445–470、L573–599：NSView 目标、点击开始与 bounds.contains 的释放判断。
- Sources/NearpaneTray/TrayLayout.swift L17–21：等比、不放大。
- Apple HIG Accessibility：macOS 默认控件 28×28 pt、最低 20×20 pt；此为平台参考，不是硬套 iOS 的 44 pt。
  https://developer.apple.com/design/human-interface-guidelines/accessibility.md

**验证状态：已确认的交互与体验不足。** 主审在正式成品 clean profile 真实生成 20×340 pt 窄长截图，原生 AX 按钮 frame `[1643,222,3,59]`，外格 `[1589,220,111,63]`；实际图像中心点击产生后续操作，源码确认空白格不属于该 HitView。证据由主审操作取得，本分册复核。极宽截图和不同缩放比例可作为开发后回归代表样本，不必为建立问题再穷举。

**关联：** NP-TRAY-DRAG-READINESS-001（原图尚未准备）、NP-TRAY-DRAG-CRASH-001（历史拖动崩溃）分别是不同根因；不要以此替代或关闭它们。保持视觉权威的不裁切、不变形与原图传输。

## 2. NP-010-TRAY-FEEDBACK-001 — 截图失败的原因与恢复只藏在悬停帮助里

**模块/范围：** 截图附加失败、截图捕获失败、原图读失败及仓库读失败后的板面反馈。

**当前行为（源码确认）：** boardFeedback 包含真实失败说明，但 feedbackHeight 恒为 0。TraySurface 只在角落显示 10 pt 的感叹号，allowsHitTesting(false)，文本经 help 和 accessibilityHint 暴露。活动截图的失败也只显示在取消盖片上，并经 help 展示原因。

**场景：** 正在浏览网页或 Finder，一次点击未成功附加；或拖出时原图仍未准备。用户期望知道是否收到操作、是否写到草稿、下一步能做什么。

**问题与影响：** 软件内部有明确原因，不等于用户实际能看见。一个不可点击的微小标记无法自然提供恢复入口，用户可能连续重试或误判截图无响应。真实错误可以很少出现，但一旦出现就落在核心流程上。

**根因：** 为保持几何稳定和极简界面，把“无需常驻解释”推广成“错误文本也不得直接出现”。日志与内部原因充分，产品中的恢复不充分。相邻文件板却会以36pt区域显示附件反馈/错误文字（FileTrayModule.swift L491–501）；相近任务的反馈发现方式不一致，不能让用户分别学习。统一的目标应是结果与下一步可知，不必强行每个板采用相同横幅。

**建议：** 保留正常板面稳定，在当前项附近提供克制、可点击的结果标记。点击可展开一次性的简短原因及合适操作（重试、拖出、必要权限入口），不要全局弹窗、重复授权或增加正常成功路径步骤。技术上保留“已提交但未确认”与“未提交”的区别；不能把未知写入自动重放。

**建议优先级：** P1，尤其与真实网页附加研究一起完成。

**证据：**
- Sources/NearpaneTray/TrayModule.swift L228–241：boardFeedback、恒 0 高度与活动捕获说明。
- Sources/NearpaneTray/TraySurface.swift L66–76：图标、不可点击、help/AX hint。
- 同文件 L199–215：活动捕获失败提示。
- TrayModule.swift L1542–1592：具体恢复文字与诊断确实存在。
- Apple HIG Feedback 要求用户知道动作结果和下一步，信息在对象附近可知，并匹配干扰程度：
  https://developer.apple.com/design/human-interface-guidelines/feedback.md

**验证状态：已确认的交互与体验不足。** 主审在自建 TextEdit 测试资料场景点击合成窄长截图中心，真实画面只出现角落约10pt感叹号；源码证实不可点击、错误原因仅在 help/AX hint。TextEdit 并非支持网页附加目标，因此本条只记录错误呈现与恢复可达性，不把该次传输失败或未完成真实网页复核登记成附加功能缺陷。

**关联：** NP-TRAY-ATTACH-CRITICAL-001 是关键路径性能；NP-PERMISSION-GUIDANCE-001 是非主动授权。这里增加的是结果可理解与恢复可达，不重复建立同一传输失败。

## 3. 双板后“默认截图方式”与主路径脱节；统一入口增加的动作成本应重新权衡

**模块/范围：** 截图按钮、三种模式、截图设置、全屏展开。

**当前行为（源码确认）：** 领域入口只打开截图工作板，不执行默认模式。领域固定提供三个模式，menuOrder = TrayCapture.menuCases。设置仍提供“默认截图方式”，且保存该偏好。普通和全屏展开共享 EdgeSurfaceView；精简竖条仅恢复整个侧栏。旧 toggleMenu/captureFromFullscreen 仍使用 defaultCapture，但已审查的正式双板/全屏 UI 不调用这些旧入口。

**场景：** 每天多次从记事本/音乐切到窗口截图，拍完附加后回到资料阅读。以及新用户更改“默认截图方式”，期待后续按钮动作有对应变化。

**问题与影响：** 统一领域选择有其价值，但用户最频繁的创建操作从入口到开始捕获需要选择领域、再点模式；当前“默认”没有在这个主路径上体现。不能只以“符合双板规范”判定该成本合理。与此同时，不能粗暴让第一次打开历史就自动进入捕获，破坏浏览意图。

**根因：** 统一领域选择与立即创建动作曾共用相机语义；改版只调整选择行为，保留了旧设置和旧路径。

**方案比较：**

1. 保持主按钮只选择领域，去掉不产生实际效果的默认设置，给最常用模式清晰但克制的主动作权重；语义最统一，仍需两步。
2. 在相机入口上提供明确可见的主/次动作，主动作按默认模式开始捕获，次动作浏览截图；最少操作，但需要额外 hit 区，可能破坏全部按钮的平等单击规则。
3. 保持领域选择，在板上稳定提供默认捕获动作与另外两种方式；适合经常保持截图板的用户，但不能消除从其他领域切来的步骤。
建议通过真实“阅读→截图→附加→回阅读”动作计数选择，不先决定增加按钮或直接恢复旧相机格。

**建议优先级：** P2 设计决策；如果真实工作流确认为最高频摩擦，可升 P1。设置的有效性应在同一项内处理。

**证据：**

- design/DUAL-SURFACE-INTERACTION.md 当前明确第一击选择领域。
- Sources/NearpaneTray/TrayModule.swift L1044–1095。
- Sources/NearpaneUI/TrayBehaviorSettings.swift L13–17。
- Sources/NearpaneUI/DomainButtonBoard.swift L111–135 只更新领域选择；EdgeSurfaceView.swift L207–214 准备工作板、L406 传入 showsCaptureControls:true。
- Sources/NearpaneTray/TraySurface.swift L38 使用 imageSlots 排除旧相机格，L184–195 三个模式按钮传显式 action；TrayModule.swift L304、L607 固定 menuOrder，L1082–1088 执行显式动作。
- Sources/NearpaneUI/FullscreenToolPanelController.swift L382–397。
- Sources/NearpaneUI/SidebarToolRail.swift restoreControl 与 available（仅 restore）。

**验证状态：** 源码主路径确认；需实际设置窗口→区域，重开领域，观察起始模式/按钮顺序/动作是否变化；记录两种日常流程的动作数。不是声称“任何代码路径都不再读取 defaultCapture”。

**关联：** NP-DUAL-SURFACE-001；这是对已通过实现的设计反思，需后续明确修订双板细则，不能本轮擅改权威。

## 4. NP-010-DOMAIN-ENTRY-001 — 五模块的直达性、按钮面积与常用配置应一起重审

**模块/范围：** 按钮板、常用配置、更多覆盖层、各工作板的内容空间；普通和全屏共享布局。

**当前行为（源码与主审实测）：** 按钮格56×56 pt、间距4、外边距6；左右最多3列。五个常用模块同时启用，因四常用上限，其中一个进入更多。240 pt宽度的四常用加更多共5格，按钮板实际高128 pt，而同场景记事本板仅112 pt、正文视口94 pt。点击第五个图钉会替换最后一个常用，悬停帮助说明这一副作用，但普通图钉和AX标签只表达加入。当前非置顶领域选中后会增加临时按钮，这是既有修复，不应抹掉。

**真实场景：** 用户频繁在截图、文件、音乐、记事本、待办间切换；希望把当前隐藏模块放到常用，而不是多走一次更多；在小屏上开着侧栏阅读和输入。

**问题与影响：** 现有空间足以在相同行数容纳五个直达入口，却把其中一格用于更多，用户为了进入第五个常用任务多走一次。加入第五个又会隐式移走另一个入口。导航面积128 pt已大于正文视口94 pt，抽象选择器比实际任务内容占用更多高度。问题不是是否遵循现行四常用规定，而是这一规定在当前五模块和真实几何下是否仍有产品价值。

**根因：** 固定四常用、固定56pt格与替换策略分开制定，未共同以实际模块数量、可用行列、内容面积和工作流校准。

**双候选比较（建议，未修改设计权威）：**
1. **五直达，保持现有图文按钮。** 在当前五模块组合中直接显示五个模块，布局仍为3列×2行、高128 pt，移除没有额外模块可发现时的更多入口；新增其他模块后再按实际容量显示更多。比现状多暴露一个业务入口而不增加一行或总高度。需重新考虑“四个常用”具体细则，本轮用户已允许提出此类修订建议。
2. **五直达，紧凑图文按钮。** 保留图标和可读名称，做44–48pt格的原型对照，仍保留充足的鼠标目标，不机械退回纯图标。两行的理论高度为104–112pt，具体尺寸需实际观察后决定。比较原布局、五直达同面积、紧凑图文三张同场景图，确保正文增益和点选准确率同时提高。
对仍需容量限制的配置，优先显式安排常用位或提供就地替换结果与撤销，不用阻断确认解决。调整不要求复制一套模块排序，更不需要侧栏编辑模式。

**建议优先级：P1 候选。** 本轮已确认入口额外步骤及导航/内容面积关系，具体紧凑尺寸仍为设计方案；可先实现不增面积的五直达，再依据原型选择紧凑程度。

**证据：** 主审正式成品 clean profile 的128/112/94 pt读回及[真实画面](evidence/02-five-modules-note.png)；Sources/NearpaneCore/DualSurface.swift L55–60、L105–125；DomainButtonBoard.swift L56–68、L74–90、L165–179；ModuleManagementView.swift L125–141；HostSession.swift L198–205；WorkbenchVisualPolicy.swift widthRange/heightRange。

**验证状态：** 当前几何和四常用机制已确认；第五个图钉的具体替换对象应以主审操作记录/源码结合标记，不自行补造操作。五直达不增加行高是当前共享布局的确定推演，紧凑按钮的视觉与操作收益待对照。

**关联：** 由主审已建 NP-010-DOMAIN-ENTRY-001 统一管理，不另外再建“56pt过大”“只能四常用”“第五个顶掉末项”三条任务。NP-DUAL-SURFACE-OVERFLOW-STATE-001、NP-DUAL-SURFACE-LABEL-CONTRAST-001既有修复保留，不重复报告旧缺陷。普通设置左右宽度下限220pt，不把168pt算法样本冒称可配置默认。

## 5. “手动选择过”不等于“正在使用”；自动呈现的控制权应再明确

**模块/范围：** 文件到达、音乐开始播放、当前域交互和更多覆盖层。

**当前行为（源码确认）：** DualSurfaceSelection 用一个 manuallySelected 布尔决定自动事件是否可替换领域。手动按钮选择令其 true，关闭清 false；自动打开令 false。同一自动打开内容上的拖拽、附加、音乐进度/菜单等动作在本审查路径中没有把状态改为手动。音乐进入呈现状态触发自动显示；文件 importedFilesRevision 改变触发自动显示。手动选择状态没有基于自然使用结束的恢复条件。

**场景：** 文件自动打开后用户正准备拖出，音乐开始播放；或音乐自动出现后用户打开歌曲菜单/拖进度，再有下载到达。另一端是很早之前手动打开过某域，从此所有后来文件到达都无法呈现。

**问题与影响：** “按钮的选择来源”是工程易保存的状态，但并不等同于实际用户意图。可能出现内容交互仍被后台到达打断，也可能出现用户已结束使用后自动行为永远不生效。这里只确立状态模型的局限，不宣称已发生操作丢失。

**根因：** 选择来源被用于持久的全局使用资格，业务互动信号尚未进入统一呈现决策。

**建议方向：** 优先选择简单可解释的规则：后台事件只更新对应按钮状态，只有工作板未打开时自动展示；用户主动发起的截图/导入可以直达对应结果。另一方案是内容区真实开始拖拽、编辑、播放控制时明确采用当前领域，但不要为阅读推测增加复杂计时/焦点锁或无期限保护。两方案需比较实际体验，保留单工作板原则。

**建议优先级：** P1 研究候选；复现发生后才定为已确认交互缺陷。
**证据：** Sources/NearpaneCore/DualSurface.swift L16–49；DomainButtonBoard.swift L124–135；EdgeSurfaceView.swift L219–236；EmbeddedModules.swift L351–358；HostLyrics.swift L119–138。
**验证状态：** 源码机制确认、实际打断待验。现有测试“保护手动按钮选择”不覆盖自动呈现后直接使用内容。最小场景是由真实新播放会话自动呈现音乐，不点击领域按钮，直接开始内容操作，再让1个新下载进入文件观察器。暂停保留会话通常height仍为正，单纯继续播放未必再发自动事件。外层侧栏接收拖入会主动采用文件领域（EdgeSurfaceView L64–69），而文件板自身与仓库的内层onDrop只调用module.importDroppedFiles（FileTrayModule.swift L512、L666）；须按实际命中层记录，不能将所有拖入统称为同一路径。
**关联：** NP-DUAL-SURFACE-001、NP-FILE-AUTO-IMPORT-001；若已有自动呈现条目则追加场景，不另建重复状态机项目。任何修改均属于后续设计评审。

## 6. 音乐完整歌词是内容使用，却沿设置导航组织

**模块/范围：** 音乐侧栏、唯一主窗口、完整歌词、来源/校准和设置导航。

**当前行为（源码确认）：** FullLyrics 作为 `.lyrics` 页的 detail，其 section 属于 settings；“完整歌词”入口在 HostLyricsSettings 的“当前歌曲”段，和来源、时间校准、版本与导入相邻。记事本/待办的模块行则直接打开仓库，其余模块行主要去设置。

**场景：** 听歌时持续读完整歌词或复制内容，打开主窗口仍处于设置导航；从模块页点击不同模块进入的职责也不一致。

**问题与影响：** 主窗口有持续使用价值，但现有入口可能把内容阅读组织成配置动作，增加“应去仓库还是设置”的判断。单一主窗口是正确的，主要问题是内容目的与导航层级的映射。

**建议：** 和父任务的“主窗口内容优先”主题合并研究。完整歌词可作为音乐内容视图，来源/校准属于其上下文操作，持久播放器偏好仍在设置；不为音乐强造一个空历史仓库、不增加独立歌词窗口。

**建议优先级：** P2 优化机会。
**证据：** MainWindowNavigation.swift L27–37、L258–273；HostLyrics.swift L332–365；SettingsView.swift L127–140、L173–180。
**验证状态：** 导航映射源码确认，用户实际迷失程度需主任务观察。
**关联：** NP-LYRICS-FULL-WINDOW-001、NP-LYRICS-ROW-HIT-001 的正确性修复继续保留；不要把已经修好的点击命中再重复登记。

## 不应根据本次源码阅读新增的“问题”

1. 不能看到 3 秒 fallback 轮询就直接认定能耗异常。PublicBoundaryAvoidance 的 AX 通知已覆盖正常事件、异步 worker 移出了主线程，3 秒 fallback 是对缺通知应用的恢复；应以含宿主/辅助进程的真实采样决定进一步优化。
2. 不把自动化测试压力中约 20%–30% CPU 等同于日常空闲成本；ISSUE_CENTER 的该段持续扩充合成内容，且旧候选证据不能外推当前 SHA。
3. 不把 Stable 缺少 R4、语音或副屏 Spaces 当成漏功能，不干预 Beta 路线。
4. 不要求音乐封面常驻、额外悬停放大层、侧栏搜索和说明性记事本占位，已有用户裁决仍需尊重。
5. 不因复杂原生拖动生命周期就要求整层重写：先证明具体缺陷；正在持有的原图与原生 source 延寿是有真实必要性的保障。
6. 旧音乐空白工作板和选中按钮低对比已有明确修复/证据，不重新当作当前确认缺陷。当前 HostLyricsIdleCard 已为无歌曲/授权提供状态和动作；正确签名模块运行与 ad-hoc 包模块验签失败必须区分。

## 建议的候选依赖关系

- 先以现版本同一成品完成关键工作流：截图/文件附加、普通/全屏返回、长记事本/任务状态。
- **小改动高收益组：** 截图交互目标面积、失败恢复可达性，可各自独立开发；不需先重构产品架构。
- **统一产品决策组：** 截图快捷创建与默认设置、自动呈现控制权、按钮板密度，先比较2个具体方案，再一次性修订对应双板细则。避免三个局部补丁各自改变同一按钮语义。
- **主窗口内容组：** 由父任务内容/仓库审查统一提出音乐内容与仓库入口的映射，不另起音乐主窗口。
- **统一领域入口组：** NP-010-DOMAIN-ENTRY-001合并直达数量、按钮面积与常用配置，先比较五直达同面积和紧凑图文方案，必要时提出修改“四常用”细则；保持独立模块身份。

本次最重要的独立判断是：目前实现已经在修复大量局部正确性问题；0.0.10 的价值不应只是再增加更多状态保护。应该把“当前工作内容能否被直接看到、直接操作、自然恢复”作为共同设计目标。工具导航、内部状态和配置都应服务这个目标。

## 附：主审原生复核的最小路线与源码定位

本节是依据正式 129 源码提供给主审的操作索引，不表示本分册作者实际操作过 Mac。下列预期仍须以主审真实画面与 AX 读取为准。

| 目的 | 真实入口或 AX 标识 | 源码依据与应记录的状态 |
|---|---|---|
| 普通桌面最小化 | 菜单栏 Nearpane，AX label 为 Nearpane；菜单“侧栏最小化”无自定义 AXid | NearpaneApp.swift L1131–1169；应变成 44×82 pt 竖轨，保留恢复入口 |
| 最小化后临时展开 | `nearpane-open-panel`，标签“展开 Nearpane” | SidebarToolRail.swift L73–83；EdgeWindowController.swift L536–576；这是暂时展开当前板，持久最小化偏好仍可保持 |
| 临时展开后收起 | `nearpane-close-panel`，标签“收起 Nearpane” | EdgeWindowController.swift L558–574；检查原选中模块、草稿和滚动状态是否保留 |
| 取消持久最小化 | 状态菜单“恢复侧栏” | NearpaneApp.swift L1166–1169、L1349；不要用临时展开的状态替代偏好恢复 |
| 切到顶部再回右侧 | `main-nav-settings` → `settings-nav-displays` → `sidebar-position` 的“上方”/“右侧” | SettingsView.swift L115–140、L236–240；DisplayPlacementSettings.swift L47–58。分段本身没有单独 AXid，以真实标题定位；检查内容面积、模式/正文完整度与恢复状态 |
| TextEdit 真实全屏 | 在 TextEdit 自身原生菜单或绿色窗口按钮进入，再观察 Nearpane | 外部应用 AXid 不能由 Nearpane 源码推定。进入后预期 `np.fullscreen.rail`；点击 `nearpane-open-panel` 后为 `np.fullscreen.workspace`；`np.fullscreen.close` 收起。依据 FullscreenToolPanelController.swift L382–423。退出全屏后回查原模块和内容状态 |
| 默认截图方式语义 | `main-nav-settings` → `main-module-nav-com.holdsnow.nearpane.riftlet` → `settings-tray-mode` | 改“窗口”为“区域”，回截图领域。正式主路径仍提供 `tray-capture-mode-window`、`tray-capture-mode-region`、`tray-capture-mode-fullScreen`，每个按钮执行自己的显式模式。记录设置有无可观察效果，不能把合法二级模式选择记成功能故障 |

本轮截图命中和失败恢复可达性均按 P1 处理；性能仍缺少足以外推长期能耗、响应退化或泄漏的连续证据，短采样仅记录工况与读数。

## 补充：音乐权限显示矛盾的证据边界

**主审实机回传：** 129 音乐板需要自动化访问，主动点“允许访问”后显示“播放器访问未获允许……系统设置……自动化”；音乐设置仍显示尚未允许，统一权限页显示系统未允许。系统设置的 Nearpane.app 展开后，音乐.app 开关 AX value 为 1，且此前已开启，主审没有更改此开关或 TCC。被测 129 从临时目录启动，使用 CFFIXED_USER_HOME 隔离用户数据；日常 127 同时运行。此处记录的是两处系统状态表面的矛盾，不据此新增已确认产品缺陷。

### 探测与助手的实际调用关系

- 音乐板按钮 `nearpane-lyrics-authorize-player` 进入 `LyricAppModel.requestPlayerAuthorization`（LyricAppModel.swift L309–320），经 `PlaybackController.authorize`（PlaybackController.swift L113）和 `AppleEventClient.authorize`（NativePlayers.swift L26–35），在宿主进程调用 `LTPAuthorizePlayer`。
- `CPlayerBridge.m` L45–51 每次查找正在运行的 `com.apple.Music`，以当前 Music PID 构造 Apple Event 目标，直接调用 `AEDeterminePermissionToAutomateTarget(..., true)`。返回 -1743 才会生成上述“播放器访问未获允许”文案（LyricAppModel.swift L323–332）。它不是由无歌词、暂停、媒体助手断开或播放观察结果推断出来的消息。
- 统一权限页是另一条宿主内直接探测路径，以 Music bundle identifier 为目标调用同一个 API，prompt 为 false；noErr、-1743、尚未请求、目标未运行分别映射（ProductPermissions.swift L359–380）。激活 Nearpane 或其他应用会安排重新读取（L116–133）；状态真正变为 granted 后，会触发音乐 reconnect（EmbeddedModules.swift L146–154）。
- MediaRemote 确实存在独立助手链：`BoundedProcess` → `/usr/bin/perl` → `mediaremote-adapter.pl` → `MediaRemoteAdapter.framework`（MediaRemoteClient.swift L22–30）。子进程只继承受限 PATH/LANG（BoundedProcess.swift L29–35），但这一链不执行上述 Music 自动化授权。`NearpaneAutomation` 入口仅支持 profile/workrect（NearpaneAutomation.c L20–24），也不承接音乐授权。

### 对三个可能原因的判断

| 方向 | 当前可确认的边界 |
|---|---|
| 启动 shell / TCC 责任身份 | 仓库只能证明授权调用发生在宿主，不能确定此次系统给实际 PID 的授权责任身份。临时目录、直接启动以及相同名称的两个应用并存，应作为身份对应关系的待核对条件；不能直接断言 shell 是根因。隔离产品数据也不构成系统权限已经独立隔离的证据。 |
| 127 与 129 两实例 | 两者使用同名应用和相同 bundle identifier，单看系统设置中的 Nearpane.app 文本不足以证明其许可对应此次调用进程。另一方面，音乐 lease 冲突会显示“歌词正在另一个 HOLDSNOW 窗口中显示”，而授权函数须 ownsSession 才能执行；一次新的 -1743 不符合单纯 lease 阻塞的表现。TileSessionLease 的默认路径来自用户 Application Support（TileSessionLease.swift L9–12、L31–35），需按实际隔离目录判断是否共享。 |
| 播放观察或授权缓存 | 原生授权 API 每次重新调用，不通过 ScriptingBridge 的 entries 缓存。后台播放观察遭拒后最多按 15 秒间隔再查（PlaybackController.swift L320–334）；这能解释短暂旧状态，不能单独解释新授权动作仍得到 -1743。统一页独立直接探测也应排除仅一个音乐画面没刷新的解释。 |

### 最小正常复核与保留的证据

保持 Music 运行；从系统设置切回明确属于 129 PID 的统一权限页，等待正常状态读取；再到音乐板点一次“允许访问”并记录新的结果。不要为完成本轮修改 TCC、反复切系统开关或终止日常 127。拒绝态的“重新连接”按钮在当前设置 UI 中不显示，不能要求主审找一个该状态下不存在的按钮（HostLyrics.swift L318–331）。若按正常路径仍相同，保留为环境/系统身份归因未决，不伪装成权限通过，也不据此降级音乐本身的产品能力。

必要证据为：发生时间；被测 129 的 PID、实际可执行位置、启动方式、签名身份与 designated requirement；日常 127 是否同时运行；Music PID；129 统一权限页、点击后的音乐提示、系统设置 Nearpane→Music 已勾选三处截图及其先后顺序。源码 Info.plist 具有 Music 自动化用途说明，entitlements 包含 apple-events 权利；这只证明源码声明齐全，成品签名内容仍须以主审读回为准。

### 后续有限启动核查

主审完成本轮原生体验后，经被测 129 自身菜单退出，PID 8215 正常结束并释放资料锁；随后以 LaunchServices 对确切成品路径执行正常 `open -n -a`，同时传入同一隔离 CFFIXED_USER_HOME。命令返回 0，但 10 秒内没有观察到新的 129 Host，只剩原日常 127。该次操作**没有完成成功的原生 UI 重启**，不计为音乐权限经过正常启动方式重新验证。

正式打包代码给这个边界提供了具体依据：`scripts/public-release.py` L32 的 HOST_ID 为 `com.holdsnow.nearpane.alpha`，L655–658 明确向成品 Info.plist 写入 `LSMultipleInstancesProhibited=True`；`scripts/build-candidate.sh` L102 也写入同一键。因此不能根据基础 Resources/Info.plist 没有此键，就判断正式成品没有单实例约束。[Apple 的说明](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPMultipleUsers/Concepts/FastUserSwitching.html)将该键的限制同时覆盖同一登录会话内的第二实例与其他登录会话。

这与日常同身份 127 仍运行时未出现新的 129 相容，但本轮没有 LaunchServices 内部返回证据，不能确定命令返回 0 后究竟被抑制、转发还是另有启动失败。`NearpaneApp.swift` L459–489 的 open/reopen delegate 只请求本进程主窗口，未见主动找127并复用的产品代码；真实资料写锁则是具体目录的 `writer.lock`（ProfileGeneration.swift L11–21），失败会显示资料独占错误再终止启动（NearpaneApp.swift L734–749）。旧进程已退出并释放锁的情况下，没有证据把这次未启动归给残留锁。到此停止扩展环境排查，保留已完成约31分钟的正式129原生体验事实，不修改成品、签名或单实例键以求重启成功。

