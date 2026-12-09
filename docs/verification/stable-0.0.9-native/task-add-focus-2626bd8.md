# 待办新增焦点：原生挂载边界

**当前结论：已验证焦点请求在挂载前丢失的修复；真实签名主窗口长列表的最终复验仍待整合候选。** 不能将本次屏外列表夹具写成旧失败：14 条既有任务、三次新增、首次输入与重新载入，在旧源和新源上均通过。此前 acf4177／64d8 的实际主窗口误输入证据保持不变。

## 已证实的原因与最小改动

原 `NotebookTextEditor.updateNSView` 先记下已处理的 `focusRequest`，再异步尝试一次 `makeFirstResponder`。若该次更新发生在 Lazy 行加入窗口之前，`editor.window == nil` 使尝试直接结束；挂载后没有兑现入口。

受控原生测试先让目标编辑器处理请求、明确仍无窗口，再把它放回自有 key panel。旧源的 first responder 仍是前一个编辑器；下一次真实 NSTextView 输入客户端调用将 `new` 写进旧编辑器，目标绑定仍为空。`2626bd8a9f55fc569399b044d982a42ef96eb72e` 将未兑现请求保存在该原生编辑器中，由窗口挂载再次兑现，只有 AppKit 接受后才清除。请求 0 取消；已兑现请求在用户改变焦点、随后重新挂载时不会抢回。没有新增计时器、轮询、固定等待、主动激活应用或清空旧焦点。

## 实际原生结果

| 场景 | 旧源 4bf64c8（只新增验收，产品为 50962） | 修复 2626bd8 |
| --- | --- | --- |
| 请求先于窗口挂载，下一次输入只进入目标 | FAIL：焦点和文字均留在 previous | PASS |
| 挂载前将请求取消 | PASS | PASS |
| 请求兑现后手动改变焦点，再挂载不抢回 | 旧源原请求没有兑现，不能据此证明该段 | PASS |
| 实际 14 条任务列表连续新增三项，首键／旧记录／保存重开 | PASS | PASS |

同一最终测试文件 SHA-256 为 `7b441e6423a7c6aaae14f720b52ca20cae109e30a8827f097805edbc617a7808`。修复后 2 tests／3 cases 全过（0.427 秒）；授权 Mac 仅创建自有屏外窗口，没有向其他应用发送输入。两份完整日志已按原字节保存：[旧源](task-add-focus-native-old-4bf64c8.log)、[修复](task-add-focus-native-new-2626bd8.log)。[JSON](task-add-focus-2626bd8.json) 包含每轮 source、状态、完整结果事件与原日志 SHA，并保留前两轮 AX 检查夹具尚未执行列表业务的原因。

## 真实拆卸与同 Session 重建

审查提出了旧异步请求跨拆卸抢焦点、随后相同请求失效的具体风险。首次测试手动调用 dismantleNSView，却让原 NSHostingView 继续保持请求焦点的活跃 root；该 root 可以再次合法 update，不能将这种过程当成实际 Representable 拆卸。3309 原对照及 b7 试补偿均失败，原日志保留：[人工拆卸](task-add-focus-manual-dismantle-3309f86.log)、[未采用补偿](task-add-focus-rejected-cancel-b7b1597.log)。没有因这些假前提增加最终产品状态。

最终 c46a630c9944c41708886d310fffffa464697963 的测试由 AnyView 编辑器真正切到 EmptyView，确认 SwiftUI 已拆卸并解除原生 window／delegate。旧排队动作没有抢走 previous，手动输入只留在 previous；随后以同一 Session 真正重建 Representable、再次持有正焦点请求，仍是同一个原生编辑器取得焦点并正确写入目标绑定。**3 tests／4 cases 全部通过，0.457 秒。** [完整最终日志](task-add-focus-real-teardown-c46a630.log)。

最终生产 NotebookTextEditor 与 2626 逐字一致；b7 的额外取消／请求重置已经撤回。只有测试增补了真实生命周期范围并去掉一条日志警告。原 2626 的受控挂载旧失败／新通过仍有效；14 条列表在旧、新原生宿主都通过的边界也不变。

## 剩余范围

在下一份整合的签名 Release 中，复走已有 14 条以上任务、旧行已编辑的主窗口路径。每次只点新增，首次键入不再点击新行；系统焦点必须指向对应新 UUID，旧任务正文逐字保留，新增内容在正常退出与重开后仍归该 UUID。原真实失败：[acf4177](https://github.com/haohongfei2001-png/nearpane/actions/runs/48236304801/artifacts/16251109495)、[64d8eb3](https://github.com/haohongfei2001-png/nearpane/actions/runs/48236546794/artifacts/16253125402)。
