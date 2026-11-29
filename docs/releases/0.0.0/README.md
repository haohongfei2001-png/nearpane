# Nearpane 0.0.0 首次公开发行

**发行裁决：HOLD。唯一最终候选是 Nearpane 0.0.0（101），产品源码 `7f1a3166a0b5c5536fc07c0d0c6be726f16a2822`。** 同一候选已完成构建、Developer ID 签名、公证及模块公开发布；干净 macOS 26 安装/启动/正常退出/重启、源码测试和部分真实业务已有通过证据，剩余产品门禁尚未完成，官网正式 App 下载保持关闭。

更新：2026-11-29。候选身份和不可变资产以 [FINAL_CANDIDATE.md](FINAL_CANDIDATE.md) 为唯一权威入口；接续操作见 [CODEX_REMAINDER.md](CODEX_REMAINDER.md)。既有 [17 项生产门禁](../../release/0.0.0/ENGINEERING.md#final-evidence-and-publication)保持不变。本次仅更新证据与文档，不能因此生成另一份 build 101 App、重新运行 `prepare` 或重签已公开模块。

## 冻结候选与已完成工作

| 项目 | 已核实事实与范围 |
| --- | --- |
| 应用身份 | Nearpane 0.0.0 / build 101 / `com.holdsnow.nearpane.alpha`；Host SHA-256 `725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1`。完整 App、ZIP、DMG 身份见 [最终候选](FINAL_CANDIDATE.md#冻结身份与不可变字节)。 |
| 签名与公证 | 同一 7f App、音乐模块、DMG 均 Apple Accepted，App 与 DMG 附票/Gatekeeper 通过。工程 Draft Release **462329518**、最终 DMG asset **808295704**；未公开宿主。无需重建、重签或重复公证。 |
| 源码验证 | [7f 收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-7f1a316.json)：本机 exact 7f 模块专项 **23 项 / 1 套件，0.589 秒**通过；与 7f 完整 Git tree 相同的 PR merge checkout **1,149 项 / 182 套件，57.686 秒**通过；exact 7f 优化编译通过。两条 workflow 整体仍 **CANCELLED**，后续原生界面步骤未运行。 |
| 真实音乐控制 | [19 份原始记录的独立回读](../../verification/public-release-0.0.0/native/2026-11-29/real-music-transport-7f1a316.json)：暂停至 42.405 秒、约 65.46 秒后板仍保留、恢复至 43.452 秒、下一首切到 Go、一次物理进度操作至 139.463 秒、后续暂停至 148.348 秒。**226.453 秒是歌曲总时长，不是第二次 seek。** 这些结果不授予整个音乐、歌词或首次权限门禁通过。 |
| 官方模块 | [build 101 模块 prerelease](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)已公开，Release **462330008**。Riftlet ZIP 为 **284,533 字节**，SHA-256 `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81`；音乐 ZIP 身份见最终候选。不得替换这些字节。7f 内通过正常模块 UI 下载 Riftlet 已成功，保留既有启用意图；截图、删除重下和附加另行验收。 |
| 新增真实业务 | [实际回读](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)确认指定目录的两张系统窗口截图被收录；选择等待阶段鼠标 X 取消后无新资产；音乐删除、原装重装及显式启用保持三份歌词资料和两张 Riftlet 资产；真实 Music 退出后音乐板撤下。默认快捷键、SCK 成图、在途取消、Riftlet 删除重下和 Host 退出尚未由此证明。 |
| Riftlet 来源 | 正式 [v1.0.12（69）](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12)，固定源码 `51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f`；[上游收据](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)不替代宿主实际截图验收。 |
| 最终安装 | [run 46266578227](https://github.com/haohongfei2001-png/nearpane/actions/runs/46266578227) 整体 SUCCESS；[实际收据](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-pass.json)确认同一 7f DMG 在干净 macOS 26.7.2 正常 Open、首启、两次 kernel0 正常退出、writer 释放及重启 profile/音乐状态保持。只音乐预装启用，Riftlet 未安装/停用。无 fixture、TCC 修改或去 quarantine；不替代业务、首次权限或官网浏览器下载。 |
| 宿主避让 | [真实增量](../../verification/public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json)确认自有普通窗口避让启闭、再启用及随 Host 普通退出复位，尺寸不变、journal 清空；本机进程消失没有 kernel 退出码，不与 CI kernel0 混记。 |

## 发行预设与官网

以下是候选的公开产品范围；模块已经公开不等于宿主正式发行。

| 模块 | 可下载 | 随 App 预装 | 新装默认启用 |
| --- | --- | --- | --- |
| LyricTile 音乐板 | 是 | 是 | 是 |
| Riftlet 截图与文件板 | 是 | 否 | 否 |
| Saytile / Spaces / 随手记 / 其他未发行模块 | 否 | 否 | 否 |

升级保留既有选择和资料；删除模块默认保留个人资料。已安装音乐随宿主升级离线刷新，显式删除记录阻止静默恢复。未发行源码与休眠设置保留，但不运行业务或请求权限。无有效歌曲不留空卡，暂停保留有效会话。

[nearpane.com](https://nearpane.com) 的原首页及新增音乐展示保留，当前清单为 **build 101 / HOLD / download=null**，[最后线上回读](../../verification/public-release-0.0.0/website/2026-11-29/current-site-hold-readback.json)确认原首屏之后仍首先展示音乐板。已有 [线上回读](../../verification/public-release-0.0.0/website/2026-11-29/online-verification-build101.json)不代表普通用户已可下载 App。后续只需在生产门禁满足后完成正式下载过渡及实际回读，不重新设计官网。

## 当前尚缺的真实闭环

- **音乐剩余项：**真实上一首换曲、暂停态 seek、播放器选择与重连规则、相应间隔/连续控制，以及本候选真实封面、歌词来源与同步。已有六项控制及一次真实 Music 退出撤板结果按原范围保留；其他播放器未验证的支持不对外宣传。
- **截图与文件：**目录选择、两张指定路径系统窗口截图收录和选择阶段 X 取消已有证据；仍须补默认系统截图路径、区域/全屏及跨屏 SCK、Host 排除、连续截图、鼠标 X/Escape 与取消后的迟到结果检查；历史/仓库/翻页、失败恢复和启停/删除保资料/重下仍须绑定 7f。现有 [自有目标工具](../../../scripts/acceptance/public-000-sck-README.md)只是工具准备；两块已知显示器均为 2×，没有混合 1×/2× 实测证据。
- **草稿与拖拽：**真实 ChatGPT 访问受当前工具访问策略阻塞，单图/连续附加、拖拽和不自动发送保持 **NOT_RUN/BLOCKED**；不改记产品失败或通过，不以云浏览器或夹具替代。
- **权限、组合与恢复：**首次授权、拒绝/重新授权、四种模块显示组合与四边浅深色、Riftlet 停用/删除重下及资料保持、其他窗口/显示条件及有实际资料和两模块选择的重启持久化；已完成自有普通窗口避让和干净 CI 退出重启不重做。复制的任务 profile 和既有 TCC 不能证明干净首次使用。
- **安装与发行：**保留已通过的同包干净安装与退出重启，完成其覆盖外的实际门禁，再按现有流程开放官网并回读最终下载包。最低系统、架构、播放器与浏览器兼容范围以实际证据确定。

## 历史记录

归档前原文完整保留于 [旧 README](README.historical-before-7f-20261129.md) 与 [旧交接说明](CODEX_REMAINDER.historical-before-7f-20261129.md)，其中 b0 候选、重新生成 101 或“101 模块尚未公开”等指示已经失效。b0、88d、9e 的包及收据仍保留原源码范围，不能改署 7f；e8 的 [主动取消记录](../../verification/public-release-0.0.0/native/2026-11-29/ci-e8c44b2.json)不产生新候选。

历史 [Good To Go 在线来源错配](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)继续保留；本地导入或另一首歌成功不覆盖该失败。“导入后一直旧词”的推测已被 [原始哈希回读](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)纠正，不交接为待修问题。
