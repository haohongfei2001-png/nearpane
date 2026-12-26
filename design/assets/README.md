# Nearpane 视觉素材版本

当前 **App 图标与 Logo 品牌设计权威为 2026-12-05 蓝色双部件方案**，规则见 [NEARPANE-BRAND-AUTHORITY.md](../NEARPANE-BRAND-AUTHORITY.md)。侧栏与模块界面以 [NEARPANE-VISUAL-AUTHORITY.md](../NEARPANE-VISUAL-AUTHORITY.md) 的现行修订为准。原图、授权校正图与既有打包资产分别记录。

| 版本 / 文件 | 来源与用途 | 状态 |
|---|---|---|
| [当前生产资源](brand-20261205/production/) | 批准图形／完整 Logo 的透明裁切，以及 16–1024 px App 图标；[生产清单](brand-20261205/production-manifest.json) | 当前源码打包来源，`brand-20261205` |
| [2026-12-05 品牌校正图](brand-20261205/brand-reference-approved.png) | 本轮用户选定图；仅将左侧完整彩色图形上移 12 px，保持原图颜色、曲线、比例和右侧字标 | 当前 App 图标与 Logo 设计权威 |
| [2026-12-05 用户原图](brand-20261205/brand-reference-original.webp) | 1536 × 864 WebP，原字节归档；校验与编辑关系见 [manifest](brand-20261205/manifest.json) | 校正前来源，不以偏下的位置覆盖校正图 |
| [v2 界面原图](2026-11-15-v2/interface-reference-original.png) | 用户重新上传的 1672 × 941 PNG；文字流、玻璃容器、双列微图和空间预览的视觉参考 | 原样归档，适用范围以现行界面权威为准 |
| [v2 品牌原图](2026-11-15-v2/brand-reference-original.png) | 用户重新上传的 1254 × 1254 PNG；黑色 n、橙色竖柱和 nearpane 字标 | 历史品牌来源；已由 2026-12-05 蓝色方案取代设计权威地位 |
| [v2 App 图标派生件](2026-11-15-v2/app-icon-derived.png) | 由品牌原图经 imagegen 编辑取得的仅符号版，移除字标以用于小尺寸 App 图标 | 既有打包来源，不代表当前品牌设计 |
| [v1 历史图](nearpane-visual-authority.webp) | 旧 480 × 270 WebP；实际渲染存在明显色块和内容损坏，其原转换过程未知 | 保留历史，停用为验收基准 |

[机器可核验清单](2026-11-15-v2/manifest.json) 记录每份素材的原文件名、尺寸、完整 SHA-256、派生关系和打包图标的 10 个尺寸表示。两份用户原图均逐字节复制，未经裁切、调色或重编码。旧 WebP 原件及 SHA 保留；不能声称它是新 PNG 的无损缩略图，也不能以它判断新版外观。

## 设计判断样本

以下用于训练设计判断、选择对照基准，不新增另一份视觉权威。历史图册只学习明确的审美关系；版本行为、数值及当前批准项按[现行视觉规范](../NEARPANE-VISUAL-AUTHORITY.md)和[设计基础](../NEARPANE-DESIGN-FOUNDATION.md)执行。保留原件，不重复导出图册。

| 参考与来源 | 应继承的规律 | 不应复制的历史细节 |
| --- | --- | --- |
| [材质与细节（2026-11-28 图册）](sidebar-v2-20261128/previews/10-material-and-details.webp) | 共边沿、内容独立、轻薄边界、真实内容优先；正文是视觉中心，小而清楚的语音控制具有自然重量 | 图册中随模块变化的圆角、宽高、旧截图入口和歌词常驻封面；均以现行规则为准 |
| [深色全产品](sidebar-v2-20261128/previews/07-dark-full-product.webp) 与 [空托盘](sidebar-v2-20261128/previews/11-empty-tray.webp)（同一历史图册） | 同样的内容关系在不同外观下仍清晰；从整个桌面判断侧栏是否喧宾夺主，空态应安静且能使用 | 同时堆叠多个板、已移除的文件入口、Spaces 壁纸和旧排列都不是现行 Stable 设计 |
| [0.0.20 图形实现](../../Sources/NearpaneCore/WorkbenchGlyph.swift)（来源注记 77747a5） | 同一家族的简洁轮廓、自然视觉重量、明确语义和集中维护，不能为一个新入口任意换图标风格 | 不把所有内容都变成图标，不将历史图稿中不再使用的入口复活 |
| [2026-12-05 品牌权威](brand-20261205/brand-reference-approved.png) 与 [原生菜单图标检查](brand-20261205/native-review/README.md) | 独特轮廓、光学居中、不同尺寸和外观的识别；当前品牌采用批准资源 | 不将品牌色、Logo 或宣传图加进无标题的侧栏；品牌规则不替代模块设计 |
| [现有 22 版问题中心](../../ISSUE_CENTER.md)（`NP-022-MODULES`、`NP-022-RAIL`、`NP-022-VOICE-LINES`、`NP-022-ARCHIVE-SCROLL`） | 反例：删去卡片层次、缩放跳动、露半行、搜索改变浏览位置。判断简化是否实际退化、相同模块是否稳定、阅读编辑是否连续 | 问题的修复及验收状态由具体分支和回执决定，本表不声称已通过 |
| [历史原生视觉回执](../../docs/verification/0.0.1/530027f/ci-native/visual-receipt.json) 与 [当前原生验收入口](../../scripts/acceptance/unified-workbench/README.md) | 证明方法：完整桌面、实际面板图、独立测得的轮廓、实际命中与场景结果分别记录；能复核，不冒充原生 | 旧画面、测试尺寸或历史通过结果不证明当前版本质量 |

