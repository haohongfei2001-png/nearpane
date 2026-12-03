# Nearpane 0.0.2（107）增量验收范围与发行入口

本文件是**证据范围、继承依据及剩余验收要求**，不是 107 的 PASS、GO 或发行收据。最终结果须绑定冻结源码、正式签名 App、模块目录及 DMG/ZIP 的真实哈希；尚未执行的项目保持未验证。本文不改写发行门禁，不把设计图、编译成功、AX 标识或合成播放状态当作真实使用结论。

## 1. 可靠基线与本轮边界

正式基线是 **0.0.1（105）**，源码 `530027fb992a1f756993a199c39c6441d1095805`，Host 可执行文件 SHA-256 `ddddfc3311127ca6273405c9b708b31744b26ba845b46221084fdca122110c40`。[105 FINAL][b-final] 记录正式 Release、公开下载、签名更新源及实际生产 101→105 升级；它们不能被更早的工程候选替代。

[105 release-readiness][b-ready] 的状态是 `READY_FOR_PUBLIC_READBACK`，不是最终公开 GO。[105 acceptance][b-acceptance]、[最终 release-verification][b-verified] 和 [production-upgrade][b-upgrade] 合起来说明后续限定验收、公开读回及生产升级完成。107 的取证和发布应保持同样的阶段区分。

107 继承成熟的音乐板、截图与文件板、唯一管理主窗口、菜单栏图标、正式模块安装机制、签名公证及原更新公钥。106 属于独立 R4 工程候选，不是本版升级基线；本次公开目录不加入 Spaces、Saytile 或其他未独立取得发行资格的模块。[当前发行记录][v24-readme]

### 继承规则

1. **继承到具体子结论。** 每条应保留原收据路径、SHA、受测版本、执行环境、操作与限制；不能只写“105 全部通过，所以 107 通过”。源收据为 HOLD/FAIL 的，只能引用其中已经独立核实的命名子项，保留原总状态。
2. **以实际改动判定影响。** 对照正式 105 源码及依赖锁，而不是只比较产品版本。`PlaybackController` 的异步发布、当前源进程身份、托盘导入/删除、模块兼容安装以及全屏 Host 链均有本轮修改，必须有新增证据。
3. **原生证据分层。** DEBUG 原生夹具、普通签名进程、最终下载成品分别记录身份。一个夹具可以证明真实 AppKit 窗口、鼠标命中及状态转移，同时仍不能证明真实播放器或正式安装包。
4. **资料用受控样本。** 新增截图、文件、删除及浏览器附加操作使用本次专用样本；资料保留用清单、数量、哈希和必要设置差异核对。已有个人截图、歌词正文、浏览器草稿不作为新增测试内容。
5. **一个操作可覆盖多个门槛。** 下表维持既有 18 项名称，但实际执行合并为第 3 节的五组；不重新跑未变化的全部历史矩阵。

## 2. 对应既有 18 项正式门槛

名称与 [public-release.py 的 `REQUIRED_CHECKS`][release-script] 一致。表中的“必须新增”是 107 的取证要求，不代表已经执行。

