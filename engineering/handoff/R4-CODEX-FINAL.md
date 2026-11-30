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

### 产品集成

工作组卡片保留真实成员几何和原图比例，命中区/拖拽/AX 使用可见裁剪范围。立即的中性虚线反馈只表示请求已提交；原确认实线仍代表经过物理验证的活动组。反馈以请求 UUID 绑定，旧任务完成不能清除新请求。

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

## 4. 验收断点

本节由本轮最终回执补齐。源码与原生结论必须绑定确切 SHA；禁止把旧 475 项或旧 15/15 写成新增代码的 PASS。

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
