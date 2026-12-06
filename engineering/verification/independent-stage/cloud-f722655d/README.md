# f722655d：最后一轮 full 原生结果与明确首因

运行：[46395982999](https://github.com/haohongfei2001-png/nearpane/actions/runs/46395982999)。
精确源码：`f722655d08c3a3710e122a76267f0a4a1bbdd3a4`。
统一接续入口：[`R4-CODEX-FINAL.md`](../../../handoff/R4-CODEX-FINAL.md)。本目录是证据包，不另立开发计划。

## 实际结论

| 范围 | 结果 |
| --- | --- |
| Rust | 198通过 |
| Swift源码 | 501通过、1跳过 |
| FFI、worker、证据检查 | 全部通过 |
| 完整Release、资源、bundle signature | 通过 |
| 独立native engine | FOREIGN_ENGINE_PASS；全部checks通过，包括初始/循环后yellow、跨应用/同应用独立调度、焦点、原窗口归还 |
| 正式R4 | 前15次双物理确认、组合/拆分和精确成员选择通过；实际第16次yellowButtonRestore失败 |
| 窗口归还与清理 | 原三窗两次独立归还确认、worker和CI创建desktop清理通过 |
| 完整生命周期 | 未运行，不计为PASS |
| 整体资格 | 未通过；Actions结论failure，product=FAIL，runtime overall=INCOMPLETE，qualificationGranted=false |

`yellowButtonRouting` 原字段为NOT_RUN，因为完整恢复序列未完成；这不代表从未点击。`actualR4Inputs=16`，恢复输入确实发出。Mission Control、原生全屏/Split View、原生桌面切换/壁纸/App Exposé、crash/restart、新建/关闭/应用退出等均仍NOT_RUN。

## 最新失败首因

原 `HIDE_MINIMIZED` op14于uptime1681.863412提交，原timeout3000ms；1682.550523成功（686.968ms），随后原READBACK于1682.569994成功。原工作区679→680的提升已完成，680→679仍由原退休scope保留等待证明，没有预先无条件撤权。

| 时点（uptime，秒） | 事实 |
| --- | --- |
| 1682.624056 | 首次完整Host post-HIDE分类拒绝 |
| 1682.624517 | 原ticket内唯一一次完整只读重采样 |
| 1682.714665 | 第二次分类拒绝，同一sequence28、同一窗口与claim |
| 1682.715197 | 按现有守卫冻结并走安全归还 |
| 1683.340188 | yellowButtonRestore实际输入，晚于第二次拒绝625.523ms |
| 1684.863363 | 原ticket期限；第二次拒绝时仍剩约2148.698ms |

两次拒绝相隔90.609ms，原窗口54 / PID54326 / birth1796034071457067，均为：

- membership和claimMembership都是57，原home12不包含它。
- `minimized=false`、`onscreen=false`、`claimFrameMatches=true`。
- `frontFocusPresent=true`、`frontFocusMatchesOriginal=true`；读取的是原前台应用的原AXFocusedWindow。

因此本次不是onscreen动画、owner/AX读失败或身份改变；有界重读已执行，但两次完整观测中都未满足“隐藏成员不能同时为前台焦点”的契约。它不证明焦点永不收敛，也不证明延长重试一定成功。恢复点击发生在失败之后，不是该首因。

下一项必须区分：前台应用仅保留逻辑AXfocus，还是隐藏目标真的接收键盘输入。只能在受控原生fixture与原lease/ticket有效期内读取真实前台、AXfocus、key/main/firstResponder时间线；独立的可丢弃输入实验只记录接收窗口/计数。不能放开生产Host守卫来取样，不能把输入变化后的读回用于提交原事务。`SystemEvidence.FrontFocus`、`StageWindowEngineWitness.classify`/`focused-window-scope`、`StageGroupCoordinator.retireMinimized.finish`都参与焦点契约；删掉一处不构成修复。

## 性能范围：这不是新的受控对照

本轮full是单次资格运行、不同runner/boot。其15个成功样本混合冷启动、暖切换、组操作及精确成员选择：双物理确认中位数1602.610ms，p95/最大2695.843ms。仅取9个暖singleton样本，中位数1435.371ms。两者都不能与上一轮ABBA的18个warm样本直接作因果比较，也不能证明最终SHA已维持此前26.882%的受控改善。

按同一selection token的navigation-dequeue→job/activity结束区间复核，这9次普通暖切换的中位数仍为12 witness、21完整目录、36原receiver物理读、3次shared opening，说明已实施的工作量减少路径仍在执行。原生目录平均读取耗时的逐选择中位数23.079ms；剩余查询/调度耗时还需实体受控测量。没有据此声称macOS硬下限或新增回归原因。

[`final-summary.json`](final-summary.json)保留来源原字节SHA-256、两次完整rejection、原期限、实际恢复输入时间、9个warm区间的计数及上述分布。计数方法沿用 `cloud-f6a0493e/analyze_trace.py`：同一job token、原完整读取事件、原worker事件；不把嵌套phase相加。

## 原始资料

`raw-full/`保存Actions原始JSON、JSONL、日志、XML、哈希以及18张R4渲染PNG。大的文本无损gzip，所有原字节与保存字节SHA-256在 [`packet-manifest.json`](../pro-final-20261130/packet-manifest.json) 中；本轮新增195份，加此前受控/实体收据共721份，均已逐份核验。这里的PNG是验收R4渲染，不是实体桌面的输入到呈帧证据。

完整构建App仍在对应Actions artifact `nearpane-independent-stage-f722655d08c3a3710e122a76267f0a4a1bbdd3a4-full`；Git中不保存编译App/私有fixture副本。`Nearpane-independent-candidate.json`记录源码/构建/签名PASS与qualification=false，候选不能作为正式发行成品。
