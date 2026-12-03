# 0.0.2（107）最终候选 67：成品身份与当前验收范围

**状态：HOLD。** 唯一当前产品候选已经完成签名、公证、Gatekeeper、干净安装与下述限定实机验收；私有升级、真实拖拽、物理触控板及下列明确的权限/截图剩余范围尚未齐备，尚未授予 Host 正式发行资格。官网与 Host 自动更新通道继续保持 0.0.1（105）。

记录时间：2026-12-02 20:11:49（北京时间）。本记录衔接 [必要增量验收](INCREMENTAL-ACCEPTANCE.md) 与 [发行执行方案](RELEASE-EXECUTION.md)，只汇总已经保留的事实，不修改验收门槛。

## 1. 产品源码与文档提交分开绑定

- 产品源码：`67dbc199de948c3a7a1b02cb0b0223470856b3ef`。
- 继续原 PR #40、原分支 `feature/0.0.2-experience-v24`；记录前本地与远程分支读回均为上述提交。没有新建产品分支。
- 展示版本 `0.0.2`，构建号 `107`；Developer ID Team `ZB9D4T66QB`，CDHash `be82f894cbf7f78e5156e8d31a1d5e6ab7fe33c1`。
- 后续只更新本说明、证据索引或 PR 文本的提交，可以使 PR HEAD 前进。**文档 HEAD 与产品 revision 不同，本身不要求重建候选。** 成品、实机回执、私有升级包仍绑定上述 67 产品 revision 和实际字节；不得把后来文档提交冒充包的构建来源。
- 67 相对上一签名候选 5a70 的产品修复限定在全屏展示判定：Stage Manager 开启且已有可信普通前窗时，只对其后、严格外围几何、无 AX 身份矛盾的小表面作展示层例外。原生全屏优先判定、未知正常工作窗口的保守处理、窗口身份及避让权限没有放松。现有定向回归已通过。
- 本轮此前已经提交的截图、托盘、权限恢复与有界全屏观察修复继续保留：取消滑盖可见可点，空托盘一行、历史内容按需两行，新图进入时操作格自然后移，权限错误存在实际恢复入口。未以隐藏操作控件解决闪烁。

## 2. 唯一签封成品与工程归档

App、需公证的原生模块及 DMG 的公证回执均已 Accepted；Developer ID、Gatekeeper 与 distribution verify 通过。签名阶段初次 Downloader.xpc 失败、partial 与诊断原件仍保留，成功的有限重试复用同一已完成产品构建，未将首轮失败改写为通过。

| 对象 | SHA-256 |
| --- | --- |
| `NearpaneHost` | `ae849b926aa89d0cd544814011d81a2814dd6f7d35b74ee0c6eeddaf0d8d7416` |
| `Info.plist` | `b7cf2ff1ceac3f77b14cfcb90945a8a35d324841aafd726638010338a588df18` |
| App bundle tree | `435d811b5a57fec586cdb59628a134325d5f58ee10558a3d9ede7baf33d9080c` |
| `Nearpane-0.0.2-107-arm64.zip` | `b2b5f47ee76ac116b5dcfdaeade17a80e05ceb6c20b429d5c957486a13242d64` |
| `Nearpane-0.0.2-107-arm64.dmg` | `134fc34986b2802d88b5007b6cd735dd84755228afed586563a75f905126144b` |
| `Nearpane-0.0.2-107-riftlet.zip` | `2f4da6c07785fa8da0b0d15ae32eb18fb26fd291f88d4ca89ebe63f6c4c2ef11` |
| `Nearpane-0.0.2-107-lyrics.zip` | `b872aa0a06b1241464ee82ac8647b101ba0373aef018497b25905502da2c4756` |
| `OfficialModules.json` | `e5b57231745914aa3d68062dfec9ba0876530041d8941681a6630a6877e47311` |
| `package-verification.json` | `3b5adb92a2e6ae69a20e4de6bba08fcdb4e0f8c16f7a885577d17fbe5285b7f7` |

私有工程 draft ID 为 **466180192**，工程标签 `nearpane-engineering-0.0.2-107-67dbc199de94`；ZIP asset **821863938**、DMG asset **821863953**。归档的 asset digest 已与实际完整文件核对。这是工程候选归档，不是 Host 正式发行。

