# Nearpane 审美中心

**目标不是积累好看的图，而是使每位设计开发者能够独立做出适合 Nearpane 的一流设计。** 把外界真正有价值的设计原理、技艺和实践转化为判断力；允许持续研究、试验、修正和超越既有经验。无需所有者给每个控件定审美或挑选方案。

这里不是新设计规范。[长期设计原则](design/NEARPANE-DESIGN-FOUNDATION.md)、[产品宪章](PRODUCT_CONSTITUTION.md)与[现行专项规范](docs/governance/README.md)定义不可擅改的边界。本中心不设新尺寸、特效、功能、权限、流程、审批或发行门槛。既定优秀体验先继承，自主优化未定细节；仅在改变已明确裁决、产品边界或高风险授权时请求所有者决定。

## 产品自己的审美坐标

Nearpane 是与其他应用共同存在的 macOS 桌面工作台，而不是占满注意力的主应用、网站、展示品或启动器。在合规边界内追求 **安静但清晰、轻盈但不单薄、精密但不繁琐、统一但不抹平专业性、自然但不迟缓**。

- 旁边的文档、浏览器、IDE 或对话是主角。用户目光移向侧栏时，当前要读写、捕捉或控制的内容才成为这里的主角。优秀的设计经得住同时看完整桌面，而不是单独放在漂亮背景上。
- 从真实任务、使用频率、输入方式和受限空间推导结构，再确定比例、间距、文字、材料和反馈。高速操作追求趋近无感，精心打磨不是让每一次操作都表演一次。
- 风格辨识度来自共同语言与良好体验积累，不靠堆叠流行元素。既有品牌、双板、一级仓库、成熟 Saytile、Riftlet、LyricTile 专业操作均按现行规则保留；Stable 与独立 R4 的功能边界分别适用。

## 如何选择值得学习的设计

优先研究同任务且同样高频、紧凑、原生、需要与其他应用共存的真实产品；其次是任务机制相邻的产品，例如专业编辑、检索、捕捉、媒体控制；最后是可验证的人机交互、字体、光学、动效及设计工程方法。**关联性优先于名气、风格潮流和奖项。** 与桌面工具无关的服饰、儿童产品、时尚电商、营销首页、纯展示概念不因美观或获奖就进入基准；也不因相邻产品优秀而全盘学习它。

选取外部案例时，能解释四件事才值得纳入：

1. 它在哪个真实场景解决了什么问题，而不只是看起来漂亮？
2. 哪个具体处理创造了优势（信息、空间、命中、状态、时间或恢复）？
3. 它转译到 Nearpane 的哪一处？哪部分因屏幕、输入方式、使用频率、既定设计或产品定位不适合移植？
4. 如何看出独立实现比现有方案更好？哪种反例会否定这项判断？

来源优先顺序：开发者/设计师自己的设计复盘、官方实际界面与操作演示、原生平台指南、可审阅的专业研究与技能；真实可操作成品和长期使用优于单张效果图。获奖名单可用于发现来源，不代表所有获奖项目适用。区分亲自操作、看过公开图示、阅读过说明和推演；没有实测不能称为同水平，也不能以推演代替 Nearpane 的实际验收。只学习处理原理和结果，不复制专有界面、资产、品牌或整套视觉语言。

## 如何判断是否真的高级

看真实显示尺度的完整桌面、模块布局、单个细节和连续操作四个层级；不把放大的截图整齐、符合参数或比上版略好当作优秀。先确立主要任务是否自然可靠，再看整体和细节。真正高级是界面和时间上的秩序都成立，不能用漂亮抵消真实倒退。

