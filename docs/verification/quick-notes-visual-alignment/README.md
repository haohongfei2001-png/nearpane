# 随手记外观精修与侧栏 V2 对齐

2026-11-29。本文替代首版随手记的外观结论；[首版验收](../quick-notes/README.md) 继续保留原始数据迁移与功能证据。

> **验收更正：** 后续像素检查发现本目录 `04-many-tasks-narrow.png` 中一条待办的第二行被编辑器内部裁切，不能将其归为列表边缘的正常收纳。此前原生检查没有覆盖这条窄宽度换行正文。现已复用 V2 的 `OverlayScrollbars.swift`（`9cf9bff` 中原样文件）修正滚动条占宽，并补充真实正文视口检查；本目录截图暂保留为修正前证据，修正后的原生验收及替换图尚待完成。

## 交付边界

本次落实所有者给出的纸面式参考：正文优先，右下保留 checklist 与 plus，待办在同一张面板中连续排列。Notes 适应侧栏 V2；没有为它修改 V2 的设计权威、材质、圆角、宽度、模块间距、Spaces 优先级或全局布局。

产品实现位于 [PR #21](https://github.com/haohongfei2001-png/nearpane/pull/21)。[PR #22](https://github.com/haohongfei2001-png/nearpane/pull/22) 仅用于隔离的 V2 联合验证，不作为产品合并入口。V2 自身由 [PR #20](https://github.com/haohongfei2001-png/nearpane/pull/20) 独立维护。

## 最终外观与交互

| 区域 | 实现 |
| --- | --- |
| 空闲入口 | 正常高度 108 pt，两行轻量提示，书写区域可点击，没有模块标题、统计或空待办列表。 |
| 当前记录 | 16 pt 原生纯文本，附加行距 3 pt；自然多行输入，自动保存。 |
| 常用操作 | 28 pt 命中范围的 checklist 与 plus 位于正文之后、事项分隔线之前。前者直接创建待办，后者保留当前记录并开始下一条。 |
| 后置操作 | 悬停显示仓库入口；原生文字菜单提供转为待办、定位仓库、结束记录及已有计算操作，同时保留 AppKit 原菜单。 |
| 待办 | 14 pt 正文、中性圆形完成控件；没有第二层卡片。完成立即持久化，短暂淡化反馈后从当前列表撤下。 |
| 空间适应 | 正常高度按内容增长，上限 280 pt。横向或受压时调整内部视口和留白；更紧张时使用 V2 宿主已有的收纳入口及同资料浮层。 |
| 浅色与深色 | 直接使用共享 `SidebarTextColor`；面板的玻璃、圆角、透明度和阴影均由宿主提供。 |
| 主窗口 | 沿用唯一主窗口的统一仓库、视图筛选、搜索、编辑、复制、删除和类型转换。 |

正文测量与实际编辑器采用相同的字体、段落间距和内容宽度。样式更新保留选择与文字撤销，并在输入法组合文字结束后应用。记录与待办的类型转换继续使用原有记录身份。

## 构建与测试记录

Notes 的独立 main 基线 CI 完整通过；V2 联合候选的打包与原生验收通过，完整源码测试仍准确保留 V2 自身的失败结果。

| 范围 | 来源 | 结果 |
| --- | --- | --- |
| 最新 main 基线上的 Notes | `e3baa1bb16bd2df3a7f692cedc479bb721287e40`，[run 46194806531](https://github.com/haohongfei2001-png/nearpane/actions/runs/46194806531) | 整个 workflow SUCCESS；1,015 项测试／164 suites 通过；完整 Host 打包、53 项工作台原生检查、随手记输入、资料读回、正常退出、重启、SIGKILL 恢复及旧格式迁移均通过。旧宿主不支持的横向／收纳范围明确记为 NOT_AVAILABLE。 |
| V2 原始基线 | `4dccf2e13839dff828692c964f5b4a06337c46f0`，[run 46195586168](https://github.com/haohongfei2001-png/nearpane/actions/runs/46195586168) | 源码测试仍有 5 个失败测试、6 条失败断言；不具备整体通过结论。 |
| Notes 与该 V2 联合候选 | `104b72b6ab6bc9306ffc185c8a4a5bca3a005608`，[run 46195986039](https://github.com/haohongfei2001-png/nearpane/actions/runs/46195986039) | 1,040 项测试／167 suites；5 个失败测试、6 条断言与 V2 原始基线完全相同，没有新增失败。完整 Host 打包、57 项工作台原生检查、63 项 Notes 原生／状态检查及退出、迁移、异常恢复全部通过。 |

不能把联合候选的局部通过或“没有新增失败”写成整个 V2 产品测试通过。V2 的既有失败由其独立开发任务处理；本次不会改写其断言、设计或实现以获得绿色状态。

实际拍摄的 Actions 检出提交是 `7dd86fead9b6197870b4b666dc95d878188aea25`（PR 合并预览），完整 tree 为 `a0e1e31d402b90f5b890026b095a6f73984f75dc`，与联合候选 head 的 tree 完全相同。Notes 的两个视觉源文件也与独立通过 CI 的 `e3baa1bb` 完全相同。来源见 [运行摘要](run-summary.json)、[源码对照](source-test-comparison.json)、[权威边界核对](authority-boundary.json) 和 [原始回执](receipts/)。

Notes 自身的合并资格依据最新 main 基线的完整绿色 CI、上述原生交互／资料恢复，以及不改动权威的 V2 组合审查。联合验证分支不合入 main；V2 的独立合并由其原开发任务完成。V2 尚未进入 main 时，main 继续使用当时的宿主容器；本报告的 V2 场景图片始终标为联合候选，不能冒充 main 已经完成 V2 的证明。

## 原生画面与审查范围

以下 PNG 原样取自上述最新联合候选的打包 App。它们均通过原始回执 SHA-256 和 PNG 尺寸核对，见 [截图校验](capture-validation.json)。设计示意单独保留在 [quick-notes-states.svg](../../../design/quick-notes-states.svg)，不作为运行截图。

| 状态 | 原始运行图片 |
| --- | --- |
| 空闲入口 | [01-idle.png](native/01-idle.png) |
| 原生输入与光标 | [02-editing.png](native/02-editing.png) |
| 记录与待办共存 | [03-note-and-tasks.png](native/03-note-and-tasks.png) |
| 仅待办，无空白记录槽 | [tasks-only.png](native/tasks-only.png) |
| 多条待办，220 pt 窄面板 | [04-many-tasks-narrow.png](native/04-many-tasks-narrow.png) |
| 420 pt 宽面板 | [many-tasks-wide.png](native/many-tasks-wide.png) |
| 唯一主窗口记录仓库 | [05-library.png](native/05-library.png) |
| 语音、截图、歌词、Notes 与 Spaces 共存 | [06-full-sidebar.png](native/06-full-sidebar.png) |
| 同一真实桌面中的侧栏与 Notes 展开，浅色 | [full-sidebar-notes-expanded-light.png](native/full-sidebar-notes-expanded-light.png) |
| 同一真实桌面中的侧栏与 Notes 展开，深色 | [full-sidebar-notes-expanded-dark.png](native/full-sidebar-notes-expanded-dark.png) |
| 深色记录面板 | [07-dark.png](native/07-dark.png) |
| 顶部／底部横向 Notes | [horizontal-top.png](native/horizontal-top.png) · [horizontal-bottom.png](native/horizontal-bottom.png) |
| 临时工具工作台（原生 NSView 渲染，非 WindowServer） | [08-temporary-tools-workspace.png](native/08-temporary-tools-workspace.png) |

除表中明确标注的临时工作台外，上述图片均来自 WindowServer。整体浅／深色桌面图来自一次实际显示器截取，没有拼接侧栏与浮层。窄栏内部换行裁切见本报告顶部更正；它与外层列表滚动边缘露出下一项必须分别验收。

截图中的记录、歌词及窗口观察来自独立测试资料。实际桌面窗口及 Notes 展开入口是真实运行界面；这些资料不代表用户本人数据，也不证明外部播放器、真实窗口像素或 Spaces 调度已在本轮重新验收。

在云端 1024 × 768 桌面同时放置全部模块及两个 Space 预览时，宿主按 V2 规则收纳工具。完整桌面图片应同时展示收纳后的侧栏和通过真实入口展开的 Notes，不宣称所有模块均以常规展开高度同时容纳。临时工具工作台的可见原生 NSView 回退渲染单独标识，不当作 WindowServer 截图或实际系统全屏切换证据。

## 数据与生命周期

本次没有改变记录存储格式、迁移规则或模块配置语义。所有资料继续属于 Nearpane；自动保存、退出时落盘、异常进程恢复、旧资料无损迁移、停用后仓库访问与侧栏／仓库共享资料继续由现有实现负责，并在完整测试及原生运行中复验。

交付仅涉及源码、测试和验证资料；不生成正式版本发布，也不替换用户本机安装。
