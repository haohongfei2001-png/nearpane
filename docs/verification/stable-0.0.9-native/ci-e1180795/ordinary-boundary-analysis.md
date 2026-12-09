# e118 ordinary-boundary：Mission Control 退出阻断的只读分析

## 结论与资格边界

原回执保持 **BLOCKED**。本次直接阻断发生在真实 Mission Control 退出后的 `await_ordinary()`，不是窗口避让几何或恢复日志断言失败：第一次 Escape 被测试辅助程序提交后，Dock 在连续 18 次观察中仍暴露 `mc`；清理阶段第二次 Escape 后约 0.775 秒恢复 `ordinary`，下一次观察也保持 `ordinary`。

因此可以把已知阻断范围收窄到 **原生概览退出动作未完成、驱动无法确认完成**。现有证据没有显示 Nearpane 避让回归，但也不足以断言首次 Escape 未生效的底层原因，不能把整项改成 PASS。原场景后续的 Mission Control 返回几何断言、最小化窗口下正常退出分支尚未执行；清理成功不能替代它们。

这是 `e1180795f388bce091b349bdb7a1e8d8b6417110` 的 **ad-hoc engineering candidate**，0.0.9（129），不是后来本机 Developer ID 签名 Release 的证据。原环境回执为 `Version 26.7.2 (Build 25G332)`，Host PID 31696、自有目标 PID 31585、Apple 签名 Dock PID 322。

## 原件与保全

