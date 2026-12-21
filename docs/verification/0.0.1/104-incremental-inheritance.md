# 104 的限定增量继承审查

审查日期：2026-11-30。**状态：源码、历史证据及冻结 104 成品资源读回完成；新增集合宿主的业务观察另行记录。本文件不授予完整 104 浏览器现场 PASS，也不改变发行门禁。104 后续被实际反馈遮挡问题阻断，本文件不能作为其正式发行放行。**

## 绑定对象与方法

- 历史正式版本：0.0.0（101），`nearpane-v0.0.0`，源码 `51e81b81f07c683ff26b2f68cb7abdf07932e38e`。
- 本次比较对象：0.0.1（104）源码 `a44ef12f6ccc404814a0082df68f9135f1e64d34`。后续提交若改变下列输入，须重新评估相应范围。
- 比较方法：读取两提交的 Git 文件字节及 `Dependencies/domains.lock.json`；对关键 Riftlet 源文件读取锁定上游 Git 对象并重算 SHA-256；将资源摘要与 101 已安装模块的原始摘要索引逐项核对；重算下列仓库回执的 SHA-256。
- 本审查只读 Git、回执、冻结 Mac 成品与已安装模块的 Info/安装回执；没有 GUI 输入、浏览器操作、profile 写入或权限变更。当前 Browser plugin 对 ChatGPT 的 host authority 拒绝保持有效；未借其他入口绕过。

## 冻结 104 成品的实际字节绑定

读回目录：`/private/tmp/nearpane-v001-private/public-0.0.1-104-a44ef12`。App 实际 Info 声明版本 `0.0.1`、构建 `104`、源码 `a44ef12f6ccc404814a0082df68f9135f1e64d34`、`NearpaneSourceState=clean`、`NearpaneReleasePreset=0.0.1`；与本次源码对象一致。以下为文件内容计算值，不是仅引用打包声明。

| 实际对象 | 本次读回 |
| --- | --- |
| `Nearpane.app/Contents/MacOS/NearpaneHost` | SHA-256 `8646feeb7c1aef8b086bb9e83a5969ea0c10ad32ec046c5755338081cd82e02d` |
| App 签名身份 | `com.holdsnow.nearpane.alpha`；Team `ZB9D4T66QB`；CDHash `34ce498ae3ebef3e2dee554caa533688c8aa7015` |
| App 内 `Contents/Resources/AcceptanceTargetGuard.js` | 13,552 字节；SHA-256 `103df531b7cf576c31c9bce64b8e1deb2411c292c5d1606c9f432091b39161a3`；与 101/current 源码及实际 Info 中 `NearpaneDraftGuardSHA256` 相同 |
| `Nearpane-0.0.1-104-riftlet.zip` | 284,537 字节；SHA-256 `d40d2ce8ace2d038b2a528b312a75c634a2a811e27d3af81a730e89b4d451e6f` |

直接读取最终 104 ZIP 内 `Riftlet.nearmodule/Contents/Resources/Riftlet_RiftletAdapters.bundle/Contents/Resources/` 下的八个文件，逐一与下节 101 `riftlet-install-51e81b8-raw-sha-index.json` 的 `installedModuleFiles` 比较；八项大小及摘要全部相同。未把整个 ZIP、module Info 或签名称作与 101 相同。

| 104 ZIP 内文件 | 字节数 | 实算 SHA-256（亦等于 101 索引） |
| --- | ---: | --- |
| `build56-observation-fingerprint.dat` | 33176 | `ed470481df5373d0e702c87087785235d080fb75b85ea27f1e07408e0357ae52` |
| `build57-observation-fingerprint.dat` | 34888 | `c691e6b7bd848bc8e1fb994aa9efd2dc7419b8b73549c0c1e31eb09499287e8a` |
| `build58-observation-fingerprint.dat` | 35382 | `d05979dfae4b702d907b1f7f50a6312f9d7c25a5c6b484ed493bbfd39d9f6fbb` |
| `build59-observation-fingerprint.dat` | 37339 | `19677788b6a846b2868e0159d8467f9de37544a2ffc24bfd1676b499314580f5` |
| `build60-observation-fingerprint.dat` | 39227 | `3b0e9863be0e542c816f7688f9a880e1a2811e979d33636a611fa8127b76fde6` |
| `build61-observation-fingerprint.dat` | 39480 | `e11bbf207a9649b390944a6024409ba399a638924b0ff4210366c8e0cefdc9c6` |
| `chatgpt-web-20261027.js` | 151055 | `72a7f8174d5eefa3cdcbd466408ebd5a35d236e585bcfc14b330eb3a95bbf995` |
| `legacy-web-observe.js` | 4728 | `9a60f99e806289213e9df8bd9812337ebf58e334cd996679ef3a5de394805848` |

