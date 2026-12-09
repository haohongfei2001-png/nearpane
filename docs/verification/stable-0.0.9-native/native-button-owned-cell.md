# 原生按钮的 view / cell 辅助功能发现修正

2026-12-09，`62eb` 原生 CI 的 quick-notes 在 `task-completion-in-place` 之前未派发动作：正确任务 ID 的 `NearpaneUI.NativeActionButton.Button` 已存在、enabled=true，但验收发现器只读到 view 的 `AXUnknown`，`actions=[]`。同一份原件中另有一个 `NSButtonCell`，其真实角色为 `AXButton`、enabled=true，但没有任务 ID。证据见 [JSON](native-button-owned-cell.json) 中的原始节点和原件成员 SHA-256。

## 原生 getter 实验证明的关系

在正式 75 秒资源窗口结束、候选正常退出后，单独编译未经修改的 `NativeActionButton.swift`，放入一个屏幕外的 `NSPanel` + `NSHostingView`。仅查询公开 AppKit 接口并对合成操作记录调用次数，没有键鼠输入、用户资料、真实任务状态修改或权限设置变化。

| 对象 / 调用 | 实际观察 |
|---|---|
| `NativeActionButton.Button` | 现代与 legacy role 均为 `AXUnknown`；`isAccessibilityElement=false`；现代 identifier 正确 |
| `button.cell` | 真实 `NSButtonCell`；现代与 legacy role 均为 `AXButton`；`isAccessibilityElement=true`；无 identifier |
| 双向所属关系 | `button.cell` 是被读取的 cell，且 `cell.controlView === button` |
| `button.accessibilityHitTest(center)` | 返回该 `NSButtonCell` |
| `NSAccessibility.unignoredDescendant(of: button)` | 返回该 `NSButtonCell` |
| button 的公开 press，操作接受 | 返回 true，实际操作调用一次 |
| cell 的公开 press，操作接受 | **返回 false，实际操作仍已调用一次** |
| button 的公开 press，操作拒绝 | 返回 false，实际操作调用一次 |
| 禁用后 button / cell press | 均返回 false，操作零调用 |

因此不能通过忽略 `AXUnknown` 或改用 legacy role 消除此失败；view 的 legacy role 也是 unknown。也不能改为直接 press 语义 cell：它会丢失产品按钮 override 已提供的实际 Bool 接受结果，使重试可能重放已经发生的动作。外部 AX 与应用内对象查询可呈现不同层级；这份修正仅处理验收发现器遗漏的公开所属关系。

## 修正内容

只改 `UnifiedWorkbenchAcceptance.swift`：遍历真实 `NSButton.cell`，并为精确 identifier 匹配增加 `identifier-owned-button-cell` 路由。使用此路由必须同时满足：目标是当前窗口中未隐藏的真实 `NSButton`；原角色确实为 `AXUnknown`；cell 是它实际拥有的 `NSButtonCell`；cell 的 `controlView` 指回同一 button；cell 的真实角色在本次允许集合内。角色没有按 frame、标题或类名猜测。

诊断继续保留 view 的 `AXUnknown`、原 ID 和原对象；另记 `roleNode` 索引及 cell 的实际角色。执行时同时检查 view / cell 的 enabled 状态，仍调用原 button 的 `accessibilityPerformPress`。该路由一旦调用即结束，无论返回 true 或 false 都不重放。产品 `NativeActionButton`、业务操作和 AX 角色均未修改。

## 必要验证

从修改后的实际验收源文件截取完整 discovery / matcher / press / diagnostic 方法体，原样包在独立 enum 中，与同一未修改的 `NativeActionButton.swift` 一起编译。实际 offscreen AppKit 验证共四项，全部通过：

| 检查 | helper 返回 | 实际业务调用次数 |
|---|---:|---:|
| enabled，接受 | true | 1 |
| enabled，拒绝 | false | 1，没有重放 |
| disabled | false | 0 |
| 另一个仅有 ID / press、enabled=true 的普通 `AXUnknown` NSView | false | 0 |

运行退出码 0，进程正常结束。JSON 保存 getter 全部读数、四项结果、真实 resolved route、view / cell 节点、接受／拒绝时的动作记录、source/hash 和 harness。此验证覆盖 helper 的真实 AppKit 对象边界；完整 quick-notes 工作流仍由后续正式原生 CI 验证，不能将隔离 probe 冒充完整 Host 验收。
