# b7247b3d FAST / FULL：组合/拆分通过，黄色按钮与最终归还失败

本包保存 PR #16 在提交 `b7247b3dca880e2f04c7a18747a611d9cf01993a` 上的新原生证据。来源为 [workflow run 46283226319，attempt 1](https://github.com/haohongfei2001-png/nearpane/actions/runs/46283226319) 的 FAST artifact `15319466197` 和 FULL artifact `15320020840`。以下主体为先完成的 FAST 诊断；末节补充 FULL 的源码结果和同类真实产品失败。同机性能对照及 Guardian 崩溃恢复不在本包范围内。

原 ZIP 为 27,817,109 bytes；GitHub 官方 SHA-256 为 `ad088d468285b2330027ee7f761fe7db374cd6401f22cb8be8332c00c1856a04`。本地下载的长度、SHA-256 与全部 ZIP CRC 均匹配。官方 API 返回保存在 `official-artifact-metadata.json`；`manifest.json` 将每个原始回执、日志片段和派生分析绑定到原 artifact 路径及摘要。日志片段保留原始行字节，行号范围记录在 manifest；片段不冒充完整日志。

## FAST 实际结果

| 项目 | 原始结果 |
| --- | --- |
| 真实 R4 输入及双重外部物理确认 | 15 / 15 |
| 跨应用组合、组合内精确成员、拆分 | `groupMergeSplit=PASS` |
| 正式黄色按钮路由 | `yellowButtonRouting=FAIL` |
| 清理前产品结果 | `FAIL / realExternalR4ButtonNotAccepted` |
| 最终退出归还 | `released=false`；外部归还确认 0 次 |
| 最终产品结果 | `UNKNOWN / productionRestoreIncomplete`；`cleanup=false` |
| 工作区与夹具 | 准备 `READY`；工作区删除成功；两个夹具正常退出 |
| Guardian / 崩溃恢复 | 未运行；没有 Guardian 恢复回执 |

15 次双重物理确认不等于 15 个完整事务都已提交。最后 `returnAfterSplit` 在 512.289862s 获得窗口、焦点和空间的双重外部确认，此后黄色按钮发生于其最终事务验证尚未完成时；最终 WAL 仍有该事务。工作区和夹具清理成功也不能覆盖产品归还失败。

### 本次延迟

度量保持原定义：外部 R4 press 至两次匹配的物理 readback，不将其写成完整事务完成时间。

| 样本范围 | 数量 | 普通中位数 | 原回执 nearest-rank p50 | 最大值 |
| --- | ---: | ---: | ---: | ---: |
| 全部成功物理切换 | 15 | 1397.793 ms | 1397.793 ms | 1997.401 ms |
| `singletonCycle/0…9` | 10 | 1417.532 ms | 1397.793 ms | 1997.401 ms |

首个 singleton 为冷启动样本，1997.401 ms。逐次原值和分组统计见 `fast-analysis.json`。这是 FAST 诊断环境的一次观测，不是与其他 runner、Release FULL 或此前提交的受控 A/B；本包不据此计算或宣称优化百分比。最后 primitive 同 scope 验证的后续性能优化不属于这个已运行提交。

## 失败链路与可修复断点

下面 Host 行号均指原 artifact 的 `independent-runtime/runtime/product.stderr.log`。本包只提取相关范围，完整原文件摘要保存在 manifest。

1. **缺少当前窗口的最小化观察。** Host 6501–6509 为拆分后的观察器注册；6509 在 511.027084s 仅注册窗口 56 / PID 10954。最后选择窗口 53 后，外部物理确认在 512.289654s 完成；后续 takeover 时 Host 6856 仍仅持有窗口 56 注册，`pendingMinimized=[]`。完整 Host trace 没有最小化 notice/queued/drain 事件。当前注册窗口集合未及时覆盖刚恢复的真实窗口，原始日志已能证明这段缺口。
2. **物理状态变化发生于最后验证尾部。** Host 6839 在 512.812789s 对窗口 53 拒绝 `front-focus`：front PID 为 0，没有前台 AX focused element。6839–6845 同批读取因此失败；不能把这次实际不稳定读当作成功最终验证。随后 6854 在 513.052355s 由 `NSApplicationDidChangeScreenParametersNotification` 触发 takeover；6863 的 reader 取消发生在 takeover 之后。日志没有同时刻的显示器几何前后值，不能仅据该 notification 断言物理拓扑改变或 Dock 导致改变。
3. **worker 成功完成隐藏窗口归还。** 最终 worker 为 nonce `ff68aae6-06a9-465e-8479-61f3d08cf925`、PID 12895、generation `35FB16EA-5336-4C51-B261-760AD0FA03C8`。其原日志 731 / 760 分别确认窗口 55 / 56 归还 home 12，均 `positiveFullViews=2`；761 为 `closed`、`engineDestroyed=true`、`pendingDrained=true`、`status=0`、`owned=0`。Host 6892 的 CLOSE op13 为 `status=0 / detail=225 / owned=0`，96.455 ms；6893 确认 worker 已关闭。
4. **归还资格具体卡在黄色目标窗口 53。** Host 6894 在 513.262231s、7414 在 524.362173s 均记录同一个窗口：PID 10952、birth 1795969396354452、number 53、lifetime `40FCCA05-6388-4AB5-AD6F-573E34BF19B9`。原 AX 身份仍匹配，原 frame `[120,386,250,202]` 保持；`actualMinimized=true`，正向空间成员 `[12]`，反向 home 命中 1；但 `cgRowCount=0`。要求的原始可见性为 `visible`，`allowMinimized=false`，故归还检查拒绝。窗口并未得到“恢复可见”的双重确认，也没有正面的关闭/进程退出证据。
5. **最终报告忠实保留失败。** 524.407788s 退出返回 `released=false`；最后外部 readback 在 528.289519s 对窗口 53 报 `physicalWindowUnavailableOrChanged`；528.441297s 返回 `confirmed=false / observations=0`。随后夹具自身 quit 的末态文件不能替代这些归还见证。

