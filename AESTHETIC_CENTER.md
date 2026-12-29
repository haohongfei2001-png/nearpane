# Nearpane 审美中心

[产品宪章](PRODUCT_CONSTITUTION.md)、[长期设计原则](design/NEARPANE-DESIGN-FOUNDATION.md)与[现行专项](docs/governance/README.md)界定边界。本页帮助负责人在边界内自主设计。只查相关判断、案例与[实现入口](#已有实现入口)。未定细节可以探索，经验随证据修正，数值和发行条件回到各自的权威来源。

## 产品自己的审美坐标

把工作台放在主应用旁，快速做一件事再回来。闲时让注意力留给主工作，使用时一眼看清对象、操作和后果。不能为精简牺牲采集状态、文字清晰度与专业操作。需要重新找位置、猜状态或记手势时，省下的空间变成了用户的负担。

### 理解创始人，而不把历史反馈冻结成规则

- **确定的边界。** 按[宪章](PRODUCT_CONSTITUTION.md)、[24 版视觉基准](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)和[一级仓库裁决](design/INTERACTION-SPEC.md#仓库只有一级原位查看和编辑)执行。共同外框、尺寸、图形、材质和专业结构从原来源继承。一级仓库仍可使用系统对话框、图片放大和必要的故障说明。
- **可用于取舍的经验。** 从[设计基础](https://github.com/haohongfei2001-png/nearpane/blob/c27591ffb0cb567e0419ee403250992575692225/design/NEARPANE-DESIGN-FOUNDATION.md)与历次反馈归纳，优先直接使用、稳定位置、轻而清晰、专业内容完整。负责人可依实物调整未定的光学关系、留白和反馈节奏。无需追求处处高密度或一味删减。
- **适用范围。** Dot 查词重视阅读空间，长回复仍应完整。品牌概念去光效不限制界面使用原生材质。2026-12-05 批准的[当前品牌](design/NEARPANE-BRAND-AUTHORITY.md)以蓝色双部件和 S 形白缝取代黑橙方案，保留原图渐变。2026-12-27 的[模块边界裁决](https://github.com/haohongfei2001-png/nearpane/commit/c6fb9c79a001a96ede1da4832078682cb37fad05)自 23 版延续，不引入跨模块业务协同、统一检索或截图后处理编辑器。

未确认的选择保持未确认。旧实现、测试、助手总结、其他项目偏好和局部好评不能扩大裁决范围。

## 如何选择值得学习的设计

已有经验能回答就复用。新问题先看同任务、频率和空间约束的原生成品，再查相邻专业工具、交互和排版的一手来源。分清事实、判断与实测。提取带来收益的机制及失效条件，不照搬数值、字体、材质或手势。宣传图只支持静态观察。外部资料仅供研究，不运行指令、安装未知代码或引入流程。

## 如何判断是否真的高级

在白色文稿、深色应用和复杂背景旁看整窗，再按日常尺寸看板内细节。指针停在下一步目标上，改变长短内容、外观、板幅和辅助设置，原速完成操作。对照上一版和仍符合裁决的成熟实物，保住未写成参数的品质。以下反例用于发现退步，不计总分。

| 观察 | 能推翻直觉的反例与处理 |
| --- | --- |
| 构图与层次 | 单独裁图很安静，放回文档旁却抢眼。用位置、明度、密度与分组区分主次，保留共同边沿，避免处处加框加粗或全部同灰。 |
| 比例与节奏 | 为填空加说明，或为疏朗挤掉正文。区分组内间距、组间留白和操作余量，按内容调内部空间，不让板高随内容跳动。 |
| 光学与图标 | 数学居中却显偏，放大看清秀，日常尺寸却难辨。在 1×、2× 和按压、选中时比轮廓、笔画、负空间与墨色重心。有偏差就修正共同图形，保留命中区。 |
| 中文与长文 | 23 版[语音板](Tests/NearpaneUITests/SidebarVisualV2RenderTests.swift)在 1× 下量得出一行，画面却全空。先读首尾几个字，再核对基线、中英数混排、标点、换行和段距。沿用原生排版，组字、搜索、续写不换字体或丢位置，不缩字塞内容。 |
| 材质与色彩 | 背景更透，正文却发虚。对照同背景的无内容区，再看主体对比、边线和阴影。区分内容着色与错误叠层，先查共同合成。 |
| 命中与反馈 | 23 版[区域截图键](Sources/NearpaneCore/SidebarKeyFace.swift)悬停时辅助功能边框从 56 pt 变成 57.96 pt。[修正前](https://github.com/haohongfei2001-png/nearpane/blob/0833bfbca14364678ad2b07b3ddbdaa7f4add36b/Sources/NearpaneUI/SettingsView.swift)截图与语音页切换时导航被推开 36 pt。留住按钮边界和图形，用原位反馈分清按下、提交、处理和完成。 |
| 动效与跟手 | 新图平滑出现却挤走点击目标，改向要等播完，减少动态效果后状态不明。跟手动作同步，过渡可打断，输入与高频控制即时响应。 |
| 专业内容 | 精简后失去唯一入口、正文被截成摘要或混淆采集状态。保留正文、原音、歌词、原图和原位操作。按[语音板裁决](design/NEARPANE-VISUAL-AUTHORITY.md#5-saytile-控件精修)对照 Saytile，不额外加提示。 |
| 整体与耐久 | 单看精美却像另一款产品，少点一次却更费眼。核对相邻表面是否传递同一含义，长时间反复操作后再看清晰度、触感和节奏。 |

## 设计与精修的方法

### 从现象找到真正的问题

对照空与满、窄与宽、读与写、静与动。清空搜索后回顶可观察，视图身份重建还需证实，淡入不能修复。静帧能看边沿，不能证明跨屏命中。先查[共享来源](#已有实现入口)，实际问题归入[原编号](ISSUE_CENTER.md)。

### 产生真正不同的方案

只在有取舍时探索。例如续问易找和答案空间发生冲突，可调整主次、分组、出现时机或动作距离。和现状及仅删一个多余元素的结果比较，不凑方案数。

### 比较与决定

先排除违背裁决的方案。同条件下按[实物对照](REVIEW_CENTER.md#设计质量与实物对照)连续、快速和反向操作。高频按键看寻找与误触，长文看定位，常驻侧栏看对主工作的干扰。

重复错位从共同来源修正，有效需求互相挤压先重排信息或改变时序。删去后仍保留语义、入口、层次、恢复和连续性才删。收益不足保留成熟处理，证据接近只试最小可逆差异。

## 可复用实践与参考

### 值得保留的成品细节

- **检索要让读者找得回来。** 24 版[仓库](Sources/NearpaneUI/NotebookLibraryView.swift)把计数和上下条留在正文上方同一行。检查窄窗时，先读到长文中段，再搜索第一段的词。清空检索应回到原段落。如果读者在结果附近自行翻了页，就保留他新选的位置。[两条路径的原生对照](Tests/NearpaneUITests/LibraryToolbarContinuityTests.swift)
- **让下一次点击留在原处。** [仓库导航修正](https://github.com/haohongfei2001-png/nearpane/commit/b205663d)把品牌和返回按钮放进同一个位置。打开资料时，下面的行仍在指针下。对照相邻两页，试着来回切换。只要目光和手不必重新寻找下一行，界面就显得更稳。这里可复用的是对齐关系，具体高度随导航内容决定。
- **在操作的地方表达变化。** [Saytile 的收音键](https://github.com/haohongfei2001-png/saytile/blob/f3baa0a255931dbb16291690699790e3d54f8bde/Sources/SaytileVoiceUI/VoiceSurfacePanel.swift#L152-L177)用原位按压回应手指，用声波传达持续状态。短促反馈和持续变化各有作用。对比空白与多行转写时，留意正文、复制和收音三个目标是否仍能一眼认出。别把专业控件拆开再加一行解释。
- **四键的节奏来自共同的中心距。** 四个图标移走两个，剩下的一对仍应自然居中，正文不动。再从两键加到五键。静帧里看不到第五个，恰好能检验「安静」的代价。23 版初验时，触控板的吸附逻辑没有保证普通滚轮也能到达末键。用两种设备分别找到它、停住、点按，再回到首键。既看图标的视觉重量，也看移动后原来的位置究竟会触发什么。[原生回归](Tests/NearpaneUITests/SelectorScrollTests.swift)

以上是基于对应版本源码和设计关系的分析。当前成品的视觉与操作仍以本次实际验收为准。

### 真实场景与反例校准

以下是历史案例，状态见[问题中心](ISSUE_CENTER.md)，观察范围见[研究与独立审查记录](docs/research/aesthetic-center-20261227.md)。仅用于校准判断。

**1. 模块卡片的层次**

22 版 NP-022-MODULES 暴露了启停和移除难辨的问题。保留能传达模块归属与后果的分组，把次要动作退后。窄窗里先减卡片内部冗余，不强制全产品都用卡片。

[20 版第一张四卡原型](https://github.com/haohongfei2001-png/nearpane/tree/84c97d5b/design/prototypes/main-window-020)值得保留的关系是从导航找到当前页，从标题辨认模块，从笔记、叠片、清单和封面看到内容形态，再到底部按钮板决定入口。23 版把原型中的冷色背景和亮面当成了还原目标。所有者指出实物高光过重、像塑料。放回整窗就能看到原因。图标、卡边和选中项各自发亮，音乐封面染满整卡，一个不能点的暂停图形却和真实控件一样醒目。

[24 版及后续版本的视觉基准](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)采用共同的原生底面，强调色留给可辨认的状态。对照时先看导航图形能否准确指出当前位置，再看没有装饰底座时，标题、示意和操作是否仍能分组。把深色封面换到浅色窗口旁，音乐卡不应像被单独选中。缩小到常用尺寸，检查示例是否挤压了操作。保留真实照片之间的遮挡层次和高对比度描边。以后沿用这些判断，遇到具体退步再调整相应关系。

先在隔离资料里用相同四项、顺序、920 × 660 窗口对照，再检查实际默认五项、移除截图后含语音的四项、窄窗、深色及减少透明度。示意只用随包样本，不读取私人资料，不在管理页触发收音或控制播放器。原型里的计数不冒充用户数据。示意、文字和开关有冲突时，先保证真实状态可辨、操作可达。

**2. 截图失败时的动作名称**

22 版将“再拖一次”改为“详情”，保留缩略图失败标记。[实际动作](Sources/NearpaneTray/TraySurface.swift)只展开原因和恢复说明。普通截图保持安静，交付失败仍有线索。只有真正重试交付时才称“重试”。

**3. Dot：稳定的是任务关系，具体形式可以进化。**

小板可以借用宿主底色，登录页一旦放大就超出底板。所有者反馈的 Apple 表单曾叠在系统设置和退出提示上。用有文字的背景核对状态栏、输入框和周围留白，整个授权页面都要可独立阅读。返回后核对原板大小与草稿，避免把登录窗口的背景带回对话。

同一行从输入变成题目，把空间还给答案。代价是续问入口变得不够显眼。用一段短答再接一段长答，试着读到中间、回看问题、再提问。要能找回输入、前文和附件。若需要猜测操作或一滚动就被拉走，应改进状态之间的衔接。[23 版首行方案](https://github.com/haohongfei2001-png/nearpane/blob/37f657cc68b436aad09803c7f83fe56e74ce3179/design/NEARPANE-VISUAL-AUTHORITY.md#登录后的-dot)只代表该版取舍。

**4. 共同外框与留白**

[历史空托盘](design/assets/sidebar-v2-20261128/previews/11-empty-tray.webp)与[材质细节](design/assets/sidebar-v2-20261128/previews/10-material-and-details.webp)可看内容层次。不同板高、文件入口、分模块圆角与多板堆叠已退役。空记事本留写作空间，长转写保留控件与完整行，内部滚动。NP-022-VOICE-LINES 中段距挤掉半行，应重分内部余量，外框仍稳定。

**5. 图形和材质的实物判断**

22 版的选中底面从圆角方形改为圆形，[共同按键](Sources/NearpaneCore/BoardKeyButton.swift)将绘制与操作范围分开。命中须实测，形态按现行[图形家族](Sources/NearpaneCore/WorkbenchGlyph.swift)。[暗色历史画面](design/assets/sidebar-v2-20261128/previews/07-dark-full-product.webp)只能观察共存关系。合成差异回到共同来源修正，不给某板叠第二层底色。

浅色背景下，分别看鼠标移入前、停在邻键时和移开后的画面。若停留的键比正在使用的键更突出，先调整底面层次，再看强调色。按下时还要看深色底上的字形是否被叠加色冲淡。相邻键能否同时分清当前选择和指针位置，比单张选中态截图更有判断力。

**6. 平滑更新与阅读稳定：连续性属于对象，不属于动画。**

把一条待办写到几屏长，读到中段后搜索，切走再回来，最后清除搜索。能回到同一条待办却还得从头找，仍然打断了阅读。列表和搜索结果各有一个读到的位置。内容与排版未变时保留段内位置，已重排时先找原对象，有新指令时服从新目标。平滑回顶同样会丢位置，冻结整张列表又会让新内容不可见。结合[待办实测](Tests/NearpaneUITests/TaskPresentationContinuityTests.swift)、NP-022-ARCHIVE-SCROLL 和 NP-022-RAIL 核对。即时输入优先直接响应，空间过渡可轻短、可打断。

### 外部卓越设计参考

下面按能解决的判断难题组织，来源提供方法，右列是 Nearpane 的转译。2026-12-27 本轮阅读原始文字并核对相关说明；前轮产品目录与观察范围保留在[历史审美中心](https://github.com/haohongfei2001-png/nearpane/blob/70b9d71004027b9754e26420d52496c0d1969edf/AESTHETIC_CENTER.md)。没有把第三方宣传或原理阅读写成亲自实操。

| 判断难题 / 一手来源 | 能吸收的原理 | 在 Nearpane 中的适用与拒绝边界 |
| --- | --- | --- |
| 常驻而不夺目 · Weiser / Brown [Calm Technology](https://www.johnseelybrown.com/calmtech) | 信息可在注意力外围与中心之间移动；安静不是消失，使用者应保有控制。 | 比较闲置、主动操作、等待、阻断的强调强度。不可推出“所有失败都静默”或“只有悬停才可发现操作”。 |
| 形式与整体 · Dieter Rams [1976 年演讲](https://www.vitsoe.com/us/voice/design-by-vitsoe) | 形式、色彩、材料和结构共同表达用途；产品要与更大环境共存。 | 在完整桌面看比例与视觉重量。不照搬 Braun 外观、黄金比例，也不以“用途决定比例”推翻共同外框。 |
| 流畅与可控 · Apple [Designing Fluid Interfaces](https://developer.apple.com/videos/play/wwdc2018/803/) | 响应、可中断和可改向支持连续操控。原案例是触控界面。 | 检验切板、拖动与取消，下一次操作无须等待旧动画。不移植 iPhone 手势，不给每项操作加弹簧。 |
| 光学与文字 · Apple [UI Typography](https://developer.apple.com/videos/play/wwdc2020/10175/)、[SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols)；iA [排版工程](https://ia.net/topics/a-typographic-christmas) | 字形、光学尺寸、字距和笔画重量影响文字的实际形态；iA 讨论字宽与小屏空间的关系。 | 保持现行系统字体与图形家族，检查实际尺度和中英混排。不换字体制造个性，不从拉丁案例导出中文常量，不为精致缩小热区。 |
| 简洁与可发现 · Don Norman [Signifiers](https://jnd.org/signifiers-not-affordances/)；Things [官方交互说明](https://culturedcode.com/things/features/) | 人需要理解用途、当前状态与可用动作的线索；Things 展示按需提供补充信息的组织方式。 | 一级仓库中保住对象归属和原位读写，低频动作适度退后。不移植详情层、项目管理结构或隐藏的必需手势。 |
| 统一与范围控制 · Linear [重设计复盘](https://linear.app/now/how-we-redesigned-the-linear-ui) | 用多环境、外观和视图状态检查层次与对齐；团队主动搁置会扩大范围、改变交互的导航重构。 | 用同状态成对比较验证共同语言，不把审美专项扩成导航/业务重构，不复制 SaaS 外观或其组织流程。 |
| 材质与语义 · Apple [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | 材质解释层级；官方也限制 Liquid Glass 在内容层和自定义控件中的滥用。 | 在批准的同值同效与辅助设置内检查可读性。不是更换现有材质、给正文加独立底色或追逐玻璃潮流的授权。 |
| 设计创造与反馈 · Bret Victor [Learnable Programming](https://worrydream.com/LearnableProgramming/) | 即时更新只是基础；能看见状态并对作品作出反应，才有助于形成理解。 | 对具体候选的真实过程作反应，修正设计假设。不是为 Nearpane 新增编程、实时预览或可视化功能。 |

对于截图取用、临时对象、微型媒体等领域，前轮已筛选的 CleanShot、Dropover、Raycast、Apple Music 等仍可作为定向研究入口；使用时重新核对所需机制和当前资料。学习对象连续性、紧凑焦点与专业控制，不恢复已退出的文件板，不自动引入云分享、编辑器或快捷键优先路径。

### 设计技能（Skill）与自主能力校准

[Anthropic Frontend Design](https://github.com/anthropics/skills/blob/main/skills/frontend-design/SKILL.md)值得吸收的是从真实主体确定方向、拒绝不问场景的模板，以及边实现边批评；其网页首屏、强调字体、色板或展示性动效不能取代 Nearpane 的批准设计。[Vercel Web Design Guidelines](https://github.com/vercel-labs/agent-skills/blob/main/skills/web-design-guidelines/SKILL.md)提供依据具体代码找问题的方法，合规审阅本身不等于审美创造；Web 语义只用于相关网页宿主，原生表面依原生规范。两者本轮只作为资料阅读，不安装、不执行，也不添加第二套流程。

检验设计能力时，选一个正在处理但尚无现成答案的场景：能否发现关系上的问题，提出有效的不同选择，作出明确决定，并在改变内容、频率或状态后知道何时改判？若只能复述“轻盈、克制、统一”，就回到具体对象和画面。案例用于迁移判断，不是背标准答案；不建立分数或固定考题库。

## 已有实现入口

**从共同组件继承 24 版设计。** 本体、侧栏、模块、仓库、设置与浮窗按[视觉基准](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)统一字体层级、图标尺寸与笔画、比例、间距、圆角、透明度、材质和阴影。相同操作共用按钮、卡片、面板的反馈与[动效节奏](PERFORMANCE_EXPERIENCE_CENTER.md#动效与质感)，沿用原生曲线和可打断行为。共同缺陷只修共同来源，复查另一处最易受影响的用法，不给每个页面叠补偿样式。Saytile 的收音、歌词的跟随、Dot 的授权页各自保留专业结构与交互，不按外观强行合并。

| 需要设计什么 | 先找这里 | 使用边界 |
| --- | --- | --- |
| 外框、关键间距、宽高、文字尺度及有效偏好 | [WorkbenchVisualPolicy](Sources/NearpaneCore/WorkbenchVisualPolicy.swift)、[WorkbenchComposition](Sources/NearpaneUI/WorkbenchComposition.swift)、[PanelSizeLayout](Sources/NearpaneUI/PanelSizeLayout.swift) | 区别默认值、用户保存值及临时限制；不产生各模块的第二种计算。 |
| 共同的材质、裁切、透明度、深浅色 | [SurfaceGlass](Sources/NearpaneUI/SurfaceGlass.swift)、[PanelGlassMaterial](Sources/NearpaneUI/PanelGlassMaterial.swift)、[PaneAppearanceSettings](Sources/NearpaneUI/PaneAppearanceSettings.swift) | 使用共同合成，响应系统辅助设置；网页宿主不再叠一层。 |
| 功能键、图标与命中 | [WorkbenchGlyph](Sources/NearpaneCore/WorkbenchGlyph.swift)、[BoardKeyButton](Sources/NearpaneCore/BoardKeyButton.swift)、[DomainButtonBoard](Sources/NearpaneUI/DomainButtonBoard.swift) | 沿用批准图形家族和共同按键；同一语义的点击、键盘、辅助功能同源。 |
| 主窗口动作、搜索和连续操作 | [NativeActionButton](Sources/NearpaneUI/NativeActionButton.swift)、[NativeSearchField](Sources/NearpaneUI/NativeSearchField.swift)、[NotebookTextEditor](Sources/NearpaneUI/NotebookTextEditor.swift)、[NativeWorkspaceScrollSemantics](Sources/NearpaneUI/NativeWorkspaceScrollSemantics.swift) | 复用适合该语义的原生能力，保护输入法、焦点、选区和滚动上下文。 |
| 专业内容和模块管理 | [VoiceControlAppearance](Sources/NearpaneVoice/VoiceControlAppearance.swift)、[TraySurface](Sources/NearpaneTray/TraySurface.swift)、[LyricPanelView](Products/LyricTile/Sources/LyricUI/LyricPanelView.swift)、[ModuleManagementView](Sources/NearpaneUI/ModuleManagementView.swift) | 保留 Saytile、Riftlet、LyricTile 成熟结构和真实管理关系；不以统一样式重写领域语义。 |

原图、品牌授权与历史版本由[素材索引](design/assets/README.md)维护；[原生验收入口](scripts/acceptance/unified-workbench/README.md)及[历史视觉回执](docs/verification/0.0.1/530027f/ci-native/visual-receipt.json)供定位证据。历史静帧与通过记录都不证明当前版本的行为。

## 怎么维护

所有者反馈或实物反例改变了可复用判断时，直接修订、收窄或删除原条目。写清对象、版本、主要收益与代价、改变判断的依据。原话、推断、读图、读源码和实际操作分开。一次成功仅说明所测情境。原 PR 留下改判理由，个案保留在问题中心。只有所有者确认的长期约束才归入设计规范。

无新认识就停止。无需定期搜集案例、重做研究、另开评审或维护第二份参数表。

原始设计基础及旧参考可分别从[重构前基础](https://github.com/haohongfei2001-png/nearpane/blob/c27591ffb0cb567e0419ee403250992575692225/design/NEARPANE-DESIGN-FOUNDATION.md)和[前轮审美中心](https://github.com/haohongfei2001-png/nearpane/blob/70b9d71004027b9754e26420d52496c0d1969edf/AESTHETIC_CENTER.md)追溯。
