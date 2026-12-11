# R4 空间调度：统一最终接续入口

## 12 月 4 日修后原生分屏桌面复验

本轮开工时原 PR HEAD 为 `3c138369`，相对 `be4454f8` 只增加验收资料。托管作业 47318812747 从完整的 `be4454f8b95bda79964a84f3440c9ddfa4753a26` 构建并校验 Release 工程 Host。外部分屏助手因单独编译时找不到 NearpaneCore 而停止，启动夹具与外窗写入均为 0。后续作业使用这一份固定的 Host，只更新外部夹具。实体 Mac 标准安装本轮只读实查为 0.0.3（110），PID 73527。[构建原件、签名及实体身份](../verification/independent-stage/native-split-host-47318812747/README.md)

作业 47320333092 在新桌面从原侧栏按到原窗 52，打开原应用的 Window 菜单。系统发送原对象的 `AXMenuOpened`，但外部助手按后第一次读取菜单状态之前即停止，未投送 Left。产品原三窗两读通过，原 frame、归属、worker、夹具与 CI 桌面归还通过，`current=originalCurrent=1`。这一作业尚无半屏选择器、面板撤下或配对证据。[实跑身份、原件与哈希](../verification/independent-stage/native-split-host-47320333092/README.md)

作业 47321624341 将菜单阻点缩小到原子菜单的 AX 对象链。原窗口与桌面再度归还。夹具随后改为从原应用的 Window 菜单向下核对当前实际展示的子菜单与 Left 接收者，验证原应用身份、选中状态、唯一父子关系及子项屏幕命中。[收据](../verification/independent-stage/native-split-host-47321624341/README.md)

**修复后已实测侧栏撤下，第二窗仍不可配对。** 47322740984 从原 Host 面板 67 选中窗 50，系统接受原 Window → Full Screen → Left。面板原来与 1024×768 显示器的交集为 [778,35,240,568]。源窗进入新 type-4 Space 16 的转场中仍见面板，最后一次交集在 uptime 116.209530。产品在 116.266913 确认选择器，首次实屏读空在 116.305174；到 118.820166 取消输入前，26 次读回均无屏幕覆盖。最大连续读回间隔 143.242 ms。这次缺目录的时间均在观测到的持续隐藏区间之外。原同伴 52 在 Left 投送和 +500 ms 仍在 hidden 14；原 worker 在 Left 后约 897 ms 才双确认归还。选择器的右侧未显示它的可命中投影。验收器拒绝配对，按本次 nonce、原半屏凭据和分隔窗 83 取消，未请求普通全屏切换。三窗、原 frame、worker、夹具与桌面清册均归还。独立取消结果另记。[工件及哈希](../verification/independent-stage/native-split-host-47322740984/README.md) · [屏幕交集与取样边界](../verification/independent-stage/native-split-host-47322740984/panel-readback.json)

**独立取消作业复现侧栏回盖，`be4454f8` 稳定性 FAIL。** 47323173661 使用新的 nonce 和测试桌面。Dock 读数短暂为 unknown 后，面板 68 先退出再重新出现在屏上。20 次原窗 51 半屏读数中均见面板有实际交集 [778,35,240,376]，末次 AppKit 已报告隐藏而 WindowServer 仍为 onscreen。原生取消绑定原 fixture 进程的 PID/birth、窗 51/53、分隔窗 82、Space 16 和原 tile，双读后投送 Escape，普通全屏切换请求为 0。窗 51 的取消归还双读通过，最终原三窗均回 home 12，原 frame、身份、可见性和双向归属均得到实读。两个 worker 均退出。作业仍为 FAIL，独立读取的全类型原清册为 [1,4,5,6,7,8,10,11,12]，最后三次均多出空的 type-3 Space 21。CI 将借用的普通桌面 12 撤销并回到 1，但此后只读了 managed 目录，21 的最终状态 UNKNOWN。按停止规则，此后没有派发任何桌面作业。完整配对、拆分及同次三窗和全清册归还仍为 NOT RUN。[取消原件与运行身份](../verification/independent-stage/native-split-cancel-47323173661/README.md) · [20 次半屏读数与遮挡变化](../verification/independent-stage/native-split-cancel-47323173661/panel-readback.json)

**停止写入后的修正。** 完整工程 Host 源码为 `ceefd385fa30a1970074264596efb62e2a038b42`。已知普通桌面的观察在 Dock AX 短暂缺读期间继续，只有完整目录能更新新出现的原生 Space。若 AppKit 已报隐藏且 WindowServer 仍确认原 Host 面板交屏，产品再次撤下该面板。原受管理前台窗口实际展开系统 Full Screen 左右选项时，Host 复核 PID/birth、原焦点与菜单接收者、原组身份和原桌面，随后通过原 worker 提前归还同伴。配对入口在确认同伴前后均要求 WindowServer 实屏无覆盖。后续外部夹具 `aee2488e` 在借用桌面前和归还后分别双读全类型 Space ID、类型和重复数。旧作业 47322740984 的全清册一致只覆盖借桌期间的产品前后，最终托管清理只读了 managed 桌面。

该源码在隔离路径完整构建并通过 bundle 严格签名校验，11 项 Swift 定向测试和 12 项外部验收器回归均通过。工程 Host SHA-256 为 `579b72f5595c99c3337515a4088d312e39c1e161a2d2fd807b7d6a3ab1ae61df`。修正后产品真实桌面为 **NOT RUN / BLOCKED**；没有成功配对、同次拆分全归还或空 Space 21 来源证明。构建、验签和测试均未启动新 GUI Host。PR 继续 Draft，108 维持 HOLD。[修正版本、原始构建测试日志及 SHA-256 清单](../verification/independent-stage/native-split-fix-ceefd385/manifest.json)

## 12 月 4 日接续

原 PR #16 仍为 Draft，开工时 HEAD 为 `a5a81af0`。main 已到 `3aacecfc`，已含 PR #27、#40 和 #42。开工提交和 main 分别有 494、129 个对方未含提交。以 main 上 12 月 4 日的宪章和设计裁决为准，R4 功能资格通过后再合入更新的宿主。

实体 Mac17,3 的标准路径实读为 0.0.3（109），PID 54253，birth 1796370830607937。公开官网、GitHub Release 和签名 appcast 均为 0.0.2（107），公开 DMG 全部字节读回匹配。实体当时仅一块活动屏，两次读取之间当前 Space 从全屏 8640 回到普通桌面 4。109 本进程自报的权限仅适用于该进程。原 105 恢复资料保留。[R0 原件](../verification/independent-stage/r0-20261204/README.md)

分屏使用原 R4 工程 Release 宿主、原侧栏按钮及独立受控桌面单独验收。原点击后先核对两个受 R4 持有的原窗，再进入系统分屏。收据将系统左侧命令、原进程和本次 nonce 对应的 AppKit 分隔窗、其 WindowServer 几何、右侧目标实际命中及最终原窗归还分别记录。原 8 次失败都观测到系统工具栏在隐藏时移到屏幕顶边之外，AppKit 仍报可见。夹具已按工具栏与显示器的实际交集判定遮挡。[8 个失败样本中的工具栏与分隔窗](../verification/independent-stage/automatic-r4-split-47108391074/toolbar-frames.json)

已按真实输入 UUID 复算三个已有 Release 的 37 笔选择，分别报告可见焦点、整组可用、尾部延迟和缺测分母。最终源码的受控多组性能、原 Host 崩溃和同资料重启、实体侧栏、两项三指手势以及截图板和音乐板差分资格仍待本轮原生门槛通过。[原始时间、样本量及 p95](../verification/independent-stage/selection-tails-47108391074/README.md)

### 12 月 4 日原宿主单项结果

**108 维持 HOLD。** 托管 macOS 27.0（26A434，SIP disabled）运行了源码 `7b12a9d5` 的完整工程 Release Host。其原包是 `com.holdsnow.nearpane.independent-stage-candidate`，包内版本 0.0.1（105），Host PID 34583、birth 1796375424401667。本次物理行为按该工程源码归档。Mac17,3 的标准安装仍为 109，未启动发行身份的 108。

- **宿主原生分屏 FAIL。** 外部侧栏按到原窗 52，系统接受原左平铺。原窗在新 type-4 Space 16 及其 type-3 伴随 Space 20，当前普通桌面仍为 12。全部 45 次观察均显示普通面板 69 在屏。原 worker 已把 54、55 各两次确认归还 home 12；面板挡住了验收器的下一步，右侧选窗与配对输入均未执行。
- **原窗与桌面收尾 FAIL。** 取消未发出，原窗 52 随后收到了一次普通全屏切换。最终原 AXFullScreen 为 false，原 frame 保留，窗留在 Space 20、离屏。原 worker 已正常退出，自建的 13、14、15 均已销毁。CI 清理进程退出 0，但结果为 `systemObservationTimedOut`，仍在 12，原桌面为 1。原夹具已退出，作业已结束。按所有者停止条件停止后续桌面写入。[69 件原件、逐文件哈希及完整工件索引](../verification/independent-stage/native-split-host-47301718191/README.md)
- **修正已提交。** `304a049e` 在半屏未配对时将原 tile 和原生 Space 凭据送入选择器取消路径，禁止把未知或半屏状态按普通全屏退出。`be4454f8` 修正产品侧栏。在同一原普通桌面上，新的非当前原生 Space、原前台组成员的 PID/birth 和实屏边缘几何、双向 type-4 归属及独占 type-3 伴随共同确认选择器，随后撤下普通侧栏。暂时缺读维持已确认的面板状态，恢复仍由实证驱动。产品的窗口归还和配对写入仍由原有路径负责。`ee305d76` 加入原 Window → Full Screen → Left 逐层菜单测试，`1bda9480` 记录获准 Host 自身的身份和权限。以上较新源码尚无修后桌面收据。[定向测试和 Release 编译记录](../verification/independent-stage/native-split-host-47301718191/fix-verification.json)
- **本次分屏前仅一次冷单窗输入。** 原输入 uptime 1007.562984，入队至出队 3.807 ms，首次可见准确焦点 1431.749 ms、第二读 1512.258 ms，首次观察到窗口变化 1816.580 ms，整组可用 2387.885 ms，协定的完整双确认 2467.154 ms。保留任务和事务任务分别于 2885.858 / 2885.983 ms 结束。真实呈帧没有样本。后继请求的实际排队及逐请求后台清理时长未测。前述旧源码的 37 笔结果单列。
- **其余交付项。** 本轮黄色退休、最终源码多组 ABBA / A→B→C、Host 崩溃及原资料重启至应用退出、四边侧栏和系统手势、截图与音乐实机差分均未执行。黄色路径最近的独立同源失败仍是原窗 52 在 home 12 保持原生最小化。正式 108 的新源码 Developer ID 签名、公证、安装升级和发行尚未开始。原 PR 继续 Draft。

## 12 月 3 日交付状态

**0.1.0（108）维持 HOLD。** 原 PR #16 已在原分支集成至源码 `4f15a61f`。基线 main 为 `5f0ad2d5`，PR #27 已合并，PR #40 单独开发 107。21:44（上海）实体 Mac 实读 `/Applications/Nearpane.app/Contents/MacOS/NearpaneHost` 为签名有效的 0.0.2（107），PID 71318，birth 1796301750.571715，源码 `521bdf75`，CDHash `fe5199fc56709e95fffddbb7982021bee5cbb418`。此次读取未向桌面发出动作。公开 appcast 回读 0.0.1（105），SHA-256 为 `2bb4bab0407122c5814fcd139dff2f901f6a42aae13f55a68e61c622c579a48f`。105 的还原包仍有独立签封收据。[实体签名读数](../verification/independent-stage/r4-installation-coordination-20261202/runtime-20261203T134431Z.json) · [105 清单](../../docs/release/0.0.1/FINAL.json)

| 验收项 | 实际结果与适用范围 |
| --- | --- |
| Runner | 原 46908175289 两次均无 runner、零执行步骤。后续标准托管 macOS 27.0（26A434）已实际运行；独立三组作业为 47083748236，job 144174197407。目标实体机为 Mac17,3（26A428，SIP 开启）。 |
| 独立原生 Split View | **通过**。修前第二窗在默认桌面 1 离屏。修后先通过原 Apple Dock 的 Mission Control 项进入剩余原窗的全屏 Space，再由夹具退出。三组新进程共四次配对、退出和原位归还；末组在同一对窗上重复。原身份、frame、可见性及双向归属两读一致，旁观窗、三份清册和六个夹具进程均收尾。这条对照不启动产品 worker。[修前](../verification/independent-stage/native-split-control-46904981579/manifest.json) · [修后原件与哈希](../verification/independent-stage/native-split-series-47083748236/manifest.json) |
| 带 R4 宿主的原生分屏 | **失败**。18 个既有自动作业中，8 个通过原生全屏，并在其后的分屏选择器首次缺少第二个原窗的可选投影。8 次都没有投送配对。最近 full 的 22 次选择、组拆合、黄色、显示桌面和 Mission Control 通过，原窗 52 最终离屏并留在 Space 72，54 和 55 归还。五个 worker 退出，CI 桌面清理超时，当前桌面 12、原桌面 1。[18 个样本及 8 个分屏失败原件](../verification/independent-stage/automatic-r4-split-47108391074/README.md) |
| 独立派发的同源生命周期 | **失败，三窗归还 UNKNOWN**。在 `646e9114` 的 47108389875，15 次选择及组拆合通过，黄色 #52 在 home 12 保持原生最小化；AX/双向归属正确，缺可见性与原 frame 的归还证明。另两窗、三名 worker 与 CI 清册已归还。本次与 22 次输入的 full 有不同的 PID、原窗和清册。[黄钮、逐窗终态与 worker 原件](../verification/independent-stage/product-lifecycle-47108389875/README.md) |
| 原 Host 崩溃、原资料重启、新窗到达／关闭、原应用退出 | **未执行**。以上两条链都未取得原三窗和原目录的完整产品收尾。夹具在失败清理阶段退出，不能据此核准正常产品退出或 Guardian 崩溃归还。 |
| 最新工程 Release | 干净源码 `4f15a61f` 构建及 R4 预设封装完成。原生输入 56 项资源、ABI 1 和模块内 worker 协议通过。最终生成的 0.1.0（108）ad-hoc 工程包有五个宿主 helper，Spaces worker 在独立模块中。最终 Host 的 ABI 自检在 dyld 加载 Sparkle 时以 SIGABRT 退出；两件均为无团队的 hardened ad-hoc 签名。最终包的运行检查失败。[成品、签名、运行日志和哈希](../verification/independent-stage/engineering-release-4f15a61f/README.md) |
| 实体与发行 | 新源码的实体侧栏、Stage Manager 互斥、原生三指桌面切换与 Mission Control 均待验收。实体 108 未启动。历史签封、安装和升级实测仅覆盖 `90e5166c` 那一包。新源码未获 Developer ID 签封、公证或发行资格。[历史签封原件](../verification/independent-stage/r4-108-signed-90e5166c/package-verification.json) |

已提交的产品修正包括原 worker 被动检查的一次受限 AX 重取 `6d034f06`、原期限内的 Space 回执检查 `dd047e4a`/`e8ba8dd0`、原生全屏接管后的原焦点组恢复 `e7aab954`、原 Dock 再登记证明 `646e9114` 和黄色归还原 Finder 接收者的一次受限读取 `8eac0bf3`。失败夹具收尾 `c218f3b3` 只操作当次实际执行黄色动作的原窗口。选择器修订 `7d627e11`/`4f15a61f` 对读原两窗 AX/CG frame，仅在两次确认同一原生分隔窗、原事务和原输入计数后，允许取消已证实的选择器。右侧配对仍须实际命中原目标。上述最新收尾修正尚无真实桌面成功收据。

在最终集成源码上，原 fixture、reader 和 Split View 辅助工具在 Mac17,3 严格编译。15 项仓库回归通过，另 15 个内存 AX/CG 分支用例验证了原分隔窗的取消动作、后方原文档命中及输入变化。已复现并修正独立的 Swift 测试调度假设、水平两行托盘的旧断言、以及 Swift 调试闭包与 Release 特化后的同一个 AXRaise 调用点验证。独立源码 CI 记录的 224 项 Rust 测试通过，Swift 532 项中 530 通过、1 跳过、1 失败；后续仅重跑受影响的定向项。[分屏辅助工具与取消分支实录](../verification/independent-stage/automatic-r4-split-47108391074/offline-4f15a61f.json) · [源码门禁](../verification/independent-stage/source-47108391074/README.md) · [30 项布局回归](../verification/independent-stage/sidebar-allocation-47108404080/README.md) · [Debug 与 Release 调用点](../verification/independent-stage/ordinary-ax-package-check-20261203.json)

合并树 `3d1a2f0f` 的独立 Quick Notes CI 对统一工作台有 57/57、使用状态有 23/23 正证。桌面资格仍失败，原窗 90 的实时缩略流已停止，正式截图为零。临时工具板 99/100，滚轮命中窗口 168 后原点未移动；是否有溢出缺少操作前读数。正常退出观察未到达，旧资料迁移的两个进程退出 0。这些证据各自保留在原作业。[完整工作台作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47108404056/job/144260504867)

同一 full 的 22 次输入已按 UUID 还原计时；19 次采到首次变化，22 次采到整组可用、双确认、两类任务结束及实际排队，呈帧 0 次。此前 A→B→C 有逐笔取消和最终 C 的证据；最新源码尚无受控性能或快速选择验收。[22 笔原始时钟与分母](../verification/independent-stage/automatic-r4-split-47108391074/selection-timing.json) · [此前快速接管](../verification/independent-stage/rapid-takeover-46857299480/README.md)

两个原失败作业均已结束。原 fixture 进程已退出，原目录最后一次有效读数和原窗最后一次可见性读数保留在各自原件中。按清理不明即停止写入的要求，已停止后续桌面操作。下一份真实收据必须先覆盖失败路径里的原三窗、原 home 清册和原 worker；恢复这条资格前，原资料重启、实体交互与公开发行保持未执行。

## 先前签封与逐次调查

> 12 月 3 日已回收 9 次自动 push 的 18 个真实 Host 作业，8 个原生全屏通过，随后均在系统分屏选择器拒绝配对。这 8 次的源窗、分隔窗和清理失败分别归档。原 Host 异常退出、同资料重启和后续窗口生命周期在 18 个作业中均未执行。[逐臂结果与原件](../verification/independent-stage/automatic-r4-split-47108391074/README.md)

> **PR #16 的 0.1.0（108）尚未取得发行资格。** 11 月 30 日 Pro 已结束 R4 交接，Codex 继续在本 PR 开发。Pro 独立负责 PR #40 的 0.0.2（107）。
>
> 12 月 3 日 20:02（上海），实体 Mac 标准路径运行签名有效的 0.0.2（107），PID 66236，birth 1796299120.820921，源码 `521bdf75`。18:15 时在同一路径运行的也是 107，PID 和签名对应另一份候选。105 的公开恢复包已核对，公开 appcast 回读为 0.0.1（105）。[20:02 运行身份](../verification/independent-stage/r4-installation-coordination-20261202/runtime-20261203T120257Z.json) · [18:15 运行身份](../verification/independent-stage/r4-installation-coordination-20261202/runtime-20261203T101518Z.json)
>
> 108 最近一次完整签封来自 `90e5166c`。同一成品的干净安装、从公开 101 和 105 覆盖升级及私有 Sparkle 升级均通过。`a3074b2d` 已构建完整 Release 和六件已签验收工具，正式整包签署遇到 Apple 时间戳错误，公证提交为零。发行工具已增加针对此错误的同对象有界重签。[最近完整签封](../verification/independent-stage/r4-108-signed-90e5166c/package-verification.json) · [新签署故障与实际组件回读](../verification/independent-stage/r4-108-signing-a3074b2/README.md)
>
> 托管 Mac 在 `0fac1e7e` 完成 22 次选择及双确认。`01e69783` 的三轮混合选择共 15 次输入，三窗、全部 worker 和九项 Space 清册归还。独立原生分屏在 `95b43b16` 通过三组实测，共四次进入、退出和原位归还，含同一对原窗连续重配对。完整宿主的原桌面归还、原 Host 崩溃与同资料重启、实体侧栏和物理手势仍待实证。[选择时钟与清理](../verification/independent-stage/mixed-timing-46873660495/README.md) · [修复前第二窗误返桌面 1](../verification/independent-stage/native-split-control-46904981579/manifest.json) · [三组原生分屏及归还](../verification/independent-stage/native-split-series-47083748236/manifest.json)

