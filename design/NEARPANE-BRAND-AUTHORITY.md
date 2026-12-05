# Nearpane — App 图标与 Logo 品牌设计权威

**状态：所有者已选定的品牌设计依据。裁决日期：2026-12-05（北京时间）。**

上位规则见 [PRODUCT_CONSTITUTION.md](../PRODUCT_CONSTITUTION.md) 第 14 节。本文件规定品牌图形、App 图标与 Logo 的当前设计依据；侧栏及功能界面继续使用[现行产品视觉权威](NEARPANE-VISUAL-AUTHORITY.md)。

## 当前权威图

![Nearpane 当前 App 图标与 Logo 品牌设计权威](assets/brand-20261205/brand-reference-approved.png)

[查看完整校正图](assets/brand-20261205/brand-reference-approved.png) · [用户选定原图](assets/brand-20261205/brand-reference-original.webp) · [来源与校验清单](assets/brand-20261205/manifest.json)

所有者本轮裁决为：“保留这版的颜色和设计，只把图标上下居中。然后把生成的图片，写进 GitHub 作为图标和 logo 的设计权威。”

## 本次唯一调整

校正图由用户上传原图的像素直接平移取得，没有重新生成或矢量拟合图形。

| 项目 | 原图坐标 / 调整 |
| --- | --- |
| 画布 | 1536 × 864 px，保持原尺寸 |
| 目标 | 左侧白色 App 图标容器内的完整浅蓝＋亮蓝图形 |
| 平移 | 水平 0 px；垂直 −12 px |
| 彩色主体原边界 | x = 157…550，y = 274…580（含端点） |
| 彩色主体新边界 | x = 157…550，y = 262…568（含端点） |
| 白色容器上下边缘 | 约 y = 140、690；不将下方投影计入容器 |
| 校正后上下留白 | 各约 122 px；柔和边缘的测量误差约 1 px |

平移后露出的底部空白以原图同一白色容器内的干净区域补齐。检查确认：移动区域与原图对应区域逐像素相同；编辑区域以外逐像素相同；右侧小图形与 nearpane 字标逐像素相同。具体区域和校验结果写入 manifest。

## 固定的设计内容

- 以此图的两部分轮廓、相互比例、圆角、S 形白缝及衔接关系为准。
- 保留原图浅蓝与亮蓝的色彩、浓淡和渐变分布；不另行重配颜色或增加光效。
- 保留白色 App 图标容器及其呈现；保留右侧图形、字标和组合关系。
- 后续裁切、尺寸导出、矢量化和产品适配必须忠实还原此图。不得用重新生成的“相似图”或自行重绘的几何版本替换权威。
- 此图在 App 图标与 Logo 的品牌设计范围内取代旧黑色 n／橙色竖柱方案，以及本轮已被否定的 V3／V4 等重绘稿。旧文件仅保留历史和既有打包来源意义。

图像本身是视觉依据；未在图中明确给出的字体名称、精确色号或矢量参数，不应被猜测后写成所有者已批准的规格。

## 生产资源接入（2026-12-05 后续授权）

所有者随后明确要求统一实际产品的 Logo、应用图标与状态栏图标。当前接入采用同一权威图，保留其颜色、形状和字标：

- App：[`Resources/Nearpane.icns`](../Resources/Nearpane.icns) 包含 10 个 1×／2× 表示，16–1024 px；主应用、Debug／Release 和同一打包管线的助手使用这一资源。图形直接裁自权威像素，白色容器与透明外沿用于原生图标画布，未重新生成核心图形。
- 菜单栏：[`NearpaneMenuBarIcon`](../Sources/NearpaneUI/NearpaneMenuBarIcon.swift) 由同一双部件轮廓提取单色模板，保留 S 形衔接。18 pt 画布中图形宽 16 pt；白缝做 1 pt 的小尺寸光学校正。系统控制模板着色，名称与无障碍描述继续为 Nearpane。
- 官网：全部页面页眉、首页底部、favicon、Apple touch icon 与分享图片统一使用这一方案；完整 Logo 保留原图字标，不用系统字体重新拼写。
- 设置／关于等读取应用身份图标的表面随应用打包资源统一；已有功能模块的操作图标仍表达各自功能，不冒充新的品牌标志。

可复现导出入口为 [`generate-brand-assets.sh`](../scripts/generate-brand-assets.sh)，资源完整性见 [production-manifest.json](assets/brand-20261205/production-manifest.json)。[App 母版](assets/brand-20261205/production/nearpane-app-icon.svg) 内嵌批准的栅格图形，不宣称已经完成纯矢量重绘；[完整 Logo](assets/brand-20261205/production/nearpane-logo.png) 同样来自原图裁切。

菜单栏 1×／2× AppKit 离屏渲染和 ICNS 原生解包已通过；实际预览、检查范围及机器收据见 [原生图标检查记录](assets/brand-20261205/native-review/README.md)。

设计图不是原生运行截图。源码中的新资源用于后续构建；某个已发行安装包是否采用新图标，仍以该包的 `NearpaneVisualAssetRevision` 和实际发行记录为准。彩色品牌母图不改变侧栏无 Logo、中性主体等既定产品规则。
