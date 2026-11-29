# 侧栏 V2.2：按调度工作组呈现窗口

**状态：源码、原生桌面与原图复核通过。** 日期：2026-11-29（北京时间）。

**版本范围更新：** 本页记录 PR #30 的原受测实现，采用当时“工具先收紧”的空间预算。2026-11-29 最新[设计权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md)规定“正在使用的语音板 → 有截图或文件的托盘 → 正在使用的其他功能 → Spaces 空间缩略图 → 暂未使用的语音板与功能”；空间不足时的“缩小”仅指展开／收起状态和可见内容单元数量的变化（例如托盘两行收为一行），绝不是缩放界面；按钮、图标、文字、操作命中区和单个内容单元的正常尺寸不变。本页的连续视口收紧与旧优先级属于历史实现，图像及原始收据继续保留，不代表新规则已实现或验收。

[PR #30](https://github.com/haohongfei2001-png/nearpane/pull/30) · [设计权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md) · [产品定义](../../../PRODUCT_CONSTITUTION.md) · [本轮 macOS CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46249755871)

本轮把“一个调度空间中的一组窗口”确立为缩略图的主要设计与验收对象。常见单窗占满工作区、双窗平分；手动比例、重叠及更多成员保留真实布局。成熟的语音／歌词结构、原位工具板和共享中性玻璃继续沿用。

## 当前原生效果

图片来自完整候选应用和独立运行的真实 AppKit 文档窗口；保留 WindowServer 原始 PNG，不重绘、不替换背景。完整桌面用于看材质，近图用于核对边缘、命中与裁切。

![同组双窗平分，浅色](1f37dd89/native/19-group-two-halves-light-desktop.png)

![完整工具与三个工作组](1f37dd89/native/27-dynamic-three-groups-desktop.png)

![横向完整组合，深色](1f37dd89/native/21-group-horizontal-dark-desktop.png)

| 场景 | 原生图 |
| --- | --- |
| 单窗工作组 | [完整桌面](1f37dd89/native/18-group-single-work-area-desktop.png) |
| 双窗平分，浅／深色 | [浅色近图](1f37dd89/native/19-group-two-halves-light-sidebar.png) · [深色桌面](1f37dd89/native/20-group-two-halves-dark-desktop.png) |
| 手动 64:36、重叠 | [非等分](1f37dd89/native/22-group-manual-proportions-sidebar.png) · [重叠近图](1f37dd89/native/23-group-overlapping-windows-sidebar.png) · [实际重叠窗口](1f37dd89/native/23-group-overlapping-windows-desktop.png) |
| 同组三／四窗 | [三窗](1f37dd89/native/24-group-three-windows-sidebar.png) · [四窗](1f37dd89/native/25-group-four-windows-sidebar.png) |
| 八个工作组与自然滚动 | [完整桌面](1f37dd89/native/28-dynamic-eight-groups-desktop.png) · [滚动后](1f37dd89/native/28-dynamic-eight-groups-scrolled-sidebar.png) |
| 从八组滚动后回到三组 | [恢复结果](1f37dd89/native/28a-dynamic-three-after-scroll-sidebar.png) |
| 无 Spaces 的自然长度 | [变化前](1f37dd89/native/26-dynamic-tools-before-sidebar.png) · [恢复后](1f37dd89/native/29-dynamic-tools-restored-sidebar.png) |
| 原位截图方式 | [横向原位 2×2 操作](1f37dd89/native/21-group-horizontal-dark-capture-menu-sidebar.png) |
| 歌词 160 pt 受压视口 | [真实滚动后的控件](1f37dd89/native/28-dynamic-eight-groups-lyrics-viewport-sidebar.png) |

## 实现变化

- **一卡一组。** 已确认同组的成员共用一张画布、同一完整显示器投影；保留真实比例、位置、前后层级和边缘预留。默认双窗平分来自实际窗口布局，渲染器不强行重排手动布局，也不把不同组拼在一起。
- **正式读取器的层级来源修正。** 可见成员采用独立的系统 onscreen 前后顺序，缺少可信顺序时不发布伪层级。全量库存继续保留非显示成员和既有相对序，但不作为隐藏层级证据；不改变成员资格及调度事务。本轮另通过正式包内读取器只读核对真实重叠窗口。
- **窗口边界精修。** 真实窗口范围使用 2 pt 连续圆角和一个设备像素的中性细边，增强对比度沿用明确边缘。外框内 8 pt 留距；空白继续使用共享透明度的中性玻璃，无桌面截图、壁纸或桌面采样色。
- **缩略图保持正常尺寸。** 本轮 16:9、纵向 240 pt 侧栏中的 Space 均为 240×142 pt；增加组数只压缩工具的可见内容和滚动区域，不缩小卡片。
- **消除三组布局的 6 pt 裁切。** 其他工具收紧后，完整歌词视口可按真实差额由 192 连续让到最低 160 pt，内部成熟排版仍为 192 pt。940 pt 的完整组合／三组场景采用 186 pt 歌词视口，完整容纳 442 pt 的三个 Space；八组时为 160 pt，随后滚动。无 Spaces 回到正常高度，有歌无歌词仍为 104 pt，无歌曲不占空槽。
- **截图操作适应真实格子。** 四种方式在原相机格中排列；窄高格为 2×2，宽矮格为一行。顺序、图形尺寸和行为保留，命中区域扩大，不新增模块浮层。语音按钮与歌词播放结构继承已完成的成熟版本。

## 验证与来源

| 检查 | 结果与来源 |
| --- | --- |
| 源码测试 | 1,063 项、170 个测试组通过，包含 4 项 overview 顺序回归；原构建 run `46248045540` |
| 完整候选应用与既有工作台 | 完整 Host 构建／包校验通过；57 项原生工作台检查通过，同一原构建 run |
| 随手记及进程恢复 | 104 项原生 UI 检查、6 个进程恢复通过，同一原构建 run |
| 桌面视觉 | 不可变候选重验 run `46249755871`：36 个场景、72 张主原图、4 张补充检查图通过；本目录选入 19 张 |
| 正式读取器与原图 | 真实包内 overview reader 一次读取，当前物理窗口／生产结果／读取后顺序一致；原图独立复核通过 |
| 动态布局与可操作性 | 正常卡片尺寸不变；滚动后恢复、截图命中区、160 pt 歌词视口中的控制区通过 |

源码与工作台／随手记证据来自原构建，桌面证据来自对**同一 SHA-256 候选包**的独立重验，三份原始 ZIP 保持原样并分别记录来源。原构建的桌面步骤因验收重签破坏 helper 校验而失败，未将它记为整轮成功；修正运行器后，重新验证全部桌面场景。

[完整汇总](1f37dd89/verification-summary.json) · [原始原生收据](1f37dd89/receipts/desktop-replay/native/native-desktop-visual-receipt.json) · [原图清单](1f37dd89/image-manifest.json) · [SHA-256](1f37dd89/SHA256SUMS) · [受测代码与归档一致性](1f37dd89/publication-proof.json) · [原图视觉复查](1f37dd89/visual-review.md)

应用受测分支 `1f37dd89437f79357c6a7337f83ca679fd61c21d` 与编译 checkout `5b0c60a26ac50d2bcd94790616770d92f8447339` 的完整源码树相同。桌面重验 checkout `de3b18ea14cb20e9723c144312e9cb0e78bf92f8` 仅修改验收运行器的外层签名方式，所有应用构建输入相同；候选包摘要及全部 helper 字节均已重新核对。最终归档只增加证据、文档和当前入口，相对重验 checkout 的非文档输入保持一致。此前就绪时序、旧图、6 pt 布局、层级来源及验收重签问题的原始失败证据保留在[调查记录](investigations/README.md)，不计入最终通过数量。

**证据范围：** 本轮使用 macOS 26.7.2、1920×1080、1× 的销毁式 CI 桌面和真实窗口捕获；应用分别覆盖浅／深色外观，系统透明度正常。分组关系由显式 DEBUG 夹具提供，采用生产工作组渲染器，不能据此宣称真实引擎的分组、隐藏、恢复和焦点调度通过。语音和歌词为隔离样例；歌词滚动检查验证实际布局与可见性，未拥有播放器会话，播放／进度控件保持禁用，不代表真实播放验收。Retina、多显示器及竖屏继续以各专项证据为准。

本页替代旧的孤立窗口截图作为典型工作组的视觉验收入口；[原位板与随手记](../inline-boards/README.md)、[V2.1 材质](../sidebar-v21/README.md)、[原 V2 四边／竖屏](../sidebar-visual-v2/README.md)保留各自有效范围。本轮更新源码和规范，不替换日常安装、不正式发行。