> 12 月 3 日，工程 Release `95b43b16` 的完整宿主取得 13 次选择双确认。第 14 次为拆组前选择 A1。原 worker 对已隐藏窗口 55 的被动健康读在 AXWindows 下标 0 取窗口号时返回 `-25201`，随后进入只归还状态。原三窗两次回到 home 12、保留原框，两名 worker 和两夹具退出，临时桌面已清理。黄色恢复与后续生命周期此次未执行。修正 `6d034f06` 限于这类列表缺读与已正向核实的原接收者，仍须在原 650 ms 内取得两次完整证明。47089460278 在该源码得到 14 次双确认，拆组前 A1 已通过，此轮未出现前次 AX 错误。随后新 worker 39110 的透明测试窗 89 从 parking 30 归 home 12 时，首次读取仍在 30，原 120 ms 内未取得归属确认。原三窗两读归还，三个 worker 与两夹具退出，CI 原桌面清册恢复。正常产品流程仍为 FAIL，黄色恢复及以后阶段未执行。[失败原件及清理](../verification/independent-stage/product-lifecycle-47084502035/README.md) · [14 次双确认、测试窗超时与清理原件](../verification/independent-stage/product-lifecycle-47089460278/README.md)

> `ee1426f4` 在托管 Mac 取得 19 次物理双确认，组合／拆分、黄色恢复与 Mission Control 通过。桌面显示操作报 BLOCKED。进入原生全屏时，第 19 次选择仍在提交，目录读取与其后的恢复失败。原三窗双读归还，四个 worker、两夹具及临时桌面已清理。该轮未执行原生分屏、原 Host 崩溃或同资料重启。[全屏接管时序与原始收据](../verification/independent-stage/product-lifecycle-47094177717/README.md)

12 月 3 日的五次完整宿主作业 47084502035、47089460278、47094177717、47101364820、47108389875 实际启动的是各自源码构建的 `NearpaneIndependentStage.app`。五份运行包的标识均为 `com.holdsnow.nearpane.independent-stage-candidate`，版本字段均为 0.0.1（105），且带有工程验收标志。逐包核对了 Host 可执行文件、Info.plist、原进程 PID/birth 和 worker 登记的 Host 路径。其 R4 行为证据按源码 SHA 归档，正式签封 108 的资格另见上方签封与实体记录。[五份实际运行包的身份](../verification/independent-stage/cloud-product-hosts-20261203.json)

> `e7aab954` 在标准托管 Mac 完成组合、拆分和 15 次选择双确认，黄色最小化已正式退休。第 16 次恢复实按已进入 Host。随后对原 Dock 367 的两个注册查询均为空，原 AX 接收者仍匹配。系统接管后，各窗归还与临时资源清理通过。全屏焦点组恢复和后续生命周期此次未执行。[原始 Dock 读数、实按与归还](../verification/independent-stage/product-lifecycle-47101364820/README.md)

**12 月 3 日，`646e9114` 云端工程 Host 生命周期验收**。15 次选择及组合拆分通过。原黄色 #52 仍在 home 12 原生最小化，未取得独立可见归还，产品收尾为 UNKNOWN。原应用 unhide 后，读原 Finder 的 AXFrontmost 返回 -25204；原 worker 此时尚未移动 #52 或清除最小化。另两窗、三个 worker 和 CI 临时桌面已归还。原 Host 重启和后续窗口生命周期未执行。[逐窗原件与失败时序](../verification/independent-stage/product-lifecycle-47108389875/README.md)

## 12 月 2 日接续

原 PR 已接入 main `5f0ad2d5` 的 V2.4 宪章与视觉裁决。官网和正式更新源均为 0.0.1（105）。PR #40 的 0.0.2（107）已进入候选测试。R4 预设现为 **0.1.0（108）**，冻结器实际读到公开 build 105、待发 build 107。已在 Mac17,3 上创建并从同一 Keychain 项再次打开 108 实体资格公钥。此次 36 项定向 Swift 回归和 15 项发行工具测试通过。[版本清册与模块回归](../verification/independent-stage/release-108-reservation/inventory.json)

单窗签名接收者修正在 Xcode 26.6 Release 完成 57 项测试，失败及跳过均为零。[原始 xUnit 附件与摘要](../verification/independent-stage/release-compiler-46551015958/result.json) 后续 106 工程成品 `9e0b681a` 的音乐、Spaces、Host、DMG 四项公证均获 Apple 接受，最终 DMG 和 App 通过 Gatekeeper。该包尚未取得实体资格。[签封原件及归档摘要](../verification/independent-stage/r4-106-signed-9e0b681a/package-verification.json)

现场只读核对为 Mac17,3、系统 26A428、SIP 开启，标准路径为 105，另有 PR #40 的 107 Host 在独立候选路径运行。未开始本轮实体借用。托管运行 46551016110 在第 16 次黄色最小化原票返回 detail 218。46551584109 的第一笔混合选择在跨点击目录读回时触发接管。两次分别保留原始失败，其后的生命周期、成组呈帧仍待验证。

46551016110 的原 worker 在失败返回期间两次读到原 A0 接收者仍为原生最小化。它尚未移到隐藏 Space。其余两窗归还、三个 worker 退出与 CI 桌面回收有原件，Host 未取得原三窗可访问的两次读回。[该轮生命周期原件](../verification/independent-stage/product-lifecycle-46551016110/manifest.json) 46551584109 在首次点击附近读到候选普通窗从 20 个变为 19 个。原三窗均两次归还，仍多出一个创建方未知的 type 3 Space。[混合测量原件](../verification/independent-stage/mixed-46551584109/README.md)

对原 owner 普查的收尾已区分读取失败和已证实的成员变化。Host 在原归还时限结束后新增一次逐窗 CG、双向归属与带返回码的 AX 读取。原两次物理证明继续独立判定。目录诊断会在复现跨点击变化时记录开闭两端的差异窗口。完整 108 Release 已在本机离线构建。干净安装和 101、105 资料升级共用同一私有草稿的冻结 DMG、Spaces ZIP 与签封清单；真实安装验收等待 108 签封。

0.1.0（108）已在干净源码 `4bc373e6` 正式签名，歌词模块、Spaces 模块、App 与 DMG 四项公证通过，App、DMG 完成装订及 Gatekeeper 检查。签封后的 DMG 为 35,459,477 字节，SHA-256 为 `23c6185bc9c9d83b69dd9c82e95edbfbc24e1cd36c1d5eb9f8a96aa8b24eac45`。全部附件按签封清单的大小与哈希复核，验收夹具另行核对每个签名可执行文件。[108 签封清单](../verification/independent-stage/r4-108-signed-4bc373e6/package-verification.json) 当前产品发行判定为 HOLD。[同源码原生生命周期运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46834186150)

108 同一签封批次在托管 Mac 已完成真实干净安装、两次启动与正常退出。[干净安装原件](../verification/independent-stage/clean-install-46835781235/manifest.json) 101、105 原资料分别覆盖升级至 108 后，两次进程都正常退出，资料合并摘要一致性失败。[两条直接升级原件](../verification/independent-stage/public-upgrades-46835832697/manifest.json) 私有 Sparkle 实验从原 build 100 验证签名 feed 和 ZIP，原 PID 8015 正常退出，更新后两次实读准确 108 的进程签名且正常退出。第二次停止时，4 个资料文件的总摘要首次变化，仍待逐项定位。[原 Sparkle 收据](../verification/independent-stage/r4-108-private-sparkle-46836301110/result.json)

同源码生命周期在黄色按钮归还、组合和拆分后，首次停于点击墙纸后重新选择普通组，已回收原窗与 worker。Pro 使用 PR #40 单独推进 107，目前在标准路径运行。108 正式实机须在独立资料和专属时段核验原 PID、birth、实际可执行路径、版本/build 和进程签名。实体手势限原生桌面切换与 Mission Control。[本次生命周期运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46834186150)

更新：在原 Sparkle 附件逐一重放后，100 → 108 同包升级、两次正常重启和资料保持通过。四个文件的开场摘要与首次停止一致；把空归还记录内的两个 JSON 键调换顺序，单独一项就精确重现第二次停止的完整摘要。该规则只适用于原格式、无窗口债务、已确认的空记录，历史失败和原附件均保留。[独立重放的资料收据](../verification/independent-stage/r4-108-private-sparkle-46836301110/installed.json)

Mac 控制台实读：PID 34446 对应标准路径的已签 0.0.2（107），SecCode CDHash `7ae515a3bba743d7480e90aa26edaa5aa5590a9a`，出生时间及签名源码 `76d7b776` 一并匹配。此读数没有发出应用动作。原公开 105 归档 SHA-256 `fa88a1bfeeacf07414169f45c2c1e8ff70e790a04a909b299fa2e121337659bf` 已在本机复核。R4 实体监督器在每次启动前核对安装，在签发前核对内核 PID/birth、实际路径、签名内版本/build/source、团队和运行 CDHash，使用独立资料目录。

101 和 105 的公开原版分别覆盖升级到签封源码 `4bc373e6` 的 108，两次启动均从原资料读取并正常退出。101 的六个资料文件摘要完全一致。105 的原始附件按空归还记录规则重放通过。105 的普通模块管理页另有四个控件被遮挡，尚待独立读回。[直接升级原件与重放结果](../verification/independent-stage/public-upgrades-46847350915/manifest.json)

随后 105 单臂在原验收器中直接通过资料升级。管理页 175 次采样的 700 个 AX 控件中心均命中候选，CG 第一层为同一 Dock 表面；仍需确认控件的实际可见性。[105 单臂原件](../verification/independent-stage/ordinary-105-46852601159/manifest.json) 实体 Mac 于 17:53 再次读到同一 PID、出生时间和正在运行的 107 签名。对应 105 恢复 App 的独立代码签名检查、stapler 与 Gatekeeper 均通过。[运行 Host 的身份字段](../verification/independent-stage/r4-installation-coordination-20261202/installed-host.json) · [105 Gatekeeper 原件](../verification/independent-stage/r4-installation-coordination-20261202/original-105-gatekeeper.txt)

在 46848636579，正式选择与黄钮恢复共走过 17 笔，三个原窗的 frame、双向归属与可访问性均已两次归还。第一次点击墙纸后，事件中的接收窗和指针下窗口号相同，后台普通组未恢复；本次未进入 Host 中断与原资料重启。产品现优先查询原事件指定的 Finder 桌面面，在相同坐标核实原进程、AX 对象、覆盖范围及普通文档遮挡。[墙纸事件与归还原件](../verification/independent-stage/product-lifecycle-46848636579/manifest.json)

已从签封源码对应的 17 笔工程运行中恢复六种独立计时。九笔 warm 单窗的中位数依次为首次窗口变化 464.098 ms、整组可用 1189.895 ms、物理双确认 1293.540 ms、事务结束 1451.817 ms、保留任务结束 1451.674 ms、下次输入实际排队 13.831 ms。该组没有可归因的反馈呈帧样本。[逐笔计时、分母与原始时钟](../verification/independent-stage/product-lifecycle-46834186150/selection-timing.md)

修正后的工程 Release `12857300` 在 46852920161 完成桌面墙纸入场、隐藏组连续保持与原组恢复，也观测到 Mission Control 及原生全屏往返。完成 21 次选择后，下一步在全屏退出后约 2 ms 查询普通侧栏，原面板身份尚不可用，`beforeNativeSplitView` 未发出点击。随后三个原窗和 worker 已归还，崩溃与同资料重启仍待执行。[144 份原件与首次未发出输入的位置](../verification/independent-stage/product-lifecycle-46852920161/manifest.json)

另在 `4bc373e6` 工程 Release，单次 A→B→C 中 A、B 收尾保留了后续各自的 pending UUID，C 的原窗口及前台焦点双读通过。三笔排队 8.458、169.455、304.875 ms。该轮全屏回读发现同一普通面板 68 在 C 仍处于全屏时重新可见。新修订按显示器实时读取当前 Space，已进入原 PR 和定向回归；其真实接管结果必须绑定新源码。[三笔输入、全屏拒绝与清理原件](../verification/independent-stage/rapid-108-46852252668/README.md)

全屏修正在 `048bbd40` 工程 Release 的 A→B→C 与接管单项通过。当前 Space 为原生全屏时的六次采样中，原普通面板 69 均已收起。退出后原九项 Space 清册、三窗及 worker 终态一致。该次 C 的整组可用为 1967.468 ms，双确认为 2050.854 ms，未取得呈帧。新签封的 `90e5166c` 包含此产品修正及全屏退出后单次按键的验收修订。[快速接管实测原件](../verification/independent-stage/rapid-takeover-46857299480/README.md)

当前 0.1.0（108）签封源码为 `90e5166c344625d0afe19972a2f578e208b3c422`，CDHash `41d9e87791d3b50584c05e3891bb169c68d6f213`。歌词、Spaces、App、DMG 已获 Apple 接受，App 和 DMG 装订并通过 Gatekeeper。DMG 共 35,495,972 字节，SHA-256 为 `57df04e5b8c4929959f985a8835ccff8a1fa06b1b9d0d495219d28e404a8cb41`。同一源码的验收工具清单 SHA-256 为 `501724dcff5a62fc8b6d11ede7698f82d9efbcf7c48f7f4cf5d4931f89e48954`。新归档与资料升级实测绑定此包，先前 `4bc373e6` 的收据保留其原作用范围。当前发行状态为 HOLD。[签封原件](../verification/independent-stage/r4-108-signed-90e5166c/package-verification.json)

新签封成品在托管 macOS 26.7.2 完成干净安装、正常首启和同资料重启，11 项检查通过。实际安装路径为 `/Applications/Nearpane.app`，两次内核退出码均为 0，进程 CDHash 与新签封一致。[干净安装与重启原件](../verification/independent-stage/clean-install-46861139576/manifest.json)

同一 `90e5166c` DMG 从公开 101、105 各自覆盖升级，两条路径的初始资料及模块状态均保持，四次新版 Host 正常退出。[101 原件](../verification/independent-stage/public-upgrades-46861029077/manifest-101.json) · [105 原件](../verification/independent-stage/public-upgrades-46861029077/manifest-105.json) 105 管理页有 8 次原实屏像素及 AX 命中对照；该轮观察器在处理歌词删除控件的原生 AXLink 时结束，缺少结束时的签封。

同一签封 ZIP 的私有 Sparkle 真实升级通过。低 build 100 的设置页报告就绪并正常退出，PID 8402 的内核退出码为 0。接着从标准路径启动的两个 108 进程 9497、9561 均匹配该签封，正常退出，原资料摘要一致。私有 XML 与 ZIP 签名均已核实。[完整升级收据](../verification/independent-stage/r4-108-private-sparkle-46861487370/result.json)

单独的 105 普通管理页于 46864659943 完成实际收尾。原 PID、出生时间、窗口 40、签名团队、CDHash、bundle 整树及 catalog 均由结束签封绑定。三个模块的四个控件各两次真实可见并命中，原生删除链接提供 AXPress。原 Host 正常退出。该收据用于发行预设管理页。[原始附件及独立复核](../verification/independent-stage/ordinary-105-46864659943/manifest-105.json)

工程 Release `90e5166c` 的生命周期运行在第一次选择的目录双读拒绝，清单由 19 窗变为 13 窗。末次 AppKit 查询 B 应用返回 nil；内核读到原 PID 33345、出生值 1796208719020538 和 136 字节完整记录。缺少的六窗均属于该原应用，包含原接收窗 68。三窗最终双读归还。新源码 `0fac1e7e` 在原时限内核对开端 AppKit 实例、独立应用清册、进程及全部接收窗，重新按末端 CG 层级采集。新的产品读码在此处首次进入，与 `90e5166c` 的签封资格分别记录。[原拒绝、身份与归还原件](../verification/independent-stage/product-lifecycle-46859106401/manifest.json)

目标 Mac 的公开 105 恢复 ZIP 另存于 `~/Library/Application Support/Nearpane Install Backups/0.0.1-105-public/Nearpane-0.0.1-105-arm64.zip`。写入后回读了全部 25,395,801 字节，与 105 最终发行清单的 SHA-256 一致。[105 正式清单](../../docs/release/0.0.1/FINAL.json)

工程 Release `90e5166c` 的三轮受控混合选择共 12 个测量输入，全部取得两次物理确认。单窗、双窗、指定成员的整组可用中位数分别为 1630.126、1283.739、524.548 ms。三窗回到原位，全部 worker 创建的 Space 均已销毁，完整清册仍多出一个含两个 WindowServer 窗口的 type 3 Space 29，创建者未获证明。整轮为 INCOMPLETE，未采到反馈呈帧。[逐项时钟及原件](../verification/independent-stage/mixed-timing-46866995087/README.md)

工程 Release `0fac1e7e` 完成 22 次真实选择及双确认。黄色按钮、墙纸、Mission Control 与原生全屏往返均通过。全屏退出确认后 7.105 ms 重新看见原面板，206.394 ms 读到原按钮可用并发出实按。随后向系统 Split View 菜单发送左半屏操作，原第二扇窗口没有取得配对。原窗 A0（53）仍在 Space 54，另两窗归还，五个 worker 均已关闭。临时桌面的清理未获证明，原 Host 崩溃与同资料重启尚未执行。[本轮完整原件](../verification/independent-stage/product-lifecycle-46867444484/manifest.json)

19:30 只读核对标准路径已由 PR #40 的下一代 107 占用。PID 63306、出生值 1796209502.092736、签名源码 `67dbc199`、运行 CDHash `be82f894cbf7f78e5156e8d31a1d5e6ab7fe33c1`。108 尚未在这台 Mac 开始实体交互。[进程与签名回读](../verification/independent-stage/r4-installation-coordination-20261202/installed-host-evening.json)

