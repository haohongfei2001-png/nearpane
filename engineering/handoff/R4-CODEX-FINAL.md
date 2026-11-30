# R4 空间调度：统一最终接续入口

> 本轮开发进行中的持久断点。最终交付前更新为已停止，并填写确切代码与验收 SHA。
> 只使用本文件作为本轮接续入口；历史证据保持其原版本范围。

## 1. 范围与基线

- 原 PR：https://github.com/haohongfei2001-png/nearpane/pull/16
- 唯一开发分支：`pro/independent-stage-engine-20261126`。
- 本轮起点：`0c4ec763e1d537075d372c6035814865dcc5f12e`，原 PR OPEN/DRAFT。
- 本轮吸收的统一宿主主线：`b17c1fd27de0cecf340ce79f0a51baa565dacffd`。
- main 已通过增量合并进入原开发分支；保留统一主窗口、模块、V2.2 侧栏和当前产品宪章。
- PR #27 的 `release/0.0.0-public-20261129`、0.0.0（101）候选、签名、公证、官网及更新源独立；本轮不更新这些入口。
- 开发状态、源码回归、原生运行和正式发行资格分别记录；当前整体 R4 资格仍为 FAIL。

## 2. 已固定的技术决策

继续使用独立 hidden-Space 引擎。普通窗口的原 AX receiver、进程 birth、CG window ID、生命周期、双向 Space membership 和 scope/owner 共同约束写权限。Swift coordinator 组织选择及 WAL；Rust/C worker 保持实际隐藏/恢复和租约；原 Guardian/异常归还机制不被显示反馈替代。不得重新研究或复活 Corner 停放、壁纸遮罩、Native/Virtual 双引擎、原生与 Nearpane 双缩略栏路线。系统三指手势继续原生处理。

### 性能关键路径

本轮已有受控数据证实目录重读和事务串行成本是主要优化对象。不能将日志开销、UI 发布耗时、外部双确认和全部事务耗时混为一谈。

已实现 warm activation 重排：已成功启动的同一 Spaces owner 在初始完整观察之前执行新的 native HEALTH，然后只取一次新的完整 witness。只在同一 scope/nativeID/generation 的单次 receipt 被同步消费时，省去重复的启动后 witness。初次启动、恢复、换 scope、失效 owner 保留原路径；每个写入的原生前置检查和物理确认保持。任何另一次读取的开始或结束、冻结、权限和输入失效均作废 receipt。

已实现相邻 post-write witness 的目录边界共享：`D1-P1-D2 / D2-P2-D3` 替代 `D1-P1-D2 / D3-P2-D4`。只在正常 HIDE/SHOW 已成功写入、原 metadata scope、原 producer/epoch/reservation、完整目录、精确 owner/receiver/lifetime/claim/lease/输入/拓扑均一致，且原生目录完成不超过 100ms 时一次性消费。每个 P 仍重新读取原 AX receiver 的物理状态、焦点、成员关系并取新的 closing directory。所有 writer 在原生准备前撤销边界；并发、取消、失败、特殊读取、最小化、恢复和 scope 结束均不复用。它不缓存物理确认，也不延长授权寿命。

六阶段测量复用现有外部物理轮询和导航事件，不新增 OS 查询或等待。`selection-timing.json` 分开记录请求接受、首次观测变化、目标组可用、双物理确认、任务及 retained activity 结束、队列等待。`feedbackPresented` 没有 compositor 证据时必须是 null；请求被模型接受不等于画面呈帧。首个物理观测是时间上界，不宣称捕捉到实际动画首帧。事务任务结束也不代替全局 WAL/Guardian 清理证明。

关键位置：

- `Sources/NearpaneCore/StageWindowEngine.swift`：warm preparation、原生命令、单次授权、最小化退休 scope。
- `Sources/NearpaneCore/StageGroupCoordinator.swift`：选择事务、持久化、最小化恢复、完整确认。
- `Sources/NearpaneUI/StageWindowEngineWitness.swift`：目录、原接收方物理证明和完整窗口组状态。
- `Sources/NearpaneUI/CurrentDesktopWindows.swift`：管理观察与显示发布隔离、metadata scope。
- `Sources/NearpaneUI/NativeSidebarNavigation.swift`：连续选择、队列和任务收尾。

