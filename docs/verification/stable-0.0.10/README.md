# Stable 0.0.10（130）开发与原生验证

2026-12-09（北京时间）。开发由所有者在 0.0.9 成品预研后授权。统一开发入口仍为 [ISSUE_CENTER.md](../../../ISSUE_CENTER.md#stable-010-product-review)，本目录只保存实际实现、验证和证据边界，不另设任务清单。

**当前状态：开发验收进行中。** [PR #66](https://github.com/haohongfei2001-png/nearpane/pull/66)。公开正式版仍为 0.0.9（129）；候选代码不等于发布物。未修改其 Release、更新源、官网或 Beta R4 分支。

## 2026-12-10 接续修复（北京时间）

- 新增待办的挂载请求通过既有原生编辑焦点路径取得所属面板的实际键盘；真正拆卸时取消旧请求，重新挂载可接受新请求。补普通侧栏与全屏工具面板的非 key 起点回归。
- 通用内容入口恢复已保存的仓库上下文，不再伪造“未完成”筛选深链；显式筛选和记录链接继续按目标定位。原生待办筛选/视口测试现在经过生产通用内容路由再返回。
- 搜索和日期定位不修改尚未结束的输入法组合选区；正常提交或取消后只执行最新导航请求。补两种原生组合结束路径与保存重开对照。
- 截图库读取失败提供原位“重新读取”，复用现有读取与历史保留机制；保留故障、恢复故障和新错误覆盖旧反馈均有实际数据库回归。

上述修复随后进入 `5c1bfec` 的云端编译与应用验证，实际结果及剩余边界见下文。`ce842f9` 的运行 48328116002 首次尝试在分配执行器前结束（runner 为空、0 steps），不是已执行的产品测试失败；其重试仍排队时由本次新候选接续。历史两轮已发生的原生失败继续保留。

## 实际设计与实现

- 当前表面至多五项可用模块全部直达；更大模块集合继续使用既有常用偏好和更多。典型 240 pt 宽下保持原 128 pt 按钮板高度，减少第五项的中转；没有把它表述为正文面积已经增加。
- 唯一主窗口优先承接内容，保存上次仓库目的地；从工作板打开时进入对应内容。模块标题进入可用内容，停用标题不再误跳到另一仓库。停用后历史仓库仍隐藏的旧政策没有在此修改。
- 连续记事本由模型保存同一条已接受编辑的撤销历史，各原生编辑器保留自己的选区、滚动与输入法组合状态。任务资料的修改不清空正文撤销，取消组合不写入临时文本。
- 待办删除可直接撤销，恢复同一条记录、完成状态及合理位置，不回退其他编辑；侧栏优先当前未完成事项，仓库长待办不再沿用侧栏的高度上限。
- 文件仓库保存查询、选择和实际滚动锚点；待办仓库保留完成状态筛选与浏览位置。查询改变仍清除不属于新结果的批量选择。
- 截图整格可点击、拖出，图像仍按原比例显示；明确失败与未知提交保留各自语义，40 pt 可点击反馈连接既有恢复方式。主要路径保留三个显式截图方式，移除与其不对应的默认方式设置。
- 文件的 Quick Look 使用 Nearpane 保存副本，关闭后继续原有浏览；记事本可通过系统保存面板导出正文及既有日期标记。

## 已保留的失败证据

首轮 `c1c22421876b0e894630df4587bae0a612e62850` 在 [原生运行 48313881130](https://github.com/haohongfei2001-png/nearpane/actions/runs/48313881130) 完成应用构建，但没有通过整轮验证：

1. `NotebookCompositionHandoffTests.nativeCommitAfterDismantleReachesBothSurfacesAndDisk` 的原生组合文字路径触发 `NSUndoManager` 无活动分组异常。`allowsUndo=false` 不隔离 AppKit 的临时组合动作。修正将 AppKit 私有组合历史与已提交文档的命令历史分开，保留失败原用例。
2. 完整应用使用流程在原生记事本输入附近超时。采样显示主事件循环空闲，HIE 线程记录吞过异常；没有足够证据把停点精确归到某一个输入调用。修复后沿原流程复跑，没有增加超时或人工 undo group。
3. Stable 候选组装缺少 0.0.10 的版本化隐私说明。已补准确的候选使用与隐私文档，不将候选写成已正式发布。

第二轮 `19c3fd00f8b50ff7edfadecc566a266572f35495` 已通过输入法交接整套原生测试，并成功构建、组装 Stable 工程候选；文档撤销遇外部正文替换时，清理旧历史又触发 Foundation 分组异常，已保留失败原用例继续修正。文件滚动和自动呈现的新增夹具没有建立所需前置，分别停在滚动锚点与控件发现，不能写作产品缺陷已复现。

Quick Look 的 [文本](evidence/file-quick-look-text.png) 与 [PDF](evidence/file-quick-look-pdf.png) 已由主审逐张观察，均显示保存副本正文；[视觉读回](evidence/quick-look-visual-review.json) 绑定源提交和原始 CI artifact。主窗口真实入口、关闭连续性由独立原生场景继续补齐。

首轮与第二轮已经成功的检查不覆盖后续新增代码。最终原生结果及具体候选身份在验证完成后补入本页。

## 2026-12-10 云端应用结果与测试宿主修正

`ae29186` 补齐两处生产修复：取消原生组合输入时沿原组合基准同步已接受增量，再拉回共享正文，避免撤销或另一入口输入后继续编辑旧快照；失效的文档撤销历史在 Foundation 的 DidUndo/DidRedo 通知阶段清除残留空组，同时保留调用方的分组深度及旧回放 handler 的 generation 防护。原失败用例继续保留。

`5c1bfeccd2cdb8deee32d4d53ebaa37ee3ad976c` 的[云端运行 48351530502](https://github.com/haohongfei2001-png/nearpane/actions/runs/48351530502) 已完成应用构建、Stable 工程候选组装及以下真实原生应用场景。环境为 ARM64、macOS 26.7.2、Xcode 26.6／Swift 6.3.3，SDK 26.5；原始[应用 artifact 16310188091](https://github.com/haohongfei2001-png/nearpane/actions/runs/48351530502/artifacts/16310188091) 的 receipt 路径、SHA-256、状态与检查数保存在[小型证据索引](evidence/cloud-app-5c1bfec.json)。

| 应用场景 | 实际结果与范围 |
| --- | --- |
| unified-workbench | PASS，82 项检查。唯一主窗口、真实入口、侧栏输入、领域切换后保留编辑器／组合文本／选区。 |
| quick-notes | UI receipt PASS，13 项检查；runner 同时确认正常退出、独立重启、SIGKILL 后恢复及旧数据迁移。 |
| stable-settings | PASS，123 项检查。实际设置操作与保存、导航返回、模块停用／再启用后仓库内容及搜索上下文保留；其内含的生命周期 receipt 不重复计数。 |
| fullscreen-native | PASS，123 项检查。真实全屏识别、44 pt 竖条、同面板展开收起、四边呈现、截图模式选择／取消、返回普通或空桌面后恢复。 |

逐张检查 15 张相关 WindowServer PNG，覆盖主窗口、记事本正文与恢复后的干净侧栏、浅色及紧凑深色设置、恢复后的记事本／待办仓库、全屏面板及普通桌面返回，未见明显视觉或功能阻断。组合输入证据来自原生 NSTextInputClient，不等同真实系统输入法候选窗；截图场景没有声称已提交截图或完成外部附加。

**这次整轮 CI 仍为失败。** 原生源测试在 FileArchive 点击附近提前 exit 0，未输出 Swift Testing 的最终汇总；`5c1bfec` 的 summary guard 正确将其判为失败。四个应用场景 PASS 不能替代未完成的源测试，也不构成整轮 CI 通过。本轮 Mac 上的 LLDB 已定位 Swift 6 async-main 在 AppKit 停止 CFRunLoop 后提前退出的问题，云端出现相同表现；与 [Swift 上游问题 #91716](https://github.com/swiftlang/swift/issues/91716) 一致。

在此失败之后，新增 `scripts/test-native-appkit.sh` 与同步 `native-test-host.swift`：继续由原 `test.sh` 构建同一测试 bundle，列表构建阶段剥离仅执行参数，宿主保留原筛选及串行参数，使用同步 `NSApplication.run()` 完成正常启动与原生事件分发，仍由 Testing 输出结果和决定退出码；通过 `xcrun swiftc` 保持 SDK 环境。原 `test.sh` 和 CI summary guard 保留。Mac 定向运行已到达 11 项测试／6 套件的真实终局并以 exit 1 暴露未通过项，未将该次运行记为通过。后续已实际通过文件预览关闭、系统导出确认和待办完成分组；完整单轮结果与尚未完成项见下节。

## 原生回归收敛与退出修复

- Quick Look 容器现在保留内部按钮的独立无障碍标识；关闭按钮实际命中与 AX 边界均为 24 × 24 pt。原生关闭后查询、选择和精确滚动位置保留。
- 文件仓库新建视图明确恢复保留的文件锚点；真实滚轮从 0 滚至 640 后离页，返回为 632，处于原先同一行范围，刷新不再次定位。修复前同一 UUID 尚在，但原生滚动位置仍为 0，失败证据已保留。
- 真实系统保存面板使用公共跨进程 AX API 确认；精确限定测试进程自己的导出 sheet，文件正文和既有日期标记共 84 字节完全一致，取消和导出均不修改原模型或存储。没有私有 XPC 调用或全局键盘输入。
- 待办的实际筛选、返回视口、已完成分组展开／收起、长正文和原生删除撤销均通过；视觉复查后去掉被挤成两行的可见筛选标签，保留无障碍名称。歌词真实回到当前句动作确认 `uses == 1`，模型刷新不触发内容使用，未获取真实播放器会话。
- 初次完整运行 401 项发现的文件返回、歌词语义读取、日期测试的协调器投影前置已分别修正；随后 428 项／73 套件运行覆盖上述原测试及新增退出、更新和配置回归。四套新增／扩展核心回归均通过，但新增 Stable 空恢复账本场景仍有两条失败断言，**该完整运行保持 FAIL**，不以其他通过项覆盖。原生结果绑定源树 `91b0aed0bac5465b6b89c183a4d87b3e3e9e0ecc`，环境为授权隔离 Mac、macOS 27.0／Swift 6.4。
- 上述空恢复账本失败已定位：新目录尚未创建时，Foundation 在解析路径后改变了 URL 的目录提示，旧代码把同一路径末尾斜杠的表达差异误判为不可读。现在按标准化的文件系统路径核对是否存在真实重定向；文件锁、`O_NOFOLLOW`、账本格式与窗口恢复保护保持生效。原失败用例与新增存储／恢复回归共 **21 项／3 套件通过**，实际源树 `3e56ac285fed4001658dd154017935d5d7d02c37`；包含新目录首次退出、首次偏好保存、旧配置迁移，以及真正的目录链接和账本链接仍被拒绝。它修复了一个已复现的退出拒绝原因，但不能据此倒推 127 现场一定经过同一分支。

退出专项已实现取消与周期结束的状态释放、过期异步结果隔离、两条用户安装重试入口的新鲜检查、统一异步准备期限、可重试的具体错误提示和最终配置安全停止。停止前检查本次退出仍有效；超时后的迟到写盘不停止 Host。启动不因被拒绝的退出而取消，临时停止的服务只在安全收尾后恢复。未修改 Sparkle 签名、版本比较、网络渠道或正式安装。`NP-010-QUIT-UPDATE-BLOCK-001` 仍等待原生收敛及真实签名升级验收；不能把通用缺陷修复写成已定位 127 现场的具体拒绝分支。

### 完整候选回归与最后的取消恢复修复

干净提交 `9d5610ce38622315c253d2b472dbad3cb150c0d4`（tree `1fa06505971765d891627ca518f0d3ceff1cd6fc`）在授权隔离 Mac 的相关原生回归已 **446 项／75 套件全部通过，exit 0**。实际环境、筛选范围、完整汇总和原始日志 SHA-256 见 [原生结果](evidence/native-9d5610.json)。这次覆盖此前失败的路径；不以通过项隐藏旧失败。

最后的代码复核发现，窗口归还成功后若后续设置保存拒绝退出，窗口避让仍保留已停止状态。后续补丁在本次已接受的收尾及可选 Host 重启全部完成后，重新开放避让的设置和观察入口；已恢复窗口保持原位，直到用户显式改变避让设置。新增回归使用真实配置写入失败，核对退出拒绝、草稿保留、恢复窗口位置及偏好字节不变，并验证显式关闭／开启重新生效。补丁在同一 Mac 的相关 **30 项／5 套件通过，exit 0**；实际源树 `ebc6986ee494a5210b69fa402b096815c50dfb78`，相较上述干净提交只包含两处生产恢复代码及该回归用例，不挪用 446 项通过覆盖新代码。

`1f76302` 的 [run 48362520542](https://github.com/haohongfei2001-png/nearpane/actions/runs/48362520542) 在约 15 分钟后因 hosted macOS runner 容量不足结束：runner ID 0、0 steps、无 artifact；未执行源码或应用验证。`9d5610ce` 的 [run 48367096426](https://github.com/haohongfei2001-png/nearpane/actions/runs/48367096426) 已取得执行器，实际应用结论待完成后记录。

## 证据边界

原生控件、WindowServer 图像、合成内容和真实外部工作流分别记录。歌词状态夹具不表示实际控制了 Apple Music；文件按钮产生附件反馈不表示真实网页收到了附件；截图 padding 拖动不用于关闭历史 `NP-TRAY-DRAG-CRASH-001`。没有通过重复计数或缩短观察将短时测试改称长时稳定性证明。

持续巡检新增的 0.0.9 正式包证据原样继承；它与本轮候选代码的测试范围不同。

## 2026-12-10 云端 447 项回归接续

[run 48368813324](https://github.com/haohongfei2001-png/nearpane/actions/runs/48368813324) 实际运行 447 tests／75 suites，8 个失败断言分布于 `TrayWarehouseTests.remountAndCaptureCancellationRestoreTheSameHistoryImageAndOffset`、`DomainWorkspaceInteractionTests.nativeContentPressAndDragAdoptWithoutConsumingTheirEvents`、`nativeScrollMovementAdoptsWithoutChangingTheScrollReceiver`。同一 run 的编译、Stable 组装、主窗口与侧栏、记事本、全屏工具及设置原生场景通过；整轮 FAIL。当前改动只修正可确认的滚动结束边界及跨系统夹具前提，保留实际操作和最终状态断言。同时补充缩略图窗口重新挂载的未开始手势失效保护，不把它认定为已定位历史堆损坏。

上一轮 `a6d36cb` 在本机 Developer ID 签名的独立 Stable 0.0.10（130）工程包完成两次正常退出（0.399 秒／0.459 秒）、writer lease 释放、同 profile 重开及合成笔记字节保持。避让关闭；没有执行 Sparkle 安装、公证、自动重启、Gatekeeper 或真实日用资料迁移。Mac 远程在本轮新改动执行前断开，后续新 SHA 原生验证尚待执行。


## 仓库输入隔离、拖动生命周期与本机完整复验

本机恢复连接后，`9fba2ef` 定向 33 项／4 套件通过；完整 448 项仍有 20 个断言失败。隐藏窗口的拖动夹具未满足生产可见窗口保护，修正为真实窗口并新增撤下窗口后禁止迟到原图开启拖动的测试。截图仓库 AX 激活暴露全局 Command 状态干扰普通操作；截图与文件仓库统一改用活动窗口的鼠标事件上下文，明确无障碍操作不读取全局键盘状态。保留原控件结构，撤销导致 AX 子节点不可见的额外背景视图。截图历史详情及返回、文件仓库原生滚动与 Quick Look、选择输入相关测试均通过。完整 450 项首次运行仍有一条刷新位置断言失败；原生滚轮验证进一步发现顶部弹性回弹尚未结束，改用实际滚轮并确认稳定后再比较刷新位置，保留严格位置及锚点断言。

最终相关本机回归：源树 `eec23872f6d6fd3bdc2a6f161dd089136326b8e7`，**450 tests／76 suites 全部通过，exit 0**。见 [完整及历史定向结果和日志散列](evidence/native-archive-lifecycle-20261210.json)。生产源代码和测试与该源树一致，本轮新增说明与证据文件不改变测试代码。云端、签名成品升级和历史堆损坏定位仍需独立验收。


## Swift 6.3.3 编译回归

[云端 run 48393889450](https://github.com/haohongfei2001-png/nearpane/actions/runs/48393889450) 的 macOS 26.7.2 / Xcode 26.6 / Swift 6.3.3 在 `7b7c33ff` 编译文件行 contextMenu 时触发类型推断超时；源测试与应用构建均失败。修复将 rowContent、interactiveRow、rowMenu 与 AX 修饰分为独立的类型检查边界。本机原生相关 19 项／5 套件通过（tree `4edd26acf9590fed31a88f47cb04da359d3a8567`）；云端兼容性待实际验证，不删除失败事实。


## 真实持拖、签名版本切换与输入夹具收敛

`31aaf2c` 云端 run 48404188959 的独立应用构建、Stable 组装成功；源码测试步骤仍失败，已取日志两项 native workspace 测试共五个断言。原生输入夹具保持 NSApp 真实事件分发及 production local monitor；跨 macOS 的合成鼠标 tracking 和 CG scroll 位置转换在夹具内处理，不改变生产行为。最终本机相关原生测试 **450 tests / 76 suites 全部通过**，定向 41 tests / 4 suites 通过。云端新提交尚需实际验收。[测试证据](evidence/native-input-compat-20261210.json)。

实际 Guard Malloc 持拖刷新诊断 10 轮全部通过：6 接受、2 取消、2 拒收，独立接收端核对完整原图，库存 6→16，会话结束均释放更新忙态，两进程正常退出。未定位历史 malloc 首次破坏点，不关闭该问题。[诊断证据](evidence/native-held-drag-31aaf2c.json)。

`31aaf2c` clean release 候选 Developer ID 签名和封装通过；私有复制的正式 129 与候选 130 依次实际启动、正常退出、130 重开正常退出，同一隔离资料 writer lease、旧合成记事本／待办文件字节保持，日用安装不变。实际 Sparkle 安装、公证、Gatekeeper、生产自动重启仍未执行，不能冒称正式更新成功。[签名版本切换证据](evidence/signed-transition-31aaf2c.json)。


## macOS 26 云端复验收敛

`06962570` [run 48406821095](https://github.com/haohongfei2001-png/nearpane/actions/runs/48406821095) completed/success，**450 tests／76 suites passed**，57.023 s。实际编译、独立 Stable 预设、四类原生应用场景通过；普通窗口避让／真实浏览器全屏／Stage Manager 未运行。[回执](evidence/cloud-native-06962570.json)。与本机 450/450 构成跨工具链相关回归证据，不替代生产升级或历史崩溃根因验证。


## 固定公证候选与干净 Mac 安装

`0481d85844d4f463cc747de7622e0d68703e8582` 是本轮实际签名、公证与安装验收对象。Developer ID、应用／音乐模块／DMG Apple notarization、应用／DMG Gatekeeper 均通过；[公证候选](evidence/notarized-candidate-0481d85.json)。[run 48433400480](https://github.com/haohongfei2001-png/nearpane/actions/runs/48433400480) 下载固定 unpublished engineering draft DMG，在新 macOS 26.7.2 实际标准安装、首次启动、正常退出、重启持久化及再次正常退出全部通过，`PASS_CLEAN_INSTALL_START_RESTART`，证据 [clean install](evidence/clean-install-0481d85.json)。不替代现有个人资料升级或 Sparkle 安装回归，正式发行仍 HOLD。

发布工具兼容性测试：合法 HTTPError 响应体取代空指针模拟，确认过期重定向响应释放。Python 3.9 更新运行时、发布包、安装 smoke、appcast 共 43 tests 通过；候选生产源码与签名包未改变。


## 真实自动升级

[run 48444372022](https://github.com/haohongfei2001-png/nearpane/actions/runs/48444372022) completed/success，正式未修改 129 → 精确公证 130 自动检查、下载、退出安装、同路径替换、签名／文件树核对、合成记事本及 profile 保留、正常重开与再次退出 11/11 通过，两个 kernel exit status=0；临时 hosted Mac 环回 HTTPS 和有效信任清理通过。无手动检查、下载、安装或强杀，不声称自动重启或全部资料实测。见 [最终回执](evidence/sparkle-real-upgrade-0481d85.json) 与 [前三轮边界](evidence/private-upgrade-preflight-20261210.json)。正式发行仍 HOLD。


## 公证成品真实模块资源与文件交付

固定 `0481d858` 公证 130 的 [模块 Release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.10-130) 仅兼容 build 130；4 个资产匿名下载、字节及 SHA-256 一致，宿主与 appcast 仍为 129。

初轮 [48450056337](https://github.com/haohongfei2001-png/nearpane/actions/runs/48450056337) 保留 PARTIAL/BLOCKED/FAIL；真实音乐播放与控制、Finder 导入、仓库收录及缺权限的安全边界有正面证据，但完整歌词、浏览器附件、授权截图和避让未实测通过。两次退出请求未观察到 kernel exit。

定向复验 [48451098136](https://github.com/haohongfei2001-png/nearpane/actions/runs/48451098136) completed/success：9/9 模块生命周期、7/7 文件交付，实际卸载后重新下载，5312 bytes 文件连续拖出接受／接受／拒收／接受，3 次接收 SHA-256 与源相同；两宿主 kernel waitStatus=0，writer lease 释放。验收驱动修正而非生产包变更。闲置性能采样未取得有效样本。见 [实际回执汇总](evidence/signed-business-0481d85.json)。历史 malloc 首次破坏未定位，发行仍 HOLD。