在 `90e5166c` 的六次同组指定成员选择中，焦点已双读确认后仍有两次可复用的整清册读取，两次合计中位数为 134.939 ms。修正 `01e69783` 逐一重验这两份完整观测，再作第三次新读和 worker 健康检查。新点击接续、旁窗 frame 改变、焦点丢失与正常提交四种情况在完整宿主配置的定向回归通过。混合场景另在测量区间前后与归还过程中记录原生 Space 清册，便于定位多余 Space 最早出现的区间。[三轮原始计时](../verification/independent-stage/mixed-timing-46866995087/README.md) · [新版实际测量](https://github.com/haohongfei2001-png/nearpane/actions/runs/46873660495)

在 `01e69783` 的 12 个测量样本中，单窗／双窗／指定成员的整组可用中位数为 1643.887／1258.890／518.361 ms。六次指定成员均在原 scope 取得三份不同序号的完整读取。两轮云端运行使用不同机器，不能据此量化同机收益。此次三原窗、frame、清册和 CI 桌面已归还，呈帧读数仍为空。[完整时钟、逐笔读取与清册](../verification/independent-stage/mixed-timing-46873660495/README.md)

另以 `6d25e760` 的外部工具复用 `0fac1e7e` 的原工程包时，第九次输入的 HIDE 在 120 ms 内没有完成双向归属确认。三原窗及 CI 桌面已归还，未到原生分屏。晚到的归属读数仍保留作诊断。[HIDE 原件](../verification/independent-stage/product-lifecycle-46873159526/manifest.json)

独立原生分屏夹具在 `49d46050` 取得系统菜单的实际 AXPress（返回 0）。FixtureA 原窗 52 的 AXFullScreen 为真，CG 显示它在屏幕左半。窗口正向归属同时含 type 4 Space 13 和 type 3 Space 17，后者的反向清单只含 52。此时系统当前仍为普通桌面 12，第二扇原窗 54 仍在 12。先前要求单一归属的观察器停在第二窗配对前。该轮未确认三窗与桌面归还。第一次未发出菜单的原件单独保留。工程宿主现要求先确认原窗确实归还，才允许分屏后的下一次输入。[真实菜单及两种归属](../verification/independent-stage/native-split-control-46880278556/manifest.json) · [未发菜单的原件](../verification/independent-stage/native-split-control-46878332762/manifest.json)

托管运行 46883152641 的选择器给出两个候选，工具没有点选，三窗归还未通过。46888200175 在绑定原窗口唯一标记后点入系统选择器，两次读到 #52 和 #54 同属当前原生全屏 Space 13，左右宽度分别为 510 和 502 px。退出后 #52 已在普通桌面 12 恢复原 frame 和可见性。#54 的原进程仍报告全屏，CG 读到它离屏且仅在 13，最后仍占整个 1024 × 768 屏幕。两个夹具正常退出，借用的 CI 桌面已删除；此轮未通过三原窗归还。[未发配对输入的原件](../verification/independent-stage/native-split-control-46883152641/manifest.json) · [双窗配对与归还原件](../verification/independent-stage/native-split-control-46888200175/manifest.json)

随后，原第二窗的退出只接受已配对的两次实读、第一窗回到原桌面和第二窗仍处于同一原生全屏的证据；恢复焦点前还须核实两窗实际归属及完整清册。针对该修正的 46891740477 在托管平台等待 15 分钟后被取消，runner ID 为 0、执行步骤及附件均为 0。此轮没有窗口操作或产品结论。源码 a3074b2d 已把实际面板的可见组和挂起组的几何与命中读数接入原混合选择末端。[调度原件](../verification/independent-stage/native-split-control-46891740477/job.json) · [GitHub 原始原因](../verification/independent-stage/native-split-control-46891740477/annotations.json)

标准 xcode-27 作业 46901704289 在 4103487f 上实测，原窗 #51、#53 在 Space 13 两次完成系统分屏，#51 回到原桌面 12 的原 frame 并两读通过。#53 的进程身份、全屏原 frame、offscreen 和正向归属 [13] 仍可读取；原 AX 对象两项状态读取返回 0，但从当下应用窗口清单重新确认它失败，定向退出因此未发出。旧观察未分别保留清单返回码和原 AX 窗口号，无法判定清单是否遗漏 #53。最终三窗中两窗归还，完整清册未恢复；两夹具正常退出、CI 临时桌面清理通过。未执行产品生命周期。[原始记录](../verification/independent-stage/native-split-control-46901704289/manifest.json)

46904981579 在 9a101f97 两次证明原 #55 的 retained AX 直接返回原 PID、窗口号和夹具标题，成功的当前应用 AXWindows 仅列原 #53。加入分屏前 #55 可见、正反归属原桌面 12。#53 回 12 后，原进程确认对仍在 13 的离屏全屏 #55 执行退出。全屏 13 消失且全局原清册恢复，#55 却回到既有桌面 1，原 frame 正确、当前桌面 12 不可见。三窗原位归还仍失败，未运行完整产品。[单项原件](../verification/independent-stage/native-split-control-46904981579/manifest.json)

51598723 的独立分屏夹具会先核实相邻的原生全屏 Space，再以一次系统桌面快捷键进入，待原窗口真实可见后退出。46908175289 于 14:54:50–15:09:51 UTC 等待标准 runner，最终 runner ID 为 0、执行 0 步、附件 0 件。这一改变尚无运行读数。[作业原件](../verification/independent-stage/native-split-control-46908175289/job.json) · [平台调度结果](../verification/independent-stage/native-split-control-46908175289/annotations.json) 同日 15:19:30 UTC，公开的同标签作业取得标准 runner 1000191535 并完成 7 步。随后只重跑上述原作业一次，SHA 保持 51598723。第 2 次尝试等待 15:29:02–15:44:03 UTC，runner ID、已执行步骤、附件仍均为 0；本样本已停止重试。进入原生全屏后的实际退出结果仍未知。[独立池分配记录](https://github.com/eunsoogi/orot/actions/runs/46911803597/job/143568960968) · [同一作业第 2 次尝试](../verification/independent-stage/native-split-control-46908175289/attempt-2/job.json) · [原始调度原因](../verification/independent-stage/native-split-control-46908175289/attempt-2/annotations.json)

2026-12-03 的 47065035282 在标准 xcode-27 runner 1000062967 上实际运行 a9909fd5。原 #53、#55 在桌面 12 入场、在 13 配对，#53 回 12，均有双读。剩余全屏 #55 的原 AX、原进程与双向 13 归属确认后，控制器向相邻的 13 发一次 Control-Right。HID 的 keyDown 计数从 0 变 1，旧断言立刻停止采样，未发第二窗退出。终态 #55 在 13 可见，#53/#57 在 12 离屏，全局原清册未恢复。两 fixture 均退出 0，原 CI 桌面清理报告 rawInventoryStillChanging。此轮没有 Host、worker 或生命周期资格。[原始记录](../verification/independent-stage/native-split-control-47065035282/manifest.json)

47067561171 在 98cf3a27 使用只读 session event tap 验证同一系统快捷键。原窗 #51/#53 分屏及第一窗归还双读通过；键盘计数 0→1，监听器建立成功，标记事件却为 0 phases、0 conflict，第二窗退出因此未发。最终 #53 在 13 可见，其余两窗在 12 离屏。夹具退出 0；CI 临时桌面因仍有未归属桌面而未获清理证明。本次没有取得进入 13 后主动退出的读数。[原始记录](../verification/independent-stage/native-split-control-47067561171/manifest.json)

47074290676 在 8a3f0283 实际完成第 1 组。原窗 #52/#54 在 Space 13 分屏。退出 #52 后，签名 Mission Control 系统缩略图的一次 AXPress 使 13 成为当前，helper 与 Controller 分别双读确认原 #54 全屏可见。由原进程退出 #54 后，三窗 #52/#54/#55 均在原桌面 12 可见。两次读回确认原 AX、双向归属、原 frame 及完整 Space 清册。两原夹具退出码均为 0，CI 借用桌面已清理。汇总器在第 1 组结束时报 `three original home returns`，后两组及连续重配对未执行。同次自动运行的通用 matrix 另有 `yellowButtonFailed`，其清理通过。[分屏原始记录](../verification/independent-stage/native-split-series-47074290676/manifest.json) · [额外矩阵记录](../verification/independent-stage/native-split-series-47074290676/unrequested-matrix/manifest.json)

47083748236 在 `95b43b16` 完成三组真实原生分屏。三组分别使用不同的夹具 PID/birth、nonce 和临时桌面。第一组 #53/#55 从分屏 13 回到桌面 12；第二组 #137/#139 从 21 回到 20；第三组用相同的原 #221/#223 连续进入 29、36，两次都回到 28。四次均取得系统菜单和 picker 的原件、左右半屏双读、原进程两扇窗的退出确认，以及原三窗可见、原 frame、原 AX 对象、正反归属和原清册的双读。六个原夹具正常退出，各临时桌面均移除，系统回到原桌面 1。独立臂未创建引擎或 worker。环境为托管 macOS 27，build 26A434，SIP 关闭。该轮没有启动 108 Host 或使用实体触控板。[三组原始记录](../verification/independent-stage/native-split-series-47083748236/manifest.json)

## 12 月 1 日接续

原 PR 于 `f955bf70` 增量接入 main `7db4bb04`，含公开 101→105 的成功升级原件。R4 私有 Sparkle 测量取得 100 的真实设置页就绪状态，原 PID 3637 正常退出，内核状态为 0。Sparkle 将标准安装替换成与 `e8b83b9b` 整树一致的签名 106。替换后的重开及资料阶段退出 1，其内部失败原因在该轮未留存。[原就绪、退出及安装回读](../verification/independent-stage/r4-106-private-sparkle-46550215648/result.json)

普通启动探针实测 386.793 ms 完成。另一次在可丢弃原窗实际触发 AXFrontmost 的 -25204，原 PID/birth、接收者与双向归属保持一致，超时读数保持未确认。原 650 ms 窗口内第 164 和 183 ms 两读均成功，原操作共 523.346 ms。两臂均归还三窗及桌面。首次 workflow 因收据读取器误判零值失败，已在同份原附件核实。[两臂原件与回放](../verification/independent-stage/canary-frontmost-46550296550/replay.json)

Xcode 26.6 优化编译已越过原三窗登记处，在单窗原接收者读取时报 actor 隔离错误。修订 `994b3fb5` 将该检查限定在主 actor 的同步观察函数。该版本的定向 Release 编译与产品生命周期已分别派发。[原编译诊断与此前实体定向回归](../verification/independent-stage/release-compiler-46548953990/result.json)

混合性能收据显示第一笔实际点击比首对呈帧样本早 1778.488 ms，三笔双窗切换的点击前后侧栏高度分别为 568 和 376 pt。外部观察器现在会在原输入期限内等到当前组卡的实帧基线并重查按钮。历史呈帧结果仍为 3/12。[原时钟和三组几何变化](../verification/independent-stage/mixed-46540131302/capture-readiness.md)

实体桌面 8020、8019 已按同一借用账本依次归还。两次原 ordinary 清册和台前调度设置一致，全 Space ID 与显示器清册回到开场；最终焦点重新读到原 PID 30208、窗口 130813。此次没有启动窗口夹具、写设置或取得真实手势。[归还与中途拒绝原件](../verification/independent-stage/target-105-desktop-loan/returned.json)

105 在同卷实际升级为原签名 106，保留旧 App 与原 generation 的受控本地歌词。新 Host 第一次正常退出后，资料配置缺少新增 Spaces 模块一行。d881aa01 在现有选择末尾一次性追加新登记且禁用的 Spaces，保留原顺序、pin 与删除选择。101 原管理页实际下载、删除 Riftlet 并留有标记，随后 begin 发现安装身份变化，未覆盖原包。101 后续在测试账号选择关闭自动更新，另读回退出后的实际 App 身份。[实际安装与失败原件](../verification/independent-stage/public-upgrades-46547557136/manifest.json)

Xcode 26.6 复验 46547319325 显示仅声明局部函数的主 actor 仍会触发原编译诊断。16388417 改为在主 actor 独立采集两份原窗口表，再逐一核对每个原 AX 对象；仅授予开场持有的原对象。已派定向优化编译及模块迁移回归。

云端统一宿主五臂分别完成 0→3→8→0 压力和恢复。左右托盘实际 2→1→1→2 行，顶底保持 2 行并能滚到溢出文件。暂停语音阅读与复制、23 项笔记操作与 CI 桌面归还均有原件。这轮 held=0；可见组与持有组共存仍须另验。[五臂 AppKit、AX 和收尾](../verification/independent-stage/sidebar-differences-aca3a280/README.md)

同一工程 Host 和 worker 的 donor 复验完成 10 个单窗双确认。随后组合进入 canary 探测，AXFrontmost 返回 -25204；当时尚未建立该 canary 的 lease。原三窗双读、两个 fixture 及 CI 桌面归还成功，同资料崩溃尚待。[原进程、窗口探测与归还](../verification/independent-stage/product-lifecycle-46547556398/manifest.json)


Xcode 26.6 的 Release 编译在签名验收入口发现局部函数捕获原 AX 接收者表时缺少显式主 actor 隔离。327a46e2 给该函数补上与所属类相同的隔离，保留原 AX 对象及两次核验。已签名的 e8b83b9b 包仍按其原源码记录。[原编译诊断](../verification/independent-stage/release-compiler-46545955078/swift-diagnostic.log)

101 和 105 原公证 DMG 已在相互独立的全新托管 Mac 建立真实开场。101 从原管理页下载并验签 Riftlet；点击删除后，观察器读到了正在退出的签名目录，中断于删除标志读回之前。105 正常退出并写入可重开的受控本地歌词；验收器拒绝了错误嵌套的证据目录。两者均尚未完成 106 覆盖升级。已修正证据目录和删除完成的观测顺序。[原下载、退出与首次失败](../verification/independent-stage/public-upgrades-46546669924/manifest.json)


46542761973 的正常产品流程已完成 17 次双确认及黄钮恢复。两次墙纸点击都到达真实 Host，发送进程与事件标记匹配；第一次显示桌面的 33 次观察中，30 次读到原 A0 中心已变成桌面，Host 暂停为 0 次。两个回调的窗口号与独立读回均未对上。原三窗两次读回、三个原 worker 终态、两个夹具正常退出和原 CI 桌面归还通过。后续同资料崩溃重启和自动新窗尚未执行。已将指针移动与实际按下拆开，新增点击前原地双读的外部校验；待以同一原 Host 实测。[126 份原件与清理](../verification/independent-stage/product-lifecycle-46542761973/manifest.json)


106 已在一台全新的托管 macOS 26.7.2（25G332）从原公证 DMG 安装到 `/Applications/Nearpane.app`。两次启动的签名、整包摘要相同，进程 1788 和 1817 正常退出，两次内核退出状态均为 0。重开后原资料目录及 generation inode、配置、模块顺序、音乐归档和安装收据一致。11 项安装检查通过；原机 R4、旧版升级及整体发布仍待各自验收。[托管安装与 30 份原件](../verification/independent-stage/clean-install-46545136152/manifest.json)

106 从干净源码 `e8b83b9b` 完成 Developer ID 嵌套签名，随包收录经过验证的 105 原模块目录和实体资格公钥。Apple 已接受音乐、Spaces、宿主和安装镜像四笔提交；每笔 Apple log 的 archive SHA-256 均与输入一致。App 和 DMG 均已装订并通过 Gatekeeper。已回读最终发布包和五件原验收工具的签名与身份。隔离 profile 中的原 Spaces 模块已按正式安装路径暂存和验签，worker 协议及 Host 拒绝未授权写入的 ABI 探测通过。[模块身份和原 worker](../verification/independent-stage/r4-106-signed-e8b83b9b/qualification-stage.json) 真实资料升级、原机调度资格和正式发布仍待执行。[装订成品、各模块和最终哈希](../verification/independent-stage/r4-106-signed-e8b83b9b/package-verification.json)

106 的原 DMG 已置于本版专用未发布安装草稿 464106346。唯一资产 815040180，35,430,667 字节，GitHub 回读 SHA-256 与本地装订 DMG 一致。完整构建与全新托管 Mac 的实际安装、退出和资料重开各自记证。

实体 Mac 上首轮创建的 8018 已按原账本销毁，原桌面与台前调度两次读回，原开场焦点也自然归还。第二轮在相同硬件输入计数下创建了普通桌面 8019、8020；系统图块缺独立位置命中，未发出选择。在该断点没有启动夹具或写入台前调度设置。[现场开场与归还原件](../verification/independent-stage/target-105-desktop-loan/opening.json)

105 合并后，实体 macOS 服务环境的 17 个 suites 共 158 项定向回归通过。原始编译失败和沙箱服务不可访问时的失败记录一并保留。[编译与两次回归原件](../verification/independent-stage/105-merge-regression/result.json)

原 PR 在 `7a0473af` 增量接入官网正式 0.0.1（105）的源代码与模块升级语义，main `1c7adc6d`、产品源码 `530027fb`。固定 appcast 已实际返回 105。R4 为 0.1.0（106），保留 101 直升及 105 相邻升级，后续 R4 发布待原机验证。[105 原包与现行升级源读回](../verification/independent-stage/public-105-upgrade-baseline/readback.json)

在 `0a7501cf` 已将桌面暂停专项的原生点击交给外部已注册的发送进程，并把点击与 Host 实际观察的发送 PID、标记及系统原窗移开分别关联。专项 10 项离线回归通过。105 合并后的托盘已修复旧 viewport 引用，`e8b83b9b` 带有可单独启用的显示采集 Space 清册观察。真实桌面暂停及后续同资料恢复待执行。

同版托管混合组 46540131302 在原 Release `50d5f28f` 的 12 笔选择均完成双次物理确认。3 笔可将实际点击对应到同一显示时刻的原侧栏像素。两笔成员选择呈帧上界为 37.719、40.438 ms，一笔单窗组为 48.734 ms，双窗组没有可确认的呈帧样本。单窗／双窗／指定成员双确认中位分别为 1654.290／1508.444／621.512 ms。三原窗、原 worker、两个夹具和 CI 创建的普通桌面均已归还。三个 worker 的 16 次建 Space 均逐一对应成功销毁。独立全清册仍多出 Space 18（type 3，两端占用者为空），不在这 16 个 Space 内，归属未知，整体 INCOMPLETE。[各延迟、原账本与 118 份原件](../verification/independent-stage/mixed-46540131302/manifest.json)

同版托管混合组 46538526423 在 `50d5f28f` 完成 3 轮 12 笔实际输入及逐窗双读。单窗／双窗／指定成员的双确认中位分别为 1802.601／1814.911／665.639 ms，实际排队为 8.232／13.010／11.964 ms。呈帧观察器在合组时停止，最后一帧早于首个混合输入，呈帧样本为 0。三窗已还原；独立清册多出 Space 13，其类型和占用者缺读数，整体保持 INCOMPLETE。[分项延迟、独立清册及原件](../verification/independent-stage/mixed-46538526423/manifest.json)

`dafe38a4` 的正常生命周期运行 46536283271 取得 17 次完整 R4 双读、合组／拆分与黄钮退休恢复。第 17 笔已结束后，原生墙纸点击使原窗退至屏幕边缘，Host 全部 33 次读数均未暂停。原地回点后同组恢复未确认，后续崩溃及同资料重启未执行。退出时三原窗原 frame、home 和可见性双读通过；三次原 worker 终态均为 owned=0、drained、destroyed，两个夹具与临时桌面已归还。9 次 warm 单窗的首次变化、整组可用、双确认、原事务结束、保留活动结束和输入排队中位为 387.864、1138.501、1215.640、1439.855、1439.750 和 11.095 ms。[138 份原件和完整时序](../verification/independent-stage/product-lifecycle-46536283271/manifest.json)

106 发行预设已在实体 arm64 Mac 从干净源码 `14e2c6fe` 完整构建。已读回 Host ZIP、音乐、Riftlet、Spaces 三个模块归档以及 Spaces worker 的 ABI 1 和 SHA-256。此次使用临时签名。正式 Developer ID、公证、实体资格、升级和发布待各自原件。[工程发行包逐件摘要](../verification/independent-stage/r4-106-engineering-package/readback.json)

正常 Host 的生命周期专项已改用同一原三窗的零写入开场。独立 ABI 夹具仍在原 full 入口，生命周期只有在正常选组、黄钮、系统接管和清理均通过后才终止原 Host 子进程。云端运行 [46536283271](https://github.com/haohongfei2001-png/nearpane/actions/runs/46536283271) 使用 `dafe38a4`。反馈观察器现在对覆盖侧栏的单一 Dock 表面同时采集同一显示器的两路图像，要求相同显示时刻并逐帧排除底图原有虚线，实际可用样本数待实测。

从 46526952720 的原始时钟重算，9 次 warm 单窗的首次 SHOW 请求距输入中位 405.497 ms，此前已经完成三次完整窗口观测。21 笔单窗及混合观测在同一 FOCUS 后两次确认之间都只有元数据读取预约交接。现允许原 FOCUS 后仅共享这两次观测之间刚完成的同一目录，保留全部新窗口、焦点、原 owner 与 lease 读数。15 个 Swift 定向测试函数通过。旧样本第二次打开目录耗时中位 29.212 ms，变更后的实际延迟待测。[原始样本与可重算分账](../verification/independent-stage/warm-focus-directory/README.md)


托管完整工程候选 `50d5f28f` 复验 46531804549 首次实际侧栏选择进入原任务。一次 Dock 进程登记或可执行身份核验返回未知，Host 随即停止，在 331 ms 后重新读到普通 Dock。此次没有进入窗口写事务。三窗原 frame 与 home 两次读回正确、两个 fixture 正常退出、临时桌面恢复。正常流程与同资料崩溃重启保留未通过。单独 ABI 夹具的 visible sibling 黄钮成功；末窗已有同应用 held peer 时，无 worker journal 的内联 engine 对 ticket 32 返回 RestoreFirst/detail 218，原始写前拒绝和清理均已留存。[46 份原始记录、包摘要和收尾](../verification/independent-stage/product-lifecycle-46531804549/manifest.json)

已将 Dock 注册暂缺的处理限定在先前核验过 Apple 签名的原 Dock。原 AX 接收者、再次列出的唯一 PID 及内核的启动代次/文件身份必须相符，之后仍完整读取当前 Dock AX 树。单屏 Mac 上同份 `50d5f28f` 工程包自行回读辅助功能、录屏权限均可用，混合组与 A→B→C 工程入口的同包校验通过。实体手势待现场。[候选自己的权限读数](../verification/independent-stage/product-lifecycle-46531804549/target-permissions.json)

106 的专用实体资格公钥已在目标 Mac 的 Secure Enclave 创建并第二次从同一 Keychain 项打开，两次证据编号一致。原三窗签名测量的 Host、worker、同资料恢复和外部观察器正在集成。正式实体资格及 GO 仍待实测。


官网公开的 0.0.0（101）安装镜像已匿名取回，28,538,711 字节。实体 Mac 上只读挂载、核验 DMG 和应用的装订票据与 Gatekeeper 后，确认镜像内应用与现装 101 的完整目录摘要和 arm64 CDHash 均一致。这固定了保留资料升级的起点。实际升级待同一签名 106 成品。[101 安装基线与原件摘要](../verification/independent-stage/public-101-upgrade-baseline/readback.json)

托管正常流程 46526952720 中，9 次 warm 单窗从输入到首次变化、整组可用、完整双确认、原事务结束、保留活动结束的中位数分别为 460.440、1355.480、1428.730、1716.832、1716.712 ms，输入实际排队为 11.910 ms。该轮未开启反馈呈帧采集，也没有同场对照。[17 笔总体与 9 笔 warm 分项](../verification/independent-stage/product-lifecycle-46526952720/timing.json)

`5e986c3e` 工程 Release 的正常流程取得 17 次双重读回，包括跨应用组合、拆分、指定成员、黄色退休后的恢复。第 17 次选择 A0 后，物理结果已经成立，原导航任务仍在运行，随后报告焦点变化。合成点击墙纸后的 30 次采样未能同时确认系统展示和 Host 暂停。原窗口全部回到 home 且可见，其中 A0 的原 frame 未恢复。两个夹具退出，临时桌面未核实归还，后续 Host 崩溃及同资料重启均未执行。此前独立 ABI 夹具在同 owner 的 A1 自然接焦后仍使用旧的无 sibling 输入，清除最小化时 A0 抢回焦点，原调用拒绝并完成独立清理。两项分别留存。[完整结果、123 份原件校验清单](../verification/independent-stage/product-lifecycle-46526952720/manifest.json)

本次修订让独立夹具把原 HID 与实读的可见 sibling 或原 held lease 交给已有 worker 接口。黄钮恢复及下一次桌面输入都等待各自原选择的事务和保留活动完成。墙纸实验分开记录系统物理展示、Host 处置和普通组归还，只在原窗中心持续显示真实桌面且原窗仍在 home 时作一次原地回切。27 项 Swift 定向回归通过。实体单屏的工程候选已从同一 CI 包取回并回读签名，原工程资料和用户实际三指手势留待现场。正式 0.1.0（106）仍需实测；首发 101 与 PR #35 的 105 独立。

[46524580801 原始黄钮、窗口和清理收据](../verification/independent-stage/last-visible-yellow-46524580801/manifest.json) 确认 `85e85a83` 完整工程 Release Host 的最后可见 A0 能由原生黄钮直接退休。屏幕通知保留了已经在场的原注册，10.672 ms 后到达同一原对象的真实通知。原票内仅一次 HIDE_MINIMIZED，READBACK 与序号 17、18 的两次完整观测成功。目标进入 Space 17，Dock 原窗口项消失；同组同成员通过卡片恢复。17 份原生最小化采样及两次独立隐藏样本可复查，后一次距原票到期仍有 1.585 秒。原 worker 清账与三窗回家、两夹具退出和 CI 桌面归还均已核实。本次没有键盘实验。正常 full 及依赖的原 profile 生命周期另行实测。

最后可见专项 46520392636 从真实 R4 单选 A0 直接进入原生黄钮。独立 Dock 图标与最小化均被观测到，原 owner 持续前台，原 notice 与 op14 未出现在本次对应 trace；系统屏幕参数通知触发冻结。三窗 frame、home、worker 终态和 CI 普通桌面均已归还。两次独立目录仍多出 Space 17，类型/占用者缺原件，整体保留 INCOMPLETE。[同场窗口、焦点与原始失败](../verification/independent-stage/last-visible-yellow-46520392636/README.md)

工程候选 `85e85a83` 在唯一可见原窗已证实最小化、原前台 AX 明确 noValue、显示器与桌面未换且可用区域仅扩展的情况下，暂存原 AX 注册，最多 250 ms 等待原生通知。只有原回调能提供退休事件 UUID。原输入、原接收对象或两次完整观察失效会进入原归还路径。两个相关 Swift suites 的 27 项定向测试通过，真实 Release 专项为 [46524580801](https://github.com/haohongfei2001-png/nearpane/actions/runs/46524580801)。同窗上一次失败原件另存。普通业务 full 与依赖的同资料生命周期可以在专项及清理通过后单次选择 `product-lifecycle`，保留三轮序列和相同 Release Host。

后续 R4 工程预设现为 0.1.0（106）。正式模块收据采用 schema 2，崩溃归还与真实手势工具可验证原签名 Host、同资料目录内的原 worker 和模块哈希。此前 schema 1 的工程夹具继续按原格式读回。正式签发、覆盖升级与发布仍待实测。

在 `2d1cbc36` 的集成源码中，worker 在原应用已归还后核验 macOS 自然选择的窗口接收者。普通窗口必须在 worker 已登记的可见清单中，满足原桌面、generation、完整可见性读回及原 AX 对象逐项相符，才可为目标创建停车 Space。经系统签名和 AX 结构核实的 Finder 桌面保留独立证明。原 worker 的退出清理可区分仅封存未写入、已隐藏后被外部归还及期间输入计数变化三种情况。最后一种情况只允许在原隐藏已证实、同一自然接收对象和完整原清单仍成立、当前五项计数稳定时归还源应用一次。前述集成源码通过 133 项 Rust 库测试及 10 项 macOS 原生离线账本测试。原测试沙箱中有四项在创建带启动 UUID 的账本时返回 19，在系统权限下以同一源码和同一脚本重跑通过。以上没有执行真实 Host 中断。

PR #35 的 `c5190db7` 已使用 0.0.1（105）。下文 0.1.0（105）成品与权限回执仅记录先前的工程候选。正式 R4 需再次核对待发及公开 build。当前 main 为 `eea0653a`。

当前源码已把同 owner 的原持有 A1 纳入应用归还。Host 传递原先已入账的 A1 身份、分组、成员、生命周期、frame 和停车 Space，worker 以自己的旧 lease、原 AX 和双向成员关系独立复核，其余未附着表面必须前后维持相同的逐项清单。此更改由 129 项 Rust 回归覆盖。真正的 Host 可单独选择 A0、按黄色、在下一击前核对退休、再从原卡归还。这个专项使用最新 Release，尚待远端结果。

[快速连续选择和系统接管 46517636592](../verification/independent-stage/rapid-takeover-46517636592/manifest.json) 已在 `e1613173` 独立观测完成。两次在前序任务结束前输入，分别重叠 54.746 和 377.381 ms。C 获得精确焦点，全屏进入和退出、原三窗、原 worker 及九个原始 Space 均经读回，三个 worker 自建 Space 均已销毁。正式发行及实体手势尚待资格。此前全屏期间普通面板重新被 AppKit 排到前面的现象，现增加按该显示器当前系统全屏 Space 收起普通面板的处理；显示精简工具仍须有真实窗口证据。该差分的 25 项定向回归通过。

[46517636507 外部归还原件](../verification/independent-stage/yellow-document-46517636507/manifest.json) 的六次完整采样均成功，原生应用 B 的八个实体表面和 12 个 Space 可读。源应用的 AXHidden 和 fixture 内部均为 false→true→false，两个外部 API 均报告 false，但系统自然选中 Finder 后完成了归还，未调用 owner fallback。原普通文档、面板及另外五个未附着表面的全项读数保持一致。退出后的专用回读程序退出 0，但原始详情文件与命令回执重名被覆盖，单次总体结果保留 INCOMPLETE。独立新 nonce 的 [原输入框实验](../verification/independent-stage/fresh-responder-46517636507/manifest.json) 从普通可见键窗开始，两枚 F18 均只送到被停放的原窗。中间一次精确原 AXTextField 的 AXFocused=false 返回 -25201。原三窗、两个夹具进程及目录已归还，实验未用于提交退休事务。


当前主线已增量吸收 `eea0653a`。后续候选源码 `169e1e01` 接通了真正的原 worker 最小化事务。仅当原 notice、原输入计数、前台原进程的明确 AX noValue 和只有一个具名物理表面的完整清单均成立，才允许在原 WAL 和 ticket 下尝试隐藏原应用。系统自然选择的窗口或 Finder 桌面要以原 AX 对象保留并复核，原应用需先归还，随后原窗才可移动和清 min。原票双重读取与拒绝路径在本地 Rust 的 128 项、Swift 的 19 项最小化转移测试通过。真实 A0 带已持有的同应用 A1、多表面原应用及正式实体发行仍待验证。当前未发行 R4。

[单次快速 A/B/C 与全屏接管原件](../verification/independent-stage/rapid-takeover-46511337501/manifest.json) 确认最终 C 和原三窗归还。两次清理目录中均多出同一个 type 3 Space，两个成员属于有 Apple 签名的 WindowServer；本轮跨用户读取未取得进程 birth。目录差异和创建者仍未解决。[从未显示的真实窗口和面板负例](../verification/independent-stage/yellow-focus-46513558301/manifest.json) 证实两者都可能没有 Space 成员关系，且可由原夹具归还。单靠空成员关系无法区分其用途。原生黄色后恢复至 home 的独立输入实验因额外 Space 及时停止，未写原输入框或发键。[该次完整原件](../verification/independent-stage/retained-responder-46515702800/manifest.json)。

实体验收可以在操作者新建的两张相邻普通桌面进行。独立观察器会核对前后完整 ordinary 清单、两张临时桌面的真实成员和原 worker 退场。该入口的 6 项桌面及 9 项手势回归通过，实际三指动作尚待执行。[操作员桌面入口](../../scripts/acceptance/independent-stage/README.md#operator-owned-adjacent-desktops-on-the-target-mac)。托管补充实验在同一会话先读原始 B 焦点，再测从未显示的真实文档与非激活面板，最后执行会令 A1 原 AX 对象失效的 orderOut。整合后的五件现场工具已实际编译及签名自检。

46511337590 的真实文档 A1 在另一普通桌面和同桌面 orderOut 两个负例中都保留可独立验证的双向 Space 成员。后者与 TUINSWindow 有相同 frame、layer 和 onscreen 状态，五个底层表面均无双向成员。A1 原 AX 对象在 orderFront 后失效，随后的 B 黄钮焦点臂未执行。原三窗及两张临时桌面均已归还。`121bf0ff` 增加原 worker 的只读交叉读数，逐一对应 CG、AppKit 全桌面可见列表及所有 Space 的正向和反向结果。作用域仍需验证未曾显示的真实文档与面板。另在 `40c7e4a4` 修复了已在屏幕 ID 清单中、下一次 CG 描述返回时却丢失的窗口被误读为离屏的问题，缺项返回未知。[原始双负例与失效对象](../verification/independent-stage/yellow-focus-46511337590/manifest.json)。

`b3b69d0d` 接通原 worker 的应用可见性补偿。已持久化且可能已写入的原事务遇到 Host 退出时，只在原 owner、自然接手的前台对象、窗口身份、原输入和原归还权限仍齐全时尝试一次取消隐藏，并双读真实终态。94 项 Rust Spaces 和 8 项文件/进程恢复测试通过。生产普通黄钮入口尚未发出应用级 hide。

无 Host 的单窗全屏对照 46510302289 完成一次真正的进入和退出。27 次稳定读数都看到同一个 type 4 全屏 Space 在全局清单中出现两次，原窗正向成员和反向命中均为一。过渡期的额外成员自然消失，最后原三窗、两个夹具和临时桌面归还。此前 46509479323 在原生请求前停下。带 Host 的早期接管在归还时持续观察到另一 type 3 Space，其来源待独立判明。[完整对照](../verification/independent-stage/native-fullscreen-46510302289/manifest.json) · [未发请求的原始记录](../verification/independent-stage/native-fullscreen-46509479323/manifest.json)。

PR #35 `a44ef12f` 的实际 Host 清单已改为 0.0.1（104）。main 仍为 `1dbcc235`，正式 appcast 实读为 0.0.0（101）。原 PR 的工程发行预设已在 `8fa46ffe` 顺延到 0.1.0（105）。正式工具已实读待发最高 104 与公开 101。干净源码 `b21224e1` 的完整 Release 中，实际 worker 哈希与包清单一致，签名自检通过，接受 0.1.0（105），拒绝原 101 至 104 与 0.0.1（105）。开发打包中间件的宿主资源封装校验失败，实际退出码与错误原文已保留。随后由原资格工具封装的独立交互候选通过 deep/strict 签名校验和同一 worker 协议自检。模块回归 27 项、发行预设回归 10 项通过。正式签发、安装和 GO 仍待后续门禁。[发行清单](../verification/independent-stage/r4-105-release-tracks/readback.json) · [实际 worker 和签名读回](../verification/independent-stage/r4-105-release-tracks/worker-protocol.json) · [模块回归](../verification/independent-stage/r4-105-release-tracks/module-tests.xml)。

托管双窗实验 46503510061 确认原应用外部隐藏后，AX 名册唯一项是 A0；取消隐藏后连续两次恢复完整 A0/A1 名册。系统自然选中已核验的 Finder 桌面。A0 在原票内两证完成，Dock 项归零，A1 全程保留原 lease 和 frame，三个原窗及测试桌面归还。未投键，键盘隔离仍未知。只读实验 46503518295 显示，B 有一扇 AX 文档窗时有六个同 PID 的 CG 表面；A 有两扇文档时有七个。尚待分类的五项仍阻止生产进程级写入。[双窗原始收据](../verification/independent-stage/yellow-focus-46503510061/manifest.json) · [单窗完整目录](../verification/independent-stage/yellow-focus-46503518295/manifest.json)。

原生前台证据在 `34638ec3` 起分别保留真实窗口、原进程明确无聚焦窗口、已核实 Finder 桌面及其 PID/birth。退休前后发生端点变化时需要同一成功 worker 命令的交接证明，普通选择仍要求可见窗口焦点。双应用九个阶段的只读 CG/AX/AppKit 身份实验在 `9f70e01b` 就绪，生产应用级写权限仍关闭。

九阶段同场实验 46506551044 中，B 黄钮后的五个额外表面，在夹具进程内部逐号对应四个 NSMenuBarReplicantWindow 和一个 TUINSWindow。B 归还可见状态、原票到期后，唯一 F18 只送达真实可见的 A0；B 不收键，三窗和临时桌面归还。两端外部 CG 读数均为 layer 0、离屏、无 AXWindows 命中，普通第三方应用能否与真实离屏文档或面板区分仍待实证。生产 worker 没有使用夹具私有类型名授权。[九阶段原始分类及键盘隔离](../verification/independent-stage/yellow-focus-46506551044/manifest.json)。

正式发行门禁 `c4aecd29` 会读取带真实原宿主证据的触控板结果。孤立的 PASS 标签、合成输入、其他签名、退场尚欠应用可见性或缺少窗口/原焦点归还，均无法签发。11 项发行、9 项手势和 5 项同 profile 恢复回归通过。整合后的三个 Swift 套件有两例在沙箱读不到 boot UUID；在可读真实 boot UUID 的宿主环境复验原冷恢复套件，6 项通过。

原 worker 的归还义务在 `77b8300b` 落盘。原票、epoch、HID、原 worker/owner 身份和原始 inode 共同约束撤销和清账；可能已送达时，原可见性和原窗归还或原进程退出均须取得独立双读。未完成的义务阻止 live/cold terminal。进程级 hide/unhide 尚未接通。12 月 1 日，干净交互候选 `b21224e1` 从原进程实际返回 AX 与录屏均可用，后台验证正常退出。实体桌面准备随后读到观察器 AX 可用、已安装 101 运行实例为零，在创建桌面前停止，未改系统设置。[原权限及准备读回](../verification/independent-stage/r4-105-release-tracks/physical-preflight.json)。

`d3a252a0` 独立工程候选在实体 Mac 以同一可执行文件、原生禁止激活 CLI 直接读得 Host AX 和录屏均为 true，宿主观察器 AX 也可用。原单屏双次清册已留存；两张操作者临时桌面尚未登记，已执行手势 0 次。[同包权限、文件指纹与现场状态](../verification/independent-stage/r4-105-release-tracks/workspace-d3a252a0-permissions.json)

托管 Release `13c6672e` 的混合组实测 46506178237 完成 12 笔选择、整组/成员物理双确认及完整归还。三笔单窗组的首次变化、整组可用、双确认、事务结束、保留活动结束、入队等待中位数依次是 420.64 / 1212.37 / 1327.38 / 1516.71 / 1516.62 / 9.40 ms；双窗组为 330.01 / 1047.85 / 1129.69 / 1254.07 / 1253.96 / 6.58 ms。六笔成员精确选择可用/双确认为 451.25 / 560.70 ms。原开场加三次后续真实组输入的采样窗口均被 Dock layer 20 覆盖，96 次受阻，合格呈帧数为零。这是托管样本，不能推断实体版本改善或已达到目标。[逐笔时序、遮挡和原清理证据](../verification/independent-stage/mixed-selection-46506178237/manifest.json)。

快速接管 46504433983 的 A、B 与下一笔重叠 87.248 / 295.838 ms，原 worker 仅创建 13、14、15，并分别成功销毁。C 原生全屏期间首次观察到额外 Space 20，终检类型 3，两名 occupant 均不是原三窗。原三窗均已归还，原 worker 已退出。未确认全屏接管中间读，Space 20 的创建者尚未证明，整体仍 FAIL。[原始轨迹](../verification/independent-stage/rapid-takeover-46504433983/manifest.json)。

11 月 30 日的两轮实体手势均未取得资格。第一轮有额外普通窗口，准备阶段即停止；第二轮起始三窗独占可见，随后全部 691 个 SAMPLE 的手势起点均为 unknown，未形成活动组。694 条原始记录还含开场 READY 与两条偏好读数。三项操作由用户确认为外接触控板三指，未产生合格物理手势样本。两轮夹具均已退出，每轮自建的两张桌面全部回收，原桌面顺序、当前桌面和原焦点均已恢复。[原始证据哈希、窗口读数及最终归还](../verification/independent-stage/target-trackpad-45150b0d/attempts.json)。

快速接管 46450457277 中，A 和 B 的保留任务与下一笔输入分别重叠 181.515 和 76.255 ms，C 双确认、原 worker 退出及三个原窗归还已读到。两次最终清单仍多 Space 20，创建者未确定，整体为 INCOMPLETE。[原始清单与逐笔收据](../verification/independent-stage/rapid-takeover-46450457277/manifest.json)。

## Codex 接续记录（2026-11-30）

**11 月 30 日晚的实际断点。** 原 PR 已增量合入 main `1dbcc235`。PR #27 已合并并独立发布 0.0.0（101）。PR #35 当前 `0719d74a` 的实际 Info.plist 为 0.0.1（103），仍在开发。R4 预设当前为 0.1.0（104）。

原 worker 的安装入口曾硬编码父宿主 build 102。`59937476` 已改为从同一发行预设编译，并在组装模块、准备实体资格和最终验包时运行该 worker 自检。干净来源 `45150b0d` 的 Release worker 实际接受 0.1.0（104），分别拒绝 build 101、102、103 以及 0.0.1（104）。这是已编译二进制的协议和版本检查，正式安装、签发和实体资格仍待执行。[实际 worker 哈希、返回码与输出](../verification/independent-stage/r4-worker-45150b0d/worker-protocol.json)。

实体 Mac 同版 `45150b0d` 完成三轮混合选择，12 个测量输入全部双确认。单窗组三笔中位数依次为首次变化 247.156、整组可用 970.765、双确认 1043.610、事务结束 1116.659、保留任务结束 1116.617、输入排队 9.293 ms；双窗组三笔为 253.065、893.800、959.584、1021.541、1021.486、15.285 ms。六笔指定成员可用中位数 332.275 ms，双确认 396.133 ms；只有一笔观察到窗口状态变化。112 次裁剪核验均有外部高层表面完全覆盖，零个合格呈帧样本。独立三窗、完整 Space 清单、系统设置及当前桌面归还，外层原前台焦点未恢复匹配。[三类逐笔测量](../verification/independent-stage/target-mixed-45150b0d/mixed-timing.json) · [时序及收尾](../verification/independent-stage/target-mixed-45150b0d/receipt.json)。

同版 hosted 46447937201 的独立 Dock 瓦片从 1 降至 0，9 次原生接焦读数、34 次正确隐藏读数。原 worker 单次 AXRaise 归还 A1，HIDE 和 READBACK 均成功，Host 于 uptime 855.502 提交退休。858.245 的一次全目录两端候选从 20 减为 19，正式守卫按 windowRosterChanged 接管并归还。7 秒观察截止时目标已在 home，未进行受控键盘或选择恢复。最终全清单多出 Space 21，原三 worker 均有终态。外层临时普通桌面清理成功。本次 hosted 完整双窗流程仍 FAIL。[原始失败与完整清单](../verification/independent-stage/natural-sibling-46447937201/manifest.json)。

托管 46446589270 第一次没有获分 runner。第二次在两个独立、仅一扇文档窗的 B 应用会话中，外部 NSRunningApplication 的 hide 与 unhide 都返回 false，连续原生物理读取均证明应用已按序改变实际 hidden 状态。B 未被再次激活，原窗进入 hidden，非最小化，Dock 项为 0，原票双确认、三窗及目录归还。在只有 B 可见的臂，系统自然选中已验签 Finder 桌面，未投键；另有可见 A0 的臂，唯一实验键只由 A0 收到。源应用自身未执行取消隐藏。正式 Host、同应用还有已隐藏 A1 的情况和进程级异常归还仍需独立证实。[两臂原始物理证据](../verification/independent-stage/yellow-focus-46446589270/manifest.json)。

同一应用还有已持有 A1 的托管测试 46454257130 停在外部取消隐藏前。A0（53）是最后一扇可见原窗。按黄并从外部隐藏应用后，两次 AXWindows 成功返回一项，均缺少已持有的 A1（55）。A1 的原 AX receiver、窗口号、frame 和非最小化状态仍可读，原 worker 两次确认它归属 hidden Space 14，原 key/main 均为 false，HID 计数未动。该次没有记录列表中剩余项的身份。外部 unhide、op14 及投键均未执行。收尾由原应用取消隐藏，随后原三窗、Space 清单和两个夹具全部归还。此场景的立即退休仍为 UNKNOWN。[原件与哈希](../verification/independent-stage/yellow-focus-46454257130/manifest.json) · [逐次原 sibling 读数](../verification/independent-stage/yellow-focus-46454257130/observation.json)。

后继独立入口 `yellow-external-held` 会同时记录原 A0 与 A1 的 AXWindows 列表命中数、各自独立取得的完整 CG 目录以及原 A1 的直接读回。应用已确认隐藏时，只有剩余 AX 项与原 A0 完全相同且 A1 仍有独立证据，才可继续观察外部取消隐藏。进入 op14 前仍须连续两次看到完整原双窗。此入口尚待托管原始读回，正式 Host 的写入边界保持原资格要求。

快速选择原始 Host 轨迹按“下一输入已接受且前笔已出队，其保留活动仍在运行”再计算，云端 46406981053 两段重叠 99.611 / 627.363 ms，实体 `279eefe1` 两段 68.711 / 34.122 ms。`fe119bc3` 增加限于独立 hosted 夹具的接管验收：最终 C 双确认后，只让 C 的原窗进入原生全屏，再检查原 owner、worker、WAL 与三窗归还。后段实测待原始收据。

目标 Mac17,3 / 26A428 / SIP enabled，干净 Release `45150b0d`。同应用 A0（129507）按黄色后 A1（129509）自然接焦；worker 观察到已隐藏的 A0 在 clear 后夺焦，向原可见 A1 单次 AXRaise，返回 0，随后连续两次读到原 A1。Host 的 HIDE、READBACK、两次独立物理确认均在原 3 秒票内，原 owner、成员、frame 和双向 membership 正确。独立 F18 仅 A1 收 1 次，A0 和另一应用为 0，点击原 held 组后 A0 可用。用户 Dock 原设为最小化到应用图标，因此此机实测范围为应用图标模式。三个原窗和完整 Space 清单两读归还、两 worker 终结、两夹具正常退出，自建桌面已删除、原台前调度开关和当前桌面恢复。外层桌面回切后的前台焦点与开场不相等。最后单窗不在该次场景。[实体原票和归还](../verification/independent-stage/target-sibling-45150b0d/receipt.json) · [原 worker 焦点读数](../verification/independent-stage/target-sibling-45150b0d/worker-focus.json)。

实体 `76ee50b6` 混合选择发出 5 次 AXPress。跨应用双窗组首次变化 255.203 ms、整组可用 842.944 ms、双确认 908.278 ms。切到另一成员双确认 2157.386 ms；上笔事务尚在结束时切回第一成员，新输入排队 1093.780 ms，出队后原有效性检查拒绝。系统侧栏遮挡通知在拒绝之后。呈帧观察的裁剪区域未通过遮挡或尺寸检查。Host 退出返回 released=true，外部原三窗的身份、原 frame、双向 home membership 正确，但均不在屏上，原窗归还不合格。两夹具正常退出，系统原始桌面、完整目录、原前台窗口与原台前调度设置最终恢复。[实机时序与失败收据](../verification/independent-stage/target-mixed-76ee50b6/receipt.json)。`15150190` 将每笔独立混合样本等到原 job 和原保留活动都结束，保留快速输入独立路径；36 项定向 Swift 回归及 9 项时序回归通过。[Swift 原始回归](../verification/independent-stage/target-mixed-76ee50b6/settlement-tests.xml)。

原黄色目标 53 的 AX 动作表明确列出 Raise。一次 AXRaise 返回 -25204，但两次独立终态均为原窗在 home、可见、minimized=false、原 AX focus、AppKit key/main，精确 Dock 窗口项 1→0。两旁窗状态及清理正确。这次实验的动作成功条件未满足，且读出的终态会重新聚焦原窗。[原始动作与物理读回](../verification/independent-stage/yellow-focus-46430795189/manifest.json)。独立 owner 后续臂遇到恢复动画期间 Space 目录多出 17；随后目录与原值相等。原进程 2262 的 birth 保持一致，closing AX focus 返回 -25204；本次普通 HIDE、键盘和 owner 可见性写入均为 0。原窗、fixture 和 CI 桌面已归还。[被拒绝的原始开场](../verification/independent-stage/yellow-focus-46432415261/manifest.json)。

托管侧栏最新实测：`6d834ae8` 的四边均完成 0→3→8→0，右、左五模块托盘各为 2→1→1→2 行，正常控制尺寸和暂停语音保留，上下边滚动前各见两张完整卡。其原桌面、显示模式和所创建的普通桌面清理均有复核。[完整四边和桌面归还](../verification/independent-stage/sidebar-differences-6d834ae8/README.md)

`8ca1e032` 将滚轮与真实面板分派、原文件或窗口组 clip 及位移关联。五模块右边和底边全场景通过。顶边实际到达八张卡但末尾没有新的目录发布。左边有七次组内位移后下一事件未到原面板；六模块右边七次外层滚动使可见区域从 15pt 到达完整卡，第一轮组内输入未移动。原桌面与显示模式归还。仅对左边、原六模块和顶边运行 `sidebar-scroll-remainder`；该续测源码在 `3a26b18a`，构建和定向回归通过，尚待对应云端收据。实体三指与正式签名资格仍为独立门禁。[原生路由和各边收据](../verification/independent-stage/sidebar-differences-8ca1e032/README.md)

`f8107b04` 的顶边 0→3→8→0 和末卡已通过。五模块左边八张卡全部滚达；六模块右边外层从 15pt 打开至 135pt。两者在返回 0 时原预览流未取得停止确认，目录观察没有发布新快照。仅左边与六模块右边仍待该专项复验。[运行和原始回执](../verification/independent-stage/sidebar-differences-f8107b04/README.md)

`f7687457` 已验到六模块右边 8→0 和原布局恢复，外层滚动至可见 185pt。左边的另一次 8→0 在原生 start 返回 CG invalidContext、随后的 stop 返回 -3808 时保留拒绝。两个末卡操作仍有未完成项，桌面及显示模式归还。[原生错误与各边回执](../verification/independent-stage/sidebar-differences-f7687457/README.md)

`b79e3710` 六模块右边全项通过，外层打开 195pt，九次原生组内滚轮到达八张卡和末卡，随后正常归零。五模块左边首次同场景证实 2→1→2 和完整 0→3→8→0 布局恢复，八组的第六次滚轮未抵达原面板，全项连续通过仍待单左边复验。[左右两边原始回执](../verification/independent-stage/sidebar-differences-b79e3710/README.md)

`e1613173` 左侧 16 次滚轮均有原 AppKit 和面板双分派，已到 1522pt 末端。八组中有两张卡在中间位置跳变时未取得视区读数；五模块托盘、面板和显示/桌面归还通过。[逐次滚轮与清理原件](../verification/independent-stage/sidebar-differences-e1613173/README.md)

`81c4a5ca` 托管左边全项通过。42 次带原始双分派记录的滚轮使八张真实卡全部可达，原视区 0→1522→0，组数 0→3→8→0 对应文件托盘 2→1→1→2 行。显示模式、临时桌面及指针均归还。[左侧往返与全部原始收据](../verification/independent-stage/sidebar-differences-81c4a5ca/README.md)

侧栏 `641873db` 的两轴运行完成 Quick Notes 23 项并验证可操作的暂停语音／复制控件。布局观察寻找不存在的 tray-content AX 节点，在 0 组时停止。实际文件控件的可访问性父链可分辨模块内滚动区与宿主滚动区。[原始 JSON 与日志](../verification/independent-stage/sidebar-differences-641873db/raw-receipts.zip) · [控件父链](../verification/independent-stage/sidebar-differences-641873db/control-ancestry.json)。实体手势的只读观察器已接入原 fixture，真手指输入仍待执行。

工程发行预设 `a826df52` 已顺延至 0.1.0（103）。已公开的 101 可直接升级。对 0.0.1（102），打包工具可以从同一团队已签名、公证装订的前版 Host 封存两模块 catalog，核对源、原安装收据、包签名及资源后升级已安装的 Riftlet。单测覆盖缺少封存目录时保留原包；两版本的实际资料升级仍需相应正式成品。模块与场景配置 32 项通过；Python 的 R4、首发、appcast、更新运行时回归分别 7／12／9／7 项通过。[定向原始回归](../verification/independent-stage/r4-103-upgrade-a826df52/module-tests.xml)。

实体 `694737db` 再测时，初始选择、跨应用合组、下一笔单窗组输入已发出，单窗组未通过。当前原窗口 129211 的唯一 AXRaise 用时 182.023 ms，返回 -25204；随后确有真实可见焦点，但另外两窗仍在屏上。原三窗在 Host 和外部控制器均双读归还，原 fixture、Space、前台与设置清理通过。呈帧观察器在两秒内读到原面板 36 次，三种裁剪各次均未证实无遮挡；没有呈帧样本。[精确时序和归还](../verification/independent-stage/target-mixed-694737db/receipt.json)。

侧栏 `85d81748` 两轴已直接读取实际模块内 NSClipView。顶边已从 0→3→8，8 组时以滚轮到达溢出项，露出两张完整卡；返回 0 时桌面读到 0 而侧栏计数未知。右边初始托盘已经单行且 Spaces 内窗在宿主视口外，只取得部分样本。托管临时桌面切回后，删除前的空桌面检查未通过。总体仍为 FAIL。[两轴与清理原始收据](../verification/independent-stage/sidebar-differences-85d81748/raw-receipts.zip)。

云端 `bea77274` 两个全新会话给出了不同边界。第一臂两次读到同一个 Dock mini 项，均广告 AXPress，但 AXLinkedUIElements 返回 -25205、AXWindow 返回 -25212，AXTopLevelUIElement 返回 Dock 自身层级，零次动作，原窗与桌面归还。第二臂从普通可见键窗开始，黄色与 AX clear 都未执行。一次普通 HIDE 后，独立 F18 只送到隐藏原窗 113；这也复现了移走普通键窗时键盘仍跟随。封存该次输入后，只有原 fixture 对自己的确切 NSWindow 执行一次 setIsVisible:NO。十个随后样本均见原前台 PID/birth、明确 AX noValue、AppKit key/main=false、非最小化、CG 原 frame 与双向 hidden membership 保留；但原 AX receiver 的 minimized/位置/大小返回 -25202，窗口号返回 -25201。归还原 NSWindow 的请求有应答，原 worker 未能确认原窗返回，因此原窗 cleanup 为失败；两个夹具退出、外层 CI 桌面恢复。两个操作不能用于退休提交。[Dock、首枚 F18 封存、Cocoa 后读及归还原始证据](../verification/independent-stage/yellow-focus-46435965261/manifest.json)。

正式 103 首次资格入口 `10e0be01` 接通既有受审夹具。一次独立签名挑战绑定原 Host PID/birth/CDHash、原模块 worker 摘要、资料目录设备号/inode、双夹具签名和 nonce。只允许单个原窗按顺序隐藏、双读、归还和 worker 终态验证；常规 Spaces 启动仍由正式资格记录控制。完整 Host 配置 42 项、Python 26 项定向回归通过。正式成品写入尚未执行。

修复 `95f6db46` 在原事务静止、相同前台应用有两扇已确认成员且屏幕只有原允许的可用区扩张时，在通知这一轮各读一次原接收器。原选中窗须已最小化且不在屏上，另一个原窗须仍可见并确实接到原生 AX focus。只在这时提交给原有两次完整物理读回；两个样本都必须是同一 sibling，原 WAL、health 和 HIDE 后双读继续生效。29 项／3 suites 定向回归通过，含第二次失焦与其他 owner 拒绝。云端 run 46440946756 随后测到了这一分支。

`6df2a1a1` 的目标机混合选择 Release 先后两次止于准备期。第二次静默 6.188 秒后，系统 add 之前收到一次真实滚轮输入，issued=false。没有创建 Space 或发出产品输入；原桌面、全部 Space、设置与原前台焦点均读回相同。[两次原始准备与归还摘要](../verification/independent-stage/target-mixed-6df2a1a1/receipt.json)。PR #35 在 `6a445b73` 的实际 Info.plist 已将 0.0.1 改为 103；R4 的旧 103 预设不能作为正式候选冻结。

同应用原双窗的焦点交接已接入 Host 和 worker（`da4fc85c` / `8525f7a0`）。原票携带原生自然接焦成员的登记身份、frame 和原输入计数。只有已移入 hidden 的原窗在 clear 后确实夺回本应用焦点、另一原窗仍可见且所有权、输入和原期限均有效时，才对那个原接焦成员发一次 AXRaise。随后仍需两次完整物理确认。Swift 30 项／3 suites、Rust 黄色 9 项和 runtime 15 项及两个 Release worker 的协议自测通过。真实 Host 的这条修复路径待本版复测。

首次真宿主同应用双窗黄色测试，源码 `a826df52`。原生按黄后 66 个配对读数中有 62 个同时证实 A0 最小化、原 Dock 项存在、A1 自然得到 AX focus 与 AppKit key/main。Host 在收到屏幕参数通知时发现唯一显示器的 usable height 679→680 pt，其余几何、缩放、方向、Space 模式和标识相同。此时 pending 为 0，原观察器随接管被卸载。op14 未执行；三个原窗、worker、fixture 与桌面完成归还。该次证明同应用可自然接焦，R4 退休仍失败。[原始 12 份收据与轨迹](../verification/independent-stage/natural-sibling-46434855923/manifest.json)。

在 `95f6db46` 的真宿主中，A0（52）按黄后有 5 次实读证明 A1（54）自然得到焦点。屏幕通知上的原窗检查成功。Core 完成双读并且只派发了一次 op14。AX clear 后，A0 位于 hidden 19、已非最小化、Dock 项为零，却重新获得原应用的 AX focus 和 AppKit key/main。worker 因 `minimized-focus-after-clear`、status 2/detail 231 拒绝。最终独立读数中，三扇原窗的原身份、原 frame、可见性及双向 home 全部正确，最后一次全 Space 清单相等检查为 false，该项返回 UNKNOWN。两 worker 均有 closed＋pendingDrained＋owned 0，两个夹具正常退出，外层临时桌面 12 已清理；运行未记录导致全清单不符的具体差集。[原 Host、worker、外部归还和桌面收据](../verification/independent-stage/natural-sibling-46440946756/manifest.json)。

B 为唯一原窗的应用级对照，源码 `b39a0a8e`。外部 hide 返回 false，连续观察到 B 实际 hidden，系统自然选择了 PID 364。原应用 unhideWithoutActivation 后仍保持后台，原窗口仍按黄色状态最小化且有 Dock 项。新前台 AX 对象的窗口号返回 -25201。本次未发新的 op14 或按键，三扇原窗、Space 与两个夹具均归还。[应用前后台变更与原窗读回](../verification/independent-stage/yellow-focus-46441528459/manifest.json)。

运行 46443752319 将应用级不激活取消隐藏做了两种独立对照。仅原应用有可见窗时，系统自然交接到 Apple 签名 Finder 的桌面 AXScrollArea；另有预先可见的受控 A0 时，系统自然交给 A0 的 AXStandardWindow。两个前台都通过既有原生身份读取。此前负对照已使同一 handle 进入未决状态，新 op14 返回 UNSUPPORTED、未进入后端。两种配置的有效键盘/退休结果均未取得。后继实验使用全新健康会话，从原状态读取两次无接收者，仅在自然交接后发出一笔 op14。

新鲜健康会话 `20b665cf` 的两个独立臂均完成单一原票 op14、READBACK、期限内双物理确认及三窗归还。在先前仅原 B 可见的臂，B 实际最小化后通过 B 自身 AppKit 隐藏，再取消隐藏且不激活；系统自然选择已验签 Finder 的桌面对象。B55 已非最小化、无 Dock 窗口项、hidden 17、原 AX/frame 保留。未对 Finder 发键，键盘路由 UNKNOWN。另有可见受控 A0 的臂，系统自然选择 A0（110），B115 进入 hidden 23。原票结束后唯一 F18 只抵达 A0。两个夹具、完整 Space 清单和临时桌面均归还。该 API 是原应用内的对照，当前机器证据为 hosted 26A434 / SIP off，原产品的第三方应用行为与目标机资格仍待实测。[双臂原始收据](../verification/independent-stage/yellow-focus-46444921525/manifest.json)。

R4 已在 `9caedb93` 统一使用工程预设 0.1.0（104）。实读冻结清单为 main 已发 101、PR #35（`0719d74a`）待发 103。正式工具封存来源 SHA、清单哈希与最高 build，在 GO 和 appcast 再读；前序模块路径按已签名并装订的实际成品核验。Swift 27 项、Python 37 项定向回归通过。104 尚未正式签发。[只读发行清单](../verification/independent-stage/r4-104-release-tracks/readback.json)。

连续成员选择修复 `ccd678cf` 只允许接续已封印焦点并清除 verifiedActive 标记的旧任务。相同会话、所有者、请求 UUID、成员和布局是必要条件。专项 7 项通过，覆盖真实 Core 目录和 WAL；既有 33 项亦通过。实体前次缺少目录字段差分记录，不能归为已验证的唯一原因。

接续时 GitHub PR #16 仍为 `98aaa6c9`，main 为 `b17c1fd2`，首发草稿 PR #27 为 `9dc2636c`。已在原隔离树快进本地同名分支。首次诊断只取最后一扇可见原窗口的黄色最小化，使用独立 engine 和两个一次性应用。只读观察及后续键盘实验的结论以各次实测收据为准。原正式 Host 对隐藏焦点的拒绝继续有效。

目标 Mac 确认 Mac17,3 / 26A428 / SIP enabled，两个非镜像当前普通桌面分别在 DELL S2725QS 与 MB16NCG。通过已深验签的 f722 workspace 候选 Host 本身测得辅助功能和屏幕录制可用。所测 Host CDHash 为 `67ec0cd2679109f79ca0405c9717d440eeaae475`。运行时的 PID 范围验收副本单独签名，权限仍须由实际进程读取。单屏条件及真三指输入仍待实体取证。

第一轮[黄色专项 run 46405376149](https://github.com/haohongfei2001-png/nearpane/actions/runs/46405376149)（`be6ba971`）在最后可见原窗 53 发出 op14。原生完成阶段五次 AXMinimized 读取返回 -25204，1 秒子预算结束时没有完整样本，返回 UNKNOWN/detail 230，未进入 post-HIDE 分类或键盘实验。原三窗、Space 清单、两个 fixture 和 CI 桌面完成归还。该次不能判断 f722 已成功 HIDE 后的焦点去向。[原始收据和逐文件摘要](../verification/independent-stage/yellow-focus-46405376149/manifest.json)。

第二轮[专项 run 46406584892](https://github.com/haohongfei2001-png/nearpane/actions/runs/46406584892)（`2eb572a6`）在同一原票内取得成功 HIDE 和 READBACK。32 个完整的期限内样本中，原前台、原 AX 对象、hidden membership、原 frame、应用 active、窗口 key/main 和文本输入 first responder 均保留。最后一次期限内样本距截止约 80.60 ms，另一次完成时已越界 0.15 ms。原探针的取样阈值使独立按键试验未开始，故这一轮仍未证明输入接收端。窗口、Space 和 fixture 全部归还。[原始时序](../verification/independent-stage/yellow-focus-46406584892/manifest.json)。

实体 Mac 断开副屏后实测只剩一个普通 current。台前调度开启时独立控制器在窗口写入前拒绝，正式 Host 无选择输入。临时关闭并回读后，f722 独立引擎 `FOREIGN_ENGINE_PASS`（含黄色按钮）；正式 Host 的第一次 AXPress 已受理，但在启动 worker 前拒绝 profile：Foundation 将验收用 `/private/tmp/…` 规范为 `/tmp/…`。71 轮未见切换，原三窗已双确认归还，14 个原 Space 与原台前调度开关已恢复。无可报告的成功选择耗时。此项归因与云端黄色焦点不同。

**已裁决隐藏焦点属于真实输入目标。** [run 46407897416](https://github.com/haohongfei2001-png/nearpane/actions/runs/46407897416) 在原票截止后重新确认独立实验所需身份、前台和 membership。原隐藏窗口 50 收到一次带标记的 F18；其后至正对照之前各窗口和应用计数稳定；SHOW 归还后的同一窗口又收到一次正对照。两次都是一次应用派发、一次同窗收件，未记录正文。该次诊断与清理成功，正式产品仍须修复 clear-min 焦点交接。[原始收据](../verification/independent-stage/yellow-focus-46407897416/manifest.json)。

**实体 f722 Release 受控测量已完成。** 目标 Mac 单屏，独立准备并两次普查确认空普通桌面后，10/10 次切组取得双物理确认。9 次暖切换的中位数为首次窗口变化 247.298 ms、整组可用 651.656 ms、双物理确认 713.571 ms、事务结束 768.420 ms、保留任务结束 768.381 ms、下一输入接受到出队 15.135 ms。5 个能关联真实虚线呈帧的暖样本上界中位数为 31.879 ms，其余反馈无读数。三个窗口双重归还，两个夹具自行退出，原桌面和全部 Space ID 恢复，原生台前调度恢复开启；独立清理账本的前台焦点匹配为 false。该运行验证顺序选择，快速输入另测。[实体逐样本、帧时序和原始数据摘要](../verification/independent-stage/target-f722-switching/receipt.json)。

[run 46408827382](https://github.com/haohongfei2001-png/nearpane/actions/runs/46408827382) 在隐藏目标实际收键后，仅向同一原窗口尝试交还主窗口状态。AX 报 AXMain 可写，写 false 返回 -25201，随后 AXMain 仍为 true，仍聚焦原窗口。SHOW、正对照和独立清理完成。[原始记录](../verification/independent-stage/yellow-focus-46408827382/manifest.json)。

[快速连续输入 run 46406981053](https://github.com/haohongfei2001-png/nearpane/actions/runs/46406981053) 在 hosted Release 实际按下三个侧栏目标。前两次请求被后继取代，最终 C 连续两次确认准确成员和焦点；旧任务完成时仍保留 C 的 pending，最终归还与清理通过。[原始结果及队列时序](../verification/independent-stage/rapid-selection-46406981053/manifest.json)。

首发 #27 已合并，0.0.0（101）已公开。原 PR 增量合入首发后的 main `abd5668f`，合并点为 `5e1b59cc`。完整宿主配置定向回归首轮 132/136，原二进制在常规系统权限下复检 47/47，其中含先前失败的 4 项。两批去重共 175 项、21 suites 最终通过。[合并回归及原始测试结果摘要](../verification/independent-stage/main-abd5668f-integration/verification.json)。

[run 46411329539](https://github.com/haohongfei2001-png/nearpane/actions/runs/46411329539) 在隐藏窗确实收到 F18 后，单次对原应用写 AXFrontmost=false 返回 -25201。归还原窗后，另起一次原生黄色最小化，在原 AXFocusedWindow 明确 noValue 时写同一属性也返回 -25201。两次均读出 settable=true、原应用仍在前台。未指定其他前台，写后没有发送键盘事件；原三窗及 Space 清理完成。[两阶段逐样本收据](../verification/independent-stage/yellow-focus-46411329539/manifest.json)。

**黄色安全防护已在原生专项实际命中。** [run 46413437203](https://github.com/haohongfei2001-png/nearpane/actions/runs/46413437203) 的 `066f0df1` 系列在原应用前台、最后原窗已最小化且无新焦点时返回 UNKNOWN/detail 231。原窗两次在原 home，frame、双向 membership、minimized、原身份、key/main=false 全部读回，11 个 Space 前后一致，原 2 个其他窗的既有 ownership 保留。没有发 clear-min。独立收尾归还三窗、两个应用与 CI 桌面。这里实测的是保护性拒绝，原“立即退休再恢复”仍未合格。[原始收据](../verification/independent-stage/yellow-focus-46413437203/manifest.json)。

Swift 在 WAL 前与派发前识别原前台有证 noValue；worker 在取 slot 前保留真实 AX 接收者，在 move 前及 clear-min 原生写前再次验证，并在两次完整完成观察中确认原接收者。待证焦点、写前拒绝和成功退休有独立收据。精确候选已覆盖原生 Spaces 85 项；合并后的 `066f0df1` 在完整宿主配置下 54 项/4 suites 通过。[定向回归](../verification/independent-stage/r4-guard-and-release-integration/manifest.json)。

实体快速输入使用含 rapid 专项的 `279eefe1` Release。原现场已转入全屏 Space；重取基线后，独立系统 add 派发前发现真实 HID 改变。未创建桌面，三个输入和验收 Host 都未启动；原 current、前台焦点、Space inventory、原生台前调度状态全部回读恢复。该项现场未执行。[实体前置与清理](../verification/independent-stage/target-rapid-279eefe1/manifest.json)。

后续发行工具预设为 0.1.0（102）。Spaces 通过独立签名模块分发可删除的 worker，宿主核验实际安装模块的 ABI、SHA 和签名。已有模块迁移、私有管道父子关联、原 profile 旧账本兼容及删除前归还进入原 PR。正式 pin 在签名前绑定独立 P-256 公钥和 evidence UUID；完整实体资格只可在对同一最终 Host 和 worker 实测后签发。未创建 102 正式成品、tag、Release 或 appcast。[工程预设及门禁](../../docs/release/0.1.0/ENGINEERING.md)。

**所有者裁决（11 月 30 日）。** 黄色按钮必须一次操作立即将原窗口交给 Nearpane 的组缩略图。即使是前台应用最后可见原窗，也不能把 Dock 项保留到下一次操作作为正式行为。保护性拒绝只防止隐藏目标收键。先在当前 macOS 对照原生台前调度的同应用多窗与最后一窗，再以实测选择转换或交接方法。不激活无关应用，不更改 Dock 全局设置。两次 setter 拒绝仅排除了已实测的调用，不能据此宣称系统无法实现。

实体 f722 的 9 次暖单窗切换中，最近秩 p95 与最大值一致。反馈实际呈帧上界（5 个有读数）37.651 ms、首次窗变化 295.846 ms、整组可用 704.934 ms、完整确认 767.984 ms、事务结束 830.998 ms、保留任务结束 830.956 ms、实际排队 21.752 ms。首次冷切换整组可用 1076.177 ms，未取得可关联反馈帧；这批没有双窗或多窗组性能样本。[完整分布与缺测数](../verification/independent-stage/target-f722-switching/receipt.json)。

**原生台前调度实体对照已完成。** Mac17,3 / 26A428 上以应用自己的标准黄色按钮执行，保留用户原 Dock 配置。最后一扇正常窗口收起，无论另一应用的组是否已在条内，原应用 PID/birth 仍在前台，AXFocusedWindow 明确 noValue（-25212），原窗 key/main=false。两个同应用正常窗口相隔 80 pt 时，目标收起后，唯一剩余兄弟取得 AX 焦点和 key/main，三个连续样本一致。三个场景中原目标 AX/AppKit minimized=false，窗口进入 WindowManager 原生条，Dock 完整清单没有独立 fixture mini（本机原设置为最小化到应用图标）。原生条的 AXPress 返回 0 后未发生选择；双重核对命中接收者后点击原条项，目标两次重回可用状态，第二次 CG frame 精确复原。实体脚本归还原窗、临时桌面、焦点与设置。该次没有键盘与三指输入。[三态逐笔收据](../verification/independent-stage/target-native-stage-yellow/receipt-run-5nx_8e_y.json) · [非重叠双窗补证](../verification/independent-stage/target-native-stage-yellow/receipt-run-w7nxlrqg.json)。

[可见接收者正对照 run 46415360060](https://github.com/haohongfei2001-png/nearpane/actions/runs/46415360060) 在独立夹具中先选择已知可见的 B 组，再发新票退休原窗 51。一次 op14 成功，两次完整观察及 READBACK 均合格；独立 F18 只有可见 B 窗 54 收到一次。与原生最后一窗实验对照，这个受控样本证明已有真实接收者时可安全完成转换，尚未证明原前台无焦点时可即时转换。[原始记录](../verification/independent-stage/yellow-focus-46415360060/manifest.json)。

0.1.0（102）在干净的原分支 `282d4300` 完成正式预设工程构建。固定 SwiftPM 清单沿用原 Yams revision，R4 Release 强制按锁定清单解析。已生成 Host ZIP、DMG 和三个模块 ZIP。只读挂载 DMG 后，应用内 140 个文件或符号链接逐项相同，深度签名校验通过；重新验证实际 helpers、Spaces ABI 1 与 worker SHA、模块目录、安装说明、原更新公钥和正式 feed，镜像已卸载。签名类别为 ad hoc，公证、Gatekeeper 和成品实体资格未执行；公开发布维持 HOLD。[安装映像回读及五项 SHA](../verification/independent-stage/r4-102-engineering-282d4300/mounted-readback.json) · [工程打包报告](../verification/independent-stage/r4-102-engineering-282d4300/package-verification.json)。

资格 sidecar 合入后的 `9b726603` 完整宿主配置定向运行 55 项，沙箱中 1 项读 boot ID 失败；同一测试二进制在常规系统权限复测 worker 生命周期 4/4 通过。[两次原始 xUnit](../verification/independent-stage/r4-qualified-module-9b726603/manifest.json)。

生命周期验收现在将常规产品、仅终止原 Host 子进程、原 worker 归还和同资料重启串在一起；到达、关闭及原 fixture 应用退出继续由同一重启 Host 测量。完整产品、原窗口双读与清理仍是运行前置。独立分组测量另用三个原窗测跨应用双窗组、单窗组与各指定成员，程序接线合并后 61 项 runner 回归通过。实际性能与实际生命周期按每次原始运行另记。

同版 `279eefe1` Release 在实体 Mac 完成另一轮快速选择。三次点击相隔 155.240 / 155.128 ms，三次实际排队 1.665 / 68.794 / 34.204 ms；A/B 完结时仍保留新请求，最终 C 的原成员和焦点双确认。C 的首次变化 732.892 ms、整组可用 924.625 ms、双确认 995.236 ms、保留任务结束 1038.881 ms、事务结束 1038.918 ms；本次无可归属的呈帧读数。三窗双归还、两 fixture 退出 0、原完整 Space 目录及台前调度开关恢复，外部控制台原前台 PID 和 AX 窗口与结尾读数不匹配。前一次未派发的 HID 阻断记录仍保留。[实体快速选择证据](../verification/independent-stage/target-rapid-279eefe1/completed/manifest.json)。

**原应用窗口可见性与转换次序已分别实测。** 云端原 owner 对已最小化的唯一窗口执行公开 Cocoa 单窗 `setIsVisible:NO`，两次读回原窗仍在 home、minimized=true、单独 Dock 项为 1。随后唯一一次在同一 AX 对象上清 min，首次完整 AX 读取遇到 -25204；下一次已读到原窗 52 在 home、可见、key/main、原 AX 聚焦，Dock 项为 0。原 PID 1964/birth 和返回码已保留，原窗口与 Space 均归还。此次终态缺少第二次完整成功证明。[run 46425887750 原始读回](../verification/independent-stage/yellow-focus-46425887750/manifest.json)。

通用外部写序的首次实验在 home 清 min 后因前台/目录组合守卫停止，普通 HIDE 与按键均未执行，原三窗/目录归还。[run 46426974870](../verification/independent-stage/yellow-focus-46426974870/manifest.json)。增加只读分项记录后的同一实验成功观测到原窗短暂重现，随后普通 HIDE/READBACK 到原组已持有的隐藏 Space，23 个原期限内完整样本保留原窗焦点。原期限后原隐藏窗 52 实收唯一 F18；三窗、两个 fixture 及自建 Space 已归还。CI 外层因 Objective-C 将键盘验证布尔返回成 JSON 整数 1 而终态 INCOMPLETE，已更正产生类型，并用相同原始数据回放、核实唯一接收窗和应用收件数。无产品资格。[run 46427759568](../verification/independent-stage/yellow-focus-46427759568/manifest.json)。

Release 云端混合测量 `5ebe6fea` 三轮、12 个测量输入全部双确认。双窗组的首次变化、整组可用、完整物理确认中位数分别为 355.24 / 1328.12 / 1420.71 ms；单窗组分别为 405.85 / 1524.72 / 1603.74 ms。6 次精确成员选择的可用与确认中位数为 608.30 / 699.63 ms，没有成员关系变化，其首次窗口变化无值。12 次均无可归属的呈帧。独立控制器三窗、全 Space 目录、fixture 和临时桌面归还已核对。[逐样本和指标分布](../verification/independent-stage/mixed-selection-46424396685/manifest.json)。

目标 Mac 用干净 `de444d63` Release 完成实际单窗选择、跨应用合组与首个测量单窗，再向双窗组发送实际输入。此前后台目录的一次两端普查从 86 个合格窗口降为 0，40 个 owner 中 29 个无法读取，触发正式系统接管；紧邻下一次读取一端 40/40 owner 不可读，另一端又读回 86 个窗口。三窗/原 frame 双确认归还、临时桌面与原台前调度设置恢复，两 fixture 退出；外部前台焦点未恢复匹配。本次双窗性能未通过。[失败时序、原始摘要与现场收尾](../verification/independent-stage/target-mixed-de444d63/receipt.json)。

macOS 26 发布工具链的两次既有 1434 项构建均有 40 个断言问题。布局用例按现行离散尺寸和任务面板状态校正，身份拒绝用例改为明确类型的数据，排除 Swift Testing 对嵌套上下文构造的宏展开差异。4 个受影响 suite 在两套工具链各 45/45，未重复大矩阵。[macOS 26 xUnit](../verification/independent-stage/source-compatibility-62f5b961/macos-26.xml) · [目标 Mac xUnit](../verification/independent-stage/source-compatibility-62f5b961/target.xml)。

工程包 `282d4300` 后续无窗启动还实际遇到 ad hoc Host 和 Sparkle 的 Team ID 库验证拒绝，dyld 退出 134。对应 staging 在创建 profile 前拒绝。R4 Developer ID 预设的验包与首次资格准备现要求同一成品 Host 实际无窗启动并完成 ABI 自检。签后准备可验证真实安装的 Spaces 模块和原 worker 字节，现场写入仍需真实资格链。[工程成品启动读证](../verification/independent-stage/r4-102-engineering-282d4300/first-qualification-summary.json)。

## 1. 范围与基线

- 原 PR：https://github.com/haohongfei2001-png/nearpane/pull/16
- 唯一开发分支：`pro/independent-stage-engine-20261126`。
- 本轮起点：`0c4ec763e1d537075d372c6035814865dcc5f12e`，原 PR OPEN/DRAFT。
- 本轮吸收的统一宿主主线：`b17c1fd27de0cecf340ce79f0a51baa565dacffd`。
- main 已通过增量合并进入原开发分支；保留统一主窗口、模块、V2.2 侧栏和当前产品宪章。
- 最终已验证源码候选：`f722655d08c3a3710e122a76267f0a4a1bbdd3a4`。最后生产调度修复为 `98f2bce1`，横向正式卡片容器修复为 `31cae367`。其后的提交仅保存资料、证据及分析脚本，没有未经验证的新产品代码。
- `b17c1fd2` 已是开发分支祖先，统一宿主集成不再停留于隔离冲突草稿；现有修改全部进入原 PR，不存在等 Codex 回填的生产源码补丁。`test/r4-control-20261130` 只用于测量，不能当作开发或集成分支。
- 历史隔离树 `/tmp/nearpane-pr16-20261129-e070` 仍保留原0c4及当时8文件未提交草稿，未破坏用户现场；本轮已审核并吸收有效部分，不要把该旧补丁再次原样叠加。本轮接续使用 `/tmp/nearpane-pr16-final-20261130`，不存在待回填的本轮生产源码改动。
- 提交交付说明自身的 SHA 无法自引用：接续时以 GitHub PR HEAD 和 `git rev-parse HEAD` 核对最后资料提交；产品与测试基线以上述确切 SHA 为准。
- PR #27 的 `release/0.0.0-public-20261129`、0.0.0（101）候选、签名、公证、官网及更新源独立；本轮不更新这些入口。
- 开发状态、源码回归、原生运行和正式发行资格分别记录；当前整体 R4 资格仍为 FAIL。

## 2. 已固定的技术决策

继续使用独立 hidden-Space 引擎。普通窗口的原 AX receiver、进程 birth、CG window ID、生命周期、双向 Space membership 和 scope/owner 共同约束写权限。Swift coordinator 组织选择及 WAL；Rust/C worker 保持实际隐藏/恢复和租约；原 Guardian/异常归还机制不被显示反馈替代。不得重新研究或复活 Corner 停放、壁纸遮罩、Native/Virtual 双引擎、原生与 Nearpane 双缩略栏路线。系统三指手势继续原生处理。

### 性能关键路径

本轮受控 trace 证实目录重读占有实质成本，并实测减少了工作量。完整候选的耗时改善不能全部归因于某一项优化。不能将日志开销、UI 发布耗时、外部双确认和全部事务耗时混为一谈。

已实现 warm activation 重排：已成功启动的同一 Spaces owner 在初始完整观察之前执行新的 native HEALTH，然后只取一次新的完整 witness。只在同一 scope/nativeID/generation 的单次 receipt 被同步消费时，省去重复的启动后 witness。初次启动、恢复、换 scope、失效 owner 保留原路径；每个写入的原生前置检查和物理确认保持。任何另一次读取的开始或结束、冻结、权限和输入失效均作废 receipt。

已实现相邻 post-write witness 的目录边界共享：`D1-P1-D2 / D2-P2-D3` 替代 `D1-P1-D2 / D3-P2-D4`。只在正常 HIDE/SHOW 已成功写入、原 metadata scope、原 producer/epoch/reservation、完整目录、精确 owner/receiver/lifetime/claim/lease/输入/拓扑均一致，且原生目录完成不超过 100ms 时一次性消费。每个 P 仍重新读取原 AX receiver 的物理状态、焦点、成员关系并取新的 closing directory。所有 writer 在原生准备前撤销边界；并发、取消、失败、特殊读取、最小化、恢复和 scope 结束均不复用。它不缓存物理确认，也不延长授权寿命。

六阶段测量复用现有外部物理轮询和导航事件，不新增 OS 查询或等待。`selection-timing.json` 分开记录请求接受、首次观测变化、目标组可用、双物理确认、任务及 retained activity 结束、队列等待。`feedbackPresented` 没有 compositor 证据时必须是 null；请求被模型接受不等于画面呈帧。首个物理观测是时间上界，不宣称捕捉到实际动画首帧。事务任务结束也不代替全局 WAL/Guardian 清理证明。

关键位置：

- `Sources/NearpaneCore/StageWindowEngine.swift`：warm preparation、原生命令、单次授权、最小化退休 scope。
- `Sources/NearpaneCore/StageGroupCoordinator.swift`：选择事务、持久化、最小化恢复、完整确认。
- `Sources/NearpaneUI/StageWindowEngineWitness.swift`：目录、原接收方物理证明和完整窗口组状态。
- `Sources/NearpaneUI/CurrentDesktopWindows.swift`：管理观察与显示发布隔离、metadata scope。
- `Sources/NearpaneUI/NativeSidebarNavigation.swift`：连续选择、队列和任务收尾。
- `Sources/NearpaneWindowEngine/LinkedSpacesEngineTransport.swift`：在原 native submit 之前捕获最小化 ticket 期限。
- `Sources/NearpaneOrdinaryWindowController/StageWindowPhysicalReader.swift`：原进程/receiver、CG/AX、全局真实前台焦点和最小化归还。
- `Sources/NearpaneUI/SpacePreviewStyle.swift`、`DesktopSurface.swift`：正式卡片容器、横向自然宽、真实成员投影。
- `Sources/NearpaneCore/SidebarUsageState.swift`：基于实际当前使用状态的分配优先级。
- `Sources/NearpaneUI/IndependentStageAcceptance.swift`：六阶段产品事件和精确成员入口；`Sources/NearpaneHost/IndependentStageAcceptance.swift` 为 Host 桥接，`scripts/acceptance/independent-stage/selection_timing.py` 生成分段报告。

### 最小化和工作区

`d9031822` 已证明 clear-min 原生动画会让 usable height 679→680→679，而物理显示器、缩放、旋转和 Space 模式不变。本轮只给已确认的原最小化退休事务保留精确的“原工作区返回”，不增加通用 epsilon 容差。

暂缓通知本身不提升权限。原对象、owner、命令与 metadata scope 均须有效；原内部 post-HIDE 与后一次完整样本须证明相同隐藏结果、旁观窗口、焦点、层级和工作区；native HEALTH、WAL 与所有组绝对布局持久化完成后，才同步提升拓扑。未证明的返回在 scope 结束时交还原系统接管路径。继续抖动或真实物理拓扑改变仍拒绝。

已恢复并审核上一轮未提交的有效修改：末 HIDE final-read 前绑定原最小化观察，避免 screen 通知先于 AX 通知导致无条件撤权；CG 描述缺失的最小化原窗口归还仍要求真实 AXMini、原身份和完整双向 membership，不以 nil 当成功。

复核补齐了已确认 AX notice 没有可见 baseline 的正常退休：仅在完整显示器拓扑与 separateSpaces 完全不变时允许，整次退休保持该限制，不能申请 usable-area 反转权限。仍要求新完整 minimized 样本、两次 post-HIDE 确认、native HEALTH、WAL 和布局提交。

新原生首因收敛后，`98f2bce1` 为原 retirement HIDE 增加了最多一次完整只读重采样：只有 HIDE/READBACK 已成功、原事件/owner/metadata/baseline sequence/window/lifetime/member/frame 全一致，而第一次分类仅因目标仍 onscreen 或全局焦点仍是自身尚未收敛时才进入。失败样本不计入两次成功确认；通用 incomplete、身份、权限、所有权、布局及其他窗口异常不重试。期限沿用原 HIDE_MINIMIZED ticket 的 3000ms，Swift 在原 submit 之前保守捕获起点，读前读后均检查原 current 与期限，不能续期。没有 sleep、新写入或删除最终 global visible-focus 守卫。`850db1e2` 仅把该次已读事实加入原 rejection，方便一次重读后仍失败时直接定位；此修复已在实体 Mac 的 307 项完整配置定向回归中通过；原生效果按第 4 节最终 full 结果判定。

### 产品集成

工作组卡片保留真实成员几何和原图比例，命中区/拖拽/AX 使用可见裁剪范围。立即的中性虚线反馈只表示请求已提交；原确认实线仍代表经过物理验证的活动组。反馈以请求 UUID 绑定，旧任务完成不能清除新请求。

按现行视觉权威接入真实使用状态：当前语音会话和编辑保持最高优先级，历史文字本身不永久占用；截图或文件托盘有内容时受保护；笔记明确结束、删除当前记录或收起最后任务面板时只在真正空闲后让位。先收纳空闲模块，再减少可见 Spaces 数并滚动；托盘只做整行/列离散收纳，正常按钮、字体、单元尺寸和窗口比例不缩放。保留成熟歌词 192/104pt 及显式待办展开语义。

Mac CLT 6.4 未提供 SwiftUIMacros 插件，统一宿主新增视图已统一采用既有公开 `State<T>` 属性包装器别名；这是等价编译兼容修复，没有变更第三方 pin 或视图行为。

最终生产路径复核还修复了横向 `DesktopSurface.windowList` 将多张可见组错误限制为单卡宽的问题。共用 `SpacePreviewCardStrip` 后，横向按完整 HStack 自然宽进入外部滚动，纵向继续固定单卡宽；新增测试直接挂载该生产容器并附加 held 卡，检查四边 1/2/3 个可见组的真实 fitting size。

## 3. 已有真实性能证据

原生 run https://github.com/haohongfei2001-png/nearpane/actions/runs/46307261266 已完成；此前 PR 中“尚无代码提速结果”的说法已过时。

原始与可重放资料：[`cloud-0c4ec763`](../verification/independent-stage/cloud-0c4ec763/README.md)。

| 指标 | d9031822 | 0c4ec763 |
| --- | ---: | ---: |
| 暖切换：外部按下至双物理确认，中位数 | 1691.058 ms | 1305.763 ms |
| 暖切换 p95/最大值 | 2070.714 ms | 2801.650 ms |
| 冷切换双确认中位数 | 2576.041 ms | 2250.381 ms |

ABBA 四轮各 10/10；每版本暖样本 18、冷样本 2；全部严格清理通过。中位数下降 22.784%，尾部变差。此为原 `0c4ec763` 的受控改善，不是本轮新增代码的测量结果。VirtualMac2,1 / macOS 26A434 / SIP disabled 的结果不能代替实体 Mac 资格。

同次暖切换常见 13 witness / 26 目录 / 39 逐窗物理读取。candidate witness 累计中位数 969ms，其中 opening+closing directory 约 651ms；这些相加只在相同范围适用，permit、native 与总阶段有嵌套，不重复计入。原生 session query 本身只有几毫秒；主要时间不能再归因于日志或 session 查询 CPU。

六阶段报告须分别保存：输入到即时反馈、首次观察到真实变化、完整目标组可用、双物理确认、任务及 retained-tail 全收尾、下一输入的排队时间。没有屏幕呈帧或更早物理观测时记为未知，不把较晚的确认时间称为首帧。

### 本轮新代码的受控结果

[ABBA run 46390436701](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390436701) 已成功。A 为 `37efb713`（原 0c4 加相同测量/精确成员入口），B 为 `f6a0493e`；同一 VirtualMac2,1、同次 boot、macOS 26A434、SIP disabled、Release、diagnostic trace、无外部堆栈采样，四轮各 10/10，全部严格清理通过。每组 18 warm、2 cold，comparison=COMPARABLE，不授予正式产品资格。这是截至 f6a0493e 的候选整批变化的净效果，不能分别给 warm 重排、目录共享及宿主集成分配因果百分比。f6 到最终 f722 还有横向布局与最小化重采样等变化，最终 SHA 没有重跑 ABBA，不能把此数值直接贴到 f722。

| 暖切换指标 | A 中位数 | B 中位数 | A p95 | B p95 |
| --- | ---: | ---: | ---: | ---: |
| 点击到反馈真正呈帧 | 未测得 | 未测得 | — | — |
| 首次观察到窗口变化 | 421.654ms | 284.968ms | 679.930ms | 380.187ms |
| 首次完整目标组可用观测 | 1187.828ms | 840.795ms | 1866.358ms | 981.289ms |
| 完整双物理确认 | 1259.505ms | 920.927ms | 1952.844ms | 1051.875ms |
| navigation job 及 retained activity 全收尾 | 1469.615ms | 1020.769ms | 2382.601ms | 1203.546ms |
| 输入接受到 dequeue | 0.388ms | 6.658ms | 24.544ms | 9.762ms |

双物理确认中位数下降 338.578ms（26.882%），目标可用观测下降 347.032ms；尾部本次也改善。输入队列中位数反而增加约 6.27ms，不能隐藏该变化。此输入节奏不是高频压力测试。冷切换双确认中位数 2738.458→1506.268ms（每组只有两次）。普通组完整可用仍未达到 200～300ms；不能把 285ms 的首次变化观测当作整个组已可使用。

## 4. 验收断点

源码与原生结论绑定确切 SHA；不把旧 475 项或旧 15/15 写成新增代码的 PASS。所有日志、XML、失败及清理原始收据已无损保存，入口为 [`pro-final-20261130`](../verification/independent-stage/pro-final-20261130/README.md)。不同测试批次互有重叠，不累计为独立测试数。

- `c219dd34` 加精确 `69e6967d` package 访问级别修复：Mac 定向 115 项通过，覆盖 warm 准备与首两批最小化修复。
- `80ad3ed2` 集成编译失败于上述缺失 SwiftUIMacros，未执行测试；`26797d09` 修复后编译通过并运行 179 项／13 suites，其中两项参数化测试产生 25 条问题：浮点精确相等，以及并发测试调度导致测试时钟越过生产 100ms。测试修复为 `18a169a7` 和 `fb70968e`，没有放松生产几何或有效期。
- `f6a0493e` 的 CI：Rust 198 通过，Swift 499 通过/1跳过，FFI/worker/source checks 全通过，完整 Release 宿主与资源打包通过。运行：[full](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390443757)。
- 同次 full：native engine 全部检查（包括初始及循环后黄色最小化）通过；R4 前 15/15 真实切换、组合、拆分及指定成员焦点通过，第 16 次 yellowButtonRestore 失败。三扇窗口最终两次独立归还确认通过，worker/创建桌面清理通过。整体 FAIL，后续生命周期没有执行，不得算通过。
- 新失败首因早于 restore 点击：原 AX notice→679/680 拓扑提升已完成；原 retirement HIDE/READBACK 成功，native clear-min 两次完成约 612ms；首次 Host post-HIDE 的目标窗口 physical classification 抛 incomplete。约 871.046s 的失败导致安全接管，871.428s 才发出 restore。它不是旧 d903 的无条件 680→679 提前撤权；当前原始成功物理日志缺少 onscreen/focus 值，须按精确上下文处理，不能删除 hidden/global-focus 守卫。
- `f6a0493e` 本机 full 模块编译通过，277 项/27 suites 中仅原生窗口尺寸等待测试有一次超时；`e0e34a0c` 的最终 UI 定向回归 15 项/4 suites 全通过，包含该窗口尺寸重排、四边生产卡片容器、浮点几何和目录边界全部参数。原失败仍保留。
- `f722655d` 实体 Mac 完整配置：307 项、33 suites 全通过（执行 14.537 秒，含构建 229.793 秒）。包含声音/托盘模块、歌词/笔记/面板重排、最终横向生产容器、目录边界、完整最小化状态及单次有界重采样。
- 最后一次 full：[`46395982999`](https://github.com/haohongfei2001-png/nearpane/actions/runs/46395982999)，精确 `f722655d`；Rust198、Swift501通过/1跳过、FFI/worker及证据检查、完整Release和bundle签名全部通过。独立engine所有checks通过；正式R4前15次双物理确认/组合/拆分通过，第16次yellowButtonRestore仍失败；原三窗双重归还、worker与CI创建desktop清理通过，后续生命周期未执行。详情和原始收据见 [`cloud-f722655d`](../verification/independent-stage/cloud-f722655d/README.md)。
- Python：分段计时 8、受控比较 14、生命周期 runner 18 项通过；旧证据重放核实 40 个间隔和每版本 18 个 warm 样本。
- 测量专用 control：`test/r4-control-20261130` / `37efb713b2935ae16ada042007b4a77f0d72cf09`，为原 `0c4ec763` 加相同精确成员选择修复和测量代码，不是新产品开发分支。与本轮候选的 `IndependentStageAcceptance.swift` blob 均为 `c3999823348a4e4e8f502e746106850161420683`。

### 最终原生首因与性能范围

f722原HIDE_MINIMIZED在1682.550523成功，原READBACK在1682.569994成功。两次post-HIDE分类于1682.624056、1682.714665拒绝，同sequence28、同原窗口54/PID54326/birth1796034071457067；均为membership=claim57、home12排除、onscreen=false、minimized=false、frame匹配，但 **frontFocusMatchesOriginal=true**。有界重读确实执行，第二次拒绝时原ticket仍剩约2.149秒；恢复输入1683.340188比失败晚625.523ms。

这次已明确不是onscreen暂态或owner/AX读取失败。两次相隔90.609ms的焦点事实不证明永不收敛，也不保证增加重试有效。当前安全回退保留；必须在实体fixture区分“逻辑AX焦点保留”与“隐藏窗口实际接收键盘输入”，后续三种裁决见R1。旧应用owner/前台读取偶发失败没有在这次首因中复现，不能宣称已普遍修复，也不能以本次self-focus结论放宽那些失败。

最终full是单次不同runner运行：15个混合成功样本双确认中位数1602.610ms，p95/最大2695.843ms；9个warm singleton中位数1435.371ms。它不是ABBA，不能与上节18个warm直接因果比较，也不能声称最终SHA已经保持f6的26.882%改善。这9次的工作量中位数仍是12 witness、21目录、36原receiver读取、3次shared opening，已实现的优化路径仍在执行；最终实际性能仍需受控实体测量。

已修复的验收入口缺陷：`IndependentStageAcceptance.selectR4` 在物理组已恢复但显示尚未发布时，曾只生成 singleton 按钮 ID，永久遗漏组内精确成员按钮。现在从原已验证 R4 display/native home 和 PID/window 构造精确成员 ID；仍不允许以整个组按钮替代指定成员，外部原进程与物理双确认门槛不变。

## 5. 现场条件与停止依据

本轮实际使用了连接的 Mac，没有把可以远程完成的编译工作留给 Codex。目标机为 Mac17,3 / macOS 27.0 (26A428) / arm64 / Swift 6.4，`csrutil status` 实读 SIP enabled，Developer Directory 为 `/Library/Developer/CommandLineTools`。隔离工作树是 `/tmp/nearpane-pr16-final-20261130`；日常 `/Applications/Nearpane.app` 未被替换、停止或用于验收。工作树中仅有 SwiftPM 生成的未跟踪 `Package.resolved`，不将其混入产品提交；Package.swift 的原确切依赖 revision 未变。

经审核后，只执行签名、manifest 哈希验证及 `Controller --inspect-context` 只读路径。收据显示 `windowWrites=0`、`qualificationGranted=false`、onConsole/loginDone/NSApplication 均为 true；两个活动显示器为 1920×1080 与 800×1280，managed Space 目录可读，当前普通桌面 **2 个**（native ID 4、7103）。所以现场不是无桌面或不可访问的机器。

现成 `controller.m/runScenario` 明确要求 `ordinaryCurrentDesktopCount == 1`，当前布局会命中 `ordinaryCurrentDesktopCountNotOne`。这表明自动验收入口的单当前普通桌面前提不符合现场；不证明引擎的多显示器能力失败，也不能删除 guard、把两个显示器算成一个或更改用户显示器设置来伪造 PASS。该只读模式不查询 AX/录屏授权，它们均记为 **UNKNOWN**；Controller 权限也不能代替实际候选 Host 身份的权限。

后续需要在受控验收桌面准备合适的显示器/Space 场景，核对实际候选 Host 自己的 AX、录屏和输入条件，再观察物理呈帧、键盘可用性、系统最小化、手势及生命周期。不能把云端 SIP-disabled VirtualMac 的结果直接授予实体桌面的正式资格。当前证据也不足以裁决 200～300ms 目标受到不可突破的 macOS 下限。

已知可确定的普通代码、统一宿主集成和编译问题已处理，最后一轮受影响验证已完成并保留原始FAIL；本轮停止开发。后续只在新增实体证据指向具体问题时继续修改，不再重复全局架构研究或同类失败云端矩阵。

## 6. Codex 剩余任务，按依赖顺序

### R0：核对版本与准备受控桌面

**问题/证据：** 当前机有两个当前普通桌面，现成自动入口不适用；候选 Host 的权限未核实。生产候选已通过实体 Mac 完整配置编译与定向回归。

**做法：** 核对原 PR #16 最新 HEAD、main 和本文件；保留当前统一宿主。复用隔离工作树/缓存并确认不存在并发运行的验收候选。准备明确的验收显示器、普通 desktop 和 fixture 作用域；必要的系统权限由实际候选身份获取，不替换日常 App，不继承或绕过另一签名身份的授权。只有系统权限界面或确实需要调整用户环境时请用户参与。

**验收：** 保存硬件/系统/build/boot/SIP/显示器拓扑、精确候选 SHA、bundle/signature、原窗口与 Space inventory、Host 自身权限及场景前提。一个入口被阻断时保留其真实原因，不把 BLOCKED 改为 PASS。

### R1：最终黄色最小化与精确暂态处理

**代码：** `StageWindowEngine.swift`、`StageWindowEngineWitness.swift`、`StageWindowPhysicalReader.swift`、`LinkedSpacesEngineTransport.swift`；对应 `StageWindowMinimizationTransitionTests`、`StageHostMinimizedPhysicalReadTests`。

**已有证据：** d903 的 680→679 无条件撤权已有精确返回处理；f6 的HIDE后首次分类首因缺值，f722已精确读到两次hidden/offscreen且原前台AXfocus仍为自身。98f单次重采样真实执行而未解决此例，不能把黄色恢复写成已修复。原始时间、身份、两次rejection和剩余期限见第4节。

**做法：** 下一次只复现“最后一个可见原窗口→原生yellow→hidden退休”，不重做15次普通切换。优先复用已通过的独立engine yellow fixture，在原lease/ticket有效期内并列记录NSWorkspace前台PID/birth、原AXFocus对象/窗口号、原receiver与双向membership/onscreen/minimized/frame，以及fixture内部NSApp.isActive、window.isKey/isMain/firstResponder。先看焦点是否在原期限内自然收敛；若不收敛，再在独立可丢弃fixture实验中检查隐藏目标是否收到键盘事件，只记录目标窗口/计数，不记录正文。真实输入变化后的读取不能回用于提交原退休事务，实验最终仍须归还窗口。不要通过放开生产Host守卫来取后续样本。

| 实体验证结果 | 后续实现裁决 |
| --- | --- |
| 原期限内自然收敛到无焦点或另一真实可见窗口 | 才考虑原ticket内有限settlement；保留current/owner/身份与两次完整成功采样，不续期、不重发HIDE。 |
| AX逻辑焦点持续指向hidden目标，但目标不接收键盘 | 显式建模“保留的隐藏焦点”证据状态，保留raw focus；普通选择/恢复及可用性继续要求真实visible focus，不能静默置nil。 |
| 隐藏目标实际接收键盘 | 修复clear-min激活或焦点交接；不能判退休成功，也不能任意激活Nearpane、Finder或未证明的其他窗口。 |

焦点契约贯穿 `Sources/NearpaneOrdinaryWindowController/SystemEvidence.swift/FrontFocus`、`StageWindowEngineWitness.classify`及`focused-window-scope`、`StageGroupCoordinator.retireMinimized.finish`。只删第一处会在后两处继续失败；一起删除会改变输入安全契约。合法暂态AX/application owner失败若复现，保留原PID/birth/receiver以及原始返回码，先证明原owner仍存活，再做具体有界状态处理；泛化incomplete、nil focus、AX timeout均不能算成功。

**验收：** 黄钮不丢失窗口，不额外反复切换权限；恢复到正确普通 desktop、原几何与准确焦点；两次完整成功证明、WAL/leases/ownership 一致。显示器拔插、scale/rotation、真实 Space/owner 变化仍撤销旧授权。无变化的正常窗口切换不新增等待。

### R2：实体性能和连续选择

**代码/证据：** warm preparation、相邻目录边界、`NativeSidebarNavigation`；本轮 A/B 原始记录与可重放脚本位于 `cloud-f6a0493e`。不要重新测日志开销作为主要方向。

**做法：** 使用 Release、相同工具链/签名/场景、同一会话中有限 ABBA 或等价受控对照；最终 f722 比 f6 还包含横向生产布局及最小化重采样，不能声称此前 f6 ABBA 已直接测过最终 SHA。真实屏幕呈帧与原输入关联，分别报告六阶段，明确样本数、中位数、p95/最大值及冷暖。先测当前候选的普通/双窗/多窗组；再做一次 A→B→C 连续选择，确认新选择等待、旧事务取消和最终 C 的精确焦点。

**下一步裁决：** 优先查看剩余目录、原 receiver 读取、write/readback 与队列的实际关键路径，以及共享边界命中/失效原因。现有数据证明 13→12 witness、26→21 目录中位数，worker 写命令数相同；不能无证据移除剩余 witness。外部确认到同一 job 结束中位数已 218.788→104.291ms，其中尾部 Host witness 149.416→65.006ms；最终验证批次到 job 结束约 19.064→10.798ms。没有发现可以直接删除的固定长 cleanup sleep。`heldRefresh` 可能仍持有生命周期与 leases，不能因名字就取消；最终 WAL commit 仍是恢复必要条件。可将不持有写权限、也不证明一致性的工作移出关键路径，但须以真实生命周期证据裁决。

**验收：** 反馈尽量<100ms，普通组可用尽量200～300ms、复杂组尽量<500ms；均是体验目标。若未达标，给出真正阻塞阶段与证据并做明确产品裁决，不用首个窗口变化、模型接受时间或异步后台尾部替代目标组可用。连续点击最终选择正确，旧 completion 不清新 pending，失败/系统接管清 pending；不能有不必要的长排队或遗漏归还。

### R3：窗口生命周期、退出与恢复

**代码：** `StageGroupCoordinator`、`StageGroupStore`、原 Spaces worker/Guardian；`scripts/acceptance/independent-stage/host_crash.py`、`run.py`。

**已有证据：** f6 的前15次产品真实调度/组合/拆分和最终三窗双重归还已通过；worker/创建Space清理通过。引擎级初始与循环后最小化通过不等于正式 R4 最小化通过。后续正常退出、同资料异常重启、新窗口、关闭、应用退出只有实际执行才计入资格。

**做法：** 最终产品前置通过并确认 cleanup 后，沿已有 runner 依次完成 normal product → 原 direct Host child crash → 原 worker 归还 → 相同 profile/原 ledger 重启 → 自动新窗到达 → 关闭新窗 → 原应用退出。只终止验收创建的明确 PID/birth 子进程，不结束用户日常应用。保留原 ledger 和原失败，不以新空资料代替恢复。

**验收：** 原窗口与 frame/成员关系可访问；新窗在下一次点击之前被自动正确接入且有真实缩略图；关闭/退出使用积极身份消失与完整排除证明，不能把 AX error 当消失。最终 WAL 无未完成条目、leases 释放、worker 终态和 Guardian 归还相符，创建的 hidden Spaces 清理，原 Space inventory 保持。清理未确认时停止后续写入验收。

### R4：统一侧栏最后视觉及系统交互

以 `PRODUCT_CONSTITUTION.md` 和 **`design/NEARPANE-VISUAL-AUTHORITY.md`** 为准；`docs/design/...` 是历史指向，不另立设计。权威文件文末“尚未同步布局代码”的句子记录的是11月29日状态；本轮已经完成使用态/离散收纳实现与定向回归，仍缺相应实体操作验收，不要据旧句重复开发。

1. 原生 Stage Manager 开启时，Nearpane 自有 Spaces 卡退出，待处理调度撤销、持有窗口归还；关闭后取得新桌面证明并由明确选择重新开始，不能同时存在两套缩略栏。
2. 一张卡对应一个真实组：单窗→双窗→单窗及一次不等比例/重叠双窗往返，检查相对几何、层级、空白区域、指定成员焦点和用户手动布局保留。已充分通过的旧15次组合矩阵不无条件重做。
3. 顶/底边先显示2～3组、溢出滚到末卡并点击，再检查 visible 与 held 同存；不可叠卡、缩短滚动范围、缩放按钮/字体/窗口比例。左/右边检查单卡宽与正常收缩。
4. 语音捕获/编辑→暂停阅读/复制仍保留使用态；截图→仅文件→空操作托盘，笔记显式展开受压后恢复/结束，历史文本重启不常驻最高优先级；歌词成熟控件不得裁断。另做一次0→3→8→0组的压力/恢复差分：当前语音保持正常尺寸、idle先收纳、Spaces减可见数、托盘2行→1行→2行且溢出仍可访问，无Spaces的横向布局也保护当前语音。旧图册不替代这一新优先级检查。
5. 保持用户原系统手势偏好，在桌面与侧栏上实测原生三指切换、Mission Control/App Exposé（仅用户已启用的动作）。不接管这些手势；Mission Control 时调度暂停。系统合成按键验收不能冒充物理三指手势证据。
6. 快速 A→B→C：中性 pending 即时呈现；旧请求回调不能清除 C；只有真实确认后才显示 active，失败/取消/系统接管均清除 pending。

**验收：** 保存有意义的屏幕图/录屏与输入关联，明确实机人工结论。音乐/截图/文件等模块只修本轮集成缺陷，不重新设计功能。

### R5：合并、正式构建与发行

完成上述未通过门槛后，核对当时最新 main 和 PR #27 状态，把原 PR #16 的后续功能增量合并；只处理新冲突及受影响回归。不得覆盖更新的宿主或回退为旧R4产品。PR #27 的 0.0.0（101）候选/签名成品、官网与更新源保持独立，不以本功能资格阻塞首发；后续使用明确的新版本及递增 build，不替换101的冻结或已发布字节。

这是尚有依赖的后续发行开发，不能直接沿用当前旧 Alpha 工具。只读核实的 PR #27 文档 HEAD 为 `9dc2636c4b8c63febbc00200941bcfdbdacf1d4a`，其冻结产品源码仍是 `51e81b81f07c683ff26b2f68cb7abdf07932e38e` / 0.0.0（101）；该分支本轮自行前进，没有受到本任务修改。后续必须核对届时最新状态，不能把文档 HEAD 当成品 SHA，也不能把101签名/安装收据用于R4新包。

先从已完成首发的主线增量吸收以下机制，不能用 PR #16 的旧文件覆盖它们：

| 机制 | PR #27 当前权威入口 |
| --- | --- |
| 发行状态、唯一候选、当前18项门禁 | `docs/releases/0.0.0/README.md`、`FINAL_CANDIDATE.md`、`CODEX_REMAINDER.md` 第0节 |
| 正式版本、源码绑定、隔离构建与打包 | `Resources/Info.plist`、`scripts/build-public-release.sh`、`scripts/public-release.py` |
| 显式发行预设、默认与模块兼容 | `PublicReleasePreset.swift`、`OfficialModules.swift`、正式打包器的模块/catalog校验 |
| 更新公钥、固定通道、正常退出安装 | `Dependencies/nearpane-update-channel.json`、`Dependencies/update-runtime.json`、`ApplicationUpdatePolicy.swift`、`ApplicationUpdater.swift`、`EmbeddedUpdateUserDriver.swift` |
| 同包安装、签名、公证及最终门禁 | `.github/workflows/public-release-000.yml`、`scripts/acceptance/public-000-install-smoke.py`、`scripts/public-release.py` |
| 正式签名 appcast 与官网 | `scripts/prepare-update-appcast.py`、`website/release.json`、`website/updates/nearpane/appcast.xml`、`.github/workflows/publish-nearpane-website.yml` |

本轮 PR #16 当前树的 `scripts/build-candidate.sh` 仍硬编码5.22/90、默认可能写 `/Applications`，`scripts/private_notary.py` 也校验这个旧版本；它们不是后续R4正式命令。此树 README 指向的 `docs/releases/0.0.0/README.md` 尚在 PR #27 中，当前树没有，不能据此丢失发行依据。PR #27 的旧 `docs/release/0.0.0/ENGINEERING.md` 中17门禁/手动更新段落也已被上述最新文件和实际脚本取代。

**R4 后续打包必须显式开发的差异：**

- PR #27 的 `public-release.py/FORBIDDEN_HELPERS` 为首发主动剔除 `NearpaneSpacesEngine`、`NearpaneSpaceAction`、`NearpaneCornerGuardian` 和 StageEngine ABI/指纹，`verify_app` 同样拒绝它们。后续R4预设必须按实际已验收运行组件增量调整打包、嵌套签名、ABI/哈希及校验；不能原样运行后宣称包含R4，也不能恢复已排除的Corner调度路线。
- `PublicReleasePreset.isActive` 只匹配0.0.0，catalog和打包器强制首发两个模块。新版本应明确发行预设、R4可用条件和模块范围，避免仅改版本便意外回到开发目录逻辑。
- 首发模块兼容/复用绑定101。后续按实际兼容性扩展或建立新模块tag，不修改已公开100/101归档、签名、URL和catalog原字节。
- 保留仍适用的宿主、模块、资料、升级门禁，并加入本轮R4真实调度、最小化和退出恢复证据；原18项清单没有R4不代表它已通过。

正式身份延续 `com.holdsnow.nearpane.alpha`、Developer ID团队 `ZB9D4T66QB` 和已有Nearpane更新Ed25519公钥/Keychain账户 `com.holdsnow.nearpane.updates`。固定通道为 `https://nearpane.com/updates/nearpane/appcast.xml`，不回退为 GitHub `/releases/latest/download/appcast.xml`，不重新生成替代签名密钥。build严格增加、营销版本不得倒退，允许相同营销版本的更高build；签名feed、解压前验签及 `SUSignedFeedFailureExpirationInterval=0` 保持。默认每日检查/后台下载/正常退出安装需保留用户既有偏好。

执行顺序：

1. 首发机制已可安全吸收后，完成上述后续发行预设和R4打包差异，设置新版本/更高build，冻结干净源码。针对改动执行 `test-public-release.py`、`test-update-runtime.py`、`test-update-appcast.py` 和相关Swift/原生门槛，不继承旧成品的整个PASS。
2. 按**适配后的** `build-public-release.sh` 参数生成新的隔离输出，正式签名可用现有 `NEARPANE_PUBLIC_SIGNING_IDENTITY=installed-product`。不复用101输出目录。`public-release.py notarize OUTPUT --keychain-profile EXISTING_PROFILE --identity installed-product` 是现有公证入口，复用现有凭据/请求ID，记录新App/ZIP/DMG最终哈希。
3. 对同一新成品做嵌套Developer ID、notarization、staple/Gatekeeper、DMG安装器回读、干净安装与保留资料升级、正常退出和真实更新链路。R4异常归还与更新退出必须兼容。
4. `public-release.py gate … --prepublish` 只允许官网最终下载回读暂为NOT_RUN，其余适用门禁须有证据；结果是 `READY_FOR_PUBLIC_READBACK`。受测代码进入main历史后建立后续正式tag/Release，开放READY官网，从公开网址匿名下载同一成品核对，再执行完整gate取得GO。
5. 最后由 `prepare-update-appcast.py` 验证固定Sparkle工具、正式非draft/non-prerelease Release、精确tag/source、公开ZIP原字节与发行门禁，并签名/验签feed与归档。其参数包括 `--tools-dir`、`--tools-archive`、`--output`、`--candidate`、`--acceptance`，以适配后的脚本帮助为准。随后发布正式appcast与GO官网并回读；生成签名文件不等于完成网站发布。

PR #27 工程 Draft `462419585` 含私有升级夹具，不得改为公开或整批复制资产；101按它自己的白名单独立发行。本任务不执行其最后浏览器发布流程。后续R4创建自己的源码与成品证据，不修改 qualification 常量伪造PASS，不把开发签名实验包作为正式版本。

精确只读参考：[PR #27发行入口](https://github.com/haohongfei2001-png/nearpane/blob/9dc2636c4b8c63febbc00200941bcfdbdacf1d4a/docs/releases/0.0.0/README.md)、[正式打包器](https://github.com/haohongfei2001-png/nearpane/blob/9dc2636c4b8c63febbc00200941bcfdbdacf1d4a/scripts/public-release.py)、[自动更新契约](https://github.com/haohongfei2001-png/nearpane/blob/9dc2636c4b8c63febbc00200941bcfdbdacf1d4a/docs/APPLICATION-UPDATES.md)。

## 7. 可直接复用的命令与证据

以下命令都是入口，不表示其前提已满足。`run.py` 的 OUTPUT 必须是新的不存在路径；先阅读 `scripts/acceptance/independent-stage/README.md`，按 R0 准备桌面/权限后才执行 runtime。

```sh
git fetch origin
git switch pro/independent-stage-engine-20261126
git pull --ff-only origin pro/independent-stage-engine-20261126
git rev-parse HEAD
git merge-base --is-ancestor b17c1fd27de0cecf340ce79f0a51baa565dacffd HEAD
```

现有 Mac 隔离树 `/tmp/nearpane-pr16-final-20261130` 可复用，但接续前检查 HEAD、工作区和活跃进程，不能因为目录存在就假定正确版本或无人使用。便携 Rust 在 `/Users/hhf/Documents/GitHub/nearpane/build/window-engine/toolchain/portable/bin`；本轮隔离 `CARGO_HOME` 为工作树内 `build/r4-cargo-home`，`NEARPANE_RUN_ID=r4-final-20261130`。完整配置不要设置 `NEARPANE_FOUNDATION_ONLY=1`。缓存已重新生成桥接链接，不要再复制旧层级的相对链接。

实际已通过的完整配置定向命令记录于 `pro-final-20261130/mac/nearpane-r4-final-regression.json`。受影响时可在上述编译环境复用：

```sh
bash scripts/test.sh --jobs 4   --filter 'VoiceTests|TrayTests|PlaybackSessionLifetimeTests|SidebarUsageAllocationTests|SidebarVisualV2LayoutTests|LyricsLayoutTests|PanelSizingTests|QuickNotesPresentationTests|WorkspacePanelTests|SidebarNaturalExtentTests|PanelSizeDraftTests|StageWindowMinimizationTransitionTests|StageWindowEngineTests|StageHostDirectoryBoundaryTests|SpacePreviewGeometryTests|SpacePreviewCardStripTests|StageHostMinimizedPhysicalReadTests|StageSidebarSelectionFeedbackTests|IndependentStageConfigurationTests'   --xunit-output /tmp/nearpane-r4-codex-regression.xml
```

源码或完整自动验收入口（不需要无条件重跑本轮已通过范围）：

```sh
python3 -B scripts/acceptance/independent-stage/run.py /private/tmp/nearpane-r4-codex-source --scope source
python3 -B scripts/acceptance/independent-stage/run.py /private/tmp/nearpane-r4-codex-native --scope all --iterations 3
```

最后一次云端 run 是 `46395982999`；正常受控 ABBA 是 `46390436701`。只在代码改变且需要该 gate 时使用原 workflow 的 `native_lane=full`，不要重复全部三条矩阵；`comparison_only=true` 是独立比较入口。`compare.py` 当前设计为可丢弃 CI runner 使用，不要伪造 GitHub 环境变量绕过保护后在日常桌面运行。

原始证据已进入 Git，不依赖30天 Actions artifact 保留期：

- [`cloud-f722655d`](../verification/independent-stage/cloud-f722655d/README.md)：最终full、两次hidden self-focus首因、最终实际延迟范围及18张R4原始渲染。
- [`cloud-f6a0493e`](../verification/independent-stage/cloud-f6a0493e/README.md)：4轮 ABBA、第一轮 full、原始失败、计数/耗时重放。
- [`pro-final-20261130`](../verification/independent-stage/pro-final-20261130/README.md)：实体 Mac 各次回归、最终候选、现场条件、原字节/保存字节 SHA-256 manifest。
- [`cloud-0c4ec763`](../verification/independent-stage/cloud-0c4ec763/README.md)：上一轮已完成证据，仅用于历史范围，禁止重新计为本轮提升。

`.gz` 是原日志无损压缩，不是摘要替代。最终 UI/签名成品仍由相应 Actions artifact 提供；Git 不保存编译App或私有fixture副本。Codex 完成剩余工作后直接继续上述产品交付，无需返回 Pro 进行常规技术裁决。
