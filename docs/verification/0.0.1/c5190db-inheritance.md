# 105 的限定增量验收草稿

日期：2026-11-30。冻结源码：`c5190db78b9a28c0df351dbe742332e803e84868`，版本 0.0.1（105）。**本文件是源码与证据范围映射，不是 acceptance receipt。105 的 Host SHA/CDHash、签名成品、原生结果及实际业务结果均为 PENDING；正式发行仍 HOLD。** 没有修改旧回执、发行门禁或浏览器权限限制。

## 1. 精确来源与本次变化

比较对象为正式 101 `51e81b81f07c683ff26b2f68cb7abdf07932e38e`、已阻断的签名 104 `a44ef12f6ccc404814a0082df68f9135f1e64d34` 和上述 105 Git 对象。读取 Git 原字节，未使用未提交工作树代替冻结源码。

104→105 的实际生产变化：

- 截图板当前动作反馈独占 40 pt，不再覆盖入口。最新端自然高度 52→92 pt，历史/双行 144→184 pt；开始捕获后额外高度为零。Core/UI/全屏工具同步传递这个高度。
- 最新端受压时按真实 camera 格自然滚动以保留命中尺寸；该物理 offset 不被记成用户历史锚点。历史身份及相对位置仍由真实用户滚动更新。
- 音乐板移除整个板上的 `accessibilityElement(children: .contain)` 和 `lyric-panel` 标识，修正覆盖 transport 的 AX 容器；歌词和播放控制业务未改。
- 构建号改为 105；新目录/下载包按 105 身份产生。安装兼容仍只接受精确的旧 101/103 Riftlet 资源及原始回执，不代表旧包已升级为 105。
- DEBUG 原生验收增加反馈的真实错误、几何、像素和物理入口/取消观察。验收代码与最终签名 App 的普通业务观察分别绑定。

| 冻结 105 的关键源文件 | 实算 SHA-256 |
| --- | --- |
| `Sources/NearpaneTray/TraySurface.swift` | `248274bfdefb62479fba49b3a4c9538d348fbd700c55ba37a24894fdf788c56c` |
| `Sources/NearpaneTray/TrayModule.swift` | `38b7c4202add79a752d0a151ec8feba6a011d871223dc5955c717ed7863b15d5` |
| `Sources/NearpaneTray/TrayWarehouseScroll.swift` | `4567bc9edf224944534471d99350c67b39bade10f799f2e3d17b646e9dfac835` |
| `Sources/NearpaneCore/Layout.swift` | `39f32c473f4d6ecaeb47ff2d909f37b1bcbc05668faf5aa45e654364be20c9d4` |
| `Products/LyricTile/Sources/LyricUI/LyricPanelView.swift` | `0c8342502f5ee0eafa9b3c70fb5133fa774200315b2bbc0ea056404d7c31ff8e` |
| `Dependencies/domains.lock.json` | `2a74f229d9163842b34b5ce82d43b7b31cfa8f76d373fd43b1ca82073b035ddf`；与 104 全文件相同 |
| `scripts/public-release.py` | `77486ed48959985e3ce9901068fcd510436110357ab39422c1f58d23ca686f78`；18 项门禁原样保留 |

### 未变输入的核验

[104 增量审查](104-incremental-inheritance.md) 的原始证据及完整摘要继续保持原版本；本次重新将 105 与其比较。105 的 Riftlet 上游提交、103 项原始源文件摘要映射与资源路由仍同正式 101；上游附加适配器及浏览器程序没有变化。`ProductDraftBinding`、`LegacyDraftTargetPinning`、`AcceptanceTargetGuard.js`、`TrayCollection`、`CaptureFolderConsent` 全文件与 101 相同。草稿保护源文件仍为 `103df531b7cf576c31c9bce64b8e1deb2411c292c5d1606c9f432091b39161a3`。

`TrayOwner` 与 104 全文件相同；捕获适配、窗口身份/成图后端及 QueueStore 仓库补丁也与 104 相同。`HostSession`、`ManagedWindowBoundary`、`PublicBoundaryPolicy`、`PublicBoundaryAvoidance`、`BoundaryChangeTracker`、`WindowPermissionProbe` 与正式 101 全文件相同。105 的 `EdgeWindowController` 已新增反馈高度传参，因此不能将整个边缘窗口布局称作与 101 相同。

Music 的 `NativePlayers`、`PlaybackController`、`PlaybackTypes`、`NearpaneLyricsModule` 与正式 101 全文件相同，授权/控制路径的既有局部比较仍成立。**旧播放业务可以限定继承；105 新 AX 容器的实际命中必须新增观察。101 当时错误的在线歌词来源不能通过代码未变或旧播放 PASS 被消除。**

