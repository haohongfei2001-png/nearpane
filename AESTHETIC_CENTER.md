# Nearpane 审美中心

这里是可持续演进的设计判断、实践方法和优秀案例，不制定产品原则、尺寸、权限、流程或发行新门槛。[长期设计原则](design/NEARPANE-DESIGN-FOUNDATION.md)、[产品宪章](PRODUCT_CONSTITUTION.md)和[现行专项规范](docs/governance/README.md)拥有明确约束；本中心帮助负责人在未定细节中做出更好的选择，而不是规定唯一外观。

## 如何判断是否真的高级

在实际桌面、真实尺寸和内容下，从完整构图、内容关系到微观细节观察，不把截图放大后整齐、符合参数或比上版略好当作优秀。参照同任务的一流产品与原生 macOS 处理，形成 Nearpane 自己的语言。先看能不能自然可靠地完成任务，再看整体和细节；不能用漂亮抵消真实体验倒退。

| 观察 | 值得追求 | 典型退化 |
| --- | --- | --- |
| 主次与构图 | 此刻需要的内容先被看到；光度、位置、留白、层次和比例表达真实关系 | 每项都加框、加粗、徽章；或全部同一灰度、同一重量 |
| 比例和光学 | 平衡疏密、基线、内外圆角、可见轮廓、边线、图标笔画与视觉重心；实看 1×/2×，命中区可大于绘制 | 数学居中却视觉偏移、孤键、露半行、双边框、裁切和阴影错位 |
| 文字、图像与材质 | 舒适的真实字号行距；按语义分层，图像保真；中性材料与桌面自然融合，明暗、复杂背景及辅助设置下仍清晰 | 为密度缩文字、截正文、拉伸图像、叠第二层材质、过度玻璃、渐变或眩光 |
| 反馈与动效 | 光标、命中和动作一致；即时、轻盈、可中断的过渡解释对象关系，反向及重复操作自然 | 闪白、抖动、遮盖目标、 抢焦点、等待动画结束、只靠颜色或悬停表达 |
| 专业能力与整体 | 共同外框与原生质感统一，领域内容保留最适合的结构；精致出现在真实操作中 | 套模板、为统一抹去成熟能力，用装饰、常驻元素或引导制造“高级” |
| 不显眼的表面 | 首用、设置、权限、空态、错误、进度、菜单和恢复同样精致；短而准确的文案帮助继续 | 内部术语、无关说明、假内容、无操作价值的图标或强制教程 |

## 设计与精修的方法

- 从用户要在什么情境完成什么结果开始。先接续成熟设计和真实问题；有实质不确定性才比较不同方案（含不改、减法），小细节不强制制作备选图。需要时做原生试验，不等待所有者逐像素给图。
- 主界面、新模块或跨界面改动按整个使用周期判断：第一次接触是否自然、有吸引力；每日反复使用能否更轻松；多任务、取消、撤销和切回能否续作；长内容、空状态、设备变化或辅助设置是否仍可用；失败、恢复与长期管理是否可信。局部改动只观察受影响的情境。
- 同条件对比当前成品、近期较好实现和同类优秀处理；看完整桌面、实际比例及必要的局部，再实操。保护原本优秀的关系，主动消除有真实改进空间的细节；没有收益就停止。实物证据、验收范围和结论按[审查中心](REVIEW_CENTER.md#设计质量与实物对照)，不在这里另开审批或测试记录。
- 外部参考只学习解决问题的原理与结果，不复制具体专有界面、品牌和资产；未经真实比较不宣称持平或超越。

## 可复用实践与参考

这些是活的经验，不是新的尺寸标准。原图、品牌授权及历史来源由[素材索引](design/assets/README.md)维护；版本状态与实测以原 PR、问题和回执为准。

| 参考 | 可迁移的判断 |
| --- | --- |
| [历史材质与细节](design/assets/sidebar-v2-20261128/previews/10-material-and-details.webp)、[暗色全产品](design/assets/sidebar-v2-20261128/previews/07-dark-full-product.webp)、[空托盘](design/assets/sidebar-v2-20261128/previews/11-empty-tray.webp) | 共边沿、内容独立、轻薄边界、正文优先；在完整桌面看层次与空态。旧分模块圆角宽高、文件入口、旧排列或多板堆叠不恢复。 |
| [0.0.20 图形](Sources/NearpaneCore/WorkbenchGlyph.swift)、[批准品牌原图](design/assets/brand-20261205/brand-reference-approved.png)、[原生菜单图标核对](design/assets/brand-20261205/native-review/README.md) | 家族轮廓、光学重量、不同尺寸识别与集中维护；品牌不成为侧栏装饰，不复活已废入口。 |
| [0.0.22 问题中心](ISSUE_CENTER.md)（NP-022-MODULES、NP-022-RAIL、NP-022-VOICE-LINES、NP-022-ARCHIVE-SCROLL） | 模块管理保留有意义的卡片层次与启停/移除的操作区别；跳动、露半行、检索丢位置是简化退化的反例。状态看具体版本，不预判通过。 |
| [历史原生视觉回执](docs/verification/0.0.1/530027f/ci-native/visual-receipt.json)、[原生验收入口](scripts/acceptance/unified-workbench/README.md) | 完整桌面、控件图、独立几何、真实命中和连续场景分别记录；截图或旧通过结果不证明现版行为。 |

### 外部卓越设计参考

- Apple HIG：[Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles/)、[macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/)、[Layout](https://developer.apple.com/design/human-interface-guidelines/layout)、[Typography](https://developer.apple.com/design/human-interface-guidelines/typography)、[Motion](https://developer.apple.com/design/human-interface-guidelines/motion)、[Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)：简洁、原生行为、层次、合适反馈与可访问性。
- Linear：[2024 UI 重构](https://linear.app/now/how-we-redesigned-the-linear-ui)、[精修复盘](https://linear.app/now/behind-the-latest-design-refresh)：从实际状态比较密度、视觉重量和微小不一致，次级导航不抢工作焦点。
- Things：[Mac Quick Entry](https://culturedcode.com/things/support/articles/2249437/)、[Features](https://culturedcode.com/things/features/)：保住原任务，捕捉后立即返回，降低迁移成本。不照搬快捷键主导的入口。
- Raycast：[设计复盘](https://www.raycast.com/blog/a-fresh-look-and-feel)、[Native UI components](https://developers.raycast.com/api-reference/user-interface)：按内容选择真实合用的结构，先呈现有效信息，用共同能力减少冗余，不复刻启动器。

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

只有对当前实践有实际价值的新经验、可信的前后实物证据或清楚的反例才补充；在已有条目中修正、合并或淘汰旧判断，不维护独立截图库、评分、审批、研究任务台账或全量检查流程。单次问题仍在原 PR / [问题中心](ISSUE_CENTER.md)；是否达成、能否发行看[审查中心](REVIEW_CENTER.md)。只有所有者明确确认并适合作为长期约束的判断才进入对应设计规范。这里的探索结论可被更好证据推翻，不自动变成产品要求。

原始设计经验及历史推演仍可从[重构前设计基础](https://github.com/haohongfei2001-png/nearpane/blob/c27591ffb0cb567e0419ee403250992575692225/design/NEARPANE-DESIGN-FOUNDATION.md)追溯，原素材历史记录不删。
