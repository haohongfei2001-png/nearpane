# Nearpane 0.0.0 首次公开发行

**发行裁决：HOLD。受测候选 `9e53cd4` 已完成 Developer ID 签名、公证、附票、Gatekeeper 与工程草稿归档；真实业务验收仍有失败项，正式 App/DMG 下载未开放。官网展示与帮助已上线，公众目前只能取得 Riftlet 纯资源预发布。**

本记录更新于 2026-11-29。应用专项仍为短期分支 `release/0.0.0-public-20261129`、草稿 [PR #27](https://github.com/haohongfei2001-png/nearpane/pull/27)，已合入 main `825af38cbe7f7dab2155d7f3aaae5518fc1e85c6` 的直接侧栏板与视觉规范。`main` 是唯一永久开发主线，未发行模块的独立开发保留。

**当前已签名候选及其真实业务证据绑定的应用源码是 `9e53cd496fe1151f2936622b28b5d6e7d3d6e37d`，可执行文件 SHA-256 是 `337c4c08e6b0b97d97aca1729a015f2a2beded7110e52313d51c99d5a47434f8`。** 后续文档或证据提交仅保存结果，不会自动成为这份已签名候选的构建来源。正在修复的音乐问题若改变应用代码，必须生成并登记新候选；不能把 9e 的测试、公证或业务结果改写为新源码已通过。

当前开发已在 `c54246ee` 安全合并外部 Codex 的 `3a577cad`：歌词连续阅读与空时间标记、预装音乐的显式原装恢复、固定槽位连续截图及可点击取消。此后补入真正播放器重连、准确连接错误与有界诊断，以及原装包失败时重新获取完整 App 的提示。新源须独立构建与真实复验，不能沿用 9e 包的资格。

继续执行入口：[具体剩余验收与发行操作](CODEX_REMAINDER.md) · [签名、包装、公证与最终门禁](../../release/0.0.0/ENGINEERING.md)。

## 0.0.0 发行契约

以下是正式版本的预设，不表示应用下载已开放：

| 模块 | 具备发行资格后可下载 | 随 App 预装 | 新用户默认启用 |
| --- | --- | --- | --- |
| LyricTile 音乐板 | 是 | 是 | 是 |
| Riftlet 截图与文件板 | 是 | 否 | 否 |
| Saytile / Spaces / 随手记 / 其他 | 否 | 否 | 否 |

升级保留模块选择、排序、设置与个人资料。未交付模块的休眠记录和源码保留，不运行相关业务、不占据侧栏、不申请其权限。停用停止模块业务；删除只移除能力包，默认保留个人资料。音乐板无歌曲时不显示空卡片，暂停后保留有效歌曲会话。

Riftlet 同步基线为上游正式 `v1.0.11`，提交 `2598c0004d1f897880951e6c8a38c7503eb61948`；上游 1.1.0 build 68 的私人 QA 和独立产品历史验收均不能替代本次集成验收。

## 已取得的工程与分发证据

| 范围 | 实际状态 | 直接证据与边界 |
| --- | --- | --- |
| 官网内容发布 | **PASS，仅网站** | [PR #28](https://github.com/haohongfei2001-png/nearpane/pull/28) 已合并；[Pages 工作流](https://github.com/haohongfei2001-png/nearpane/actions/runs/46232466099)成功；[线上回读](../../verification/public-release-0.0.0/website/2026-11-29/online-verification.json)确认 12 项资源与源码字节一致、两视口 5 页检查通过、无 JavaScript 错误、HOLD 无下载。 |
| 9e 本机源码与离屏原生夹具 | **PASS，仅该范围** | [源码收据](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-9e53cd4.json)：Mac 27.0 / arm64 / SDK 26.5，全量 1,095 项 / 174 套件，57.009 秒；针对性 18 项 / 2 套件及 6 项包装拒绝门禁通过。 |
| GitHub Actions | **PASS，仅 CI 范围** | [Public CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46241751135)与 [QuickNotes CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46241751118)各通过 1,095 项 / 174 套件（55.669 / 52.647 秒）。[收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-9e53cd4.json)保留实际 checkout、原生夹具及归档；CI ad-hoc 包不是已签名 Mac 候选。 |
| Developer ID、嵌套组件及模块 | **PASS，绑定 9e** | [最终包装登记](../../verification/public-release-0.0.0/native/2026-11-29/package-verification-9e53cd4.json)和[最终包回读](../../verification/public-release-0.0.0/native/2026-11-29/final-artifact-readback-9e53cd4.json)确认团队 `ZB9D4T66QB`、实际 App 与嵌套代码、模块及安装容器完整性。[Riftlet 复用收据](../../verification/public-release-0.0.0/native/2026-11-29/module-reuse-9e53cd4.json)确认已公开 ZIP 与原签名逐字节保留。 |
| Apple 公证、附票与 Gatekeeper | **PASS，绑定 9e** | [公证收据](../../verification/public-release-0.0.0/native/2026-11-29/native-notarization-9e53cd4.json)确认音乐原生 ZIP、Host ZIP、DMG 三项 Accepted，均无 Apple issue；App/DMG 附票及 Gatekeeper 通过。公证前的拒绝记录只保留为历史，不再是当前结论。 |
| 工程 Draft Release | **PASS，仅受限工程归档** | [草稿 462207649](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-9c31053b998b5c2d9292)的 14 个附件均完成认证下载及 SHA-256/长度回读，见[草稿收据](../../verification/public-release-0.0.0/native/2026-11-29/engineering-draft-readback-9e53cd4.json)。`draft=true`、`published_at=null`，没有开放普通用户 App 下载，也未改变仓库 latest。 |
| Riftlet 纯资源分发 | **PASS，仅资源预发布与匿名回读** | [资源 prerelease](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)仅公开已验签、零 Mach-O 的 Riftlet ZIP、校验和与专项收据；[匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-publication-readback-5df2029.json)通过。 |
| 音乐模块公开分发 | **PREPARED_NOT_PUBLISHED** | 音乐 ZIP 已取得 Apple Accepted，且在工程 Draft 中归档；[追加发布材料](../../verification/public-release-0.0.0/native/2026-11-29/lyrics-publication-prepared-9e53cd4.json)已准备，尚未进入公众模块目录。音乐的真实删除后网络重下不能因此算通过。 |
| 干净安装、最终官网下载与全部业务 | **未完成** | 当前用户会话中的隔离资料测试、包检查与公证，均不等于无旧软件/旧 TCC 的干净系统安装，也不等于 17 项发行门禁全部通过。 |

## 第二轮真实业务：已观察、失败与进行中

[9e 早期原生收据](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-9e53cd4-phase2-early.json)绑定正常候选进程，记录预装音乐启用、Riftlet 初始可下载、播放器权限反馈已允许、专用曲目实际播放，以及 Riftlet 下载后停用、启用后连接独立资料库。它是阶段性快照，不能替代后续动作的收据；工具 AX/屏幕权限也不等于候选首次 TCC 验收。

| 业务路径 | 当前结论 | 证据与实际影响 |
| --- | --- | --- |
| Riftlet 系统截图收录、停用、删除与重下恢复 | **PASS，仅已观察的收录与生命周期路径** | [真实生命周期收据](../../verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)确认首张加连续四张实际 `screencapture` 截图进入 watcher；停用观察期未收录第六张且无 Riftlet 打开文件；删除保留原五个文件、数据库与来源设置。正常 UI 重下后安装收据匹配公开 ZIP，重新启用补录第六张，并收录新产生的第七张，全部来源/私有副本哈希一致。这未验证全局截图快捷键或用户默认目录。 |
| Riftlet 浏览器草稿附加、拖拽与失败恢复 | **仍待完成** | 前述截图及生命周期成功不证明草稿附加成功，也未证明只附加不发送、无目标草稿/授权不足反馈或支持浏览器范围。 |
| Music 暂停及暂停后保留音乐板 | **PASS，一次真实宿主暂停与面板保留** | [真实音乐读取与控制收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)记录板上暂停 AX 动作实际发出，Music 随后为 paused、进度 67.263 秒，音乐板仍存在且显示相同进度。这是一次已观察的操作，完整控制验收仍未通过。 |
| 音乐板恢复播放与播放器存活反馈 | **FAIL / 修复中** | 同一[真实收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)确认板上播放 AX 动作成功发出后，两次实际 Music 回读仍暂停于 68.645 秒；候选显示“播放器已退出。”，随后身份回读确认原 Music PID/内核出生时间仍存活。[只读 bridge 探针](../../verification/public-release-0.0.0/native/2026-11-29/music-bridge-readonly-probe-9e53cd4.json)保留独立诊断边界；不能由此认定根因。重连与低敏诊断修复正在进行，新候选通过结果尚待取得。 |
| Good To Go 默认在线歌词 | **FAIL，同曲正确性未通过** | [实际来源诊断](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)以真实歌曲元数据复现 LRCLIB `10481852` 的错误正文。记录元数据匹配不代表内容正确；不能用手工导入或第二曲结果覆盖此 FAIL。 |
| Good To Go 手工 LRC 恢复 | **PASS，真实导入、显示、绑定恢复与采样歌词响应** | [导入完整性](../../verification/public-release-0.0.0/native/2026-11-29/local-import-recovery-9e53cd4.json)与[实际读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)确认首次保存的导入后侧栏样本（09:18:32）已显示本地 cue 0；146.316 秒正确显示 cue 1。切歌返回后来源仍为 local/lrc，159.209→162.876 秒跨 cue 4→5 的文本变化正确，167.370 秒与该时钟选中的重复文本一致。LRC 仅覆盖 138.20–177.74 秒；尚未验证整曲或听觉同步，也未验证宿主切歌/定位控制。 |
| 第二曲 Go 默认在线歌词 | **PASS，真实播放、元信息/来源与两个采样点** | [实际读取收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)确认真实 Go 播放时宿主使用 LRCLIB `28963053`，缓存内容哈希与在线响应一致，来源页跟随该歌曲。实际进度 8.486 / 155.792 秒分别对应正确 cue 0 / 26。[素材与来源核对](../../verification/public-release-0.0.0/native/2026-11-29/licensed-second-music-preparation-9e53cd4.json)仍保留 169.77 秒未展开副歌的限制；两个采样点不等于整曲听觉同步或板上 next/previous 通过。 |
| 首次拒绝与重新授权、四边/浅深色、宿主避让、长期资源与重启恢复 | **尚待剩余真实验收** | 新资料根与若干正常路径不等于新系统权限状态；按[剩余操作](CODEX_REMAINDER.md)补对应真实结果，不用源码、夹具或静态图代替。 |

本地导入后“仍显示旧在线歌词”的早期判断已被精确文本哈希反证并撤回：09:18:32、09:27:29 的保存样本均匹配本地 cue 0，09:31:36 已匹配本地 cue 1。首个时间点前显示首句是既有歌词预览逻辑；本轮未建立“本地导入未生效”的产品缺陷，也没有测量即时替换延迟。此更正不改变 Good To Go 自动来源正文错误与宿主恢复播放失败。

第二轮仍在进行。新增收据只更新其实际覆盖范围；外部播放器选曲或定位不会计为宿主 next/seek 控制通过，歌词采样文本一致也不会计为整曲或听觉同步通过。未知歌曲内容、私人截图或未经授权的媒体不进入公开证据。

## 已上线的官网范围

[nearpane.com](https://nearpane.com/) 保留原首屏与品牌设计，首屏后新增完整音乐板展示区，并上线[安装与权限帮助](https://nearpane.com/help.html)、[发行说明](https://nearpane.com/release-notes.html)、隐私及素材许可说明。Spaces、Saytile、随手记等展示已注明不属于此次发行。

音乐展示素材标为原生开发画面，不宣称是最终 0.0.0 安装包的真实播放验收。线上 9 张验证截图与已审阅本地图的哈希一致，仓库保留 4 张必要关键图，详见[浏览器与素材证据](../../verification/public-release-0.0.0/website/2026-11-29/verification.json)。

`website/release.json` 保持 `status=HOLD`、`download=null`、`releaseURL=null`。内部候选的签名/公证通过没有自动打开官网，也没有把历史 LyricTile 或内部包链接伪装为正式下载。

## 受测身份与产物登记

| 项目 | 已核对值或当前状态 |
| --- | --- |
| 名称 / 版本 / 构建 | Nearpane / `0.0.0` / `100`；正式构建号单调递增 |
| 权限与安装身份 | `com.holdsnow.nearpane.alpha`，保留历史 TCC 与资料连续性；内部后缀不向用户显示 |
| 目标平台 | Apple Silicon；目标 macOS 26+。Mac 27.0 真实会话及 macOS 26 CI 不能替代 macOS 26 最低系统的实际安装/业务验收。 |
| 当前受测源码 | `9e53cd496fe1151f2936622b28b5d6e7d3d6e37d`；后续修复候选尚待独立登记 |
| 已签名 App 可执行文件 SHA-256 | `337c4c08e6b0b97d97aca1729a015f2a2beded7110e52313d51c99d5a47434f8`；公证前后未变 |
| 附票后 App ZIP | `Nearpane-0.0.0-100-arm64.zip` / `28f5d996fa072cd20f931c261a764b54f2d991f58e8fb111f1229b91aca6b380` / `24600922` 字节 |
| 附票后 DMG | `Nearpane-0.0.0-100-arm64.dmg` / `92a5b961f6f200dcd77f3845f18a5a60821ea6ee4569eb289ed923d1bea1b478` / `28408890` 字节；仅工程 Draft 归档，未公开应用发行 |
| Riftlet 已公开 ZIP | `Nearpane-0.0.0-100-riftlet.zip` / `0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792` / `284535` 字节；源资源冻结于 `5df2029`，9e 精确复用 |
| 音乐已公证 ZIP | `Nearpane-0.0.0-100-lyrics.zip` / `223dacf1ab0f1e086e41e58dd83c8e8eccf3a3f49f77c3ba4e8863690e015c0a` / `66060` 字节；尚未公开 |
| 资源标签 / 工程草稿 | `nearpane-modules-0.0.0-100` 已公开 Riftlet；工程 Draft ID `462207649` 保存 9e 的 14 个附件 |
| 正式应用标签 / Release | `nearpane-v0.0.0`；尚未创建正式应用 Release |
| 最终发行裁决收据 | 仍待 17 项同候选真实门禁；签名、公证和草稿归档不替代 GO |

官方模块 ZIP 承载真正必需的资源或原生框架，宿主按实际安装路径验证并运行。首发采用官网手动升级，保留资料；Nearpane 不读取混有独立 LyricTile 的仓库 `latest`，既有独立产品更新通道保留。

## 历史失败与证据边界

[`043708b` 源码失败](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-043708b.json)、[`9be5b94` 本机源码通过](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-9be5b94.json)及后续修复均保留。9be 的 Mac 包装失败来自旧 fullstage CLI 错套 legacy wrapper；同提交的 [CI 46234171073](https://github.com/haohongfei2001-png/nearpane/actions/runs/46234171073)是另一项 Swift Release 并发隔离编译失败。合入新 main 后的 [a503 Notes 布局隔离失败](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-a503fe9.json)已有后续修复。

[5df 首轮实际使用](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-5df2029-phase1.json)发现的 Riftlet 延后启用连接遗漏由 9e 修复；首轮的音乐异常与退出原因没有被伪记为通过。旧锁屏、旧 profile 不可用和公证前 Gatekeeper 拒绝也只作为历史，不再列为当前环境阻塞。