## 2. 可引用证据及不能越过的边界

| 证据 | 已核验的范围 |
| --- | --- |
| [101 浏览器点按](../public-release-0.0.0/automatic-update/2026-11-30/browser-click-51e81b8-verified.json) 与 [原生拖拽](../public-release-0.0.0/automatic-update/2026-11-30/browser-drag-51e81b8-verified.json) | 原始 `PASS_SCOPED`：当时 Edge/ChatGPT 临时空草稿，两图追加 0→1→2、不覆盖、不发送；另一次拖拽产生一个预览。不是 105 或当前站点现场结果，未证明非空 ChatGPT 草稿文字保持。八个资源在 104 成品中与 101 索引完全相同；105 成品字节读回仍 PENDING。 |
| [101 Music 权限恢复](../public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-verified.json) | 仅既有 Nearpane→Music Automation 撤销、拒绝引导、正常重授与播放/暂停恢复。不是首次授权、浏览器授权或 Screen Recording 拒绝/恢复结果。 |
| [7f / build101 系统截图收录](../public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json) | 指定任务目录内两张系统窗口 PNG 的识别、连续入库及原图/副本哈希一致；其中第二张有明确外部 `screencapture -x -l` exit0。不是全局快捷键/普通默认目录，也不是 105 内部 capture 对外部 watcher 的替代证明。 |
| [7f / build101 普通窗口避让和恢复](../public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json) | 一个自有普通窗口 R0→R1，停用及正常 Host 退出均恢复。恢复控制器未变；旧坐标不能证明 V2.3 新边距或 105 反馈增加高度后的所有几何。 |
| [104 普通签名会话](a44ef12-ordinary/README.md)、[两张窗口对照](a44ef12/public-owned-window-comparison.json)、[私有原件摘要](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/a44ef12-ordinary/private-evidence-digests.json) | 签名 Host104 的同应用重叠双窗正确原图；各自到期、真实滚轮历史/返回；两张过期图真实 file-URL 拖入自有接收器。第二次输入原始状态为 `INCOMPLETE/dropTargetChanged`，但接收器独立确认第二图交付；保留该区别。真实历史点击随后暴露长反馈遮挡，104 因此阻断。不是 ChatGPT 附加验收。 |
| [104 CI 身份](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/a44ef12/ci-identity.json) 与 [原生回执](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/a44ef12/receipt.json)、[视觉回执](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/a44ef12/visual-receipt.json) | 原生 DEBUG Core61、Visual35，含真实菜单；签名 104 有独立干净安装、普通启动/退出/重启成功记录。不能改写为 105 成品成功，或覆盖后来的反馈阻断。 |
| [105 音乐 AX 自有夹具](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/0.0.1/music-ax-105/receipt.json) | 只证明夹具中的故障复现/修正观察；不是最终 105 App 的真实 Music transport 成功。 |

本次重算：104 普通会话 README=`6883fd39e3f452d64468f8375202122dba68e3c69728b31e4574d87f17580403`；窗口对照 JSON=`25c4d87598eabe43f7556279bc2de27d012836a57d3169e3633d854fe5add38f`；私有摘要索引=`0225bc12b1d500a7388a9763c54407e67ba9732368c629323f529415701ec73a`；104 CI 身份=`7a1afa522a2e8a9ab044b4ab41167b02dd5a51bdf969d4b1a5e1277851ca0ce0`；音乐 AX 夹具回执=`4216278086f0e1de8c2ff804f49a6fb3823ff7144c3b452e054160b40422a0a6`。私有原件未因索引存在而被本审查冒称重新观测。

## 3. 最小新增业务顺序

以下全部是 **待执行/待关联结果**，不是完成记录。发行负责人已报告普通 Host 均退出、只恢复了原 101 模块及配对回执、保留当前用户资料；105 启动前应以新的只读快照绑定真实起点，不复用旧 104 PID 或假定旧资产数量。

