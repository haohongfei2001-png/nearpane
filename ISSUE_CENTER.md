# Nearpane 当前问题中心

**职责：** 本文件是唯一的当前状态、优先级和下一步工作入口；不再重复存放长篇巡检日志。
**状态基准：** 2026-12-12；Stable 0.0.12（132）开发线；PR #70，分支 feature/stable-012-continuity，本次整理基线 HEAD 4393f15d8767b1ec41f0d9a3ab55b7fea9707353；整理提交 5f69027e579fc0297e7722e818435265ca045575。
**版本边界：** PR #70 已合并，0.0.12（132）已公开发行，发行提交为 8d66e76；c53f2dd 的三条实包装机/升级路径已通过，旧 fdc471f 保留历史证据。PR HEAD、签名候选和巡检 ad-hoc 构建是不同身份，不得混用。
**完整证据：** [ISSUE_HISTORY.md](ISSUE_HISTORY.md) 保存原始 3,554 行问题中心、完整历史记录和原始证据链接。本次没有删除任何问题记录或证据。

## 0. 0.0.12 发行范围裁决（2026-12-12，所有者明确要求）

冻结产品源码 `8d66e76e8fd306e0ab379a396dff234b88815670`，不再为 0.0.12 增加其他业务修复。正式签名、公证、安装、更新安全及已保存资料保留为本次发行重点。其余未闭环问题、历史崩溃根因、长时巡检、实体多屏、台前调度和签名业务复验移交 0.0.13，保持原问题 ID、优先级及未验状态，不作虚假关闭。0.0.13 的新设计方向不进入 132 产品。此裁决是本次版本范围决定，不是将来版本的通用发行规则，也不降低签名、更新真实性或资料保护要求。

**0.0.12 正式发行裁决：** 已公开冻结的 132 Host 及模块安装包，Release 标签绑定 `8d66e76`，四项公开资产逐字节读回通过。按所有者限定的发行范围，沿用已验证的未改动更新机制与最新签名新装证据，部署原生产公钥签名的 132 更新清单。首次立即安装测试因 runner DNS 被阻断，[原始回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848393858/artifacts/16557846128)保留。后续隔离源复测结果见第 1 节 P0 条目。其余未关闭的业务问题移交 0.0.13，不影响本次范围裁决；详细签名与发行证据见 [UPDATE-RELEASE.json](docs/release/0.0.12/UPDATE-RELEASE.json)。

## 1. 当前未关闭的 Stable 问题

下表只列仍需修复、验证或完成发行验收的事项。源码测试通过、某次未复现或单一候选通过，不自动等于问题关闭。