### 最小化和工作区

`d9031822` 已证明 clear-min 原生动画会让 usable height 679→680→679，而物理显示器、缩放、旋转和 Space 模式不变。本轮只给已确认的原最小化退休事务保留精确的“原工作区返回”，不增加通用 epsilon 容差。

暂缓通知本身不提升权限。原对象、owner、命令与 metadata scope 均须有效；原内部 post-HIDE 与后一次完整样本须证明相同隐藏结果、旁观窗口、焦点、层级和工作区；native HEALTH、WAL 与所有组绝对布局持久化完成后，才同步提升拓扑。未证明的返回在 scope 结束时交还原系统接管路径。继续抖动或真实物理拓扑改变仍拒绝。

已恢复并审核上一轮未提交的有效修改：末 HIDE final-read 前绑定原最小化观察，避免 screen 通知先于 AX 通知导致无条件撤权；CG 描述缺失的最小化原窗口归还仍要求真实 AXMini、原身份和完整双向 membership，不以 nil 当成功。

复核补齐了已确认 AX notice 没有可见 baseline 的正常退休：仅在完整显示器拓扑与 separateSpaces 完全不变时允许，整次退休保持该限制，不能申请 usable-area 反转权限。仍要求新完整 minimized 样本、两次 post-HIDE 确认、native HEALTH、WAL 和布局提交。

新原生首因收敛后，`98f2bce1` 为原 retirement HIDE 增加了最多一次完整只读重采样：只有 HIDE/READBACK 已成功、原事件/owner/metadata/baseline sequence/window/lifetime/member/frame 全一致，而第一次分类仅因目标仍 onscreen 或全局焦点仍是自身尚未收敛时才进入。失败样本不计入两次成功确认；通用 incomplete、身份、权限、所有权、布局及其他窗口异常不重试。期限沿用原 HIDE_MINIMIZED ticket 的 3000ms，Swift 在原 submit 之前保守捕获起点，读前读后均检查原 current 与期限，不能续期。没有 sleep、新写入或删除最终 global visible-focus 守卫。`850db1e2` 仅把该次已读事实加入原 rejection，方便一次重读后仍失败时直接定位；此修复的 Mac/原生结果在最终回执填写。

### 产品集成

工作组卡片保留真实成员几何和原图比例，命中区/拖拽/AX 使用可见裁剪范围。立即的中性虚线反馈只表示请求已提交；原确认实线仍代表经过物理验证的活动组。反馈以请求 UUID 绑定，旧任务完成不能清除新请求。

按现行视觉权威接入真实使用状态：当前语音会话和编辑保持最高优先级，历史文字本身不永久占用；截图或文件托盘有内容时受保护；笔记明确结束、删除当前记录或收起最后任务面板时只在真正空闲后让位。先收纳空闲模块，再减少可见 Spaces 数并滚动；托盘只做整行/列离散收纳，正常按钮、字体、单元尺寸和窗口比例不缩放。保留成熟歌词 192/104pt 及显式待办展开语义。

Mac CLT 6.4 未提供 SwiftUIMacros 插件，统一宿主新增视图已统一采用既有公开 `State<T>` 属性包装器别名；这是等价编译兼容修复，没有变更第三方 pin 或视图行为。

最终生产路径复核还修复了横向 `DesktopSurface.windowList` 将多张可见组错误限制为单卡宽的问题。共用 `SpacePreviewCardStrip` 后，横向按完整 HStack 自然宽进入外部滚动，纵向继续固定单卡宽；新增测试直接挂载该生产容器并附加 held 卡，检查四边 1/2/3 个可见组的真实 fitting size。

## 3. 已有真实性能证据

原生 run https://github.com/haohongfei2001-png/nearpane/actions/runs/46307261266 已完成；此前 PR 中“尚无代码提速结果”的说法已过时。