- [原执行 run 48246897550](https://github.com/haohongfei2001-png/nearpane/actions/runs/48246897550)，原 artifact `16257787262`，原 ZIP SHA-256 `72a01be5c92b09ed908b0538d026138acaefd21204c6de138f5e0312e1f34948`。
- [纯提取 run 48253087716](https://github.com/haohongfei2001-png/nearpane/actions/runs/48253087716)，小 artifact `16258863765`，74,157 字节，ZIP SHA-256 `684c049ce02da5a6fd55b2f4d5bdc3f18e883875e06733efc2a8682d76591864`。
- 一次下载小 artifact 后，已核对其完整 ZIP 哈希，并核对提取清单中全部 114 个原件的字节数和 SHA-256：111 个编号阶段 JSON、原回执、两个空日志。没有下载或重试原 45 MB 包，没有重跑测试。
- `ordinary-boundary-original/` 保留 50 个必要原始运行 JSON 以及原提取清单；均按原始字节复制。完整来源清单在 [extraction.json](ordinary-boundary-original/extraction.json)，本次保留文件清单、哈希及派生时间线在 [ordinary-boundary-analysis.json](ordinary-boundary-analysis.json)。
- [原回执](ordinary-boundary-original/receipt.json) 保持原状。未修改产品、驱动、ISSUE_CENTER 或 Git refs。

## 实际顺序

以下时间使用原生辅助程序记录的系统 uptime，所有值来自原件；不是再次执行的结果。

| 阶段 | 原件及读数 | 能证明的范围 |
| --- | --- | --- |
| 普通桌面避让 | `012-production-journal.json`、`013-observe-target.json` | 两个自有窗口实际避让，AX 与 WindowServer 一致；正确原始坐标已保存，`pendingFrames` 为空。 |
| App Exposé 进入 | `018-enter-overview.json`，uptime 1155.516，AXShowExpose 返回 0 | 真实概览进入；进入前前台是自有目标，无外部普通窗口。 |
| App Exposé 退出 | `038-exit-overview.json`，Escape uptime 1157.080；`040`、`041` 均为 ordinary | 完整往返及返回后几何、恢复记录检查通过，原回执也保留该 PASS。 |
| Mission Control 进入 | `050-enter-overview.json`，uptime 1161.077；`051` 随后读取 exposed / mc | LaunchServices 启动真实 Apple Mission Control 后，实际概览被观察到。 |
| Mission Control 内观察 | `053/056/059/062/065/068-production-journal.json`，六份与初始管理日志完全同字节；`054/057/060/063/066/069-observe-target.json` 的 AX 几何保持已应用值 | 保存的原始几何没有被概览重排覆盖，窗口逻辑位置保持避让值。WindowServer 的概览缩略图坐标不同是系统展示状态，不能当成窗口被错误改写。 |
| 第一次 Mission Control 退出 | `070-exit-overview.json`，Escape uptime 1162.914 | 只证明辅助程序调用了事件提交接口。 |
| 退出未完成 | `071` 至 `088` 共 18 份 Dock 原始读取，均 exposed / mc；最后 uptime 1175.521，距首次退出提交约 12.607 秒 | `await_ordinary()` 未得到连续两次 ordinary，因此原测试抛出 Blocked。并非进入失败，也不是后续窗口几何断言失败。 |
| 清理退出 | `089-exit-overview.json`，Escape uptime 1175.599；`091` uptime 1176.373、`092` uptime 1177.115，均 ordinary | 清理的第二次退出有效；首次场景结果继续保持 BLOCKED。 |
| 清理恢复与退出 | `102` 经真实设置关闭避让；`104` 恢复日志为空；`106` Host kernel exit waitStatus=0；`111` 自有目标最终 AppKit 几何与初始一致 | 清理完成、没有手工 AX 改回窗口或编辑 journal。最终 AppKit 几何不能冒充原场景未执行的独立 AX/CG 返回断言。 |

原始两窗的 Quartz 几何分别为 `[0,31,1024,674]`、`[70,101,954,514]`；避让后分别为 `[0,31,778,674]`、`[0,101,778,514]`。目标夹具记录 `geometryMutatorsAfterInitialPlacement = 0`。最终事件历史在概览阶段没有新的真实窗口 resize/move；后续 resize/move 对应显式关闭避让后的恢复。

## 驱动的发键、焦点与 modifiers

核对的是 [e118 原始 native helper](https://github.com/haohongfei2001-png/nearpane/blob/e1180795f388bce091b349bdb7a1e8d8b6417110/scripts/acceptance/public-boundary-107-native.swift) 与 [同一提交的 Python driver](https://github.com/haohongfei2001-png/nearpane/blob/e1180795f388bce091b349bdb7a1e8d8b6417110/scripts/acceptance/public-boundary-107.py)。本地读取的 native helper SHA-256 为 `4ec58b2ee7167f0d60d617775a9e5eba592cb446f2d7c9f08b5c045f1eb57f07`，与原回执内记录完全一致。

`exit-overview` 创建虚拟键码 **53** 的 down/up，两个事件的 `flags` 都显式设为零，然后紧邻调用 `post(tap: .cghidEventTap)`。这是全局 HID 事件入口，不是向 Nearpane Host 或某个 PID 定向发键。down 与 up 之间没有按住间隔，也没有收件端处理回执；返回的 `issued: true` 不能说明 Dock 已接收或处理 Escape。

每次进入和退出前，`inputReady()` 都要求当前控制台已解锁、AX 和 post-event 权限可用、没有鼠标按下，且 shift/control/option/command 修饰键集合为空。退出还要求已观察的概览 marker 正确，且当前前台属于自有目标 PID 31585 或经签名校验的 Dock PID 322。第一次与清理退出均返回 `ok: true`，所以这些检查当时通过。

`017-scene.json` 和 `049-scene.json` 明确记录两次进入前的前台都是自有目标 PID 31585，外部普通窗口列表为空；`093-scene.json` 记录清理返回后前台也为该目标。但 exit 回执没有保存实际采用的前台 PID、原始 modifierFlags、按键时间戳或 Dock 的按键处理结果，因此无法还原第一次 Escape 的实际收件路径。无证据支持“发错 PID”或“Command 等修饰键卡住”；零间隔按键是具体的时序薄弱处，但两次退出使用同一代码，尚不能认定它是此次差异的原因。

## 下一步的最小范围

本次只做因果分析与原件保全，**不追加按 Escape 的重试循环，不扩大超时，不弱化普通桌面或几何断言，也不修改首次 BLOCKED**。当前证据不足以提出已证实的行为修复。

如果后续本来就要运行的 CI 需要更明确诊断，可以仅让同一个 `exit-overview` 回执增加提交前后前台身份、原始修饰键/鼠标按下状态、down/up 的原生时间戳与事件 flags；仍只提交一次 Escape，使用现有等待预算和断言。只有新的观察能确认发键时序缺陷时，再针对该缺陷修改夹具。清理成功应继续独立记录。