初次校准已阅读上列三张图册；后续只有新的实际对照能补充可复用判断时，才在这里链接原证据及值得继承的关系。每个具体问题仍用本轮 PR/问题记录，不积累孤立截图、不覆盖更好的历史证据、不提交个人或未经授权的数据。

## 外部卓越设计参考

选取与 Nearpane 的桌面原生性、高频使用、信息表达和专业精修直接相关的一手资料；这些不是外观授权或新规范。依据本次任务实际对照，优先学习处理原理，再用独立设计体现自己的产品语言。

| 参考资料 | 应学习的处理和用于 Nearpane 的判断 |
| --- | --- |
| Apple HIG：[Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles/)、[Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/) | 简洁不等同于极简；从人的需要出发，设计细节精致，对系统习惯、并行窗口、真实输入方式及辅助功能有充分理解。保持 macOS 自然性，同时让核心操作直接可达。 |
| Apple HIG：[Layout](https://developer.apple.com/design/human-interface-guidelines/layout)、[Typography](https://developer.apple.com/design/human-interface-guidelines/typography)、[Motion](https://developer.apple.com/design/human-interface-guidelines/motion)、[Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) | 根据重要性组织内容，兼顾阅读性、不同显示条件、用户偏好；动效解释状态与反馈，不为装饰而动。用于校准实物的层次、尺寸、观感和操作可及性，不能用通用指南覆盖产品已经确认的参数。 |
| Linear：[2024 UI 重构](https://linear.app/now/how-we-redesigned-the-linear-ui)、[2026 精修复盘](https://linear.app/now/behind-the-latest-design-refresh) | 比较多个真实界面状态来选择方向、调整光学对齐和信息密度；次级导航不夺走用户工作的重点，分隔和层次表达关系而不是堆线。同样关注长期积累的微小不一致，用真实实现前后对照迭代。从这种处理方法学习，不复制 Linear 的 SaaS 导航或界面样式。 |
| Things：[Mac Quick Entry](https://culturedcode.com/things/support/articles/2249437/)、[Features](https://culturedcode.com/things/features/) | 原任务不被打断，捕捉内容并立即返回；信息集中、必要的补充操作随手可达，动作状态有连续反馈。对 Nearpane 尤其有价值的是降低工作迁移成本，而不是照搬快捷键主导的入口或待办界面。 |
| Raycast：[A fresh look and feel](https://www.raycast.com/blog/a-fresh-look-and-feel)、[Native UI component guidance](https://developers.raycast.com/api-reference/user-interface) | 高频工具可根据真实任务收紧呈现，在保留核心行为时做减法；选择适合内容的列表、网格、详情或录入表面，共享原生控件，先呈现有效内容而不让等待占据界面。Nearpane 保持自己的直接鼠标入口、双板结构和无中转工作方式，不复刻启动器。 |

这些资料仅用于建立有依据的审美参照，未将第三方界面、图像或品牌导入 Nearpane。原始产品文章和文档会演进，遇到新任务可针对具体问题重新校准；不为凑参考数量维护大而全的外部图库。

## 既有实现与安装包的对应关系（历史来源记录）

以下记录解释旧资产的实现与打包来源，不将旧设计重新列为当前品牌权威，也不表示新蓝色方案已完成安装包集成。

**2026-12-05 接入更新：** 当前 `Resources/Nearpane.icns` 和 `prepare-app-icon.py` 已切换到蓝色生产清单；以下 v2 ICNS 描述仅说明旧成品的来源。主应用和共用打包路径的助手由同一个资源入口生成，校验仍覆盖全部 10 个尺寸。已发行包的采用状态通过其内置来源记录确认。

- [正式视觉规范](../NEARPANE-VISUAL-AUTHORITY.md) 继续规定默认宽高、持久 WorkRect 和按显示器独立设置。图示改进材质与层次，不授权重排真实窗口、不把图示窗口当成系统事实。
- 主界面完整形态继续无标题、无 Logo、无 Header。App 图标用于 Finder、应用身份及现有图标级最小形态。
- [Resources/Nearpane.icns](../../Resources/Nearpane.icns) 由 v2 仅符号 PNG 以 macOS `sips` 缩放成 16/32/128/256/512 pt 的 1×、2× 资源，再将这些 PNG 无损封装为 ICNS。原生 `iconutil` 已成功解包全部 10 种表示；不依赖运行时 Python、网络或临时生成。
- 本机 `iconutil --convert icns` 初次组装返回 `Invalid Iconset`；保留失败日志后采用标准 ICNS PNG 成员封装。后者由系统原生解码器验证，未改变图形或放宽尺寸要求。
- [prepare-app-icon.py](../../scripts/prepare-app-icon.py) 在构建时核对原始/派生素材、ICNS 各尺寸和来源，复制到 App，并写入 `CFBundleIconFile`、图标 SHA、母图 SHA 与视觉版本。主 Debug/Release、foundation 与随包测试助手均走同一资源流程。
- P5.10 起的 Alpha 安装包检查同时核对主 App 与随包助手图标。旧 Alpha 回退包继续沿用其原签名和资源，不能为补图标重写旧安装包。

本次本地检查证实，P5.9 统一安装包没有 `CFBundleIconFile` 或图标资源，其最小形态通过系统取图时会使用通用 fallback；v2 补齐此安装包缺口。正确打包与 Finder 原生可见效果是两项证据，后者由最终候选的原生验收记录给出。

官网样图与另外两个独立产品的实机图可以用来比较质量，但不替换上面用户明确提供的权威原图。未经核实来源、版本与使用场景的图片不能写成已经采用的正式设计。