| 优先级 | 问题编号 | 当前判断 | 下一步关闭条件 |
|---|---|---|---|
| P2 | **NP-013-MODULE-RECOVERY-SWITCH-001** | **已确认（工程候选）**。0.0.13（133）`51ccc28d2309e53c81920c591ab7e52113d6969c`，ad hoc ZIP `a4ade0d06e62f0973f168f53966281d70088435acbb0f23045b24095610d6584`，隔离 macOS 26.7.3 arm64，普通单屏桌面。从文件板点音乐，让「获取完整应用」提示出现，再点仍然可见的记事本按钮。预期一次点击切到记事本并可输入。两次试验中系统命中记事本按钮，均仅关闭提示，等待一秒后仍显示文件板，第二次点击才打开记事本并写入标记。前后各一次无弹层对照均一次点开并可输入。此问题影响从模块故障返回工作的操作；正式签名版在同类恢复状态下的行为待验。[四组对照、命中、输入与原图](https://github.com/haohongfei2001-png/nearpane/actions/runs/48991379451/artifacts/16623748135)。  0.0.13（133）55381d5 工程 ZIP，普通桌面。同一路径在 51ccc28 两次都需要再次点击；现在音乐恢复提示打开时，第一次点击记事本 2/2 即切板，1 秒后仍可编辑；无提示对照 2/2。直接点击提示外已打开的记事本文字区，提示关闭，输入恰好一次且原文完整。当前工程包在该路径未复现，签名发行包待验。[同包命中、截图及文本回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003629563/artifacts/16629795391)。 | 初步定位在按钮板的恢复 popover 与领域选择之间，外部点击收起提示后，目标选择未生效。建议同次操作完成关闭提示与切板，点击板外空白仍只关闭提示。验收比较有／无提示两条路径，逐次核对一次真实鼠标命中后的编辑器与输入，防止重复派发。[按钮板恢复弹层源码](https://github.com/haohongfei2001-png/nearpane/blob/51ccc28d2309e53c81920c591ab7e52113d6969c/Sources/NearpaneUI/DomainButtonBoard.swift) |
| P2 | **NP-013-AX-GRANT-OCCLUSION-001** | **旧包已确认遮挡；ce618040 长记事本路径已能直达系统开关，授权后恢复待验。** 0.0.13（133）`4187142c`，ad hoc arm64 工程 ZIP，macOS 26.7.3，1024×768 单屏普通桌面。保持右侧文件呈现板展开，从 Nearpane 设置打开辅助功能权限页面，再点系统提示中的 Open System Settings。预期能直接点 Nearpane 行的开关。实际系统设置中该行名称可见，开关所在列被文件板遮住，坐标 (825,292) 命中 Nearpane 的 `Keep.txt` 文件按钮。用户需先处理遮挡才能继续；本次停在命中检查，授权状态未改变。[截图及命中记录](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16593585201)  **第 55 批回归：长记事本路径在 ce618040 未复现遮挡。** 单屏 1024×768、macOS 26.7.3 arm64，0.0.13（133）ad hoc 工程 ZIP，SHA-256 72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9。粘贴 45 行并读回末行，从全屏设置进入辅助功能，点「允许…」再点系统 Open System Settings。原遮挡点 (825,292) 此次直接命中系统 Nearpane 行的关闭开关。一次点击弹出带 Cancel 和 Modify Settings 的管理员密码框，无需手动收起侧栏；返回后应用仍显示尚未授权。此后 TextEdit 的 AXFullScreen 经 false→true→false，三次全屏画面可见右侧竖向按钮板，系统命中四个领域按钮；未执行领域点击，也未完成宿主授权。首轮编辑器中点只命中 AXScrollArea 已单列。原文件板情形、管理员授权后恢复、多屏均待验。[长笔记、系统开关、确认框及全屏前后回执 16618176530](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977079872/artifacts/16618176530)。  **第 56 批已验证取消权限确认后可回原笔记续写。** 0.0.13（133）ce618040 ad hoc 工程 ZIP，macOS 26.7.3 单屏。侧栏输入 45 行并读回末行，打开系统权限面板，在 (825,292) 点 Nearpane 开关，随后在 (512,525) 实点系统设置的 Cancel 按钮。返回时原侧栏编辑器可见、原文末行标记存在，宿主仍显示尚未授权；在可见正文点命中后追加测试文字，原标记及新文字均读回。TextEdit 单屏全屏和退出由系统 AXFullScreen 读回；管理员同意授权后的恢复仍待验。[系统取消、返回续写与全屏画面 16619922997](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16619922997)。 | 第 47 批同包再次命中遮挡：系统开关 (825,292) 首次命中 Nearpane 记事本正文，点击文件按钮后同一点改为命中文件 `np-transfer-4c6c46b0b8.txt`。此次是切换呈现板，未收起原板。影响至少涉及记事本和文件两类呈现板。[截图和两次命中](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16596709964)。同包短笔记对照：编辑器高度 94 点时开关可见，鼠标实点 Nearpane 系统开关后 macOS 弹出管理员密码确认框；此时应用仍无授权。可见遮挡取决于板面实际占用高度。隔离 runner 未提供管理员凭据。[短笔记与系统确认框](https://github.com/haohongfei2001-png/nearpane/actions/runs/48930198342/artifacts/16597717485)。长笔记复现与恢复已成对核实：从侧栏编辑器粘贴 45 行并读回末行标记，打开系统设置，(825,292) 命中 Nearpane 正文；在按钮板再次点击当前「记事本」，同一点随即命中系统 AXCheckBox（关闭），点击后系统弹出密码确认框。临时绕行可用：再次点击当前展开板的按钮，再点系统开关。正式验收仍需覆盖有管理员凭据时授权并返回应用。[成对截图、命中及系统结果](https://github.com/haohongfei2001-png/nearpane/actions/runs/48930433729/artifacts/16596993675)。初步定位为展开的呈现板浮在系统设置右部。建议跳转权限页时临时收起或避让，返回后恢复；验收应在相同小屏上从应用入口完成授权和返回，再换宽屏核对。 |
| P0 | **NP-010-QUIT-UPDATE-BLOCK-001** | 新签名 c53f2dd：129→132 立即安装与 Sparkle 自行重启实包通过，读取原笔记和模块选择，新版正常退出；公证 DMG 新装流程通过。c53f2dd 正常退出安装也通过。8d66e76 的两个升级回执已与公开 ZIP 核对为同一 SHA-256。隔离 HTTPS 源下，129 [立即安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848393858/artifacts/16558044589)（AXPress）由 Sparkle 自行重启，[正常退出安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848399900/artifacts/16558428052)后手动重开，两路均读回原笔记和模块选择。[公证 DMG 新装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848407520/artifacts/16556268801)重开保留配置，DMG 摘要与公开资产一致；132→后续版本、公网分发及历史 127 拒绝退出的具体 guard 尚未验证。 | 用真实签名宿主覆盖自动重启、主动安装、取消后普通退出、失败重试、资料恢复及历史 127 故障条件；保留签名、公证和用户资料。 |
| P1 | **NP-TRAY-DRAG-CRASH-001** | 旧版正式宿主发生过 malloc 堆损坏；首次破坏内存的位置仍未定位。132 的拖动、原件身份和独立接收测试通过，不足以证明历史崩溃根因已消除。 | 在真实签名宿主定位首次无效写入或释放；覆盖拖动期间刷新、取消、拒收、源替换和连续拖动，并核对宿主、接收端、原图与队列状态。 |
| P1 | **NP-010-NOTE-BODY-VISIBILITY-001** | 历史上出现过仓库记事本正文单帧被空白窗口遮挡；后续样本未重现，但原始单帧仍缺同一时刻的完整窗口栈配对证据，根因未闭环。 | 取得同一时刻的原始画面、WindowServer 窗口栈、AX 命中和进程身份，区分真实遮挡、短暂绘制与采集误差。 |
| P1 | **NP-011-AVOIDANCE-JOURNAL-001** | 日志边界修订已进入 132；c53f2dd 签名实包立即安装、自动重启及新版普通退出通过。非正常终止重开、旧日志兼容与长期异常恢复仍待专项验收。 | 验证自动重启、非正常终止后重开、旧日志兼容及恢复记录回收；不得丢弃身份未知或仍存活窗口的恢复义务。 |
| P1 | **NP-MODULE-REMOVE-001** | 正常卸载、确认和资料保留已通过 #69；dd7ed46 修复自动安装与显式卸载竞态、标记写入失败回退，c53f2dd 的独立 Core 33 项及 Stable 原生 777 项通过（含两种竞态、不可写目录、重启、重试）。仍待最新签名实包故障注入，不先销项。 | 对父目录不可写、部分删除、进程中断和重启逐项故障注入；证明状态一致、可安全重试且不误删用户资料。 |
| P1 | **NP-010-LIBRARY-AVAILABILITY-001** | 零内容入口不再跳设置的源码回归通过。第 37 批补证：安装失败的音乐模块仍占据仓库，已确认偏好与实际安装状态混用；本轮已修改仓库资格判断，并新增零有效仓库、仅文件、停用文件及启用偏好不变的原生回归；正式 132 的零仓库与单文件入口已实测。8d66e76 [公开签名公证 ZIP](https://github.com/haohongfei2001-png/nearpane/actions/runs/48852001268/artifacts/16559829801)，macOS 26.7.2 arm64，24 次系统鼠标命中、15 张画面。停用已安装的音乐后，两次进入仓库均显示空态；只启用文件进入文件仓库，再停用文件返回空态。停用记事本时两次打开只读历史均读到原文，点“完成”能返回，重新启用后正文仍在。该路径与旧开发包的音乐安装失败分开判断。[同 SHA 原生测试](https://github.com/haohongfei2001-png/nearpane/actions/runs/48846655251/artifacts/16556329663) 778 项通过。c53f2dd 历史签名包不包含此项修改。安装失败但偏好仍启用的实包路径、主档及备份均不可读时的提示仍待验证。 **本轮源码审查确认的资料保护缺口：** queue.sqlite 不存在但 media 原图、captures 暂存图或 SQLite WAL/SHM/journal 仍存时，原探针返回 empty，启用模块可能创建空索引。开发候选 [eef7532](https://github.com/haohongfei2001-png/nearpane/commit/eef7532985a509592f01749739b1f4f65fa5c9b4) 已改为保留入口并提示不可读取，持有独占锁后二次核查索引，拒绝为遗留资料建立空索引；正常空目录和 instance.lock 不误判。授权 Mac 独立临时目录的实际探针测试覆盖五类遗留物和无资料目录，原字节保留且未创建 DB；完整 QueueStore/模块启用回归待云端。没有证据表明该风险已造成用户原资料丢失。 | 验证零内容入口、停用后的只读历史、主档损坏与备份恢复；读取失败必须与空资料明确区分，不得触发模块自动启用或写入。 |
| P1 | **NP-AVOIDANCE-CROSS-DISPLAY-001** | 单屏几何、全屏和虚拟显示器断开样本已有证据；实体多显示器、真实拔插及不同显示器缩放组合尚未完成验收。 | 在实体多屏环境验证窗口归属屏、预留边缘、跨屏窗口、拔插和恢复；不得以虚拟屏测试替代实机结论。 |
| P1 | **NP-011-OFFLINE-MODULE-001** | 隔离安装目录中 13 个旧包的完整性校验通过；真实签名宿主升级后断网启动的端到端验收仍未完成。 0.0.13（133）`4187142c` 的 ad hoc 公共预设工程包实点下载截图模块后显示「当前版本的模块安装包暂不可用」并提供「重新下载」；同一界面音乐模块提示官方签名校验失败。两个入口的提示与条件应分别验证，签名正式用户影响待验。[133 工程包模块页](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591418960)。 第 46 批在同一安装上实点两类重试。截图「重新下载」仍显示当前版本模块包不可用；宿主未内置 Riftlet，清单指向 133 专属远端包，同源码将 HTTP 404/410 映射成这条提示。音乐「重新安装」仍显示官方签名校验失败。内置歌词 ZIP 的 56,267 字节及 SHA-256 `1d0108020c21eedcf8b72bfaac2ed94cbf38f0ed1b9cf7960c443e171e1d52d0` 与清单一致。解包后 `LyricTile.nearmodule` 外层 CodeDirectory flags 为 `0x10002`（ad hoc），CMS 签名为 0 字节；宿主[验签条件](https://github.com/haohongfei2001-png/nearpane/blob/4187142cb509d009eb0bf83826f0264d98ca07a0/Sources/NearpaneCore/OfficialModules.swift#L526)要求指定团队的 Developer ID 证书。因此当前宿主反复安装此内置包无法恢复，正式签名候选仍须另验。建议分别验收发布资产可达性、签名宿主中预装的可用性，并让随附包验签失败后的可见操作与「重新获取完整应用」提示一致。[实点及结果](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16595015431) · [同 SHA 制品和清单](https://github.com/haohongfei2001-png/nearpane/actions/runs/48911633457/artifacts/16590493310) 第 53 批沿侧栏提示前往模块页，两次鼠标命中音乐「重新安装」，切到设置再返回仍提示随附模块的官方签名未通过验证；再次点侧栏音乐仍显示未安装。该工程包无法进入播放与歌词流程。[两次重试及返回画面 16613545449](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16613545449)。 **P2 已确认，工程包恢复指引前后不一致。** 0.0.13（133）`ce6180401a4b72774210e6288b0ff55ae23143a3`，macOS 26.7.3 arm64，ad hoc 工程 ZIP，SHA-256 `72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9`。实点侧栏音乐后提示去「模块」中「重新安装」，模块页只提供「获取完整应用」。点击实际链接进入 Safari，地址栏为 `https://nearpane.com/#download`，返回后仍是该链接。旧候选可反复重装的操作已移除；新候选的侧栏仍指向不存在的操作，用户需要自行判断如何恢复。侧栏[固定提示](https://github.com/haohongfei2001-png/nearpane/blob/ce6180401a4b72774210e6288b0ff55ae23143a3/Sources/NearpaneUI/DomainButtonBoard.swift#L126)与[模块页分支](https://github.com/haohongfei2001-png/nearpane/blob/ce6180401a4b72774210e6288b0ff55ae23143a3/Sources/NearpaneUI/ModuleManagementView.swift#L288)不同。建议两处按同一安装状态提供动作；分别验收首次下载、可重试失败和内置包验签失败时从提示到下一步的文字及点击结果。正式签名版本发生条件待验，未安装下载到的应用。[同包前后画面、系统命中与 Safari 回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48969281286/artifacts/16614242978)。  **第 58 批启动对照**（0.0.13/133，`51ccc28d` 工程包）：音乐板入口已把旧包 `ce61804` 的「在模块中重新安装」改为说明随附模块验证失败，画面显示「获取完整应用」。两包均由 AXPress 打开弹层并读回截图；此处只确认提示与恢复入口可见。实际点击后的浏览器落点、安装及歌词播放需独立取证，正式签名包仍待验。[新版原图与回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16623260395)。  0.0.13（133）工程 ZIP 51ccc28，音乐板实点「获取完整应用」后，Safari 地址栏复制回执为 nearpane.com/#download，返回 Nearpane 可见模块设置。截图未证实下载页面完成加载、安装或播放。[Safari 地址栏、输入及返回截图](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995241477/artifacts/16625277855) | 用正式签名升级包，在断网、已启用、已停用和已卸载状态下验证模块启动、签名拒绝及资料保留。 |
| P1/P2 | **NP-FILE-IMPORT-001、NP-FILE-AUTO-IMPORT-001、NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001、NP-011-FILE-STALE-URL-001、NP-011-FILE-VERSION-LABEL-001** | 132 的收录、迟到回执和原生副本预览回归已通过；第 36 批真实 Finder/Chrome 验收已有实际收件和摘要一致证据，第 39 批正式签名 8d66e76 再次核对单选、双选与重复双选拖入 Finder 的收件摘要，Chrome 原有草稿在九次投放后保留（[原生回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16563950090)）。同为 0.0.13（133）的后续工程包 `ed6f4e07e88d35e92ca7914fde02e2527822e26a`（应用 ZIP SHA-256 `4ab633e285d21a087933dbf9d32e6dd84968fca7c696fbd4f5e30a5d492e8232`）删除了额外的本进程拖放数据表示。macOS 26.7.3 arm64 普通桌面实测，从仓库图标、行名及全选三件拖至 Finder，接收文件逐一与原件摘要相等；双选两件、再次拖出两件也逐项相等，原件保留。`6923dc9a` 的摘要异常在该包上述路径未复现。第 45 批同包补测（`4187142c`，公共预设 ad hoc 工程 ZIP）已验证原址替换：收录三件后保留原件，在三个源路径分别放入同名不同内容文本。仓库图标拖出一件、行名拖出一件、全选拖出三件，Finder 五份收件分别为 48 或 49 字节，逐件完整重算的摘要都等于收录时数据、均异于替换文件；源路径中的替换件保留。原首段巡检中断记录保留，独立补测与第二段并行，额外计入本批 0 秒。[完整收件字节、端点命中及截图 16591207279](https://github.com/haohongfei2001-png/nearpane/actions/runs/48916598331/artifacts/16591207279)。[单件与三件](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588017654) · [重复双件](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16587688016)。不同身份、回投及迟到回调边界仍须按原条目分别销项。 第 48 批 4187142c 候选中经 Finder 逐件放回两个原文件，摘要与原记录 ID、重启后列表和 Alpha 预览正确。[同包放回对照](https://github.com/haohongfei2001-png/nearpane/actions/runs/48935377968/artifacts/16600121054)。 第 51 批在 0.0.13（133）4187142c 的 ad hoc ZIP 实测，侧栏同路径三份等长 report.txt 分别显示 #D57860、#8268CF、#A887BC，原件移走、正常退出重开后各短码与 UUID 保持，分别拖给 Finder，3/3 摘要匹配对应版本。旧版「交付前标签完全相同」在此路径未复现。短码只标识记录，未说明版本先后。不同来源目录及同名父目录的两个版本在侧栏分别显示来源，交付字节与所选版本相符（[不同父目录 16607686205](https://github.com/haohongfei2001-png/nearpane/actions/runs/48952262016/artifacts/16607686205)、[同名父目录 16606689746](https://github.com/haohongfei2001-png/nearpane/actions/runs/48952470063/artifacts/16606689746)）。同包在 macOS 26.7.3 普通桌面另测同路径等长的三个版本。首次试跑在点中行后过早读取工具栏，未执行移除（[16607851600](https://github.com/haohongfei2001-png/nearpane/actions/runs/48953030159/artifacts/16607851600)）。补测重新导入三版并移开源文件，退出重启，进入文件仓库搜索 report。点「选择」后再点中间版本的行中心，画面高亮并读回「已选 1 项」，点移除后只有 #B4BCBA 消失。离开并返回后搜索词和另两个 UUID 均保留，分别拖给 Finder 的两个 report.txt 完整摘要与第一、第三版各自匹配。此路径的标签、筛选后单选移除及剩余版本交付均未复现混淆；短码能否让用户在未记住编号时认出修改先后，仍待验。**P2 体验建议（查找行为已确认）：** 0.0.13（133）4187142c、上述 ad hoc 工程 ZIP，隔离 macOS 26.7.3 arm64。重新收录同路径三份同名文件、移开源文件、重启。仓库输入 report.txt 得三行；输入其中一行显示的 #A6D014、去掉井号的 A6D014、或来源目录 Reports，均显示「没有匹配的文件」；无关词同为零，恢复文件名即恢复原三个 UUID。用户即使记下短码，也得重新找出全部同名文件再逐行辨认。建议同一搜索框支持可见短码与来源字段。定位于 [FileArchiveIndex.swift 的文件名匹配](https://github.com/haohongfei2001-png/nearpane/blob/4187142cb509d009eb0bf83826f0264d98ca07a0/Sources/NearpaneTray/FileArchiveIndex.swift)，当前只对 lastPathComponent 匹配。验收可用同一组三件，带或不带 # 的完整码各精确返回该件、来源返回对应集合，清除查询恢复原序。[六次系统输入和独立读回 16608595738](https://github.com/haohongfei2001-png/nearpane/actions/runs/48953722853/artifacts/16608595738)。各专项与主轮并行，额外计 0 秒。[选择、移除前后及收件原图 16607359854](https://github.com/haohongfei2001-png/nearpane/actions/runs/48953289058/artifacts/16607359854)。[原图和三个接收目录 16607965804](https://github.com/haohongfei2001-png/nearpane/actions/runs/48952717010/artifacts/16607965804)。 第 52 批同包在 macOS 26.7.3 普通桌面将 Alpha、Beta 两份保存副本从 Finder 废纸篓放回，按原 UUID 重开后预览 Alpha。将 Alpha 的源文件移走，在同一路径写入不同内容，再从仓库分别拖出两份。两处 Finder 接收文件逐件重算 SHA-256，Alpha 等于原收录值 5788a2b4…，原路径替换件仍为 c58dda42…，Beta 对照一致。同目录备份保持，未复现错交。首段专项因遇到非本组文件停在删除前，独立隔离桌面已补测；并行专项另计 0 秒。[放回后交付](https://github.com/haohongfei2001-png/nearpane/actions/runs/48957818378/artifacts/16609402535) · [替换源路径对照 16610411484](https://github.com/haohongfei2001-png/nearpane/actions/runs/48958248628/artifacts/16610411484)。  **可见短码和来源查找的旧现象在新版候选未复现。** macOS 26.7.3 arm64，0.0.13（133）ce6180401a4b72774210e6288b0ff55ae23143a3，ad hoc 工程 ZIP（72e659a8…b60aa9）。同一源路径依次收录三份 report.txt，移走原件、退出重开。用文件名搜到三件；输入中间版本显示的 #ACAC24 和 ACAC24 均只返回原 UUID ACA6607C-C2F3-4995-BDBE-696C2A935C24；输入来源目录 Reports 返回原三件，无关词显示「没有匹配的文件」，恢复文件名后三件再次出现。与旧包 4187142c 在相同路径的零匹配不同。签名发行包与从筛选行实际交付仍待验。[六次查询、系统输入和九幅原图 16617086095](https://github.com/haohongfei2001-png/nearpane/actions/runs/48974435634/artifacts/16617086095)。  **P2 体验建议，同分钟版本的显示已核实。** 上述 ce618040 同一收件组内，三次导入的系统单调时刻分别为 152.599、158.361、164.045 秒。查 report.txt 后仓库三行均显示「2026年12月12日 下午12:31」，名称与来源也相同。侧栏从左上开始顺次是第一、第二、第三版，仓库自上而下则是第三、第二、第一版。短码能定位已知版本，但在这张常态画面里不能从码本身判断「刚刚修改的那份」；尚未观察到实际错交。建议仅在同名同源且分钟相同的组给出可读的收录先后（例如最新标记或精确时间），保留原有托盘顺序。验收让用户在未预记短码时选出最后一份并向 Finder 交付正确字节。[仓库行时间格式](https://github.com/haohongfei2001-png/nearpane/blob/ce6180401a4b72774210e6288b0ff55ae23143a3/Sources/NearpaneTray/FileTrayModule.swift#L1119) · [带三个版本的同屏原图 full-name.png 与导入顺序](https://github.com/haohongfei2001-png/nearpane/actions/runs/48974435634/artifacts/16617086095)。  **第 56 批实际交付已验。** 0.0.13（133）ce618040 ad hoc 工程 ZIP，macOS 26.7.3 arm64。移走同名原件并重启，输入 #0F8CF9 精确找回第二版，再输入不带井号的小写 e4e525 找回第一版。从两条筛选行分别实际拖到独立 Finder 目录，report.txt 的 SHA-256 分别为 432682dd…4e4bf、63ab321b…40573，与各版收录时摘要完整一致。每次离开并返回仓库，查询文字及唯一结果 UUID 均保留。本例已验证已知短码至真实收件；同分钟仅凭界面识别最新版本仍待改进。[筛选行、Finder 端点、收件摘要和返回画面 16619292661](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16619292661)。  **新版实测：最新版本已能辨认，侧栏短码仍会截断。** 0.0.13（133），源码 `51ccc28d2309e53c81920c591ab7e52113d6969c`，ad hoc ZIP（a4ade0d0…d6584），隔离 macOS 26.7.3、1024×768 普通桌面。连续收录同一路径的三版 report.txt，移走原件后退出重开。仓库实际显示 3:19:39、3:19:44、3:19:50，并仅在第三版 #A8F4B3 显示「最新」；侧栏与仓库标记一致。搜索 report，删除第三版、返回，两个表面均把第二版 #8845A0 标为最新。两份幸存版本从侧栏投放到不同 Finder 目录，实际内容分别与第一、第二版摘要完全一致。**仍有 P2 显示局限**：相同宽度下旧版卡片能完整显示六位码，新版卡片加上「最新」后，两张原图分别仅显示「#A8…」「#88…」。用户可凭最新标记识别文件，但不能直接照看侧栏抄录完整短码；仓库及 AX 仍可读全码，悬停待测。初步定位为角标、短码与来源合用一行并在中间截断。建议保全短码或提供可见复制入口，优先截断目录。[第 58 批第二段原图与收件摘要](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16624376252)。  **悬停及实际交付已补验。** 同一 51ccc28 工程包，鼠标命中卡片后 3 秒的原图已能看到完整短码 #14D52D、来源路径与「最新版本」。辅助功能树未返回单独的 tooltip，但原图确实显示了提示。仅按仓库行实际显示的「最新」选中第三版，向 Finder 投放后接收目录内只有 report.txt，SHA-256 d40de65f…f5931d 与最后收录内容完全相同。保留常态短码截断的显示建议；本例无错交，完整短码可通过悬停查看。[悬停前后原图、实际拖放命中与 Finder 回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48992362924/artifacts/16624740025)。  新版工程 ZIP 0.0.13（133）55381d5，111×63 点文件卡实拍：悬停前「#59508D 最新」完整可见。三次同路径同名收录，移走原件并重开，在仓库按「最新」拖至 Finder，收件 SHA-256 与第三版完全一致。第 58 批的紧凑标签截断在此尺寸未复现。[同名文件原图及 Finder 回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003685255/artifacts/16629127445)。  55381d5 同一工程包：先收录 Reports/report.txt 两版，再从 #Independent 收录较晚的另一份 report.txt，移走两处原件、退出重开。仓库和侧栏都仅标第二份为同源「最新」，拖给 Finder 后实际 SHA-256 为 432682dd…e4bf，与第二份一致。[两端命中、画面及字节回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49005284525/artifacts/16630325962)。 | 分别覆盖同目录其他文件接管身份、批量排队期间源替换、外部改名、失效路径、同名版本、重启后状态；不能用一次成功拖放关闭所有子项。 |
| P1/P2 | **NP-011-LYRICS-TITLE-001、NP-011-LYRICS-VERSION-001、NP-011-LYRICS-CACHE-READ-001、NP-011-LYRICS-INDEX-LIMIT-001、NP-LYRICS-PERSISTENCE-001、NP-011-LYRICS-TIMING-001、NP-011-LYRICS-OFFLINE-MENU-001** | 132 源码回归通过；签名实包中的在线歌词、缓存长期读回及离线菜单行为仍待验证。 | 在签名 132 实包中覆盖在线/离线切换、版本选择、缓存重开、索引边界、写入失败回滚和长期读回。 |
| P2（本次焦点现象） | **NP-NOTE-SEARCH-FOCUS-001**，关联 NP-NOTE-IME-COMPOSITION-001 | **已确认于 0.0.13（133）10348276 工程 ZIP，macOS 26.7.2 arm64。** 在仓库保留查找词，回正文用系统简体拼音键入 nihao，候选条可见时点一次已有查找词。首次点击命中恢复查找按钮，候选条消失；随后 1.905 秒内五次读回均为宿主在前台、焦点停在窗口、查找框不可编辑。再点一次才出现可编辑框。对照中直接点已展开的查找框，一次即获得焦点。回正文后退出重开，101 字符全文一致。此前三种正文选区试验的查找词均留在查找框，当前证据仅支持组合输入时多需一次点击。[同包专项原图及输入回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48888797230/artifacts/16576541439) 第 53 批复验 133 工程包 `4187142c`：系统拼音仍在组合时，分别点击「恢复查找」和已展开的查找框，各一次即获得输入焦点。两组各五次采样均可编辑；同窗离开正文留下的 nihao 与同桌面的 TextEdit 对照一致。重启后 1062 字符全文一致。[原生截图与输入回执 16612133705](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16612133705)。  第 55 批 ce618040，0.0.13（133）ad hoc 工程 ZIP，macOS 26.7.3。拼音候选可见时，单击「恢复查找」或已展开的查找框，两处各 5/5 次采样均可编辑且焦点在 notebook-search；同窗离开正文后的 nihao 与 TextEdit 两次对照一致。正常退出再开，1149 字符全文相同。该包此路径未复现需要点第二次。[输入、TextEdit 对照、36 幅画面和重启读回 16617536420](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010/artifacts/16617536420)。 | 核查组合结束时恢复查找按钮与编辑框之间的焦点交接，一次点击后应能继续键入查询。用保留查询、空查询、已上屏中文和仍有候选四种状态核对首次键入归属、选区、正文与重开结果。0.0.13（133）ad hoc 工程包 `93d3baca` 已复现。保留查找词时首次点击后，1.950 秒内五次读回均为焦点在主窗口、查找框不可编辑；第二次点击才恢复。已展开查找框的首次点击五次采样均有编辑焦点。退出后新进程读回 1,107 字符，与退出前全文相同。[第 42 批同路径复验 16581862138](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16581862138)。后续 `6923dc9a` 的 133 工程包在同桌面复验：拼音候选出现后单击「恢复查找」及已展开的查找框，两种入口各五次采样均已能编辑、焦点在 `notebook-search`，退出重开 1139 字符全文一致。`ed6f4e07` 同版工程包的两次独立运行也各自证实一击聚焦，重开 75 字符一致；其一 TextEdit 对照未满足判定条件，完整组合输入流程只采信另一次。候选范围内原 P2 未复现，正式签名包待验。[第 44 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16589981028) · [独立复验](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16589070317) · [对照不全样本](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588876838)。 |
| P2 | **NP-011-LYRICS-RANGE-001** |131 的起始行截断有历史证据。正式 0.0.12（132）跨行复制已验证：[原生回执 16567796102](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868401501/artifacts/16567796102)。公开 ZIP 866728695，8d66e76，Developer ID 已公证，macOS 26.7.2 arm64。滚动后返回当前行，在第 45、46 行之间正拖、反拖、重复正拖，系统剪贴板三次读到同一段含换行的 25 字符文本；回到单行重新选择只复制 10 字符，旧选区未混入。右键“跳到这一句”由 Apple Music 读回暂停在 45.0 秒。 **0.0.13（133）工程候选回归（已确认）**：在 macOS 26.7.3 arm64、PR #75 提交 5a41990be23f0d3d3c8434c5102ac15d1822e5ae、全模块工程 ZIP（宿主 ad hoc、无 Team ID，内层 SHA-256 e8778ec48393d23e0725a6e3c886cb46c227f86d26a9c4e1ee160b556d29eba5）上，导入 80 行真实 LRC 后暂停于 46.0 秒，以真实 CG 鼠标从第 46 行跨到第 47 行拖选；拖选前后画面均未形成跨行选区，系统剪贴板只读到 1 个空格，Apple Music 仍暂停在同一曲同一时点。预期应复制第 46、47 行及换行；实际导致歌词跨行引用不可用。[0.0.13 回归证据 16633716387](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16633716387)。 **较新 0.0.13（133）工程候选的范围性判断变化**：在 macOS 26.7.3 arm64、源码 `6ecddf6fa40a3dc5a0925080290429be5d2c1eb2`、ad hoc／无 Team ID 工程候选（应用 ZIP SHA-256 `a8ccca1aa6b0d256ea71f486a8460ba09d950325f6263144f29916c3df8e3b7f`）上，真实 CG 鼠标在同一视口由第 45 行中部正拖至第 46 行中部，画面形成跨行连续选区，系统剪贴板读回 ` LINE 45\nPATROL`（15 字符、含换行），Apple Music 仍暂停于同曲 45.0 秒；此前仅复制一个空格的现象在该方向未复现。反向拖选、跨视口双向拖选和重复正拖本段未执行，故只缩小已确认范围，不关闭问题，也不外推为正式签名包通过。[第 66 批歌词实操 16647041957](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16647041957)。|**判断变化**：公开 0.0.12（132）的正向、反向及跨视口通过结论保留；问题仅在上述 0.0.13（133）工程候选重新打开，不把旧包结果外推到新版。初步定位应优先检查 0.0.13 完整歌词文本布局/选择手势与行级点击手势的竞争，尤其是拖拽起点、字符命中范围及选择覆盖层。修复后须在同一签名或同 SHA 可核验包上，用真实鼠标完成同视口正拖、反拖、跨视口双向拖选，分别核对画面连续选区、剪贴板逐字符含换行、单行重新选择不残留旧选区，并确认行点击跳转与“回到当前句”没有被破坏。|
| P2 | **NP-011-FEEDBACK-ENTRY-001** | 反馈卡片标题文字不能展开，只有左侧箭头有效；两台隔离桌面均已确认。0.0.13（133）`6923dc9a` ad hoc 工程包在同一桌面坐标依次点击标题文字、右侧留白、左侧箭头，命中同一按钮，编辑区依次展开、收起、展开。10 字和 1250 字两种草稿滚动后点击预览，内容一致，返回编辑后各三次采样都保留全文与输入焦点。返回动作有程序化调用，回执 `-25205`；按画面、焦点和内容确认结果。此构建常规窗鼠标路径未复现，键盘、窄窗与正式签名包仍待验证。[同包独立回执 16585839832](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907915734/artifacts/16585839832)。 同版 4187142c 的 540×470 窄窗也完成三处鼠标命中及开合。[窄窗证据](https://github.com/haohongfei2001-png/nearpane/actions/runs/48936229917/artifacts/16600217349)。 | 让标题与箭头共享整行开合命中区，并验证键盘、窄窗和常规窗行为。 |
| P2 | **NP-011-FEEDBACK-PREVIEW-001** | 点击预览后正文和确认按钮可能落在窗口下方，用户需要继续滚动才能看到预览内容。 第 48 批在 0.0.13（133）4187142c 的 540×470 窄窗实测：滚至可见后点击预览，随后没有滚动。10 字与 1250 字草稿的首行、继续编辑与确认按钮均同时可见，全文匹配。程序化返回后两例各三次读回均保留全文与编辑焦点，返回调用本身回执 -25205；未发送反馈。[窄窗实操 16600217349](https://github.com/haohongfei2001-png/nearpane/actions/runs/48936229917/artifacts/16600217349)。该样本未复现；正式签名包另验。  0.0.13（133）51ccc28 工程包，778×674 普通窗口。先滚动至预览入口，点击后未再滚动，画面同时可见首行正文、「继续编辑」和「确认发送反馈」。实点查看发送原文、返回预览与继续编辑均成功；追加文字，离开再返回，正常菜单退出后重开，PID 1197→2000，草稿全文一致。此短稿单次未复现预览被遮挡。[原图、命中和退出重开回执 16626967921](https://github.com/haohongfei2001-png/nearpane/actions/runs/48998713364/artifacts/16626967921)。 | 在窄窗、常规窗、长短正文下从可视区底部打开预览；正文与确认动作必须进入可见区域，不能自动发送。 |

## 2. Beta R4 独立待办

Beta R4 继续独立于 Stable 开发和发行，不得把其问题混入 Stable 发布阻断，也不得因 Stable 合并而关闭。

| 优先级 | 问题编号 | 当前状态 | 下一步 |
|---|---|---|---|
| P1（Beta） | **NP-WINDOW-PREVIEW-STREAM-001** | 八窗口原生场景曾通过，但此前出现 7/8 活动流和首帧缺失；仍需重复压力验收确认瞬态与资源清理修复。 | 保留八个真实窗口，逐窗核对实时帧、身份、尺寸、启动失败、首帧超时及后续变化。 |
| P1（Beta） | **NP-R4-LYRIC-VIEWPORT-001** | 八工作组压力场景中音乐板进度控件缺失，精确 content bounds 与根因尚未确定。 | 在同一原生场景记录滚动前后内容边界、控件矩形和播放器状态；不得弱化断言或删除压力场景。 |

## 3. 0.0.12（132）已验证范围与明确边界

以下是当前候选的范围性结论，不等于所有设备、所有系统状态或正式发行包均已验收。

| 问题范围 | 已验证内容 | 不代表已完成的事项 |
|---|---|---|
| **NP-011-ARCHIVE-QUERY-TARGET-001、NP-011-ARCHIVE-COPY-ORDER-001、NP-011-ARCHIVE-DRAG-READS-001、NP-011-SELECTION-TRANSFER-001** | 查询代次、复制顺序、按需读取和选择集拖出回归通过。 | 不关闭 **NP-TRAY-DRAG-CRASH-001** 的历史堆损坏根因。 |
| **NP-011-NOTE-DATE-UNDO-001、NP-011-NOTE-SELECTION-DRIFT-001、NP-011-NOTE-TASK-SEARCH-001、NP-011-TASK-EMPTY-DRAFT-001、NP-010-TASK-PRESENTATION-001** | 日期撤销、双窗手选、空待办、异常退出恢复和跨页搜索对照通过。 | 不把合成测试扩大解释为所有输入法、长文和系统版本均已覆盖。 |
| **NP-011-NOTE-SEARCH-INDEX-001** | 132 候选 42b9fc0 与 fdc471f 的定向回归通过：零结果清除搜索生成的选区，跨模块返回后保留用户手选，原命中序号跳号未复现。 | 结论限当前候选回归；签名实包端到端集成未单独重复，不扩大为所有系统版本保证。 |
| **NP-011-MODULE-ENABLE-SAVE-001** | 模块校验中的临时开关不误落盘；常规模块生命周期与仓库恢复回归通过。 | 不关闭 **NP-MODULE-REMOVE-001** 的卸载中断分支，也不关闭 **NP-010-LIBRARY-AVAILABILITY-001** 的读取失败分支。 |
| **NP-011-HORIZONTAL-ANCHOR-001、NP-SIDEBAR-MINIMIZE-001** | 单屏布局、全屏及真实 Chrome 对照范围通过。 | 实体跨屏、台前调度和所有显示器拓扑仍待验证。 |
| **NP-011-TOOLBAR-HIT-001** | 28 pt 点击目标的中心及四向偏移命中已通过。 | 四角边界及 VoiceOver 完整验收未据此完成。 |
| **文件收录与预览相关问题** | 收录、迟到回执和原生副本预览回归通过；第 36 批首段已取得 Finder/Chrome 实际收件。 | 不以一次接收通过关闭所有文件身份、回投和迟到回调子项。 |
| **歌词相关问题** | 源码级回归通过。 | 签名实包在线歌词、缓存长期读回及跨行复制仍按第 1 节追踪。 |
| **NP-010-QUIT-UPDATE-BLOCK-001、NP-011-AVOIDANCE-JOURNAL-001** | 旧 fdc471f 的正常退出安装和新装通过；新 c53f2dd 的立即安装及自动重启、新装已通过。 | c53f2dd 正常退出安装已通过；8d66e76 同公开摘要的两条隔离更新及新装实包验收通过，132 主动安装后续版、公网分发及历史 127 具体拒绝条件仍待验证。 |

## 4. 其他明确的状态边界

- **NP-010-NOTE-UNDO-001**　第 36 批按撤销时拼音尚未上屏。[后续已提交输入对照](https://github.com/haohongfei2001-png/nearpane/actions/runs/48832817004/artifacts/16549192293)在 macOS 26.7.2 arm64、132 工程包 `1dc6528` 打开查找，仓库→侧栏→仓库三次撤销和重做均还原预期全文，双面 15 次读回一致，重开后 1,892 字符相同。拼音组合中跨窗切换仍需独立观察。
- **NP-STAGE-MANAGER-AVOIDANCE-001：** 同侧系统缩略图实际点击与应用切换已有 10/10 证据；132 本轮台前调度开关未开启，不重开已验证范围，也不扩大为所有副屏和锚点均已覆盖。
- **NP-FEEDBACK-001：** 所有者已明确暂缓全面迁移；现有离线协议检查不等于真实网络投递与接收端端到端通过。没有真实用户反馈记录被发送。
- **第 36 批的待办新增观察：** 一次清空查询后点击新增，1.204 秒内未读到新 UUID；相邻轮次成功，但该轮缺少当时焦点和画面证据。作为待验证观察保留，不先创建新缺陷，也不推断数据丢失。

## 5. 当前候选、发行和巡检基线

- **0.0.13（133）巡检取包要求 · 必须使用具备模块实际可用性的候选。** 正式版 0.0.12 不变；未发行的 133 若无正式签名包，应优先选择成功的 Stable development 工作流产物 `Nearpane-stable-development-ARM64-<source SHA>`，而不是公共 ad hoc 候选的 133 模块（后者缺有效签名/远端发行资产）。核对 Actions 元数据里的 head_sha、digest 和 completed/success，再运行 [qualify-development-artifact.py](https://github.com/haohongfei2001-png/nearpane/blob/aef61ee25f39d7415de7da589e671648bda5d755/scripts/acceptance/qualify-development-artifact.py)（从开发分支取用；读取同仓 132 发布回执），以 `--source <完整 SHA> --artifact-sha256 <Actions digest> --output <新临时 ZIP>` 验证外层、内层、宿主身份、两份真实签名的 132 模块摘要、原生模块两项通过回执；PASS 后仅在隔离 profile 中用该内层 ZIP。不得修改模块信任策略、TCC、正式包、生产 feed 或已安装日用应用。不得将已锁定的在途批次换包；下一批选取最新成功且可用的产品源码候选，若分支仅有文档变更，核对代码树差异并注明实际构建 SHA。
- **当前可用全模块工程包实证：** [Stable development #143 产物 16629545386](https://github.com/haohongfei2001-png/nearpane/actions/runs/49000590320/artifacts/16629545386)，0.0.13（133），源 `e2eebd3d4d84ac1627ea97e7ba0609dd7c8d1005`，Actions 外层 SHA-256 `e963c935c45909dcf6ad33bb9fb4d838b941028db010963c7217a870982ba1cc`，内层 `stable-development/Nearpane-Stable-development-only.zip` SHA-256 `659d94007de877000e32eacfbf83448afbb5ea89a8c69bedec627872edf97e18`（41,401,024 字节）。已实际下载并核对两个签名模块种子与 132 正式发布字节摘要、宿主二进制摘要、原生模块资格回执；校验器在此真包与五个拒绝反例共 6/6 通过。此工程包不具正式发布资格，也不声称已完成真实截图或在线歌词测试。若新候选尚未合格，以此最近合格包开展截图、音乐实际使用，并如实标识版本滞后。若有正常系统权限阻塞，记录 BLOCKED 而不是降低验签或伪造授权。

- **Stable 开发**现接 [0.0.13 PR #75](https://github.com/haohongfei2001-png/nearpane/pull/75)。[0.0.12 PR #70](https://github.com/haohongfei2001-png/nearpane/pull/70) 已于北京时间 12 月 12 日 02:48 合并。
- **签名候选：** 0.0.12（132），[c53f2dd](https://github.com/haohongfei2001-png/nearpane/commit/c53f2ddff116e2a627b7f507744a5fa3411d6da8)。工程草稿 478651752，应用、音乐模块和 DMG 已公证并核验，ZIP SHA-256 `0200a0f16e05b99e422ebe9608ad5c0ae4f591b60e8f0dd53e7cc9e630ccb76d`，DMG SHA-256 `843c46871fa2b651b13c1da6cd60a6f2140c95b0855cff79f336823708250c84`。未发布，生产更新源未改变。原 fdc471f 的证据保留历史身份。以下 c53f2dd 证据仅属于上一签名候选。
- **最新冻结签名候选：** 0.0.12（132）[8d66e76](https://github.com/haohongfei2001-png/nearpane/commit/8d66e76e8fd306e0ab379a396dff234b88815670)，工程草稿 478669158，ZIP SHA-256 `c6d1c5f3509644c4a7caef9b19e240f987320b4be0b17fb88843560f4e19682c`，DMG SHA-256 `1875bb12a9f29a76b0e69ba5f664cd54c311518fb159a50cb872b3ff5fe5adba`。Developer ID、应用/音乐模块/DMG 公证、Gatekeeper 和 49 项发行离线测试通过；[Stable 原生验收](https://github.com/haohongfei2001-png/nearpane/actions/runs/48846655251)、[立即安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848393858)、[退出时安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848399900)、[新装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848407520/artifacts/16556268801)通过。立即安装首次运行被隔离 runner DNS 初始化阻断，未启动宿主，已重试；不记作产品失败或 PASS。之后只有文档变化时沿用该冻结产品，不反复重签。
- **上一签名候选实证：** [Stable 原生 777 tests / 110 suites](https://github.com/haohongfei2001-png/nearpane/actions/runs/48839357393)，[立即安装及自动重启回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845451527/artifacts/16555656487)（macOS 26.7.3 arm64，`PASS_REAL_SPARKLE_PRIVATE_129_TO_132_IMMEDIATE`，旧 PID 1601 正常退出、新 PID 1680 同路径自动启动，无脚本 open、强退或生产源更改，原笔记和模块选择读回、新版正常退出），[公证 DMG 新装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845463485) 流程通过；[正常退出时安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845458089/artifacts/16556187942) 通过（真实 Sparkle 下载、普通退出并释放写入权、同路径替换、笔记落盘哈希及新版读回、再次退出；新版由脚本重开，不冒称自动重启）。
- **公开发行边界：** 北京时间 12 月 12 日 02:49 [0.0.12（132）公开发行](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.12)，提交 8d66e76，公开 ZIP 866728695。更早开发包与正式包的业务证据各自登记。
- **第 36 批持续使用巡检：** [原作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48814093254)使用 0.0.12（132）ad-hoc 候选 42b9fc0。四段累计 2,496.557 秒，达到该批 2,400 秒门槛；文件交付、显示器休眠/唤醒、输入法和退出、记事本操作均有分段证据。显示器休眠不等于整机睡眠；本批未完成授权全屏、实体多屏、整机睡眠、截图交付和歌词交付验收。
- **新增巡检记录：** 主分支截至 `519501a` 的原始补证完整收入 ISSUE_HISTORY；新候选的查找/待办同屏命中、零有效仓库和拼音边界分别保留，不能以工程包签名失败冒充正式包故障。
- **第 37 批巡检**　[启动回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48832862843/artifacts/16552050032)确认运行的产品为 132 工程包 `1dc6528`。巡检分支的脚本提交与实际运行的产品源码分开记录。
- **第 38 批巡检** [48845185957](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957) 于正式版发行前固定 132 开发包 c53f2dd，ad hoc、无 Team ID，ZIP 16555770631 SHA-256 `301652dd25fe37cae4948b6e980af63d380456c277cf471459f5b5855d60ff63`，macOS 26.7.3 arm64。[启动 16555807908](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957/artifacts/16555807908) 试跑 47.036 秒单列。[第 1 段 16557499777](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957/artifacts/16557499777) 跨筛选删除、切换返回、同名替换后浏览器拖放证据 612.093 秒，尚缺 1787.907 秒。余段续核，独立公证包验证分开登记。
- **38/2** [16559566423](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957/artifacts/16559566423)，11 图。设置两次实点命中，勾选全屏行为但宿主提示未获辅助功能权限。TextEdit 进入原生全屏，3 次画面及系统查点均没有可点击的 Nearpane 入口；退出后普通桌面恢复。仅计设置操作及进出全屏到结果 7.550 秒。授权宿主仍待测。持续 227 轮 1434 次 CG 命中、774 次肯定读回、19 次 AX 尺寸实变，635.813 秒。57 次尺寸未变，截图入口缺 37 次、音乐工作板未见 38 次。**本段 643.363 秒，累计 1255.456 秒，尚缺 1144.544 秒。**
- **第 38 批第 3 段** [16560900227](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957/artifacts/16560900227)，沿用 132 开发包 c53f2dd。中文拼音七次实际输入中，空格提交得“你好”，Esc 取消，切往另一窗口及点同窗查找框分别留下 `ni hao`、`nihao`，对应操作与 TextEdit 对照一致。菜单退出后进程 1309 消失，重开进程 52362 读回全文 1186 字符相同。34 张画面。逐项核算交互 592.060 秒、输入 14.913 秒、退出及重开读回 2.052 秒，本段 609.025 秒，累计 1864.481 秒，尚缺 535.519 秒。
- **第 38 批结算**（0.0.12/132 开发包 c53f2dd）。[第 4 段 16561052318](https://github.com/haohongfei2001-png/nearpane/actions/runs/48845185957/artifacts/16561052318) 共 20 图。待办新增、勾选、查找、离开再返回，记事本编辑及查找、窗口调宽和跨模块切换共 229 轮：1447 次系统鼠标命中、780 次肯定读回、19 次窗口尺寸实变，计 624.267 秒。截图仓库入口缺失及音乐工作板未见各 38 次；57 次尺寸未变。在独立程序化探测中有 3 次 AXPress 错误，整段探测未计入时长。四段分别为 612.093、643.363、609.025、624.267 秒，合计 **2488.748 秒（41 分 28.748 秒）**，达到 2400 秒，距 60 分钟差 1111.252 秒。启动试跑、排队及重叠专项均未计入。[第 39 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446) 已在第 38 批结束后接续；取包与时长另记。
- **第 39 批已固定正式版** [启动产物 16560507955](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16560507955)。0.0.12（132），源码 `8d66e76e8fd306e0ab379a396dff234b88815670`，公开 ZIP 866728695，SHA-256 `c6d1c5f3509644c4a7caef9b19e240f987320b4be0b17fb88843560f4e19682c`，Developer ID 团队 ZB9D4T66QB，Gatekeeper 确认公证。macOS 26.7.3 arm64。启动试跑 48.807 秒单列，四段正式操作从文件仓库交付开始，按分段产物另行核算。
- **第 39 批前三段（正式 132 / 8d66e76）**：[文件 16563950090](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16563950090) 601.878 秒，单件、双件及重复双件拖至 Finder，收件摘要和三个原件均正确；本地 Chrome 草稿接收九次可信投放，原文字保留。[音乐 16564278151](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16564278151) 609.211 秒，Nearpane 暂停、恢复及前后曲由 Apple Music 读回；收起侧栏音乐内容后，主窗口歌词随播放从 45.29 秒推进到 65.16 秒。定位歌词行的探针要求旧版逐行 AX 元素，未命中正式版连续文本区，跳转及剪贴板仍待验证，巡检脚本已改为截图文字与同点文本区联合命中。[输入 16565313688](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16565313688) 612.551 秒。七次拼音提交、取消及失焦对照，退出重开全文 1153 字符一致。前三段 1823.640 秒，尚缺 576.360 秒，未计准备、OCR 运行或试跑。
- **第 39 批结算**：[第 4 段 16567640180](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16567640180)，正式 132 / 8d66e76。仓库笔记→侧栏笔记→返回仓库三次输入，逐次对照全文，三次撤销均恢复原文、重做均恢复刚输入的内容。此段 623.698 秒持续操作加 14.610 秒聚焦输入至撤销重做读回，共 638.308 秒。四段合计 **2461.948 秒（41 分 1.948 秒）**，超过 2400 秒，距 60 分钟少 1138.052 秒。48.807 秒启动试跑与并行专项单列。[歌词复制补测](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868401501) 独立取同一正式包。[第 40 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809) 在本批结束后接续。
- **第 40 批取包**：[启动回执 16567845432](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809/artifacts/16567845432) 固定 0.0.12（132）公开 ZIP 866728695，8d66e76，SHA-256 `c6d1c5f3509644c4a7caef9b19e240f987320b4be0b17fb88843560f4e19682c`，Gatekeeper 已接受 Notarized Developer ID，团队 ZB9D4T66QB。macOS 26.7.3 arm64，启动 48.853 秒单列。
- **第 40 批前三段**（正式 0.0.12/132，8d66e76）。[文件及双编辑面 16567997664](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809/artifacts/16567997664) 611.174 秒。Finder 收录后移走源文件，再在原址放入同名不同内容文件。仓库前后台各从行名、图标重复拖入 Chrome，八次均收到原来的 50 字节，SHA-256 一致，草稿保留。含侧栏对照在内九次可信拖入计 18.078 秒，五次撤销／重做按键到编辑器读回计 4.326 秒，其余 588.770 秒来自连续命中与结果读回。[音乐 16569007687](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809/artifacts/16569007687) 612.715 秒，含六次从拖选端点核验到剪贴板读回 31.670 秒、收起音乐板后独立歌词窗口跟随实际播放 19.448 秒。正拖、反拖、重复正拖均复制第 45–46 行之间同一段 25 字符，播放保持暂停。[输入法 16568569430](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809/artifacts/16568569430) 608.209 秒，含七次拼音提交、取消或失焦对照 16.261 秒。空格提交「你好」，Esc 取消，换焦时保留拼音；退出重开后 1208 字符与退出前全文一致。累计 **1832.098 秒**，第 4 段待核，尚差 567.902 秒。
- **第 40 批结算**（公开公证 0.0.12/132，8d66e76）。[末段 16571970606](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868954809/artifacts/16571970606) 中，四次从权限设置返回记事本，分别在查找栏关闭／打开时复核。四次正文摘要一致，两次点回已保留的查找词「probe」后，焦点都落在查找框。每次从正文入口命中到最后一次定时读回合计 31.563 秒；另有连续操作 591.081 秒，共 **622.644 秒**。外部 AX 脚本单列，本段仅覆盖普通桌面。四段计 611.174、612.715、608.209、622.644 秒，共 **2454.742 秒（40 分 54.742 秒）**，达到 2400 秒，距 60 分钟少 1145.258 秒。启动试跑和重叠歌词专项均未计入。下一批已在本批结束后启动，见[第 41 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760)。
- **第 41 批切换到 0.0.13（133）**。[启动回执 16571777220](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760/artifacts/16571777220) 固定源码 `103482761d562e355f25f86204192f0f710e4f6a`，原生工程候选 ZIP 的 SHA-256 为 `344965124075cc3ff21ebe7005ec3c818c7ce153e0110d6c3880629626ac1b0f`，签名为 ad hoc，无 Developer ID 团队。公开正式版仍为 0.0.12。取包时 PR #75 的最新提交 93d3baca 领先 15 个提交，尚无该 SHA 已归档的 Stable 整包；本批二进制内版本及源码标记与[产物 16569938396](https://github.com/haohongfei2001-png/nearpane/actions/runs/48871886422/artifacts/16569938396) 一致。该构建的打包、归档步骤成功，浏览器全屏专项在普通桌面阶段未命中目标窗口，原生全屏待验证。macOS 26.7.2 arm64，已打开候选并核看启动画面，试跑有效 46.999 秒，正式计时单列。首段已进入文件交付流程，截图仓库入口在试跑中尚未命中。
- **第 41 批前三段（0.0.13 工程 ZIP，133，10348276）**。[文件 16573710033](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760/artifacts/16573710033) 有效 603.133 秒。Finder 三件导入、跨筛选选中并删除 Beta、离开后返回与源件摘要核查共 35.075 秒。仓库前后台从行名和图标拖入 Chrome 草稿八次，连同侧栏对照共九次，接收端确认文件内容且保留草稿，计 19.154 秒。连续命中及结果读回 548.904 秒。[查找 16573347114](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760/artifacts/16573347114) 有效 611.649 秒。在光标、部分选中、全选三种状态打开查找，键入 findme 均进入查找框，退出重开后正文仍为 freshbaseanchor。四次返回的画面采样和三次查找输入分别计 31.552、17.042 秒，连续交互 563.055 秒。[系统拼音 16574448856](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760/artifacts/16574448856) 有效 578.743 秒（连续交互 569.304 秒，五次验证输入 9.439 秒）。空格上屏「你好」，Esc 取消，切到待办再返回保留 ni hao。另两次在组合中点击保留查询的入口时未验证查找框取得焦点；第七次画面末尾仍显示 ni hao，退出重开从 580 字符变为 574，已上屏的「你好」保留。该处标为待验证，需区分标记文本、焦点交接和已提交内容。截图模块在新用户模块页显示「下载」，启动样本仅进入其设置。前三段共 **1793.525 秒**，距 2400 秒尚缺 606.475 秒。
- **0.0.13 新包与原生全屏前置阻塞（独立于第 41 批）**。PR #75 的 93d3bacad63237cce54c4f5edcc62baed3162e21 已归档 [133 工程 ZIP 16573085802](https://github.com/haohongfei2001-png/nearpane/actions/runs/48876193672/artifacts/16573085802)，应用 ZIP 实算 SHA-256 `bee43fd5e4c4504ce7f192de9f38dc9adb89e0964625c438a26ac490f1f156ba`。该 SHA 的[独立 Chrome 原生验收 16573270191](https://github.com/haohongfei2001-png/nearpane/actions/runs/48876193672/artifacts/16573270191) 记录了普通桌面四边避让与折叠展开。尝试从右侧板左边缘向左拖 32 点时，鼠标按下命中窗口 586，目标面板 593 收到 0 个事件，宽度保持 240 点。截图中 Chrome 仍是普通窗口，原生全屏菜单请求为 0。现判为拖动命中待复核，全屏未进入；下一批从已打开的候选用外部指针复测 5 点宽的拖动区。该专项未计入第 41 批时长。
- **第 41 批结算**。macOS 26.7.2 arm64，0.0.13（133）ad hoc 工程候选 `10348276`。[第四段 16576875540](https://github.com/haohongfei2001-png/nearpane/actions/runs/48879444760/artifacts/16576875540) 逐条核算 618.176 秒。1,439 次系统命中、738 次正向结果读回，覆盖笔记输入后切页返回、查找选中匹配项，以及待办新增、完成、搜索和再次打开。未命中的截图仓库入口、尺寸未变化、外部 AX 操作和定向 Unicode 输入均未另计。四段依序 603.133、611.649、578.743、618.176 秒，合计 **2411.701 秒（40 分 11.701 秒）**，距 60 分钟少 1188.299 秒。46.999 秒试跑单列。[组合输入专项](https://github.com/haohongfei2001-png/nearpane/actions/runs/48888797230)固定本批原 ZIP，核查待恢复查找入口首次点击和重开；[第 42 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740)在本批结束后发出，按新包独立结算。
- **第 42 批取包**。[启动回执 16577975608](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16577975608) 核对 0.0.13（133）ad hoc 工程 ZIP，源码与 PR #75 头部同为 `93d3bacad63237cce54c4f5edcc62baed3162e21`，应用 ZIP SHA-256 `bee43fd5e4c4504ce7f192de9f38dc9adb89e0964625c438a26ac490f1f156ba`，macOS 26.7.2 arm64。核看 27 张启动和试跑画面；截图板未安装时，两次从截图设置点击「管理模块」均真实命中，返回页面能读到「下载」。48.620 秒试跑单列。北京时间 06:41:51 已进入第一段文件交付；本检查点正式时长待收件。
- **第 42 批前两段，右侧板拖宽的判断更新**。同批 `93d3baca`。普通桌面从右侧板的左缘 `(780,243)` 拖动，系统命中 Nearpane 进程 1275 的面板 28，实测宽 `240 → 272 → 240` 点，两次端点位置均有窗口边界回执。此前 CI 命中其他窗口时的失败未在这条路径复现。TextEdit 随后进入原生全屏，连续三帧与窗口列表均只见 TextEdit，退出后按钮板恢复。此时 Nearpane 设置明确提示应用缺少辅助功能权限，授权后的全屏表现仍待测。[第二段 16579868167](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16579868167)。[第一段 16578567409](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16578567409) 将三个 Finder 文件拖入文件板并读回摘要，文件板向网页草稿连续两次投递均有受信任 drop、同一文件摘要和原草稿。仓库向 Finder 拖出单项时四次读取目标目录均为空，尝试选择两项后界面仍显示已选 1 项，多选交付未到达。前两段稳态逐事件暂计 576.670、632.966 秒。
- **第 42 批第三段及累计**。按独立时段合并真实输入和结果读回。第一段 616.869 秒（其中三次 Finder 导入 11.991 秒，仓库单项拖出至目标目录末次读回 8.722 秒，Chrome 九次受信任交付 19.486 秒）；第二段 654.765 秒（普通桌面拖宽并恢复 8.499 秒，TextEdit 全屏进入、复查和退出 13.300 秒）。[第三段 16581862138](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16581862138) 627.248 秒，其中七次简体拼音实际键入、选择或取消候选、切页和查找焦点读回计 35.810 秒，其余 591.438 秒来自连续交互。新进程读回全文相同，查找恢复首次点击的 P2 已在原编号补证。三段合计 **1898.882 秒**，尚差 501.118 秒。TextEdit 对照、取包和试跑均未另计。
- **第 42 批结算**。四段均为同一 `93d3baca` 工程 ZIP，依序 **616.869、654.765、627.248、644.074 秒**，合计 **2542.956 秒（42 分 22.956 秒）**，超过 2400 秒门槛，距 60 分钟少 1057.044 秒。启动试跑 48.620 秒单列，本批无需补时。[第四段 16580908997](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16580908997) 含设置与侧栏切换、查找选区、记事本与待办返回读回等稳态交互 640.565 秒，截图模块两次点击至失败提示读回计 3.509 秒。工程包的截图板点击「下载」后提示「当前版本的模块安装包暂不可用，请稍后重试或更新 Nearpane。」点击重试、切走再返回仍相同；待办仓库可打开，截图仓库入口未出现。包内 OfficialModules.json 指向 `nearpane-modules-0.0.13-133` 下的 Riftlet ZIP，核对该 Release 标签返回 404。此工程包未覆盖截图板安装后的截取、取消及历史浏览。
- **第 43 批接续**。[启动产物 16581104460](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452/artifacts/16581104460) 固定 0.0.13（133）`93d3bacad63237cce54c4f5edcc62baed3162e21`、ad hoc 工程 ZIP，应用 ZIP SHA-256 `bee43fd5e4c4504ce7f192de9f38dc9adb89e0964625c438a26ac490f1f156ba`。取包时 #75 头部 `d710ecc7` 的原生构建尚在执行，当前可运行包落后 7 个提交；本批不用于判断头部多文件选择修订。核看启动截图与 61 次正向读回，试跑有效 49.409 秒单列。北京时间 07:43:07 [正式作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452) 开始第一段，用独立 Finder 文件与仓库图标、行名作对照，核实同一接收目录里的文件名和字节，再查多选拖出。正式时长按分段产物结算。
- **第 43 批，仓库拖往 Finder 的判断更新**。同一 0.0.13（133）`93d3baca` ad hoc 工程包，先从 Finder 拖入独立对照文件，目录中出现同名、同摘要文件。随后从仓库图标、行名各拖一次，两件文件均落到同一目标目录。再点击全选，画面显示已选 3 项；从其中一行拖入空子文件夹，接收端恰有三个预期文件，SHA-256 逐项一致，三份源件均保留。第 42 批的空目录观察保留，已证实这条路径在同包上可以完成；间歇性失败原因和新 SHA 首次挂载行为待验证。[逐步命中、截图与目录读回 16582578380](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452/artifacts/16582578380)。
- **原生全屏补证（独立验收宿主，另计版本）**。`d710ecc7` 的隔离验收宿主有辅助功能权限，Chrome 158 通过系统菜单的 AXPress 各进入、退出原生全屏一次。窗口与焦点的 27 个状态回执显示，进入后出现 68 点按钮列，拖动后浏览器保留焦点；展开、点记事本、关闭均回到同一浮栏，退出全屏后恢复普通侧栏。运行回执的 `sourceBinarySHA256` 与 `fixtureBinarySHA256` 不同，普通用户下载的宿主授权后仍需同路径验证。独立专项未计入第 43 批。[已核对的原生窗口、输入与签名身份回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48897751623/artifacts/16582677746)。
- **第 43 批前两段有效时长**。第一段 601.031 秒（连续交互 551.661 秒、三次 Finder 导入 11.496 秒、四组拖出及落盘 14.778 秒、九次网页受信任拖入 18.414 秒、五次跨编辑面撤销/重做至正文读回 4.682 秒）。[第二段 16585300588](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452/artifacts/16585300588) 650.554 秒。四次离开再返回的输入、窗口和正文摘要核查计 45.567 秒，三种选区各自开启查找、输入并点击查找框计 16.584 秒，其余连续交互 588.403 秒。光标、部分选中、全选时 `findme` 都进入查找，重开读回 `freshbaseanchor`；两段累计 1251.585 秒。
- **`6923dc9a` 验收回执，普通桌面的宽度已恢复，测试仍超时**。右侧收起前 Chrome 可用区域为 778×679，收起后超时帧中 Chrome 宽度实际已到 950 点（1024 点屏宽），高度仍为基线 674。`ordinary-browser-reclaims-released-width` 同时比较横纵位置、宽和高，容差 2 点；仅普通工作区与基线高度已相差 5 点。新包此项不足以证明侧栏收起时浏览器未变宽，且失败发生在进入原生全屏前。建议回执同时输出折叠目标与实际四维矩形，以原窗口高度核对仅横向变化的场景。验收宿主观察，未计入本批。[失败截图、窗口边界及回执 16586872637](https://github.com/haohongfei2001-png/nearpane/actions/runs/48903943102/artifacts/16586872637)。
- **0.0.13（133）`6923dc9a` 的模块验收阻塞**。工程包已装入来源可核对的 132 音乐与截图模块测试资源，两个压缩包的 Developer ID 校验通过。独立 `OfficialModuleStore` 临时目录测试在准备后同时读到「模块目录无法安全访问，请检查资料目录」，截图安装抛出 `.unsafePath`，未走到卸载与重装。与上一包「安装包暂不可用」不同；该日志尚不能确认普通用户资料目录也受影响。在后续原生批次从模块页核查实际安装、跨页返回及入口。[产物 16586976553 内的 development-modules.log 和清单](https://github.com/haohongfei2001-png/nearpane/actions/runs/48903943102/artifacts/16586976553)。
- **第 43 批结算**。macOS 26.7.3（25G342）arm64，四份 `candidate.json` 完全相同，0.0.13（133）`93d3baca` ad hoc 工程候选。有效时长依次 601.031、650.554、628.119、654.827 秒，合计 **2534.531 秒（42 分 14.531 秒）**，距 60 分钟少 1065.469 秒，达到 2400 秒门槛。[第三段 16586905597](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452/artifacts/16586905597) 含七次系统拼音输入与读回 31.681 秒，保留查找词的焦点问题再次出现，重启 594 字符全文一致。[第四段 16586239081](https://github.com/haohongfei2001-png/nearpane/actions/runs/48899868452/artifacts/16586239081) 在查找开启与关闭状态下四次切到设置权限页、返回笔记并复核，计 53.229 秒；其余连续交互 601.598 秒。外部 UI 脚本的语义激活、启动试跑 49.409 秒、独立验收宿主和作业等待均未另计。本批无需补时。
- **第 44 批接续**。[独立原生作业 48907674435](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435) 已在第 43 批结束后启动，进入候选打开与界面试跑。计划用同一 Finder 接收目录复验图标、行名和多文件交付，随后验证应用自身辅助功能权限和截图模块安装。固定包身份待 `latest-44-startup/candidate.json` 回执，正式计时待分段核算。
- **第 44 批固定包**。[启动回执 16586004520](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16586004520) 对应 Stable 0.0.13（133），源码 `6923dc9a9fde4586aef54e3d9b78da4bcce9f260`，ad hoc 工程 ZIP，应用包 SHA-256 `8c09551ee59c547bc803446fb0edf506222d486c3a2b1698c468376c73b9e596`。macOS 26.7.3 arm64。启动时模块页显示音乐已启用，截图板有「重新安装」按钮。试跑 49.320 秒单列，正式首段北京时间 08:44:29 开始。
- **第 44 批第一段 · P1 文件交付身份复验**（`NP-011-FILE-DROP-IDENTITY-001`，0.0.13/133 `6923dc9a`，ad hoc 工程 ZIP，macOS 26.7.3 arm64）。从 Finder 拖入 Alpha 后核得 SHA-256 `49b5aaa34c9935529d583dac8246132f10e25b643e52e36405afdaec1b35146a`。先从 Finder 把独立对照文件拖进同一接收目录，文件名及摘要均一致；随后从仓库 Alpha 图标拖至命中该目录的空白区域，收到了同名文件，但 4 次读取均为 `7c4a143b5b5c0625ff4ee2a60552af53e964e33b48b9e59e875aea753157bfd4`，最后一次在释放后约 5 秒。**已确认本次单件收件摘要不符**。同一工程包的独立双选样本进一步定位了内容：两轮收到的四份文件，各留有前 200 字节、总长及全件摘要。前缀逐一匹配仓库副本的 `file:///` URL，对完整 URL 文本重算的长度（200 或 201 字节）及 SHA-256 均与对应收件一致，与原文件均不同。接收方会得到本机路径而非附件正文；三件外部原件和三份仓库副本的摘要保留。[双选导出逐字节回执 16586889258](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907383216/artifacts/16586889258)。优先检查仓库导出给 Finder 的表示类型及实际载荷，对照读回文件大小、类型、摘要与原始字节，再验行名、图标、多选。本次行名因 Finder 接收区域被遮挡而中断，多选未执行。独立 Chrome 草稿对照九次投放均获原附件；计时为连续交互 579.442 秒、三件收录 11.172 秒、Finder 对照与异常读回 13.299 秒、网页投放 19.251 秒，共 **623.164 秒**。[动作、前后截图与收件回执 16588651603](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16588651603)。
- **第 44 批第二段**（0.0.13/133 `6923dc9a`）。从设置进入显示器，读回「尚未允许辅助功能」及已启用的全屏选项，计 2.195 秒。辅助工具本身有 AX、事件投递与录屏权限。应用的「查看权限…」按钮中心实际命中 Finder（PID 370），巡检在点击前中止；本次未进入系统权限页，未覆盖获授权后的原生全屏。接续的设置、记事本、待办和侧栏操作有 1449 次鼠标命中、851 次正向读回，计 661.551 秒；窗口尺寸未改变的 54 次读回已排除。本段 **663.746 秒**，两段累计 **1286.910 秒**。下批将先把目标滚入可见区域并复核坐标归属。[回执 16588308860](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16588308860)。
- **第 44 批第三段**（0.0.13/133，`6923dc9a`）。七次真实拼音按键到结果读回共 32.973 秒：空格得到「你好」，Esc 取消，跨模块切换保留 `ni hao`，同一窗口转到查找后回正文读到 `nihao`，与本机 TextEdit 同操作相符。保留词恢复查找已一次聚焦；菜单退出后新 PID 的全文仍为 1139 字符。常规界面计 599.337 秒，独立对照机时、启动和重开等待不另加。本段 **632.310 秒**，前三段 **1919.220 秒**，尚差 480.780 秒。[回执 16589981028](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16589981028)。
- **独立定向复验**（0.0.13/133 `ed6f4e07` 工程 ZIP，哈希同本页文件交付条目，定向作业不并入第 44 批时长）。单屏 Mission Control 出现两个桌面缩略图，桌面标记验证 A→B→A，返回后实点文件入口。应用自身未获辅助功能权限时，TextEdit 原生全屏稳定显示收起条，点击进入记事本，退出后普通桌面恢复宽度；已授权应用、实体多屏与睡眠恢复另验。[Space 与原生全屏 16588423082](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588423082)。截图模块安装记录为 0.0.12，宿主是 0.0.13；截图入口首次点击与再次点击都触发权限引导，点「稍后」后能切换记事本，拍摄、模式切换及取消待验。[截图权限 16587803048](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16587803048)。Apple Music 两首本地曲目均获宿主读回，暂停、恢复、前后切歌和完整歌词滚动有对应结果。[音乐 16588428388](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588428388)。
- **第 44 批结算**（Stable 0.0.13/133，`6923dc9a9fde4586aef54e3d9b78da4bcce9f260`，ad hoc 工程 ZIP）。四段候选记录与启动包一致，均在 macOS 26.7.3 arm64，应用 ZIP SHA-256 `8c09551ee59c547bc803446fb0edf506222d486c3a2b1698c468376c73b9e596`。末段点击截图板「重新安装」，首次状态采样即显示已安装、启用开关关闭。点击启用，从待办仓库切到截图库，再回模块页，开关为 1，侧栏出现截图按钮。此流程计 3.299 秒，常规界面另计 663.268 秒。[末段原图、命中与回读 16590333449](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16590333449)。四段有效时间 623.164、663.746、632.310、666.567 秒，合计 **2585.787 秒（43 分 05.787 秒）**；40 分钟门槛已达到，距 60 分钟差 1014.213 秒。启动试跑 49.320 秒与并行专项另列。新增判断为 Finder 文件摘要异常，后续候选同路径已核对成功；记事本恢复查找首次点击在本包未复现。获授权应用全屏、实体多屏与实际睡眠唤醒仍待验。[本批四段与作业结论](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435)。
- **第 45 批接续**。第 44 批结束后单独启动，[启动回执 16590667050](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16590667050) 锁定 Stable 0.0.13（133）、PR #75 源码 `4187142cb509d009eb0bf83826f0264d98ca07a0`，原生 arm64 工程 ZIP，ad hoc 签名，应用 ZIP SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`。公开发行仍为 0.0.12。启动试跑 49.641 秒另列。北京时间 09:45:57 [正式作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960) 进入第一段，检验收录后原路径被同名文件替换时 Finder 收件是否仍为原字节。
- **第 45 批第一段**（0.0.13/133 `4187142c`，ad hoc 公共预设工程 ZIP）。启动后模块页实际显示音乐板「暂不可用」「重新安装」，并提示随附模块官方签名未通过验证。随后在侧栏命中音乐按钮，连续轮换中 33 次未读到音乐呈现板。按 `NP-011-OFFLINE-MODULE-001` 登记为本工程包的实际使用阻塞，正式签名包影响待验。[模块页原图和回读 16590667050](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16590667050)。Finder 三件收录计 10.881 秒，源文件改名保留、原址放入不同内容后，Finder 对照收件计 4.066 秒；记录接收文件类型时巡检脚本参数重名报错，尚未拖出仓库样本。保留这次中断，同包定向补测已启动，重叠时间另行核对。Chrome 草稿九次投放计 18.111 秒，持续界面交互 592.811 秒，首段 **625.869 秒**。[第一段 16591026811](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591026811) · [补测作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48916598331)。
- **第 45 批第二段 · 截图入口阻塞**（`4187142c`，同一 133 工程 ZIP）。从模块页实点截图板「下载」，约 9 秒后按钮变为「重新下载」，同时显示「当前版本的模块安装包暂不可用，请稍后重试或更新 Nearpane。」模块未出现启用开关，侧栏也未出现截图板入口。此时音乐板另行显示官方签名验证失败；文件、记事本、待办三个模块仍已启用。截图模式、取消与返回未进入，正式签名构建影响待验。首次命中至安装状态读回计 9.878 秒，替代流程 651.862 秒，本段 **661.740 秒**，前两段累计 **1287.609 秒**。[原图及输入回执 16591418960](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591418960)。
- **第 45 批第三段**（0.0.13/133 `4187142c`）。简体拼音七次按键至结果读回 33.984 秒，空格上屏、Esc 取消、跨模块及同窗切换都有逐次记录。候选条出现时，单击恢复查找或直接单击已展开的查找框，两种路径各五次采样均为可编辑并已取得焦点。返回正文后使用应用菜单退出，前后 PID 不同，重开时 1138 字符与退出前全文一致。TextEdit 同机五次对照均得到对应结果。常规界面 591.608 秒，本段 **625.592 秒**；前三段合计 **1913.201 秒**，距门槛差 486.799 秒。[逐项输入、截图与重开回执 16591474001](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591474001)。
- **最新版巡检第 45 批结算（2026-12-12 北京时间）**：[作业 48914673960](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960)。隔离 macOS 26.7.3 arm64，四段同一工程 ZIP，0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，包 SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，ad hoc，无 Team ID。去重有效时间 [625.869](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591026811) + [661.740](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591418960) + [625.592](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591474001) + [638.328](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16593585201) = **2551.529 秒**，超过 2400 秒底线，距 60 分钟 1048.471 秒。启动试跑另列 49.641 秒。末段由持续交互 614.408 秒及设置返回、系统提示和 TextEdit 全屏进出等 5 段前后状态共 23.920 秒构成。设置中发现 NP-013-AX-GRANT-OCCLUSION-001，未取得辅助功能授权；无授权全屏时三次取样可见紧凑侧栏，本段未点击全屏侧栏，多屏及睡眠待测。前段覆盖文件交付、记事本查找和重开读回、待办及模块下载。首段 Finder 专项因记录函数参数冲突中断；[同包定向补测 16591207279](https://github.com/haohongfei2001-png/nearpane/actions/runs/48916598331/artifacts/16591207279) 中，替换三个原路径后，图标、名称与三项多选拖出共五份 Finder 接收文件均与归档原件字节一致，替换文件均保留。补测与主批重叠，新增计时 0 秒。
- **第 46 批已接续，正式时长待核**：[48921166136](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136)，12 月 12 日北京时间 10:48 第一段文件交付开始。最新正式 Release 为 0.0.12（132），当前 Stable PR #75 的成功产物为 0.0.13（133），本批 macOS 26.7.2 arm64，固定 `4187142cb509d009eb0bf83826f0264d98ca07a0`，ad hoc 工程 ZIP，包 SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`。已读[启动产物 16593885212](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16593885212)，试跑去重 48.293 秒、112 次 CG 鼠标命中、59 条符合预期的结果读回；另有 3 次预期控件未出现、4 次窗口尺寸未按预期变化。试跑独立计数。正式段回执待归档，后续优先核对截图与音乐的重新下载结果。
- **第 46 批前两段（12 月 12 日）**：同一 `4187142c` 工程包。[文件与撤销 16594292919](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16594292919) 核算 642.551 秒，含持续交互 575.381 秒、两组仓库拖放及接收 35.764 秒、双编辑器操作和相邻读回 31.406 秒。Chrome 收到侧栏对照一份及仓库八份，全为原始 50 字节和相同摘要，覆盖原路径移走及同名替换。侧栏撤销和重做后两处正文均回到各自预期文本；在仓库、侧栏分别单独输入后一次撤销均恢复基线。[模块重试 16595015431](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16595015431) 核算持续交互 641.500 秒；实际点击截图「下载」「重新下载」和音乐「重新安装」，分别仍提示安装包暂不可用、官方签名校验失败。截图模式与取消未进入。固定等待均扣除。前两段共 1284.051 秒，试跑另列。
- **第 46 批第三段**：[输入法与重开 16595897521](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16595897521)。持续交互 610.743 秒，七次可见候选条到操作结果以及菜单退出到新 PID 正文读回共 20.685 秒，本段 **631.428 秒**，前三段累计 **1915.479 秒**。两次空格提交均为「你好」，Escape 清空组词，两次切模块读回 `ni hao`，两次在同窗点击查找后回正文读回 `nihao`；当次 TextEdit 双窗口对照缺一扇窗口，切换语义仍待验证。新进程读回的 1149 字符与退出前逐字相同。末段回执待核。
- **第 46 批结算**（2026-12-12，北京时间）：[48921166136](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136) 已结束。四段候选清单逐字节一致，0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，ad hoc arm64 工程 ZIP，SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，macOS 26.7.2。正式有效 **642.551 + 641.500 + 631.428 + 620.672 = 2536.151 秒（42 分 16.151 秒）**，距 60 分钟 1063.849 秒。试跑 48.293 秒另列。[末段 16596128243](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16596128243) 由 586.976 秒持续交互和四次返回记事本后分段观测到正文读回的 33.696 秒组成。四次前后正文摘要一致，两次恢复查找后输入 `probe` 均命中查找框、正文一致。文件交付、撤销重做、待办、输入法、模块重试证据见前三段；截图取消与歌词操作受安装阻塞，多屏、授权全屏与休眠未覆盖。下批已单独接续 [48927106010](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010)，将从文件板实际收起操作复测系统授权开关遮挡。
- **第 47 批在途**：12 月 12 日 11:50（北京时间）已进入文件交付正式段。隔离 macOS 26.7.3 arm64，[启动清单与试跑 16596630420](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16596630420) 再次核对 PR #75 同一 0.0.13（133）工程 ZIP `4187142cb509d009eb0bf83826f0264d98ca07a0`，包 SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，ad hoc、无 Team ID。试跑 48.469 秒，含 110 次系统命中鼠标输入及 58 次符合预期的读回，独立于正式段。
- **第 47 批第一段**：[原生文件交付与筛选删除 16596607676](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16596607676)。0.0.13（133）`4187142c`。先选 Alpha，再筛出 Beta 并全选删除，返回仓库后仅余 Alpha 和 Keep，三个外部原文件摘要均保持。按 Keep 筛选，去待办再返回仍显示同一条目。本段未执行从废纸篓恢复。Chrome 接收侧栏对照及仓库前后台图标、文件名拖出，四组均通过接收校验。有效 **652.193 秒**，由持续操作 578.499 秒、文件导入与筛选结果读回 34.417 秒、接收控件到最后一次交付回执 39.277 秒组成。
- **第 47 批第二段**：[授权入口、遮挡及无授权全屏 16596709964](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16596709964)。实点权限入口、返回、再打开系统设置，记录记事本和文件板两次不同命中。无授权时 TextEdit 原生全屏三次取样均可见紧凑侧栏，退出后恢复普通布局。未点到授权开关。正式持续交互 625.235 秒，加上五段有前后读回或画面见证的操作和响应 26.681 秒，共 **651.916 秒**。前两段累计 1304.109 秒。纠正呈现板选错后的同包定向补测 [48930198342](https://github.com/haohongfei2001-png/nearpane/actions/runs/48930198342) 单独取证。
- **第 47 批第三段**：[系统拼音与 TextEdit 对照 16597454292](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16597454292)。同一系统拼音输入 `nihao`，两次空格提交为「你好」，Escape 后无新增正文，两次切模块返回为 `ni hao`，两次同窗点查找再回正文为 `nihao`。本轮成功建立 TextEdit 双窗口与同窗查找对照，五次对应操作得到相同结果。当前样本支持系统组词行为。Nearpane 经菜单退出并以不同 PID 重开，1107 字符逐字相同。本段合计 **615.443 秒**（持续交互 595.540 秒、七次可见候选到结果及退出重开读回 19.903 秒，TextEdit 对照未另计）。前三段累计 **1919.552 秒**。
- **第 47 批结算（12 月 12 日，北京时间）**：[48927106010](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010) 已结束。四份 `candidate.json` 一致，macOS 26.7.3 arm64，0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，ad hoc 工程 ZIP，包 SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`。有效 **652.193 + 651.916 + 615.443 + 636.512 = 2556.064 秒（42 分 36.064 秒）**，距 60 分钟 1043.936 秒。启动试跑 48.469 秒及并行短、长笔记补测独立，补测新增计时 0 秒。[末段 16598742525](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16598742525) 记录 1474 次鼠标命中、789 次符合预期的结果读回；另有程序化 AX 操作，隐藏请求未成功，未计为隐藏或最小化通过。覆盖跨筛选删除与 Chrome 交付、权限入口、无授权全屏、输入法与查找、重开后正文、待办创建完成等。授权恢复实点至系统管理员确认，已记入 NP-013-AX-GRANT-OCCLUSION-001。有授权全屏、多屏及睡眠唤醒仍待验证。下一批已接续 [48932795275](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275)，重点验证 Finder 废纸篓恢复及同组文件身份。
- **第 48 批在途**：12 月 12 日 12:51（北京时间）进入首个原生文件场景。[启动清单 16598239836](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275/artifacts/16598239836) 固定 PR #75 当前可运行 0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，arm64 ad hoc 工程 ZIP，包 SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，macOS 26.7.3。试跑 49.229 秒，116 次鼠标命中、61 次符合预期的读回，正式段另算。
- **第 48 批第一段**：[16599965153](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275/artifacts/16599965153)。原日志是 `synthetic-return`：在保存路径新建同名字节后，重开仓库仅见 Keep。没有经 Finder 放回，不据此判定用户恢复失败。已将该差异转入独立同包 Finder 菜单补测。跨筛选删除、切换待办后返回，以及四组仓库前后台图标/行名向 Chrome 交付均有读回。已审 35 张截图。按有 CG 命中的轮次，仅累加同轮相邻不超过 2 秒的操作和结果区间，保守计 **724.042 秒**，其他定向操作未另加。
- **NP-011-FILE-RESTORE-IDENTITY-001，第 48 批同包定向复验**：[Finder 原生「放回原处」、仓库及重开预览 16600121054](https://github.com/haohongfei2001-png/nearpane/actions/runs/48935377968/artifacts/16600121054)。在 Finder 废纸篓分别右键 Alpha、Beta，逐一核实菜单项命中后点击「Put Back」。两件文件回到各自收录目录，SHA-256 各自匹配。仓库重新出现两条原 ID 记录，Keep 保留；退出后新 PID 5622 再次读回三件，打开 Alpha 预览时命中原文件名。与第一段程序复制同名字节的结果有明确区别。0.0.13（133）`4187142c` 的上述同一文件放回路径未复现身份错误，同名替换等其他边界单独保留。与正式段重叠，此次额外计 0 秒。
- **第 48 批第二段**：[16598964898](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275/artifacts/16598964898)。TextEdit 系统全屏状态三次为 true，三张画面右侧均可见紧凑按钮板，退出后恢复普通布局；驱动可发事件与应用获辅助功能授权分开记录。按第一段相同规则，205 轮中有系统命中与读回的连续操作区间 **797.957 秒**，两段累计 **1521.999 秒**。
- **NP-011-FEEDBACK-ENTRY-001，第 48 批窄窗**：[初测 16599938519](https://github.com/haohongfei2001-png/nearpane/actions/runs/48935853100/artifacts/16599938519)、[同包复验 16600500579](https://github.com/haohongfei2001-png/nearpane/actions/runs/48936008219/artifacts/16600500579)。两个隔离桌面将设置窗口收至实测 540×470，在反馈行依次点击标题、右端留白和箭头，系统三次命中同一按钮，编辑区展开、收起、再展开。该尺寸的鼠标路径未复现原入口问题。初测没有进入预览；复验读回编辑框起点 y=561，窗口底边 y=501，测试器选择的嵌套滚动区不可见。上述结果仅覆盖入口，不据此判编辑器或预览失效；并行专项计 0 秒。
- **第 48 批第三段**：[16600932267](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275/artifacts/16600932267)。简体拼音组合中单击保留查找词或已展开查找框，两组各五次均读到 `notebook-search` 可编辑且获得焦点。TextEdit 五个对照与 Nearpane 对应结果一致；菜单退出并重开后不同 PID 的 1142 字符正文逐字一致。正式持续操作区间 **746.120 秒**，前三段累计 **2268.119 秒**，尚差 **131.881 秒**；末段另核。
- **第 48 批结算（12 月 12 日）**：[正式作业 48932795275](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275) 已结束。四段身份清单一致，0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，ad hoc arm64 工程 ZIP，SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`。最新正式 Release 为 0.0.12。[末段 16601331585](https://github.com/haohongfei2001-png/nearpane/actions/runs/48932795275/artifacts/16601331585)：记事本仓库→侧栏→返回仓库，三处分别键入、撤销、重做，三处的撤销均等于输入前全文，重做均等于输入后全文。第 4 段 **805.847 秒**。四段按同一保守口径去重共 **3073.966 秒（51 分 13.966 秒）**，40 分钟达标，距 60 分钟 526.034 秒。49.229 秒试跑、并行 Finder 和窄窗反馈专项未计时。[反馈滚动补测 16601070042](https://github.com/haohongfei2001-png/nearpane/actions/runs/48936089634/artifacts/16601070042) 经编辑区后因驱动自行反向滚动而中止；修正后取得完整短、长预览画面与返回结果，见 NP-011-FEEDBACK-PREVIEW-001。[第 49 批 48938305962](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962) 已独立接续，计划跟踪笔记在虚拟副屏断开后的恢复，实体多屏仍待验证。
- **第 49 批前两段（12 月 12 日）**：0.0.13（133），PR #75 `4187142cb509d009eb0bf83826f0264d98ca07a0`，arm64 ad hoc 工程 ZIP，SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`。隔离 macOS 26.7.3。[第 1 段](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962/artifacts/16602051980) 文件仓库前后台、标签和图标四种起拖条件各连续拖放两次。Chrome 八次收到同名、同为 50 字节且 SHA-256 与原件一致的文件，原草稿均保留。侧栏和仓库各输入一段后，从侧栏撤销与重做，两个编辑区的全文同步回到对应状态。[第 2 段](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962/artifacts/16602294183) 在 800 × 600 软件副屏命中记事本、键入唯一标记，移除副屏后主窗和侧栏自行回到主屏，全文哈希一致。主屏再键入第二个标记，离开再返回，两个标记各出现一次。跨屏避让的阳性对照窗在启用后没有移动，NP-AVOIDANCE-CROSS-DISPLAY-001 的避让和实体拔插仍待验证。两段暂计 734.179 + 787.977 = **1522.156 秒**，尚差 877.844 秒。[启动试跑](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962/artifacts/16601710547) 59.049 秒单列。
- **第 49 批窗口缩放补测**：前两段通过辅助功能设置尺寸时，部分调用返回 `-25200`，随后却能读到窗口尺寸已变化；另有目标宽度 910 pt、实际宽度 778 pt 的样本。已将调用结果与实际几何分开记录。[同包独立桌面，原生边缘拖动 16602912517](https://github.com/haohongfei2001-png/nearpane/actions/runs/48942056210/artifacts/16602912517)：在记事本输入后，系统鼠标命中管理窗口右缘，连续拖窄 110 pt，WindowServer 记录同一窗口宽度由 778 变为 668 pt，全文一致。窄窗内再次键入，拖宽到 770 pt，切到模块页再返回后全文哈希仍一致。此范围内缩放及续写已观察成功；更大尺寸仍受该桌面的可用宽度限制。与主批并行，补测新增计时 0 秒。
- **第 49 批第 3 段**：[输入法、查找与退出重开 16602139717](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962/artifacts/16602139717)。本段 749.177 秒，三段合计 **2271.333 秒**，距 40 分钟尚差 128.667 秒。简体拼音输入 nihao，空格得到「你好」，Esc 清除组合；切页留下「ni hao」，点同窗查找后留下「nihao」，两条失焦路径与同机 TextEdit 对照一致。系统菜单退出送达，原 PID 消失，新 PID 重开后 1161 字符全文与退出前一致。
- **第 49 批结算（12 月 12 日）**：[末段 16603587806](https://github.com/haohongfei2001-png/nearpane/actions/runs/48938305962/artifacts/16603587806)。四次从设置路径返回笔记本，返回前后正文哈希一致。两次恢复查找均读到原词 probe，焦点命中查找框。四段清单与启动包逐字节一致。仅累计同轮有系统鼠标命中的连续输入和结果观察区间（相邻回执间隔最多 2 秒），四段分别为 **734.179、787.977、749.177、761.647 秒，共 3032.980 秒（50 分 32.980 秒）**，距 60 分钟 567.020 秒。试跑及并行定向补测另列。软件副屏断开时笔记已恢复；启用避让后的宿主两次读回 needsPermission=1，跨屏避让、实体拔插及有授权全屏仍待验。本批未新增产品缺陷编号。[第 50 批 48943831011](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011) 已接续，优先验证显示器睡眠、唤醒后继续输入与重开读回。
- **第 50 批候选与侧栏调宽**：[启动清单 16604225817](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011/artifacts/16604225817) 固定 0.0.13（133）`4187142cb509d009eb0bf83826f0264d98ca07a0`，arm64 ad hoc 工程 ZIP，SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，macOS 26.7.3。试跑 60.340 秒单列。[普通桌面侧栏专项 16603352930](https://github.com/haohongfei2001-png/nearpane/actions/runs/48944118872/artifacts/16603352930) 在侧栏记事本键入后，命中右侧板内缘拖宽 40 pt，窗口 240→280 pt，右缘一直为 x=1018。切换待办再返回，正文一致；通过正常退出 Apple event 关闭并核实旧 PID 消失，新进程按钮板宽度仍为 280 pt，点击记事本读回完整原文。与主批重叠，专项独立留证。
- **第 50 批待办新增焦点（NP-TASK-ADD-FOCUS-001）**：在两台独立的同包普通桌面核对新增后直接逐键输入。[筛选保留 16604551544](https://github.com/haohongfei2001-png/nearpane/actions/runs/48944589628/artifacts/16604551544) 的画面显示仍有查询，不能覆盖长列表滚动。另做[清空筛选后的长列表 16603803572](https://github.com/haohongfei2001-png/nearpane/actions/runs/48944971180/artifacts/16603803572)，读取空查询，连续增加 14 项，列表超出视口。两组均再点三次新增，每次不补点编辑器，三次逐键输入均送到各自的新 UUID。两台各自正常退出重开，逐项检索的 17/17 条记录都与写入时的 UUID 和原文一致。筛选与长列表两种普通桌面路径本次未复现旧焦点问题。两个定向作业均与主批重叠，新增计时 0 秒。
- **第 50 批第 1 段**：[文件和操作回执 16604083696](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011/artifacts/16604083696)。三次由 Finder 拖进侧栏，从两端命中至同名文件回读共 11.404 秒，另有连续交互 733.405 秒，合计 **744.809 秒**。选 Alpha 后筛 Beta、全选可见项并删除，清筛后只剩 Alpha 和 Keep，三个外部原件摘要均保持，离开再返回后 Keep 的 UUID 一致。原路径移走或替换成同名不同内容，再从仓库向 Chrome 草稿拖放，八份接收回执均匹配原始 50 字节文件，草稿保留。Chrome 专项未另加时。
- **第 50 批第二段（显示器睡眠与唤醒）**：同一 0.0.13（133）候选。隔离 Mac 的显示器电源采样为亮→灭→亮，应用保持 PID 8159，前后窗口边界一致。唤醒时 Finder 在前，点中露出的记事本编辑区后可续写，正文由 563 字符增至 580，切页返回及退出重开（PID 37995）后两处标记各保留一次，全文 SHA-256 均为 189dd63d6a87e897b3d7d4127edb3b66db9fdb26e833bcba70f38a67938d0cc1。整机休眠与锁屏仍待验证。本段仅计连续原生操作 807.635 秒，前两段累计 1552.444 秒，距 2400 秒尚差 847.556 秒。[动作、系统采样及 13 张画面](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011/artifacts/16605275643)。
- **第 50 批第三段（系统拼音及重开）**：同一 133 工程包，检查 7 次候选词操作、同机 TextEdit 对照和 36 张原生画面。输入 nihao 后，两次空格均提交「你好」，Esc 取消未留字。两次在组词中切页后正文为 ni hao，两次单击同窗查找框均取得焦点，返回正文后为 nihao。两种失焦结果都与 TextEdit 对照一致。通过菜单退出，进程 37995→65637，重开后逐字比对 1175 字符相同。本段仅计有鼠标命中的连续操作与读回 753.819 秒，前三段累计 2306.263 秒，距最低时长尚差 93.737 秒。[动作、输入回执及原图 16604909322](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011/artifacts/16604909322)。
- **第 50 批结算（12 月 12 日）**：四段与启动清单的版本、源码、ZIP 摘要和签名状态逐项一致。第 4 段点截图板「下载」，0.397 秒后读回可重试、未安装，再点「重新下载」、切至设置后返回仍为同一失败状态。待办仓库可打开，截图仓库入口未出现，延续 NP-011-OFFLINE-MODULE-001 的工程包结论。[第 4 段动作与 16 张画面，16605943319](https://github.com/haohongfei2001-png/nearpane/actions/runs/48943831011/artifacts/16605943319)。末段另计连续系统鼠标命中与结果观察 823.573 秒。四段依次为 **744.809、807.635、753.819、823.970 秒，合计 3130.233 秒（52 分 10.233 秒）**，达到 2400 秒，距 60 分钟差 469.767 秒。试跑和并行专项未另加时。输入法段 17 张 Nearpane 操作画面各有截取前后窗口栈，前置普通窗口身份及边界均相符，本次未见历史正文空白遮挡。待办新增焦点本批两组未复现，未新增产品缺陷编号。整机休眠、实体多屏和辅助功能已授权的全屏仍待验。[第 51 批 48949295372](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372) 已接续，检查四边停靠时在原文件板纵向滚至第五项、交付给 Finder 并返回最新端。
- **第 51 批第一段**（2026-12-12）：macOS 26.7.3 arm64，0.0.13（133）ad hoc 工程 ZIP，源码 4187142cb509d009eb0bf83826f0264d98ca07a0，包 SHA-256 deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583。[启动清单 16605199803](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372/artifacts/16605199803) 的试跑 60.114 秒单列。三次 Finder 拖入侧栏、仓库单件拖出及连续两次双选拖出均核对接收文件，原件保留；六次端点命中到首次对应结果计 22.538 秒。仓库前台及后台从图标与文字拖至 Chrome 草稿均收到文件。另计连续原生操作 711.221 秒，本段 **733.759 秒**。[第 1 段原始回执及画面 16607315525](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372/artifacts/16607315525)。
- **第 51 批四边文件历史**：同一 133 工程包，1024×768 普通桌面。按 F01 至 F06 从 Finder 拖入。依次实点上、下、左、右停靠，每处初始两行均为 F03 至 F06；在板内纵向滚动一次即可命中倒数第五件 F02。四次分别从原板拖到不同的 Finder 接收目录，四份均仅含 F02.txt，SHA-256 与原件一致。反向滚动一次，四处均恢复 F03 至 F06 的顺序。这里验证的是 CG 滚轮与鼠标拖放，实体触控板手势仍待验。6 次收录计 21.037 秒、4 次拖出计 14.279 秒、8 次滚动至可见项命中读回计 15.570 秒，另计持续交互 726.341 秒，本段 **777.227 秒**，累计 1510.986 秒。[32 张画面及端点、文件摘要回执 16607446949](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372/artifacts/16607446949)。
- **第 51 批第三段**（同一 133 工程包）：系统简体拼音逐键输入 nihao，空格两次分别得到「你好」，Escape 取消未写入拼音。两次切出编辑器后读回「ni hao」，两次点同窗查找后读回「nihao」，本轮 TextEdit 对照在相应切换中读回相同文本。正常退出并由新进程重开，全部 1044 字符与退出前相同。查看候选窗、进入查找、提交或取消和重开前后的原图。持续操作段实有 1317 次系统鼠标命中，另有 78 次控件可见性或请求尺寸读回未满足，AX 改尺寸单列为程序化操作。仅取同轮相邻操作与结果均有时间且间隔至多 2 秒的区间计 **740.016 秒**，拼音专项未另加时，累计 **2251.002 秒**。[第 3 段输入、TextEdit 对照、重开读回和 36 张图 16608280603](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372/artifacts/16608280603)。
- **第 51 批结算（2026-12-12）**：启动与四段的 candidate.json 逐字节一致。隔离 macOS 26.7.3 arm64 普通桌面，0.0.13（133）ad hoc 工程 ZIP，源码 4187142cb509d009eb0bf83826f0264d98ca07a0，包 SHA-256 deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583。末段实测主窗记事本→侧栏→回主窗，各在编辑器中输入、撤销、重做，三次撤销都逐字回到各自输入前的正文，三次重做都恢复输入后的正文；TextEdit 对照也得到预期文本。持续操作段计 800.797 秒，上述撤销专项保守未另加时。[第 4 段动作、输入回执与 22 张图 16608722061](https://github.com/haohongfei2001-png/nearpane/actions/runs/48949295372/artifacts/16608722061)。四段有效时间为 **733.759、777.227、740.016、800.797 秒，共 3051.799 秒（50 分 51.799 秒）**；达到 2400 秒，距 60 分钟差 548.201 秒。试跑、并行专项、未观测间隔不计入。文件同名版本交付与按展示标签查找的最新判断见 NP-011-FILE-VERSION-LABEL-001；本批无实体多屏、整机睡眠或已授权的原生全屏实操证据。[第 52 批 48954771716](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716) 已单次接续，转测 Finder 放回、同目录另一份不同内容文件保留及恢复后再次交付，待原始回执。
- **第 51 批快速查看补测**（NP-011-FILE-VERSION-LABEL-001，同一 133 工程包）：原文件移走后，从搜索 report 的三个同名结果中选中第二项，打开快速查看，用上一项、下一项依次核对。页码 2/3、3/3、2/3、1/3 所见正文分别为 Revision-2、1、2、3。切到 1/3 后直接拖动预览中的文件到 Finder，接收目录里唯一的 report.txt 摘要匹配 Revision-3；关闭后仍是 report 查询及原三个 UUID。因此无法按短码搜索时，逐份预览正文、确认后直接拖出是一条已实测的路径。两次前置复测被 Finder 窗口遮住源端点（[16607913565](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954075113/artifacts/16607913565)、[16608527045](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954312691/artifacts/16608527045)），第三次 Finder 脚本关闭临时来源窗口报 −10010（[16607823365](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954577652/artifacts/16607823365)）。改用窗口定位后双端系统命中、内容和接收结果齐全。此项额外计 0 秒。[12 张截图、页码和实际收件 16608823106](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954833615/artifacts/16608823106)。
- **第 52 批第一段**（2026-12-12）：0.0.13（133）arm64 ad hoc 工程 ZIP，源码 4187142cb509d009eb0bf83826f0264d98ca07a0，应用包 SHA-256 deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583。隔离 macOS 26.7.3 单屏普通桌面。仓库在前台、后台时分别从图标和名称拖向 Chrome 草稿，四种组合均有收件；记事本侧栏和主窗连续输入后，在侧栏撤销、重做，两处正文均分别还原前一版及后一版。按具有系统鼠标命中且同轮操作与结果相隔不超过两秒的区间，本段保守计 **736.439 秒**，专项未另加时。启动试跑 60.130 秒单列。[启动 16608387326](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16608387326) · [第 1 段 16609211965](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16609211965)。
- **第 52 批第二段**：三份测试文件实际拖入后，测试程序在首次清点发现仓库还含其他文件，主动中止，未执行删除。改在同包的独立隔离 Mac 上补测，保留此段中断记录。持续操作场景继续，按逐条命中和结果计 **808.284 秒**，前两段累计 **1544.723 秒**。[原始日志及画面 16610060654](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16610060654)。
- **第 52 批放回补测**：同一 133 工程包，隔离 macOS 26.7.3 普通桌面。从 Finder 废纸篓分别右键放回 Alpha、Beta，两个「放回」均实点系统菜单并读回原位置摘要。退出重开（PID 1272→3571），原 UUID 对应原文件，预览显示 Alpha，搜索 Alpha 只余一行，清空后三行恢复。随后分别从仓库拖出 Beta、Alpha 至两个空 Finder 目录，各只收到预期文件，完整 SHA-256 吻合；删除前置于 Alpha 保存目录内的独立备份在各检查点摘要一致。NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001 在这组操作中未复现。并行补测本轮额外计 0 秒。[端点、收件、截图 16609402535](https://github.com/haohongfei2001-png/nearpane/actions/runs/48957818378/artifacts/16609402535)。
- **第 52 批第三段**：同包七次系统拼音实操。空格提交两次得到「你好」，Esc 取消一次，切换编辑表面两次留下「ni hao」，同窗进入查找两次留下「nihao」。退出重开后比对了全部 1165 字，内容一致。持续操作计 **749.352 秒**，累计 **2294.075 秒**。前三段的未满足读回包括请求窗口尺寸与实得尺寸不一致，以及点音乐板后未出现工作区；本批启动截图实际显示「模块尚未安装」，模块页提供「重新安装」，本批未取得歌词播放证据。[第 3 段及输入前后画面 16609968057](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16609968057) · [模块状态原图 16608387326](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16608387326)。
- **第 52 批结算（2026-12-12）**：四段均为上述 0.0.13（133）4187142c 的 ad hoc 工程包。第四段在查找展开或关闭时四次从权限设置返回记事本，正文摘要四次均与离开前一致。已核对窗口画面、鼠标命中及查询读回；持续操作计 **757.907 秒**。[末段 32 张截图及动作 16610861111](https://github.com/haohongfei2001-png/nearpane/actions/runs/48954771716/artifacts/16610861111)。四段分别 **736.439、808.284、749.352、757.907 秒，合计 3051.982 秒（50 分 51.982 秒）**，达到 2400 秒，距 60 分钟差 548.018 秒。60.130 秒试跑、并行补测和未观察间隔均未加时。正式轮次中的放回专项首试中断，两个独立桌面分别补足原路径不变及被替换后的 Finder 实收，见上述 16609402535、16610411484。未新增缺陷编号，当前工程包的音乐播放、实体多屏和整机睡眠无本批验证。[第 53 批 48960340912](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912) 已接续，检查记事本导出替换与音乐模块重新安装。
- **第 53 批首段核对（2026-12-12）**：隔离 macOS 26.7.3 arm64，PR #75 的 0.0.13（133）工程 ZIP，ad hoc 签名，无 Team ID。源码 `4187142cb509d009eb0bf83826f0264d98ca07a0`，应用 ZIP SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，构建产物 `16590493310`。文件筛选后删除，再清除筛选可见 Alpha 和 Keep，外部原件摘要保留。首段计 **733.390 秒**，距 2400 秒尚差 1666.610 秒。启动试跑 59.564 秒单列。[正式首段 16611098692](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16611098692) · [启动 16610094780](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16610094780)。
- **第 53 批记事本导出首试**：先取消导出，再选已有同名文件；点击取消替换后原件字节不变，重新确认替换并立即正常退出。重开宿主 PID 已变，正文一致。导出 552 字节，去掉日期行后与原 539 字节 UTF-8 正文逐字节一致。外部 TextEdit 已打开文件，原巡检用 Apple Events 读取正文时被 macOS 的控制授权对话框挡住，接收端读回记 partial。第二段单计 **697.675 秒**，累计 1431.065 秒，距门槛差 968.935 秒。已改用可见编辑区与鼠标位置核对文本，在同包独立桌面补测，重叠时间不加计。[第二段 16612018287](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16612018287) · [接收端补测 48963333115](https://github.com/haohongfei2001-png/nearpane/actions/runs/48963333115)。
- **第 53 批导出接收端补测**：同一工程 ZIP 在全新云端桌面再次取消、替换同名文件并正常退出。重开 PID 1372→2325，正文未变。TextEdit 窗口「Nearpane 记事本.txt」可见，(109,112) 命中其文本区，完整读回的 UTF-8 内容与磁盘 47 字节的 SHA-256 同为 `2f17d88408418ad2b88bb228beaf52023f6157905cb3c5c7e565e023c7f5fe8b`，原目标内容已被替换。首试的接收端缺口已补实，独立作业与主轮重叠，新增计时 0 秒。[画面、鼠标命中、两端文本与签名 16612122025](https://github.com/haohongfei2001-png/nearpane/actions/runs/48963333115/artifacts/16612122025)。
- **第 53 批输入法检查**：同包系统简体拼音，输入 nihao 后空格两次得到「你好」，Esc 一次清除组合串，跨编辑表面两次留下「ni hao」，同窗点查找两次留下「nihao」。分别点「恢复查找」和已展开的查找框，首次点击后各五次读回均为查找框已聚焦且可编辑。正常退出后新进程读回全部 1062 字符，与退出前一致。第三段持续交互 **748.827 秒**，累计 **2179.892 秒**，尚差 220.108 秒。[同窗点击、TextEdit 对照与第三段 16612133705](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16612133705)。
- **第 53 批结算（2026-12-12）**：四段固定 0.0.13（133）`4187142c` ad hoc 工程包。已逐段核对序列 212–215、候选身份、输入时间及画面。持续交互依次 **733.390、697.675、748.827、826.342 秒，合计 3006.234 秒（50 分 6.234 秒）**，距 60 分钟差 593.766 秒。四个连续操作日志有 5418 次 CoreGraphics 鼠标事件经系统坐标命中宿主；窗口尺寸操作采用 AXSetSize。剔除尺寸设置及其读回前后的区间，仅用同一操作轮内间隔不超过 2 秒的鼠标命中、焦点及结果读回，仍有 **2882.716 秒**。独立导出补测、启动试跑、编译和未观察的等待均未加时。覆盖文件筛选删除与返回、仓库文件连续拖到网页草稿（标签和图标、前后台四种组合各两次，接收内容摘要一致）、记事本取消与替换导出、重开读回、系统拼音、待办与模块切换。末段音乐两次重装仍被签名校验阻止，已补入 NP-011-OFFLINE-MODULE-001，正式签名版音乐、原生全屏、多屏及睡眠本批未验。未新增缺陷编号。[末段 16613545449](https://github.com/haohongfei2001-png/nearpane/actions/runs/48960340912/artifacts/16613545449) · [第 54 批 48965853817](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817) 已接续，专项为待办筛选中删除、撤销与重开。
- **第 54 批首段（2026-12-12）**：固定 PR #75 的 0.0.13（133）arm64 工程包，macOS 26.7.3，ad hoc 签名，无 Team ID；源码 `4187142cb509d009eb0bf83826f0264d98ca07a0`，应用 ZIP SHA-256 `deab81140d45cc2852c1147fcf788d771a6d243825c6d8ee5b31102f243ac583`，生产产物 16590493310。Finder 单项对照后，两次从仓库拖出选中的 Alpha、Beta，接收端两份文件的名称及内容摘要均正确，原件保留。网页草稿接收端的前后台、标签与图标四组回执均通过。本段仅计有系统鼠标命中、焦点或前后读回且同轮相邻不超过 2 秒的区间，剔除 AX 调整窗口尺寸，计 **685.412 秒**，尚差 1714.588 秒。启动试跑 57.120 秒单列。批中 PR 更新至 `ce618040`，将在后续批次独立验证。[首段 16613801101](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817/artifacts/16613801101) · [启动 16613451365](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817/artifacts/16613451365)。
- **第 54 批待办恢复**：在仓库新增两条待办，按共同前缀筛选并删除其中一条；等候五秒后点击撤销，恢复行与保留行的 UUID、正文均与操作前一致。正常退出后新进程（3030→31869）再次筛选，仍精确读回同一对条目。第二段去除 AX 调宽和无回执间隔后计 **759.097 秒**，累计 **1444.509 秒**，尚差 955.491 秒。[五个阶段的画面与接收回执 16614268673](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817/artifacts/16614268673)。
- **第 54 批第三段**：在固定的 `4187142c` 工程包中核对了七次系统拼音输入。空格提交、跨编辑区切换、转入同窗查找的结果分别与 TextEdit 对照一致；首次点击查找后十次焦点采样均可编辑，正常重开后 1092 字符全文相同。第三段计 **721.783 秒**，累计 **2166.292 秒**，尚差 233.708 秒。[第三段 16615101757](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817/artifacts/16615101757)。并行专项首次使用新源码 `ce618040` 的工程包（构建产物 16614901163），单独登记在 NP-011-OFFLINE-MODULE-001，本批加计 0 秒。
- **第 54 批结算（2026-12-12）**：四段均为 0.0.13（133）`4187142c` ad hoc 工程包。仓库记事本→侧栏记事本→回仓库三次实际输入、撤销、重做，逐次核得撤销等于原文、重做等于输入后的全文；TextEdit 正对照也恢复了同一测试串。末段计 **769.075 秒**。四个独立时段 685.412、759.097、721.783、769.075 秒，合计 **2935.367 秒（48 分 55.367 秒）**，达到 2400 秒，距 60 分钟差 664.633 秒。共 5482 次经系统命中的 CoreGraphics 鼠标事件；AX 调整尺寸、启动试跑、并行新包专项均未计入。待办恢复、中文输入持久化及文件实收见前三段。正式签名包音乐、实体多屏、原生全屏与整机睡眠本批未验。[末段 16615014471](https://github.com/haohongfei2001-png/nearpane/actions/runs/48965853817/artifacts/16615014471) · [第 55 批 48971416010](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010) 已接续，将复核文件版本码搜索与展开记事本时的系统授权入口。
- **第 55 批第一段（12 月 12 日）**　[原生回执 16615858986](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010/artifacts/16615858986)。0.0.13（133），源码 ce6180401a4b72774210e6288b0ff55ae23143a3，ad hoc 工程 ZIP，SHA-256 72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9，单屏 macOS 26.7.3 arm64。文件仓库前台与后台、从文字与图标连续各拖两次，8 次浏览器收件文件均为同一 50 字节摘要，草稿保留。另核对主窗及侧栏记事本撤销、设置导航、待办增查与状态读回、37 张画面。仅计同一轮内相距至多 2 秒的系统命中点击、键盘焦点与结果读回区间；第一段 **713.243 秒**，尚差 **1686.757 秒**。启动试跑另列（16615641250）。
- **第 55 批第二段**　[回执 16616014336](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010/artifacts/16616014336)。三次 Finder 拖入、移走源文件、重开后仓库仍显示三个版本。首段留下的第四件附件也在列表，巡检脚本错误地要求整个仓库恰好三件，停在搜索前。已修正脚本，另启同包定向补测。该段另有 1453 次经系统命中核实的鼠标点击，结合焦点与结果读回计 **777.406 秒**；前两段合计 **1490.649 秒**，尚差 **909.351 秒**。搜索结果待补测。
- **第 55 批文件查找补测**　已在同 SHA 独立桌面完成此前中断的六次查找。结果已回写 NP-011-FILE-VERSION-LABEL-001。[六次查询、系统输入和九幅原图 16617086095](https://github.com/haohongfei2001-png/nearpane/actions/runs/48974435634/artifacts/16617086095)。与主轮并行，额外计时 0 秒。
- **第 55 批同分钟版本辨认**　已将筛选修复与同分钟版本识别的剩余问题分开登记在 NP-011-FILE-VERSION-LABEL-001。[带三个版本的同屏原图 full-name.png 与导入顺序](https://github.com/haohongfei2001-png/nearpane/actions/runs/48974435634/artifacts/16617086095)。同一组证据计时一次。
- **第 55 批第三段**　同包在记事本中用系统简体拼音组合输入，空格上屏「你好」、Esc 撤销组合、两次切窗和两次在同窗单击查找均有文字读回。由菜单退出再打开，PID 改变，正文前后 1149 字符全文相等。专项和压力段分别核对；按压力段逐条可计 **719.650 秒**，累计 **2210.299 秒**，尚差 **189.701 秒**。[输入、TextEdit 对照、36 幅画面和重启读回 16617536420](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010/artifacts/16617536420)。
- **第 55 批结算（2026-12-12，北京时间）**　[原生作业 48971416010](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010) 已结束，启动及四段 candidate.json 字节一致。PR #75 的 0.0.13（133）ce6180401a4b72774210e6288b0ff55ae23143a3，arm64 ad hoc 工程 ZIP，SHA-256 72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9；正式发行仍为 0.0.12。四段压力交互 713.243、777.406、719.650、797.560 秒。结算时另核对互不重叠的专项操作：第一段浏览器 dragenter 至收件摘要、双编辑器同步观察和三次撤销读回共 21.559 秒；第二段 Finder 端点命中至三次导入身份读回 9.979 秒；第三段组合输入转入查找的两组连续焦点观察 3.644 秒。四段可核实有效时长依次 **734.802、787.385、723.293、797.560 秒，合计 3043.040 秒（50 分 43.040 秒）**。2400 秒已达到，距满小时 556.960 秒。启动试跑、并行补测、AX 设置窗口大小和无操作间隔均另计 0 秒。末段 1502 次系统命中点击；权限专项在长文编辑器几何中心实际命中 AXScrollArea 时止步，尚未触发系统权限面板；原失败保留，已改为在可见视口内实测命中。[末段 16617517928](https://github.com/haohongfei2001-png/nearpane/actions/runs/48971416010/artifacts/16617517928) · [同包权限补测 48977079872](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977079872)。本批普通桌面单屏；授权后原生全屏、多屏和睡眠唤醒无本批新增验收。[第 56 批 48977096713](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713) 已接续。
- **第 55 批权限补测**　在同一 SHA 的独立 macOS 桌面，侧栏 45 行笔记的末行标记读回成功。从应用内打开系统设置后，Nearpane 主动让开，首次点击系统开关即出现管理员确认框。旧遮挡在该布局未复现。保持未授权时，另见 TextEdit 真实全屏与退出画面；授权后的行为待验。首轮编辑器误命中记录保留，此补测单列，未提高第 55 批已结算有效秒数。[长笔记、系统开关、确认框及全屏前后回执 16618176530](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977079872/artifacts/16618176530)。
- **第 56 批接续**　[作业 48977096713](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713) 已进入第一段。启动包重核为 0.0.13（133）ce6180401a4b72774210e6288b0ff55ae23143a3，arm64 ad hoc 签名，应用 ZIP SHA-256 72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9。启动试跑单列；本检查点尚无本批正式段结算。后续重点为按短码找回两份不同版本并拖入 Finder 逐件校验，以及取消系统授权确认后返回长记事本续写。[启动回执 16617049404](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16617049404)。
- **第 56 批第一段**　0.0.13（133）ce618040 ad hoc 工程 ZIP，同接续记录。仓库先选 Alpha，再改筛 Beta、全选当前可见项并删除；清除筛选和重开后仅有 Alpha、Keep，三份外部原件保留。从待办返回后 Keep 查询和原记录 UUID 均保留。仓库前后台各从图标、文字各拖两次，八次浏览器接收摘要一致。另核对 29 幅画面，重复操作区间已核 **690.637 秒**，离 2400 秒还差 1709.363 秒。[第一段 16618695825](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16618695825)。
- **第 56 批第二段**　同包完成两次不同同名版本的查找、实际拖出、Finder 收件、离开并重新进入仓库。两次收件分别核到原始版本的不同 SHA-256，详见 NP-011-FILE-VERSION-LABEL-001。压力交互 **749.203 秒**，两段已核 **1439.840 秒**，还差 960.160 秒。[筛选行、Finder 端点、收件摘要和返回画面 16619292661](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16619292661)。
- **第 56 批第三段**　系统拼音候选出现后，恢复查找及已展开的查找框均一次获得焦点，各五次读回可编辑。空格上屏、切窗和同窗查找的结果与 TextEdit 对照一致；退出再开后 1076 字符正文完全一致。压力交互 **711.800 秒**，三段合计 **2151.640 秒**，还差 248.360 秒，单独取证的拖放及焦点观察区间在结算时去重。[第三段 16619940717](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16619940717)。
- **第 56 批结算（2026-12-12）**　四段均为 macOS 26.7.3 arm64、0.0.13（133）ce6180401a4b72774210e6288b0ff55ae23143a3，ad hoc 工程 ZIP，TeamIdentifier 未设置，应用包 SHA-256 72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9。四段压力交互分别为 690.637、749.203、711.800、733.090 秒。另核得不重叠的 Finder 导入、浏览器及 Finder 收件、焦点观察、权限和续写读回 27.830、18.409、3.810、9.364 秒。四段有效时长 **718.467、767.612、715.610、742.454 秒，共 2944.143 秒（49 分 4.143 秒）**，超过 2400 秒，距满小时 655.857 秒。启动试跑另计，四段均完成，无时长缺口。覆盖文件筛选删除与重开、短码查找交付、记事本组合输入、取消权限确认并回原板续写、未授权单屏 TextEdit 全屏进入及退出。辅助功能授权后的全屏、多屏和睡眠唤醒仍待验。[系统取消、返回续写与全屏画面 16619922997](https://github.com/haohongfei2001-png/nearpane/actions/runs/48977096713/artifacts/16619922997)。[第 57 批已接续](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835)。
- **第 57 批首段回执**　隔离 macOS 26.7.3 arm64，工程候选 0.0.13（133），源码 `ce6180401a4b72774210e6288b0ff55ae23143a3`，应用 ZIP SHA-256 `72e659a85cb6985e8fac1103ceafc4c224e1a4be82c78fd10a16a61230b60aa9`，ad hoc 签名，无 Team ID。[启动产物 16620662274](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835/artifacts/16620662274) 单列。第一段已读回 Finder 单件、双件、重复双件的摘要并确认原件保留。Chrome 草稿收件共九次，文件名与 SHA-256 一致，原有草稿文字保留。仅常规操作的合格短区间累计 673.422 秒，定向场景另待整批去重。分段数据已纳入本批，未达整批门槛。[第一段 16621335608](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835/artifacts/16621335608)。
- **第 57 批记事本中断恢复**　0.0.13（133）工程包 `ce61804`。在普通桌面点进记事本仓库，点击正文并输入唯一标记。正常退出后 PID 1424 → 27374，重开读回 498 字符，全文 SHA-256 一致。再次编辑，记录画面，等 3 秒后强制终止该隔离进程；PID 27374 → 27730，重开读回 514 字符，全文 SHA-256 仍一致。两次均核对编辑前后正文与实际命中。字符已上屏且间隔 3 秒的中断恢复在该包得到验证；击键瞬间中断和输入法未提交的候选词仍待验证。[第二段 16621278165，四张前后截图与全文摘要](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835/artifacts/16621278165)。
- **第 57 批第三段**　系统简体拼音七次操作，空格两次得到「你好」，Esc 取消一次，切换模块两次保留 `ni hao`，同窗点查找再回正文两次得到 `nihao`。同机 TextEdit 在相应路径得到相同结果。菜单退出后新 PID 正文 1109 字符，和退出前一致。[第三段 16622187498](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835/artifacts/16622187498)。逐条复算前三段，遇到「仓库不可用」即断开计时，首段常规操作由 673.422 收紧为 658.325 秒。计入有起止回执的 Finder、Chrome、记事本重开和拼音区间后，前三段共 **2195.973 秒**，距 2400 秒还差 **204.027 秒**。
- **第 57 批结算**　0.0.13（133）工程候选 `ce6180401a4b72774210e6288b0ff55ae23143a3`。四段有效时长依次为 699.586、780.599、715.788、767.050 秒，去重合计 **2963.023 秒（49 分 23 秒）**，本批达标，补测缺口 0 秒。常规段仅计同一操作轮内相距至多 2 秒的系统鼠标命中、键盘焦点和结果读回，遇程序化改尺寸、不可用或缺乏命中即断开；另计有实际结果的收件、重开、组词和撤销区间。已查四段共 95 张截图与操作回执。末段从仓库正文、侧栏记事本、再回仓库分别输入，三次撤销均回到原文，三次重做均恢复输入后全文。[末段 16622314755](https://github.com/haohongfei2001-png/nearpane/actions/runs/48982871835/artifacts/16622314755)。本批音乐工作区未出现，歌词、多屏、Space、原生全屏、显示器睡眠唤醒均无本批验收。签发及启动试跑 56.626 秒、TextEdit 对照和等待均未加入上述总时长。
- **第 58 批已接续**　0.0.13（133）新版源码 `51ccc28d2309e53c81920c591ab7e52113d6969c`，ZIP SHA-256 `a4ade0d06e62f0973f168f53966281d70088435acbb0f23045b24095610d6584`，ad hoc，无 Team ID。独立核对原生候选产物 16622685082 外层摘要、内层 SHA256SUMS、Info.plist 及启动回执。启动试跑 56.055 秒单列，正式时长待分段核实。本批测试删除最新版后其余文件的标签和交付，以及从音乐按钮打开恢复入口。[本批原生作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577) · [启动产物 16623260395](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16623260395)。
- **第 58 批第一段**　同一 51ccc28 工程包。收录 50 字节文件后用另一个同名、同长度文件替换原路径，原内容 SHA-256 为 1e13d89f…，替换内容为 672e229f…。侧栏和仓库向真实 Chrome 草稿的九次投放均收到原内容，原草稿文字保留。侧栏录入后到主窗继续编辑，再回侧栏撤销与重做，两侧全文均回到相应版本。双面打开和仅主窗时的三个分组撤销均回到输入前正文。本段有效 **736.005 秒**，其中常规交互 688.229 秒，其余为接收端拖放及撤销的前后观察区间。试跑另列。[第一段 16623507080](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16623507080)。
- **第 58 批同名版本复验**　已按原编号 NP-011-FILE-VERSION-LABEL-001 更新。三次同分钟收录、移走原件后重开、删除最新版再返回、两份幸存副本拖入 Finder，均已核对；新增记录侧栏标签截断的具体条件。[第 58 批第二段原图与收件摘要](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16624376252)。
- **第 58 批完整短码与最新版本交付**　同候选独立补验。悬停 3 秒后完整短码可见，从仓库最新行拖出的文件摘要匹配第三版。该作业与长时段重叠，未另加时。[悬停前后原图、实际拖放命中与 Finder 回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48992362924/artifacts/16624740025)。
- **第 58 批第三段**　当前工程包系统简体拼音，空格两次提交「你好」，Esc 取消，跨模块两次留下 ni hao，同窗点查找后回正文两次留下 nihao。菜单退出、换 PID 重开后 1117 字符全文一致。此段 TextEdit 对照只识别到第二扇指定窗口，无法比较两窗切换；已经给后续对照增加缺窗重开与读回。三段累计 **2240.210 秒**，距门槛 159.790 秒；并行定向作业时长未另加。[第三段 16625041885](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16625041885)。
- **第 58 批结算**　隔离 macOS 26.7.3 arm64，0.0.13（133）ad hoc 工程 ZIP `51ccc28d2309e53c81920c591ab7e52113d6969c`；四段 candidate.json 逐字节相同。四段有效时长分别为 **736.005、765.094、739.112、762.465 秒**，按原始时间戳先去重后取整共 **3002.675 秒（50 分 2.675 秒）**，距最低门槛无短缺。已审 89 张正式段截图。常规段以同轮相邻系统鼠标命中、焦点及结果回读相隔至多 2 秒计算，程序化改尺寸、不可用时段即断开；另计收件、筛选至删除结果、撤销、组词及重开明确起止区间。56.055 秒试跑与并行补测均未另加。新项 NP-013-MODULE-RECOVERY-SWITCH-001 已入表。第四段实际命中音乐恢复链接；浏览器已到前台，但测试工具通过 System Events 读取地址时超时，此步先记 partial，定向补测单列。[第四段 16625765575](https://github.com/haohongfei2001-png/nearpane/actions/runs/48988946577/artifacts/16625765575)。本批未验证歌词播放、原生全屏、独立多屏及睡眠唤醒。第三段缺失的 TextEdit 对照已在同系统另一隔离 runner 补齐：五次手势分别得到「你好」、两次 ni hao、两次 nihao，与本批 Nearpane 相应操作一致。[独立补测 16624921339](https://github.com/haohongfei2001-png/nearpane/actions/runs/48993838898/artifacts/16624921339)。
- **第 58 批恢复链接补测**　0.0.13（133）工程 ZIP 51ccc28，音乐板实点「获取完整应用」后，Safari 地址栏复制回执为 nearpane.com/#download，返回 Nearpane 可见模块设置。截图未证实下载页面完成加载、安装或播放。[Safari 地址栏、输入及返回截图](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995241477/artifacts/16625277855)。并行补测单列，新增计时 0 秒。
- **第 59 批已接续**　隔离 macOS 26.7.3，0.0.13（133）候选工程 ZIP，源码 SHA 51ccc28d2309e53c81920c591ab7e52113d6969c，包 SHA-256 a4ade0d06e62f0973f168f53966281d70088435acbb0f23045b24095610d6584，签名 ad hoc，无 Team ID。已取得启动产物 16625428128，试跑 57.472 秒单列。此检查点可核算的正式时长 0 秒，距门槛 2400 秒，在途。优先核查反馈编辑、原始预览、返回和正常退出后的草稿。[启动回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995246970/artifacts/16625428128)。
- **第 59 批第一段**　0.0.13（133）51ccc28 工程包。先选 Alpha，改搜 Beta，再选中可见文件并删除；重开仓库仍有 Alpha 与 Keep，三份外部原件均有摘要。带 Keep 筛选切到待办再返回，查询和行标识保留。Chrome 前后台投放回执保留草稿文字。29 张图与动作核对，有效 735.607 秒（筛选收录及删除返回 32.491，Chrome 18.916，其他原生交互 684.200），距门槛 1664.393 秒。[原始产物 16625908532](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995246970/artifacts/16625908532)。
- **第 59 批第二段**　点击设置→关于与更新→反馈标题并向编辑区输入成功，预览按钮的实际命中未取得；巡检脚本以 77 返回。已补上在设置窗内滚轮定位并重新验点的步骤，在同包单独补测。本段只计其他可核验交互 773.569 秒，两段合计 1509.176 秒，尚缺 890.824 秒。[第二段 16626194434](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995246970/artifacts/16626194434)。
- **第 59 批反馈补测**　独立补测滚动后实际命中预览按钮。发送原文比预览多出 product、component 和 macOS=not-included；返回后原预览逐字恢复。追加「-再编辑」后导航返回及更换进程重开均保留完整草稿，未发送。此前 exit 77 保留，补测与正式段重叠，加计 0 秒。[原图、命中和退出重开回执 16626967921](https://github.com/haohongfei2001-png/nearpane/actions/runs/48998713364/artifacts/16626967921)。
- **第 59 批第三段**　系统拼音 7 例：空格两次得到「你好」，Esc 清除组合，切换模块两次留下 ni hao，转到同窗查找两次留下 nihao。菜单正常退出后，新进程 52877 的 1123 字符与退出前全文相同。逐条回执和 36 张截图核对，本段 717.074 秒，累计 2226.250 秒，尚缺 173.750 秒。[第三段 16627985544](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995246970/artifacts/16627985544)。
- **第 59 批结算**　0.0.13（133）51ccc28 ad hoc 候选，四份 candidate.json 字节一致。逐段有效 735.607、773.569、717.074、765.168 秒，取并集 **2991.418 秒（49 分 51.418 秒）**，距 2400 秒门槛无短缺。四段共 93 张截图，试跑 57.472 秒与并行反馈补测不加时。末段核对待办、侧栏与设置切换、记事本查找和仓库返回；程序化切换、调整窗口和进程存活未计作实际点击。反馈预览阻塞已同包补验；本批没有新增缺陷编号。未核实原生全屏、多屏、睡眠唤醒或签名发行包表现。[第四段 16628550797](https://github.com/haohongfei2001-png/nearpane/actions/runs/48995246970/artifacts/16628550797)。
- **第 60 批已接续**　作业 49003114272；当前公开 Release 为 0.0.12。启动时 PR #75 的 55381d5f 尚未产出成功候选，正式轮固定最近可运行的 0.0.13（133）工程 ZIP，源码 51ccc28d2309e53c81920c591ab7e52113d6969c，SHA-256 a4ade0d06e62f0973f168f53966281d70088435acbb0f23045b24095610d6584，ad hoc，无 Team ID。隔离 macOS 26.7.3 arm64。启动试跑单列；此时正式产物未出，已核验 0 秒，尚缺 2400 秒。[启动回执 16629431364](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003114272/artifacts/16629431364)。
- **第 60 批新版文件标识复验**　与正式轮分开：源码 55381d5fb7093a1614f95bd4b132df1338cdcee1，工程 ZIP SHA-256 599de253581e989890ba88ac12f6f5d2d7580b3a61a0c6159cd0549a357ee9f4，ad hoc，无 Team ID，构建 133。新版工程 ZIP 0.0.13（133）55381d5，111×63 点文件卡实拍：悬停前「#59508D 最新」完整可见。三次同路径同名收录，移走原件并重开，在仓库按「最新」拖至 Finder，收件 SHA-256 与第三版完全一致。第 58 批的紧凑标签截断在此尺寸未复现。[同名文件原图及 Finder 回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003685255/artifacts/16629127445)。并行补测不加时。
- **第 60 批新版恢复提示复验**　0.0.13（133）55381d5 工程 ZIP，普通桌面。同一路径在 51ccc28 两次都需要再次点击；现在音乐恢复提示打开时，第一次点击记事本 2/2 即切板，1 秒后仍可编辑；无提示对照 2/2。直接点击提示外已打开的记事本文字区，提示关闭，输入恰好一次且原文完整。当前工程包在该路径未复现，签名发行包待验。[同包命中、截图及文本回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003629563/artifacts/16629795391)。此定向作业与正式轮并行，单独留证。
- **第 60 批第一段**　51ccc28 工程包。仓库选三份文件，从第三行拖到第一个空 Finder 文件夹，再从第二行拖到另一个空文件夹；两个目的地均恰收三份，逐份名称及 SHA-256 匹配，原件保留，单份对照成功。网页草稿接收端也取得实际 drop 回执。核对 27 张原图及逐条动作，第一段有效 708.182 秒，尚缺 1691.818 秒。[正式第一段 16629852045](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003114272/artifacts/16629852045)。
- **第 60 批不同来源同名文件**　55381d5 同一工程包：先收录 Reports/report.txt 两版，再从 #Independent 收录较晚的另一份 report.txt，移走两处原件、退出重开。仓库和侧栏都仅标第二份为同源「最新」，拖给 Finder 后实际 SHA-256 为 432682dd…e4bf，与第二份一致。[两端命中、画面及字节回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/49005284525/artifacts/16630325962)。首次因 Finder 来源窗覆盖归档行，未发出拖放；调整测试窗口后重新实操成功。首次产物 16629019688 保留，两次均不并入长时轮。
- **第 60 批第二段**　51ccc28。普通桌面右边缘实拖，侧栏 240→272 点，复位后回到 240。TextEdit 实际进入原生全屏，窗口占满 1024×768；右侧按钮板在三个画面均可见，退出后恢复普通侧栏。测试驱动可投递输入，Nearpane 本身显示「尚未允许辅助功能」，只覆盖当前焦点屏幕。计入快捷键至首帧读回和实拖命中区间；重复稳定画面未加时。两段累计 1468.445 秒，尚缺 931.555 秒。[第二段 16630158516](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003114272/artifacts/16630158516)。
- **第 60 批第三段**　0.0.13（133）51ccc28，第三段核计 719.949 秒，累计 2188.394 秒，距 2400 秒尚差 211.606 秒。核对 36 张画面与输入回执。系统拼音输入 nihao，空格两次均得到“你好”，Esc 一次取消；带组合串切模块两次留下“ni hao”，同窗点查找两次留下“nihao”。菜单退出重开后 PID 已变，1092 字符全文与退出前一致。此段记录各操作的实际落字，不据此推断所有输入法。见[第三段产物 16630892217](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003114272/artifacts/16630892217)。
- **第 60 批结算**　0.0.13（133）51ccc28d，ad hoc 工程 ZIP。本轮四个正式产物与启动回执中的 candidate.json 逐字节一致。四段有效时长依次为 708.182、760.263、719.949、765.873 秒，去重合计 **2954.267 秒（49 分 14.267 秒）**；2400 秒目标短缺 0 秒，无需补时。正式段合计 97 张画面。末段仓库正文→侧栏→返回仓库，三次在实际焦点输入后，撤销均逐字回到输入前，重做均还原输入后全文。其他流程包括 Finder 与网页草稿接收、实拖调宽、TextEdit 原生全屏返回、系统拼音、重启、待办及设置。已扣除准备、无人等待、AX 程序化调窗、重叠定向作业与试跑。音乐工作区和截图仓库在该包未进入，Nearpane 自身辅助功能授权后、多实体屏与睡眠唤醒仍未覆盖。前三段见上；[末段 16631497360 与 22 张画面](https://github.com/haohongfei2001-png/nearpane/actions/runs/49003114272/artifacts/16631497360)。
- **第 61 批排队**　承接第 60 批已结算的 2954.267 秒；同批在途作业去重后只触发[第 61 批 49009488544](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544)。最新签名公开 Release 仍为 0.0.12。已独立按 PR #75 的校验器核对 0.0.13（133）5a41990be23f0d3d3c8434c5102ac15d1822e5ae 的[同 SHA 全模块工程产物 16631971246](https://github.com/haohongfei2001-png/nearpane/actions/runs/49006845665/artifacts/16631971246)，宿主 ad hoc，内层 SHA-256 e8778ec48393d23e0725a6e3c886cb46c227f86d26a9c4e1ee160b556d29eba5；两份模块种子与已发布的 132 签名归档逐字节一致。实际选包待启动回执。本批目前无正式段产物、有效 0 秒、尚缺 2400 秒。计划验证移除同源最新版后的实际收件、Apple Music 播放和歌词、截图模式取消后返回记事本。
- **第 61 批启动回执**　隔离 macOS 26.7.3 arm64 已启动 PR #75 当前提交 5a41990be23f0d3d3c8434c5102ac15d1822e5ae 的 0.0.13（133）全模块工程 ZIP，ad hoc、无 Team ID。现场回执的内外层摘要及两份模块摘要与独立校验相符。试跑单列：26 张画面、124 次动作、64 次正向读回、4 次预期未满足；当前正式第一段正在进行，已核验正式时长仍为 0 秒，距本批目标 2400 秒。实际音乐播放、截图及删除后交付待各自的原生回执。[启动产物 16632256317](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16632256317)。
- **第 61 批第一段回执**　0.0.13（133）5a41990be23f0d3d3c8434c5102ac15d1822e5ae、全模块工程 ZIP、ad hoc。逐条去重核算 733.302 秒：记事本双表面跨焦点撤销/重做 17.982 秒、分组撤销 14.183 秒，真实网页文件接收 17.908 秒，六类原生稳态旅程 683.229 秒；跨表面内容及网页接收哈希读回均相符。[正式第一段 16632328090](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16632328090)。
- **第 61 批第二段回执（判断变化）**　同一固定候选逐条去重核算 702.060 秒：同名文件的同源版本与不同源同名项导入、筛选删除、退出/返回、两份幸存文件实际拖到 Finder 并逐字节核对共 30.659 秒；Apple Music 本地双曲、真实歌词导入、当前句返回、主窗口独立播放与播放进度观察共 36.423 秒；稳态旅程 634.978 秒。删除同源最新版后，旧同源与不同源同名项均幸存且均不再误标“最新”，两份接收哈希相符。与此同时真实 CG 鼠标从第 46 行跨到第 47 行后，画面未形成跨行选区，系统剪贴板只读到一个空格，0.0.13（133）工程候选重新暴露 NP-011-LYRICS-RANGE-001；正式 0.0.12（132）的既有通过结论不变。[正式第二段 16633716387](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16633716387)。
- **第 61 批第三段回执**　同一固定候选逐条去重核算 718.095 秒：拼音组合输入 16.380 秒、组合态退出重开恢复 3.178 秒、六类原生稳态旅程 698.537 秒；输入串、组合恢复和新 PID 读回相符。前三段累计 2153.457 秒，距 2400 秒尚缺 246.543 秒，第四段继续在途，不把前三段虚标为达标。[正式第三段 16634236380](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16634236380)。
- **第 61 批第四段与结算**　同一固定 0.0.13（133）工程候选逐条去重核算 788.510 秒，其中截图模块/权限路径只有 1.885 秒实际物理操作计入，后续六类稳态旅程 786.626 秒。真实点击截图板后，候选应用因未获屏幕录制权限显示产品内权限引导；测试驱动本身虽有录屏权限，但未出现截图模式工具栏，因此区域切换、取消、再次进入及点记事本退出截图态均标记 **blocked/partial**，不以 AX 控件存在或场景脚本退出码冒充完成，也不据此新增产品缺陷。四段候选文件 SHA-256 完全一致；本批去重有效时间 733.302 + 702.060 + 718.095 + 788.510 = **2941.968 秒（49 分 1.968 秒）**，超过 2400 秒底线 541.968 秒，距 60 分钟 658.032 秒。启动试跑、构建、上传、空转及窗口目标宽度受 1024 点桌面上限影响的未变化读回均未计入。覆盖记事本跨表面撤销、同名文件删新版后的幸存件交付、Apple Music/完整歌词、拼音组合及重开、截图权限拒绝路径、待办/设置/仓库/侧栏/窄窗轮换；新增判断变化为 NP-011-LYRICS-RANGE-001 在该工程候选回归，其余专项未发现足以新增条目的问题。[正式第四段 16633863566](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544/artifacts/16633863566) · [整批作业 49009488544](https://github.com/haohongfei2001-png/nearpane/actions/runs/49009488544)。
- **第 62 批排队**　确认第 61 批已成功结束，当前没有同一巡检工作流在途后，只触发[第 62 批 49016564019](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019)，未重复启动。触发时最新公开签名 Release 仍为 0.0.12；Stable 开发 PR #75 头为 5627d568e89ffd42dbc330d231e724551166480f。实际版本、构建、源码 SHA、包哈希与签名状态须以本批解析及启动回执固定；当前排队/构建时间不计，有效 0 秒，尚缺 2400 秒。计划覆盖筛选删除与真实文件交付、原生全屏及侧边调宽、输入法持久化和外部界面轮换，并把跨候选证据分开记账。
- **第 62 批取包**　[启动回执 16634899986](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019/artifacts/16634899986) 固定 Stable 0.0.13（133）工程候选：源码 `213d7ac298a308d9122a1278dd579ce8377a08f0`，PR #75 取包时头为 `7f8de15e70d423f93b4f74ca6f2a134d303e96d7`，生产作业 49010792856、产物 16633557087；内层应用 ZIP SHA-256 `c6cdc1ff181ad8d2e2543df31ade6c10f3d14a384e7e53ccd10e51025e494658`，外层产物 SHA-256 `bae0dd69f3ec2eac287f105a04ccf07fd6b866b05e212545afe29ef8ab88e985`。宿主为 ad hoc、无 Team ID 的 arm64 工程 ZIP，macOS 26.7.3；公开正式 Release 仍为 0.0.12（132），不存在同版本正式签名包。四份已到候选文件 SHA-256 完全一致，启动试跑另列、不并入正式时长。
- **第 62 批前三段**　同一固定候选逐条去重核算：第一段筛选删除、真实附件交付及六类稳态旅程 **722.448 秒**；筛选为 Beta 时“全选可见”只删 Beta，先前单独选中的 Alpha 与 Keep 均在清空筛选及离开返回后保留；从文件板及仓库的物理拖放由本地 Chrome 可信事件接收，50 字节与 SHA-256 `158d92072505e2219ec72ea068ffcf150e7315bc31ec584e904c25c4181cc8d6` 一致。[第一段 16636355451](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019/artifacts/16636355451)。第二段未授权辅助功能的原生全屏、侧栏实变调宽及稳态旅程 **752.490 秒**；TextEdit 由系统状态读回 false→true→false，全屏内右侧竖向按钮板三次画面持续可见，普通桌面退出后恢复，应用设置仍明确显示未获辅助功能，故只记“未授权全屏”，不外推为授权通过。[第二段 16636232199](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019/artifacts/16636232199)。第三段七组拼音组合/失焦对照、正常退出重开恢复及稳态旅程 **713.522 秒**，实际按键、候选画面、TextEdit 对照和新 PID 全文读回相符。[第三段 16636607939](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019/artifacts/16636607939)。前三段合计 **2188.460 秒**，尚缺 211.540 秒；第四段仍在途，当前不标达标。窗口目标尺寸受 1024 点桌面上限而未实变、仓库不可用读回、准备与观察空档均已排除；前三段未出现足以新增问题条目的现象。
- **第 62 批第四段与结算**　同一固定 0.0.13（133）工程候选的第四段逐条去重核算 **757.311 秒**：待办新增/完成/查找、侧栏切换返回、尺寸变化与跨模块、设置导航、连续记事本编辑/查找、文件与截图设置均有物理事件和系统/画面读回；另有 24.164 秒外部界面轮换主要依赖 AXPress，故整段不计入有效时长，52 次未满足读回集中在未达到目标宽度等工具尝试并已排除。启动与四段 `candidate.json` SHA-256 均为 `c7d043717176e3533c69440766b678adf4a74d771cea75832c8ea6372f993e4d`；本批严格并集为 722.448 + 752.490 + 713.522 + 757.311 = **2945.771 秒（49 分 5.771 秒）**，超过 2400 秒底线 545.771 秒，距 60 分钟目标 654.229 秒。构建/排队/上传、启动试跑、空转、旧产物复审、无实变尺寸尝试与 AX-only 外部界面均未计入。覆盖筛选删除与跨入口真实文件交付、未获辅助功能权限的原生全屏及侧边实变调宽、七组拼音组合与正常退出重开持久化、文件/记事本/待办/设置/隐藏恢复轮换；未发现足以新增条目的问题。NP-011-LYRICS-RANGE-001 本批未复测，不能因 PR 后续提交而改判；仍待获得辅助功能权限后的原生全屏、实体多屏、整机睡眠/唤醒及当前候选歌词跨行选区。[第四段 16638011803](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019/artifacts/16638011803) · [整批作业 49016564019](https://github.com/haohongfei2001-png/nearpane/actions/runs/49016564019)。
- **第 63 批排队**　确认第 62 批成功结束且巡检触发标记仍停在 Batch 62 后，只更新一次标记并启动[第 63 批 49023790749](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749)，当前作业 in_progress，未重复启动。触发时最新公开签名/公证 Release 仍为 0.0.12（132），Stable 开发 PR #75 头为 `1d40b2e939959b0b03b9f0a078496e2c6190323c`；实际候选须由本批启动回执固定版本、构建、源码 SHA、内外包哈希与签名状态，排队/取包时间不计，当前有效 0 秒、尚缺 2400 秒。优先实测 NP-011-LYRICS-RANGE-001 的真实跨行选区，再推进权限恢复后的原生全屏、多屏或等价屏幕迁移、睡眠/唤醒持久化、截图取消与模块轮换；若候选跨提交则分开登记。
- **第 63 批取包**　[启动回执 16638021771](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749/artifacts/16638021771) 固定 Stable 0.0.13（133）全模块工程候选：源码 `86b3ba5f91b558a8e5eb409447febf848b00bfb2`，取包时 PR #75 头为 `1d40b2e939959b0b03b9f0a078496e2c6190323c`，相差 1 个提交；生产作业 49018725177、产物 16635893878。内层应用 ZIP SHA-256 `57653d31364660f9fbd61fd23009d43ea3e98a88ea7e3c8a6f4121f3a0951aa8`，外层产物 SHA-256 `9d23fecbe1432f18ddaafa46b8063d77e8a0957cf21f42c668b967ea953162d9`；宿主 arm64、ad hoc、无 Team ID，macOS 26.7.3，两份 0.0.12（132）正式签名模块种子通过隔离资格核验。公开正式 Release 仍为 0.0.12（132），不存在同版本正式签名包；候选在批内固定，后续 PR 提交不得倒推本包结论。
- **第 63 批前两段**　同一固定候选逐条去重核算：第一段单件/双件文件仓库真实拖到 Finder、文件板与仓库前后台及图标/标签重复拖到本地 Chrome、六类稳态旅程 **764.003 秒**；三份 Finder 收件名与 SHA-256 全部相符，Chrome 接收均为可信原生 drop，50 字节文件 SHA-256 `e1c45dd00124a74e74b2fc80535b72bcc1664abcf6b386589c7f37beb8de4913`。[第一段 16637584691](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749/artifacts/16637584691)。第二段记事本四次离开/返回的查找开闭状态与正文哈希、光标/局部选区/全选后打开查找、输入查询及退出重开持久化、六类稳态旅程 **788.466 秒**；正文 `freshbaseanchor` 在各类选区、查找输入和新 PID 重开后保持一致，未出现查找词覆盖正文选区。[第二段 16638994053](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749/artifacts/16638994053)。启动、第一、第二段 `candidate.json` SHA-256 均为 `aec8ebfb3167342d7c6b5d12a4f8e1f3ea26336a050ec3e9ddbf77b88eca124b`；前两段严格并集 **1552.469 秒**，尚缺 847.531 秒，后续段仍在途，不标达标。两段未发现足以新增条目的现象；NP-011-LYRICS-RANGE-001 尚未在本包复测。
- **第 63 批第三段**　同一固定候选逐条去重核算 **716.272 秒**：7 组系统简体拼音真实输入分别验证空格上屏、Esc 取消、带组合串切换模块、同窗切入查找及正常菜单退出重开；实际落字分别为“你好”、空串、“ni hao”和“nihao”，与同桌面 TextEdit 对照一致，退出重开后新 PID 正文全文相同。六类稳态旅程 **695.499 秒**，拼音操作 **17.597 秒**、组合态退出重开 **3.176 秒**。前三段严格并集 **2268.741 秒**，尚缺 131.259 秒；第四段继续在途，当前不标达标。输入法结果与此前同路径记录一致，未出现足以新增条目的现象；NP-011-LYRICS-RANGE-001 仍未在本包复测。[第三段 16640190651](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749/artifacts/16640190651)。
- **第 63 批第四段与结算**　同一固定 0.0.13（133）工程候选的第四段逐条去重核算 **763.247 秒**：连续记事本主窗口→侧栏→返回主窗口三处真实聚焦、输入、撤销与重做均分别读回“撤销等于本次输入前、重做等于本次输入后”，专项 **15.323 秒**；待办、侧栏、尺寸与跨模块、设置、记事本、文件/截图设置六类稳态旅程 **747.924 秒**。启动与四段 `candidate.json` SHA-256 均为 `aec8ebfb3167342d7c6b5d12a4f8e1f3ea26336a050ec3e9ddbf77b88eca124b`，作业成功结束。按段与区间去重后，本批有效时间 764.003 + 788.466 + 716.272 + 763.247 = **3031.988 秒（50 分 31.988 秒）**，超过 2400 秒底线 631.988 秒，距 60 分钟目标 568.012 秒；构建、排队、上传、启动试跑、空转、旧产物复审、无实变尺寸尝试和重叠时间均未计入。覆盖 Finder/Chrome 真实文件交付、记事本查找状态/选区/重启、七组系统拼音与 TextEdit 对照、跨主窗/侧栏撤销重做、待办/设置/仓库/侧栏/窄窗轮换；未发现足以新增条目的问题。NP-011-LYRICS-RANGE-001 本批未复测，结论保持；辅助功能授权后的原生全屏、实体多屏、整机睡眠/唤醒仍未覆盖。[第四段 16640159072](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749/artifacts/16640159072) · [整批作业 49023790749](https://github.com/haohongfei2001-png/nearpane/actions/runs/49023790749)。
- **第 64 批排队**　确认第 63 批成功结束、巡检工作流没有其他 in_progress 作业且触发标记仍为 Batch 63 后，只更新一次标记并启动[第 64 批 49030119975](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975)，未重复启动。触发时最新公开签名/公证 Release 仍为 0.0.12（132），Stable 开发 PR #75 已前进至 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`；实际候选须由下一批启动回执固定，当前排队/取包不计，有效 0 秒、尚缺 2400 秒。第 63 批候选 `86b3ba5f` 的结论不得外推到后续提交。
- **第 64 批取包**　[启动回执 16640747038](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975/artifacts/16640747038) 固定 Stable 0.0.13（133）全模块工程候选：源码 `6ecddf6fa40a3dc5a0925080290429be5d2c1eb2`，取包时 PR #75 头为 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`，相差 3 个提交；生产作业 49024313591、产物 16640386205。内层应用 ZIP SHA-256 `a8ccca1aa6b0d256ea71f486a8460ba09d950325f6263144f29916c3df8e3b7f`，外层产物 SHA-256 `d2b518502312b5703ab02c5695f5217de2bd6e5b889d67e73f34833925c979c1`；arm64、ad hoc、无 Team ID，macOS 26.7.3，两份 0.0.12（132）正式签名模块种子通过隔离资格核验。公开正式 Release 仍为 0.0.12（132），不存在同版本正式签名包；启动试跑单列，不并入正式时长。
- **第 64 批前两段**　同一固定候选逐条去重核算：第一段文件板真实 Finder 导入 **0.340 秒**、文件板/仓库向本地 Chrome 的可信原生拖放 **19.209 秒**、连续记事本跨主窗/侧栏撤销重做 **21.523 秒**、三组表面内撤销 **12.324 秒**、六类稳态旅程 **662.059 秒**，合计 **715.455 秒**；50 字节文件 SHA-256 `5d59fe8d854c54086fb4d561829405193b3e033737cc974da06bff0b46e43d5b` 在原路径移走、同路径换字节后仍由各入口实际交付原收录内容，网页原草稿保留，撤销/重做读回均相符。[第一段 16640994012](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975/artifacts/16640994012)。第二段侧栏真实拖宽与复位 **3.762 秒**、TextEdit 原生全屏进入/退出 **5.498 秒**、六类稳态旅程 **754.511 秒**，合计 **763.771 秒**；全屏内右侧竖向按钮板三次画面持续可见，退出后恢复普通侧栏。应用设置仍显示“尚未允许辅助功能”，故只记未授权当前焦点屏幕路径，不外推为授权后逐屏通过。启动及两段 `candidate.json` SHA-256 均为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`；前两段严格并集 **1479.226 秒**，尚缺 920.774 秒，后续段在途，不标达标。未发现足以新增条目的现象，NP-011-LYRICS-RANGE-001 尚未在本包复测。[第二段 16640909362](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975/artifacts/16640909362)。
- **第 64 批第三段**　同一固定候选逐条去重核算 **726.766 秒**：七组系统简体拼音真实输入 **16.276 秒**，空格两次上屏“你好”、Esc 取消、带组合串切换模块两次留下“ni hao”、同窗切入查找两次留下“nihao”；正常菜单退出重开 **2.863 秒**，PID 1718→60625，退出前后全文一致；六类稳态旅程 **707.627 秒**。画面、物理按键、TextEdit 同桌面对照和新进程读回相符，结果与此前同路径一致，不外推至所有输入法。前三段严格并集 **2205.992 秒**，尚缺 194.008 秒；第四段正在执行，不标达标。未发现足以新增条目的现象，NP-011-LYRICS-RANGE-001 仍未在本包复测。[第三段 16642670869](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975/artifacts/16642670869)。
- **第 64 批第四段与结算**　同一固定 0.0.13（133）工程候选的第四段按逐条回执去重，仅计六类稳态真实交互 **713.051 秒**；四次离开再返回记事本仓库的补充专项中，关闭查找 2 次、保持查找开启 2 次，正文前后 SHA-256 均为 `2ce94143b1a3acc1588c5559ec07f67d0fc0f73c8519a51bc34a1980cc408947`，开启路径两次均读回查找值 `probe` 且焦点仍为 `notebook-search`。模块、文件、待办、设置各页的系统命中与画面亦逐项读回；其中若干 AXPress 返回失败或控件在当前窗口不可用，已归为测试工具/当前窗口限制，不以 AX 树存在冒充真实命中，也不计有效时长。启动与四段 `candidate.json` SHA-256 均为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`，作业成功结束。按段和真实区间去重后，本批有效时间 **715.455 + 763.771 + 726.766 + 713.051 = 2919.043 秒（48 分 39.043 秒）**，超过 2400 秒底线 519.043 秒，距 60 分钟目标 680.957 秒；构建、排队、上传、启动试跑、权限页停留、截图检查、空转、旧产物复审及重叠时间均未计入。覆盖真实 Finder 导入、Finder/Chrome 文件交付、源路径替换后的归档身份、连续记事本跨表面撤销重做、查找状态/焦点/正文保持、系统拼音、退出重开、侧栏尺寸、原生全屏、待办、设置、仓库与跨模块轮换；未发现足以新增条目的问题。NP-011-LYRICS-RANGE-001 本批仍未复测；辅助功能正式授权后的原生全屏、实体多屏、整机睡眠/唤醒也未覆盖，结论不外推。[第四段 16642802232](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975/artifacts/16642802232) · [整批作业 49030119975](https://github.com/haohongfei2001-png/nearpane/actions/runs/49030119975)。
- **第 65 批排队**　确认第 64 批作业成功结束、巡检工作流没有其他 queued/in_progress 同批作业且触发标记仍为 Batch 64 后，只更新一次标记并启动[第 65 批 49036475388](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388)，未重复启动。触发时最新公开签名/公证 Release 仍为 0.0.12（132，标签 `nearpane-v0.0.12`，发行提交 `8d66e76e8fd306e0ab379a396dff234b88815670`），Stable 开发 PR #75 头为 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`；实际候选须由第 65 批启动回执固定，当前排队/取包不计，有效 0 秒、尚缺 2400 秒。第 64 批候选 `6ecddf6f` 的结论不得外推到后续提交。
- **第 65 批取包与第一段**　[启动回执 16643168046](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388/artifacts/16643168046) 固定 Stable 0.0.13（133）全模块工程候选，与第 64 批为同一包：源码 `6ecddf6fa40a3dc5a0925080290429be5d2c1eb2`，取包时 PR #75 头为 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`，相差 3 个提交；生产作业 49024313591、产物 16640386205。内层应用 ZIP SHA-256 `a8ccca1aa6b0d256ea71f486a8460ba09d950325f6263144f29916c3df8e3b7f`，外层产物 SHA-256 `d2b518502312b5703ab02c5695f5217de2bd6e5b889d67e73f34833925c979c1`；arm64、ad hoc、无 Team ID，macOS 26.7.3，两份 0.0.12（132）正式签名模块种子资格核验通过。最新公开正式 Release 仍为 0.0.12（132），没有同版本正式签名包；启动试跑单列，不并入时长。第一段逐条去重核算 **731.255 秒**：文件跨筛选选择/删除/导航专项 **31.755 秒**，Finder 向文件板真实导入 **0.236 秒**，文件板/仓库向本地 Chrome 的可信原生拖放 **17.940 秒**，六类稳态旅程 **681.323 秒**。筛选 Beta 后全选可见项并删除，读回归档只剩 Alpha 与 Keep；清除筛选、离开到待办再返回后仍一致，Keep 的稳定标识未变；Alpha/Beta/Keep 三份外部原件摘要均保持。50 字节拖放件 `np-transfer-72f3606ff9.txt` 的 SHA-256 `7a1dbb5ca01c5ae2a02398e7bc574ffd07943f3789fb516e3bee4b8f5dfb7047` 由各入口实际交付，Chrome 原草稿保留。[第一段 16644011249](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388/artifacts/16644011249)。启动与第一段 `candidate.json` SHA-256 均为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`；累计有效 **731.255 秒**，尚缺 1668.745 秒，后续段在途，不标达标。未发现足以新增条目的现象。
- **第 65 批第二段**　[第二段 16644895365](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388/artifacts/16644895365) 的步骤标签为“音乐”，但 sequence 261 按当前脚本实际路由为记事本查找／选择专项；逐条输入回执和新增画面均按实际场景审读，不将标签冒充覆盖。四次离开再返回中，关闭查找两次、保持查找开启两次，正文前后 SHA-256 均为 `8a1fffef2f11d241e3b743dbf99b3993d8f4cc4b6cd4d2fb7329339ef820d64d`；开启路径读回查询 `probe`、焦点 `notebook-search` 且 `sameBody=true`。正文光标、局部选择、全选后打开查找，以及进入模块／仓库、退出重开到新 PID 后再选择均有真实物理输入与画面。去重核算查找／选择专项 **88.625 秒**、六类稳态旅程 **688.628 秒**，本段有效 **777.253 秒**；累计 **1508.508 秒**，尚缺 **891.492 秒**，后续段在途，不标达标。启动、第一段和第二段 `candidate.json` SHA-256 均为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`。本段未发现足以新增条目的产品现象；**NP-011-LYRICS-RANGE-001 实际未执行，维持待验证，旧包结论不外推。** 这是巡检场景路由限制，不是产品缺陷；为避免同一批重复启动，在第 65 批作业结束前不改触发脚本，结束后再以单次提交纠正下一批场景。
- **第 65 批第三段**　[第三段 16645017118](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388/artifacts/16645017118) 固定同一候选（`candidate.json` SHA-256 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`）。系统拼音专项逐组核对真实字母输入、候选条、最终动作和正文结果：空格提交两次均得到“你好”；Escape 取消得到空串；切换输入源两次与同窗查找两次保留可核对的 `ni hao`／`nihao` 结果，均与各自路由预期一致。七组严格区间 **17.286 秒**；随后通过原生菜单退出，重开到新 PID 55086，全文长度 594、退出前后全文相等且末尾组合结果一致，计 **3.058 秒**；六类稳态旅程计 **694.188 秒**。本段有效 **714.532 秒**，累计 **2223.040 秒**，尚缺 **176.960 秒**，第四段在途，不标达标。输入法候选画面、实体鼠标命中、正文回执和重启持久化均已读回；未发现足以新增条目的产品现象。
- **第 65 批第四段与结算**　[第四段 16645113448](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388/artifacts/16645113448) 的 `candidate.json` SHA-256 仍为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`，与启动及前三段完全一致。六类稳态旅程按逐条系统命中、键盘输入和结果读回去重计 **762.212 秒**；另行执行的 16.243 秒外部 UI 试跑含 AXPress 回退、不可用控件和截图观察，全部不计有效时长。第四段覆盖待办创建／完成／查找、侧栏切换返回、尺寸变化、记事本编辑与查找、文件与截图设置、权限／显示器／外观／模块／仓库导航；新增画面及命中回执未见足以新增条目的产品现象。作业最终成功结束。整批严格有效时间 **731.255 + 777.253 + 714.532 + 762.212 = 2985.252 秒（49 分 45.252 秒）**，超过 2400 秒底线 **585.252 秒**，距 60 分钟目标 **614.748 秒**；构建、排队、上传、启动试跑、截图观察、空转、旧产物复审及并行重叠时间均未计入。覆盖文件跨筛选删除与身份保持、真实 Finder 导入、Finder／Chrome 拖放、连续记事本查找／选择／退出重开、系统拼音组合输入与持久化、待办、设置、权限页面、显示器设置、仓库和跨模块轮换。**NP-011-LYRICS-RANGE-001 因第二段路由错误本批仍未实际执行，维持待验证，不以步骤标签或旧包结果改变判断。** 辅助功能正式授权后的恢复、实体多屏、Space、整机睡眠／唤醒等本批未覆盖，结论不外推。[整批作业 49036475388](https://github.com/haohongfei2001-png/nearpane/actions/runs/49036475388)。
- **第 66 批排队与巡检路由纠正**　第 65 批成功结束后复核巡检工作流无 queued／in_progress 作业，才在审计分支用单一提交 `d91ef85e0a25038565b571dd3fd88b4fa386f94a` 同时更新 Batch 66 标记和一次性场景路由；该提交只改巡检脚本与触发标记，不改产品源码、发行或 PR。此前工程候选的 theme 1 会优先落入 physical-find，导致步骤标签“音乐”但未实际执行歌词；Batch 66 的第二段现明确强制 `NP_TEST_LYRIC_RANGE=1` 和真实歌词跨行选择。[第 66 批 49042559143](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143) 已由该单一提交触发，当前仅此一条运行，未重复启动。触发时最新公开签名／公证 Release 仍为 0.0.12（132，标签 `nearpane-v0.0.12`，发行提交 `8d66e76e8fd306e0ab379a396dff234b88815670`），Stable 开发 PR #75 头仍为 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`；实际候选须待启动回执固定。当前有效 **0 秒**、尚缺 **2400 秒**，Batch 65 或任何旧包结果不得当作本批结论。
- **第 66 批取包与第一段**　[启动回执 16645304900](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16645304900) 固定 Stable 0.0.13（133）全模块工程候选，与第 65 批为同一包：源码 `6ecddf6fa40a3dc5a0925080290429be5d2c1eb2`，取包时 Stable 开发 PR #75 头为 `f6f6a95c213bf72d8e4ba0cd82d3103ebd909c22`，相差 3 个提交；生产作业 49024313591、产物 16640386205。内层应用 ZIP SHA-256 `a8ccca1aa6b0d256ea71f486a8460ba09d950325f6263144f29916c3df8e3b7f`，外层产物 SHA-256 `d2b518502312b5703ab02c5695f5217de2bd6e5b889d67e73f34833925c979c1`；`candidate.json` SHA-256 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`，arm64、ad hoc、无 Team ID，macOS 26.7.3，两份 0.0.12（132）正式签名模块种子资格核验通过。最新公开正式 Release 仍为 0.0.12（132），不存在同版本正式签名／公证包；启动试跑单列，不并入正式时长。[第一段 16646625582](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16646625582) 逐条系统命中与结果回执去重后：真实 Finder 导入／多文件接收 **22.894 秒**，文件板／仓库向隔离 Chrome 的可信原生拖放 **18.918 秒**，六类稳态旅程 **658.026 秒**，合计 **699.838 秒**。多文件接收三轮均由真实拖动端点进入 Finder 并逐件读回；50 字节文件 `np-transfer-2d15aa4a60.txt` 的 SHA-256 `50bc57429395690d5893ac6a32d07d7e0b5231aa3b5807fc4146bcc9d17ca30f` 在 Chrome 收到可信 `drop`，原草稿保持。设置、模块、待办、记事本、文件／截图设置与侧栏切换的新画面均已审读；AX 查询、截图观察、工具回退及无人等待均未计时。累计有效 **699.838 秒**，尚缺 **1700.162 秒**；第二段音乐／歌词专项在途，不标达标。本段未发现足以新增条目的产品现象，NP-011-LYRICS-RANGE-001 等待第二段实测。
- **第 66 批第二段（音乐／歌词判断变化）**　[第二段 16647041957](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16647041957) 的 `candidate.json` SHA-256 仍为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`，与启动及第一段完全一致。真实 Apple Music 本地双曲、侧栏暂停／恢复、前后曲、完整歌词导入、滚动后回到当前句、行点击跳转、完整歌词页独立播放和跨行选择专项，按物理鼠标命中、播放器脚本读回、画面与剪贴板结果严格去重计 **15.287 秒**；其中同视口由第 45 行中部正拖至第 46 行中部后，画面形成连续选区，剪贴板读回 ` LINE 45\nPATROL`（15 字符、含换行），播放仍暂停于 45.0 秒，故 NP-011-LYRICS-RANGE-001 在该较新候选、该正拖方向上未复现；反向和跨视口双向未执行，问题维持开放并缩小已确认范围。随后六类稳态旅程计 **641.384 秒**；本段有效 **656.671 秒**，累计严格并集 **1356.509 秒**，尚缺 **1043.491 秒**，第三段在途，不标达标。准备、系统授权提示、AXPress 回退、截图／OCR 检查与播放器等待未计时。除上述既有问题的范围性判断变化外，未发现足以新增条目的产品现象。
- **第 66 批第三段**　[第三段 16647985109](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16647985109) 固定同一候选（`candidate.json` SHA-256 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`）。系统简体拼音七组真实输入按逐次按键、候选画面、正文读回及 TextEdit 同桌面对照去重计 **16.158 秒**：空格提交两次均得到“你好”，Escape 取消得到空串，切换模块两次保留 `ni hao`，同窗查找两次保留 `nihao`；结果与各路由预期相符。随后从状态栏原生菜单实点退出，旧 PID 1528 消失，重开到新 PID 55288，退出前后全文均为 1043 字符且完全一致，计 **3.168 秒**；六类稳态旅程计 **701.336 秒**。本段有效 **720.662 秒**，前三段累计严格并集 **2077.171 秒**，尚缺 **322.829 秒**，第四段正在执行，不标达标。输入法源已恢复为原美式键盘；准备、截图、AX 查询、TextEdit 对照本身及未满足读回均未计时。本段未发现足以新增条目的产品现象。
- **第 66 批第四段与结算**　[第四段 16648076849](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143/artifacts/16648076849) 的 `candidate.json` SHA-256 仍为 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`，与启动及前三段完全一致。六类稳态旅程按逐条物理鼠标／键盘事件、系统命中和结果读回去重计 **794.260 秒**，覆盖待办创建／完成／查找、侧栏切换返回、尺寸变化与跨模块、设置导航、连续记事本编辑／查找、文件与截图设置。另行执行的截图模块安装／权限路径共 10.436 秒墙钟，含系统提示、AX 回退、截图观察及当前权限状态，整段均未计入有效时长，也不以模块控件存在冒充实际截图完成；本段未发现足以新增条目的产品现象。作业最终成功结束。整批严格有效时间 **699.838 + 656.671 + 720.662 + 794.260 = 2871.431 秒（47 分 51.431 秒）**，超过 2400 秒底线 **471.431 秒**，距 60 分钟目标 **728.569 秒**；构建、排队、上传、启动试跑、系统授权提示、截图／OCR 检查、AX 查询与程序化回退、播放器等待、旧产物复审及重叠时间均未计入。覆盖真实 Finder 多文件接收、文件板／仓库到 Chrome 的可信拖放、Apple Music 双曲切换与暂停／恢复／前后曲、完整歌词导入／返回当前句／行点击／独立播放、同视口跨行选择、系统拼音组合输入、正常退出重开、待办、设置、模块、仓库、侧栏尺寸与跨模块长时间轮换。**判断变化仅为 NP-011-LYRICS-RANGE-001 在源码 `6ecddf6f` 的同视口正拖方向未复现；反向、跨视口双向及正式签名包仍待验证，问题不关闭。** 最新产物 ID 为 16648076849；本批没有未达时长，无需补时。[整批作业 49042559143](https://github.com/haohongfei2001-png/nearpane/actions/runs/49042559143)。
- **第 67 批完成（2026-12-13 10:20 CST）**　[作业 49048331657](https://github.com/haohongfei2001-png/nearpane/actions/runs/49048331657) 成功结束；同一审计提交 `9bb8ce28a19f09f3805db120d962bd5bd066f4d1` 仅此一条运行，未重复启动。本批固定为 **Stable 0.0.13（133）工程候选包**，源码 `6ecddf6fa40a3dc5a0925080290429be5d2c1eb2`，生产工作流 49024313591、候选产物 16640386205；App ZIP SHA-256 `a8ccca1aa6b0d256ea71f486a8460ba09d950325f6263144f29916c3df8e3b7f`，外层产物 SHA-256 `d2b518502312b5703ab02c5695f5217de2bd6e5b889d67e73f34833925c979c1`，`candidate.json` SHA-256 `87afe0a4e0629f791f5c673d14082b3d832a0cb452b25b92b3973745ad1efae9`；arm64，macOS 26.7.3，`Signature=adhoc`、无 Team ID，明确不是正式签名／公证包。启动试跑独立记账、有效 **0 秒**。四段严格有效分别为：第 1 段 [16648404608](https://github.com/haohongfei2001-png/nearpane/actions/runs/49048331657/artifacts/16648404608) **728.647 秒**；第 2 段 [16649830959](https://github.com/haohongfei2001-png/nearpane/actions/runs/49048331657/artifacts/16649830959) **687.018 秒**；第 3 段 [16649318758](https://github.com/haohongfei2001-png/nearpane/actions/runs/49048331657/artifacts/16649318758) **719.888 秒**（系统拼音真实组合输入 17.280 秒、菜单退出重开 3.131 秒、连续真实交互 699.477 秒）；第 4 段 [16650338341](https://github.com/haohongfei2001-png/nearpane/actions/runs/49048331657/artifacts/16650338341) **711.670 秒**。排除准备、截图／OCR、AX 查询、程序化回退、固定观察采样、未命中和重叠时间后，累计严格有效 **2847.223 秒**，超过 2400 秒最低要求 **447.223 秒**；距 3600 秒测试段仍短 **752.777 秒**，如实保留。覆盖 Finder 导入与文件板／仓库到 Chrome 的可信物理拖放、连续记事本主窗／侧栏跨面撤销重做、查找关闭／恢复与选区兼容、系统拼音组合输入及退出重开、权限页往返、待办、设置、模块、仓库、侧栏尺寸和跨模块长时间轮换；数据、文件哈希、焦点、全文及进程更换读回一致。Actions 第 2 段虽名为“music”，实际产物没有音乐／歌词场景，故本批**未计音乐与歌词覆盖**，也没有补做反向／跨视口歌词选择；不以步骤名或旧批证据替代真实命中。未发现可独立新增的问题，最新产物 ID 为 16650338341。批后 Stable PR #75 已推进到 `405fd899283e47745b845076f3f5529ff9565a0b`，因此本批结论只属于固定的 `6ecddf6f` 候选，不外推到新 SHA。
- **Beta R4：** 保持 [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 独立开发。

## 6. 维护规则

1. 本文件只维护当前状态、优先级、下一步和验收剩余项；完整复现过程与原始证据进入 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。
2. 问题 ID 永久稳定。相同根因补证沿用原 ID；不同根因不得为了减少编号而合并。
3. 「已验证」必须写明版本、commit、构建身份（签名/公证/ad-hoc）、macOS、真实操作、结果和证据链接；只关闭被证据覆盖的范围。
4. 未复现不等于已修复；源码测试通过不等于真实签名产品验收；一次候选通过不等于正式发行。
5. 关闭问题时，从第 1 节移至第 3 节或历史归档索引，保留 ID 和证据，不删除原始记录。
6. 明确暂缓的事项标为「暂缓」，不伪装成已关闭；Beta R4 不进入 Stable 发布阻断。
7. 当前巡检批次、版本和候选身份变化时，先更新本节基线，再继续追加证据。

## 7. 历史证据与旧链接兼容

原始完整记录见 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。下列锚点只用于兼容旧的 ISSUE_CENTER.md#... 链接，不代表对应问题仍未解决；点击后应以本文件第 1–6 节的当前状态为准。

### 问题编号锚点

<a id="np-010-archive-selection-input-001"></a>
- [NP-010-ARCHIVE-SELECTION-INPUT-001](ISSUE_HISTORY.md#np-010-archive-selection-input-001)

<a id="np-010-auto-presentation-001"></a>
- [NP-010-AUTO-PRESENTATION-001](ISSUE_HISTORY.md#np-010-auto-presentation-001)

<a id="np-010-capture-entry-001"></a>
- [NP-010-CAPTURE-ENTRY-001](ISSUE_HISTORY.md#np-010-capture-entry-001)

<a id="np-010-domain-entry-001"></a>
- [NP-010-DOMAIN-ENTRY-001](ISSUE_HISTORY.md#np-010-domain-entry-001)

<a id="np-010-file-inspection-001"></a>
- [NP-010-FILE-INSPECTION-001](ISSUE_HISTORY.md#np-010-file-inspection-001)

<a id="np-010-library-availability-001"></a>
- [NP-010-LIBRARY-AVAILABILITY-001](ISSUE_HISTORY.md#np-010-library-availability-001)

<a id="np-010-library-context-001"></a>
- [NP-010-LIBRARY-CONTEXT-001](ISSUE_HISTORY.md#np-010-library-context-001)

<a id="np-010-main-window-ia-001"></a>
- [NP-010-MAIN-WINDOW-IA-001](ISSUE_HISTORY.md#np-010-main-window-ia-001)

<a id="np-010-note-body-visibility-001"></a>
- [NP-010-NOTE-BODY-VISIBILITY-001](ISSUE_HISTORY.md#np-010-note-body-visibility-001)

<a id="np-010-note-export-001"></a>
- [NP-010-NOTE-EXPORT-001](ISSUE_HISTORY.md#np-010-note-export-001)

<a id="np-010-note-undo-001"></a>
- [NP-010-NOTE-UNDO-001](ISSUE_HISTORY.md#np-010-note-undo-001)

<a id="np-010-quit-update-block-001"></a>
- [NP-010-QUIT-UPDATE-BLOCK-001](ISSUE_HISTORY.md#np-010-quit-update-block-001)

<a id="np-010-task-presentation-001"></a>
- [NP-010-TASK-PRESENTATION-001](ISSUE_HISTORY.md#np-010-task-presentation-001)

<a id="np-010-task-recovery-001"></a>
- [NP-010-TASK-RECOVERY-001](ISSUE_HISTORY.md#np-010-task-recovery-001)

<a id="np-010-tray-feedback-001"></a>
- [NP-010-TRAY-FEEDBACK-001](ISSUE_HISTORY.md#np-010-tray-feedback-001)

<a id="np-010-tray-hit-001"></a>
- [NP-010-TRAY-HIT-001](ISSUE_HISTORY.md#np-010-tray-hit-001)

<a id="np-011-archive-copy-order-001"></a>
- [NP-011-ARCHIVE-COPY-ORDER-001](ISSUE_HISTORY.md#np-011-archive-copy-order-001)

<a id="np-011-archive-delete-ux-001"></a>
- [NP-011-ARCHIVE-DELETE-UX-001](ISSUE_HISTORY.md#np-011-archive-delete-ux-001)

<a id="np-011-archive-drag-reads-001"></a>
- [NP-011-ARCHIVE-DRAG-READS-001](ISSUE_HISTORY.md#np-011-archive-drag-reads-001)

<a id="np-011-archive-query-target-001"></a>
- [NP-011-ARCHIVE-QUERY-TARGET-001](ISSUE_HISTORY.md#np-011-archive-query-target-001)

<a id="np-011-avoidance-journal-001"></a>
- [NP-011-AVOIDANCE-JOURNAL-001](ISSUE_HISTORY.md#np-011-avoidance-journal-001)

<a id="np-011-feedback-entry-001"></a>
- [NP-011-FEEDBACK-ENTRY-001](ISSUE_HISTORY.md#np-011-feedback-entry-001)

<a id="np-011-feedback-preview-001"></a>
- [NP-011-FEEDBACK-PREVIEW-001](ISSUE_HISTORY.md#np-011-feedback-preview-001)

<a id="np-011-file-drop-identity-001"></a>
- [NP-011-FILE-DROP-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-drop-identity-001)

<a id="np-011-file-restore-identity-001"></a>
- [NP-011-FILE-RESTORE-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-restore-identity-001)

<a id="np-011-file-stale-url-001"></a>
- [NP-011-FILE-STALE-URL-001](ISSUE_HISTORY.md#np-011-file-stale-url-001)

<a id="np-011-file-version-label-001"></a>
- [NP-011-FILE-VERSION-LABEL-001](ISSUE_HISTORY.md#np-011-file-version-label-001)

<a id="np-011-horizontal-anchor-001"></a>
- [NP-011-HORIZONTAL-ANCHOR-001](ISSUE_HISTORY.md#np-011-horizontal-anchor-001)

<a id="np-011-lyrics-cache-read-001"></a>
- [NP-011-LYRICS-CACHE-READ-001](ISSUE_HISTORY.md#np-011-lyrics-cache-read-001)

<a id="np-011-lyrics-index-limit-001"></a>
- [NP-011-LYRICS-INDEX-LIMIT-001](ISSUE_HISTORY.md#np-011-lyrics-index-limit-001)

<a id="np-011-lyrics-offline-menu-001"></a>
- [NP-011-LYRICS-OFFLINE-MENU-001](ISSUE_HISTORY.md#np-011-lyrics-offline-menu-001)

<a id="np-011-lyrics-range-001"></a>
- [NP-011-LYRICS-RANGE-001](ISSUE_HISTORY.md#np-011-lyrics-range-001)

<a id="np-011-lyrics-timing-001"></a>
- [NP-011-LYRICS-TIMING-001](ISSUE_HISTORY.md#np-011-lyrics-timing-001)

<a id="np-011-lyrics-title-001"></a>
- [NP-011-LYRICS-TITLE-001](ISSUE_HISTORY.md#np-011-lyrics-title-001)

<a id="np-011-lyrics-version-001"></a>
- [NP-011-LYRICS-VERSION-001](ISSUE_HISTORY.md#np-011-lyrics-version-001)

<a id="np-011-module-enable-save-001"></a>
- [NP-011-MODULE-ENABLE-SAVE-001](ISSUE_HISTORY.md#np-011-module-enable-save-001)

<a id="np-011-note-date-undo-001"></a>
- [NP-011-NOTE-DATE-UNDO-001](ISSUE_HISTORY.md#np-011-note-date-undo-001)

<a id="np-011-note-first-click-001"></a>
- [NP-011-NOTE-FIRST-CLICK-001](ISSUE_HISTORY.md#np-011-note-first-click-001)

<a id="np-011-note-search-index-001"></a>
- [NP-011-NOTE-SEARCH-INDEX-001](ISSUE_HISTORY.md#np-011-note-search-index-001)

<a id="np-011-note-selection-drift-001"></a>
- [NP-011-NOTE-SELECTION-DRIFT-001](ISSUE_HISTORY.md#np-011-note-selection-drift-001)

<a id="np-011-note-task-search-001"></a>
- [NP-011-NOTE-TASK-SEARCH-001](ISSUE_HISTORY.md#np-011-note-task-search-001)

<a id="np-011-offline-module-001"></a>
- [NP-011-OFFLINE-MODULE-001](ISSUE_HISTORY.md#np-011-offline-module-001)

<a id="np-011-selection-transfer-001"></a>
- [NP-011-SELECTION-TRANSFER-001](ISSUE_HISTORY.md#np-011-selection-transfer-001)

<a id="np-011-task-empty-draft-001"></a>
- [NP-011-TASK-EMPTY-DRAFT-001](ISSUE_HISTORY.md#np-011-task-empty-draft-001)

<a id="np-011-toolbar-hit-001"></a>
- [NP-011-TOOLBAR-HIT-001](ISSUE_HISTORY.md#np-011-toolbar-hit-001)

<a id="np-011-tray-drag-original-001"></a>
- [NP-011-TRAY-DRAG-ORIGINAL-001](ISSUE_HISTORY.md#np-011-tray-drag-original-001)

<a id="np-avoidance-001"></a>
- [NP-AVOIDANCE-001](ISSUE_HISTORY.md#np-avoidance-001)

<a id="np-avoidance-cross-display-001"></a>
- [NP-AVOIDANCE-CROSS-DISPLAY-001](ISSUE_HISTORY.md#np-avoidance-cross-display-001)

<a id="np-capture-window-target-001"></a>
- [NP-CAPTURE-WINDOW-TARGET-001](ISSUE_HISTORY.md#np-capture-window-target-001)

<a id="np-dev-001"></a>
- [NP-DEV-001](ISSUE_HISTORY.md#np-dev-001)

<a id="np-dual-surface-001"></a>
- [NP-DUAL-SURFACE-001](ISSUE_HISTORY.md#np-dual-surface-001)

<a id="np-dual-surface-label-contrast-001"></a>
- [NP-DUAL-SURFACE-LABEL-CONTRAST-001](ISSUE_HISTORY.md#np-dual-surface-label-contrast-001)

<a id="np-dual-surface-overflow-state-001"></a>
- [NP-DUAL-SURFACE-OVERFLOW-STATE-001](ISSUE_HISTORY.md#np-dual-surface-overflow-state-001)

<a id="np-edit-menu-localization-001"></a>
- [NP-EDIT-MENU-LOCALIZATION-001](ISSUE_HISTORY.md#np-edit-menu-localization-001)

<a id="np-exit-update-001"></a>
- [NP-EXIT-UPDATE-001](ISSUE_HISTORY.md#np-exit-update-001)

<a id="np-feedback-001"></a>
- [NP-FEEDBACK-001](ISSUE_HISTORY.md#np-feedback-001)

<a id="np-feedback-cancel-001"></a>
- [NP-FEEDBACK-CANCEL-001](ISSUE_HISTORY.md#np-feedback-cancel-001)

<a id="np-feedback-draft-001"></a>
- [NP-FEEDBACK-DRAFT-001](ISSUE_HISTORY.md#np-feedback-draft-001)

<a id="np-feedback-quit-resume-001"></a>
- [NP-FEEDBACK-QUIT-RESUME-001](ISSUE_HISTORY.md#np-feedback-quit-resume-001)

<a id="np-file-auto-import-001"></a>
- [NP-FILE-AUTO-IMPORT-001](ISSUE_HISTORY.md#np-file-auto-import-001)

<a id="np-file-click-attach-001"></a>
- [NP-FILE-CLICK-ATTACH-001](ISSUE_HISTORY.md#np-file-click-attach-001)

<a id="np-file-display-time-001"></a>
- [NP-FILE-DISPLAY-TIME-001](ISSUE_HISTORY.md#np-file-display-time-001)

<a id="np-file-drag-001"></a>
- [NP-FILE-DRAG-001](ISSUE_HISTORY.md#np-file-drag-001)

<a id="np-file-filter-delete-001"></a>
- [NP-FILE-FILTER-DELETE-001](ISSUE_HISTORY.md#np-file-filter-delete-001)

<a id="np-file-import-001"></a>
- [NP-FILE-IMPORT-001](ISSUE_HISTORY.md#np-file-import-001)

<a id="np-file-trash-name-001"></a>
- [NP-FILE-TRASH-NAME-001](ISSUE_HISTORY.md#np-file-trash-name-001)

<a id="np-file-warehouse-001"></a>
- [NP-FILE-WAREHOUSE-001](ISSUE_HISTORY.md#np-file-warehouse-001)

<a id="np-file-warehouse-002"></a>
- [NP-FILE-WAREHOUSE-002](ISSUE_HISTORY.md#np-file-warehouse-002)

<a id="np-file-warehouse-003"></a>
- [NP-FILE-WAREHOUSE-003](ISSUE_HISTORY.md#np-file-warehouse-003)

<a id="np-login-item-guidance-001"></a>
- [NP-LOGIN-ITEM-GUIDANCE-001](ISSUE_HISTORY.md#np-login-item-guidance-001)

<a id="np-lyrics-current-line-001"></a>
- [NP-LYRICS-CURRENT-LINE-001](ISSUE_HISTORY.md#np-lyrics-current-line-001)

<a id="np-lyrics-detail-insets-001"></a>
- [NP-LYRICS-DETAIL-INSETS-001](ISSUE_HISTORY.md#np-lyrics-detail-insets-001)

<a id="np-lyrics-empty-reader-001"></a>
- [NP-LYRICS-EMPTY-READER-001](ISSUE_HISTORY.md#np-lyrics-empty-reader-001)

<a id="np-lyrics-full-window-001"></a>
- [NP-LYRICS-FULL-WINDOW-001](ISSUE_HISTORY.md#np-lyrics-full-window-001)

<a id="np-lyrics-import-001"></a>
- [NP-LYRICS-IMPORT-001](ISSUE_HISTORY.md#np-lyrics-import-001)

<a id="np-lyrics-line-seek-001"></a>
- [NP-LYRICS-LINE-SEEK-001](ISSUE_HISTORY.md#np-lyrics-line-seek-001)

<a id="np-lyrics-persistence-001"></a>
- [NP-LYRICS-PERSISTENCE-001](ISSUE_HISTORY.md#np-lyrics-persistence-001)

<a id="np-lyrics-row-hit-001"></a>
- [NP-LYRICS-ROW-HIT-001](ISSUE_HISTORY.md#np-lyrics-row-hit-001)

<a id="np-lyrics-session-lifecycle-001"></a>
- [NP-LYRICS-SESSION-LIFECYCLE-001](ISSUE_HISTORY.md#np-lyrics-session-lifecycle-001)

<a id="np-main-window-icon-001"></a>
- [NP-MAIN-WINDOW-ICON-001](ISSUE_HISTORY.md#np-main-window-icon-001)

<a id="np-main-window-zoom-001"></a>
- [NP-MAIN-WINDOW-ZOOM-001](ISSUE_HISTORY.md#np-main-window-zoom-001)

<a id="np-module-remove-001"></a>
- [NP-MODULE-REMOVE-001](ISSUE_HISTORY.md#np-module-remove-001)

<a id="np-module-repository-001"></a>
- [NP-MODULE-REPOSITORY-001](ISSUE_HISTORY.md#np-module-repository-001)

<a id="np-music-unavailable-surface-001"></a>
- [NP-MUSIC-UNAVAILABLE-SURFACE-001](ISSUE_HISTORY.md#np-music-unavailable-surface-001)

<a id="np-note-001"></a>
- [NP-NOTE-001](ISSUE_HISTORY.md#np-note-001)

<a id="np-note-cross-surface-001"></a>
- [NP-NOTE-CROSS-SURFACE-001](ISSUE_HISTORY.md#np-note-cross-surface-001)

<a id="np-note-ime-composition-001"></a>
- [NP-NOTE-IME-COMPOSITION-001](ISSUE_HISTORY.md#np-note-ime-composition-001)

<a id="np-note-journal-recovery-001"></a>
- [NP-NOTE-JOURNAL-RECOVERY-001](ISSUE_HISTORY.md#np-note-journal-recovery-001)

<a id="np-note-recovery-001"></a>
- [NP-NOTE-RECOVERY-001](ISSUE_HISTORY.md#np-note-recovery-001)

<a id="np-note-search-001"></a>
- [NP-NOTE-SEARCH-001](ISSUE_HISTORY.md#np-note-search-001)

<a id="np-note-search-focus-001"></a>
- [NP-NOTE-SEARCH-FOCUS-001](ISSUE_HISTORY.md#np-note-search-focus-001)

<a id="np-note-undo-input-001"></a>
- [NP-NOTE-UNDO-INPUT-001](ISSUE_HISTORY.md#np-note-undo-input-001)

<a id="np-permission-guidance-001"></a>
- [NP-PERMISSION-GUIDANCE-001](ISSUE_HISTORY.md#np-permission-guidance-001)

<a id="np-r4-lyric-viewport-001"></a>
- [NP-R4-LYRIC-VIEWPORT-001](ISSUE_HISTORY.md#np-r4-lyric-viewport-001)

<a id="np-screenshot-scroll-001"></a>
- [NP-SCREENSHOT-SCROLL-001](ISSUE_HISTORY.md#np-screenshot-scroll-001)

<a id="np-session-wake-readback-001"></a>
- [NP-SESSION-WAKE-READBACK-001](ISSUE_HISTORY.md#np-session-wake-readback-001)

<a id="np-settings-perf-001"></a>
- [NP-SETTINGS-PERF-001](ISSUE_HISTORY.md#np-settings-perf-001)

<a id="np-sidebar-entry-001"></a>
- [NP-SIDEBAR-ENTRY-001](ISSUE_HISTORY.md#np-sidebar-entry-001)

<a id="np-sidebar-minimize-001"></a>
- [NP-SIDEBAR-MINIMIZE-001](ISSUE_HISTORY.md#np-sidebar-minimize-001)

<a id="np-stable-background-cost-001"></a>
- [NP-STABLE-BACKGROUND-COST-001](ISSUE_HISTORY.md#np-stable-background-cost-001)

<a id="np-stage-manager-avoidance-001"></a>
- [NP-STAGE-MANAGER-AVOIDANCE-001](ISSUE_HISTORY.md#np-stage-manager-avoidance-001)

<a id="np-task-accessibility-001"></a>
- [NP-TASK-ACCESSIBILITY-001](ISSUE_HISTORY.md#np-task-accessibility-001)

<a id="np-task-add-focus-001"></a>
- [NP-TASK-ADD-FOCUS-001](ISSUE_HISTORY.md#np-task-add-focus-001)

<a id="np-task-persistence-001"></a>
- [NP-TASK-PERSISTENCE-001](ISSUE_HISTORY.md#np-task-persistence-001)

<a id="np-task-warehouse-001"></a>
- [NP-TASK-WAREHOUSE-001](ISSUE_HISTORY.md#np-task-warehouse-001)

<a id="np-tray-attach-critical-001"></a>
- [NP-TRAY-ATTACH-CRITICAL-001](ISSUE_HISTORY.md#np-tray-attach-critical-001)

<a id="np-tray-drag-crash-001"></a>
- [NP-TRAY-DRAG-CRASH-001](ISSUE_HISTORY.md#np-tray-drag-crash-001)

<a id="np-tray-drag-readiness-001"></a>
- [NP-TRAY-DRAG-READINESS-001](ISSUE_HISTORY.md#np-tray-drag-readiness-001)

<a id="np-tray-orientation-001"></a>
- [NP-TRAY-ORIENTATION-001](ISSUE_HISTORY.md#np-tray-orientation-001)

<a id="np-tray-refresh-001"></a>
- [NP-TRAY-REFRESH-001](ISSUE_HISTORY.md#np-tray-refresh-001)

<a id="np-ui-scroll-001"></a>
- [NP-UI-SCROLL-001](ISSUE_HISTORY.md#np-ui-scroll-001)

<a id="np-warehouse-screenshot-001"></a>
- [NP-WAREHOUSE-SCREENSHOT-001](ISSUE_HISTORY.md#np-warehouse-screenshot-001)

<a id="np-warehouse-screenshot-002"></a>
- [NP-WAREHOUSE-SCREENSHOT-002](ISSUE_HISTORY.md#np-warehouse-screenshot-002)

<a id="np-window-preview-stream-001"></a>
- [NP-WINDOW-PREVIEW-STREAM-001](ISSUE_HISTORY.md#np-window-preview-stream-001)

### 旧章节锚点

<a id="stable-012-progress"></a>
- [旧章节锚点 stable-012-progress](ISSUE_HISTORY.md#stable-012-progress)

<a id="stable-011-131-audit"></a>
- [旧章节锚点 stable-011-131-audit](ISSUE_HISTORY.md#stable-011-131-audit)

<a id="stable-011-131-followup"></a>
- [旧章节锚点 stable-011-131-followup](ISSUE_HISTORY.md#stable-011-131-followup)

<a id="stable-011-development"></a>
- [旧章节锚点 stable-011-development](ISSUE_HISTORY.md#stable-011-development)

<a id="stable-011-product-review"></a>
- [旧章节锚点 stable-011-product-review](ISSUE_HISTORY.md#stable-011-product-review)

<a id="stable-009-usage"></a>
- [旧章节锚点 stable-009-usage](ISSUE_HISTORY.md#stable-009-usage)

<a id="stable-010-product-review"></a>
- [旧章节锚点 stable-010-product-review](ISSUE_HISTORY.md#stable-010-product-review)

<a id="stable-latest-usage"></a>
- [旧章节锚点 stable-latest-usage](ISSUE_HISTORY.md#stable-latest-usage)