最终实际运行证据已持久化到[同一私有工程 draft](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-71cda8669266a56a627a)：**1,204 份原件**，唯一 ZIP asset **822178175**，**73,423,487 bytes**，SHA-256 `7ba397ac5f8347ed2312db70d4cacbbace03e1d17b4ae4b1cf41e78f4097be68`；原件 manifest SHA-256 `475727994a68d7dff74c6d5852381215d8e522872bf88454aa472f5fd9b99316`。远端 state 为 uploaded，字节数与服务端 digest 均匹配。快照绑定产品 67 和归档时纯文档 HEAD `d231aef3`；后续文档提交不改变包或这份证据。公开 105 feed 原字节作为未切换渠道证据收录，私有临时 feed、临时下载 URL 和凭据不在归档内。

CI run **46867823910** 使用上述固定 DMG asset，完成干净安装、普通首次启动、正常退出与重启资料/模块保留，状态 `PASS_CLEAN_INSTALL_START_RESTART`。原始安装回执 SHA 为 `12d9cec1d292d1d157145ee492c6124ccd20e93ebc72670c5cec08f396b66dd5`。工程证据 ZIP asset **821945017**，SHA 为 `2712e43f45bc2fc09a27193dd72e564a5c30a8d99ff509feebb49910e59f8f21`。此 CI 不覆盖实际音乐、截图、浏览器附加、权限拒绝/恢复或官网下载体验；这些按各自实机回执判定。

## 3. 最终 67 Host 已完成的真实增量

| 项目 | 已观察结果 | 资格边界 |
| --- | --- | --- |
| 五张连续截图 | 同一实际截图会话在约 20.8 秒内产生序号 **26–30**；操作板与选择层窗口身份保持，五次新记录均实际入库，托盘保持 144pt。每次取消控件均有可见、启用的 32×28pt 命中区。操作格按右上→左下→右下自然移动。 | 单独准备时产生的序号 25 不计入这五张。图 27 为 600×400 区域图，其他该组图为 1920×1200 窗口图。 |
| 实际显示合成画面 | 8 秒严格 board crop 的显示合成录制覆盖第二、第三张真实到达，382 个 complete frames、70 个唯一画面均核对原图；未观察到整板或取消控件闪灭。 | 覆盖限定的两次到达，不把它写成整个 20.8 秒都被录像。新缩略图的短暂局部占位与整板闪烁分开记录。 |
| 五图后的鼠标取消 | 原生 move/down/up 点击实际取消按钮，独立约 0.518 秒后的窗口读回确认选择层消失、同一操作板回到普通层级。 | 该结果来自实际鼠标路径，不用 AXPress 代替；不扩大为未观察的所有迟到回调情形。 |
| 两张连续附加 | 顺序附加 **30、27**，原图 SHA 与尺寸均不同。同一未发送草稿附件数 2→3→4，两个既有附件及第一张新附件均保留；原图保留，保存的 13 次草稿读回未观察到自动发送。 | 页面契约只确认原输入被接受/开始；最终远端上传状态仍为既有保守 `UNKNOWN`，不能写成服务器最终上传成功，也不能据此自动重试。 |
| 原生全屏返回 | 实际 Music 原生全屏时出现 44pt 窄条；原生退出后同一普通桌面板恢复，Stage Manager 保持开启。退出 helper 调用到首次观察普通板为 2.129 秒。 | 进入读数 6.781 秒包含 helper 校验、系统动画和观察开销，未独立测量 AX setter 起止，不能当作纯产品延迟。44→240→44、活动取消与原生点击取消沿用未受 67 修改影响的 5a70 实机范围。 |
| 到期与连续历史 | 自然到期后最新端恢复 52pt，相关原图与历史记录仍保留。一次正常滚入历史使托盘 52→144pt；重新绑定实际尺寸后，32 个往返 delta 加结束事件完成，12 份 AX/CG 读回均为托盘 144pt、整板 344pt。8 秒显示合成的 53 个 complete frames、42 个唯一画面已逐一实际审阅，未见反复改高或整板闪灭。 | 首次小滚动因正常展开触发旧尺寸 pin 保护中止，原件保留，未冒称完整手势通过。回程相对起点有约 3.5pt 余差；仅证明向旧记录移动并返回附近。**physicalTrackpad=false**，不证明真实触控板惯性或手感。 |
| 107 模块实际生命周期 | 实际停用、删除、正常退出/重开后仍删除、显式网络下载 107、保持停用直到显式启用。6 个阶段的 30 条截图资产、4 条操作与 11 份本次拥有的媒体记录/哈希保持一致；停用时仓库可读。两个最终模块与正式 ZIP 全部 entry、catalog、安装回执及深度签名核对通过。 | 这验证模块能力删除/恢复和资料保留；不等于删除原图，也不替代 Host 升级验收。 |