**实际安装状态不可与待安装 ZIP 混用。** 2026-11-30 21:09:06 UTC 只读普通 profile 当前 generation `6ee8ee2b-fae4-456f-864c-24a6a7836517` 的 `Nearpane/Modules/Installed/<id>/install-receipt.json` 与相配 module Info：音乐 `com.holdsnow.nearpane.lyrictile` 为 **104**，archive SHA-256 `9ec8a38d35eebbe03df8675fe4c1065fe9e808b25b149252f3ba4e1b07b818f4`；Riftlet `com.holdsnow.nearpane.riftlet` 仍为 **103**，archive SHA-256 `9c975413786db66ebba675ee88539d817adf2e185e388995aa19d7701c76d464`。因此上述八项是最终 104 下载包的资源证明；该时刻普通 profile 的截图板运行观察须标注 Host104 + 已安装 Riftlet103，不能改称已安装 Riftlet104 验收。

## 历史证据及实算摘要

以下路径均指向原始 101 回执，未改写版本或结果。共同目录为 [`../public-release-0.0.0/automatic-update/2026-11-30/`](../public-release-0.0.0/automatic-update/2026-11-30/)。

| 原始证据 | 本次重算 SHA-256 |
| --- | --- |
| [browser-click-51e81b8-verified.json](../public-release-0.0.0/automatic-update/2026-11-30/browser-click-51e81b8-verified.json) | `38448a7036de27d1c815afd92744476ea0846b31bc60799904eaa9633183d8a3` |
| [browser-drag-51e81b8-verified.json](../public-release-0.0.0/automatic-update/2026-11-30/browser-drag-51e81b8-verified.json) | `3d04bcde43520cc3880cc312de58b79a5717c212b3cff238168aa42c8ca28c52` |
| [permission-recovery-51e81b8-verified.json](../public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-verified.json) | `6f85832532a770ab851dd3f72f5a3473074ff5c5820929adf6d15a8dbbd931ce` |
| [permission-recovery-51e81b8-evidence-index.json](../public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-evidence-index.json) | `ad1138ab88da26f5990388e0d16e3d76cc3448dc35926b80b43ae60b2dc493fc` |
| [public-release-and-install-51e81b8-verified.json](../public-release-0.0.0/automatic-update/2026-11-30/public-release-and-install-51e81b8-verified.json) | `d24920551f0ae8183411a26bef142dd889f035fbe8740cbdad756a9c2fa373a1` |
| [riftlet-install-51e81b8-verified.json](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-30/riftlet-install-51e81b8-verified.json) | `87c10cc9a4da93609c9c91613b8c103a00507a1ab47ab9120bc3b44ffa16bb03` |
| [riftlet-install-51e81b8-raw-sha-index.json](../public-release-0.0.0/automatic-update/2026-11-30/riftlet-install-51e81b8-raw-sha-index.json) | `0a03260a818711307548a4cad7f4091a10a2140eb8dcbe2f13445b0b921370ea` |

点按回执为 `PASS_SCOPED`：在 Microsoft Edge **158.0.4370.45** 的 ChatGPT 新临时草稿中，连续点按两张不同截图后，附件数为 **0→1→2**，最终可见预览为两张，消息数保持零。拖拽回执同为 `PASS_SCOPED`：清空这两张测试预览后，一次原生拖拽产生一张最终可见预览，消息数保持零；其中 `clickReceiptSHA256` 与上表点按回执实算值相符。成功依据是浏览器可见结果；托盘把两次点按附加记为 unknown 的事实仍保留。

