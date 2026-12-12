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
| P2 | **NP-013-AX-GRANT-OCCLUSION-001** | **已确认当前布局下的遮挡，授权恢复待验证。** 0.0.13（133）`4187142c`，ad hoc arm64 工程 ZIP，macOS 26.7.3，1024×768 单屏普通桌面。保持右侧文件呈现板展开，从 Nearpane 设置打开辅助功能权限页面，再点系统提示中的 Open System Settings。预期能直接点 Nearpane 行的开关。实际系统设置中该行名称可见，开关所在列被文件板遮住，坐标 (825,292) 命中 Nearpane 的 `Keep.txt` 文件按钮。用户需先处理遮挡才能继续；本次停在命中检查，授权状态未改变。[截图及命中记录](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16593585201) | 第 47 批同包再次命中遮挡：系统开关 (825,292) 首次命中 Nearpane 记事本正文，点击文件按钮后同一点改为命中文件 `np-transfer-4c6c46b0b8.txt`。此次是切换呈现板，未收起原板。影响至少涉及记事本和文件两类呈现板。[截图和两次命中](https://github.com/haohongfei2001-png/nearpane/actions/runs/48927106010/artifacts/16596709964)。初步定位为展开的呈现板浮在系统设置右部。建议跳转权限页时临时收起或避让，返回后恢复；验收应在相同小屏上从应用入口完成授权和返回，再换宽屏核对。 |
| P0 | **NP-010-QUIT-UPDATE-BLOCK-001** | 新签名 c53f2dd：129→132 立即安装与 Sparkle 自行重启实包通过，读取原笔记和模块选择，新版正常退出；公证 DMG 新装流程通过。c53f2dd 正常退出安装也通过。8d66e76 的两个升级回执已与公开 ZIP 核对为同一 SHA-256。隔离 HTTPS 源下，129 [立即安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848393858/artifacts/16558044589)（AXPress）由 Sparkle 自行重启，[正常退出安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848399900/artifacts/16558428052)后手动重开，两路均读回原笔记和模块选择。[公证 DMG 新装](https://github.com/haohongfei2001-png/nearpane/actions/runs/48848407520/artifacts/16556268801)重开保留配置，DMG 摘要与公开资产一致；132→后续版本、公网分发及历史 127 拒绝退出的具体 guard 尚未验证。 | 用真实签名宿主覆盖自动重启、主动安装、取消后普通退出、失败重试、资料恢复及历史 127 故障条件；保留签名、公证和用户资料。 |
| P1 | **NP-TRAY-DRAG-CRASH-001** | 旧版正式宿主发生过 malloc 堆损坏；首次破坏内存的位置仍未定位。132 的拖动、原件身份和独立接收测试通过，不足以证明历史崩溃根因已消除。 | 在真实签名宿主定位首次无效写入或释放；覆盖拖动期间刷新、取消、拒收、源替换和连续拖动，并核对宿主、接收端、原图与队列状态。 |
| P1 | **NP-010-NOTE-BODY-VISIBILITY-001** | 历史上出现过仓库记事本正文单帧被空白窗口遮挡；后续样本未重现，但原始单帧仍缺同一时刻的完整窗口栈配对证据，根因未闭环。 | 取得同一时刻的原始画面、WindowServer 窗口栈、AX 命中和进程身份，区分真实遮挡、短暂绘制与采集误差。 |
| P1 | **NP-011-AVOIDANCE-JOURNAL-001** | 日志边界修订已进入 132；c53f2dd 签名实包立即安装、自动重启及新版普通退出通过。非正常终止重开、旧日志兼容与长期异常恢复仍待专项验收。 | 验证自动重启、非正常终止后重开、旧日志兼容及恢复记录回收；不得丢弃身份未知或仍存活窗口的恢复义务。 |
| P1 | **NP-MODULE-REMOVE-001** | 正常卸载、确认和资料保留已通过 #69；dd7ed46 修复自动安装与显式卸载竞态、标记写入失败回退，c53f2dd 的独立 Core 33 项及 Stable 原生 777 项通过（含两种竞态、不可写目录、重启、重试）。仍待最新签名实包故障注入，不先销项。 | 对父目录不可写、部分删除、进程中断和重启逐项故障注入；证明状态一致、可安全重试且不误删用户资料。 |
| P1 | **NP-010-LIBRARY-AVAILABILITY-001** | 零内容入口不再跳设置的源码回归通过。第 37 批补证：安装失败的音乐模块仍占据仓库，已确认偏好与实际安装状态混用；本轮已修改仓库资格判断，并新增零有效仓库、仅文件、停用文件及启用偏好不变的原生回归；正式 132 的零仓库与单文件入口已实测。8d66e76 [公开签名公证 ZIP](https://github.com/haohongfei2001-png/nearpane/actions/runs/48852001268/artifacts/16559829801)，macOS 26.7.2 arm64，24 次系统鼠标命中、15 张画面。停用已安装的音乐后，两次进入仓库均显示空态；只启用文件进入文件仓库，再停用文件返回空态。停用记事本时两次打开只读历史均读到原文，点“完成”能返回，重新启用后正文仍在。该路径与旧开发包的音乐安装失败分开判断。[同 SHA 原生测试](https://github.com/haohongfei2001-png/nearpane/actions/runs/48846655251/artifacts/16556329663) 778 项通过。c53f2dd 历史签名包不包含此项修改。安装失败但偏好仍启用的实包路径、主档及备份均不可读时的提示仍待验证。 | 验证零内容入口、停用后的只读历史、主档损坏与备份恢复；读取失败必须与空资料明确区分，不得触发模块自动启用或写入。 |
| P1 | **NP-AVOIDANCE-CROSS-DISPLAY-001** | 单屏几何、全屏和虚拟显示器断开样本已有证据；实体多显示器、真实拔插及不同显示器缩放组合尚未完成验收。 | 在实体多屏环境验证窗口归属屏、预留边缘、跨屏窗口、拔插和恢复；不得以虚拟屏测试替代实机结论。 |
| P1 | **NP-011-OFFLINE-MODULE-001** | 隔离安装目录中 13 个旧包的完整性校验通过；真实签名宿主升级后断网启动的端到端验收仍未完成。 0.0.13（133）`4187142c` 的 ad hoc 公共预设工程包实点下载截图模块后显示「当前版本的模块安装包暂不可用」并提供「重新下载」；同一界面音乐模块提示官方签名校验失败。两个入口的提示与条件应分别验证，签名正式用户影响待验。[133 工程包模块页](https://github.com/haohongfei2001-png/nearpane/actions/runs/48914673960/artifacts/16591418960)。 第 46 批在同一安装上实点两类重试。截图「重新下载」仍显示当前版本模块包不可用；宿主未内置 Riftlet，清单指向 133 专属远端包，同源码将 HTTP 404/410 映射成这条提示。音乐「重新安装」仍显示官方签名校验失败。内置歌词 ZIP 的 56,267 字节及 SHA-256 `1d0108020c21eedcf8b72bfaac2ed94cbf38f0ed1b9cf7960c443e171e1d52d0` 与清单一致。解包后 `LyricTile.nearmodule` 外层 CodeDirectory flags 为 `0x10002`（ad hoc），CMS 签名为 0 字节；宿主[验签条件](https://github.com/haohongfei2001-png/nearpane/blob/4187142cb509d009eb0bf83826f0264d98ca07a0/Sources/NearpaneCore/OfficialModules.swift#L526)要求指定团队的 Developer ID 证书。因此当前宿主反复安装此内置包无法恢复，正式签名候选仍须另验。建议分别验收发布资产可达性、签名宿主中预装的可用性，并让随附包验签失败后的可见操作与「重新获取完整应用」提示一致。[实点及结果](https://github.com/haohongfei2001-png/nearpane/actions/runs/48921166136/artifacts/16595015431) · [同 SHA 制品和清单](https://github.com/haohongfei2001-png/nearpane/actions/runs/48911633457/artifacts/16590493310) | 用正式签名升级包，在断网、已启用、已停用和已卸载状态下验证模块启动、签名拒绝及资料保留。 |
| P1/P2 | **NP-FILE-IMPORT-001、NP-FILE-AUTO-IMPORT-001、NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001、NP-011-FILE-STALE-URL-001、NP-011-FILE-VERSION-LABEL-001** | 132 的收录、迟到回执和原生副本预览回归已通过；第 36 批真实 Finder/Chrome 验收已有实际收件和摘要一致证据，第 39 批正式签名 8d66e76 再次核对单选、双选与重复双选拖入 Finder 的收件摘要，Chrome 原有草稿在九次投放后保留（[原生回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48858109446/artifacts/16563950090)）。同为 0.0.13（133）的后续工程包 `ed6f4e07e88d35e92ca7914fde02e2527822e26a`（应用 ZIP SHA-256 `4ab633e285d21a087933dbf9d32e6dd84968fca7c696fbd4f5e30a5d492e8232`）删除了额外的本进程拖放数据表示。macOS 26.7.3 arm64 普通桌面实测，从仓库图标、行名及全选三件拖至 Finder，接收文件逐一与原件摘要相等；双选两件、再次拖出两件也逐项相等，原件保留。`6923dc9a` 的摘要异常在该包上述路径未复现。第 45 批同包补测（`4187142c`，公共预设 ad hoc 工程 ZIP）已验证原址替换：收录三件后保留原件，在三个源路径分别放入同名不同内容文本。仓库图标拖出一件、行名拖出一件、全选拖出三件，Finder 五份收件分别为 48 或 49 字节，逐件完整重算的摘要都等于收录时数据、均异于替换文件；源路径中的替换件保留。原首段巡检中断记录保留，独立补测与第二段并行，额外计入本批 0 秒。[完整收件字节、端点命中及截图 16591207279](https://github.com/haohongfei2001-png/nearpane/actions/runs/48916598331/artifacts/16591207279)。[单件与三件](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588017654) · [重复双件](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16587688016)。不同身份、回投及迟到回调边界仍须按原条目分别销项。 | 分别覆盖同目录其他文件接管身份、批量排队期间源替换、外部改名、失效路径、同名版本、重启后状态；不能用一次成功拖放关闭所有子项。 |
| P1/P2 | **NP-011-LYRICS-TITLE-001、NP-011-LYRICS-VERSION-001、NP-011-LYRICS-CACHE-READ-001、NP-011-LYRICS-INDEX-LIMIT-001、NP-LYRICS-PERSISTENCE-001、NP-011-LYRICS-TIMING-001、NP-011-LYRICS-OFFLINE-MENU-001** | 132 源码回归通过；签名实包中的在线歌词、缓存长期读回及离线菜单行为仍待验证。 | 在签名 132 实包中覆盖在线/离线切换、版本选择、缓存重开、索引边界、写入失败回滚和长期读回。 |
| P2（本次焦点现象） | **NP-NOTE-SEARCH-FOCUS-001**，关联 NP-NOTE-IME-COMPOSITION-001 | **已确认于 0.0.13（133）10348276 工程 ZIP，macOS 26.7.2 arm64。** 在仓库保留查找词，回正文用系统简体拼音键入 nihao，候选条可见时点一次已有查找词。首次点击命中恢复查找按钮，候选条消失；随后 1.905 秒内五次读回均为宿主在前台、焦点停在窗口、查找框不可编辑。再点一次才出现可编辑框。对照中直接点已展开的查找框，一次即获得焦点。回正文后退出重开，101 字符全文一致。此前三种正文选区试验的查找词均留在查找框，当前证据仅支持组合输入时多需一次点击。[同包专项原图及输入回执](https://github.com/haohongfei2001-png/nearpane/actions/runs/48888797230/artifacts/16576541439) | 核查组合结束时恢复查找按钮与编辑框之间的焦点交接，一次点击后应能继续键入查询。用保留查询、空查询、已上屏中文和仍有候选四种状态核对首次键入归属、选区、正文与重开结果。0.0.13（133）ad hoc 工程包 `93d3baca` 已复现。保留查找词时首次点击后，1.950 秒内五次读回均为焦点在主窗口、查找框不可编辑；第二次点击才恢复。已展开查找框的首次点击五次采样均有编辑焦点。退出后新进程读回 1,107 字符，与退出前全文相同。[第 42 批同路径复验 16581862138](https://github.com/haohongfei2001-png/nearpane/actions/runs/48890257740/artifacts/16581862138)。后续 `6923dc9a` 的 133 工程包在同桌面复验：拼音候选出现后单击「恢复查找」及已展开的查找框，两种入口各五次采样均已能编辑、焦点在 `notebook-search`，退出重开 1139 字符全文一致。`ed6f4e07` 同版工程包的两次独立运行也各自证实一击聚焦，重开 75 字符一致；其一 TextEdit 对照未满足判定条件，完整组合输入流程只采信另一次。候选范围内原 P2 未复现，正式签名包待验。[第 44 批](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907674435/artifacts/16589981028) · [独立复验](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16589070317) · [对照不全样本](https://github.com/haohongfei2001-png/nearpane/actions/runs/48910732049/artifacts/16588876838)。 |
| P2 | **NP-011-LYRICS-RANGE-001** | 131 的起始行截断有历史证据。正式 0.0.12（132）跨行复制已验证：[原生回执 16567796102](https://github.com/haohongfei2001-png/nearpane/actions/runs/48868401501/artifacts/16567796102)。公开 ZIP 866728695，8d66e76，Developer ID 已公证，macOS 26.7.2 arm64。滚动后返回当前行，在第 45、46 行之间正拖、反拖、重复正拖，系统剪贴板三次读到同一段含换行的 25 字符文本；回到单行重新选择只复制 10 字符，旧选区未混入。右键“跳到这一句”由 Apple Music 读回暂停在 45.0 秒。 | 原缺陷在上述正式包路径未复现。在同一正式 ZIP 上，从第 45 行按住向下拖出可见区域，画面由第 39–51 行滚至第 50–62 行，系统剪贴板的 270 字符与合成歌词连续子串逐字相符（[跨视口实测 16571191142](https://github.com/haohongfei2001-png/nearpane/actions/runs/48877780087/artifacts/16571191142)）。最初向上试拖起于已有蓝色选区，截图留有文字拖影，该次排除。另用同一正式 ZIP 复测，点击正文取得长度为 0 的选区后，从第 45 行向上拖过窗口内歌词区边缘，画面从第 39–51 行滚到第 27–39 行，剪贴板读回跨第 26–45 行的 285 个连续字符，Apple Music 仍暂停于 45.0 秒；点击「回到当前句」后画面回到第 45 行。此正式包的双向跨视口拖选均未复现起始行截断。[向上复测 16571571029](https://github.com/haohongfei2001-png/nearpane/actions/runs/48878793067/artifacts/16571571029)。 |
| P2 | **NP-011-FEEDBACK-ENTRY-001** | 反馈卡片标题文字不能展开，只有左侧箭头有效；两台隔离桌面均已确认。0.0.13（133）`6923dc9a` ad hoc 工程包在同一桌面坐标依次点击标题文字、右侧留白、左侧箭头，命中同一按钮，编辑区依次展开、收起、展开。10 字和 1250 字两种草稿滚动后点击预览，内容一致，返回编辑后各三次采样都保留全文与输入焦点。返回动作有程序化调用，回执 `-25205`；按画面、焦点和内容确认结果。此构建常规窗鼠标路径未复现，键盘、窄窗与正式签名包仍待验证。[同包独立回执 16585839832](https://github.com/haohongfei2001-png/nearpane/actions/runs/48907915734/artifacts/16585839832)。 | 让标题与箭头共享整行开合命中区，并验证键盘、窄窗和常规窗行为。 |
| P2 | **NP-011-FEEDBACK-PREVIEW-001** | 点击预览后正文和确认按钮可能落在窗口下方，用户需要继续滚动才能看到预览内容。 | 在窄窗、常规窗、长短正文下从可视区底部打开预览；正文与确认动作必须进入可见区域，不能自动发送。 |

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
