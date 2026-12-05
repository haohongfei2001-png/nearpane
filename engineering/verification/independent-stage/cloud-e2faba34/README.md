# e2faba34：原始 FAST、FULL 与受控 ABBA

- 产品提交：`e2faba34f41b2968602ae622706f3ea4f570121c`。
- [原生运行 46279858415](https://github.com/haohongfei2001-png/nearpane/actions/runs/46279858415)，原始 push / attempt 1。
- FAST 为 foundation/debug；FULL 与 ABBA 为 Release。两个普通 lane 使用不同 runner，不能直接比较速度。ABBA 保留实际 A=`bfbef910`、B=`e2faba34` 的 source pin、各自 Host/worker 哈希及同一 boot 证据。
- **正式 R4 仍 FAIL；ABBA 为 INCOMPLETE，没有受控端到端提速结论。** 本目录没有用后续修复、重跑或 diagnostics 成功替换原失败。

## FAST：10 次物理切换成功，组合层级仍失败

10 次真实外部 AXPress 全部取得两次不重叠物理确认。原 receipt 最近秩 p50 为 **2169.076 ms**；常规中位数（中间两数平均）为 **2233.363 ms**，最大 **6377.303 ms**。首个 cold 输入为 2938.590 ms，其后 9 个 warm 输入的常规中位数为 2169.076 ms；最长输入属于 warm，未被剔除。

Host 原始第 **4253、4317 行**分别记录窗口 55、52 的真实 AXRaise 成功返回。第 **4371 行**仍拒绝组合：expected `[52,55]`，actual `[55,52]`，焦点为 52。仅增加 AXRaise 并未完成 P0。该版本 Witness 从 `metadata.frontToBack` 构造顺序，而 PR16 的此字段仍来自 all-window 库存序号；后续修复必须以独立 onscreen 顺序为证据，并继续保留严格 stack 比较。

FAST released=true、cleanup=true，三窗两次外部归还，WAL owned=[]。组合失败后黄色按钮、关闭、应用退出及异常恢复用例未获得新通过证据。

## FAST：逐次点击分段

单位均为 ms。`接收`是外部 inputUptime 到 Host `navigation-submit`，不表示已测得屏幕像素反馈。`排队`是接收到同一 job dequeue。`首可见性请求`是 HIDE/SHOW/RESTORE 请求发给 worker 的时间，不冒充未单独打点的 WindowServer 写入瞬间。`双确认`沿用原 receipt，`尾部`从物理确认日志到同一 job 的 user-activity-end。

| 输入 | 接收 | 排队 | 输入→首可见性请求 | 输入→最后 AXRaise 返回 | 输入→双确认 | 双确认→事务尾部结束 | 目录 / Witness 次数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| /0 | 29.224 | 2.125 | 2339.819 | 1940.783 | 2938.590 | 648.997 | 29 / 14 |
| /1 | 75.487 | 9.558 | 4971.540 | 5714.942 | 6377.303 | 686.122 | 32 / 16 |
| /2 | 4.813 | 221.129 | 665.002 | 1387.478 | 2169.076 | 722.174 | 34 / 17 |
| /3 | 0.688 | 278.081 | 970.426 | 1762.379 | 2371.667 | 787.604 | 30 / 15 |
| /4 | 1.971 | 311.126 | 870.168 | 1680.115 | 2507.788 | 644.444 | 34 / 17 |
| /5 | 0.454 | 252.723 | 837.606 | 1491.770 | 2086.283 | 775.135 | 32 / 16 |
| /6 | 2.135 | 296.099 | 915.706 | 1728.746 | 2297.649 | 754.918 | 32 / 16 |
| /7 | 0.521 | 334.566 | 845.001 | 1409.432 | 2084.517 | 612.549 | 32 / 16 |
| /8 | 0.657 | 282.099 | 801.222 | 1551.343 | 2113.099 | 717.964 | 32 / 16 |
| /9 | 1.062 | 307.036 | 899.487 | 1587.450 | 2151.718 | 558.255 | 30 / 15 |

原事件边界、job ID、Host 原始行号和嵌套计时保存在 `fast-input-analysis.json.gz`，表格另存 `fast-input-latencies.csv`。首轮目标窗口本来可见，因此它的 focus/raise 早于隐藏其他窗口。只有最后一轮存在显式 R4SelectionSettled 检查点；8 个旧 job 被下一次选择 supersede，不能把物理确认改称 WAL 已收尾。

### 反复出现的成本

输入接收中位数 **1.516 ms**，最大 **75.487 ms**，但后八轮仍等待上一事务 **221.129–334.566 ms**。物理确认后的尾部为 **558.255–787.604 ms**，中位数 **702.043 ms**。后续输入发生时，这些旧事务尚未封存。

十个 job 合计 **317 次完整目录读、158 次 Witness**。每个 warm job 在首次可见性写请求前均完成四个 Witness；最后八轮的 Witness 累计墙钟中位数为 **1881.152 ms**，其中前后目录累计 **1354.614 ms**，物理窗口阶段累计 **491.457 ms**。目录、系统调用、permit 和物理窗口计时嵌套在 Witness 内；这些数字不能相加当作独立成本或可节省时间。

与此相比，warm job 的 HIDE+SHOW worker 请求累计中位数为 **174.698 ms**。20 次实际产品窗口 move 的原始双确认持续时间中位数 **65.122 ms**、范围 **25.459–178.246 ms**。这不等于窗口组端到端时间，也不保证能够把其余验证删除后达到同样时间。

源码定位解释了尾部：末次 HIDE 的两个 Host post Witness 之后，`StageGroupCoordinator.verifySelection` 继续执行三次完整最终 group/focus/stack 验证；若新选择在此时 supersede，catch 路径还需两次 sealed-prefix 验证与 health，之后才能清除 WAL pending。每轮物理确认后仍有 **5–7 个 Witness** 完成，其中 **4–6 个**完全在确认之后开始。以 /3 为例，新输入 handler 在 811.759588 左右进入，旧前缀校验持续到 812.0423，health 到 812.0631，旧 job 才在 812.0705 结束。

因此后续最小优化候选是：在末次 primitive 的原 metadata scope 仍被持有、且能证明此后没有其他写入时，对已有两个 post 样本执行完整的最终 group/focus/stack/bystander 检查，再获取第三个独立新样本。它需要保留三份独立物理证据、每次 revoke/token/permit 核对及 WAL 封存；直接删除最终验证或允许新 writer 越过未封存事务，不满足本任务要求。这是依据当前代码的后续开发方向，不是本运行已经实现的收益。

### 最长 /1 的具体原因

该输入只用了 **85.046 ms** 到达 dequeue；主要耗时发生于出队后。原 Host **586、615、651 行**前三个 Witness 分别为 **1229.138、1094.679、1097.732 ms**。对应多次 overview 为 **578.695、331.025、197.298、425.172、270.231、251.163 ms**；开闭目录、边界和 AX 查询都存在长尾。其间 health 请求（Host **626 行**）耗时 **530.653 ms**；同一段 worker AX window-list 的最大单次耗时为 **121.198 ms**（worker **612 行**）。

这一段 worker 的单窗 CG description 最大为 **25.031 ms**，onscreen ID 查询最大为 **41.065 ms**。因此不能沿用此前运行“某个 description 超过 525 ms”的单点结论解释本次最大值。累计成本包含重叠与层级关系，已保留完整连续最大样本片段用于复核。停止预览采集是否改善这些长尾，要由后续相同条件的真实运行回答。

## FULL：原始源码失败与首个产品拒绝

Swift XML 共有 **394 个 case：392 pass、1 failure、1 skip、0 error**；Rust 汇总为 **188 pass**。唯一失败为 `StageHostSessionSchedulingTests.aBlockingNativeQueryLeavesTheInputActorResponsive()`，原 XML **359–360 行**，swift.log **1069–1072、1080 行**。它的后台 semaphore 给 MainActor 两秒响应预算，实际测试于 4.015 秒失败；同期有多个 MainActor 测试运行到约四秒。原复合断言没有给出哪个字段失败，故只能将调度负载敏感性列为待核实原因，不能据此断言原生查询回到了主线程。candidate 的 sourceChecks=FAIL、fullBuild=PASS、bundleSignature=PASS。

产品为 **FAIL / R4SwitchReadbackFailed**：两次实际输入，仅第一次得到双物理确认 **1842.422 ms**，有一次真实 AXRaise；没有执行到组合层级场景。

首次实质性失败在 Host 原始 **531 行**：revision34 的目录 catalogComplete=false，包含 `windowRosterChanged` 与 `windowIdentityOrBounds:pid=46204,window=83`。原生目录区间为 **1341.842477625–1341.980139292**；FixtureA stderr **第8行**在区间内的 **1341.971748542**，通过自身 AppKit 对象记录了同一 **pid46204 / birth1795967708461188 / window83** 的 **NSLocalWindowSharingWindow**。不是按 66×20 尺寸猜测身份。

Host **533 行**在 1342.008251 从 `observeEnvironment` 触发接管，**544 行**导航失败。这是原始坏目录路径，不能归结成 bfb 的旧成功 idle observer 撤权。末尾 closing-roster 拒绝在此后出现，不能当作首因。其后还存在 worker release-member detail214、重启 worker health-preparation **819 ms >650 ms** 等原失败，摘录一并保留。最终 released/cleanup=true，并有三窗两次真实归还与空 WAL；最终归还不抹掉前面的失败。

## ABBA：真实执行四轮，样本集不完整

同 runner、同 boot，四轮都使用 Release，按 **A/B/B/A** 执行；每轮结束后的严格清理门均为 true。四个 workspace preparation 均 READY。原始 comparison 将每个产品的 revision、嵌入 worker、原始 summary SHA-256、失败状态和清理证据独立保留。

| 轮次 | 提交 | 双物理样本 | 本轮常规中位数 ms | 原始失败 |
| --- | --- | ---: | ---: | --- |
| 01-A | bfbef910 | 10 | 2015.856 | 组合 stack；Host 4101 行，actual `[56,53]` / expected `[53,56]` |
| 02-B | e2faba34 | 10 | 3986.747 | 组合 stack；Host 4667 行，actual `[145,140]` / expected `[140,145]` |
| 03-B | e2faba34 | 0 | 无 | 首次选择超过原有 8 秒物理截止，未完成三窗状态 |
| 04-A | bfbef910 | 10 | 3847.571 | 组合 stack；Host 4072 行，actual `[319,315]` / expected `[315,319]` |

**没有一轮可以归类为仅夹具准备失败。** 03-B 的实际外部 press 于 1383.664644333 发出；截止为 1391.664644333。最后一次外部读数 1391.650332583 证明焦点242正确、244已隐藏到104，但247仍在桌面可见，整体 verified=false。Host 237 行的 launch 请求耗时 1178.659 ms，425 行第一次 HIDE 请求耗时 505.657 ms。shutdown 从1391.743380542开始；Host461 closing-roster拒绝晚于shutdown，属于超时收尾结果，不能倒置因果。

由于第三轮缺失全部 singleton 样本，原 comparison 的 `sharedSteps=[]`、cold/warm 可比样本数均为零，状态 **INCOMPLETE**。这些逐轮中位数仅描述原始结果；不能选择01-A与02-B计算效果，也不能忽略相同A在首尾的明显波动。本次没有受控速度收益、主线合并或发行资格结论。

## 可复核来源与体积控制

三个 ZIP 均与官方 artifact metadata 的大小/SHA-256一致，ZIP CRC完整通过：

| artifact | ID | bytes | SHA-256 |
| --- | ---: | ---: | --- |
| FAST | 15317613039 | 27350591 | `99992be913a695416af493d449fe3a019d35e5a1f28598a433f6b2884374f043` |
| FULL | 15317822419 | 55053603 | `86aac5e06b66a60ebf72d1658a58e29530088d25d859d60738b5f933d3dfb758` |
| ABBA | 15318541811 | 1732738 | `e0ebeaa280cf7a95f2aa04aab9a5707845dacc875f922372b265907bae82f6c7` |

`manifest.json` 列出每项原路径、原文件/摘录字节哈希、gzip保存哈希，以及摘录在原日志中的精确行区间。名称含 excerpt 或 checkpoints 的文件只含已声明的原始行，不能当完整日志。原始完整 Host、worker 和候选包继续由这些 artifact 保留；没有重复复制大型编译或轮询日志。`comparison-original.json.gz` 是原始比较结果，`comparison-analysis.json` 仅是诊断；它们没有改写原 comparison 的 INCOMPLETE。