## 4. 可以继承的范围与原失败保留

五图及连续附加时实际运行的旧 Riftlet 功能包为 **0.0.0（101）**，不是 105。其 14 份适配资源、最终实装 107 的 14 份资源、最终签封 107 归档中的对应资源，三份映射逐字节相同；Host 同为签名 67。已通过的截图/浏览器路径可按这项明确范围继承，不因模块外封装版本变化重跑整个浏览器/JS 矩阵。107 的网络下载、签名安装及删除恢复仍由本轮实际生命周期单独证明。

5a70 的真实设置授权恢复、暂停 seek 及全屏控件操作只继承未受 67 展示判定修复影响的部分。暂停 seek 的独立 Music 读回确认为约 82.811 秒，暂停上下文保留并安全恢复原约 52.907 秒；独立读取虽在 mouseUp 后约 2ms 开始，完整身份及字段读取约 2.38 秒完成，不能标成“完整读回小于 2 秒”，也不能据此推断播放器实际响应超过 2 秒。

原始输入拒绝、事件已发但业务无变化、5a70 全屏退出未恢复、首次签封失败等均保留。后来修复或通过的限定结果以新回执追加，不篡改历史 FAIL、UNKNOWN 或 NOT_RUN。

## 5. 当前尚未完成的最小事项

原门禁的最终快照为 **11 PASS / 6 PARTIAL / 1 NOT_RUN，整体 HOLD**。`acceptance-final67/acceptance.json` SHA-256 为 `55ff13d5fe5475665f21e13c2623ced4de3041fc210bb878de6fe7187b813b7e`；未改写原门禁或把 PARTIAL 当作通过。按[最小 Codex 续接](CODEX-CONTINUATION.md)补齐以下重叠范围，不重跑已通过部分。

| 事项 | 当前状态 |
| --- | --- |
| 私有工程 100→107 升级 | **未完成。** 最终 107 Host 已正常退出；私有 100 基线已运行，macOS SecurityAgent 正等待用户本人完成系统认证。GUI 已暂停等待，尚无完成升级或重启后资料校验结论。 |
| 正式 105→107 升级 | **尚未开始。** 在 GO 与正式 feed 发布后执行；私有基线链路或干净安装 CI 不替代它，也不将它循环前置为发布前条件。 |
| Finder 两文件进入托盘 | **INCONCLUSIVE_INPUT_TO_PRODUCT_HANDOFF。** 已保存的原生输入及只读 FileStore 读回不能证明此次两个完整原文件已经入库；是否建立真实 Finder 拖拽会话并交给产品仍未确定。不把事件数量、旧同名文件或截图资产数当成功，也不据此宣布产品导入缺陷。 |
| 托盘拖出到浏览器 | **尚未完成该原生拖拽范围。** 需向原有自有未发送草稿实际拖出一次，确认附加、既有附件与源文件保留且不自动发送；已通过的点击连续附加保留。 |
| 全屏权限恢复 | **尚缺准确命名的合并回执。** 全屏时 AX 不可用→可见设置入口→恢复权限后实际读回窗口，覆盖首次启动/权限两项的剩余部分；不重跑全套权限矩阵。 |
| 全屏捕获与自有原图删除恢复 | **条件剩余。** 仅在没有既有准确命名通过回执时，补一张全屏模式实际成图、一份本次自有原图的 Trash/recovery；窗口/区域图、模块删除和到期保留不能替代这些语义。 |
| 真实触控板 | **尚无本人操作回执。** 本轮模拟连续滚动的布局证据不能替代物理触控板体验。 |
| Host 正式发行与公开切换 | **HOLD。** 完成既有剩余必要增量并取得发行资格后，按原发行流程发布同一已核验成品；不新增验收体系，不重测已通过且未受影响的历史路径。 |

