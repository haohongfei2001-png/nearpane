# 历史快照：README.md（7f 最终候选收敛前）

**仅作历史记录，不是当前执行指令。** 当前候选、资产和接续边界以 [FINAL_CANDIDATE.md](FINAL_CANDIDATE.md) 及现行入口为准。以下原文完整保留；其中 b0 候选、重新生成/重签 build 101、101 模块尚未公开等表述已失效。

原文件：`README.md`；归档日期：2026-11-29；原文字节 SHA-256：`50ca8bd093f353c72424e644993d9e3e8aefbf89f476997246788fa98833f98f`。

---

# Nearpane 0.0.0 首次公开发行

**发行裁决：HOLD。当前受测源码为 b0f2deb / build 101，本机针对性 88 项与全量 1,148 项源码测试已通过；Developer ID 签名、原生音乐 ZIP / Host ZIP / DMG 三项 Apple Accepted、附票及 Gatekeeper 已完成。新候选真实业务、干净安装与完整发行门禁尚未通过；普通用户正式下载仍关闭。**

更新于 2026-11-29。应用专项保留在短期分支 release/0.0.0-public-20261129、草稿 [PR #27](https://github.com/haohongfei2001-png/nearpane/pull/27)。执行入口：[具体剩余操作](CODEX_REMAINDER.md) · [既有发行工程及 17 项门禁](../../release/0.0.0/ENGINEERING.md)。

**所有者收敛决定（2026-11-29）：** build 100 的两个候选 edd0d0c 与 88d623b 停止作为独立产品或交付版本；它们的代码已包含于当前 build 101 发行线。唯一目标为 Nearpane 0.0.0（101），宿主与官方模块统一使用 build 101；已发布的 build 100 资源字节保留历史不可变性，不再作为 101 资源。旧本机 App 与旧用户可见 DMG 已删除，资料和权限身份保持。禁止在本轮重复并行发行，新的非发行关键功能移出发行线。已存在的预装音乐在宿主更新后从新 App 离线恢复，已删除音乐不复活；旧截图模块须从新资源标签重新安装，保留截图资料。官网继续 HOLD，直到真实发行门禁满足。

**并行代码已继续推进。** 发行分支已保留 `1cd44abf` 的预装音乐升级恢复修复及 `7f1a3166` 合入的 main `90784ef`（PR #33 最新优先级与收起不缩放规则）。下表的 b0 是最近完成签名公证的精确候选，尚未包含这次升级修复；其收据不能改署新源码。新的候选必须使用已冻结的 build 101 Riftlet 资源并重新绑定实际 App、安装与业务结果。

## 已完成签名公证的 b0 候选与验证边界

| 项目 | 当前事实 |
| --- | --- |
| 受测源码 | b0f2deb54e66e85d14d3871fcbb7d8aef3fbc5eb |
| 受测源码树 | e64e5c45497302a51d57f882235cc41ec98cff11 |
| 应用身份 | Nearpane 0.0.0 / build 101 / com.holdsnow.nearpane.alpha；保留既有权限身份与个人资料路径 |
| 本机源码测试 | [实际收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-b0f2deb.json)：Mac 27、arm64、SDK 26.5、Swift 6.4；针对性 **88 项 / 11 套件，5.789 秒**，全量 **1,148 项 / 182 套件，56.965 秒**，均 PASS。范围是源码编译和原生单元测试，不是干净安装或真实业务。 |
| 发行构建 / 签名 | [实际包收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/package-verification-b0f2deb.json)为 Developer ID；团队 ZB9D4T66QB。Host SHA-256 `a678459cdc7b5d00c7d0c6dc57afa3c4da360358d710e61c2e0c6270c85c71b6`，CDHash `4fb4bde6fdddc2c10882d683384e876ce745cb49`，见[冻结身份](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/resource-freeze-identity-b0f2deb.json)。 |
| 本候选公证 | [新公证收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-notarization-b0f2deb.json)：音乐 ZIP、Host ZIP、DMG 三项 Accepted，issues 均为 0；附票与 Gatekeeper PASS，公证前后 Host 可执行文件未变。这里使用 b0 自己的结果，不继承 9e。 |
| 最终候选 DMG | Nearpane-0.0.0-101-arm64.dmg，**28,681,492 字节**，SHA-256 `8d98d452d08cc6292437d8142eee8e5b23b8a4e39e19a020279adf870d83cb79`。完整最终归档回读与工程 Draft 保全仍在进行；上述身份不表示普通用户已可下载。 |
| 安装 / 业务 / CI | 尚无本候选干净安装或真实 GUI 通过记录。GitHub CI 按实际 run/checkout 最终回读，不由本机通过推定。[预公证包回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-package-readback-b0f2deb.json)保留当时未公证、spctl 拒绝的历史快照，不与后续 Accepted 混淆。 |
| 后续主线整合 | 保留官网 PR #31、最新规范 PR #33 与并行升级修复 `1cd44abf`。其中升级修复改变产品源码，新源须重新构建与验证；b0 的包、公证和真实结果保持原身份。 |
| Riftlet 来源 | 已同步正式 [v1.0.12（69）](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12)，固定源码 51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f；[上游核对收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)不替代 Nearpane 集成验收。 |

C bridge 连接缓存/进程出生身份、主窗口可见区约束、固定截图槽位/可达取消入口、ScreenCaptureKit 适配、预装音乐显式原装恢复和源感知错误反馈均已进入当前源码。下一步是新包真实复验，不是重新开发这些修复。新主线的使用状态优先级已核对：[两模块只读结论](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/pr32-two-module-layout-review-b0f2deb.json)确认公开路径没有 Spaces 压力分支，不因音乐压缩托盘；保留 Riftlet 原有自然单行，不强造第二行。该审查不宣称完整 Voice/Spaces 新规则已经实现。

## 发行预设与当前公开内容

以下是 **0.0.0 达到 GO 后的发行预设**，不是当前 App 已公开的声明。

| 模块 | 可下载 | 随 App 预装 | 新装默认启用 |
| --- | --- | --- | --- |
| LyricTile 音乐板 | 是 | 是 | 是 |
| Riftlet 截图与文件板 | 是 | 否 | 否 |
| Saytile / Spaces / 随手记 / 其他未发行模块 | 否 | 否 | 否 |

升级保留已有选择和资料；删除模块默认保留个人资料；未发行源码及休眠设置保留，但不运行业务或申请权限。无有效歌曲不留音乐空卡，暂停保留有效会话。

**官网已经上线。** [nearpane.com](https://nearpane.com) 保留首页与音乐展示设计；[PR #31](https://github.com/haohongfei2001-png/nearpane/pull/31) 已将候选元数据改为 build 101。[Pages 发布](https://github.com/haohongfei2001-png/nearpane/actions/runs/46259443762) SUCCESS；[本轮线上回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/website/2026-11-29/online-verification-build101.json)确认 12 项 HTTP 200、字节匹配，实际线上脚本仍拒绝下载，清单为 **build 101 / HOLD / download=null / releaseURL=null**。原生开发画面及本地歌词的来源标注保留。本轮元数据更新未重跑视觉验收；原 [PR #28 五页/两视口证据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/website/2026-11-29/online-verification.json)保留原范围。

**公众目前只能取得历史 build 100 的 Riftlet 纯资源预发布。** [固定标签](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)不含 App、DMG 或原生音乐包；ZIP 为 284,535 字节，SHA-256 `0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792`，见[匿名回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/riftlet-publication-readback-5df2029.json)。这些字节不得覆盖。101 的新资源目的地为 `nearpane-modules-0.0.0-101`，**尚未公开**；[实际纯资源验证](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/riftlet-resource-only-b0f2deb.json)已证明签名及零 Mach-O。真实 ZIP 为 **284,540 字节**、SHA-256 `d790aceab3ec4d5f716f9129c9cf52867413c4e81b01cd14a6c80c06bc237161`，已按原始 b0 Host 身份登记冻结值。冻结表现含 100 与 101；须随本次冻结提交落库后才公开 101，后续同标签构建复用原封签包。

## 剩余实际验收

- **真实音乐：**新包重新验证 next、连续暂停/恢复、真正上一首换曲、播放态与暂停态 seek、暂停保持、长短间隔控制、播放器退出/切换，以及真实封面、在线/本地歌词和时钟。源码缓存修复不等于 next 已修复。
- **截图与文件：**按[现有 SCK 自有目标工具](../../../scripts/acceptance/public-000-sck-README.md)完成跨屏、区域/全屏、Host 排除、连续截图、固定槽位、鼠标 X/Escape 及未完成请求取消；正常目录选择、历史仓库、启停、保资料删除/重下也需绑定 101 实测。[工具已编译](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/sck-acceptance-tooling.json)不等于截图通过。
- **真实草稿与拖拽：**同机 Browser 连接缺少 originating context，当前为 [BLOCKED](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/browser-connection-b0f2deb.json)。尚未读取标签、打开草稿或发送消息。恢复授权的同机上下文后，用自有截图和新草稿验证附加、多图及拖拽，不自动发送。
- **首次权限、组合与恢复：**真正首次 TCC、拒绝/重新授权、默认宿主避让的授权/关闭/退出恢复、两模块四种显示状态与四边浅深色、正常退出及后台资源、重启/资料持久化。
- **最终安装与发行：**完成同一公证候选的最终归档回读、干净安装和 17 项门禁；[安装 smoke](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/install-smoke-tooling-verification.json)目前仅工具准备通过，未执行安装。macOS 26 的 CI 与 Mac 27 的真实操作分别记录，最终兼容性据实公布。

## 历史证据保留，不能移植到 101

| 旧候选 | 固定证据与仍有效的边界 |
| --- | --- |
| 88d / build 100 | [源码](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-88d623b.json)、[CI](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/ci-88d623b.json)、[签名包](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/package-verification-88d623b-pre-notary.json)、[回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-package-readback-88d623b-pre-notary.json)。未公证/Gatekeeper 拒绝；[真实 UI](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-early.json)已有首次父目录创建、部分 play/pause/resume/播放态 seek，但 next 分别为 delivered-unconfirmed 与 -600 发送前拒绝，后续 pause 亦失败。previous 同曲归零不算上一首换曲，文件名中的 paused 不改变实际 playing seek。 |
| 88d 后续 | [Riftlet 下载启用](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-riftlet-88d623b-phase4.json)已连接独立库，目录选择未完成；[进程消失及恢复](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-closed-observation.json)原因未明，不能算正常退出，无匹配 crash report 也不能排除异常。新增 5 个偏好键恢复，0 冲突/失败。 |
| 9e / build 100 | [三项 Apple Accepted](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-notarization-9e53cd4.json)和[14 资产 HOLD Draft](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/engineering-draft-readback-9e53cd4.json)仅属于旧包；[Riftlet 五连图/生命周期](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)不覆盖新捕获实现。 |
| 歌词与控制 | [真实音乐读取](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)保留旧 resume FAIL、Go 在线两个采样点、本地 LRC 即时生效及跨 cue 响应。“导入后仍旧词”已被哈希证伪，不是待修 bug；[Good To Go 在线记录 10481852 串曲 FAIL](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)仍保留，手工恢复或另一首通过不能覆盖它。 |
| 其他源码历史 | [35be 首次初始化/错误退出失败](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/first-startup-failure-35be86c.json)、[35be CI](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/ci-35be86c.json)、[043 失败](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-043708b.json)、[9be 源码](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-9be5b94.json)、[a503 Notes 隔离失败](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/source-tests-a503fe9.json)保留。9be 的 Mac wrapper 自检失败和 [CI Release 并发编译失败](https://github.com/haohongfei2001-png/nearpane/actions/runs/46234171073)是独立原因。 |

**当前完成的是 b0 / build 101 的源码测试、实际签名公证及官网元数据上线，尚未完成正式应用交付。** 其余工作按[具体剩余操作](CODEX_REMAINDER.md)接续；未跑项不预填，发行继续 HOLD。