| 门槛 | 105 可限定继承的部分 | 107 必须新增的最小证据 |
| --- | --- | --- |
| `clean_install` | 105 的安装流程和故障解释可作为基线；其旧成品身份不继承。 | 对最终公证 107 DMG/ZIP 实际安装、普通启动、正常退出和重开；记录 App 身份、签名、公证票据、Gatekeeper、两个模块的实际初始状态。隔离新资料环境即可，不再重跑无关旧迁移。 |
| `first_launch_no_unrelated_permissions` | 音乐预装、截图按需下载、无语音/其他实验权限的产品策略不变；105 不覆盖全部 TCC 组合。[b-acceptance] | 新用户启动时只读全屏观察不弹无关权限；AX 未授权时提示及唯一权限页入口可用，授权后读数恢复。确认新包没有麦克风/语音识别权限和实验 Services，已有显式关闭全屏选项不被默认值覆盖。 |
| `real_music_playback` | 105 的实际 Music 读取、播放器连接及歌曲来源记录仍是历史依据。 | 在普通正式 107 进程中真实播放，独立读取播放器状态/播放位置并对照板上进度；至少一次桌面↔全屏展开/收起全过程，确认同一歌曲和播放状态连续。合成快照不够。 |
| `real_music_pause_resume_seek_switch_exit` | 未修改的底层 transport 协议无需把全部播放器重新测试一遍；不能沿用旧“退出路径未变”的结论覆盖本轮 source/publication 修改。 | 同曲播放→暂停→拖动或点击进度→恢复；一次切歌；A 暂停后 B 开始播放接管，B 暂停保留、B 退出后不留陈旧 B 状态。记录延迟发布没有回写旧状态/位置，实际命令作用于正确播放器。见 B 组。 |
| `real_artwork_and_lyrics` | 已核实的错误在线歌词体拒绝、正确源恢复、暂停歌词保留和普通句间不误判间奏，可继承对应的已限定来源；不扩大为所有歌曲或所有网络响应。[b-music] | 实播下核对当前曲封面和标题随切歌/源切换更新；静止状态无封面、真实悬停控制态显示封面、离开恢复；至少一个暂停与播放状态的歌词/进度对照。VoiceOver 保持可达控制的例外单列。 |
| `riftlet_download_install` | 下载、验签、原子安装的未变设计及历史资源字节证据可继承；旧 ZIP 身份不能替代 107 新目录。 | 模块自身独立合格并公开固定 107 URL 后，新用户实际下载截图模块，核对新目录、归档、签名及 install receipt。兼容白名单新增测试之外，发布前还须在普通 107 中用受控的既有 105 模块安装状态验证离线沿用；当前包下载失败仍可用旧包，不复活删除意图。生产 105→107 的原安装与资料核对在正式 feed 发布后单列。[module-compatibility] |
| `system_screenshot_collection` | 未变外部目录 watcher 仅继承 101 命名子项；105 对照的窗口截图引擎可保留旧精确成图证据。不把内部截图冒充系统快捷键/外部收录。[b-acceptance] | 107 实际窗口、区域、全屏三模式及可点击取消；桌面/全屏共用会话和仓库，至少一次真实提交截图、连续下一张、正确成图与导入；取消后没有迟到新图。新拖入及永久原图删除另见 C 组。 |
| `real_browser_attachment` | 旧 Edge 158/ChatGPT 空测试草稿中的追加与不发送结论，及相同适配资源可作协议基线；105 自身未声称新的浏览器现场测试。[b-acceptance] | 本轮 QueueStore 选择/退休屏障和托盘命中有变，在一个实际支持的浏览器和专用未发送测试草稿中重新完成一次附加；核对附件、原图仍保留、未发送。删除/退休图不能被旧点击提交。无需全浏览器重跑。 |
| `multiple_attachments_and_drag` | 历史多图追加和浏览器拖出协议未变，但旧 owned receiver 不等于浏览器。[b-acceptance] | 同一测试草稿完成两张不同图片的追加及一次拖出；真实从 Finder 拖入至少两份受控文件，显示接收反馈且形成自有副本，外部文件不变。慢 provider→停用/退出的已受理导入用确定性测试补齐，不能丢第二份文件。 |
| `permission_deny_reauthorize_recover` | 已有限定 Nearpane→Music Automation 撤销/恢复，未声称首次授权、浏览器或录屏撤销全覆盖。[b-acceptance] | 新全屏 AX 未授权/撤销/恢复路径；音乐权限错误以 Nearpane 正确名称指引，恢复后的实播和操作有效。录屏/浏览器 permission 代码未改时保留旧范围，只核对本次截图/附加正常授权路径，不额外穷举全部 TCC。 |
| `module_disable_delete_reinstall` | 105 停用/删除/下载重装保留用户资料和显式停用选择的原则有效。[b-modules] | 新兼容 PIN、导入等待、仓库删除恢复及全屏曝光参与生命周期：截图模块停用、删除、重新下载后原有未主动删除资料不变；停用时仓库可读；新版本不撤销 tombstone；显式重装走 107 目录。音乐只做受本轮播放/挂载改动影响的停用重开检查。 |
| `combined_modules` | 105 两板共存、成熟板主体、错误提示不遮操作的原生基线有效。 | 同一 107 进程中两板共存；只音乐、只截图和两板组合没有幽灵入口/空文件夹格；全屏展开保留原板直接操作，正在截图时切换布局/收起仍能取消，音乐不换会话。 |
| `four_edges_light_dark` | 不变的普通桌面布局和设计 Token 可引用 105 的限定原生矩阵；105 Mac Visual 原 FAIL 保留，不补写为通过。 | 新精简侧栏四边收起/展开和正常命中区；右侧主场景浅/深色、动画关键帧、三模式及 rail 取消；真实截图/悬停状态。物理旋转、热插拔、第二块屏幕只记实际执行的环境，计算几何测试不能冒充硬件实测。 |
| `restart_and_data_preservation` | 105 的原资料归属、正常退出、既有迁移路径和旧生产升级清单可作为比较方法。 | 发布前验证普通 107 正常退出/重开及私有更新前后资料：新导入受理后能落盘，删除失败/中断恢复正确，原图/附加记录/音乐绑定/模块选择/全屏和更新偏好保留。生产 105→107 的日常资料清单在 feed 发布后的真实升级中另行核对；主动测试删除的 ID 单独列出，不能掩盖其他差异。 |
| `host_avoidance_disable_and_exit_restore` | 原普通窗口避让/关闭恢复服务未变部分及 105 几何子项可继承，不重跑所有历史窗口类型。[b-acceptance] | 一个受控普通窗口的进入/退出原生全屏：全屏时无预留和无窗口改写，普通桌面恢复原避让语义；正常关闭/退出恢复。补检查已识别全屏→空白普通 Space、Mission Control、菜单栏和 Dock，以确认新呈现链不持续隐藏或拦截系统操作。 |
| `no_unreleased_services_and_resource_health` | 既有两模块边界、未改签名规则、历史短时资源样本可参考；105 十余秒采样不是 107 的资源证明。 | 精确 107 包清单无被禁止 helper；正式包保留的只读 reader 可独立观察全屏。运行、收起、停用、退出后核对 helper/poller/窗口归属，记录有限时长 CPU/RSS/退出结果；不声称长时间压测。 |
| `website_download_readback` | 只继承发布方法、域名和渠道约定，旧字节/HTTP 结果不可继承。 | Host 发布后，回读实际官网处于 `READY_FOR_PUBLIC_READBACK` 的 107 文案、manifest、固定下载链接及完整匿名 DMG/ZIP/模块，确认与最终签名产物一致，形成首次 18 项 GO 的网站证据；此时生产 feed 仍为 105。新签名 feed 发布后的原字节回读单列为后续发行收据，不提前声称完成，也不以草稿、上传或部署成功代替公开下载。 |
| `application_automatic_update` | 原 Sparkle 实现、公钥、更新偏好策略可继承；105 的私有 100→105 或生产 101→105 不能证明新 107 成品升级。 | 发布前以私有工程 **100→107** 的真实检查/下载/正常退出安装/同 home 普通重开及资料核对形成限定证据；准备命令不计执行，不宣称验证过自动 relaunch。生产 feed 放行后再完成真实 **105→107** 检查/下载/正常退出安装/普通重开，核对新签名、原图和全部原偏好，单列最终升级收据。显式检查不能写成已重新验证 24 小时定时触发，私有 100→107 不能写成生产 105→107。 |

