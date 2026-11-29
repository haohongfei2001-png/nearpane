# Nearpane 0.0.0：具体剩余验收与发行操作

**当前裁决 HOLD。9e 的签名、公证、附票、Gatekeeper 与工程草稿保存已经完成；当前优先项是音乐恢复播放失败及剩余真实产品验收。** 本文件截至 2026-11-29，第二轮仍由发行负责人继续执行。接手时先看新收据，只继续尚未完成项，不重新开发模块或重复包装已经合格且未变化的产物。

入口：[专项状态与证据索引](README.md) · [现有发行工具](../../release/0.0.0/ENGINEERING.md) · [草稿 PR #27](https://github.com/haohongfei2001-png/nearpane/pull/27)。

## 1. 接续准确的候选身份

当前机器证据绑定源码 `9e53cd496fe1151f2936622b28b5d6e7d3d6e37d`，App 可执行文件 SHA-256 为 `337c4c08e6b0b97d97aca1729a015f2a2beded7110e52313d51c99d5a47434f8`。实际输出目录：

`/private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-100-9e53cd4`

后续证据或文档提交不会改变这份包的 source revision。音乐修复若改变代码，须登记新源 SHA、新可执行文件与新包收据，并复验受影响路径；不得把 9e 的原生测试、公证或真实业务 PASS 移植到新产物。仅保存证据的提交不要求无意义重建。

已完成、接手无需重复的工程部分：

| 已完成事项 | 直接证据 |
| --- | --- |
| 本机 1,095 项 / 174 套件、针对性 18 项 / 2 套件、6 项包装拒绝门禁 | [9e 源码收据](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-9e53cd4.json) |
| 两条 CI 各 1,095 项 / 174 套件及各自工程包/夹具 | [CI 收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-9e53cd4.json)，保留 PR head 与同树 merge 提交区别 |
| Developer ID 与嵌套组件；Host ZIP、音乐 ZIP、DMG 三项 Apple Accepted；App/DMG 附票和 Gatekeeper | [公证收据](../../verification/public-release-0.0.0/native/2026-11-29/native-notarization-9e53cd4.json)、[最终包回读](../../verification/public-release-0.0.0/native/2026-11-29/final-artifact-readback-9e53cd4.json) |
| 工程 Draft `462207649` 的 14 个附件全部认证下载并核对 SHA-256/长度 | [工程草稿回读](../../verification/public-release-0.0.0/native/2026-11-29/engineering-draft-readback-9e53cd4.json)，`draft=true`、`published_at=null`，不是公开应用下载 |
| 已公开 Riftlet ZIP 原签名与字节复用 | [模块复用](../../verification/public-release-0.0.0/native/2026-11-29/module-reuse-9e53cd4.json)、[资源匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-publication-readback-5df2029.json) |

原 `Riftlet-Notary` profile 已可用且本轮已实际公证成功，无需重新配置凭据。Mac 桌面已解锁；旧锁屏、欢迎页或 profile 缺失不是当前问题解释。不要重复提交已有 Accepted 的 9e 产物。公证前的工程 DMG 保留为历史，后续安装测试用最终附票包。

## 2. 当前必须解决的真实业务问题

### 音乐恢复播放与状态反馈

[真实音乐读取与控制收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)已确认一次实际宿主暂停成功、Music 暂停于 67.263 秒且音乐板保留。另一次板上播放 AX 动作成功发出后，Music 两次仍暂停于 68.645 秒，Nearpane 报告“播放器已退出。”，身份回读却确认原 Music PID/内核出生时间仍存活。因此恢复播放仍为 **FAIL / 修复中**。重连与低敏诊断修复正在进行；[独立只读 bridge 探针](../../verification/public-release-0.0.0/native/2026-11-29/music-bridge-readonly-probe-9e53cd4.json)仅补充存活、授权预检和读取事实，没有读取宿主内存或执行恢复命令，不足以单独定根因。

继续完成具体修复和真实复验：同一真实会话中板上暂停、恢复、切歌、定位、悬停控制都正常；暂停保留、无歌撤下、播放器真正退出后撤下；权限反馈须与实际结果一致。记录每次动作、Music 的状态/曲目/进度、候选 PID 与界面结果。对照实际新包，不注入播放快照或仅以单元测试结案。

### 自动歌词失败与手工恢复要分别结案

[Good To Go 自动歌词诊断](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)确认实际 LRCLIB `10481852` 在匹配的曲名、歌手、专辑与时长下返回错误正文；该曲自动正确性仍为 **FAIL**。不能通过改元数据、改验收曲名、手工写缓存或换第二首歌掩盖这个结果。

[真实 UI 本地 LRC 导入](../../verification/public-release-0.0.0/native/2026-11-29/local-import-recovery-9e53cd4.json)已确认正常入口、当前 recording 身份、原始字节及 8 个绝对时间点保持一致。[后续读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)进一步确认导入后首个保存样本 09:18:32 已显示本地 cue 0，09:27:29 仍为本地首句，146.316 秒显示 cue 1。原曲切回后 local/lrc 绑定保留，159.209→162.876 秒出现正确 cue 4→5 文本变化，167.370 秒的文本与期望时钟一致；后两个样本涉及重复副歌文字，哈希本身不能区分同文的 cue 5/6/7。

“本地导入未应用、仍显示旧在线歌词”的早期判断已被上述哈希证据反证并撤回，不再作为待修产品缺陷。首个作者时间点之前显示首句属于既有预览行为；未测量即时替换延迟。仍需核对该 LRC 所覆盖 138.20–177.74 秒的实际歌声与显示时序，以及其余要求的连续同步。导入和采样响应通过不改变默认在线取词失败。

[第二曲 Go 的实际读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)已确认真实导入播放、元信息/来源页跟随、LRCLIB `28963053` 的缓存与实际在线响应一致；8.486 / 155.792 秒分别正确显示 cue 0 / 26。其[原始素材核对](../../verification/public-release-0.0.0/native/2026-11-29/licensed-second-music-preparation-9e53cd4.json)保留真实音频、无嵌入歌词及 169.77 秒未展开副歌的限制。该曲不再是“仅准备”；已完成的是两个实际播放采样点，整曲听觉同步仍未验收。

这些读取包含外部播放器选曲和定位，不能算宿主 next/previous 或 seek 通过。剩余应对修复后候选实际操作板上控制并分别记录，不能重复以外部动作替代；歌词读取、控制成功、全曲语义正确和听觉同步应保持各自结论。

### Riftlet 后续验收

[真实生命周期收据](../../verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)已核实首张加连续四张系统截图收录、停用观察期不收录且无 Riftlet 打开文件、删除保留五个文件/数据库/来源设置、正常产品下载后重新启用。原五项保持不变，停用时产生的第六张随后补录，第七张新截图继续收录，来源与私有副本哈希全部一致。结论是 **PASS_SCOPED_COLLECTION_AND_LIFECYCLE**，独立于早期[安装/启用/连接快照](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-9e53cd4-phase2-early.json)。接续不重做这段未变化的链路；新候选改动时复验受影响范围。

仍须完成用户全局截图快捷键与默认截图目录、支持浏览器中的实际 AI 草稿附加、连续多图附加和拖拽替代路径；明确只附加、不自动发送。验证目标草稿不存在、不支持浏览器、权限不足及失败恢复。当前截图来自真实 macOS `screencapture` 对测试窗口和专用来源目录的操作；收录与生命周期已通过的部分不自动证明上述能力，也不自动证明完整历史翻页、仓库、下载失败重试与重启恢复。

## 3. 剩余权限、组合与安装范围

| 尚待动作 | 需要保留的真实结果 |
| --- | --- |
| 首次权限、拒绝、重新授权和恢复 | 按播放器/截图目录/实际草稿附加分别触发；状态来自实际授权结果；拒绝时保留其他能力。当前工具 AX/屏幕权限及既有 TCC 不能代替干净账户首次授权。 |
| 音乐板四种状态、四边布局、浅深色与空间不足 | 无歌无空槽、仅音乐、仅截图、同时显示；新 main 的直接侧栏板保持板内操作，达到下限后滚动，不改回整模块展开浮窗；Riftlet 纵向下限 76 pt、横向 160 pt。 |
| 两模块组合、重启恢复及持续资源状态 | 模块选择、设置与资料持久化；停用无业务，未发行 Saytile/Spaces/Notes 不运行。已有单时点 CPU/RSS 不替代持续观察。 |
| 宿主避让的授权、关闭与退出恢复 | 使用独立宿主能力，不启动 Spaces 引擎；拒绝后其他功能可用，关闭与退出恢复普通窗口。 |
| 干净环境与最低系统 | 无旧 Nearpane/LyricTile/Riftlet、旧资料或开发工具依赖；最终 DMG 正常下载、挂载、拖入应用目录和首次启动。宣传 macOS 26+ 前需实际 macOS 26 产品结果，不能只引用 Mac 27 真实会话或 macOS 26 CI。 |
| 日常环境恢复 | 保留日常 App 和个人资料，不重置其 TCC。已授权测试协调日常进程后核对恢复；首轮恢复收据不代替第二轮结束时的恢复。 |

这里尚未完成的本机操作可以继续由当前可用的 Mac 验收能力执行。确实需要用户系统同意、实体设备或不可替代本机条件时，仅交接对应具体项；不要求 Codex 重做网站、模块集成或已完成发行工程。

## 4. 接续分发与最终发布依赖

### 模块公开资产先与最终候选一致

资源 prerelease [`nearpane-modules-0.0.0-100`](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)目前只公开 Riftlet 三个资产，`make_latest=false`。其 ZIP 固定为 284,535 字节、SHA-256 `0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792`；不移动标签、不重新签名后覆盖原 URL。未来候选继续执行 `--reuse-riftlet-from` 的原字节与原资源核验。

9e 音乐 ZIP 已取得 Apple Accepted，追加发布材料见[准备收据](../../verification/public-release-0.0.0/native/2026-11-29/lyrics-publication-prepared-9e53cd4.json)，但尚未公开。先确认最终候选的已签名目录仍引用该精确 ZIP，再由发行负责人接续发布和匿名 HTTPS 回读；若后续修复产生不同音乐包，先取得其独立签名/公证并更新真实目录。已有公开资产字节变化必须使用新构建号/资源标签，不能覆盖。

最新合入的所有者裁决要求预装音乐删除后显式优先从签名 App 的原装包恢复；正常 UI 显示“重新安装”，不能把它记作网络下载。接续验证原装校验、删除记录防止自动复活、安装后仍停用、启用及资料保留；Riftlet 则继续验证实际官方网络下载。若验证音乐的网络路径，必须先满足该路径确实被使用且目标资产真实公开，工程 Draft 的认证下载不能替代。已记录的 GitHub `immutable=false` 不是更换已公开字节的许可；若追加受仓库设置限制，使用新标签及匹配宿主，不修改保护规则。

### 修复后候选与最终安装包

若应用代码改变，沿用现有构建、签名和公证工具生成新候选，保留旧 9e 包与收据，不原位冒充。先完成新源测试及相应真实功能复验，再核对精确最终 App/DMG 的签名、Accepted、附票、Gatekeeper 和归档字节。完整工程流程已在 9e 实际跑通，后续依据变化续做，不重新建立基础设施。

9e 已有可供受控安装验收的附票 DMG：`Nearpane-0.0.0-100-arm64.dmg`，28,408,890 字节，SHA-256 `92a5b961f6f200dcd77f3845f18a5a60821ea6ee4569eb289ed923d1bea1b478`。它当前仅保存在[工程 Draft](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-9c31053b998b5c2d9292)，不能因其公证通过而公开发行。干净安装不得删除 quarantine 或关闭 Gatekeeper；新候选应使用其自己的最终 DMG。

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

当前不缺签名身份、公证 profile 或工程归档；主要剩余是音乐控制修复、真实歌词与附件/权限/组合/干净安装验收，以及最终公开分发闭环。任何动态项的新结果均先以实际 JSON 回读，再更新本文件。
