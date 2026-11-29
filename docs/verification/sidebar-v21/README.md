# 侧栏 V2.1：原生材质与细节精修

**状态：本页范围内源码、候选应用、原生界面与逐场视觉复查通过。** 日期：2026-11-29（北京时间）。
[PR #25](https://github.com/haohongfei2001-png/nearpane/pull/25) · [当前设计权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md) · [macOS CI 运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46228265783)

本轮在已批准 V2 的容器关系上精修材质、语音阅读留距、横向时钟和截图预览。Saytile、LyricTile 及统一随手记保留原有结构；模块顺序、用户设置、Space 卡片尺寸及调度引擎资格不变。

## V2.1 材质精修时的运行外观

**版本范围：** 本页记录 PR #25 的材质与细节修正；原始图片及收据保留其受测版本。随后所有者明确的「模块原位板、待办按钮向下展开、无模块预览／放大页面」已由 [PR #26 当前原生验收](../inline-boards/README.md)覆盖，并完整继承本页的 V2.1 材质、尺寸、语音留距、时钟排版和缩略图修正。本页出现的旧收纳／模块预览交互不再是现行设计依据。

以下链接对应完整候选应用的原始 WindowServer PNG。材质应看完整桌面；近图用于检查控件、对齐与裁切。图片不替换背景、不后期重绘。

![日常三空间，浅色](a53db910/native/01-daily-three-spaces-light-desktop.png)

![横向完整形态，深色](a53db910/native/11-horizontal-full-dark-desktop.png)

| 场景 | 完整桌面 | 侧栏近图 |
| --- | --- | --- |
| 日常三空间，浅色 | [查看](a53db910/native/01-daily-three-spaces-light-desktop.png) | [查看](a53db910/native/01-daily-three-spaces-light-sidebar.png) |
| 日常三空间，深色 | [查看](a53db910/native/02-daily-three-spaces-dark-desktop.png) | [查看](a53db910/native/02-daily-three-spaces-dark-sidebar.png) |
| 无 Spaces，轻量工具 | [查看](a53db910/native/03-lightweight-tools-desktop.png) | [查看](a53db910/native/03-lightweight-tools-sidebar.png) |
| 完整组合，1 个 Space | [查看](a53db910/native/04-full-one-space-desktop.png) | [查看](a53db910/native/04-full-one-space-sidebar.png) |
| 完整组合，3 个 Spaces | [查看](a53db910/native/05-full-three-spaces-desktop.png) | [查看](a53db910/native/05-full-three-spaces-sidebar.png) |
| 完整组合，5 个 Spaces | [查看](a53db910/native/06-full-five-spaces-desktop.png) | [查看](a53db910/native/06-full-five-spaces-sidebar.png) |
| 完整组合，8 个 Spaces | [查看](a53db910/native/07-full-eight-spaces-desktop.png) | [查看](a53db910/native/07-full-eight-spaces-sidebar.png) |
| 完整组合，深色 | [查看](a53db910/native/08-full-dark-desktop.png) | [查看](a53db910/native/08-full-dark-sidebar.png) |
| 横向工具 | [查看](a53db910/native/09-horizontal-tools-desktop.png) | [查看](a53db910/native/09-horizontal-tools-sidebar.png) |
| 横向工具，语音暂停 | [查看](a53db910/native/09a-horizontal-paused-voice-desktop.png) | [查看](a53db910/native/09a-horizontal-paused-voice-sidebar.png) |
| 横向完整组合 | [查看](a53db910/native/10-horizontal-full-desktop.png) | [查看](a53db910/native/10-horizontal-full-sidebar.png) |
| 横向完整组合，深色 | [查看](a53db910/native/11-horizontal-full-dark-desktop.png) | [查看](a53db910/native/11-horizontal-full-dark-sidebar.png) |
| 歌词暂停 | [查看](a53db910/native/12-lyrics-paused-desktop.png) | [查看](a53db910/native/12-lyrics-paused-sidebar.png) |
| 有歌无歌词 | [查看](a53db910/native/13-lyrics-no-lyrics-desktop.png) | [查看](a53db910/native/13-lyrics-no-lyrics-sidebar.png) |
| 无歌曲 | [查看](a53db910/native/14-lyrics-no-song-desktop.png) | [查看](a53db910/native/14-lyrics-no-song-sidebar.png) |
| 大工作窗口，浅色 | [查看](a53db910/native/15-focused-window-light-desktop.png) | [查看](a53db910/native/15-focused-window-light-sidebar.png) |
| 同一大窗口，深色 | [查看](a53db910/native/16-focused-window-dark-desktop.png) | [查看](a53db910/native/16-focused-window-dark-sidebar.png) |
| 两个真实窗口并排 | [查看](a53db910/native/17-paired-windows-light-desktop.png) | [查看](a53db910/native/17-paired-windows-light-sidebar.png) |

## 本轮变化

- **中性玻璃。** 每块面板使用原生 `underWindowBackground`／`behindWindow` 材质，工具中性覆盖层为 58%，Space 空白为浅 18%／深 24%，统一受原有透明度控制。它们是默认透明度下的覆盖层 alpha，不是整个面板的最终不透明度。减轻重叠边线与阴影，间隙仍完全透空。
- **Space 只呈现真实窗口。** 不绘制桌面或采样桌面底色；窗口外区域使用同一套中性玻璃。完整显示器坐标、窗口比例与空白关系保留，不能为填满卡片放大窗口。16:9 默认卡片仍为纵向 240×142、横向 328.89×192 pt；数量增加先收纳工具，再滚动正常尺寸卡片。选中保持中性描边，可交互的未选中卡片悬停仅出现细边。
- **语音板对齐实际 Saytile。** 复制 30×26、捕获 54×26、声波 19.04×16.32 pt 均保留。捕获按钮圆角使用共享基线的 11.39 pt；展开正文左右留距 14.96、顶部 8.32 pt，补齐宿主没有的原生阅读器内距，底部控件位置不变。收纳形态、字号、行距及录音／复制行为未重画。
- **歌词保留成熟排版。** 核对已发布 LyricTile build 49 后确认，当前歌词 20 pt、medium 的实现一致；本轮不因截图分辨率、内容或悬停状态差异改变字重。暂停保留，无歌词使用既有紧凑控制，无歌曲撤下。
- **横向时钟改善层次。** 时间主体为 22 pt，本地化 AM／PM 字段为 12 pt 辅助文字，日期／第二时区为 12 pt。使用 Foundation 的日期字段识别，保留本地化顺序、12／24 小时制与无障碍完整读法；允许窄列自然换行，不强行缩成小字或增加装饰。共同厚度和 Space 尺寸不变。
- **截图预览防止旧小图覆盖。** 布局过渡中，较早的小尺寸异步解码可能晚于正常尺寸缓存命中返回。完整／收纳托盘现在只接受当前内容和尺寸请求的结果，撤下后拒绝迟到回调。共享缓存、截图捕获、附加和资料生命周期未改变。最终场景 04 原图已复查：标题、段落与代码行结构恢复清晰，三张图片均完整显示；与首轮明显模糊的结果相比，修正已体现在原生运行中。

材质选择之前使用[独立原生试片](material-study/README.md)比较了四种系统材质的浅／深色表现。**材质试片只用于选择参数，不是完整 Nearpane 产品截图，也不计入本页 18 个场景验收。** 最终判断以以上候选应用桌面原图为准。

## 验证与来源

| 项目 | 本轮结果 |
| --- | --- |
| 完整源码测试 | 1,048 个测试／169 个测试集全部通过（49.894 秒）；含真实缓存竞态与六语言时钟回归 |
| 完整 Host 构建、包完整性 | 通过；候选包校验值见汇总 |
| 原生 Workbench | 57 项检查、35 张原生截图通过 |
| 随手记 UI 与进程恢复 | 64 项 UI 检查、21 张原生截图；跨 6 个进程的恢复通过 |
| 桌面场景与原生窗口边界 | 18 个场景、36 张原始桌面／侧栏 PNG；全部图像就绪，实际窗口尺寸符合布局预算 |
| 实际窗口几何 | 15／16 为相同实际窗口，面积占显示器 71.5625%；17 两窗口等高、对齐、不重叠，实际间距 16 pt |
| 原图视觉复查 | 18 场景逐场检查；场景 04 清晰度和横向 AM／PM 层次已确认，无新的裁切或尺寸阻断 |

[汇总](a53db910/verification-summary.json) · [原始收据](a53db910/native/native-desktop-visual-receipt.json) · [SHA-256](a53db910/SHA256SUMS) · [环境与恢复](a53db910/environment.json) · [语音样例来源](a53db910/native/voice-fixture.json) · [文件与 artifact 对照](a53db910/collection-manifest.json)

测试分支提交为 `a53db910b06e7350c82757ae0e5820680844af94`。CI 实际编译 `4a24b9ab7ae5e88b660fdd17c4b7421226ba8560`，与分支具有相同完整源码树 `5374997ef56347549eb7c04f7982bd6d5b266979`。源码 artifact 为 `15297640065`，原生证据为 `15297133341`；完整摘要见汇总。之后只归档证据、更新权威及当前入口；[构建输入一致性](a53db910/publication-proof.json)记录与已测版本一致的所有非文档路径。

窗口来自单独签名、真实运行的原生文档应用，使用原创样例和实际捕获像素。15／16 的大窗口及 17 的并排窗口用于检查真实比例与材质；它们仍是 standalone 窗口预览，**不证明多个窗口属于同一 Spaces 工作组，也不证明跨应用调度通过**。语音输入和歌词状态为明确的隔离夹具，不使用麦克风或识别器，不据此宣称真实播放器验收通过。

本页证据来自 macOS 26.7.2、1920×1080、1× 的销毁式 CI 桌面，系统透明度正常；浅／深色为应用外观覆盖。1× 原图不能冒充 Retina 实机观感。四边、竖屏及既有状态检查继续按各自版本范围查阅[原 V2 记录](../sidebar-visual-v2/README.md)；[上一轮桌面精修](../sidebar-desktop-polish/README.md)保留历史，不代替本轮结果。源码、候选应用、原生运行与正式发行分别记录；本轮不替换日常安装、不发布正式版本。