## 3. 最小执行组合及现有自动化的实际覆盖

### A. 冻结构建、针对性回归和原生全屏

使用 [experience-v24 workflow][v24-workflow] 的精确源码构建和筛选测试，保留 CI 日志、受测 SHA、运行环境以及失败尝试。新增关注 `PlaybackPublicationTests`、`OfficialModulesTests` 的历史包兼容、`ScreenshotArchiveDeletionTests`、`FileTrayTests`、`TrayCaptureSessionTests`、`TrayWarehouseTests` 与 fullscreen/Host 观察测试。不因普通 `State` 别名兼容修正而重新验收所有未变产品页面。

[experience-v24.py][v24-runner] 与 [ExperienceV24Acceptance.swift][v24-native] 使用独立真实 AppKit 全屏窗口，经过实际 `NativeDesktopProvider → DisplayPanels → FullscreenPresentation → FullscreenToolPanelController`，执行实际鼠标命中、四边 rail/展开、三模式取消、首选项关闭/重新开启和原生画面/关键帧。读取它生成的每个结果；入口存在本身不计通过。

其明确边界必须随收据保留：音乐是作者提供的暂停夹具；截图只选择/切模式/取消，不故意提交成图；不合成或声称 Mission Control、Dock、三指手势、显示器旋转/热插拔。因此 B/C 组的实播与实际保存、普通正式包中的全屏观察、系统手势仍需相应增量取证，不能由该 DEBUG 收据包办。

