# 侧栏 V2：真实桌面精修

**状态：本页范围内实现与原生验收通过。** 日期：2026-11-29（北京时间）。[PR #24](https://github.com/haohongfei2001-png/nearpane/pull/24) · [当前设计权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md) · [macOS 运行记录](https://github.com/haohongfei2001-png/nearpane/actions/runs/46206509267)

本轮保留已批准的 V2 容器关系、Saytile 正文及控制位置、LyricTile 原有界面，以及主线刚完成的随手记纸面。主要修正控件细节、截图的重复底板和横向比例，并以完整应用的真实桌面捕获检查材质。

## 当前运行外观

以下为原始 WindowServer PNG，没有后期重绘、替换背景或修饰。材质以完整桌面图为准；单窗口近图用于检查控件和间距，不能替代背景透射判断。实际 Host 为 1920×1080，系统正常透明度开启；壁纸来自当前 macOS 安装。每张 Space 只合成实际捕获的窗口，窗口之外使用中性玻璃，保留完整显示器坐标与空白关系。

![日常三空间，浅色](affb7745/native/01-daily-three-spaces-light-desktop.png)

![横向完整形态](affb7745/native/10-horizontal-full-desktop.png)

| 场景 | 原生桌面 | 侧栏细节 |
| --- | --- | --- |
| 日常三空间，浅／深 | [浅](affb7745/native/01-daily-three-spaces-light-desktop.png) · [深](affb7745/native/02-daily-three-spaces-dark-desktop.png) | [浅](affb7745/native/01-daily-three-spaces-light-sidebar.png) · [深](affb7745/native/02-daily-three-spaces-dark-sidebar.png) |
| 无 Spaces，轻量工具 | [桌面](affb7745/native/03-lightweight-tools-desktop.png) | [细节](affb7745/native/03-lightweight-tools-sidebar.png) |
| 全部模块，1／3／5／8 个 Spaces | [1](affb7745/native/04-full-one-space-desktop.png) · [3](affb7745/native/05-full-three-spaces-desktop.png) · [5](affb7745/native/06-full-five-spaces-desktop.png) · [8](affb7745/native/07-full-eight-spaces-desktop.png) | [1](affb7745/native/04-full-one-space-sidebar.png) · [3](affb7745/native/05-full-three-spaces-sidebar.png) · [5](affb7745/native/06-full-five-spaces-sidebar.png) · [8](affb7745/native/07-full-eight-spaces-sidebar.png) |
| 完整形态，深色 | [桌面](affb7745/native/08-full-dark-desktop.png) | [细节](affb7745/native/08-full-dark-sidebar.png) |
| 横向工具／暂停语音／完整／深色完整 | [工具](affb7745/native/09-horizontal-tools-desktop.png) · [暂停语音](affb7745/native/09a-horizontal-paused-voice-desktop.png) · [完整](affb7745/native/10-horizontal-full-desktop.png) · [深色](affb7745/native/11-horizontal-full-dark-desktop.png) | [工具](affb7745/native/09-horizontal-tools-sidebar.png) · [暂停语音](affb7745/native/09a-horizontal-paused-voice-sidebar.png) · [完整](affb7745/native/10-horizontal-full-sidebar.png) · [深色](affb7745/native/11-horizontal-full-dark-sidebar.png) |
| 歌词暂停／无歌词／无歌曲 | [暂停](affb7745/native/12-lyrics-paused-desktop.png) · [无歌词](affb7745/native/13-lyrics-no-lyrics-desktop.png) · [无歌曲](affb7745/native/14-lyrics-no-song-desktop.png) | [暂停](affb7745/native/12-lyrics-paused-sidebar.png) · [无歌词](affb7745/native/13-lyrics-no-lyrics-sidebar.png) · [无歌曲](affb7745/native/14-lyrics-no-song-sidebar.png) |

播放与暂停在相同歌词位置、未悬停时可呈现相同阅读画面，这是现有 LyricTile 的行为；控制区别出现在悬停或紧凑控制区。四边、悬停及竖屏几何的既有检查仍见[初版 V2 记录](../sidebar-visual-v2/README.md)。

## 本轮精修

- 语音按钮保持复制 30×26、捕获 54×26。阴影限于底面，图形不随按下变淡；悬停和按压使用更轻的中性表面变化。
- 截图保留真实图片比例，去掉重复格子底板，减轻阴影；沿用 Riftlet 相机轮廓，区分图形尺寸与点击区域。
- 横向暂停语音自然宽度为 192 pt，达到实际空间压力时才收纳到 128 pt；随手记按当前内容分配 176／208／240 pt。语音正文与底部控制在方形面板中仍保持原有关系。
- 无 Spaces 的横向组合先使用可读宽度余量吸收少量溢出，再滚动；新增 992 pt 可用宽度的回归检查，修复时钟末端原先被裁切 8 pt 的问题。
- 内容增长时，窗口长度在下一次主线程更新中跟随最新布局。新增原生窗口 0 → 3 → 0 个 Spaces 的回归；每个桌面场景还检查实际窗口边界连续三个周期符合自然长度，拦住内部重排后仍被旧窗口裁切的情况。
- 16:9 显示器的 Space 卡片保持纵向 240×142、横向 328.89×192；数量增加先收紧、收纳工具，再滚动 Spaces。

## 验证与可追溯性

| 验证 | 结果 |
| --- | --- |
| 完整源码测试 | 1,045 个测试、168 个测试集通过 |
| 完整 Host 构建、包完整性 | 通过 |
| 现有原生工作台 | 57 项检查、35 张截图通过 |
| 随手记原生 UI 与数据恢复 | 64 项 UI 检查、21 张截图；跨 6 个进程的恢复通过 |
| 真实桌面 | 15 个场景、30 张桌面／侧栏原图；各场景全部观察窗口的真实图像均已就绪 |

[机器可读汇总](affb7745/verification-summary.json) · [文件 SHA-256](affb7745/SHA256SUMS) · [原生桌面收据](affb7745/native/native-desktop-visual-receipt.json) · [环境设置与恢复](affb7745/environment.json) · [背景原图](affb7745/environment-desktop.png) · [语音样例来源](affb7745/native/voice-fixture.json)

测试分支提交为 `affb7745e4d89c8e5401e5a523eafe0bf13e504d`；实际 CI 检出提交及各源码树、包校验值见汇总。随后归档图片与更新入口不改变已测构建输入。

窗口内容来自独立签名、真实运行的原生文档应用，文字为原创样例；图库继续使用生产捕获与呈现路径。语音输入、识别文本和歌词播放状态是明确的隔离夹具：不使用麦克风或识别器，不据此宣称真实播放器或其他应用的连续 Spaces 调度通过。浅／深色由应用外观覆盖呈现，桌面属于销毁式 macOS CI 环境；[Spaces PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 资格独立。

本次为源码与候选应用验收，未替换日常安装，未签名公证或正式发行。
