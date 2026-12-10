# R4 Beta 与 Stable 0.0.9 集成

本轮范围是所有者 2026-12-09 的要求：继续开发，不干扰正式版，只集成。成果保留在原 [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 与 `pro/independent-stage-engine-20261126`，不合入 main，不发行或替换日用安装。

## 当前结论

源码已集成并推送原 Beta PR，产品候选身份为 **0.1.0（130）**。当前产品源码为 [`0bcc8ec4`](https://github.com/haohongfei2001-png/nearpane/commit/0bcc8ec4fce93e31b50cdfc7bbd22dd540ad39f0)，后续文档提交不改变该产品源码。

- **本轮修复：** 慢但有效的原窗完整读回不再仅因跨过内部 650 ms 观察窗口被改判未知。隐藏、显示和原 home 归还统一处理，仍需在原请求期限内取得两次独立完整确认；取消、身份、几何、scope 冲突和真正缺读继续拒绝，不重发移动。
- **当前实测通过：** portable Rust 212 项、macOS Rust 254 项、Swift 773 项（另 1 跳过）、完整 Release；主 R4 24 次真实输入及全屏/Split View/组拆合/系统共存通过，另有 Host crash 自行归还和重启后 9 次生命周期调度通过。相同新增慢正证用例在 `5053d406` 旧实现确定失败。
- **历史失败保留：** `5053d406` 原生启动自检第一完整读回是正证，但其 1368.439 ms 耗时触发旧 650 ms 完成界限，第二份完整读回未执行，整轮仍为 FAIL；原三窗归还与环境清理通过。该轮未进入 Split View，不能判定此前的短暂 AX 分类复读修复是否已解决配对。
- **当前验证边界：** `0bcc8ec4` 原生核心流程及完整 public push 集成回归、Beta 工程应用构建通过。跨 650 ms 正证与短暂 AX 分类异常分支本轮未自然触发，由源码回归覆盖。首次调度长尾仍为 OPEN；物理桌面手势和独立 production mixed workflow 未运行，overall 仍 INCOMPLETE，未授予正式发行资格。

## 源码与产品行为

- 已实际合并 Stable 0.0.9 集成基线 `a13dfbc8284f7e94ba0bdd5cfe5a4e7d22fe62f2` 与此前未回流 Beta 源码 `76a8527df53755d0c43945b6141a828f2f7f756c`；合并提交为 `0ef0c1d69782708ec96111e9eb882b46909892fe`，两条原历史保留。
- 当前源码为 `0bcc8ec4fce93e31b50cdfc7bbd22dd540ad39f0`。Beta 工程候选身份为 **0.1.0（130）**；该身份不表示正式发行，也不替代独立进行的 Stable 0.0.10 开发。
- 接入按钮板与单领域工作板、异步配置与模块服务、连续记事本、独立截图与文件板、现行设置/主窗口和 44×82 pt 恢复竖条。切换领域只改变呈现，保留 R4 运行及原窗口控制责任。空间总览请求定位到相应显示器，选择 Spaces 并按需临时展开，不改用户保存的最小化偏好。
- 原 R4 独立引擎、真实工作组、窗口隐藏/恢复、原生系统交互与归还边界保留。失败的避让交接先完成原窗和日志恢复，再自动恢复普通避让，不再要求用户重新开关功能。
- 已发布版本的模块与资料兼容继续验证；修正官方前驱版本表，不将未发布的构建加入正式前驱名单。

## 预览修复的范围

持续显示 Spaces 时，短暂缺读或同会话的慢目录读取不会再清空原窗口 lifetime。Gallery 保留已有流，等待新的有效目录；不借旧目录授权窗口操作，不在未知目录下新建流。会话/窗口身份实际变化、权限撤销、物理几何变化、原首帧时限继续有效。

等待目录恢复时保留真实待发布帧，避免丢弃静态窗口最后一张变化帧后，原生输出因未确认发布而永久抑制后续空闲帧。只有实际图像保存成功才确认发布；空闲帧携带原生接收时间，不用主线程消费时间制造新鲜度。

`65ed56eb` 进一步取消连续有效原 SCStream 的纯年龄驱逐。Apple [WWDC22 10156](https://developer.apple.com/videos/play/wwdc2022/10156/)说明采集在有样本时回调，idle 没有新的 IOSurface；[minimumFrameInterval](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/minimumframeinterval)限制最大更新频率，并不提供周期心跳保证。因此静态源的最后真实图像不应仅因 12 秒无回调而消失。当前图像、离场记忆和 DEBUG 检查统一要求同原 live、同 incarnation、已发表同 epoch、非未知读缺口；原始接收与发表时间不变。普通路径继续核对当前权限、owner、几何/onscreen/sharing；原有调度中展示路径及独立 previousImage 历史通道未扩展。没有活流、未知读缺口及暂停缓存仍采用原 12 秒界限，首帧仍为 5 秒。未新增周期重启或系统查询；静默流的最后已知内容不冒充已取得新的像素证明。

另保留此前修正：首帧是否已实际到达与主线程是否已发布分开判断；删去每帧重复枚举全应用窗口的阻塞查询；歌词内容宽度绑定既有板宽，保留正常 192 pt 内容高度及真实滚动。

主动切出 Spaces 是不同事件：隐藏其预览后允许停止/重建流。第 28 个原生场景在歌词与 Spaces 间切换，检查同一面板、原来的真实 PID/进程出生时间/窗口编号和几何，以及返回后的新鲜图像，不错误要求跨领域沿用同一采集流。持续可见的 nil/慢读缺口另有身份连续性回归。

## 当前修复与验证

`8a46d828` 在同一原生 SpaceBoundary 内只解析一次隐藏空间成员表，保留逐窗原生查询和两次独立边界；`5053d406` 为 OriginalHome 归还中明确的 AXCannotComplete 增加现有 650 ms AX 预算内的一次只读复查。普通 SHOW、其他错误及实际 move 的次数保持原语义。

随后 [`5053d406` 原生运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/48443232508) 暴露独立的确认期限误用：启动自检窗 87 归还 home 12，ACK 65.458 ms；第一完整正证 1368.439 ms，closing scope 与原 Authority 均通过，原 9 秒请求只使用 2530.596 ms，仍被内部 650 ms 完成界限拒绝。第二份完整确认未运行，历史 FAIL 不改写。原件 artifact `16355651683`，SHA-256 `d031b32ba54ae64160d275008c4a723a60f6f984868ea98b134231efa7482fdd`。

`0bcc8ec4` 将这两种时限职责分开：650 ms 仍约束未确认的 placement 等待和首次完整读回入场；已经开始并成功的原窗读回可以在原 request deadline/cancel/epoch 约束内完成第二份独立读回。每份仍重新核验原 AX 身份、双向成员、几何、scope 和 Authority。真正 Membership/Readback/AXCannotComplete 继续使用原 120 ms 恢复期限。没有扩大全局请求、重复 move 或把第一次证据复用为第二次证据；trace 字段改为准确的 `firstFullViewStartBudgetMS` 与 `positiveCompletionAuthority=originalRequest`。

portable Rust **212 PASS**。共享虚拟时钟的原请求 Authority 覆盖 SHOW/HIDE/RELEASE_SPACES 的慢首读、慢次读、慢 scope、首读入场限制、原请求在两读前/中/后到期、取消/epoch、scope/身份/几何冲突及第二读真实 miss。仅将两个生产文件恢复到 `5053d406`，相同新增慢正证用例确定失败（SHOW、首 view 650 ms、原请求 2 秒有效时返回 TIMEOUT）。本候选云端运行：[Independent](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452778397)、[Public PR](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452786473)、[Public push](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452778373)。

### 0bcc8ec4 完整集成终态

[Public push 48452778373](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452778373) 完成 **success**。实际源码套件 2241 tests / 296 suites，108.182 秒；xUnit **2235 执行通过、6 skipped、0 failure/error**。优化编译、完整原生应用、native input 与 Beta measurement kit 均通过。真实 app 的 Info.plist 为 **0.1.0（130）/ beta / clean / source 0bcc8ec4**；[精简原件](public-0bcc8ec4-terminal.json)。

工程日志 artifact `16357894407` 与 native input artifact `16359556433` 的下载摘要、ZIP CRC 均核验；内部 app ZIP SHA-256 为 `330f7309384cac8f03e657fd27dc9dd84bb371e94f0dcb289017bc0d65933398`，engine archive 为 `286eaa4dc8463ea845cda6123d19e7d659f1bffaf013831aa19aaf64a31dcd0d`。分发 Host/modules 打包、安装 smoke、Sparkle 及 public-profile 升级 lane 按 Beta 条件跳过，本轮交付范围为开发集成。[Public PR 48452786473](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452786473) 于 10:29（北京时间）亦确认终态 success，源码与完整应用构建步骤通过；只核对一份 push 的完整 xUnit 和应用原件，不重复下载相同范围的 native input。

### 0bcc8ec4 原生终态

[Independent 48452778397](https://github.com/haohongfei2001-png/nearpane/actions/runs/48452778397) 在准确源码 `0bcc8ec4` 完成。artifact `16358389429`，81,672,334 bytes，SHA-256 `b4820858260aa1f6777033dc5b379f4bb54678d6164940cf2639d602bfacfcbf`，下载摘要和 ZIP CRC 均核对；[精简原件](r4-0bcc8ec4-terminal.json)。

| 范围 | 实际结果 |
| --- | --- |
| macOS 源码及构建 | 17 项检查 PASS；Rust 254 PASS，Swift 773 PASS / 1 skipped；完整 Release、内嵌工具和 bundle 签名 PASS |
| 真实主 R4 | PRODUCT_R4_PASS，24 次真实输入与原窗读回；全屏、Split View、组拆合、黄钮、Mission Control、App Exposé、桌面切换/显示桌面 PASS |
| 全屏/分屏后控制 | 原 panel 80 保持；samePanel、originalHome、ordinaryDispatch、panelReady 均为 true |
| Host crash / 重启 | Host exit -9，helperSignalSent=false，前后独立原窗读回及同 profile 重启 PASS；原 ledger 未变 |
| 重启生命周期 | 独立 9 次输入；新建/关闭窗口、退出应用及幸存窗口继续调度 PASS。这些在 full product step 内真实运行，不能因额外 workflow lane 跳过而记成未执行 |
| 共存与清理 | 主 R4 和重启生命周期均保持原记录，最终六个共存模块停用；原窗归还、fixture 退出、CI 临时桌面清理确认，回到原 desktop 1 |
| 未覆盖 | 物理桌面手势、独立 production mixed workflow；overall=INCOMPLETE，qualificationGranted=false |

14 份 worker 日志的 **127 次 move 确认全部完成两次独立正证**，最大 41.478 ms；14 次启动 canary 归还最大 30.936 ms，没有跨 650 ms 的现场实例，也没有 OriginalHome AXCannotComplete 复读实例。这次原生结果证明完整流程通过；两个异常分支由前述源码回归验证，不能描述成现场重现了相同异常。

主 24 次输入的可见/焦点双读确认 p50 **440.681 ms**、p95 **1220.373 ms**、冷首 **1674.631 ms**；完整布局及双读确认 p50 **614.839 ms**、p95 **1680.611 ms**、冷首 **2308.237 ms**。R-7 分位数，包含冷首；它们是此次环境的确认观测上界，不是首像素测量，也不是不同候选之间的因果加速结论。首次调度与长尾仍需收敛。

## 已补核的原生历史结果

- [`d6e1463f` attempt 2](https://github.com/haohongfei2001-png/nearpane/actions/runs/48360973068/attempts/2)：主 R4 24 次真实 AXPress 和对应切换确认通过；原生全屏仍保持时两个原窗双读回 home，原 worker 销毁两个 parking、closed/owned=0。Split 配对、双方归还和系统空间移除通过；原生自动聚焦为 NOT_PROVEN，后续由明确 owner focus 恢复。另有 9 次重启生命周期输入，以及单独 1 次准备输入后的 Host crash/原 worker 自行归还/同 profile 重启通过。物理手势未运行，overall 仍 INCOMPLETE。artifact `16330069338`，SHA-256 `ae0c289f444f4b3a79bd8d434a1c0ac8db88aba98795127fe9acad562261e704`；[精简原件](r4-d6e1463f-attempt2.json)。
- [`8a46d828` 原生](https://github.com/haohongfei2001-png/nearpane/actions/runs/48390328544)：22 次 R4 输入、原生全屏、组合拆分、Mission Control、黄色按钮通过；Split 配对为 BLOCKED，`pickerNativeHalfPresentationUnverified`，目标仍在旧 AX/CG frame。首次 OriginalHome pre-write 分类 AXCannotComplete，第二次归还约在系统 picker 呈现后，支持枚举错过的假设但不证明唯一根因。`5053d406` 据此增加一次既有预算内的分类复读；本轮候选继续验证。

## 历史验证：截至 d6e1463f 首次运行

`d6e1463f` 的 [Independent 48360973068](https://github.com/haohongfei2001-png/nearpane/actions/runs/48360973068)、[Public PR 48360989931](https://github.com/haohongfei2001-png/nearpane/actions/runs/48360989931) 与 public push 副本均已结束，为 **INFRA / NOT_RUN**。三个作业各排队 901 秒，runner_id=0、runner_name 为空、steps=[]；run=failure，candidate/full job=cancelled。三个原 check annotation 均为多次尝试仍未获得 hosted runner；public 的两条原文另注明 macOS ARM64 容量限制，Independent 自身未给出更细原因。没有开始编译、测试、工程打包或原生 R4 输入，也未手动取消或重跑。精简原件见 [public-d6e1463f-infra.json](public-d6e1463f-infra.json) 和 [r4-d6e1463f-infra.json](r4-d6e1463f-infra.json)。

当前源码只比已实际测试的 `0aaf2439` 多一处普通竖条临时展开中的浮点包含修正，保留原四边几何/内容/身份断言；不改发行配置、全局几何、AX 判定或测试期限。数值根因与修复已独立复核，但当前真实 AppKit 四边回归尚未执行，不能把上一源码的构建结果改标为当前源码全部通过。R4 归还仍缺修复后的真实全屏证据，冷启动长尾问题继续保留。

上一源码 `0aaf2439` 的 [Independent 48350664436](https://github.com/haohongfei2001-png/nearpane/actions/runs/48350664436) 与 [Public PR 48350686257](https://github.com/haohongfei2001-png/nearpane/actions/runs/48350686257) 已完成。它统一修正原生系统转场中的原窗口归还、Split View 返回后的原面板验收时序，以及冷启动回归的窗口排序数据，取得以下结果：

| 检查 | `0aaf2439` 的实际结果 |
| --- | --- |
| Independent macOS Rust | 247 项 PASS，包含原 42 项 macOS 限定检查与新增归还回归 |
| Independent Swift | 772 项通过、1 项跳过；日志总计 773 tests / 77 suites，六参数冷绑定回归全部 PASS |
| 原生 worker / FFI / 协议 / 只读上下文 | 全部 PASS |
| public 优化应用编译 | PASS |
| public 全量集成回归 | 2240 tests / 296 suites，133.100 秒，4 issues；XML 6 项跳过。旧 DualSurface / TrayWarehouse / OrdinaryWindowManager 全部通过；仅普通竖条展开的 top/bottom 几何失败 |
| public Beta 工程打包 | SKIPPED：被上述 source failure 阻断；日志 artifact 不能当作应用包 |
| 完整 Release Host | PASS |
| 真实 R4 / 生命周期 / mixed | CI 桌面准备阻断；R4 输入 0、events=[]，后续产品场景 NOT_RUN |

Independent 源码原件为 artifact `16309921849`，SHA-256 `3c669694de63c9508cf43e450787abe32cf2fe2f3fc4817e98841dbe8ca9414c`；Swift 构建 894.19 秒、测试 33.630 秒。该源码 summary 的 `foreignWindowDispatch` 与 `productR4` 明确为 NOT_RUN，不把 source PASS 当作真实调度已通过。Public PR 已取得 runner 并实际运行；同提交的 push 副本因 hosted macOS ARM64 容量未取得 runner 而结束，为独立 INFRA / NOT_RUN。

0aaf public 的四条失败来自一个生产数值缺陷：短记事本横向自然宽 252 pt 经比例还原后为 `252.00000000000003`，交集重算为 `252.0`，`intersection == original` 的精确矩形比较误判越界，转入 1428×280 的扩大回退。正确临时展开应保持实际约 253 pt 的原窗口宽度，并保留 192 pt 内容加 44 pt 收起行。`d6e1463f` 改为有效矩形的 min/max 直接包含判断，无容差、无全局宽化；原实际 NSPanel、AX 按压、四边尺寸、选中领域与记事本正文断言全部保留。该生产段与导入的 main 相同，本轮仅在 Beta 修正，未声称正式 Stable 安装已现场复现。public 原件与缓存完成事实见 [public-0aaf2439-terminal.json](public-0aaf2439-terminal.json)。

0aaf 原生环境准备发出了 `launchFinder` 和一次 `openMissionControl`，但未观察到稳定 overview，结果为 `systemObservationTimedOut`；未进入 add/select，created=null、pendingAdd=false。原 managed 只有 id=1、UUID 为空，Host 在 fixture 原 home 准入处返回 `fixtureCurrentOrdinaryDisplayUnavailable`，早于 R4 baseline 或任何输入。Host 源码与 AX/录屏/listen/post event 权限均匹配；原件没有 display-asleep 或 screenLocked=true 的证据，不能从空 UUID 推断休眠或锁屏。两个 fixture 正常退出，CI cleanup=true 且回到 originalCurrent=1。独立 platform diagnostic 的 2 个 foreign cycles / 4 次写窗及清理通过，但 engine/R4 product 路径未运行，不能替代空间调度的验证。终端 artifact `16312033345` / SHA-256 `b1e140bc825a1d8d8ea31d04ea26b35ea59dc0803773f5bd5658b4a0974cdf28`，详见 [r4-0aaf2439-terminal.json](r4-0aaf2439-terminal.json)。

前序 `7b72120f` 的 [Independent 48342076134](https://github.com/haohongfei2001-png/nearpane/actions/runs/48342076134) 已完成源码阶段：Rust 245 项 PASS，Swift 编译 PASS（683.19 秒），773 tests / 77 suites 实际运行 25.658 秒后 FAIL。六个 issue 全来自新增冷绑定回归的六个参数，均在 `feed.readNow()` 返回 nil 的夹具前置条件处失败，未到业务断言。原夹具两个窗口都给了 `frontToBack=0`，违反快照层级唯一性；`0aaf2439` 将第二窗设为 1 并显式断言初始快照合法，未增加等待、删去反例或改生产准入。

7b 的完整 Release 构建 PASS，真实 Host 首次输入已完成原窗口绑定和可见性/焦点双读（4497.8 ms），但后续 settlement 观察返回时已达 8139.7 ms，超过原 8 秒期限，首因 **R4SelectionNotSettled**。navigation job 实际在原截止前 64.6 ms 完成成功，观察器却在截止后 139.7 ms 才恢复；当时 same selection/member/epoch、verified active、activity finished、navigation idle 均成立。完整已提交布局的双读尚未执行，因此仍为 FAIL，不以早期 job 时间替代未完成的实际验收，也不拉长期限。待办、后续切换、全屏/Split、生命周期与 mixed 均未到达。最后三个原窗按相同 home、可见性和关停前几何两次读回，fixture 退出与 CI 桌面恢复全部通过。原件 artifact `16306284729` / SHA-256 `429e3466b8019f2c06fb48375cd1a7b020932eb2c3baea9281a7ba3ba94bf453`；精简事实见 [r4-7b72120f-terminal.json](r4-7b72120f-terminal.json)。这一次冷启动长尾继续保留，不能被其他批次较快的样本抵销。 同原件 revision 13 的原生 1226.90 ms 中，first-boundary 占 1095.84 ms，current-window-roles 仅 0.006 ms；Host 还等待 312.30 ms 的展示投影后才返回原 witness。源码已识别受控显示的投影不被目录写入消费，但它仍有 UI、归还和其他显示器消费者，因此只记录后续可窄化的关键依赖，未凭单样本删去处理或改动期限。

7b 的 [Public PR 48342100907](https://github.com/haohongfei2001-png/nearpane/actions/runs/48342100907) 与 [push 48342076514](https://github.com/haohongfei2001-png/nearpane/actions/runs/48342076514) 均在取得 runner 之前终止：run 为 failure、candidate job 为 cancelled，runner_id=0、steps=[]。原 check annotations 明确为 macOS ARM64 hosted runner 容量不足、多次尝试仍未获得执行机。因此记为 **INFRA / NOT_RUN**，不是源码或打包失败；没有编译、完整测试或新缓存结果。原始字段及 annotations 见 [public-7b72120f-infra.json](public-7b72120f-infra.json)。未手工取消或重跑。

预览/外观的 [Independent 48338599217](https://github.com/haohongfei2001-png/nearpane/actions/runs/48338599217) 已验证其准确源码 `65ed56eb`：完整 Debug、5 组 31 项预览回归和连续两轮各 37 个原生场景全部通过。两轮的精确源码匹配、环境有效、环境恢复、文档子进程回收均为 true。原件 artifact `16304553186`，ZIP SHA-256 `dd0c49c884b917150627fb9ef6791c9ddafa6450b747702a26ed12311f133330`。

第 28 场景两轮均为 8 个真实文档窗口、8 条 SCStream、8 张实际图像，切换歌词再返回 Spaces 后原 PID/进程出生时间/窗口号/几何保持一致。现行单领域音乐板以完整 192 pt 内容和视口呈现，控件可达，不需要滚动，不能把该场景写成实际 wheel 输入。第 31 场景的受限横向视口才实际溢出，两轮各发生 4 次 AppKit wheel 输入（向下 2 次、向上 2 次），到底和回顶、内容尺寸保持均通过。这些是原生几何和输入证据，不是物理触控板或真实音乐播放资格。

可读回的精简事实见 [sidebar-65ed56eb-receipt.json](sidebar-65ed56eb-receipt.json)。此次原生截图中没有能证明图龄超过 12 秒的样本；长时间静态图像规则另由使用真实 pixel buffer 的 Output 回归覆盖（原接收时间 10、发表时间 11、查询时间 100，原时间不变），不能将模拟时钟测试写成原生连续等待 100 秒。

`7b72120f` 仅添加冷启动原选择进入精确解析的路径及对应回归，`0aaf2439` 进一步修改 R4 归还与它的验收链；两者均未改 gallery、SCStream、布局、可视场景或其测试输入。`d6e1463f` 保留这些预览/流/可视夹具字节不变，单独修正普通竖条临时展开的边界判断；新影响的四边真实几何由当前 public 原断言重新验证，不归入旧预览 PASS。不为未变预览重复两轮 37 场景；实际归还与调度另在最新源码运行。继承范围与准确 SHA 分开记录，不能把原生截图改标为新 SHA。65ed 的精简源码已通过：Rust 245 项、Swift 771 项（另 1 跳过）。其 public 在排队期间被新提交自动取消，尚未开始源码测试，没有结果可继承。

65ed 的完整 Release 与 embedded tools 通过，真实 Host 共完成 22 次 R4 确认；伴随模块实例保持、原生待办 AXPress 与真实保存、黄色按钮、工作组合并拆分、Mission Control、原生桌面显示以及 Split View 分项通过。但完整运行仍为 **FAIL**，有两个独立缺陷，不能被上述 PASS 或最后清理覆盖：

- 原生全屏进入后一个受控窗口未在全屏期间归还，worker op 13 实际终端 `status=2 / detail=205 / owned=1`；`nativeFullScreen=FAIL`。退出全屏后下一次归还成功，不构成全屏期间成功。
- Split View 已读回原窗、原 home 与焦点，但自动恢复 navigation job 尚未结束，夹具随即尝试下一次外部按压，触发 `parentPanelIdentityUnavailable`，总体首因 `realExternalR4ButtonNotAccepted`。`0aaf2439` 已复用现有普通全屏路径的原面板/原 home/真实 on-screen/fresh feed 有界恢复观察；不重新创建面板、不跳过真实输入，真实场景仍待新运行验证。

该次退出最终 released 为 true，原三个窗口的 home、可见性、身份及关停前布局均完成两次独立读回，fixture 正常退出且 CI 桌面恢复。后续新窗/关窗/崩溃/重启及混合压力未运行。终端 artifact `16304123040`，ZIP SHA-256 `df3b670b69b31e645b67b08705d8066c4e05650a757dc804dd2dacf0dba036db`。后续 `7b72120f`、`0aaf2439` 与当前源码的结果分别在上方记录。

65ed 的 22 次按压到可见性与精确焦点双读，p50 为 682.7 ms、p95 为 1516.4 ms、最大 2797.0 ms；按压到已提交布局的稳定双读，中位数 1079.4 ms，首次冷启动 6226.5 ms。这些是该云端 Mac 上的观察上界，包含实际读回，既不是首像素时延，也不是稳定性能承诺；不与其他环境样本作因果比较。

### 0aaf2439 的归还修复与本地验证

原 `release_all` 复用新调度的全局拓扑冻结，要求整份 managed roster 与 current 在过程中保持一致。新 `OriginalHome` 范围只由已有 lease 的释放路径创建，贯穿移动前、ACK 开闭、两次完整物理读回及空 parking 清理。每次仍验证原 connection、home 的 display/ID/UUID/kind=0、原 AX receiver/PID/birth、双向 membership、几何及权限。原 home 丢失或替换、原 receiver 变化、parking 成为 managed 均保留责任并拒绝写入；新 hide/show 与 launch 继续用原 `Transaction`。原生 return reader 仅在 current/direct 的前后正证成立时标记当前桌面；正面确认 home 当前时仍要求实际 onscreen，不将未知 current 冒充可见。没有新增桌面切换、退出全屏或对全屏原窗的强制操作。

Split View 夹具复用已有普通全屏返回的同原面板观察，预算由本次原窗物理归还的 `received + 8 秒` 固定，并贯穿下一次已有外部 AXPress；不重新计时、不重建面板、不增发按压。独立写入 `afterSplitViewR4Readiness`，不覆盖原单窗全屏证据。

Linux 上使用官方 SHA-256 校验的 Rust 1.100.1，在当前源码执行 `cargo test --manifest-path Engine/nearpane-window-engine/Cargo.toml --locked --offline --no-default-features --features corner,spaces,isolated-fixtures --lib`：**205/205 PASS**，为 203 项既有 portable 测试加 2 个新函数（内含 3 个目录变化正例和 4 个拒绝反例）。将相同新增回归放回独立副本的旧生产实现，current 变化分支确定失败为 `(status, owned) = (2, 1)`；新实现为 `(0, 0)`。另有 42 项 macOS 限定测试不在本地结果内；后续 `0aaf2439` 云端 247 项 Rust 与原生 parser/FFI 检查均已通过。真实全屏运行未被该源码结果覆盖，仍待最新云端候选。此对照证明同类拓扑拒绝得到修正，不虚构 65ed 未记录的具体 native/Rust 首拒层。

除上述静态图像修复，`65ed56eb` 同批修复单领域被多板容量逻辑压缩，以及跨应用窗口交换在目录读失败后仍沿保留的预览身份继续操作的回归。单领域正常尺寸、原生按压、真实落盘和跨 owner 零额外写窗断言保留。

`32b2773f` 的实测结果如下；它尚未通过完整验收，不能用部分 PASS 关闭当前问题。

- [Independent 48329910045](https://github.com/haohongfei2001-png/nearpane/actions/runs/48329910045)：精简源码检查、完整 Release Host、真实 R4 路径，以及完整 Debug Host 的预览回归和两轮 37 场景。
- [Public 48329926016](https://github.com/haohongfei2001-png/nearpane/actions/runs/48329926016)：优化应用编译、完整集成源码回归及 Beta 工程输入打包。

| 检查 | `32b2773f` 实际结果 |
| --- | --- |
| 完整 Debug Host | PASS |
| 5 组预览回归 | 30 项 PASS |
| 37 场景原生重复运行 | 第一轮 37 场景 PASS；第二轮在第 28 场景八个真实窗口的当前帧就绪检查失败，整项 FAIL |
| 精简源码与协议 | Rust 245 项 PASS；Swift 771 项 PASS、1 项跳过；C/FFI、worker 协议、原生诊断及只读上下文通过 |
| public 优化应用编译 | PASS |
| public 完整集成源码 | 2237 项、296 组实际执行，16 个 issue 集中于 4 组，FAIL；没有编译错误 |
| 完整 Release Host 与真实 R4 | Release 构建 PASS；首次真实 AXPress 后入组绑定拒绝，`R4SwitchReadbackFailed`；未到待办输入；生命周期/混合场景跳过，整体 FAIL |

第二轮原生运行的八个窗口几何、身份、前后顺序和板面尺寸均通过；同一个 `259` 号窗口的最后真实图像/确认超过原 12 秒有效期后被隐藏。此前最后变化帧未确认的死锁已排除（`issued == published == 16`），本次没有读缺口。补充原生 sample/idle/yield DEBUG 证据；修复针对连续活流不合理的纯时钟驱逐，而非增加周期停止/重建。原 5 秒首帧、12 秒未知缺读/暂停缓存与 12 秒场景就绪期限不变。

慢读诊断显示该场景反复单窗 WindowServer 元数据检查占用主线程，真实目录任务曾排队 3.778 秒，而随后原生目录读取本身仅 10.44 毫秒。没有据此删除物理核验、减少八个窗口或放宽判定。

public 的失败组为 `DualSurfaceTests`、`TrayWarehouseTests`、`OrdinaryWindowManagerTests`、`SidebarVisualV2RenderTests`。`65ed56eb` 已分别修正最新领域布局及原生输入夹具，以及“保留预览身份以后，跨应用交换在目录读失败时未撤销原操作”的实际管理边界回归；后续 `0aaf2439` 完整 public 已确认前三组通过，最后一组只剩上文的浮点包含误判，已由 `d6e1463f` 修正、待当前回归。预览身份连续和窗口操作授权分别验证。

`32b2773f` 的真实 R4 首因不能归为待办控件：第一次外部 AXPress 正确发到原窗口卡片，但后续目录的 AX ordinary-role 属性暂缺，入组绑定先于原窗口 worker 解析而拒绝。原行的 PID/进程出生时间、窗口编号、显示器、当前桌面成员关系和物理可见性仍匹配。该入口缺陷由后续 `7b72120f` 在按需解析原目标的现有机制中修正，不把 unknown 改写为已知 true。收尾释放成功，两次独立读回确认原三个窗口同身份、在 home 可见；fixture 退出、CI 桌面恢复与 cleanup 均通过。最终汇总中的 `companionModuleLifecycleUnconfirmed` 是后续未运行造成的结果，首因保留在 `reasonBeforeCleanup`。

`7b72120f` 已在原 cold lane 中修复上述重复门槛：仅已绑定的原 group/lifetime、原 key/owner/birth、相同当前 home 和非明确相反证据可进入现有精确 AX 解析；目录与 raw evidence 不改，不把新未知窗口发布成卡片或纳入原授权集合。下游原窗口分类、绑定和操作后物理读回继续执行。新增一个六参数回归覆盖可解析原目标与明确角色、owner、birth、home、lifetime 反例，真实调度是否完成仍以新运行原件为准。

## 前序失败及修正

| 源码 | 实际结果 | 对应处理 |
| --- | --- | --- |
| `0ef0c1d6` | Swift 编译失败；Rust 245 项通过 | 适配模块安装器改为静态的检查接口，补齐配置读取/保存的 await |
| `2b2d9fee` | 完整应用仍有三组 UI 集成编译错误 | 移除重复全屏实现与旧导航过滤，恢复文件导入的跨模块入口 |
| `2bd2004b` | 完整 Debug、Release 与 public 优化应用编译通过；Swift 测试目标编译失败，实际执行 0 项 | 修正导航/书签接口、异步配置测试、嵌套 Testing 宏和 Foundation-only 模块条件编译 |
| `2bd2004b` 真实 R4 | 第一次外部 AX 输入、焦点/可见性、提交后的布局双次读回通过；随后因待办控件未显示而失败 | 旧夹具仍按同时显示所有板查找控件；改为切到待办板实际按压，再恢复 Spaces，等待真实异步保存后继续原读盘检查 |

`2bd2004b` 的完整运行仍为 **FAIL**，只完成 `singletonCycle/0`。后续连续切换、分组/拆分、黄色按钮、系统共存、崩溃与重启场景均未运行，不计为 PASS。失败后调度器释放成功，两次物理读回确认原三个窗口回到原 home、可见且保留关停前几何；两个 fixture 正常退出，CI 桌面恢复。原件为 [Independent 48322409704](https://github.com/haohongfei2001-png/nearpane/actions/runs/48322409704) artifact `16297349350`；编译错误另见 [Public 48322422910](https://github.com/haohongfei2001-png/nearpane/actions/runs/48322422910)。

该次冷启动诊断记录的可见性/焦点双读为 3.416 秒，提交后布局双读为 6.853 秒；是单次观察上界，既不是首像素，也不是性能达标结论。不与旧不同环境样本做因果比较。调度时延仍需按后续实际体验收敛。

## 正式版边界

已导入的产品基线为 `a13dfbc8`；本轮读取 main `4937e3f1` 只比它增加问题中心文档，Stable 0.0.10 PR #66 仍 draft/open/unmerged（当时 head `2bea0935`）。相对已导入的 main 基线，本轮 `website/` 与 `Resources/Info.plist` 无改动。未执行 main 写入、正式签名/公证、Release 发布、更新源修改或用户安装替换。

本轮于 2026-12-10 10:12（北京时间）再次读回的 Stable 0.0.9 Release 为 `475059738`，冻结源码 `ef3ba8739587fe2cc17217132878a9bd9b20d6f9`。以下已发布资产与本轮开始时一致：

| 资产 | ID | SHA-256 |
| --- | --- | --- |
| Nearpane-0.0.9-129-arm64.dmg | 855008498 | `fcad923afea2d5c1d9007da645391674324b0111e8aa8ed7aa385b9d71d96259` |
| Nearpane-0.0.9-129-arm64.zip | 855009971 | `945537c23b0e36e7bace7389e917e7994d7402fb38b953d4b497e2c3942a55d2` |

工程构建、源码回归、云端原生操作与正式发行分别记录。`NP-WINDOW-PREVIEW-STREAM-001` 和 `NP-R4-LYRIC-VIEWPORT-001` 按上述 `65ed56eb` 的实际源码、两轮原生证据及明确继承范围标记已验证；`0bcc8ec4` 的真实主 R4 与重启生命周期已按上述范围通过。真实物理手势手感、目标显示器的苹果缩略图对照、签名安装与正式 Beta 发行不由本轮集成记录冒称完成。