### B. 一段真实音乐会话

先记录实际播放器/版本、当前受控歌曲、暂停位置及测试前设置，再合并完成以下序列：

1. 同曲播放→暂停→调整位置→恢复，期间进入/退出原生全屏，展开/收起工具板；独立播放器时钟与板上进度一致，旧异步结果不回写。
2. 一次 next 或 previous，确认歌曲身份、标题及悬停封面同时更新。
3. A 暂停→B 播放接管→B 暂停保留→B 退出；记录实际当前源的结果，不要求干涉另一播放器发声，不臆造已退出播放器的状态。
4. 静止、真实 hover、离开及暂停画面；VoiceOver 如启用，按持续可达控制的对应规则评审。

同一序列可以覆盖 `real_music_playback`、`real_music_pause_resume_seek_switch_exit`、`real_artwork_and_lyrics`、`combined_modules` 的受影响部分。只核对少量已知正确歌词及一个普通句间停顿，不重新验证整个在线曲库。旧错误源的具体限定证据保留，不为节省时间改成全曲“匹配正确”。

现有 [observe-public-music.py][music-observer] 是旁路取证器，出口 `OBSERVED_NOT_QUALIFIED`，不执行播放器操作，也不直接给视觉/发行 PASS。调用前核对其 CLI 已支持 `0.0.2/107`；不允许用 105 参数伪装 107。若入口尚未支持，应记录并完成该身份适配或使用绑定真实 107 身份的已有原生取证方式。

### C. 一组截图、文件、仓库和附加操作

用专用窗口和文件产生可核对原图：普通桌面与全屏至少各实际提交一次截图，三模式按新增原生序列检查；图像内容/尺寸和相应目标相符。继续连续截图、浏览历史、收起/重新展开并确认同一图和滚动位置；退出取消后等待一次正常回调窗口，不能出现迟到截图。

从 Finder 真正拖入两份受控文件，观察收录反馈、原文件及自有副本；再把测试图附加到一个支持浏览器的专用空草稿，两图追加及拖出可在同一草稿完成，确认没有发送。旧浏览器协议证据作为补充，不能覆盖本轮换过的托盘命中和 QueueStore 屏障。

在主窗口仓库明确将一张本次测试原图移到废纸篓：实际媒体路径消失、废纸篓可恢复、外部源不变、托盘与仓库一致、旧选择不再附加该图。IO 失败、预留中的附件、迟到回调和退休标记后退出的恢复由隔离确定性测试覆盖；不需要为了补故障矩阵改坏用户资料目录。模块保持停用时也须打开仓库，验证中断删除的完好原图能重新出现且业务没有被启动。

### D. 模块、安装、权限及资料保存

合并新安装与模块生命周期：当前 107 音乐随包安装，截图从新目录下载；旧 105 的截图包离线沿用，已有停用选择及 tombstone 不变。一次显式删除→恢复安装验证新目录；失败下载和各旧版本/非法资源用 `OfficialModulesTests` 补足，避免重复人工下载每个历史版本。

全屏权限路径新增验证：没有 AX 时安静启动、设置说明可达；一次实际授权恢复读取。捕获期间若 AX 证据失效，rail 撤销后选择器自己的 Escape 仍能退出；这项退出结论应有操作记录，不能只凭代码。普通桌面、主窗口及菜单栏做与本轮入口变化相关的短检查，专属菜单栏图标不重新设计或全量验收。

