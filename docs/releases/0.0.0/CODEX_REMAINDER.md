# Nearpane 0.0.0：冻结候选的具体剩余操作

**当前 HOLD。只接续 [FINAL_CANDIDATE.md](FINAL_CANDIDATE.md) 指定的 7f 候选，不再生成并行候选。** 产品源码 `7f1a3166a0b5c5536fc07c0d0c6be726f16a2822`，版本 0.0.0（101），Host SHA-256 `725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1`。本页更新于 2026-11-29；旧指示完整归档于 [历史交接说明](CODEX_REMAINDER.historical-before-7f-20261129.md)。

## 1. 复用已冻结的实际输入

- 已签、公证并附票的 App：`/private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-101-7f1a316/Nearpane.app`；工程 Draft Release **462329518**、最终 DMG asset **808295704**。DMG 为 28,689,560 字节，SHA-256 `0acf5faad0756e67e5517aaaf1a60cc8e24d11cb62fef0d2eb8df1141f6758df`。身份、其他归档及公证原始入口统一见最终候选文件。
- [官方 101 模块](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)已经公开。Riftlet asset **808298317**，284,533 字节，SHA-256 `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81`；音乐 asset **808298316**。继续使用这些已公开字节。
- **不运行 build 101 的 `prepare`、重建、重签、重复公证或覆盖模块资产。** 文档、验收工具与公开 pin 元数据更新不会形成另一个 App 源码。b0 和 e8 不是接续输入。
- [源码验证](../../verification/public-release-0.0.0/native/2026-11-29/ci-7f1a316.json)已有 exact 7f 模块专项 23 项、同完整 Git tree 的 CI 1,149 项及 exact 7f 优化编译通过。两条 workflow 整体仍 CANCELLED，原生界面步骤未跑。保留这种分层，不要求为了改写文档重新跑全套构建。

真实业务目录是 `/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`。每次接续先读已有新收据，避免重复已完成动作；需要输入时重新绑定现场 PID、kernel birth、候选路径、live CDHash 和窗口，不沿用历史进程号，不与用户的当前操作竞争。复制 profile、已授权 TCC 和独立 Riftlet 的结果均不能替代干净首次使用或 Nearpane 本身的业务。

## 2. 音乐：保留已通过操作，补齐缺口

[独立回读](../../verification/public-release-0.0.0/native/2026-11-29/real-music-transport-7f1a316.json)已核对同一 Host 的 19 份原始记录：暂停 42.405 秒、约 65.46 秒后板保留、恢复 43.452 秒、下一首到 Go、一次物理 seek 至 139.463 秒、后续暂停 148.348 秒。**226.453 秒是 Go 总时长。** 这些操作无需作为“尚未修复”重新开发；9e 的 resume FAIL、88d 的 next FAIL 保留其历史范围。

尚缺真实上一首换曲、暂停态 seek 后仍暂停、必要间隔/连续控制及既有播放器选择/重连规则。用授权的自有音频和队列核对实际曲目 ID、状态与进度；AXPress 成功单独不算业务成功，上一首同曲归零不算换曲，外部 Music 控制不替代 Host 控制。

[新增业务回读](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)已确认一次真实 Music 正常退出后进程不存在、音乐板撤下，侧栏高度由 344 降到 144；这项不再列为完全未测，仍不扩展为 Host 正常退出或所有播放器。

本候选的真实封面、在线/本地歌词来源及跨句同步仍按实际证据补齐，不能从 transport 成功推定。历史 Good To Go 在线记录 10481852 的错配继续为 FAIL；合法本地导入和另一首 Go 的正确采样是独立结果。“本地导入后一直旧词”已被哈希证伪，不再作为待修项。只公布实际验证的播放器范围。

## 3. Riftlet：接续实际截图与生命周期

7f 经正常模块 UI 下载公开 101 Riftlet 已成功并保留启用意图，无需重做模块发布。[新增实际收据](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)已确认目录选择、两张指定路径系统窗口截图入库，以及选择等待阶段的真实 X 取消；原文件与库文件逐一核对尺寸/长度/SHA，约 147.73 秒后的资产集合不变。第一张原命令 exit 未保留，第二张 screencapture exit=0；它们不证明系统默认快捷键或 SCK 成图。

1. 接续普通默认截图路径和实际授权反馈。指定任务目录的 watcher 两张收录已成立；显式写入任务目录的 `screencapture` 只覆盖该文件入口，不能冒称已验证用户默认快捷键截图路径。
2. 复用 [现有 SCK 自有目标工具](../../../scripts/acceptance/public-000-sck-README.md)，验证区域/全屏、完整跨屏选区、输出尺寸/方向/接缝和 Host 排除；连续两张及切换模式保持四槽位与会话。当前两屏均 2×，混合 1×/2× 尚未实测。
3. 验证选择中与未完成请求中的鼠标 X、Escape 及完成后取消：选择层退出、资源停止排空、无迟到新资产，已完成图片保留。只截取自有不透明目标，核对实际文件与库记录，不把 `issued=true` 当结果。
4. 补齐历史/完整仓库/翻页、失败恢复、停用后无监听、保留个人资料的删除、正常重下和重启恢复。旧 9e 生命周期证据不能覆盖新的 SCK 实现。

