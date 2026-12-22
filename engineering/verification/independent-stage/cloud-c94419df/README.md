# c94419df FAST / FULL：组切换通过，屏幕签名变化中断最小化接续

本包对应 PR #16 提交 `c94419df3f8e770ff4def17d8251bd6fc64dcc0b` 的 [workflow run 46288667133，attempt 1](https://github.com/haohongfei2001-png/nearpane/actions/runs/46288667133)。先完成 FAST 核对，随后补入同次 run 的 FULL 原始证据。两条正式产品路径均完成 15 次双重物理确认和组合/拆分，黄色按钮后恢复与最终外部归还仍失败，R4 整体资格未取得。

## 来源与完整性

| Lane | Artifact ID | 原 ZIP bytes | GitHub 官方 SHA-256 |
| --- | ---: | ---: | --- |
| FAST | 15321432750 | 28,462,883 | `5b18b92c20c1a5c25b189c8bc6f17c70475b4d2695bbce48b26ab8d5f4a02dac` |
| FULL | 15321582866 | 56,753,500 | `4b68ad110ac4d2514cc17b7bc56db1c5a17848480b6244ba512e84125df85a7b` |

两份下载均与官方长度、摘要匹配，全部 ZIP CRC 通过。原 API metadata 见 `official-artifact-metadata.json`；`manifest.json` 记录每项原始回执、原日志片段、派生分析的存储及解压摘要。所有片段逐字节取自原 artifact，完整源文件摘要和原行号保留于 manifest；不重复保存整份大日志。

## 原始结果及度量

| 项目 | FAST | FULL |
| --- | --- | --- |
| 真实 R4 输入 / 双重外部物理确认 | 15 / 15 | 15 / 15 |
| 组合、精确组内成员、拆分 | PASS | PASS |
| 黄色按钮路由 | FAIL | FAIL |
| 清理前产品结果 | `FAIL / realExternalR4ButtonNotAccepted` | 同左 |
| Host `released` | false | true |
| 外部最终归还 | false，0 次确认 | false，0 次确认 |
| 产品 `cleanup` | false | false |
| 最终产品结果 | `UNKNOWN / productionRestoreIncomplete` | 同左 |
| Runtime 总资格 | `INCOMPLETE / qualificationGranted=false` | 同左 |

FULL 源码原回执为 PASS：Rust **191** 项通过；Swift XML 实际 **429** 个 testcase，**428 通过、1 跳过、0 失败**。XML suite 属性 `tests=428 / skipped=1` 单独保留；候选的源码、构建和签名结果不覆盖产品资格。FAST 外层 summary 明确 `source=NOT_RUN`。原始 source summary、Swift XML、Rust log、候选回执均已收录，未用后续本地测试结果替换。

延迟定义保持外部 R4 press 至两次匹配的物理 readback，不等于完整事务完成时间：

| 样本 | N | 普通中位数 | nearest-rank p50 | 最大值 |
| --- | ---: | ---: | ---: | ---: |
| FAST 全部物理确认 | 15 | 1628.912 ms | 1628.912 ms | 2417.011 ms |
| FAST 前十个 singleton | 10 | 1731.258 ms | 1641.872 ms | 2417.011 ms |
| FULL 全部物理确认 | 15 | 1608.661 ms | 1608.661 ms | 2934.737 ms |
| FULL 前十个 singleton | 10 | 1601.307 ms | 1593.037 ms | 2934.737 ms |

逐次原值、首个冷样本、后九个暖样本及原回执统计分别保存在 `analysis.json`。没有通过严格清理门的受控 A/B；本包不将不同 runner、不同构建或不同提交之间的单次延迟差解释为提速。

## FAST：三窗已注册，但未接到原最小化 notice

本节行号均指 FAST 原 `independent-runtime/runtime/product.stderr.log`。

- 最后 `returnAfterSplit` 在 **593.540329s** 获得双重外部物理确认；其完整事务仍在最后验证阶段。
- **6334 / 594.372643s**：screen-parameters 读取 `previousReadable=true / readable=true / unchanged=false`；**6335** 随即 takeover。**6337–6339** 停止并撤销观察器，原日志明确窗口 **51、53、54** 都已注册，所以这次不再是此前的目标窗口注册缺口。
- **6353 / 594.459217s** 的 closing-roster 拒绝发生于 takeover 之后；**6362** 导航失败。首个撤权是屏幕签名不相等，后续 Witness 拒绝不能倒置为最初原因。
- 正式 Host 全程没有 `AXWindowMiniaturized` notice、pending 入队、confirmed 或 retire。原 native 请求退出统计为 op8=3、op6=85、op2=86、op3=20、op4=14、op13=3，**op14=0**。

### 最终归还的准确阻塞窗口

**6395 / 594.764963s** 和 **6836 / 605.810596s** 均拒绝窗口 **51 / PID 13470 / birth 1795972883770068 / lifetime 9291DDE2-E3EF-4966-A80E-50799B4D92DD**。原 AX number、PID、frame `[120,386,250,202]` 保持匹配，正向成员 `[12]`、反向 home 命中一次；但 `actualMinimized=true / cgRowCount=0`。要求为原始 visible、`allowMinimized=false`，不能将该状态认作成功恢复可见，也没有正面的退出/消失证据。

**6365、6832** 的系统归还清单均为 **3 个 requirements**，窗口 51 已纳入。**6839** 返回 `released=false`；最后外部 readback 在 **609.761243s** 对同一窗口报 `physicalWindowUnavailableOrChanged`，**6963** 为 `confirmed=false / observations=0`。

