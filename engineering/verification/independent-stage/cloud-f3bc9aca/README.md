# f3bc9aca：真实验证复用已运行，黄色按钮与最终清理仍失败

本包对应 PR #16 提交 `f3bc9acaa0a6eb45b0784f0de1510b9335d58d0f` 的 [workflow run 46283778041，attempt 1](https://github.com/haohongfei2001-png/nearpane/actions/runs/46283778041)。保留 FAST、FULL 和同 runner ABBA 的必要原始回执、源码测试 XML、关键日志原行与派生计数。所有正式产品结果均未获得 R4 整体资格；本包不证明 Guardian 崩溃恢复，也不包含后续 P2 修复的原生结果。

## 来源及完整性

| Artifact | ID | 原 ZIP bytes | GitHub 官方 SHA-256 |
| --- | ---: | ---: | --- |
| FAST | 15319307809 | 28,020,920 | `622cc5ac9eee823722a135204393222d3e590b4c79ae88d341970a833ada7261` |
| FULL | 15319412772 | 56,423,724 | `fab77f8414b56a8a55916e538599be42b72aaf8441b08ff286306daa976c80da` |
| ABBA comparison | 15319921899 | 1,953,371 | `94999f492611cc740b46f6b9a7d4caa81cc9ee8a5016877660396033cd08f418` |

三份下载均与官方长度、摘要匹配，全部 ZIP CRC 通过。原 API metadata 在 `official-artifact-metadata.json`；`manifest.json` 记录每个文件的存储及解压后 SHA-256、原 artifact 路径，并为片段记录完整源文件摘要与原行号。片段逐字节取自原文件，不充当完整日志。完整计数的每条源行号保存在 `read-count-analysis.json.gz`；为限制体积，仅附第一个 job 的计数事件原文示例，全部 9 个 Batch 事件均保留原文。

## 正式 FAST / FULL 结果

| 项目 | FAST | FULL |
| --- | --- | --- |
| 正式 R4 输入 / 双重外部物理确认 | 15 / 15 | 15 / 15 |
| 跨应用窗口组组合、组内成员、拆分 | PASS | PASS |
| 黄色最小化按钮路由 | FAIL | FAIL |
| 清理前结果 | `FAIL / realExternalR4ButtonNotAccepted` | `FAIL / realExternalR4ButtonNotAccepted` |
| Host `stageWindowShutdown.released` | false | true |
| 外部最终归还确认 | false，0 次 | false，0 次 |
| 产品 `cleanup` | false | false |
| 最终结果 | `UNKNOWN / productionRestoreIncomplete` | `UNKNOWN / productionRestoreIncomplete` |

原始 `*-product-result.json.gz` 与 `*-runtime-summary.json.gz` 保留上述完整回执。FULL 源码 summary 为 PASS：Rust **188** 通过；Swift XML 实际 **422** 个 testcase，其中 **421 通过、1 跳过、0 失败**。XML suite 属性 `tests=421 / skipped=1` 独立保留，不用该属性覆盖实际 testcase 数。候选回执的源码检查、完整构建及签名均为 PASS，`qualificationGranted=false`。

物理延迟定义仍为外部 R4 press 至两次匹配的物理 readback，不能写成完整事务提交时长：

| Lane / 范围 | N | 普通中位数 | 回执定义的 nearest-rank p50 | 最大值 |
| --- | ---: | ---: | ---: | ---: |
| FAST 全部物理确认 | 15 | 2307.475 ms | 2307.475 ms | 2954.647 ms |
| FAST 前 10 个 singleton | 10 | 2281.656 ms | 2255.837 ms | 2954.647 ms |
| FULL 全部物理确认 | 15 | 1568.876 ms | 1568.876 ms | 2202.603 ms |
| FULL 前 10 个 singleton | 10 | 1531.327 ms | 1452.930 ms | 2202.603 ms |

首个 singleton 单独作为冷启动样本；FAST 为 2954.647 ms、FULL 为 2202.603 ms，后 9 个暖样本及原始回执统计见 `lane-results.json`。这些不同构建与 runner 的单次结果不能构成优化前后速度对照。

## FULL 的 released=true 为什么没有获得清理 PASS

以下行号指 FULL 原 `independent-runtime/runtime/product.stderr.log`，相关原行在 `full-host-mini-notice-and-two-window-return.jsonl.gz` 和 `full-host-final-shutdown.jsonl.gz`。

1. 最后一次选择的 Batch 在 **6192 / 1122.830220s** 使用序列 `[23,24,25]` 完成验证；6193–6199 随后结束 metadata scope 和 navigation activity。**6202–6203 / 1123.131s** 正式注册窗口 **53 / PID 37941 / birth 1795970395719317**，当时其原 AX 观察为可见、未最小化。
2. **6209 / 1123.459797s** 收到该原窗口的 `AXWindowMiniaturized`。约 2.5 ms 后，**6210** 因 screen-parameters notification takeover。**6228** 的异步 notice 物理读取失败：`observed=false`，`minimized` 与 `onscreen` 均为 null，不能将 null 改写为成功最小化或窗口关闭证明。
3. **6222 / 1123.517001s** 的系统归还明确只有 **2 个 requirements**。**6284** 确认 worker 关闭，**6285–6292** 分别对窗口 **55 / PID 37941** 和 **56 / PID 37999** 作两次独立归还确认；**6293** 完成这两个 requirements。已经完成 SHOW、当时没有隐藏 lease 或待处理事务要求的窗口 53 未进入这份归还清单。
4. **7060 / 1134.915777s** 的 Host 退出记录为 `released=true`，最终 WAL 原文为 `{"version":1,"owned":[]}`。但外部验收仍要求三个真实目标窗口全部归还；最后外部读取在 **1138.843987s** 对窗口 **53 / PID 37941** 报 `physicalWindowUnavailableOrChanged`。**7299 / 1139.028700s** 明确 `confirmed=false / observations=0`。