1. **一次成品绑定和启动。** 精确完整 CI→签名/公证/Gatekeeper→新目录冻结105。记录 Host SHA/CDHash、DMG/ZIP 和两个模块 archive SHA；实读 App draft guard 与 Riftlet ZIP 内八资源，对比 101 原索引。干净安装观察复用现有 smoke，记录真实105身份及普通首开/退出/重启，不增加权限排列试验。
2. **一次普通会话覆盖两板与新音乐命中。** 保存原播放器状态、资料/设置与模块清单。真实悬停并读取三个 transport 控件；实际 hit 必须解析到目标按钮后才投递输入，核对 Music 的播放/暂停及曲目变化，保留暂停板/歌词。核对实际曲目、封面、歌词来源和相邻正常句间停顿。最终恢复原播放器状态；不把输入前拒绝当作音乐动作失败或成功。
3. **一次长附加错误→恢复截图闭环。** 使用自有、已到期图，在真实历史行点击已明确不受支持的自有接收器，保留失败和前台目标；真实滚回最新端。原生画面必须显示独立两行反馈、完整 camera/file，实际 camera hit 不落在反馈上。物理点击直接开始默认窗口截图，反馈高度归零、三模式与取消盖片可见；模式切换/真实取消仍有效，旧异步结果不复活板内提示。至少保留 latest92、history184、capture52/144 的实测框和原始 PNG；DEBUG 设置失败 producer 仅补充同一布局，不代替这次实际附加错误。
4. **资源与资料只走必要一条链。** 将一次 Riftlet 正常下载/启用、停用/删除/重新下载与105 archive/配对 receipt读回合并，确认 queue/media 保留、原 enabled 选择保留；音乐预装105由首次启动和实际安装回执绑定。音乐删除后不自动装回的旧同代码证据可限定引用，不为包号增加所有模块×版本矩阵。正常退出后比较新会话前后的原资产、文件、配置和偏好，只接受列明的自有测试变化；正常重开确认资料与设置。锁文件 inode 和其他用户资料不回滚。
5. **如已有运行中的外部目录收录，可顺手补一次。** 不更改系统截图位置/权限、不复制旧 task 书签。向已经授权且当前可用的同一目录，用系统 `screencapture -x -l <ownedWindowID>` 写唯一自有 PNG；核对真实截图元数据、恰好一次入库、源文件/私有副本/记录的尺寸与 SHA。无此授权时保留旧指定目录范围，不另造全局快捷键 PASS。
6. **完成一次新更新/发布读回。** 私有 build100→105 必须真正下载、验签、正常退出安装、普通重开及资料回读；只生成 feed 或 seal 不算升级。它不是普通101现场升级。正式放行后读回官网指向的105 DMG及生产 appcast/ZIP的完整身份，保留101历史成品。

104 的双窗口逐像素对照和两张真实历史拖出可与未变后端/拖拽实现组合继承，105 只补改变了的反馈/命中/布局；若新会话再拖一张图，可复用同一自有接收器并记录真实 file URL/哈希与无额外 click，不必重复完整旧浏览器矩阵。当前 Browser host authority 拒绝仍有效，不绕过；任何非空浏览器草稿结论仍须相应真实证据。

## 4. 18 项门禁收口映射

表内是所需证据与范围，不是状态赋值；正式 `validate_acceptance` 的18项集合、当前 source/Host绑定和证据哈希要求不变。

