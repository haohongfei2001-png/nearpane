# 随手记外观精修与侧栏 V2 对齐

2026-11-29。本文保留 PR #21 当时的源码、打包和原生验收；[首版报告](../quick-notes/README.md) 保留最初的数据迁移与功能证据。

**版本范围：历史证据，不是当前交互规范。** 所有者随后明确要求模块原位使用、待办由清单按钮默认向下展开、禁止模块放大／预览页面。本文的「checklist 创建任务」「待办默认可见」「收纳入口与模块浮层」及相应图片只说明旧版本，已由 [PR #26 原位板验收](../inline-boards/README.md)和[现行随手记规范](../../../design/QUICK-NOTES.md)取代。原始收据保持不变，不能用旧运行成功证明当前设计符合要求。

**当时结果：Notes 原 main 基线及 Notes + V2 联合候选的完整 CI 均通过；Notes 已更新到独立合入 V2 后的 main 基线。** 本目录图片为该轮窄栏裁切修正后的原始运行图片。此前发现的问题、修正及新增检查见下文；更早图片仅通过固定历史提交回查。

## 交付与设计边界

本次落实所有者提供的纸面式参考：正文优先，右下保留 checklist 与 plus，待办在同一张面板中连续排列。Notes 适应侧栏 V2；没有为它修改 V2 的设计权威、材质、圆角、宽度、模块间距、Spaces 优先级或全局布局。

产品实现位于 [PR #21](https://github.com/haohongfei2001-png/nearpane/pull/21)。[PR #23](https://github.com/haohongfei2001-png/nearpane/pull/23) 仅运行隔离的修正后联合候选，不合入 main；[PR #22](https://github.com/haohongfei2001-png/nearpane/pull/22) 保存修正前验证历史。V2 已由 [PR #20](https://github.com/haohongfei2001-png/nearpane/pull/20) 独立合入 main（`a6a21a0`）；本 Notes 分支继承这一主线，没有代办或改写 V2 的独立开发。该主线的产品源码、测试和构建脚本与固定的 `e72eb817` V2 基线完全一致，仅另有文档与证据归档。

| 区域 | 实现 |
| --- | --- |
| 空闲入口 | 正常高度 108 pt，两行轻量提示，书写区域可点击；没有模块标题、统计或空待办列表。 |
| 当前记录 | 16 pt 原生纯文本，附加行距 3 pt；自然多行输入，自动保存。 |
| 常用操作 | 28 pt 命中范围的 checklist 与 plus 位于正文之后、事项分隔线之前。前者创建待办，后者保留当前记录并开始下一条。 |
| 后置操作 | 悬停显示仓库入口；原生文字菜单提供转为待办、定位仓库、结束记录及已有计算操作，保留 AppKit 原菜单。 |
| 待办 | 14 pt 正文、中性圆形完成控件；没有第二层卡片。完成立即持久化，短暂反馈后撤下，仓库保留历史。 |
| 空间适应 | 自然高度上限 280 pt。横向或受压时调整内部视口及留白；继续收紧时使用 V2 宿主已有的收纳入口与同资料浮层。 |
| 浅色与深色 | 使用共享 `SidebarTextColor`；玻璃、圆角、透明度及阴影由宿主提供。 |
| 主窗口 | 沿用唯一主窗口的统一仓库、筛选、搜索、编辑、复制、删除和类型转换。 |

正文测量与实际编辑器采用相同的字体、段落间距和内容宽度。样式更新保留选择与文字撤销，并在输入法组合结束后应用；类型转换继续使用同一记录身份。

## 窄栏问题与修正

复查[修正前图片](https://github.com/haohongfei2001-png/nearpane/blob/ad7d6784a24b39e19a2ead793dc79bfa322c11ac/docs/verification/quick-notes-visual-alignment/native/04-many-tasks-narrow.png) 时，发现一项待办的第二行只露出约 3 px。这是编辑器内部裁切，不能归为外层列表边缘的正常收纳；此前检查没有覆盖这个窄宽度换行条件，因此撤回了该图片的视觉通过结论。

原因是系统传统滚动条占用了外层列表宽度，实际文字宽度小于行高测量使用的宽度。修正让 Notes 外层列表原样复用 V2 的 `OverlayScrollbars.swift`；两边的文件路径及 git blob 相同，没有私有分叉，也没有修改系统全局滚动条偏好。

新增的 `narrow-overflow-native-text-visible` 在真实 220 pt 面板上检查直接输入的待办与第一项溢出夹具：完整文字排版范围必须位于真实 `NSTextView.visibleRect` 内，包括祖先视图裁切，容差仅 1 pt。它不调整尺寸、滚动位置或文字来通过。修正后的独立基线和 V2 联合运行均通过此检查，当前 [04-many-tasks-narrow.png](native/04-many-tasks-narrow.png) 及[原生几何回执](receipts/joint/quick-notes-evidence/native/ui/narrow-overflow-text-visibility.json) 对应同一次新运行。外层列表仍正常滚动访问后续事项，不要求所有事项同时出现在视口内。

## 构建与测试

| 范围 | 精确来源 | 结果 |
| --- | --- | --- |
| V2 合入前 main 基线上的 Notes | `f87774c154644849f89fbf37dafb1b66105de86f` · [run 46198811943](https://github.com/haohongfei2001-png/nearpane/actions/runs/46198811943) | 完整 workflow SUCCESS；1,015 项测试／164 suites；Host 打包、53 项工作台及 55 项 Notes 原生／状态检查通过。旧宿主的横向及收纳范围明确记为 NOT_AVAILABLE。 |
| V2 原始基线 | `e72eb8170012d486a01b725a8f031ab02fc9ae16` · [run 46198304841](https://github.com/haohongfei2001-png/nearpane/actions/runs/46198304841) | 完整 workflow SUCCESS；1,039 项测试／166 suites。其旧分支的六条失败由独立 V2 开发修正，旧失败记录不再作为当前结论。 |
| Notes 与该 V2 联合候选 | `ef2ccb2d61c871eaa76286ba8726cc40519126da` · [run 46199299904](https://github.com/haohongfei2001-png/nearpane/actions/runs/46199299904) | 完整 workflow SUCCESS；1,040 项测试／167 suites；Host 打包、57 项工作台及 64 项 Notes 原生／状态检查通过。 |

两次新运行都完成了实际输入、同身份转换、仓库操作、自动落盘、正常退出及独立进程重启、精确 SIGKILL 中断恢复、旧格式迁移及重复启动。原生／状态检查数量包含明确标记的夹具建立和资料读回，并非全部为鼠标交互项。原始进程回执保留各自状态，没有将 `READY_FOR_SIGKILL` 改写成通过。

实际拍摄的 Actions 检出提交为 `33b3f12911f7b312b12750cb26c29caaf7c08714`，tree 为 `05cf1fc30c18f344fbad542801abb6ff5b5eea1a`，与联合候选 head 完全相同。Notes 的视觉源文件与独立通过 CI 的 `f87774c1` 完全相同；V2 权威文档、设计资产、全局布局及材质与所固定的 V2 提交完全相同。见[运行摘要](run-summary.json)、[源码结果](source-test-comparison.json)、[权威边界](authority-boundary.json)及[原始回执](receipts/)。

Notes 的最终集成以 `a6a21a0` 为 main 基线；该集成的 Sources、Tests、依赖、脚本和 workflow 与已通过的联合候选完全相同。图片来源仍准确标为联合候选，最终分支另由 PR #21 的完整 CI 确认；不把 PR head、Actions 合并预览或图片来源混写成同一个提交。联合验证分支只用于验证并在完成后关闭、删除。最终证据归档不改变上述已测试产品源码。

## 原生图片与审查范围

本目录保存 28 张未经编辑的 PNG，其中 21 张为本轮 UI 状态，其余为退出、恢复及迁移过程。每张均核对原始回执 SHA-256、PNG 尺寸与清单，见[截图校验](capture-validation.json)。[状态设计稿](../../../design/quick-notes-states.svg) 单独保留，不作为运行截图。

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
| 完整实际桌面与 Notes 展开，浅色 | [full-sidebar-notes-expanded-light.png](native/full-sidebar-notes-expanded-light.png) |
| 完整实际桌面与 Notes 展开，深色 | [full-sidebar-notes-expanded-dark.png](native/full-sidebar-notes-expanded-dark.png) |
| 深色记录面板 | [07-dark.png](native/07-dark.png) |
| 顶部／底部横向 Notes | [horizontal-top.png](native/horizontal-top.png) · [horizontal-bottom.png](native/horizontal-bottom.png) |
| 临时工具工作台，原生 NSView 渲染 | [08-temporary-tools-workspace.png](native/08-temporary-tools-workspace.png) |

27 张图片来自 WindowServer，包括两张一次实际显示器截取的完整桌面，没有拼接侧栏与浮层。1 张临时工具工作台图片为可见生产窗口的原生 `NSView.cacheDisplay` 回退渲染，明确不作为 WindowServer 截图或实际系统全屏切换证据。

云端实际桌面为 1024 × 768。在同时放入全部工具和两个 Space 预览时，V2 优先保留 Spaces 正常几何，收纳工具；完整桌面图展示收纳后的侧栏及通过真实入口展开的 Notes，不宣称所有模块都以常规展开高度同时容纳。

截图中的记录、语音、托盘与歌词内容来自独立测试资料。界面是真实打包 App 的运行结果，Spaces 是生产表面的几何观察夹具；本轮没有把这些内容当作真实外部播放器、麦克风识别、外来窗口像素或 Spaces 隐藏／恢复调度的验收，也没有验证多块物理显示器或真实原生全屏进入／退出。

## 数据与生命周期

本次不改变记录存储格式、迁移规则或模块配置语义。资料继续属于 Nearpane；自动保存、退出落盘、异常进程恢复、无损迁移、停用后仓库访问及侧栏／仓库共用资料继续复用既有实现，并在新运行中复验。

交付涉及源码、测试和验证资料；没有发布新的正式版本，也没有替换用户本机安装。