worker 在黄色按钮期间还记录 sibling 窗口 55 的一次临时 AX 读取不可用：674–679 为 `AXError=-25204 / detail=230`，但 696 明确 `spacesHealthReadRecovered`，468 ms 内得到两个完整观测，未超 1000 ms 恢复预算。其后 CLOSE 与两个隐藏窗口归还均成功。该临时问题保留于原片段，不应把它误写成未恢复的 backend 故障。

## WAL、ownership 与恢复边界

原 `stage-visibility-v1.json` 保留在 `fast-visibility-wal.json.gz`。最终 Host WAL 仍绑定上述 generation 与原始 home UUID `C485ACE3-E813-2D4A-C2A8-58B08B551653`；`activeScopes` 未清空，`owned` 为窗口 55 / hidden 51 及窗口 56 / hidden 52。`pending` intent `0A83714C-08B7-42F0-985F-08D779293198` 含 SHOW 53、FOCUS 53、HIDE 56 三个已有 after-image 的 primitive；`verifiedDirectoryCommit=false`。

原生 worker `owned=0` 与 Host WAL 保留是两个不同层次的事实：前者证明该 worker 完成了自己的归还，后者仍等待整个事务要求的独立归还证据。窗口 53 已原生最小化而未按产品路径退休/恢复，故严格返回验证没有通过。此次最终归还失败与黄色按钮缺口发生在同一窗口、同一事务尾部；修复应完成真实的最小化意图接续与状态封存，不能通过放宽身份、缺失 CG row、最终可见性或 WAL 清理条件获得 PASS。

Spaces 正常关闭路径由原 worker 归还其 leases；本次没有执行或证明 Corner Guardian 的崩溃恢复。包中不将随 app 携带的 Guardian 二进制视作恢复证据。R4 仍不具备整体合并或后续发行资格。

## FULL 补充：源码通过，Release 产品仍在同一窗口状态失败

FULL 原 ZIP 为 56,180,178 bytes，GitHub 官方 SHA-256 为 `c061ec4275ee51f3569693ecbc63926fd8d1dde439014746704b38e750c8bc79`；本地长度、摘要及全部 ZIP CRC 匹配。原始 API metadata、源码 summary、Swift XML、候选回执、产品回执、WAL 与必要 Host/worker 片段按 `full-` 前缀收录，不重复保存构建大日志。

源码 summary 为 PASS：Rust 188 项通过；Swift 实际 XML `testcase` 数为 417，其中 416 通过、1 跳过、0 失败。XML suite 属性 `tests=416 / skipped=1` 单独保留，不用该属性抹掉实际跳过项。候选回执的 `sourceChecks`、`fullBuild`、`bundleSignature` 均为 PASS，`qualificationGranted=false`。

Release 产品同样为 15 次真实输入、15 次双重物理确认、组合/拆分 PASS；黄色按钮 FAIL、`released=false`、外部归还确认 0 次、`cleanup=false`，最终 `UNKNOWN / productionRestoreIncomplete`。全部 15 个物理切换的普通中位数与原 nearest-rank p50 均为 **1138.666 ms**，最大 **1626.264 ms**；仅前 10 个 singleton 的普通中位数 **1122.676 ms**，nearest-rank p50 **1106.685 ms**。FAST / FULL 不同构建与执行条件，不能相互充当性能对照。

FULL Host 6786 在 1180.625927s 收到 screen-parameters notification 并 takeover，6788 仍只注册了窗口 56。6842 在 1180.815524s 首次拒绝归还窗口 53 / PID 40101 / birth 1795970000932003；7348 在 1191.928721s 再次拒绝。原 AX 身份、原 frame 和 home 12 双向成员关系都匹配，但 `actualMinimized=true / cgRowCount=0 / allowMinimized=false`，与 FAST 的最终物理缺口相同。FULL 的该段首个记录拒绝为 takeover 后 `fresh-directory` 失败，不把 FAST 的 `front-focus` 首拒绝移植到另一 runner 的时间线。

FULL 最终 worker `73e6a63d-10cd-405f-a714-ea30223aa08c` 的 731 / 760 行分别双确认窗口 55 / 56 回 home 12；761 行正常 closed、owned 0。674–679 的 sibling 55 临时 AX 读取不可用也在 696 行以两个完整观测、457 ms 恢复。Host WAL 仍保留 owner generation `A622C1D1-E043-4CF2-86B2-23E4F9F7F55C`、两个 owned 记录及三个有 after-image 的 pending primitive；产品最终清理未完成。源码通过和较低的单次 Release 延迟都不覆盖此失败。