| 原门禁键 | 可限定继承的部分 | 105 必须新增或绑定的最小结果 |
| --- | --- | --- |
| `clean_install` | 101/104 的安装、正常退出/重启先例 | 精确105新签名制品的现成 clean-install smoke；当前 App/模块/首次启动身份。 |
| `first_launch_no_unrelated_permissions` | 101/104 普通首启，未变默认模块/启动路径 | 与上项同一105启动记录；实际 Info无无关麦克风/语音/服务声明、仅两正式模块。无需重复首次TCC全部排列。 |
| `real_music_playback` | 未变 NativePlayers/PlaybackController 的101 Music行为 | 新签名105一次实际播放/暂停及当前曲目/进度；与新AX命中共用会话。 |
| `real_music_pause_resume_seek_switch_exit` | 101既有暂停/恢复/seek/切歌/正常播放器退出范围 | 新105改变的可见transport命中与实际动作；保留真实状态恢复。未改变的seek/exit可引用原限定结果，不扩所有播放器矩阵。 |
| `real_artwork_and_lyrics` | 101只验证过的本地片段、暂停保留，已有103/104证据须单独绑定 | 本轮真实歌曲/来源/封面/相邻歌词时序；101错误在线来源不继承为正确。当前未读到足够同输入真实来源回执，PENDING。 |
| `riftlet_download_install` | 安装器既有流程与资源路由 | 新105目录的实际下载、archive/manifest/签名/安装回执与八资源字节；兼容旧101/103不能写成已安装105。 |
| `system_screenshot_collection` | 7f/build101指定目录外部watcher；104实际交互成图后端 | 新105 Core绑定；若已有授权则追加一张外部系统PNG收录。内部capture不能独自证明外部watcher。 |
| `real_browser_attachment` | 101真实空草稿点击附加及原样适配器/资源 | 新成品资源、草稿保护和新集合→选择→请求链/反馈恢复绑定。结论写限定增量继承；不写105当前ChatGPT现场PASS。非空草稿仍无证据。 |
| `multiple_attachments_and_drag` | 101两图追加/不发送，104两张历史file-URL真实交付 | 新105相关源/资源绑定及改动后的命中/资料保护；自有接收器不是浏览器composer，原第二次输入中断保留。 |
| `permission_deny_reauthorize_recover` | 101仅Music既有Automation撤销/恢复，相关代码未变 | 新105成品/同一权限路径绑定，新反馈行不遮恢复入口；不外推到首次、浏览器或Screen Recording权限。 |
| `module_disable_delete_reinstall` | 101 Music已验证恢复语义及旧流程、105未变核心删除实现 | 与Riftlet105下载共用一次停用/删除/重新下载和数据/选择读回；音乐预装105身份另已绑定。不得以checkbox状态代替实际包/receipt。 |
| `combined_modules` | 101组合先例、104两板真实会话 | 同一105音乐+截图/错误恢复会话及原生框；无需额外持续压力矩阵。 |
| `four_edges_light_dark` | 104 Core61/Visual35原画，未变中性材料/菜单图标 | 精确105新Core/Visual结果与原PNG，新增反馈92/184、不重置历史及cancel；数量读取实际回执，不写死61。 |
| `restart_and_data_preservation` | 101升级/重启及104原资产保留记录 | 新105本轮前后manifest/资产/原文件/配置差异、正常退出/重开；与升级结果共用，不整profile覆盖。 |
| `host_avoidance_disable_and_exit_restore` | 同一自有普通窗的101恢复控制器与记录 | 当前源/参数关系；105反馈高度改变布局，原生新几何负责该变化。若本轮再测普通窗，复用自有窗和正常退出；不宣称旧坐标证明所有新边缘/屏幕。 |
| `no_unreleased_services_and_resource_health` | 正式两模块边界、101有界进程/文件观察 | 精确105包验证和同业务会话的有界进程/资源读回；不把一次观察写成长时间性能测试。 |
| `website_download_readback` | 无法由旧包继承新下载身份 | 正式放行后官网链接→105 DMG实字节/哈希、签名、公证、版本读回。保持现有prepublish规则。 |
| `application_automatic_update` | 未变更新机制的101既有运行先例 | 新105私有更新闭环+资料读回、生产appcast/ZIP签名/长度/hash读回；精确注明起点，不能把100路径改称101现场升级。 |

## 5. 外部收录的已知授权入口

101 原收据的精确目录是 `/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316/home/Downloads`，属于旧 copied/task profile。原 consent 相对库路径为 `Riftlet/nearpane-capture-source.json`，SHA `eee71836467d217084b7106b0e613a25c074154925492017414f113d376d38f3`；不是已证明当前普通用户有权使用的目录。

正常入口在截图设置：“选择系统截图保存文件夹…”打开原生目录 picker。`collectionEnabled=true` 时显示“停止收录系统截图”；有保存授权但未运行时出现“重新核对原截图目录/忘记原截图目录”并保留 issue。`hasSavedCollection` 不等于正在收录。授权包含 path/device/inode/birthSeconds/birthNanos/bookmark；恢复使用 withoutUI/withoutMounting 并验证目录身份。选择目录还必须等于 `SystemCaptureLocationProvider` 只读的当前 macOS 截图位置（location缺失才fallback Desktop）。本审查未访问新的用户路径或当前 Mac 设置，当前授权目录仍需发行负责人从已获授权的 UI/回执确认。

## 6. 待补身份与视觉复核

- 105 Host SHA-256 / CDHash / DMG / ZIP：**PENDING**。
- 实际已安装音乐、Riftlet版本及配对archive SHA：**PENDING**，不得从构建号推定。
- 精确105完整CI、Core/Visual与最终签名普通会话原件及摘要：**PENDING**。
- 收到原画后优先目视：空/最新反馈行与完整双入口；历史反馈与同一顶部图片锚点；点击后默认窗口cancel与三键；取消后没有旧提示复活；有反馈时的顶部/底部压力布局；实际音乐hover控件无遮挡。语义、像素、业务结果须相互对应，不能仅凭AX标识或check数量放行。

出现新失败时保留原始结果，按真实缺陷修复和重新绑定；本文件不将任何待验项自动改为PASS，也不因为继承范围存在就覆盖已观察到的产品错误。