私有更新已完整缓存 **24,895,181 bytes** 的最终 ZIP，SHA 与本记录候选完全一致。当前需要本人系统认证；feed 后来过期不使这份缓存失效，也不据此取消或重启现场。

本段为记录时刻的状态。后续系统授权或验收完成须追加真实回执后更新，不能根据准备好的命令推断已经执行成功。

## 6. 模块先行发布与公开通道

按既有发行方案，正式不可变模块标签 **`nearpane-modules-0.0.2-107`** 已发布，release ID **466183873**，仅三个准确成品：Riftlet ZIP、LyricTile ZIP、`OfficialModules.json`。发布前认证读取、发布后匿名完整下载、SHA 与签名核验均通过；没有覆盖旧标签或资产。

虽然创建与发布请求指定 `latest=false`，GitHub latest 曾短暂指向该模块 release。异常原件保留，随后只将原 Host 105 release **464076993** 的 latest 标记恢复；无缓存读回确认 Host latest 回到 105。未修改 Host 资产、标签、正文、网站或公开 feed。

公开 appcast 的既有 105 字节 SHA 为 `2bb4bab0407122c5814fcd139dff2f901f6a42aae13f55a68e61c622c579a48f`。**模块 107 已发布不代表 Host 107 已正式发布；官网及自动更新继续指向合格的 105。**

## 7. 固定证据索引

以下路径相对于私有工程证据目录 `evidence/current/`。原生画面、资料路径及短期下载地址留在私有证据中，不进入此公开文档。哈希绑定审查所依据的原件；本说明本身不是替代验收回执。

| 证据 | SHA-256 |
| --- | --- |
| `final-67dbc/candidate-signature-manifest.json` | `215ddc683d449b9d8ce9e9c40e0b0128fd12c57c2cf6b847279e7628418ed8ea` |
| `final-67dbc/archive-summary.json` | `45be0f531e53c69e2a7edb2f3afd46b850a26f5bc83ae2aec98db196d6747ab3` |
| `final-67dbc/installation-ci/review.json` | `dc0472f9844fd0654e9179c4ce2b0392b09fe926aa5d639fdd1e2b3c5e529391` |
| `final-67/five-consecutive/bounded-visual-review-67.json` | `958353fb8df89c086862e36ab38a0e46b42c975f34e45282bacb3ad7c7fe2edf` |
| `final-67/five-consecutive/native-cancel-qualified-67.json` | `d6fe1ef828b02bcd90bff5a1ba5108059fdf35bf10bb3ab3c00b3daab2361701` |
| `final-67/attachments/qualified-scope.json` | `ffa79d28515b6d1a47f8c34e455a422456edb1aeb08732af1fa451f0b46a471a` |
| `final-67/fullscreen/qualified-scope.json` | `24ed7f90db0dbf929cd01e0c46877d086a844c0fd42f2880931698807fb53ae9` |
| `final-67/fullscreen/helper-timing-scope-review.json` | `1b035c6b35cf44e8881595dfc5e0c72e5d72a3c30ad0d8fc57424ea32e38dc14` |
| `final-67/history-roundtrip-live-e36d83a7-8403-4f4d-a4d6-845353779246/qualified-history-roundtrip-67.json` | `2e73c9bbd8aa07cfec656c66a2507e16289c3d7d735d0243f172777d3e6405e5` |
| `final-67/module-lifecycle/qualified-scope.json` | `1cf587948ee0657b3c39c9381f488e6dc61fb02441adb8f2bc7ac42f377a04e0` |
| `final-67/module-publish/module-publication-receipt.json` | `47ef469df281c3ab0f5ba838bed866b48f19c28edd6483f5b2edb1eaf9287ffd` |
| `final-67/finder-drop/16-finder-input-qualified-scope.json` | `47951ffdd603a4c9e391ceac5ac4df843fc59feafbf526d736e2fb4a1ac326d5` |
| `final-67dbc/acceptance-final67/acceptance.json` | `55ff13d5fe5475665f21e13c2623ced4de3041fc210bb878de6fe7187b813b7e` |
| `final-67/private-upgrade/authorization-pending-cache-review.json` | `0ce2a9434facae5f35351566fbd2475800dc1beb6e06cb7f71dd3dff5818c99f` |