两回执的 Host SHA-256 为 `7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b`，live CDHash 为 `129c071964a6c3f9e5f78d0f841c47c497b71b05`。正式发行/安装回执记录的官网 DMG 内 App、`/Applications/Nearpane.app` 具有同一身份，且 `releaseGate` 为 `GO`。这是 101 的可追溯发行身份，不是 104 的身份。

权限回执只覆盖既有 **Nearpane→Music AppleEvents Automation** 开关的撤销、产品拒绝引导、正常重授与播放/暂停恢复，并恢复原播放状态。它对 evidence-index 的摘要引用与本次实算值相符。它不覆盖首次授权、浏览器授权或屏幕捕获权限。

**原始证据边界：** 两个浏览器试验均为 `emptyText: true`，没有证明已有非空草稿文字保持；只覆盖上述浏览器、站点与当时页面。仓库回执列出五份浏览器原始观察摘要，权限索引列出 25 份原件摘要；私有原件不在本次工作区，本审查未重新读取其 DOM/AX/原生内容，也未新观测当前浏览器页面。

## 与 104 源码一致的输入

两版 [domains.lock.json](../../../Dependencies/domains.lock.json) 的 Riftlet 上游提交均为 `51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f`，原始树摘要均为 `26e7c95bb0e2b8588adacd7e97943be93b3d53e1f9b5890b82f5f9f082e05d83`，`files` 的 **103 项摘要映射完全相同**。`resourceRouting`、`riftlet-module-resources.swift` 及三个资源路由补丁也逐字节相同。捕获适配和新 `warehouseCore` 不在这一相同范围内。

| 关键相同输入 | SHA-256 |
| --- | --- |
| 上游 `Sources/RiftletCore/TransferCoordinator.swift` | `2885d6b3d9bc9f21cd63ce760c759a0cf58cbe36377eb4fc0bccae69c6da4246` |
| 上游 `Sources/RiftletAdapters/WebAttachmentAdapter.swift` | `dcb02ecd76bd47e3a39343c0b9a41c7e961ee0534009d73241df14ac4828e08f` |
| 上游 `Sources/RiftletAdapters/ChromeAppleEventsExecutor.swift` | `8b107a975fa5dbd719b46c075794e6897478152ad9c7238d41050fcde164f97c` |
| 上游资源 `chatgpt-web-20261027.js` | `72a7f8174d5eefa3cdcbd466408ebd5a35d236e585bcfc14b330eb3a95bbf995` |
| 上游资源 `legacy-web-observe.js` | `9a60f99e806289213e9df8bd9812337ebf58e334cd996679ef3a5de394805848` |
| [ProductDraftBinding.swift](../../../Sources/NearpaneTray/ProductDraftBinding.swift) | `3ac0afe83563e2929606629d4f1d7607af34d380434e0cd9c7a0eefc33fc9247` |
| [LegacyDraftTargetPinning.swift](../../../Sources/NearpaneTray/LegacyDraftTargetPinning.swift) | `813ce2790ccd160ee00c3184dc4238562bee6ac523fdc8275ac798b399c7398f` |
| [AcceptanceTargetGuard.js](../../../Resources/AcceptanceTargetGuard.js) | `103df531b7cf576c31c9bce64b8e1deb2411c292c5d1606c9f432091b39161a3` |
| [TrayAttachmentFeedback.swift](../../../Sources/NearpaneTray/TrayAttachmentFeedback.swift) | `44133d016792acf6296b37a739ee087073e5167d4555a4797dce7817fd23f5f2` |

前五项已从锁定上游 Git 对象重算，与两版 lock 一致。两份 JS 加 `build56` 至 `build61` 的六份 observation fingerprint，共八个资源，亦与 101 已安装模块索引逐项相符。101 参考资源包原摘要为 `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81`；本文件没有声称 104 ZIP、manifest 或签名与它相同。