[真实浏览器访问](../../verification/public-release-0.0.0/native/2026-11-29/browser-attachment-blocker-7f1a316.json)被当前连接浏览器的宿主安全策略拒绝，状态为 **NOT_RUN/BLOCKED**。在可用的同机授权上下文中，以自有截图和新草稿验证单图、连续多图、拖拽及不自动发送；同时核对缺少目标、不支持浏览器、按需权限拒绝与恢复的实际反馈。不得以云端浏览器、私有既有草稿或模拟页面替代。Safari 及更多平台按实际成熟度处理，不追加未经验证的支持宣传。

## 4. 首次使用、宿主与最终安装

| 当前缺口 | 必须取得的实际证据 |
| --- | --- |
| 首次权限及恢复 | 应用自己的播放器 Automation、截图目录/屏幕录制和浏览器按需授权；拒绝仍保留其他能力，后续重新授权/必要重启可恢复；未发行模块不触发麦克风、语音识别或 Spaces 权限。 |
| 模块资料与组合 | 已有音乐删除、原装恢复、显式启用和三份歌词资料哈希保持证据；尚缺删除状态跨重启/升级不复活，及 Riftlet 停用/删除保资料/重下/失败重试与选择持久化；无歌、仅音乐、仅截图、两者同显。源码升级回归不替代真实升级安装。 |
| 侧栏与宿主恢复 | 已完成自有普通窗口的避让启闭、再启用和退出复位，尺寸保持；继续未覆盖的四边/浅深色/动态内容、其他窗口条件与首次授权恢复，不为测试启用 Voice/Spaces。单次资源快照不代替健康观察。 |
| 普通退出和重启 | [同包 CI](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-pass.json)已完成干净首次启动和两次 kernel0 退出、writer 释放、重启默认 profile/音乐状态保持。本机带业务资料的普通退出及自有窗口复位另有[增量](../../verification/public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json)；尚缺有实际资料与 Riftlet 启用/删除选择时的重启恢复，不交接为重新做完整安装。 |
| 最终安装与 macOS 26 | [run 46266578227](https://github.com/haohongfei2001-png/nearpane/actions/runs/46266578227) 已 SUCCESS，正常一次 Open 后完成第一启动/退出/重启；原始证据已追加工程 Draft。无需再排查旧首次确认窗或重跑安装；它不覆盖真实业务、首次 TCC 或官网浏览器下载。 |

源码单元测试、原生夹具、真实业务和正式包安装各自保留范围。当前复制 profile 的音乐操作不等于干净账户首次运行；macOS 26 已有实际安装/启动证据；Mac 27 的播放器业务不自动推广成所有系统/播放器兼容结论。

## 5. 完成现有 17 项生产门禁与正式过渡

[发行工程](../../release/0.0.0/ENGINEERING.md#final-evidence-and-publication)及 `scripts/public-release.py` 的 **17 项 REQUIRED_CHECKS 不变**。逐项复用已成立且适用的收据，补齐剩余项；顶层始终绑定冻结 7f 和上述 Host 哈希。六项 Music 观察不能自动填满 `real_music_pause_resume_seek_switch_exit`，模块公开不能自动填满截图/附加门禁，源码通过不能替代业务。

确认受测产品变更按既有 PR 归入 main。其余真实门禁全部成立后，沿用 `gate --prepublish`，只允许 `website_download_readback` 暂为 NOT_RUN，返回 **READY_FOR_PUBLIC_READBACK**，不是 GO。随后使用同一不可变资产建立 `nearpane-v0.0.0` 正式 Release，并启用既有官网的正确下载入口。

通过 nearpane.com 实际下载最终包，核对固定链接、版本、兼容性、长度、SHA、签名和公证；补回读收据后运行原完整门禁，只有实际返回 GO 才宣布正式发行。官网布局、音乐展示、GitHub Pages 和独立 Nearpane 手动更新路径均继续复用。

接续交付只需补回真实剩余结果及环境恢复记录，不交接已完成构建、公证或模块发布重跑。依赖用户系统授权、同机浏览器可用上下文及实体显示/输入的操作交给具备现场条件的执行者；其余证据整理和既有发行工具可继续由 Pro 完成；干净安装诊断已闭环。若证实需改生产源码，递增构建号并退役当前候选，不能在101已公开资源上覆写。