资料比较按测试前后清单核对：原图库、文件副本、操作审计、歌词绑定、模块 enabled/deleted、截图默认模式/可见期限、全屏开关与更新偏好。仅把本次显式新增/删除及系统正常更新时间列为预期差异；正常退出等待已受理导入，不强制杀进程制造“升级完成”。

### E. 精确成品、更新与公开读回

签名、公证、安装容器、最终资源目录、官网资源和 feed 都是新身份，必须重新取证。旧验收可免去部分业务重跑，不能免去 107 的签名/公证和完整下载检查。

[public-release.py gate][release-script] 要求源码与可执行文件匹配、Developer ID、Apple 接受、Gatekeeper 和 18 项受限定 PASS；`--prepublish` **仅**允许 `website_download_readback` 保持 `NOT_RUN`，输出 `READY_FOR_PUBLIC_READBACK`。它不允许以“稍后再测”为理由跳过音乐、截图或实际私有更新循环。17 项预门禁完成前，官网和生产 feed 保持 105；预门禁后发布精确 Host 并将官网置为 107 的 READY 状态，完成匿名下载，才取得首次 18 项 GO。新 feed 发布与生产 105→107 排在 GO 之后，继续各自产生真实收据。

隔离更新排练与生产更新分两条证据：目前 [stage-private-upgrade-103.py][private-upgrade] 已显式支持 `--target-version 0.0.2 --target-build 107`，但仍使用已经登记的私有工程 **100** 基线，只生成准备命令；必须实际执行生成计划、完成精确 107 安装/重开/资料核对后，才能形成这一有限排练结论。真实生产 **105→107** 仍应在正式渠道发布后单独记录，不能把 100 的 PID、资料或截图改名替代。

## 4. 已取得的资源兼容比较与尚待确认项

[module-resource-compatibility.json][module-compatibility] 保存本次匿名下载三个完整公开 ZIP 的大小/SHA、原 manifest、14 文件资源映射以及当前 lock 的 8 个适配文件对照。

| 已发布资源包 | 完整 ZIP SHA-256 | 字节数 | 原 manifest 的 min/max |
| --- | --- | ---: | --- |
| Riftlet 101 / 0.0.0 | `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81` | 284533 | 101 / 101 |
| Riftlet 103 / 0.0.1 | `9c975413786db66ebba675ee88539d817adf2e185e388995aa19d7701c76d464` | 284542 | 103 / 103 |
| Riftlet 105 / 0.0.1 | `d589fc39f477cc23892131265f8b6132c6bebdfadbaabe292d0f4564fc97db44` | 284541 | 105 / 105 |

三包 `Contents/Resources` 的相对路径→SHA-256 映射完全相同，规范化映射摘要为 `93e549fb70638cdf2110c87972e9e505d73202cad98896632adc91b981188231`；8 个适配文件逐字节等于当前依赖锁，upstream source receipt 的解码值也一致。这支持 107 对已经安装资源做精确白名单兼容，不支持放宽所有旧版本、重新签写旧 manifest 或下载旧包充当新目录。

这份比较没有运行 macOS 签名、公证或真实启动，也尚未比较最终 107 ZIP。正式成品出来后，还需核对其实际资源与该当前源码输入一致；所有旧安装每次启动仍经过 manifest 和正式签名验证。更改过的 Host 编译代码不在资源 ZIP 内，仍须完成本轮业务验收。[OfficialModules.swift][module-store] / [domain_resources.py][resource-policy]

## 5. 正式发行的现有入口与最小顺序

以下入口沿用现有工具；目录变量需绑定这次冻结候选的真实绝对路径，输出目录必须新建。签名身份、Keychain profile、发布工具 archive 和历史输入目录使用授权 Mac 已登记的实际值，不在文档中制造凭据或伪造旧路径。