另外，对完整源代码段的原字节比较相同：

- `TraySurface.swift` 的 `final class HitView: NSView, NSDraggingSource` 完整类体，3,259 字节，SHA-256 `e6535a68e5912daf4ec6323bfcb568cfbcdd0d33d3950cff9d7917fc9935573e`；包含原生 down/up、拖出 file URL 与 `.copy` 操作。
- `TrayOwner.swift` 从 `static func existing` 到其后 `cancelPresses` 之前的既有构造段（104 中新增 `setDefaultMode` 之前），7,749 字节，SHA-256 `74738a7de502041ccfbc2153af689fc868460be107f475b743d6330e461fbecb`；附加适配器组装未变。
- Music 的 `NativePlayers.swift`、`PlaybackController.swift`、`PlaybackTypes.swift`、`NearpaneLyricsModule.swift` 四个全文件相同。`LyricAppModel.swift` 从 `openAutomationSettings` 到随后 `show` 之前的授权/控制段相同，4,204 字节，SHA-256 `1b8b7629fa16a91c5f759ac2bf10d775a4d16d50c635744ce4d07710c648cd52`。歌词匹配及控制命中区域的改动另行验收。

## 继承裁决与新增边界

可引用 101 的限定结果，支撑未变附加适配器、浏览器程序及原生 file URL 拖出机制的既有行为：两图追加不覆盖、操作不自动发送，以及 Music 既有 Automation 拒绝/恢复路径。无需仅因版本号变化重复完整旧矩阵。

104 改变了 `NSCollectionView` 宿主、连续滚动与生命周期、`beginPress` 的历史资格、`QueueStore.beginTraySelection(... entireWarehouse: true)` 及反馈 epoch。旧回执不能单独证明新宿主的命中和焦点保持、过期历史点击/拖拽或新反馈的视觉状态。这些应由本轮针对改动的原生观察与业务回归补齐；源码相同本身也不证明当前浏览器服务状态。

### 首次启动、系统截图收录和窗口避让的逐项边界

| 范围 | 可核验的旧证据与当前输入关系 | 可继承范围及缺口 |
| --- | --- | --- |
| 首次启动不请求无关权限 | [101 最终 DMG 干净安装/正常启动/退出/重启回执](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/clean-install-46276536647-verified.json)，SHA-256 `1b2c35256c3ea878ede8c8eaedb6638f3cb3099f4377afffd0ce7f11071dfaa3`，原结果 `PASS_CLEAN_INSTALL_START_RESTART_INDEPENDENTLY_VERIFIED`。101→104 的 `EmbeddedModules.swift`、`HostSession.swift`、`Modules.swift` 全文件相同；生产 `NearpaneApp.swift` 差异仅菜单图标/标签，另外的差异在 DEBUG 原生验收入口。`PublicReleasePreset.initiallyEnabled` 仍仅音乐，moduleIDs 仍仅音乐/截图。 | 可继承原普通启动/默认模块路径的限定行为，结合当前成品实际 `NearpaneReleasePreset=0.0.1`。104 实际 App Info 无 `NSMicrophoneUsageDescription`、`NSSpeechRecognitionUsageDescription`、`NSServices`，无 `Contents/XPCServices`，实际官方目录仅两模块。这不是 104 新系统账户/TCC 首次授权的现场证明，也不覆盖所有权限弹窗排列；Music 撤销/恢复仍仅限上文旧回执。 |
| 系统截图在明确授权目录的收录 | [7f1a316 / build101 实际收录回执](../public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)，SHA-256 `be86780251375bf81ad95265cca2615bf9b0eeffda5013a9c713d6100dcd4fab`：两张系统窗口截图进入自选任务目录后均入库，原图/私有副本 SHA、尺寸与截图元数据匹配。该旧候选结果被 [101 正式前汇总](../public-release-0.0.0/automatic-update/2026-11-30/release-preparation-51e81b8-summary.json) 限定引用，不能称为重新在 51e/104 执行。`TrayCollection.swift`、目录授权绑定及上游 `CaptureService.swift`/`CaptureSourceBinding.swift` 保持原字节；新 QueueStore 补丁只扩展 `beginTraySelection`。 | 可继承目录身份授权、系统截图识别和连续入库机制。原回执第一张的完整 capture 命令/exit 未留存，第二张明确为原生 `screencapture -x -l` exit0；两图入库/哈希证据均在。未覆盖普通全局快捷键/默认目录、104 新可见期限/历史 UI 或交互截图后端；这些不从此回执外推。 |
| 普通窗口避让及停用/退出恢复 | [7f1a316 / build101 自有窗口回执](../public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json)，SHA-256 `6510682baab254d77c94922c71d900f3e8075899e0baebf43817f258a1abb2df`，原结果 `PASS_SCOPED_OWNED_ORDINARY_WINDOW_ENABLE_DISABLE_REENABLE_AND_NORMAL_EXIT_RESTORATION`。已观察自有普通窗原位→避让→停用恢复→重新避让→正常 Host 退出恢复，恢复 journal 清空。`ManagedWindowBoundary`、`PublicBoundaryPolicy`、`PublicBoundaryAvoidance`、`BoundaryChangeTracker`、`WindowPermissionProbe`、`HostSession`、`EdgeWindowController` 在 7f→51e→104 全文件相同。 | 可继承此一自有普通窗口的避让/恢复控制及原有退出链。V2.3 `Layout.swift`/`WorkbenchVisualPolicy.swift` 已改变边距和占用范围，旧 R0/R1 坐标不能证明新 6/4/8pt 几何或任意应用/多屏/四边避让；新原生布局画面也不等同于真实普通窗口恢复验收。 |

