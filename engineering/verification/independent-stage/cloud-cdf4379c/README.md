# cdf4379c FAST / FULL：选择接续分别遇到前台确认与目录读取失败

本包对应 PR #16 提交 `cdf4379c312a00f5598481100b859e7a33b3486d` 的 [workflow run 46290871067，attempt 1](https://github.com/haohongfei2001-png/nearpane/actions/runs/46290871067)。FAST 完成前六次、FULL 完成前两次正式 R4 双重物理确认后停止；两轮最终均完成三窗口真实归还，但完整调度资格仍为 FAIL / INCOMPLETE。两轮均未执行到组合、黄色按钮和本次新增的屏幕差异诊断路径。

## 来源与完整性

| Lane | Artifact ID | 原 ZIP bytes | GitHub 官方 SHA-256 |
| --- | ---: | ---: | --- |
| FAST | 15321923569 | 27,792,957 | `1f96aab47ed2801cdce9f1381fab7f7114ec5718aa51b0eabb4a9dbd9a03517f` |
| FULL | 15323135313 | 55,863,936 | `b4b42c05b517c527a7a1432421831abb0a54104396e2306aee12c76245c4af8e` |

两份下载均再次独立核对官方长度与摘要，并通过全部 ZIP CRC。官方 API 回执见 `official-artifact-metadata.json`；`manifest.json` 记录原始回执、逐字节日志片段及派生分析的摘要。片段保留完整源日志摘要和原行号，不重复保存整份大日志。原 artifact 及本包均按实际 cdf4379c revision 标记，不以随后本地修改的结果替换本轮结果。

## 原始资格与延迟

| 项目 | FAST | FULL |
| --- | --- | --- |
| 实际 R4 输入 / 双重外部物理确认 | 7 / 6 | 3 / 2 |
| 组合、拆分 | NOT_RUN | NOT_RUN |
| 黄色按钮路由 | NOT_RUN | NOT_RUN |
| 清理前及清理后产品结果 | `FAIL / R4SwitchReadbackFailed` | 同左 |
| Host `released` / 产品 `cleanup` | true / true | true / true |
| 最终外部三窗口双重归还 | true，2 次确认 | true，2 次确认 |
| 最终 WAL | `owned=[]`，无 pending/owner/scope 残留 | 同左 |
| Runtime 总资格 | `INCOMPLETE / qualificationGranted=false` | 同左 |

FULL 源码回执 PASS：Rust **191** 项通过，Swift XML 实际 **429** 个 testcase，**428 通过、1 跳过、0 失败**。XML suite 属性为 `tests=428 / skipped=1`，原文保留。候选源码、完整构建和签名均 PASS；这些结果不覆盖 R4 产品路径的失败。FAST `source=NOT_RUN`，不替它虚构源测试。

以下仅是失败前成功样本，定义为真实 R4 press 至两次匹配物理 readback；既不包含失败操作，也不代表完整事务完成耗时。

| 成功前缀 | 样本数 | 普通中位数 | 回执 nearest-rank p50 | 最大值 |
| --- | ---: | ---: | ---: | ---: |
| FAST | 6 | 1888.130 ms | 1872.752 ms | 2434.336 ms |
| FULL | 2 | 1920.395 ms | 1309.931 ms | 2530.858 ms |

FAST 首次冷样本为 2434.336 ms，后五个暖样本中位数为 1872.752 ms；FULL 首次为 2530.858 ms，唯一暖样本为 1309.931 ms。原值及两种中位数定义分别保存在 `analysis.json` 和原 product receipt。样本前缀不同，构建与 runner 也不同，不能把这些数字与此前完整 15 次结果比较后宣称提速，更不能用两次成功样本替代完整循环。

## FAST：第七次停在严格应用前台确认

本节行号均指 FAST 原 `independent-runtime/runtime/product.stderr.log`。

- 第七次选择为 `singletonCycle/6`，目标 **53 / PID 11942 / birth 1795974357740423**；外部输入 **538.175651s**，Host 接到输入 **538.225973s**。
- **2480 / 539.615549s**：该阶段 native health 请求成功，status 0。**2498 / 539.754391s** 的完整 Witness 88 仍确认原前台 **11945 / window 56**；**2499** 释放该 metadata scope。
- **2500 / 539.849161s**：目标应用收到 `AXFocusedWindowChanged`。此通知证明进程内部焦点窗口变化，不等价于系统前台 PID 已切换。
- **2503–2505 / 540.884375–540.884813s**：engine、session 与 Host 进入 focus 错误后的冻结路径。**2515 / 540.888495s** 的唯一明确错误为 `macOS 未将所选应用带到前台。`。
- 该文字对应本提交 `FocusCurrentWindow.swift:126` 的 `waitFor(0.9) { frontPID() == id.pid }`。此前的 main-window / 当前桌面 admission 已通过；若本次执行了 frontmost AX setter，它的返回必为 success，否则会由前一条件报出不同错误。现有日志没有记录 setter 是否执行及逐次 frontPID 原读取，不能进一步确定这两点。
- 本轮 `stageHostFocusRaise` 只有前六次且均 `axError=0`；最后一条为 **2136 / 537.108920s** 的窗口 56。第七次尚未调用 AXRaise，不能归因于 AXRaise 或层级验证失败。