原始与可重放资料：[`cloud-0c4ec763`](../verification/independent-stage/cloud-0c4ec763/README.md)。

| 指标 | d9031822 | 0c4ec763 |
| --- | ---: | ---: |
| 暖切换：外部按下至双物理确认，中位数 | 1691.058 ms | 1305.763 ms |
| 暖切换 p95/最大值 | 2070.714 ms | 2801.650 ms |
| 冷切换双确认中位数 | 2576.041 ms | 2250.381 ms |

ABBA 四轮各 10/10；每版本暖样本 18、冷样本 2；全部严格清理通过。中位数下降 22.784%，尾部变差。此为原 `0c4ec763` 的受控改善，不是本轮新增代码的测量结果。VirtualMac2,1 / macOS 26A434 / SIP disabled 的结果不能代替实体 Mac 资格。

同次暖切换常见 13 witness / 26 目录 / 39 逐窗物理读取。candidate witness 累计中位数 969ms，其中 opening+closing directory 约 651ms；这些相加只在相同范围适用，permit、native 与总阶段有嵌套，不重复计入。原生 session query 本身只有几毫秒；主要时间不能再归因于日志或 session 查询 CPU。

六阶段报告须分别保存：输入到即时反馈、首次观察到真实变化、完整目标组可用、双物理确认、任务及 retained-tail 全收尾、下一输入的排队时间。没有屏幕呈帧或更早物理观测时记为未知，不把较晚的确认时间称为首帧。

### 本轮新代码的受控结果

[ABBA run 46390436701](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390436701) 已成功。A 为 `37efb713`（原 0c4 加相同测量/精确成员入口），B 为 `f6a0493e`；同一 VirtualMac2,1、同次 boot、macOS 26A434、SIP disabled、Release、diagnostic trace、无外部堆栈采样，四轮各 10/10，全部严格清理通过。每组 18 warm、2 cold，comparison=COMPARABLE，不授予正式产品资格。这是本轮完整代码变化的净效果，不能分别给 warm 重排、目录共享及宿主集成分配因果百分比。

| 暖切换指标 | A 中位数 | B 中位数 | A p95 | B p95 |
| --- | ---: | ---: | ---: | ---: |
| 点击到反馈真正呈帧 | 未测得 | 未测得 | — | — |
| 首次观察到窗口变化 | 421.654ms | 284.968ms | 679.930ms | 380.187ms |
| 首次完整目标组可用观测 | 1187.828ms | 840.795ms | 1866.358ms | 981.289ms |
| 完整双物理确认 | 1259.505ms | 920.927ms | 1952.844ms | 1051.875ms |
| navigation job 及 retained activity 全收尾 | 1469.615ms | 1020.769ms | 2382.601ms | 1203.546ms |
| 输入接受到 dequeue | 0.388ms | 6.658ms | 24.544ms | 9.762ms |

双物理确认中位数下降 338.578ms（26.882%），目标可用观测下降 347.032ms；尾部本次也改善。输入队列中位数反而增加约 6.27ms，不能隐藏该变化。此输入节奏不是高频压力测试。冷切换双确认中位数 2738.458→1506.268ms（每组只有两次）。普通组完整可用仍未达到 200～300ms；不能把 285ms 的首次变化观测当作整个组已可使用。

## 4. 验收断点

本节由本轮最终回执补齐。源码与原生结论必须绑定确切 SHA；禁止把旧 475 项或旧 15/15 写成新增代码的 PASS。