| 判断维度 | 一流设计能力：怎样主动做 | 何时应拒绝或重新设计 |
| --- | --- | --- |
| 构图与视觉秩序 | 先确定第一视觉焦点与次级信息，用位置、光度、字号、间距和分组建立主次；先从完整桌面看整体重量，再看板内；以真实内容决定密度 | 两板抢主应用、每项都加框加粗、全部同一灰度，或为了“干净”丢失有用关系和层次 |
| 比例与空间 | 用对齐、基线、相关项间距、分组留白建立节奏；边界和间距服从视觉关系。空白要服务阅读、分组或操作稳定；窄屏通过重排/滚动保留可用内容 | 孤键、露半行、机械等距、无意义大空白、为了密度缩文字或命中区、为了统一删除必要的卡片层次 |
| 光学细节与图形 | 按可见字形/墨色重心微调同级图标，而非只对齐矩形；核对笔画、末端、内外圆角、裁切、阴影、1×/2×；并排观察不同图形是否同一重量。视觉尺寸和点击尺寸分别决定 | 图标像从不同家族拼贴，数学居中而视觉偏移，粗描边掩盖弱轮廓，双边框、像素模糊、图与点击区不一致 |
| 排版与可读性 | 按正文、次要元信息、控件语义安排字重/尺寸/行距；在真实窄窗检查中文组字、英文长字、数字、符号、换行、选区及用户字体偏好。阅读顺序、编辑位置和上下文优先于精致截图 | 额外标题、滥用文本强调、夸张字体、不透明遮罩遮字、截断可编辑正文、长文滚动跳动、以英文示例掩盖中文问题 |
| 材质、颜色与层次 | 以中性原生材质分隔可操作层与内容；实际比较白纸、深色应用、复杂壁纸、不同透明度与辅助设置。必要强调落在真实选中、活动或关键动作。由关系决定边、阴影和留白，而非“有玻璃就高级” | 多层玻璃、黑亮眩光、卡片叠卡片、低对比灰文字、荧光描边、渐变或品牌色争抢内容、不同模块同值却不同呈现 |
| 直接操作与物理感 | 让可操作对象的命中、光标、反馈及实际动作一致；按下、拖动、悬停的即时反馈与提交动作分离；预览可随时取消，实际写入或删除尊重明确意图。用指针移动距离、误触、焦点与对象身份辨别方案 | 只是动画先动、真实目标没变；拖拽触发无关按钮、晚到回调改目标、误操作无法恢复、为了整洁隐藏高频入口 |
| 时间与动效 | 先问动画是否说明变化、方向和来源，再决定要不要做。高频切板、定位、输入、播放控制可以即时完成；有空间关系的过渡可轻短且可中断，重复、反向、快速操作不被阻塞，减少动态效果仍有等价反馈 | 每次出现都缩放淡入、拖动脱离指针、光标跟不上输入、弹跳夸张、动画等待增加实际时延、掩饰加载或抖动 |
| 专业工具与反馈 | 让内容、核心控件和真实状态表达各自任务，主操作无需进入中转页；让常态、进行中、成功、失败、禁用、撤销和恢复在同一对象关系中自然呈现。首次使用、权限与低频管理也同样精细 | 统一外框却抹掉领域操作，做截图好看但无法完成工作，状态靠颜色猜，错误到处弹、成功提示代替真实成功、引导反复打断 |
| 审美判断与减法 | 只有当删减保留必要语义、控件可达性、信息层次和恢复路径时才算改进；保留能消除摩擦或带来耐久愉悦的细节。即使同一方案符合规则，也主动找更好的可能 | 无关装饰、模板化 SaaS 卡片、假内容、套用时髦动效、用精致换功能、用通过测试或自评“高级”证明观感 |

这些能力是可以选择、组合、改进和推翻的设计工具，而不是每项改动都要逐行填表的制度。原生设计及审美成果可以在未知场景产生新做法；设计质量不等于满足固定分数。

## 设计与精修的方法

把本中心作为研发中的设计技能调用，而非被动参考清单。对本轮任务的界面、交互和体验，负责人在已有授权范围内主动发现并判断未被点出的缺陷，自行做出有根据的产品设计；不把相邻模块无关重构混进任务。