上述关键输入的实算摘要：`EmbeddedModules.swift`=`2888a80545d70f12e82eb9700c28e2115558edf26a25200ad9627c42d4ae5b27`；`TrayCollection.swift`=`fc0c170e25dda9cee2cf69fb78e754fca9097e22b819d17515b1c23fd63b2138`；锁定上游 `CaptureService.swift`=`c12e276116d212f159648b058abe1a038ea3f9aa83ce85c0888dae892408769b`、`CaptureSourceBinding.swift`=`7c0ee4188816ce57b4c6179968374263158ac5088ace8e6c09a8783a7f817b1a`（均从实际 Git 对象重算）；`ManagedWindowBoundary.swift`=`6642c2513dcd7505130bf9784169855f4d80a7ef538509466d57f301fbe897b3`；`PublicBoundaryAvoidance.swift`=`f168263e3155283a732e178ae487a7e577c435ca84a399a6a077b027d80360b9`；`EdgeWindowController.swift`=`674557d3d13faedc7f8339d29a07c0bea59072a161f5008f551b2e1ab1825a47`。

### 103/104 已有原生证据的准确身份

103 源码 `6a071f0508daa27f9b3adbf54bce47a9f31ba0e6` 的原件 `/private/tmp/nearpane-v001-private/native-6a071f0-mac-01/receipt.json` 本次实际读回为 **PASS/61**，SHA-256 `cc701d36a14abdb89a17c876398ca6d63e8db65e1b52561a5a006e5f7269c689`；visual 为 **PASS/23**，SHA-256 `e8f6db515eb34b59f6bb5466f7e2d27a39598257e0d32e6e05e867cf6ce9d374`，与仓库 [103 签名候选记录](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/6a071f0/signed-candidate.json) 引用相符。但原 `runner.json` 明确为 candidate-only native verification，source binary SHA `f693f26578315bb4076b077c90ff0b4c4317b616926cf716824a99cb6a937182`；不能将它改称签名 103 或最终签名 104 普通 profile 的业务现场。6a→a44 的捕获适配、目录收录及几何源码未变，TrayModule/Surface 的反馈行为和音乐控制命中另有改动。

