# 0.0.9 原生组合输入拆卸回归

## 结论和范围

2026-12-09，在 macOS 27.0（26A428）、Apple Swift 6.4 的授权 Mac 上完成了确定性的原生输入回归。最终源码通过 **17 tests / 3 suites**，包括原有编辑器的 7 项回归、拆卸后的真实 `NSTextView.insertText` / `unmarkText`、取消、跨表面编辑、重挂载、读盘，以及有界的大正文冲突处理。最后一轮测试耗时 1.139 秒，构建耗时 21.81 秒。

本证据证明原生客户端生命周期和共享模型的修复有效。它不是签名 Release 的 WeType 端到端验收，也不是整个 0.0.9 问题中心全部通过。实际签名 Release 仍须验证 WeType 未确认输入 → 切页 → 主窗/侧栏一致 → 正常退出并重启后的持久结果。

基线是 `9255684164f796d5ac1ef5a5a61c579305bfdf31`。诊断审计提交 `d3748bd3d87794a9477aedc65564314de1405795` 的父提交为该基线。Mac 独立工作树在审计提交上应用修复；最终四份生产文件已移除该审计提交的 107 行临时 DEBUG trace，与共享仓库待提交文件逐份 SHA-256 一致。精确哈希、平台、完整日志哈希和本地日志路径见 [evidence-native.json](evidence-native.json)。

## 真实故障与原生时序

此前签名 Stable `acf4177d1b8826e6dd83f0e0d1a85e8d374f1ec8` 的 WeType 实测已经确认丢字：主窗显示末尾 `nihao`，侧栏和 journal 没有该后缀；正常关窗/重开不能补提交，正常退出并重启后该后缀消失。原始业务证据另见 [ime-page-switch-acf4177.json](../ime-page-switch-acf4177.json)。

随后在签名 Debug 诊断包 `d3748bd3` 上做了三次针对性 WeType 操作，三次都成功提交，因此没有将“加日志后未复现”当成修复。日志揭示了可变的实际时序：

| 原始事件序号 | 观察 |
| --- | --- |
| 23–27 | `resignFirstResponder` 和 `finishNativeEditing` 已返回，客户端仍有 marked text。 |
| 28–30 | 约 17 毫秒后，输入法才送达 `insertText` 和 `textDidChange`；这次 delegate 尚在，接受后的 displayed revision 从 2 变为 3。 |
| 33–34 | 约 39 毫秒后，SwiftUI 才 dismantle，并断开 delegate。 |
| 93–104 | 第二轮同样先返回 marked 状态，约 9 毫秒后提交，约 28 毫秒后拆卸；displayed revision 从 4 变为 5。 |

[native-input-d3748bd3.jsonl](native-input-d3748bd3.jsonl) 保留原始 231 条输入事件，字段没有改写，也没有正文内容。只从原始 stderr 中筛选 `event == notebookNativeInput` 的完整 JSON 行。日志的 `modelLength` 是 Coordinator 当时持有的 Binding 快照，可能在 SwiftUI 更新 parent 前短暂滞后；不能据此把成功的 `textDidChange` 判成模型拒绝。

旧实现在 `dismantleNSView` 无条件清空 delegate。原生客户端和 Session 仍可存活，输入法晚到的最终文本因而只进入 native text storage，不能进入共享模型。测试将已观察到的异步原生提交安排在 dismantle 之后，稳定复现这个失联窗口；它直接调用 AppKit 原生输入协议，不冒充真实 WeType。

## 实现

`NotebookTextEditor.TextView` 仅在拆卸时仍有 marked text 的情况下保留该次输入的 Coordinator。原生 `insertText`、`setMarkedText`、`unmarkText` 的嵌套深度避免了内部 `unmarkText` 先行断开 delegate。最终提交或取消后释放临时所有权；普通闲置编辑器仍正常断开。

组合开始时保存原始正文，最终输入用“组合开始正文 → native 最终正文”的真实差分提交。这个临时基准通过 `NotebookTextChange.baseText` 送入原有连续正文/单条记录写入路径，不写入 journal，也不改变磁盘格式。共享模型把该编辑定位到当前正文，保留另一表面已接受的新输入。同一位置的新插入先于晚到的组合输入。若模型结果与旧 native 显示不同，返回现有的 `revision = nil` 刷新语义。

取消只结束该次组合，不把过期的 native 整份正文覆盖回模型。拒绝一个带组合基准的编辑也不会退回整份快照写入。没有新增 timer、全窗口遍历写回或输入法特例。

`Session.coordinator(for:)` 在主编辑器重挂载时返回同一个 Coordinator，只更新其 parent；`attachCoordinator` 解除临时持有不会清空此 Coordinator 的组合基准。补充的“拆卸 → 侧栏前缀输入 → 主窗重挂载 → 晚到提交”已通过，所以没有添加无实证的 Coordinator 转移分支。