1. **冻结源码并绑定已有增量证据。** 完成本轮相关修复，记录 clean commit，核对 A–D 中已完成的源码、DEBUG 原生和历史限定证据；普通正式进程项目在第 4 步完成。保留首次失败及修复后结果。版本、依赖及产品源码变化后只重做对应受影响部分，不把旧失败总状态改为通过。
2. **构建、签名、公证唯一候选。** 使用现有私有 staging 入口，避免 File Provider 改写封包元数据；完整变量和身份见 [执行清单](RELEASE-EXECUTION.md)。`notarize` 提交 App/含原生代码的模块，完成 staple、最终 DMG 公证及 Gatekeeper；不要提前把 ad-hoc DMG 当正式安装包。用同一正式 DMG/ZIP 建立独立工程 draft，取得真实 asset ID，供干净安装 CI 和私有更新使用。

   ```sh
   NP_V24_BASE="$(mktemp -d /private/tmp/nearpane-candidate-base.XXXXXX)"
   NEARPANE_FROZEN_SOURCE=1 bash scripts/build-app.sh release --prepare-candidate-base "$NP_V24_BASE"
   python3 scripts/public-release.py prepare "$NP_V24_BASE/Nearpane.app" "$NP_V24_CANDIDATE" --identity installed-product
   python3 scripts/public-release.py notarize "$NP_V24_CANDIDATE" --keychain-profile "$NP_NOTARY_PROFILE" --identity installed-product
   python3 scripts/public-release.py verify "$NP_V24_CANDIDATE/Nearpane.app" --distribution
   ```

3. **模块独立合格后，先公开固定模块资源。** 核对模块自身签名、含原生代码的模块公证、资源健康和新旧资源对照，才发布 `nearpane-modules-0.0.2-107` 的准确 ZIP 与目录；不覆盖任何已发布 URL。模块发布不表示 Host 已合格。新 Host 的真实 Riftlet 下载硬绑定该公开 URL，不能把模块发布推迟到包含下载门槛的 Host 预门禁之后。
4. **用最终产物完成安装、私有更新及普通正式进程增量。** 绑定 App/ZIP/DMG/模块哈希；完成干净安装、A–D 中剩余正式进程项目、107 真实模块下载与受控旧安装资源离线沿用。私有更新入口显式传入 `--target-version 0.0.2 --target-build 107`、实际工程 draft/ZIP asset ID 和新输出目录，执行生成的 `feedCommand`、`sealOnlyCommand`，再完成真实私有 100→107 退出安装、同 home 普通重开与资料核对。准备命令本身不计执行。生成现有格式的 acceptance，证据须在 receipt 目录树内、有真实 SHA，并保留所有继承原件的字段与范围。
5. **17 项预门禁后，发布 Host 与官网 READY。** 执行 `python3 scripts/public-release.py gate "$NP_V24_CANDIDATE" --acceptance "$NP_V24_ACCEPTANCE" --prepublish`；此时仅网站读回可未运行。取得 `READY_FOR_PUBLIC_READBACK` 后发布精确 `nearpane-v0.0.2` Host，tag 绑定候选原源码；官网 manifest 写入真实 107 元数据及 READY 状态，等待 Pages 完成。生产 feed 此时仍保持 105。
6. **匿名下载，取得首次 18 项 GO。** 完整回读官网 READY 页面、manifest、公开 Host DMG/ZIP 与模块，核对固定 URL、版本、来源、完整字节数与哈希；用这些真实原件补足 `website_download_readback`。再执行 `python3 scripts/public-release.py gate "$NP_V24_CANDIDATE" --acceptance "$NP_V24_ACCEPTANCE"`。没有新 feed 或生产升级结果时，明确记录它们尚未执行，不能塞入该阶段证据。
7. **生成、发布并回读原公钥签名 feed。** 在公开 Host ZIP 已存在、18 项 GO 已取得后使用现有入口：

   ```sh
   python3 scripts/prepare-update-appcast.py --tools-dir "$NP_SPARKLE_TOOLS" --tools-archive "$NP_SPARKLE_TOOLS_ARCHIVE" --output "$NP_V24_FEED" --candidate "$NP_V24_CANDIDATE" --acceptance "$NP_V24_ACCEPTANCE"
   ```

   该入口会重新执行 prepublish gate 并核对已公开的准确 Host ZIP；输出仍是签名准备收据，不代表网站已部署，也不覆盖已有最终 GO。保留它的原始范围与 acceptance SHA，将网站 manifest 改为 GO，原字节发布生成的 `appcast.xml`。部署后匿名回读 manifest、feed 与资产，保存新的发布收据，不手改签名 XML 或准备收据。
