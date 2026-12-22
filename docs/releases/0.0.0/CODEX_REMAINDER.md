# Nearpane 0.0.0（101）发行验收结案

**发行已完成，18 项门禁均取得相应范围的通过证据。** 最后两项实机验收使用 Microsoft Edge 中同一个 ChatGPT 临时草稿，连续点按和拖拽后均观察到图片预览，对话消息数保持为零。[点按回执](../../verification/public-release-0.0.0/automatic-update/2026-11-30/browser-click-51e81b8-verified.json) · [拖拽回执](../../verification/public-release-0.0.0/automatic-update/2026-11-30/browser-drag-51e81b8-verified.json)

官网已开放正式 DMG，下载回读与冻结包哈希一致。[官网下载](https://nearpane.com/#download) · [DMG 安装包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.0/Nearpane-0.0.0-101-arm64.dmg) · [签名自动更新清单](https://nearpane.com/updates/nearpane/appcast.xml) · [正式包身份](FINAL_CANDIDATE.md)

<details>
<summary>展开正式发行前的候选、验收和交接记录</summary>

**当前 Host 仍 HOLD；唯一候选已冻结为 51e 自动更新包，7f 手动宿主已退役。** 签名公证、真实自动升级、最终同包干净安装 CI 和本机安装/重启均已完成。`application_automatic_update` 已有通过证据，不再交接该项。封面与本地正确歌词短段、一次既有 Music 自动化权限撤销后恢复及 Riftlet 实际下载安装已新增限定证据。产品内连续截图、收录、排自身及真实执行中取消也已限定通过。剩余业务证据收敛为下列一个有限本机浏览器草稿流程；不把其他条目的局部或继承证据自动写成整项 PASS。现行共 18 项门禁，当前完整身份见 [FINAL_CANDIDATE.md](FINAL_CANDIDATE.md#当前自动更新候选51e)。

## 0. 本次唯一执行输入

| 输入 | 当前值 |
| --- | --- |
| 产品源码 / 版本 | `51e81b81f07c683ff26b2f68cb7abdf07932e38e` / 0.0.0（101），arm64，自动更新 |
| 冻结输出目录 | `/private/tmp/nearpane-auto-update-20261129/public-0.0.0-101-51e81b8` |
| 已校验本机备用包 | `~/Library/Caches/NearpanePublicAcceptance/automatic101-51e81b8/production`；其中 ZIP/DMG 与本表哈希相同 |
| 工程 Draft | `462419585`，`nearpane-engineering-0.0.0-101-auto-51e81b8`，draft/prerelease，HOLD |
| Host ZIP | asset `808710203`，24,727,418 字节；SHA-256 `f0ebc72a137aec2aea006e5e9fc8ffcde3ef89978a811096f6a9cdcba6559bcd` |
| DMG | asset `808710804`，28,538,711 字节；SHA-256 `a87994b8fe7684f3c0129ac80c9edbcdd539f2556fd91b0e894cc7254c2f343e` |
| 已安装 App | `/Applications/Nearpane.app`；Host SHA-256 `7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b`；CDHash `129c071964a6c3f9e5f78d0f841c47c497b71b05` |

App/DMG 均 Accepted、附票及 Gatekeeper PASS，11 项产品与元数据资产认证回读一致。16 项原生定向测试通过；28 项 Python 工程测试通过范围按未变脚本继承。同包 clean-install CI `46276536647`、真实自动下载→正常退出安装→普通重开、最终本机安装和重启的三份独立收据均见 [当前候选](FINAL_CANDIDATE.md#当前自动更新候选51e)。无需重编译、重签、公证、重跑更新或重做已完成的安装 CI。本机音乐现为启用，保留原选择和个人资料；每次动作前重新绑定实际 PID/birth/path/CDHash，不沿用文档内历史 PID。

### 当前操作前提

11月29日锁屏属于保留的历史阻塞；11月30日已完成下述真实UI操作。后续每次操作前重新确认会话正常解锁和已安装51e身份，不自动解锁、不输入凭据或绕过锁屏，不沿用历史PID，无需重新安装或启动工程升级夹具。

本轮仅确认 Edge 扩展连接存在并可枚举标签页，没有操作目标 AI 页面。这不解除既有浏览器 host policy 拒绝，也不证明已有目标页面操作权限；真实草稿步骤仍须现场确认允许访问，拒绝时保持 BLOCKED。

### 本轮已补齐的限定证据

2026-11-30 的[封面与本地歌词限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/music-artwork-lyrics-51e81b8-verified.json)确认一首真实曲目的原始封面，以及经操作者核对的本地导入歌词短段：6 次时钟样本覆盖两条不同歌词、普通句间等待与暂停保留；不宣称整曲、听音延迟或自动在线来源正确。[权限撤销与恢复限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-verified.json)记录既有 Nearpane→Music 自动化开关撤销、产品拒绝引导、正常重新授权与播放/暂停恢复；不是首次授权对话框测试，也未独立捕获数值错误码。[Riftlet 实际安装核验](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-30/riftlet-install-51e81b8-verified.json)绑定51e实际下载/安装公开101原包，安装后19个文件与同哈希冻结ZIP一致、签名通过；临时下载ZIP未被独立回读，不能将安装成功当成截图业务通过。

### 只接续一个本机浏览器草稿流程

1. **同机真实浏览器草稿。** 在本机允许操作的真实 AI 浏览器新建空白草稿，先准备两张内容不同、无隐私的自有图片，在同一个已允许浏览器/AI站点检查点按追加、两张附件可见、不自动发送，再做基本拖拽。本轮已通过的两张600×800截图实际字节相同，不用它们强制要求浏览器保留两个重复附件；只测试这个已选浏览器/站点。当前 Pro 的浏览器访问策略曾拒绝这项操作；没有对应可用授权时记录 BLOCKED，不能换云浏览器、模拟页面或绕过 host policy。无需重查架构、重新选择浏览器技术路线或开展兼容性全矩阵。

**旧截图结果的历史边界（不要求重做）。** 历史 7f 的 E 目录中，`owned-region-2-perform.json` 在 12:57:14 只记录发出 10 个事件；12:57:25 的 `after-owned-region.json` 仍只有两张旧资产。13:03:59 的 `owned-region-paced-preflight.json` 为 `issued=false`、`consolePermissionOrHeldInput`；这个合并拒绝原因不能单独证明鼠标被按住。3616×1566 图片到 13:05:15 才出现在 `region-final-observation.json`，没有对应的受控 perform。故不能把它归为计划 300×400 点拖动的结果，也不能据此判定产品坐标缺陷；原瞬时手势未完成的机制仍未知。当时屏幕缩放为 2，300×400 点应为 600×800 像素，大图不能用 Retina 倍率解释。

本轮51e已用实际鼠标、普通自有窗口完成两张连续受控成片及排自身，并在真实截图阶段成功取消；不再执行上一轮计划中的重复成片/排自身流程。本轮[两张连续成片与排自身](../../verification/public-release-0.0.0/automatic-update/2026-11-30/region-continuous-capture-51e81b8-verified.json)、[真实执行中取消](../../verification/public-release-0.0.0/automatic-update/2026-11-30/region-inflight-cancel-attempt-03-51e81b8-verified.json)及[最终安装状态](../../verification/public-release-0.0.0/automatic-update/2026-11-30/final-installed-state-51e81b8-after-capture.json)已有51e限定通过证据。执行中取消发生于选择层 alpha=0，动作后盖片消失，三份有限快照保持同一组8条资产ID和实际哈希；旧未执行/被拒绝记录保留，不解码或归属此前未知图片。最终快照确认唯一安装及Host、音乐/Riftlet均启用，测试fixture与observer均已退出。[已准备的发布材料](../../verification/public-release-0.0.0/automatic-update/2026-11-30/release-preparation-51e81b8-summary.json)已建立真实18项聚合（15项限定PASS、2项浏览器PENDING、官网NOT_RUN）、两份正式Host资产白名单、发行说明草案和受既有门禁约束的命令；未创建正式tag/Release或应用官网READY/GO。

**历史歌词来源 FAIL 的范围保持不变。** [9e 原始诊断](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)记录 Good To Go 的 LRCLIB `10481852` 上游正文错误，结果仍为 `FAIL_SAME_TRACK_AUTOMATIC_LYRICS_CORRECTNESS`；它没有证明跨曲目缓存串用。Provider/Repository/Matcher 到 51e 未变。另一首歌或合法本地导入成功只证明对应路径，不能宣称该自动来源已修复；也不由此推定全部歌词失败。9e 的[实际歌词采样](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)仍只保留当时导入、绑定与采样范围；当前封面、本地正确歌词短段及句间/暂停保留以本轮51e新收据为准。

### 当前 51e 的 18 项门禁覆盖

“已测”只授予收据明确记录的范围；“继承”保留原源码、原结果和原始收据哈希。7f→51e 生产代码变化限于自动更新及两处退出取消回报，音乐、截图、模块生命周期和侧栏实现未变；51e 的三份新增收据为[干净安装](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/clean-install-46276536647-verified.json)、[真实自动升级](../../verification/public-release-0.0.0/automatic-update/2026-11-29/native-automatic-update-51e81b8-verified.json)、[本机安装/重启](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/native-installed-51e81b8-verified.json)。继承证据的具体路径与范围见下方历史映射；历史身份不作为当前执行输入。

| 现行门禁 | 当前状态与有限范围 |
| --- | --- |
| `clean_install` | **51e 已测**：同包 CI `46276536647` 的正常安装、首启、退出及重启；不重测。 |
| `first_launch_no_unrelated_permissions` | **51e 首启已测 + 限定继承**：fresh 默认音乐和未变的权限/未发行服务边界；不是拒绝后恢复证据。 |
| `real_music_playback` | **继承 7f**：真实 Music 播放业务；不外推其他播放器。 |
| `real_music_pause_resume_seek_switch_exit` | **继承 7f**：暂停、保留、恢复、切歌、一次播放态 seek、播放器正常退出；不扩展控制排列。 |
| `real_artwork_and_lyrics` | **51e 限定通过**：[封面与本地歌词限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/music-artwork-lyrics-51e81b8-verified.json)；一首真实曲目的封面与经核对本地导入歌词短段、6次时钟样本、句间及暂停保留。LRCLIB 10481852 历史自动来源 FAIL 保留，不宣称整曲或所有在线来源通过。 |
| `riftlet_download_install` | **51e 已测**：[Riftlet 实际安装核验](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-30/riftlet-install-51e81b8-verified.json)；真实下载/安装公开101原包，收据与19个实际文件匹配冻结ZIP，严格签名通过。安装后启用值0；启用和截图业务另验。 |
| `system_screenshot_collection` | **51e 限定通过**：两张真实连续产品区域截图、实际收录、排Nearpane；选择层alpha=0期间真实取消，盖片退出，三份有限快照同8条ID/文件哈希。指定目录两张系统截图沿用7f原范围；旧未执行/拒绝/未归属图片均保留，不扩展到所有快捷键/显示器/时序。 |
| `real_browser_attachment` | **BLOCKED / 未完成，唯一剩余流程**：同机真实 AI 草稿点按附加，不以连接存在或云端页面替代。 |
| `multiple_attachments_and_drag` | **缺证据，唯一剩余流程**：双附件、不发送、基本拖拽；历史单文件 AppKit receiver 只支持其原范围。 |
| `permission_deny_reauthorize_recover` | **51e 限定通过**：[权限撤销与恢复限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-verified.json)；既有 Nearpane→Music 系统自动化开关撤销、明确产品引导、正常重新授权、真实播放/暂停恢复并还原原状态。首次授权对话框未测，数值拒绝错误码未独立捕获。 |
| `module_disable_delete_reinstall` | **继承 7f**：音乐删除/原包重装/再启用、资料保持及旧包升级的原范围；不增加模块×版本矩阵。 |
| `combined_modules` | **51e 组合与限定继承**：当前音乐/Riftlet均启用，真实连续成片与入库；历史7f组合UI和Music业务按未变实现继承，不替代浏览器缺项。 |
| `four_edges_light_dark` | **限定继承**：source `5b0c60a26ac50d2bcd94790616770d92f8447339` 的 V2.2 DEBUG 原生四边及 36 视觉场景；不外推所有显示器。 |
| `restart_and_data_preservation` | **51e 已测**：fresh CI、真实升级 169 文件比较、本机正常重启与资料代次/模块选择；各收据的比较边界分开保留。 |
| `host_avoidance_disable_and_exit_restore` | **继承 7f**：一个自有普通窗口避让、关闭恢复、再开启后随正常退出恢复；不是所有窗口矩阵。 |
| `no_unreleased_services_and_resource_health` | **包装检查 + 限定继承**：模块/服务资源边界及一次有限运行观察；不称长时性能通过。 |
| `website_download_readback` | **条件发布后回读 / NOT_RUN**：从实际官网下载同一冻结 DMG/ZIP，核对字节及签名公证；当前 HOLD 不是该项通过。 |
| `application_automatic_update` | **51e 已测**：真实工程前驱自动下载、正常退出安装精确 101、普通重开；不证明旧公开 100 或手动 7f 能自行升级。 |

Riftlet同一公开101原包已经真实安装；执行剩余业务时按用户选择正常启用，不必重新下载。不得改写公开 100/101 模块字节。唯一剩余浏览器流程取得真实证据后，按上表核对现行 18 项门禁，建立绑定 51e 源码与固定 Host 哈希的总收据；`gate --prepublish` 只允许官网最终下载回读暂为 NOT_RUN。满足发行条件再合并受测产品代码，另建正式 `nearpane-v0.0.0`、开放官网下载并匿名回读冻结哈希，最后发布有效签名 appcast。当前工程 Draft 内有私有升级夹具，**不得直接将该 Draft 公开**。不要因本页、收据或官网文字更新重建另一个 101。 [已准备的发布材料](../../verification/public-release-0.0.0/automatic-update/2026-11-30/release-preparation-51e81b8-summary.json)保留实际18项收据与精确发布命令；只有官网回读可以prepublish后置，工程Draft继续私有。

**第 1 节起保留前一轮 7f 的原始范围说明，仅供证据继承；其中的执行身份、手动更新、17 项顶层绑定和“已安装”均不适用于 51e。** 当前命令、成品和门禁以本节及现行 `scripts/public-release.py` 为准，不执行历史 7f 发行指令。历史说明另保存在 [归档](CODEX_REMAINDER.historical-before-7f-20261129.md)。

## 1. 前一轮输入，仅作历史证据与冻结模块来源

| 输入 | 唯一有效值 |
| --- | --- |
| App 版本 / build | 0.0.0 / 101，arm64，手动更新 |
| 产品源码 | `7f1a3166a0b5c5536fc07c0d0c6be726f16a2822` |
| Host SHA-256 | `725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1` |
| 最终 DMG | `Nearpane-0.0.0-101-arm64.dmg`，28,689,560 字节 |
| DMG SHA-256 | `0acf5faad0756e67e5517aaaf1a60cc8e24d11cb62fef0d2eb8df1141f6758df` |
| 工程 Draft / DMG asset | Release `462329518` / asset `808295704` |
| 本机冻结成品目录 | `/private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-101-7f1a316` |
| 正式本机安装位置 | `/Applications/Nearpane.app`，已由上述 DMG 复制并完成整包身份、签名、附票和 Gatekeeper 复核 |
| 已公开模块 | [nearpane-modules-0.0.0-101](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)，音乐与截图模块及目录均已匿名回读匹配 |

音乐 ZIP SHA-256 为 `74195f9e60d41a992971257e9701fadec95ee5c80b5a9db36b238b92613af53a`；Riftlet ZIP 为 `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81`。继续使用这些原字节，不运行 101 的 `prepare`、重签或重复公证，不覆盖 100/101 公开模块。后续文档、公开 pin 和验收驱动提交不构成新的 App 候选。b0 及两个 build 100 候选均不是接续输入。

现有源码测试、CI 与原生增量证据按各自 SHA 和范围复用：与 7f 完整 Git tree 相同的 PR merge checkout 已通过 1,149 项 / 182 套件，exact 7f 模块增量 23 项通过；两条原完整 candidate workflow 的 CANCELLED 状态保留，不改成 PASS。无需因更新本页重新构建。正式 Host Release 和官网下载入口尚未开放。若实际发现发行阻塞源码缺陷，应报告并停止沿用失效证据；不得覆盖公开资源或自动另立候选。

## 2. 已完成的范围，避免重做

本轮安全汇总见 [native-final-safe-summary-7f1a316.json](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-final-safe-summary-7f1a316.json)，原始回执哈希见 [索引](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-final-evidence-index-7f1a316.json)。本机原始业务证据保留在 `/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`（下称 E）；公开材料只包含动作、范围、结果和哈希。

| 已成立事项 | 准确适用范围 |
| --- | --- |
| macOS 26.7.2 干净安装、首次正常启动、退出、重启 | [run 46266578227](https://github.com/haohongfei2001-png/nearpane/actions/runs/46266578227) 的真实 receipt 为 `PASS_CLEAN_INSTALL_START_RESTART`；同一 7f App / 最终 DMG，candidate job 跳过。首启与重启均完成原生启动并有 920×674 窗口；两次正常退出实际内核状态为 0，writer 释放，profile 与模块元数据完全相同。 |
| 新用户默认模块选择 | 上述 fresh runner 的首启与重启配置均为音乐 `enabled:true`、截图 `enabled:false`，只有一个新资料 generation；音乐归档哈希与公开 101 完全一致。 |
| 标准首次 Open | 保留最初 30 秒等待记录；严格绑定原安装包、运行副本及签名 CoreServicesUIAgent 后，只请求一次系统正常 Open，同一 open 进程完成。Gatekeeper 启用；未改 TCC、未删除 quarantine、未强退、未使用 home override。该 CI 以明确测试下载 quarantine 验证安装，不是官网下载或浏览器下载证据。 |
| 音乐实际使用 | 同一 7f 的真实 Music 暂停、暂停后板保留、恢复、下一首、一次播放态 seek、播放器正常退出已有业务回读；不扩展到所有播放器、所有歌词来源或全部 seek/重连排列。 |
| 音乐删除与恢复 | 删除后重新安装、显式启用已完成；三份歌词资料哈希不变，已有截图资产集合不变。旧模块离线升级证据仍按其复制资料的限定范围复用。 |
| 截图模块下载与系统截图 | 真实模块 UI 下载公开 101 Riftlet、安装和启用意图保留；两张系统 `screencapture` 写入选定任务目录后收录，逐张核对系统截图 metadata、长度、尺寸和 SHA。此项不宣称默认快捷键或产品内 SCK 成图通过。 |
| 区域选择中的真实取消 | 一次物理 mouseDown / mouseUp 点击 X，选择窗口消失，约 147.7 秒观察期资产集合未增加。只覆盖选择等待阶段，不等同于执行中的 SCK 取消或所有连续截图场景。 |
| 宿主普通窗口避让与恢复 | `boundary-avoidance-final101.json` 为 `PASS_SCOPED`：一个自有普通窗口 R0→R1→关闭避让恢复→再次开启→Host 正常退出后恢复。正常 terminate accepted 后独立观察 Host/fixture 均消失；本机这两次退出没有退出码记录，不写成 0，也不推及其他窗口。 |
| 本机最终安装、个人资料启动和重启 | `/Applications/Nearpane.app` 包校验通过；无 home override。依[原始收据独立复核](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-final-closeout-independent-review.json)，57 文件比较发生在首启后：无缺失、56 份字节不变；唯一 host-configuration 包括 V2.2 与既有 Tasks→Memo 历史归并，模块数组 6→5，5 个共同模块的 enabled/pinned 选择保持。重启单独证明 active generation、进程和窗口状态，不冒称再次比较全部文件；初次窗口实际可见，重启窗存在但被用户置于后台。本机正常退出只证明 terminate accepted→进程消失及 writer 可用，退出码未观察，不借用 CI 的 kernel0。原测试偏好已恢复，31 个历史 trial.lock 目录保留。 |

新 CI 的独立核对见 [clean-install-46266578227-verified.json](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/clean-install-46266578227-verified.json)。此前 `46262166102` 的 BLOCKED、`46262693805` 的 FAIL、`46263468731` 的 FAIL 均保留为历史结果；新成功没有改写这些记录。**无需再次 dispatch 安装 smoke。** 干净首启已成立，不再列为当前缺口；音乐、截图、浏览器业务和 TCC 拒绝恢复仍须各自证据。

## 3. 优先接续的三项本机动作

### 产品内截图与自身窗口排除

接续现有自有不透明目标和真实选区交互，完成一次**受控产品内成功截图→实际收录→排除 Nearpane 自身窗口**。选区、最终像素尺寸和目标内容必须相符；不要再用瞬时合成 gesture 的 `issued=true` 代替真实成图结果。已有两张指定目录收录与选择等待阶段 X 取消仅沿用各自范围，不证明产品内连续成片或执行中取消；若成功成片路径仍缺相应证据，在同一短流程补齐即可，不追加跨屏全矩阵。

本轮后续确实出现一条 `applicationScreenshot` 资产，但输出为 **3616×1566**，与计划 **300×400 点**的区域不符，当前为 **NOT_QUALIFIED**，不能用作选区准确性或自身排除 PASS。该图片仅留本机，不打包或公开。早先物理 X 取消的有效记录仍保留其自己的时间范围。

### 同机真实浏览器 AI 草稿

当前为 **BLOCKED（host tool access policy）**，没有最终 101 的真实附加或不自动发送 PASS。由具备可用同机授权操作能力的执行者，在同一个允许操作的真实浏览器新建空白 AI 草稿中，使用自有截图完成**两张附件、不发送和基本拖拽**，直接核对草稿附件与未发送状态。先重新绑定现场候选 PID / birth / 路径 / CDHash 及浏览器目标。

不绕过访问策略，不用云端浏览器、已有私人草稿或模拟页面替代。本机授权不可用时只保留具体阻塞，不借工具报错宣称产品故障。基本单文件拖拽的历史 5.22（90）证据只能按其原源码和接收端范围引用，不能写成当前 101 同包或真实 AI 草稿已通过。

该历史证据的源码为 `374ab3769d0e2a124eefddedb7f99fc1d55e9c48`，主回执为 [file-tray.json](https://github.com/haohongfei2001-png/nearpane/blob/abb2eab6038b324ab737a2a3f58d440682f4de6d/engineering/verification/native-spaces/5.22-90-r4/file-tray.json)，SHA-256 `08c5bbbf2cda2fafb8169cd23d63d1b4e3fe0358264895a49b5630ee2b4b34fc`；须与相邻 RESULTS.md / package.json 合用恢复当时身份。仅覆盖一个自有文本文件经真实 AppKit 双向拖放至自有 receiver、字节保持和退卡后文件保留。相关拖入/拖出块与文件存储实现到 7f 未变，但导入停止保护和公开模式根目录有变化，不能声称整条环境未变，更不能据此将 `multiple_attachments_and_drag` 整项填 PASS。

### 一次必要权限拒绝与恢复

必要的按需授权拒绝、重新授权和恢复尚未实测；完成一次真实的**必要权限拒绝→正常重新授权→功能恢复**，通过正常系统授权界面操作，不写 TCC 数据库或降低 Gatekeeper。

以上三项是优先接续的本机动作，不表示其余 17 项门禁已经自动通过。继续复用已完成的音乐操作、模块旧包升级与删除重装、Riftlet 下载、两张收录及资料哈希证据；按下表核对每项原始证据的源码、包身份与实际覆盖范围，只补仍未被证据覆盖的必要子项，不扩展成全曲、全播放器、全浏览器、全显示器或历史版本矩阵。历史 Good To Go 在线歌词来源正文错误仍按原记录保留为 FAIL，不能用换曲或本地导入覆盖；也不能从它外推全部歌词失败。

## 4. 满足门禁后的唯一发行过渡

原 17 项门禁按实质要求使用以下已有或可继承证据；此映射不把不同来源的结果改写成最终同包全矩阵 PASS。

| 门禁 | 当前证据与范围处理 |
| --- | --- |
| `clean_install` | 同 7f 最终 DMG 的 macOS 26.7.2 干净安装 CI SUCCESS。 |
| `first_launch_no_unrelated_permissions` | 同包 fresh 正常首启、音乐预装默认启用；结合既有未发行服务/权限资源检查，不与权限拒绝恢复混同。 |
| `real_music_playback` | 7f 真实 Music 播放业务回读，按实际播放器范围。 |
| `real_music_pause_resume_seek_switch_exit` | 当前 pause/resume/next/一次播放态 seek/播放器正常退出；不新增全部控制排列。 |
| `real_artwork_and_lyrics` | 已取得的音乐显示、暂停保留和合法歌词资料证据按各自来源复用，但 transport 成功或资料哈希保持不能证明真实封面与当前曲目相符、歌词来源正确及跨句同步；这些子项须有适用的真实业务证据，缺项保持未完成。错误源词限制保留，不推定所有来源通过。 |
| `riftlet_download_install` | 真实模块 UI 下载公开 101 ZIP、校验安装并保留启用意图。 |
| `system_screenshot_collection` | 两张系统截图只验证指定目录 watcher；产品内成功成图、收录和排自身由剩余第 1 项补齐。 |
| `real_browser_attachment` | 剩余第 2 项；当前 BLOCKED，不以云浏览器或夹具替代。 |
| `multiple_attachments_and_drag` | 剩余第 2 项的两附件/不发送/拖拽；历史单文件 AppKit 拖拽仅限定继承。 |
| `permission_deny_reauthorize_recover` | 剩余第 3 项的一次真实必要权限拒绝及正常恢复。 |
| `module_disable_delete_reinstall` | 当前音乐删除/重装/再启用、三份资料哈希及旧包升级；未变化共享生命周期按已有证据范围复用，不新增每模块×历史版本矩阵。 |
| `combined_modules` | 当前 7f 模块下载后的组合 UI、音乐业务和截图收录；不重新要求所有组合排列。 |
| `four_edges_light_dark` | 继承实际源码 `5b0c60a26ac50d2bcd94790616770d92f8447339` 的 V2.2 原生四边/36视觉场景证据；相关渲染文件到 7f 未变。DEBUG fixture 视觉不冒充真实播放器或所有显示器兼容。 |
| `restart_and_data_preservation` | fresh CI 资料/模块选择保持；本机首启后 57 文件比较与个人资料正常重启分别保留证据范围。配置含既有历史模块归并，5 个共同模块选择保持，非整个数组不变。 |
| `host_avoidance_disable_and_exit_restore` | 当前普通自有窗口 R0→R1→关闭恢复→再开→Host 正常退出恢复，PASS_SCOPED。 |
| `no_unreleased_services_and_resource_health` | 当前模块清单、包装资源检查和 `resource-health-observation.json` 的一次有限运行观察；不宣称长时性能实测。 |
| `website_download_readback` | 条件发布之后实际官网下载同包回读；目前仍 NOT_RUN，HOLD不冒充该门禁通过。 |

V2.2 的具体证据为 `docs/verification/sidebar-v22/1f37dd89/verification-summary.json` 及同目录的 native/runner receipts；目录名不是实际 CI checkout SHA。

沿用 [发行工程](../../release/0.0.0/ENGINEERING.md#final-evidence-and-publication)与 `scripts/public-release.py` 的现有生产门禁。本轮安全汇总不是自动填满 17 项 `REQUIRED_CHECKS` 的替代品；每一项仍须真实证据及 SHA，顶层绑定 7f 与固定 Host 哈希。后续文档中若残留 b0 原资源说明，以本页与 FINAL_CANDIDATE 的实际 7f 冻结字节为准，不能据此重建。

官网 [PR #34](https://github.com/haohongfei2001-png/nearpane/pull/34) 已合入 main `cd75dfd3f0d9ffa37b97cd16452585a5a94ec12f`，Pages run 46268589016 成功。[线上回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/website/2026-11-29/website-download-gate-deployment.json)核实完整资格检查保持：READY_FOR_PUBLIC_READBACK 可显示固定下载但仅标为“发布验证中”，GO 才显示“正式发行”；当前清单仍 HOLD / download=null。该网站验证不是最终安装包官网下载回读。

真实门禁全部成立后，整合受测产品变更进入 main；保留当前侧栏、官网设计和手动更新机制。`gate --prepublish` 只允许官网最终下载回读暂为 NOT_RUN，返回 `READY_FOR_PUBLIC_READBACK`，不是 GO。随后用同一不可变 App/DMG 创建正式 `nearpane-v0.0.0` 并启用已有官网下载入口，实际从官网回读最终包的长度、SHA、签名及公证，补齐原完整 gate 后才宣布 GO。

接续时先读最新远端、Draft 资产和已有原始结果；提交使用实时 expected SHA，不覆盖其他会话有效证据。全部私有 home、`.plist`、歌词正文/AX 内容、个人截图和 `E/private-daily-profile-before-101` 备份留本机，公开材料仅使用安全元数据。

</details>