- **理解**：先确认用户要在何时做什么、频率、可用空间、可见状态及哪些既有优秀关系要保留。查看实际当前实现、历史较好样本与相关问题，不从空白模板开始。
- **外部校准**：新模块、重要交互或现有能力不足以判断的场景，主动检索同任务的新鲜一手资料，既用下列高相关参考，也主动找未被本中心收录的更好案例。能在获准的隔离环境实操就实操；必要时看原始演示或作者拆解，未经授权不安装软件、不登录或动日用资料，也不把公开展示冒充实测。简单局部修补可直接复用已验证经验，不强制重复研究或凑品牌数量。
- **选择**：比较当前方案、实质不同的独立方案，以及不改/减法。问“对完成任务的贡献、留下的风险、视觉和操作是否更自然、用多次是否更舒服”；对未定细节自主决定最好的小方案，无需逐像素请求所有者确认。可局部设计试验；不跨越已确认边界，不启用未授权能力。
- **原生实现与观察**：复用同语义的成熟组件、使用稳定的真实数据/对象。在同一内容、尺寸、显示器、缩放、外观、状态下比较全桌面和局部；对关键交互实操连续、快速、反向操作，必要时慢放真实过程；检查长、空、窄、异常、恢复与辅助设置中的关键反例。
- **收敛与提升**：清楚说明改善了什么、保住了什么、哪种反例最危险、实际观感与状态怎样。主要新界面覆盖首用、每天反复、多任务、中断及恢复；局部改动只管相关情境。若不优于现有或影响已用功能，回到更好的方案。结论放进原 PR / [审查中心](REVIEW_CENTER.md#设计质量与实物对照)，不另建评审表；实测和可迁移的新规律才沉淀到本中心。

不要把外部产品的数值、字体、动画参数、按钮形式或快捷键直接移植。若来源只有宣传或文字说明，仅作为待验证假设；必要时寻找高质量反例。来源不是决定，证据支持的取舍才是决定。

## 可复用实践与参考

这些是活的经验，不是新的尺寸标准。原图、品牌授权及历史来源由[素材索引](design/assets/README.md)维护；版本状态与实测以原 PR、问题和回执为准。

| 参考 | 可迁移的判断 |
| --- | --- |
| [历史材质与细节](design/assets/sidebar-v2-20261128/previews/10-material-and-details.webp)、[暗色全产品](design/assets/sidebar-v2-20261128/previews/07-dark-full-product.webp)、[空托盘](design/assets/sidebar-v2-20261128/previews/11-empty-tray.webp) | 共边沿、内容独立、轻薄边界、正文优先；在完整桌面看层次与空态。旧分模块圆角宽高、文件入口、旧排列或多板堆叠不恢复。 |
| [0.0.20 图形](Sources/NearpaneCore/WorkbenchGlyph.swift)、[批准品牌原图](design/assets/brand-20261205/brand-reference-approved.png)、[原生菜单图标核对](design/assets/brand-20261205/native-review/README.md) | 家族轮廓、光学重量、不同尺寸识别与集中维护；品牌不成为侧栏装饰，不复活已废入口。 |
| [0.0.22 问题中心](ISSUE_CENTER.md)（NP-022-MODULES、NP-022-RAIL、NP-022-VOICE-LINES、NP-022-ARCHIVE-SCROLL） | 模块管理保留有意义的卡片层次与启停/移除的操作区别；跳动、露半行、检索丢位置是简化退化的反例。状态看具体版本，不预判通过。 |
| [历史原生视觉回执](docs/verification/0.0.1/530027f/ci-native/visual-receipt.json)、[原生验收入口](scripts/acceptance/unified-workbench/README.md) | 完整桌面、控件图、独立几何、真实命中和连续场景分别记录；截图或旧通过结果不证明现版行为。 |

### 外部卓越设计参考

以下是 2026-12-27 核对的初始高相关基准，带原始来源及具体迁移边界。阅读了官方文档、设计师复盘和案例说明，并查看了 Raycast 紧凑模式与 CleanShot 截图操作的官方图示、三份 Nearpane 历史图册；没有运行或验证第三方应用的当前所有状态。此表不是对整个软件市场作出排名，也不是功能新增计划。

| 领域 / 一手参照 | 观察到的做法及研习重点 | 对 Nearpane 的转译与边界 |
| --- | --- | --- |
| macOS 原生基础 · Apple HIG [Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles/)、[macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/)、[Layout](https://developer.apple.com/design/human-interface-guidelines/layout)、[Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | 面向桌面多任务，保留可移动/调整窗口、熟悉的命令和较少嵌套；材质表达前后层次，而非装饰。 | 主应用优先、两板克制、同一容器语言与真正可读的内容。适配系统原生但不追逐 Liquid Glass 潮流、覆盖用户批准材质或改变产品身份。 |
| 图形、排版与辅助设计 · Apple HIG [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols)、[Typography](https://developer.apple.com/design/human-interface-guidelines/typography)、[Motion](https://developer.apple.com/design/human-interface-guidelines/motion)、[Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)、[Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) | 符号随尺度和字重匹配，细节仍须考虑对比、光学重量和背景；尊重可读性、平台输入方式、辅助设置及权限意图。 | 借鉴这些构造、辨识和适配方法，完善本有图形家族、反馈和阅读质量，不替换品牌、不把系统或移动端参数硬套到双板，不绕过正式权限。 |
| 高频紧凑工具 · Raycast [设计复盘](https://www.raycast.com/blog/a-fresh-look-and-feel)、[2026 版设计方向](https://www.raycast.com/blog/the-new-raycast)、[Native UI](https://developers.raycast.com/api-reference/user-interface) | 核心检索有明确视觉焦点、合并上下文动作和提示；紧凑模式减少无关元素，列表/图网/表单各适合其数据。 | dot 的输入阅读、仓库检索、模块入口要主次清晰且核心操作就地完成；鼠标路径必保，不做启动器、快捷键必需模式或复制 Raycast 底栏、色彩。 |
| 复杂专业软件精修 · Linear [重设计实践](https://linear.app/now/how-we-redesigned-the-linear-ui)、[2026 精修](https://linear.app/now/behind-the-latest-design-refresh) | 从实际多状态试验布局和光学对齐，处理层次、密度、色彩关系；功能增长后把不一致的动作重新放回预期位置。 | 主窗口、模块管理、仓库采用可重复识别的位置和共同语义；同条件宽窄/明暗/空满实物比较。不移植 SaaS 导航、任意主题、命令面板、网页卡片或因简化丢层次。 |
| 即时记录与检索 · Things [Quick Entry](https://culturedcode.com/things/support/articles/2249437/)、[Quick Find](https://culturedcode.com/things/support/articles/2803584/) | 不离开正在做的工作即可记录并返回；检索融合定位和浏览，先快速提供相关结果。 | 连续记事本、待办、仓库的轻量捕获与原位检索；保住焦点、日期、编辑和滚动上下文。不照搬快捷键启动、项目管理层级或详情模式。 |
| 截图专业能力 · CleanShot X [Quick Access Overlay / Features](https://cleanshot.com/features) | 捕获后的小而可操作的展示位直接提供保存、复制或传递，能恢复近期关闭内容；官方图示展示图片作为可拖动对象。 | Riftlet/截图板优先让第一张捕获可立即使用，原图、动作、选中目标与下一步保持明确。不照搬浮动角落样式、额外图片编辑或云端共享功能。 |
| 临时对象和桌面边缘 · Dropover [官方演示与功能](https://dropoverapp.com/) | 临时架可以接住来自不同任务的对象，原位预览、整理和传递；收在屏幕边缘，需要再取回。 | 学习对象连续性、拖拽反馈、保留实际目标、收起/重开恢复；只服务 Nearpane 已批准的截图及资料操作，不复活已退出的文件板、拖放架或增加复杂项目分组。 |
| 文字专业工具 · iA Writer [排版工程](https://ia.net/topics/a-typographic-christmas)、[Write With Focus](https://ia.net/writer/how-to/write-with-focus) | 字形宽度、词间距及排版节奏直接影响写作舒适度；专注写作与编辑可有不同需要，对阅读位置的处理要考虑上下文。 | 中文长转写、笔记正文和长待办在真实板宽下保留易读行距与稳定基线、选择和编辑。不是移植字体、暗化周围正文、强制居中滚动或把编辑器变为全屏写作软件。 |
| 录音状态与连续性 · Superwhisper [录音模式说明](https://superwhisper.com/docs/modes/modes)；Nearpane 已有 Saytile 原生实现 | 从录音模式和声音处理看到状态选择与停止后环境恢复的专业语义；设计中需区分音频和文字的进展。 | 保留成熟 Saytile 的真实录音、声波、转写、暂停和复制结构；控制好状态反馈及切板恢复，不复制第三方录音窗、添加自动粘贴、额外权限或多种工作模式。 |
| 微型媒体工具 · Apple Music [Mini Player](https://support.apple.com/en-gb/guide/music/mus71d7dcfce/mac)；Nearpane 已有 LyricTile | 紧凑媒体表面仍能完成核心控制；在不同空间下对封面和控制给予不同优先性。 | 保证歌词与播放控制清晰、当前曲准确、长短歌词及封面缺失下仍稳定；不是回退现有歌词排布、常驻封面或复制 Apple 播放器。 |
| 桌面边界与窗口组织 · Apple [Window tiling](https://support.apple.com/guide/mac-help/tile-app-windows-mchlef287e5d/27/mac/27)、[Stage Manager / Mission Control](https://support.apple.com/guide/mac-studio/are-you-new-to-mac-apd7ae4404d0/mac) | 原生视觉反馈明确展示窗位置与操作对象；缩略图适于辨认和切换，布局与实际任务对应。 | Stable 普通避让、获准的空间管理与独立 R4 分清。对照真实几何、遮挡、实际恢复与命中；不移植台前调度视觉、不依据外部截图推断系统内部实现。 |
| 人机交互与真实信息 · [Fitts 定律的 UX 应用（NN/g）](https://www.nngroup.com/articles/fitts-law/)、Bret Victor [Magic Ink](https://worrydream.com/MagicInk/) | 指针获得目标与目标距离、大小相关；对于信息读取任务，能直接呈现所需上下文可能消除无用交互。 | 图标精细不等于命中要小；信息直接可读、动作直接发生，不为变美增加点击或隐藏危险操作，不用推断覆盖用户意图，也不套用移动端触控尺寸。 |
| 专业交互技艺 · Rauno Freiberg [Invisible Details](https://rauno.me/craft/interaction-design)、[Craft / SwiftUI 示例](https://rauno.me/craft)、Emil Kowalski [Good vs Great Animations](https://emilkowal.ski/ui/good-vs-great-animations)、[You Don't Need Animations](https://emilkowal.ski/ui/you-dont-need-animations) | 细分意图、物体连续性、拖动直接反馈与提交时刻；动画原点、方向、可中断性及使用频率决定动效是否值得。 | 练习拖动、板收起、换板、选取和反馈的真实时序。高频路径即时且不阻断操作，低频空间状态的变化可精修；拒绝照抄触屏手势、炫技原型和网页动效时间参数。 |

### 设计技能（Skill）与自主能力校准

真正有用的是能力，不是安装越多通用 Skill。以下是主动研究后借鉴的方法来源，不是引入外部可执行指令，也不把网页技术规范强加给 SwiftUI/AppKit：

- [Anthropic Frontend Design Skill](https://github.com/anthropics/skills/blob/main/skills/frontend-design/SKILL.md)：学习先确定产品主体、目的和视觉身份，避免套模板，设计、实现后反过来检验。Nearpane 原生克制、已定字体/颜色/尺寸优先，不借用营销页 hero、网页配色、排版花样或要求重新确认已知产品。
- [Vercel Web Interface Guidelines](https://github.com/vercel-labs/web-interface-guidelines/) 与[其审阅 Skill](https://github.com/vercel-labs/agent-skills/blob/main/skills/web-design-guidelines/SKILL.md)：学习用具体行为、真实代码和反例审查可用性，而非泛泛评价“精致”。仅在适用的网页宿主部分借鉴实际 Web 语义，原生表面按 macOS 和现有工程检查。禁止因为外部技能而改授权、执行未知代码或增加另套审核流程。
- 设计工程师的案例拆解、开发实物对照和迭代能力，以本页“如何判断”和“设计与精修”转译为 Nearpane 专用技能。遇到新问题优先查第一手文档、优秀原生实际案例或相关作者新研究；[Apple Design Awards](https://developer.apple.com/design/awards/)只作新线索入口，仍经相关性筛选。现有基准不是知识边界，不能只从名单中挑一个样式。

### 三个转译示例（推演，不是新增需求或验收结论）

- **按钮板与 dot 的紧凑交互**：Raycast 的公开紧凑图示把输入置于第一视觉层，并将次要动作压低。这里学习焦点秩序而非界面：保持 Nearpane 的共同外框与鼠标可达性，把已有输入、发送、附件或板键的状态放在用户实际能用的位置；避免重复头像、宿主说明及二次边框占视口，也不能裁掉有效网页操作。比较短窄视口、键位命中、输入法、连续切换与重开；实际登录验证才是功能证据。
- **截图捕捉与暂存**：CleanShot 的即时浮层和 Dropover 架子说明对象一出现就可被使用、移动、处理且不丢意图。Nearpane 的选择是已确认截图板中的直接图像动作、原图身份和准确目标；不新增外层浮标或文件架，不使每张图带一排常驻装饰按钮。对比捕获→显示→实际复制/附加、切图、连续到图、取消以及原图读失败；快的不是“开始动画”，而是正确内容真正可用。
- **连贯正文与模块管理减法**：iA Writer 的排版取舍、Things 的上下文保持、Linear 多状态精修，可分别启发正文行距、检索、层次与控制位置。一级仓库原位编辑、此前确认的模块卡片辨识度都保留。去掉重复标题、无关说明时必须保留读写位置、内容分组、真实状态和准确动作；如果界面更空但失去重点、要多点一次或丢失草稿，就拒绝该方案。

## 已有实现入口

优先复用成熟共享组件及原生能力。此表只是查找入口，不是第二份参数规范；保留领域专业行为和数据模型，只有实际消费者共享语义与变化方向才抽取最小共同能力。历史参数和旧测试不能成为当前默认值。

| 需要设计什么 | 先找这里 | 使用边界 |
| --- | --- | --- |
| 外框、关键间距、宽高、文字尺度及有效偏好 | [WorkbenchVisualPolicy](Sources/NearpaneCore/WorkbenchVisualPolicy.swift)、[WorkbenchComposition](Sources/NearpaneUI/WorkbenchComposition.swift)、[PanelSizeLayout](Sources/NearpaneUI/PanelSizeLayout.swift) | 使用现行布局路径，区别默认值、用户保存值及临时限制；不产生各模块的第二种计算。 |
| 共同的材质、裁切、透明度、深浅色 | [SurfaceGlass](Sources/NearpaneUI/SurfaceGlass.swift)、[PanelGlassMaterial](Sources/NearpaneUI/PanelGlassMaterial.swift)、[PaneAppearanceSettings](Sources/NearpaneUI/PaneAppearanceSettings.swift) | 实际内容与背景分离；系统外观和辅助设置优先；网页宿主不再叠一层。 |
| 功能键、图标与命中 | [WorkbenchGlyph](Sources/NearpaneCore/WorkbenchGlyph.swift)、[BoardKeyButton](Sources/NearpaneCore/BoardKeyButton.swift)、[DomainButtonBoard](Sources/NearpaneUI/DomainButtonBoard.swift) | 沿用批准 0.0.20 图形家族和共同按键；同一语义的点击、键盘、辅助功能同源。 |
| 主窗口动作、搜索和连续操作 | [NativeActionButton](Sources/NearpaneUI/NativeActionButton.swift)、[NativeSearchField](Sources/NearpaneUI/NativeSearchField.swift)、[NotebookTextEditor](Sources/NearpaneUI/NotebookTextEditor.swift)、[NativeWorkspaceScrollSemantics](Sources/NearpaneUI/NativeWorkspaceScrollSemantics.swift) | 复用适合该语义的原生能力，而不是强制所有控件使用同一包装；保护输入法、焦点、选区和滚动上下文。 |
| 专业内容和模块管理 | [VoiceControlAppearance](Sources/NearpaneVoice/VoiceControlAppearance.swift)（共享 Saytile）、[TraySurface](Sources/NearpaneTray/TraySurface.swift)（Riftlet）、[LyricPanelView](Products/LyricTile/Sources/LyricUI/LyricPanelView.swift)、[ModuleManagementView](Sources/NearpaneUI/ModuleManagementView.swift) | 保留成熟内容结构或实际管理关系；统一宿主语言，不以样式重写成熟领域的操作和状态。 |

## 怎么维护

持续进化在真实研发中发生，而不靠定时收藏网页、堆更多条目或要求每轮全量学习。只要新任务暴露一个不知道怎样做到一流的难题，就主动研究对口案例、试验并以实际成品校准；发现更好的做法可及时替换旧经验（而非无限追加）。成熟经验也可能受版本、平台、输入方式或功能状态改变而失效；有新证据就重新检查。

新增或修订一条有价值的经验时，在现有对应条目中留下必要的原始来源、适用场景、实际设计收益/限制、必要反例及已有实物证据入口。外部观察、设计推演与 Nearpane 实际验证分开描述；不要令尚未验证的观点变成强制标准。过时、仅有风格表面性、与产品不相关、重复或无法迁移的案例删除或合并，历史由 Git 保留。不另建评分、审批、研究台账、素材库、定期任务或发行流程。

本中心只升级判断力。单次产品缺陷仍进[问题中心](ISSUE_CENTER.md)，设计结果仍由[审查中心](REVIEW_CENTER.md)验证；只有所有者明确确认、且适合作为长期约束的结论才写入对应设计规范。无需所有者常态给出审美答案，但涉及既定长期裁决、产品边界或授权的变化仍由所有者决定。

原始设计经验及历史推演仍可从[重构前设计基础](https://github.com/haohongfei2001-png/nearpane/blob/c27591ffb0cb567e0419ee403250992575692225/design/NEARPANE-DESIGN-FOUNDATION.md)追溯，原素材历史记录不删。