8. **最后单列生产 105→107。** 正常退出私有 107，再用原日常资料普通启动安装位置的 105，实际检查→下载→正常退出安装→普通重开为 107。核对原资料、偏好、原签成品和进程身份，保存最终生产升级记录与发行索引；不能拿私有 100 的 PID、资料或截图替代。这项未完成时保留未完成状态，不反向伪造发布前证据。

### 历史输入定位及隐私范围

105 的原生输入/图片索引在 [音乐 evidence manifest][b-music-manifest]、[模块 evidence manifest][b-modules-manifest] 及 [生产升级 manifest][b-upgrade-manifest]。音乐原会话相对根明确是 `105-530027f`；索引包含 `actions/music-…/input.json` 等原件名和 SHA。部分私人绝对路径在公开摘要中被有意删去，应从授权 Mac 当前已有会话索引读取真实路径，不补写猜测路径、不打开个人业务内容。

旧公开 Riftlet 101 文件的实际登记路径 `/private/tmp/nearpane-auto-update-20261129/public-0.0.0-101-51e81b8/Nearpane-0.0.0-101-riftlet.zip` 可从 [105 所保留的资源原始 SHA 索引][b-resource-index] 回查。它是历史输入定位，不是 107 输出位置，也不保证临时目录目前仍存在。私有更新工具仍有自身文件 SHA/版本组合检查；失去输入时应恢复可核实的原件，不能跳过这些检查。

## 6. 最终记录应回答的问题

- 哪个 clean source、App、DMG、ZIP、模块及 feed 取得本轮资格；哪些是 DEBUG/工程证据。
- 18 项各自新证据、继承子项、原始状态与剩余限制；特别区分真实播放器、真实截图提交和真实系统全屏。
- 105→107 实际更新与资料保留是否完成；私有 100→107 是否只是独立排练；没有重测的 24 小时自动触发、其他播放器/屏幕不扩大声明。
- 原生画面、点击结果、业务结果和状态切换后的保留性是否相符；已知失败有没有如实保留。

本清单完成不等于产品验收完成。发行负责人据实际新收据更新 107 的状态，保留上述继承范围，满足原门禁后再完成最终公开交付。

[b-final]: ../0.0.1/FINAL.json
[b-ready]: ../0.0.1/release-readiness.json
[b-acceptance]: ../0.0.1/acceptance/acceptance.json
[b-verified]: ../0.0.1/release-verification.json
[b-upgrade]: ../0.0.1/production-upgrade/summary.json
[b-upgrade-manifest]: ../0.0.1/production-upgrade/manifest.json
[b-music]: ../0.0.1/acceptance/evidence/current/music_session/00-music-summary.json
[b-music-manifest]: ../0.0.1/acceptance/evidence/current/music_session/01-music-evidence-manifest.json
[b-modules]: ../0.0.1/acceptance/evidence/current/module_session/00-module-and-tray-summary.json
[b-modules-manifest]: ../0.0.1/acceptance/evidence/current/module_session/01-module-and-tray-evidence-manifest.json
[b-resource-index]: ../0.0.1/acceptance/evidence/inherited/browser_resource_index_101/riftlet-install-51e81b8-raw-sha-index.json
[v24-readme]: README.md
[module-compatibility]: module-resource-compatibility.json
[release-script]: ../../../scripts/public-release.py
[v24-workflow]: ../../../.github/workflows/experience-v24.yml
[v24-runner]: ../../../scripts/acceptance/experience-v24.py
[v24-native]: ../../../Sources/NearpaneHost/ExperienceV24Acceptance.swift
[music-observer]: ../../../scripts/acceptance/observe-public-music.py
[private-upgrade]: ../../../scripts/acceptance/stage-private-upgrade-103.py
[module-store]: ../../../Sources/NearpaneCore/OfficialModules.swift
[resource-policy]: ../../../scripts/domain_resources.py