末次正式恢复按钮回执 `fast-failed-yellow-return-press.json` 在 **605.672370s** 返回 `issued=false / buttonMissingOrAmbiguous`，匹配按钮 0，AX 树只余窗口 53、54 的按钮。因此 `realExternalR4ButtonNotAccepted` 指最小化后的恢复入口发现失败；黄色操作已由后续 `actualMinimized=true` 证实。夹具最终 command/state 被 quit 覆盖，未单独保留该次黄色动作的准确时点，不能补造时间线。

### worker 已归还，Host 持久事务仍未清理

最终 worker nonce `90c38166-b44b-4a29-9678-0c7eaea9bf5a` / PID **15473** 的原日志：**747、776** 分别双确认窗口 **53、54** 回 home 12；**777** 为 `closed / engineDestroyed=true / pendingDrained=true / status=0 / owned=0`。Host **6392–6393** 确认 CLOSE 成功和 worker 关闭。此前 worker **685–694** 的 sibling 53 暂态 AX 不可用已在 **712** 以两个完整观测、665 ms 恢复，未超 1000 ms 恢复预算。

最终 Host WAL 仍有 owner generation `8DC8DDF9-A592-4EE1-8D0B-0B35C1A0453B`、一个 active scope、owned 窗口 53/hidden51 和 54/hidden52；pending `DEEB1C50-19F5-4A0A-A07D-C919BE665BD6` 的 SHOW51、FOCUS51、HIDE54 三个 primitive 全有 after-image，但 `verifiedDirectoryCommit=false`。原 WAL 与 worker lifecycle 原文均保留。WAL 残留说明整体归还和持久事务未完成，不能据此反推已关闭 worker 仍持有这些隐藏 lease。

## FULL：原 notice 已入队，晚到的成功读取仍失去授权

本节行号均指 FULL 原 `independent-runtime/runtime/product.stderr.log`。

1. **6342 / 1025.501727s** 的最后选择 Batch 已完成，随后才发生本次最小化；不能将 FAST 的未封存事务状态移植到 FULL。
2. **6362 / 1026.083375s** 收到原窗口 **53 / PID 36636 / birth 1795973414089406** 的 `AXWindowMiniaturized`。**6363 / 1026.083641s** 已同步记入 pending。
3. **6364 / 1026.164228s** 得到两次均可读但不同的屏幕签名；**6365** takeover，**6367** 停观察器，**6370** 清理 pending。
4. **6380 / 1026.198932s** 的异步 notice 读取实际成功：`observed=true / minimized=true / onscreen=false`，但它在前述撤权之后返回，没有进入 Host confirmed 或 retire。此行没有 CG row 数，无法判断 Observer 的 Swift 读取经过普通正 CG 记录路径还是 CG0 窄分支；不把 observed=true 擅自写成 CG0 验收。
5. **6378** 的系统归还只有 **2 个 requirements**；**6441–6448** 分别对窗口 **55 / PID 36636**、**56 / PID 36710** 作双重归还确认，**6449** 完成这两项。原窗口 53 已完成 SHOW、没有该次隐藏 lease 或 pending 事务要求，未进入清单。
6. 最终 WAL 为 `{"version":1,"owned":[]}`，**7298 / 1038.087619s** 的 Host `released=true`。但外部验收仍要求三个目标全部可见；最后 readback 在 **1042.116023s** 对窗口 53 报 `physicalWindowUnavailableOrChanged`，**7502** 仍 `confirmed=false / observations=0`。

Host 的两窗口归还与空 WAL，不能覆盖外部三窗口归还失败；产品清理保持 false。两 lane 各三个产品 worker 均有原始 closed/owned0 回执，保留于各 worker 的小片段中。

## 尚未执行的最小化路径与下一诊断断点

两条正式 Host 路径的 **native op14 均为 0**；六个产品 worker 都没有 `see-minimized`、`spacesMiniCompletionMembership` 或 `spacesMinimizedSurface` 调用记录。正式 Host 也没有 `stageMinimizedWithoutDescriptionConfirmed` 成功 trace。因此这次产品失败没有证明 native paired-CG0 处理或最小化 retire 成功。

独立 ABI controller 的 `initialYellowButton`、`yellowButton` 及 cleanup 为 PASS，其 `R4ProductPath=NOT_RUN`。FAST 的 12 个、FULL 的 11 个 `spacesMiniCompletionMembership` 原记录均带有真实 CG 物理记录，`spacesMinimizedSurface` 事件为 0；它们覆盖的是可取得 CG surface 的独立 controller 路径，不能替代正式 R4 observer 路由或 paired-CG0 原生验收。源码的 minimized-surface / Swift 测试通过也单独记录，不冒充实机覆盖。

两 lane 的 screen trace 都只保存 `readable / previousReadable / unchanged`；本包没有可比较的旧/新 displays、usable、scale、rotation、separateSpaces 明细。FAST 的旧 workArea 和 owner topology 哈希、外部侧栏 panelFrame 不能补足该缺口。目前无法区分具体改变字段，也没有证据将其归因于 Dock 或实体显示器变化。后续诊断应记录同次已读取的旧/新拓扑及原 AX notice 丢弃原因；本包不包含该诊断增量的原生结果。

工作区与夹具清理成功，不覆盖产品归还失败。窗口关闭、应用退出生命周期、Host crash/Guardian 等专项均为 NOT_RUN；不授予主线合并、后续发行或端到端提速资格。