本提交 `SystemEvidence.swift:291–294` 的 `FrontFocus.verifiedPID()` 连续执行两次完整前台读取，核对 NSWorkspace PID、进程身份和 AX 焦点连续性；`FocusCurrentWindow.swift:70` 的 `try?` 将读取拒绝折为 nil。现有证据无法区分应用实际未置前、NSWorkspace 观察延迟和 AX 读取／连续性失败，因此不据此扩大超时、重试或降低前台证明。StageHostWindow 的 5 秒 primitive fence 在上述 fresh preflight 后才开始；到冻结约 1.13 秒，没有整体 5 秒 deadline 耗尽的证据。

**2574 / 541.202282s** 已完成该次系统归还。最后一次失败切换读回在 **545.845343–545.932503s** 确认前台确为 11942 / 53，但它发生于归还之后；窗口 55、56 已回 home 并显示，因此不满足该切换所要求的 hidden 状态。这个晚读不能反证先前 0.9 秒等待时的系统状态。

## FULL：第三次选择与实际不完整背景目录读相交

本节行号均指 FULL 原 `independent-runtime/runtime/product.stderr.log`。

1. 前两次分别选择窗口 **53、55 / PID 42893**，均获双重外部物理确认；第三次 `singletonCycle/2` 目标为 **56 / PID 42896**，外部输入 **1229.912092s**。
2. **838** 的 background observer read revision 57 在 **1229.910729s** 启动，native 读取区间 **1229.912014–1229.925057s**。**839–847** 是新选择入队、系统上下文确认和 preview drain；**850 / 1229.918474s** 新 witness metadata scope 预留时 `pendingProducer=true / pendingPublisher=true`。
3. **855** 原始完整性诊断：第一轮 census 的 `ownersChecked=6 / ownersUnavailable=6 / acceptedWindows=0`，第二轮 `ownersChecked=6 / ownersUnavailable=0 / ownersAccepted=3 / acceptedWindows=19`，其中另三 owner 非 regular。结果为 `catalogComplete=false`，包含 `windowRosterChanged` 和各窗口身份／边界证据不一致。这是实际未完整读取的目录，不能将 unavailable 解释成应用已经退出，也不能把坏读当作成功样本丢弃。
4. **856 / 1229.928487s** 发布该 fresh 但不完整的目录；**857–858 / 1229.928625–1229.928769s** 由 `StageWindowEngineHost.observeEnvironment:259` 执行 takeover/freeze。**865** 原 witness scope 以 `drained=false` 结束；**869 / 1229.937144s** 报 `窗口或焦点已变化，本次切换已停止。`。
5. **928 / 1230.098423s** 完成首轮两项系统归还。之后还出现两个 owner generation 的重新接续与撤权；它们未产生额外成功 R4 物理切换。必要的后续冻结、归还和全部 worker 关闭原记录均保留，不把后续恢复重排为最初失败原因。

此轮首个拒绝不是 FAST 的 frontPID 等待，也不是屏幕拓扑通知、黄色按钮或最后 health yield。第一轮为何同时未取得六个应用 owner 尚缺更底层读取事实；严格完整性拒绝保持有效，后续修复不能直接忽略该目录错误。

## 归还、worker 与仍未运行的产品路径

FAST **2715–2717** 的最终 shutdown 返回 `released=true`；**2735 / 547.017109s** 为外部 `confirmed=true / observations=2`。FULL **1747–1786** 的 shutdown 返回 true；**1794 / 1238.307631s** 为同样的三窗口双重外部确认。两条原 receipt 均逐窗保存 frame、home 与 onscreen 真实结果，而非仅信任 Host release 标记。工作区和 owned fixture 清理也通过。

FAST 唯一 worker PID **12662** 在原 worker log **2006** 关闭；FULL 的 PID **43718 / 43786 / 44132** 分别在各自 log **801 / 614 / 375** 关闭。四份原 closed 记录均为 `status=0 / owned=0 / engineDestroyed=true / pendingDrained=true`，相应 lifecycle 身份与归还确认片段单独保存。两条最终 WAL 都只有 `owned=[] / version=1`；本次没有遗留 worker ownership 或 WAL pending 的证据。

两条正式 Host 都没有 `screen-parameters-observed`、minimize pending / confirmed；native op14 均为 0，产品 worker 中没有 `see-minimized`、`spacesMiniCompletionMembership` 或 `spacesMinimizedSurface`，Host 也没有 Swift CG0 成功 trace。本次新增的屏幕差异／AXMini 丢弃诊断未进入相关路径，故没有旧新 topology 差值；不能用这轮结果判断这些诊断改变了 focus 语义或 P2 行为。

独立 ABI controller 的 operation 与 cleanup 为 PASS，但其 `R4ProductPath=NOT_RUN`。FAST 的 12 条 `spacesMiniCompletionMembership` polling 记录中，11 条有正 CG surface，一条为 `cg=null / cgError=217 / minimizedError=230`（原 `engine.stderr.log:1590`，窗口 53，elapsed 246 ms）；FULL 的 11 条均有正 CG surface。两者 `spacesMinimizedSurface=0`，没有成功 paired-CG0 helper 记录，不能将一条不完整 polling 读认作该路径验收，也不能以 controller PASS 替代正式黄色按钮路由。窗口关闭、应用退出生命周期、Host crash / Guardian 等专项仍为 NOT_RUN。未授予主线合并、后续发行或受控提速资格。