因此 Host 的成功覆盖它当时列出的两个归还要求，不等于外部三个窗口全部恢复可见；这也不是 Host 曾对窗口 53 的失败物理读取给出成功确认。保留 Host released、最终 WAL 和外部失败三个事实，整体清理继续失败。

FAST 的最终失败目标是另一个 runner 的 **窗口 51 / PID 9641**，不能沿用 FULL 的窗口编号。Host **6517** 与 **6890** 均保留原 AX 身份、原 frame、home 双向成员关系，但 `actualMinimized=true / cgRowCount=0 / allowMinimized=false`；**6895** 的 Host released 为 false。最后外部 readback 对同一窗口 51 失败，**7008** 记录零次归还确认。其 WAL 原文与必要 Host 片段单独保留。

## 验证复用机制的真实证据，不作速度收益结论

FAST 完整 Host 日志实际有 **9 个** `stageSelectionVerificationBatch`，均为 **2 个已有 post-write 物理样本 + 1 个新 final 样本**，每组三个 sequence 严格递增且不同。每次批次绑定原 metadata scope；不同 session 的 sequence 可以重新开始。9 个是整个 FAST 的事件数，其中 5 个在前 10 个 singleton job 内。

按相同的前 10 个 singleton navigation job 边界统计，并包含各自事务尾部，实际已完成的 `desktop-read-task-exit` 和 `witness-read-completed` 为：

| 提交 / FAST | 已完成 directory reads | 已完成 Witness reads |
| --- | ---: | ---: |
| b7247b3d | 329 | 163 |
| f3bc9aca | 281 | 139 |

`read-count-analysis.json.gz` 逐 job 记录边界、完整源文件摘要及所有计数事件的原行号；生成时逐项与官方 ZIP 原文核对 phase、uptime 和 completed 状态。这些计数与真实 Batch 说明验证复用路径已执行，减少了完整读取次数。两次 FAST 的 wall-clock 条件不同，f3 单次观测还更慢，故本包不从计数换算速度收益，也不将跨 runner 延迟差解释为受控提速。

## 同 runner ABBA：INCOMPLETE

原 `comparison.json.gz` 与四份原 runtime summary 保留原版本、bundle/native pin、同一次 boot 身份、每轮产品失败及严格清理门。A 为 `b7247b3dca880e2f04c7a18747a611d9cf01993a`；B 为本包 f3 提交。

| 顺序 | singleton 完整样本 | 输入 / 物理确认 | 组合 / 拆分 | 黄色按钮 | Host released | 外部 cleanup |
| --- | ---: | ---: | --- | --- | --- | --- |
| 01-A | 0 | 1 / 0 | NOT_RUN | NOT_RUN | true | true |
| 02-B | 0 | 1 / 0 | NOT_RUN | NOT_RUN | true | true |
| 03-B | 10 | 15 / 14 | FAIL | NOT_RUN | true | true |
| 04-A | 10 | 15 / 15 | PASS | FAIL | false | false |

四轮 workspace preparation 均为 READY，没有一轮仅因夹具准备失败。前三轮产品保留 `R4SwitchReadbackFailed`；末轮黄色按钮失败后最终为 `productionRestoreIncomplete`。最后 A 轮触发 `cleanupUnconfirmed`，失败门同时包含产品归还与仍未释放的持久 ledger。原比较结果为 **INCOMPLETE、sharedSteps=[]**，冷 / 暖共同可比样本均为零；不能挑出最后两轮作为完整 ABBA 对照。

早期首拒绝片段仅支持以下具体结论：

- **01-A**：产品 Host 原行 **162–168** 的 native `LAUNCH / op 8` 在约 379.546 ms 后返回 `status=2 / detail=229 (ProbeFocus)`。此前完整 initial Witness 与 capture drain 已完成，没有 HIDE/SHOW。comparison artifact 没有该产品 worker 的 JSONL，故无法定位其更细的 native 子条件；包内没有用独立 canary 的成功输出代替该次产品 worker 证据。
- **02-B**：产品 Host **133** 在最初原窗口绑定的 `phase=application` 拒绝 **窗口 130 / PID 44575 / birth 1795970353790019**，发生于 bundle/owner/AXWindows 读取之前；没有 backend launch 或窗口写入。FixtureA 原 **5–7** 行仍在拒绝前后观察到同 PID、同 birth，因此不能将此记录定性为已退出或 PID 复用，也不能据此认定线程原因。后出现的辅助共享窗口不能反推为此首拒绝的原因。

这两次不同首拒绝、第三轮后段物理失败及最后一轮清理失败均保留。源码测试通过、正常组切换通过、减少读取次数，都不覆盖未通过的黄色按钮、最终归还及受控性能资格。
