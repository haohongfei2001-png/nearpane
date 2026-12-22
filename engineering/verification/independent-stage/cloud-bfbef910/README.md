# bfbef910：正式 R4 原始运行

- 产品提交：`bfbef9102d5edd5fe235aa8aff0b8afa49200240`，父提交 `814dfc81ca9a92badca321d41152ad21aae995e7`。
- [原生运行 46278973585](https://github.com/haohongfei2001-png/nearpane/actions/runs/46278973585)，原始 push / attempt 1。
- 本目录收录原始 FAST、FULL 结果和必要源码验证回执。两个产品 lane 均 FAIL；diagnostics job 成功不代替正式产品验收。没有用重跑覆盖原失败。
- **正式 R4 仍未获资格；没有受控性能提升结论。**

## FULL：实际 raise 已执行，后续健康查询超时并归还

| 项目 | 原始结果 |
| --- | --- |
| 源码与候选 | Swift XML **394 项：393 pass、1 skip、0 failure/error**；Rust **188 pass**；candidate 的 sourceChecks/fullBuild/bundleSignature 均 PASS |
| 新回归 | `reselectingAFocusedVisibleGroupRepairsOnlyDisplacedStacking(_:)` 在原 XML 中通过，保留参数化测试名称，不把两种参数另报成两条 XML case |
| 正式 R4 | **FAIL / R4SwitchReadbackFailed**；2 次实际外部输入、1 次双物理切换确认、0 个显式 settled 检查点 |
| 原生 raise | `full-product.stderr.log.gz:238`：窗口 52、PID 34622，实际 AXRaise 返回 `axError=0`，primitiveOrdinal=2 |
| 测得延迟 | 唯一成功输入 **3185.342125 ms**，为实际 R4 输入到两次匹配物理读数；一个样本且跨 runner，不能宣称相对 814 提速或退步 |
| 首个底层失败 | 第一 worker 的窗口 54 健康检查，read=661.250 ms，health 总计 689 ms 超过既有 650 ms 预算，completeObservations=0，detail=217 |
| 最终归还 | released=true、cleanup=true、三窗两次外部归还读数，WAL owned=[]；未到达组合层级和黄色按钮用例 |

首个 owner 的 worker 原始日志 `full-first-worker.jsonl.gz:520–531` 将这次超时进一步分解：其中一个 `CGWindow` description 查询为 **141.556 ms**，onscreen ID 查询 **49.632 ms**，AX window-list 查询 **183.155 ms**；view 总计 **658.231 ms**。这些阶段是嵌套墙钟时间，不能相加冒充独立节省量。

第二次点击发生于 **935.7031226667**，其间后台目录读取 **935.4028496667–936.2627285417**。目录返回后，`idleObserverReadContext(navigation:)` 在 **936.3048254167** 触发系统接管，当前 metadata scope 随后以 drained=false 结束，导航取消并归还。这组顺序指出需要检查后台读取与新输入的交错，但**已有真实 worker 健康超时，不能仅凭导航发生变化就认定撤权错误，或删除健康检查**。

之后重启的 worker 还遇到一次独立启动超时：进入主队列及时，`NSPanel` 初始化却用了 **388.313 ms**，超过约 350 ms 的 open allowance，返回 status=2/detail=217。最终出现的 metadata-scope 拒绝晚于这些失败。关键原始行索引见 `full-analysis.json`；两个相关 worker 日志完整压缩保留。

本轮 FULL 已证明修复后的 Stage AXRaise 确实执行并成功返回，但没有执行到原先失败的跨应用组合窗口组层级检查，因此 **P0 完整原生回归仍未完成**。本机型/系统记录为 VM、build 26A434、SIP disabled；不授予 26A428 + SIP enabled 的目标环境资格。

## FAST：首个 opening Witness 被辅助窗口身份读数阻塞

| 项目 | 原始结果 |
| --- | --- |
| 原生桌面准备 | READY，真实当前普通桌面 12，有系统 UUID；本次没有重现 814 FAST 的准备阻塞 |
| 独立引擎 | `FOREIGN_ENGINE_PASS` / verified / cleanup=true；不是正式 R4 产品通过 |
| 正式 R4 | **FAIL / R4SwitchReadbackFailed**；1 次实际外部 R4 输入、0 次双物理切换确认、0 次 settled 检查点 |
| 首次拒绝 | `stageHostRoleReadRejected`，随后 `witness-read-rejected` / opening-roster / sequence=0；bindings=0、claims=0 |
| Stage AXRaise 补丁 | 原始产品日志中 `stageHostFocusRaise` 为 0 次，未走到该修复路径；不能据此次失败判为层级修复回归 |
| 正常归还 | released=true、cleanup=true，三窗均有两次外部 home/frame/onscreen 归还读数；WAL 为 `{"owned":[],"version":1}` |
| 后续阶段 | 组合/拆分、黄色按钮等未因这个失败获得新的通过证据 |

### 新增的明确身份关联

`fast-product.stderr.log.gz` 原始第 160、162、164 行与 `fast-FixtureB.stderr.log.gz` 第 3 行给出同一组身份：

`pid=14851 / birth=1795966644652750 / window=86`。

Fixture B 在 uptime **621.6156145** 通过自己实际的 AppKit 对象记录了可见的 **NSLocalWindowSharingWindow**。该时间处于 Host 原生目录读取区间 **621.5011851667–623.2186242917** 内；Host 同次目录的精确身份行也包含窗口 86。两个来源保留各自坐标系，关联依据是实际窗口编号与进程代际，不能仅凭 66×20 的尺寸分类。

随后角色查询在 **625.1239680417–625.2392317917** 得到 0 个目标候选。实际 AX 列表有 2 个元素：已知窗口号 56 一个、未知窗口号一个。opening Witness 因此拒绝，调度在 `initial-witness` 处返回，未执行修复中的 Stage raise。

Fixture B 第 4 行的稍后清单不再列出 86，第 5 行则记录新的辅助窗口 88。这些自有 AppKit 清单不是同一时刻的 CG 离场证明，不能用来放宽普通窗口身份核对。新证据解决了此前仅靠几何猜测的缺口，支持继续检查预览采集产生的辅助窗口及采集收尾；它没有证明所有历史未知窗口都是这个类。

完整定位值和原始行索引见 `fast-analysis.json`。原始 Host 与 Fixture B 日志完整 gzip 保存，未裁剪正文；其余仅保留必要结果、准备/清理、输入与 WAL 回执，避免重复打入大型构建日志和候选包。

## 来源与完整性

FAST 官方 artifact **15316524731**，26,569,130 字节，SHA-256：

`c4fd6b43426240062a509405f91682dc87a1253af77bb4368cb13139bba7c1c7`。

已与官方 artifact digest 对照，下载 ZIP CRC 全部通过。`manifest.json` 为每个原始文件记录 artifact 路径、解压后字节数和 SHA-256，以及仓库内保存字节的哈希。`official-artifact-metadata.json` 保留此次读取的官方 metadata。这里的文件核验不改变原生产品失败或目标系统资格。

FULL 官方 artifact **15318001129**，55,018,595 字节，SHA-256：

`5a3241dafbe4e86706cac6e7a9d69f59d696f2162cc7114f27819a4b448f4aa9`。

FULL 同样已对照官方 digest 并检查 ZIP CRC。源码汇总、原 Swift XML、Rust 测试日志、candidate 回执和产品/窗口恢复原始结果随本目录保存；大型编译日志与候选 App 继续由原 artifact 保留。