- `c219dd34` 加精确 `69e6967d` package 访问级别修复：Mac 定向 115 项通过，覆盖 warm 准备与首两批最小化修复。
- `80ad3ed2` 集成编译失败于上述缺失 SwiftUIMacros，未执行测试；`26797d09` 修复后编译通过并运行 179 项／13 suites，其中两项参数化测试产生 25 条问题：浮点精确相等，以及并发测试调度导致测试时钟越过生产 100ms。测试修复为 `18a169a7` 和 `fb70968e`，没有放松生产几何或有效期。
- `f6a0493e` 的 CI：Rust 198 通过，Swift 499 通过/1跳过，FFI/worker/source checks 全通过，完整 Release 宿主与资源打包通过。运行：[full](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390443757)。
- 同次 full：native engine 全部检查（包括初始及循环后黄色最小化）通过；R4 前 15/15 真实切换、组合、拆分及指定成员焦点通过，第 16 次 yellowButtonRestore 失败。三扇窗口最终两次独立归还确认通过，worker/创建桌面清理通过。整体 FAIL，后续生命周期没有执行，不得算通过。
- 新失败首因早于 restore 点击：原 AX notice→679/680 拓扑提升已完成；原 retirement HIDE/READBACK 成功，native clear-min 两次完成约 612ms；首次 Host post-HIDE 的目标窗口 physical classification 抛 incomplete。约 871.046s 的失败导致安全接管，871.428s 才发出 restore。它不是旧 d903 的无条件 680→679 提前撤权；当前原始成功物理日志缺少 onscreen/focus 值，须按精确上下文处理，不能删除 hidden/global-focus 守卫。
- `f6a0493e` 本机 full 模块编译通过，277 项/27 suites 中仅原生窗口尺寸等待测试有一次超时；`e0e34a0c` 的最终 UI 定向回归 15 项/4 suites 全通过，包含该窗口尺寸重排、四边生产卡片容器、浮点几何和目录边界全部参数。原失败仍保留。
- Python：分段计时 8、受控比较 14、生命周期 runner 18 项通过；旧证据重放核实 40 个间隔和每版本 18 个 warm 样本。
- 测量专用 control：`test/r4-control-20261130` / `37efb713b2935ae16ada042007b4a77f0d72cf09`，为原 `0c4ec763` 加相同精确成员选择修复和测量代码，不是新产品开发分支。与本轮候选的 `IndependentStageAcceptance.swift` blob 均为 `c3999823348a4e4e8f502e746106850161420683`。

已修复的验收入口缺陷：`IndependentStageAcceptance.selectR4` 在物理组已恢复但显示尚未发布时，曾只生成 singleton 按钮 ID，永久遗漏组内精确成员按钮。现在从原已验证 R4 display/native home 和 PID/window 构造精确成员 ID；仍不允许以整个组按钮替代指定成员，外部原进程与物理双确认门槛不变。

## 5. Codex 最终接续顺序

1. 读取本文件与最新 `PRODUCT_CONSTITUTION.md`、`design/NEARPANE-VISUAL-AUTHORITY.md`；核对 PR #16 HEAD。不要重开主开发分支，不覆盖 main 或 PR #27，不启动新的技术路线研究。
2. 复用本轮确切源码/构建证据，只重跑最终代码影响的项目。原始失败先按首因分析，不能用后发错误替换首因。
3. 在授权实体 Mac 与隔离资料中取得分段性能，确认实际 GUI 反馈及第一帧；执行最终未通过的黄色最小化/恢复、连续选择、窗口组合与生命周期。已有同 SHA 的有效通过结果不无条件重复。
4. 完成窗口最终归还、正常退出、异常退出与重启恢复；证明原窗口可访问、WAL 空、leases 释放、原 worker 终态和 Guardian 一致。清理未确认时停止后续原生操作。
5. 检查正式统一侧栏的真实工作组、单/双/多成员、层级、四边与受压滚动；模块使用状态和收起不缩放须依据当前实现与实际操作，不拿历史设计图代替原生结果。
6. 全部必要门槛满足后将原 PR 增量合并到当时最新 main；如果 main 又变动，只增量解决冲突并做受影响回归。使用后续正式版本号/递增 build，不覆盖 0.0.0（101）的冻结或已发行成品。
7. 按仓库既有完整构建、签名、公证、staple、安装/升级保留资料、官网与自动更新流程发行。只有相同签名成品及真实更新验证通过才公开推送；不通过修改 qualification 常量伪造通过。

剩余问题、确切执行命令、最终源码 SHA 和本轮停止原因在最终提交补齐。