此外，本地 `artifact-a44-focused/native/` 已有准确 a44 的新原生证据：`receipt.json` **PASS/61**，SHA-256 `8ff009771d9d0f64072ff5fecde87853655dc5ade45d425d0cc191c4d3a1c604`；`visual-receipt.json` **PASS/35**，SHA-256 `68feebe345e20ad9a3556bd0cd9ec8cdda0bd45e6a70683be881100df8cfa5d3`，包含实际菜单弹出。`runner.json` SHA-256 `9994b81423fc39d4f2c1b9bc864f4d871b7fe62db56e12f280ba8e27cbc1ee28` 仍明确 candidate-only，source binary SHA `e90a796173472a3d6e2a6a3d3c21fb9f881fab45f7e07182bc10351b1438b5d2`。窗口/区域/全屏真实输入和成图、新布局与菜单已有本轮来源，无须冒用 101 捕获后端结果；visual scope 是临时隐藏 Dock、隔离歌词夹具，不能证明普通 Dock 下的真实播放器/避让。上述原件须随当前发行证据归档，且不覆盖新发现的附加失败反馈遮挡。

### 自有夹具的最少新增观察（计划，尚未执行）

建议只增加一段历史点击和一段原生拖拽，使用两张不同哈希的自有 PNG，并保留当前用户资料隔离。记录实际受测源码、App/夹具进程身份与原始证据哈希。

1. **同一历史行的真实命中。** 让一张图正常到期退出默认区，再实际滚入历史；原生画面应显示对应原比例缩略图且没有截图入口。记录可见项的 asset ID、visibility revision、实际视口/命中矩形。真实 down/up 命中该项后，观察既有选择链产生一次、且仅一次对应 asset 的 transfer 请求；不能用 AXPress 或直接调用 `beginPress/finishPress` 代替原生事件。
2. **点击的业务及焦点结果。** 在隔离的现有测试注入边界使用可记录请求的自有接收器，核对其收到的 asset ID/PNG SHA 与可见图相同、没有重复请求、原图片仍可从仓库读取；记录接收器原有文本/附件标记及前台焦点是否保持。该接收器只能证明当前集合→选择→请求链，必须标注测试适配器与实际成品/DEBUG 构建范围。普通原生接收器不实现正式 ChatGPT 页协议，不能直接替代浏览器适配器现场验收，也不能扩展正式允许目标来使它成功。
3. **同一历史图的实际拖出。** 从可见历史缩略图真实按下、移动并松开到自有原生 drop view；由接收端读取实际拖拽 pasteboard 的 file URL，打开文件并记录 PNG SHA/尺寸、一次接收及 `.copy` 结果。检查拖拽取消了待完成点击，未额外产生附加 transfer，源文件/队列资料仍存在；既有接收内容保留。只构造 `NSItemProvider`、查看 AX 树或观察鼠标轨迹不能算接收成功。

这三项组合保护新增集合宿主和历史语义；通过后可与原样保留的 101 浏览器适配器证据组成限定增量判断。自有夹具中的文本保持不能改写为 ChatGPT 非空草稿保持；新签名 App 的原生拖拽和同源码 DEBUG 点击观察也须分别注明，不能互换身份。

## 仍需另行记录的观察与门禁

- **成品绑定已完成，业务观察仍按真实对象记录：** 新增历史点击/拖出/反馈的回执与画面哈希、受测 Host 与已安装模块的组合，以及发行负责人最终判定需另外保存。不可把本节新增 ZIP 字节证明替代模块安装/运行结果，或把当前混合 Host104/Riftlet103 观察标作已安装 Riftlet104。
- 实际 104 附加失败后回最新端的长反馈覆盖入口，是新的产品缺陷；保留原始失败记录，修复版本必须对这一变化补验。旧适配器继承不能免除此项，当前 104 仍为 HOLD。
- `public-release.py::validate_acceptance` 要求当前候选顶层 source/Host SHA、完整检查集合及每份引用证据的实算哈希。它允许同一判断引用多份证据，但文件哈希校验不自动证明业务结论；旧证据保持原身份，由当前增量评估解释其适用范围。
- 不修改门禁，不将 101 回执改标为 104，不把本文件或旧浏览器结果称作完整 104 浏览器现场 PASS。受本次变更影响且尚未观察的行为仍须明确标为待验。
