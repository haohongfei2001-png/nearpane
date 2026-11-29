# Nearpane 0.0.0：具体剩余验收与发行操作

**当前裁决 HOLD。35be 已通过源码/CI 和 Developer ID 签名，但未公证，真实首次资料初始化与错误后正常退出失败。修复源码 `88d623b` 已冻结，原生构建开始；先核对新包并复测启动/退出，再继续音乐及 Riftlet 业务。9e 的旧公证不授予新候选资格。** 本文件截至 2026-11-29；接手时先看精确源码与新收据，只继续尚未完成项。

入口：[专项状态与证据索引](README.md) · [现有发行工具](../../release/0.0.0/ENGINEERING.md) · [草稿 PR #27](https://github.com/haohongfei2001-png/nearpane/pull/27)。

## 1. 接续准确的候选身份

最近受测签名候选是 `35be86cb9c1ebded96dbe3a7fba26dbbe730e064`，App 可执行文件 SHA-256 为 `cdee1034a2d8af8c9ffc5ccdb8db00a96af11a605b424fb04ae4159bb5351697`。它的输出目录为：

`/private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-100-35be86c`

后续修复源码已发布为 **`88d623b0176aa87e29d0d401d295e7b12362fe95`**，保留最新 main `6a3a7ec1c856d7178fdfde5de62e8d0e5e6078c2` 的 V2.2 与外部 `edd0d0cb`，包含首次目录及退出修正。原生构建刚开始，实际可执行文件、输出目录与验收结果待登记；不能把 35be 的测试、9e 的公证或旧业务 PASS 移植到新包。仅保存证据的提交不改变受测源身份。

已有证据及其边界：

| 已验证范围 | 直接证据 |
| --- | --- |
| 35be 本机 1,120 项 / 177 套件，56.806 秒；针对性 40 项 / 3 套件 | [35be 源码收据](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-35be86c.json)，源码/离屏夹具 PASS，真实业务不在此范围 |
| 35be 两条 CI 各 1,120 项 / 177 套件，52.956 / 46.866 秒 | [CI 收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-35be86c.json)，各 16 步成功；ad-hoc 工程包、同树 merge，均未包含后来 main `6a3a7ec` |
| 35be Developer ID 与包完整性 | [包装登记](../../verification/public-release-0.0.0/native/2026-11-29/package-verification-35be86c-pre-notary.json)、[独立回读](../../verification/public-release-0.0.0/native/2026-11-29/native-package-readback-35be86c-pre-notary.json)：未公证/无附票，App 与 DMG 实际 Gatekeeper 均拒绝 |
| 历史 9e 三项 Accepted、App/DMG 附票及 Gatekeeper；旧 Draft 14 附件回读 | [9e 公证](../../verification/public-release-0.0.0/native/2026-11-29/native-notarization-9e53cd4.json)、[最终包](../../verification/public-release-0.0.0/native/2026-11-29/final-artifact-readback-9e53cd4.json)、[Draft `462207649`](../../verification/public-release-0.0.0/native/2026-11-29/engineering-draft-readback-9e53cd4.json)。仅旧候选，非新包或公开应用下载 |
| 已公开 Riftlet ZIP 原签名与字节复用 | [35be 模块复用](../../verification/public-release-0.0.0/native/2026-11-29/module-reuse-35be86c.json)、[资源匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-publication-readback-5df2029.json) |

`Riftlet-Notary` profile 曾成功完成 9e 公证；旧锁屏或凭据缺失不是当前失败解释。保留旧包与证据，新候选仍须完成自己的签名、公证、附票和 Gatekeeper，不能使用 9e 票据替代。

## 2. 当前必须解决的真实业务问题

### 首先复测首次资料创建与启动失败退出

[35be 真实失败收据](../../verification/public-release-0.0.0/native/2026-11-29/first-startup-failure-35be86c.json)记录了只含 Downloads 的 home：没有预建 Library/Application Support，普通启动因 `CandidateProfile.open` 缺少父目录而失败。随后正常退出请求虽被接受，启动主线程等待与 `terminateLater` 的异步任务互相等待，进程未退出。定点 SIGTERM 仅为失败清理，不计正常退出通过；这次没有进入音乐或 Riftlet 业务。

后续修复候选必须从同样未预建父目录的 home 正常启动，独立创建资料、锁及模块预设；不能先手动补目录再算成功。另验证启动早期故意失败后的正常退出与锁释放，不依赖 SIGTERM。已有源码修改尚未取得这些真实结果；新候选的源、可执行文件及收据分别登记。该场景仍不是干净 OS/TCC 账户。

### 音乐恢复播放与状态反馈

[9e 真实音乐收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)确认一次宿主暂停与面板保留通过；另一次播放动作后 Music 两次仍暂停于 68.645 秒，宿主误报退出而原进程仍存活。因此恢复播放的真实结论仍为 **9e FAIL，后续未复验**。35be 已包含连接重建与低敏诊断代码，但因首次启动失败没有取得新播放器结果；[只读探针](../../verification/public-release-0.0.0/native/2026-11-29/music-bridge-readonly-probe-9e53cd4.json)也不单独证明根因或修复成功。

继续完成具体修复和真实复验：同一真实会话中板上暂停、恢复、切歌、定位、悬停控制都正常；暂停保留、无歌撤下、播放器真正退出后撤下；权限反馈须与实际结果一致。记录每次动作、Music 的状态/曲目/进度、候选 PID 与界面结果。对照实际新包，不注入播放快照或仅以单元测试结案。

### 自动歌词失败与手工恢复要分别结案

[Good To Go 自动歌词诊断](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)确认实际 LRCLIB `10481852` 在匹配的曲名、歌手、专辑与时长下返回错误正文；该曲自动正确性仍为 **FAIL**。不能通过改元数据、改验收曲名、手工写缓存或换第二首歌掩盖这个结果。

[真实 UI 本地 LRC 导入](../../verification/public-release-0.0.0/native/2026-11-29/local-import-recovery-9e53cd4.json)已确认正常入口、当前 recording 身份、原始字节及 8 个绝对时间点保持一致。[后续读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)进一步确认导入后首个保存样本 09:18:32 已显示本地 cue 0，09:27:29 仍为本地首句，146.316 秒显示 cue 1。原曲切回后 local/lrc 绑定保留，159.209→162.876 秒出现正确 cue 4→5 文本变化，167.370 秒的文本与期望时钟一致；后两个样本涉及重复副歌文字，哈希本身不能区分同文的 cue 5/6/7。

“本地导入未应用、仍显示旧在线歌词”的早期判断已被上述哈希证据反证并撤回，不再作为待修产品缺陷。首个作者时间点之前显示首句属于既有预览行为；未测量即时替换延迟。仍需核对该 LRC 所覆盖 138.20–177.74 秒的实际歌声与显示时序，以及其余要求的连续同步。导入和采样响应通过不改变默认在线取词失败。

[第二曲 Go 的实际读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)已确认真实导入播放、元信息/来源页跟随、LRCLIB `28963053` 的缓存与实际在线响应一致；8.486 / 155.792 秒分别正确显示 cue 0 / 26。其[原始素材核对](../../verification/public-release-0.0.0/native/2026-11-29/licensed-second-music-preparation-9e53cd4.json)保留真实音频、无嵌入歌词及 169.77 秒未展开副歌的限制。该曲不再是“仅准备”；已完成的是两个实际播放采样点，整曲听觉同步仍未验收。

这些读取包含外部播放器选曲和定位，不能算宿主 next/previous 或 seek 通过。剩余应对修复后候选实际操作板上控制并分别记录，不能重复以外部动作替代；歌词读取、控制成功、全曲语义正确和听觉同步应保持各自结论。

### Riftlet 后续验收

[9e 真实生命周期收据](../../verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)已核实首张加连续四张系统截图、停用期不收录、删除保留五项资料与来源设置、正常下载后启用；第六张补录、第七张继续收录，来源/副本哈希一致。该 **PASS_SCOPED_COLLECTION_AND_LIFECYCLE** 保留为 9e 证据。后续候选已变更目录初始化、连续截图/取消及布局，须复验这些受影响路径，不能搬用旧收据。

仍须完成用户全局截图快捷键与默认截图目录、支持浏览器中的实际 AI 草稿附加、连续多图附加和拖拽替代路径；明确只附加、不自动发送。验证目标草稿不存在、不支持浏览器、权限不足及失败恢复。当前截图来自真实 macOS `screencapture` 对测试窗口和专用来源目录的操作；收录与生命周期已通过的部分不自动证明上述能力，也不自动证明完整历史翻页、仓库、下载失败重试与重启恢复。

## 3. 剩余权限、组合与安装范围

| 尚待动作 | 需要保留的真实结果 |
| --- | --- |
| 首次权限、拒绝、重新授权和恢复 | 按播放器/截图目录/实际草稿附加分别触发；状态来自实际授权结果；拒绝时保留其他能力。当前工具 AX/屏幕权限及既有 TCC 不能代替干净账户首次授权。 |
| 音乐板四种状态、四边布局、浅深色与空间不足 | 无歌无空槽、仅音乐、仅截图、同时显示；保留 V2.2 紧凑相机菜单与固定槽位取消，歌词视口可让位而内部结构不缩放。Riftlet 纵向下限 76 pt、横向 160 pt；不为验证这些布局启用未发行 Spaces 业务。 |
| 两模块组合、重启恢复及持续资源状态 | 模块选择、设置与资料持久化；停用无业务，未发行 Saytile/Spaces/Notes 不运行。已有单时点 CPU/RSS 不替代持续观察。 |
| 宿主避让的授权、关闭与退出恢复 | 使用独立宿主能力，不启动 Spaces 引擎；拒绝后其他功能可用，关闭与退出恢复普通窗口。 |
| 干净环境与最低系统 | 无旧 Nearpane/LyricTile/Riftlet、旧资料或开发工具依赖；最终 DMG 正常下载、挂载、拖入应用目录和首次启动。宣传 macOS 26+ 前需实际 macOS 26 产品结果，不能只引用 Mac 27 真实会话或 macOS 26 CI。 |
| 日常环境恢复 | 保留日常 App 和个人资料，不重置其 TCC。已授权测试协调日常进程后核对恢复；首轮恢复收据不代替第二轮结束时的恢复。 |

这里尚未完成的本机操作可以继续由当前可用的 Mac 验收能力执行。确实需要用户系统同意、实体设备或不可替代本机条件时，仅交接对应具体项；不要求 Codex 重做网站、模块集成或已完成发行工程。

## 4. 接续分发与最终发布依赖

### 模块公开资产先与最终候选一致

资源 prerelease [`nearpane-modules-0.0.0-100`](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)目前只公开 Riftlet 三个资产，`make_latest=false`。其 ZIP 固定为 284,535 字节、SHA-256 `0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792`；不移动标签、不重新签名后覆盖原 URL。未来候选继续执行 `--reuse-riftlet-from` 的原字节与原资源核验。

9e 音乐 ZIP 已获 Apple Accepted，但其[发布材料](../../verification/public-release-0.0.0/native/2026-11-29/lyrics-publication-prepared-9e53cd4.json)仅适用于旧字节。35be 音乐 ZIP 已变为 `8243c10429374302dc3680878d13dad549218a4c632d6f6408c0c12e7595d580`，尚未公证。最终候选先核对精确目录和模块包，完成各自签名/公证，再接续公开分发与匿名 HTTPS 回读。已有公开资产字节变化必须使用新构建号/资源标签，不能覆盖。

最新合入的所有者裁决要求预装音乐删除后显式优先从签名 App 的原装包恢复；正常 UI 显示“重新安装”，不能把它记作网络下载。接续验证原装校验、删除记录防止自动复活、安装后仍停用、启用及资料保留；Riftlet 则继续验证实际官方网络下载。若验证音乐的网络路径，必须先满足该路径确实被使用且目标资产真实公开，工程 Draft 的认证下载不能替代。已记录的 GitHub `immutable=false` 不是更换已公开字节的许可；若追加受仓库设置限制，使用新标签及匹配宿主，不修改保护规则。

### 修复后候选与最终安装包

后续修复候选沿用现有工具独立构建，先通过源码及首次启动/退出复测，再继续真实业务与精确最终 App/DMG 的签名、公证、附票、Gatekeeper 和字节回读。35be 的未公证包与 9e 的旧已公证包均保留为历史，不原位替换身份。

9e 的旧附票 DMG 仍在[工程 Draft](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-9c31053b998b5c2d9292)，不能作为修复后产品的验收包。35be 未公证 DMG 的 SHA-256 为 `9f65c40f6ca8fd7e2bbaccd47df8496ecd90564502f06adad3e64f25d48f944a`，28,554,330 字节，实际 Gatekeeper 拒绝。新候选应使用自己的最终附票 DMG；干净安装不得删除 quarantine 或关闭 Gatekeeper。

### 17 项真实门禁、正式 Release、官网与回读

每项门禁绑定同一最终 source revision、App 可执行文件及具体证据哈希；工具定义与验收标准保持不变。已解决的项按实际收据更新，未运行项保留 NOT_RUN，失败项保留 FAIL。

```bash
python3 scripts/public-release.py gate \
  "$NEARPANE_PUBLIC_OUTPUT" \
  --acceptance PATH_TO_REAL_ACCEPTANCE.json --prepublish
```

`NEARPANE_PUBLIC_OUTPUT` 必须指向当前实际验收的候选。预发布门禁仅允许最后的 `website_download_readback` 为 NOT_RUN，其余全部满足后才返回 `READY_FOR_PUBLIC_READBACK`；这仍不是 GO。

发行负责人确认受测代码已集成 main，并使正式标签 `nearpane-v0.0.0`、包身份和证据一致。正式 Release 附最终 DMG、校验和、发行说明与验证收据；保留独立 LyricTile 更新通道，Nearpane 不按仓库 latest 选包。官网只更新既有发行清单与下载状态，继续 GitHub Pages / nearpane.com。

从普通用户官网入口重新下载最终 DMG，核对实际固定 URL、版本、兼容范围、长度、SHA-256 及签名/公证身份。写入真实回读后再运行不带 `--prepublish` 的同一门禁，只有实际产出 GO 才宣布正式发行。未达标时保持 `website/release.json` 的 HOLD 与 `download=null`，不公开旧候选替代。

## 最终交回的具体结果

提供最终受测源 SHA 与代码/证据提交的区别、新候选如有的 App/模块/DMG 哈希、模块与正式应用固定 URL、全部真实门禁、实际支持的系统/播放器/浏览器组合，以及日常环境恢复结果。对 Good To Go 默认在线错误、Go 上游不完整或其他未解决问题保持原结论和实际影响。

当前优先级是新候选的首次资料创建与错误后正常退出复测，其次是宿主音乐控制、真实歌词及附件/权限/组合/干净安装，再完成该候选的正式工程与公开下载闭环。任何新结果均以对应源码的实际 JSON 回读为准。