## 冲突与成本边界

常规输入不携带组合基准，继续使用原先的精确 native range 路径。组合基准与当前正文一致时直接应用；不重叠的外部更改只需调整范围位置。相交时在共同前后缀之间按 Unicode scalar 对齐，删除仍存活的原始字符并保留外部新增字符；范围和 native API 继续以 UTF-16 计量。NFC/NFD 等字形相等但 UTF-16 不同的文本使用实际编码序列比较。

直接对几乎完全不同的大正文调用 `CollectionDifference` 的成本已被实测证实：1,998 / 7,992 / 15,993 个 scalar 分别花费 0.051 / 0.776 / 3.177 秒。复现脚本为 [difference-cost.swift](difference-cost.swift)，原始数字在 [test-results.txt](test-results.txt)。因此重叠对齐先采用有界探测：最多 1,000 的编辑距离、250,000 次前沿/字符比较；只在通过界限时构造差分。

**大范围冲突的明确取舍：** 超过对齐预算时，保留外部整段新文本和这次 native 输入，仅删除外部变更范围以外能够确定归属的原始选中文本。无法廉价可靠定位的内部内容不会被删除；这可能保留一些原本希望替换的旧字符，并把迟到输入放在该变更范围的边界。这里优先保全两处输入，不能声称任意重叠替换都还原了用户唯一意图。最后一轮实际生产函数处理 16,200 个 scalar 的大替换为 **0.016914 秒**，两处新输入均保留；没有把单机计时设为脆弱的硬阈值测试。

## 正反对照

| 运行 | 源码状态 | 结果 |
| --- | --- | --- |
| `old.log` | 925 原编辑器 + 最初四项原生回归 | 4 项中 2 项失败：拆卸后的 insert / unmark 只改 native 正文，模型仍为 `原文。`。 |
| `retained-callback.log` | 仅延长 delegate 生命周期的中间实现 | 5 项中 1 项失败：侧栏先插入 `乙`，旧主编辑器晚到提交把它覆盖。该中间实现未提交。 |
| `rebased.log` | 加入基准差分及共享模型定位 | 14 项 / 3 suites 通过。 |
| `final.log` | 当前生产实现，含有界对齐及闲置 unmark 保护 | 16 项 / 3 suites 通过，1.060 秒。 |
| `remount-old-editor.log` | 仅将编辑器恢复为 925，再跑新增重挂载时序 | 明确失败：预期 `乙原文。nihao`，实际 `原文。nihao`。 |
| `final-remount.log` | 恢复当前编辑器，其余文件不变 | **17 项 / 3 suites 通过**，新增重挂载用例、两处 native 正文和重新读盘均一致。 |

最后的旧编辑器对照保留了当前共享模型接口以让新增测试正常编译；旧编辑器不传 `baseText`，因此新增定位路径没有被启用。这是针对编辑器捕获/生命周期的对照，不能误称为整棵原始 925 仓库重跑。对照后自动恢复了当前编辑器，并核对 SHA-256。

测试覆盖了前缀、尾部、同位置插入、多位置外部编辑、相交替换、emoji、NFC/NFD、取消、另一条待办不受影响，以及原有日期结构 undo、正文范围、字体、筛选任务编辑、侧栏重挂载 undo/光标/滚动和闲置编辑器保护。

执行命令：

```sh
bash scripts/test.sh --filter '(NotebookCompositionHandoffTests|NotebookCompositionRebaseTests|NotebookTextEditorTests)' -j 2
```

原生夹具使用真实 `NSHostingView`、`NotebookLibraryView`、`QuickNotesCard` 和屏外非激活 `NSPanel`；写入只在独立临时目录。使用共享 `ui-lease.lock` 和 `pause-worker` 协调，未对日用 App 发事件或退出请求。最后一轮控制进程正常结束于 2026-12-09T06:44:22Z，lease 已释放。`test-results.txt` 是原始日志的构建完成/测试结果/失败详情/计时行摘录，完整日志 SHA-256 在 metadata 中。最终 SwiftPM 弃用警告插进了成功结果的一行；保留其原始断行，不修饰成新的日志。

## 可提交文件

生产文件：`NotebookTextEditor.swift`、`NotebookPersistence.swift`、`NotebookTextProjection.swift`、`QuickNoteRecords.swift`。新增测试：`NotebookCompositionHandoffTests.swift`、`NotebookCompositionRebaseTests.swift`。本目录是对应证据。

下一步由整合者发布实际修复提交，使用其干净源构建签名 Release，再完成真实 WeType 和退出/重启的业务复验。诊断审计分支保留调用顺序证据，临时 trace 不进入最终生产修复。
