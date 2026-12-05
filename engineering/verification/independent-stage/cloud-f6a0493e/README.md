# f6a0493e：受控 ABBA 的 P0 trace 复核

[Actions 46390436701](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390436701)；
A=`37efb713b2935ae16ada042007b4a77f0d72cf09`（0c4 加相同验收修复/计时），
B=`f6a0493eb179a48c5dde44e4aae0df0b262e7a5c`。
四轮均 10/10 外部双物理确认，四轮 cleanup gate 均确认，原 comparison 为 `COMPARABLE`。
这是该精确候选的比较结果，不自动覆盖此后的提交，也不授予正式资格。

## 不只是机器执行速度变化：确有减少工作量

每轮排除冷启动，A/B 各18个 warm 样本。计数按同一 selection token 的 navigation job 区间提取。

| warm 工作量 | A | B |
| --- | ---: | ---: |
| 每次完整 witness，中位数 | 13 | 12 |
| 每次原 receiver 物理读取，中位数 | 39 | 36 |
| 每次完整目录读取，中位数 | 26 | 21 |
| 每次共享 opening 命中，中位数 | 0 | 3 |
| 18次选择的 witness 总数 | 234 | 216 |
| 原 receiver 物理读取总数 | 702 | 648 |
| 完整目录读取总数 | 472 | 380 |
| 共享 opening 总命中 | 0 | 54 |
| worker 命令总数 | 198 | 198 |

两边 worker 操作组成完全相同：op2=72、op3=18、op4=18、op6=90。
Warm activation 每次减少一个重复完整 witness，即18次 witness、54次单窗口 receiver 读和36次目录读；
共享 closing/opening 边界再减少54次目录读，合计90次可直接对应架构的目录减少。
总目录实际少92次，余下2次属于 witness bracket 之外的额外读取差异；本分析不把其原因推定为重试。
实际写操作数没有减少；写后新物理确认仍保留。

## 观察延迟与尾部

| warm 中位数，ms | A | B |
| --- | ---: | ---: |
| selection model 接收下界 | 0.737 | 0.569 |
| 首次观察到 membership/visibility 变化 | 421.654 | 284.968 |
| 首次完整可用性物理观察 | 1187.828 | 840.795 |
| 双物理确认 | 1259.505 | 920.927 |
| navigation job 及 retained work 全部结束 | 1469.615 | 1020.769 |
| admission → dequeue | 0.388 | 6.658 |
| 外部确认 → 同一 job 结束 | 218.788 | 104.291 |
| 该尾部内 Host witness 墙钟时间 | 149.416 | 65.006 |
| 最终验证批次 → job 结束 | 19.064（n=17） | 10.798（n=18） |

双物理确认下降338.578ms / 26.882%。队列中位数上升，不能声称所有阶段都改善。
`acceptedModel` 仅是接收选择的下界；真实侧栏呈现反馈仍为 `null`。
物理读取结束是观察上界，不是第一帧呈现，也不是确切变动瞬间。
最后一行仅使用有原 `stageSelectionVerificationBatch` 标记的样本，不补齐缺失值。

整次 witness 耗时中位数828.437→497.338ms，opening directory 累计285.557→142.741ms，closing累计298.236→195.822ms。
两组全部 warm 目录的加权 native 时间/读取为19.242→12.429ms：除了目录数量下降，每次剩余目录读取也更快。
因此不能将全部耗时差机械归因于90次减少；仍包含调度、系统缓存/负载与本次统一宿主等组合代码变化。
同 runner/boot 的 ABBA 为整个候选代码提供受控证据，计数变化则单独证明确实减少了工作量。

机器为 VirtualMac2,1 arm64、macOS26A434、SIP disabled。
本轮已改善普通三窗 fixture 调度，但920.927ms的完整确认和840.795ms的可用性观察仍未达到200～300ms体验目标；
不能用约285ms的首次窗口状态变化代替整组切换完成。

## 可复现性

`p0-trace-summary.json` 记录原 comparison、四份 product result 和四份完整 product trace 的字节数/SHA-256，
并保存全部 warm 分布的样本数、中位数和范围。脚本只读取已存在的 artifact；可选输出仅写派生 JSON。

```sh
python3 engineering/verification/independent-stage/cloud-f6a0493e/analyze_trace.py \
  engineering/verification/independent-stage/cloud-f6a0493e/raw-abba/independent-comparison \
  --output /tmp/p0-trace-summary.json
```

`raw-abba` 与 `raw-full` 保存原始收据、日志和终态；大的文件以 `.gz` 无损保存，脚本透明读取压缩形式。
它也可直接读取从 Actions 解压的原始 `independent-comparison` 目录。
跨收据的原始字节与压缩字节哈希见相邻 `pro-final-20261130/packet-manifest.json`。

所有 phase 时间均为墙钟。标有 `NESTED` 的时间包含在上级 phase 中，不能相加。
真正尾部按同一输入的时间点对齐，不用两个总体中位数相减。
