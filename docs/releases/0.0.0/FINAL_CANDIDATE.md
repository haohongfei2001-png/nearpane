# Nearpane 0.0.0（101）正式包身份

**正式发行源码为 `51e81b81f07c683ff26b2f68cb7abdf07932e38e`。** 官网提供原签名、公证并附票的 arm64 安装包，DMG 的 SHA-256 为 `a87994b8fe7684f3c0129ac80c9edbcdd539f2556fd91b0e894cc7254c2f343e`。[官网下载](https://nearpane.com/#download) · [DMG 安装包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.0/Nearpane-0.0.0-101-arm64.dmg) · [GitHub Release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.0)

更新通道使用同一构建的正式 ZIP。[签名自动更新清单](https://nearpane.com/updates/nearpane/appcast.xml) · [发行验收与文件校验](README.md)

<details>
<summary>展开正式发行前的候选、验收和交接记录</summary>

更新：2026-11-30。**唯一当前候选为下述 51e 自动更新宿主，正式发行仍为 HOLD。** 自动更新实现、构建、签名公证及真实自动升级闭环已通过；`application_automatic_update` 取得实际下载、正常退出安装、普通重开和资料保持证据。封面与本地导入正确歌词短段、既有 Music 自动化权限撤销后恢复及 Riftlet 实际下载安装已有51e限定通过证据；受控产品连续成片、收录、排自身与真实执行中取消已限定通过；剩余本机验收仅为同机真实浏览器附件/拖拽；没有新增发行门禁，仍为原 17 项加自动更新，共 18 项。

## 当前自动更新候选：51e

- 产品源码：`51e81b81f07c683ff26b2f68cb7abdf07932e38e`；版本 `0.0.0（101）`，arm64，bundle ID `com.holdsnow.nearpane.alpha`。68d 完成自动更新实现；51e 仅修正一处测试表达式，产品代码未变。68d 没有生成 App。
- [未发布工程 Draft **462419585**](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-64573c5256cdb263f87a)：`nearpane-engineering-0.0.0-101-auto-51e81b8`，target 为上述完整源码，draft=true、prerelease=true、HOLD。11 项资产均已认证下载回读匹配；这不是公开下载验收。
- 本机冻结输出：`/private/tmp/nearpane-auto-update-20261129/public-0.0.0-101-51e81b8`。持久化回执：同任务目录 `acceptance/engineering-draft-51e81b8/engineering-draft-51e81b8.json`。
- 已校验的本机备用安装包：`~/Library/Caches/NearpanePublicAcceptance/automatic101-51e81b8/production`；同级 `acceptance` 与 `engineering` 私有保留实际操作、个人资料备份和原始测试日志。只公开安全摘要，不公开个人资料或私有测试地址。

| 当前宿主成品 | Asset ID | 字节数 | SHA-256 |
| --- | ---: | ---: | --- |
| Nearpane-0.0.0-101-arm64.zip | 808710203 | 24,727,418 | `f0ebc72a137aec2aea006e5e9fc8ffcde3ef89978a811096f6a9cdcba6559bcd` |
| Nearpane-0.0.0-101-arm64.dmg | 808710804 | 28,538,711 | `a87994b8fe7684f3c0129ac80c9edbcdd539f2556fd91b0e894cc7254c2f343e` |

App 公证 `8dfb768e-3eca-4273-bdda-cf2e95f6651d`、DMG 公证 `54949200-f2f3-46e7-ac18-c99aa7b75c9d` 均为 Apple **Accepted**；App/DMG 附票及 Gatekeeper **PASS**。音乐 ZIP 复用原 Accepted 记录，Riftlet 为签名纯资源包。公开 `nearpane-modules-0.0.0-101` 的两个 ZIP 及 `OfficialModules.json` 均复用原字节，模块源码来源仍为 7f，与新 Host 源码分开记录。

51e 的 **16 项原生定向测试通过**；**28 项 Python 工程测试在 Mac 通过**，其脚本从 68d 至 51e 未变，按该增量范围继承。[工程收据摘要](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/engineering-51e81b8-summary.json)保留先前测试宏编译失败及 DMG 签名首次失败，后续成功不改写历史。最终同一 DMG 的 [CI 46276536647](https://github.com/haohongfei2001-png/nearpane/actions/runs/46276536647) 已通过干净安装、正常首启、两次正常退出及重启，产品构建 job 跳过。默认仅音乐预装启用，Riftlet 未安装且停用，两个退出均有独立内核状态 0。[同包独立核验](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/clean-install-46276536647-verified.json)不借用 7f 的安装结果。

[实机自动升级核验](../../verification/public-release-0.0.0/automatic-update/2026-11-29/native-automatic-update-51e81b8-verified.json)：私有工程前驱 build 100 正常启动，无手动检查动作即自动下载、验签并准备安装；正常退出后被 Sparkle 替换为上述完整 51e App。之后普通重开，活动资料代次与模块选择保持，169 文件无缺失，167 份字节相同；另两份仅刷新歌词访问时间与窗口恢复状态。工程前驱仅用于本次真实链路测试，从自身签名 Info 读取私有通道；它不是两个已退役公开 100 候选，也不证明旧手动 7f 能自行获得更新。没有测试“立即安装并重开”按钮的完整业务链，正常退出没有冒称自动重启。

[最终本机安装核验](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-29/native-installed-51e81b8-verified.json)：从同一 DMG 替换 `/Applications/Nearpane.app`，签名、附票、Gatekeeper、整包摘要、正常启动及重启通过；音乐原启用选择保留。运行 Host SHA-256 为 `7da7acd9b94dfe71e9a069e063fe98ce62d23b114792db0ec29ee4670634654b`，CDHash 为 `129c071964a6c3f9e5f78d0f841c47c497b71b05`。设置实读两个自动更新开关为开启，正式 feed 正确，工程 marker 不存在。旧手动 App 已移出“应用程序”，仅保留私有回退副本。本机正常退出证明请求被接受和进程消失，退出码未观察，不移用 CI 的内核退出码。

2026-11-30 的[封面与本地歌词限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/music-artwork-lyrics-51e81b8-verified.json)确认一首真实曲目的原始封面，以及经操作者核对的本地导入歌词短段：6 次时钟样本覆盖两条不同歌词、普通句间等待与暂停保留；不宣称整曲、听音延迟或自动在线来源正确。[权限撤销与恢复限定核验](../../verification/public-release-0.0.0/automatic-update/2026-11-30/permission-recovery-51e81b8-verified.json)记录既有 Nearpane→Music 自动化开关撤销、产品拒绝引导、正常重新授权与播放/暂停恢复；不是首次授权对话框测试，也未独立捕获数值错误码。[Riftlet 实际安装核验](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-30/riftlet-install-51e81b8-verified.json)绑定51e实际下载/安装公开101原包，安装后19个文件与同哈希冻结ZIP一致、签名通过；临时下载ZIP未被独立回读，不能将安装成功当成截图业务通过。

当前有限剩余范围：同机允许操作的真实 AI 浏览器草稿用两张不同内容的无隐私自有图片点按追加、确认双附件、不发送及基本拖拽。LRCLIB `10481852` 历史自动来源 FAIL 原样保留，本地正确来源成功不覆盖该失败。具体范围及当前18项证据映射见 [有限剩余操作](CODEX_REMAINDER.md)。官网最终 Host 下载回读仍为条件发布后的步骤。固定更新地址的签名空 feed 已上线且回读验签通过，**0 个更新条目**；`release.json` 仍 HOLD / download=null，未公开 Host。当前工程 Draft 另存私有升级夹具，不能将它直接改为公开 Release；取得现行门禁资格后另建正式 `nearpane-v0.0.0`，复用本节冻结成品。

本轮[两张连续成片与排自身](../../verification/public-release-0.0.0/automatic-update/2026-11-30/region-continuous-capture-51e81b8-verified.json)、[真实执行中取消](../../verification/public-release-0.0.0/automatic-update/2026-11-30/region-inflight-cancel-attempt-03-51e81b8-verified.json)及[最终安装状态](../../verification/public-release-0.0.0/automatic-update/2026-11-30/final-installed-state-51e81b8-after-capture.json)已有51e限定通过证据。执行中取消发生于选择层 alpha=0，动作后盖片消失，三份有限快照保持同一组8条资产ID和实际哈希；旧未执行/被拒绝记录保留，不解码或归属此前未知图片。最终快照确认唯一安装及Host、音乐/Riftlet均启用，测试fixture与observer均已退出。[已准备的发布材料](../../verification/public-release-0.0.0/automatic-update/2026-11-30/release-preparation-51e81b8-summary.json)已建立真实18项聚合（15项限定PASS、2项浏览器PENDING、官网NOT_RUN）、两份正式Host资产白名单、发行说明草案和受既有门禁约束的命令；未创建正式tag/Release或应用官网READY/GO。

**以下03:00记录为本轮解锁前的历史边界，不代表当前仍锁屏。** 2026-11-30 北京时间 03:00 接续回读：`/Applications/Nearpane.app` 仍为上述 51e，实时签名身份与 Host 哈希匹配；缓存 DMG/ZIP 和线上 `release.json`/空 appcast 均保持原字节。Mac 当前锁屏，原生交互须用户正常解锁后继续；浏览器仅核对了连接与标签元数据，没有目标页面操作，原访问策略阻塞仍保留。只读结果见 [接续收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/automatic-update/2026-11-30/resume-51e81b8-blockers.json)，没有新增业务 PASS 或重建候选。

**以下 7f 章节均是退役候选的历史记录，保留原 SHA、原结果和适用范围。** 其中“当前/最终”、手动更新及 17 项门禁指当时状态，不是新的执行指令；当前发布只使用本节 51e 和现行 18 项 gate。工程 Draft 462329518 已标记 RETIRED，25 项资产保留原字节；不得重新发行 7f、覆盖公开模块或因历史文字自动另立构建号。

## 已退役手动候选的身份与不可变模块来源

- 已退役手动候选源码：`7f1a3166a0b5c5536fc07c0d0c6be726f16a2822`。
- 版本：`0.0.0`；build：`101`；bundle ID：`com.holdsnow.nearpane.alpha`。
- 签名 Host 可执行文件 SHA-256：`725ead0904eee8848521223a1142dda50dc92da3a27dbd18c44d5d0ab26567f1`。
- `7f1a316` 的运行源码与 `1cd44abf5e42b4c580b95a05c785bc1f9144d744` 相同，合入当前文档裁决及官网 HOLD 说明；保留 V2.2 与 Riftlet 1.0.12 集成。
- `b0f2deb54e66e85d14d3871fcbb7d8aef3fbc5eb` 的 build 101 工程包已退役，不得重新签名、发布或替代本候选。build 100 的 `edd0d0c`、`88d623b` 同样不是发行候选。

| 资产 | 字节数 | SHA-256 |
| --- | ---: | --- |
| Nearpane-0.0.0-101-arm64.dmg | 28,689,560 | `0acf5faad0756e67e5517aaaf1a60cc8e24d11cb62fef0d2eb8df1141f6758df` |
| Nearpane-0.0.0-101-arm64.zip | 24,709,381 | `08432a70ac07adbe0c4450caa19c64220c35ca842a0f05b1133049375ad4b828` |
| Nearpane-0.0.0-101-lyrics.zip | 66,051 | `74195f9e60d41a992971257e9701fadec95ee5c80b5a9db36b238b92613af53a` |
| Nearpane-0.0.0-101-riftlet.zip | 284,533 | `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81` |

[已退役工程草稿 Release **462329518**](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-57a2ddd1db30bb4ec5cf)：`nearpane-engineering-0.0.0-101-7f1a316`，target 为上述完整源码；当时 DMG asset **808295704**。它保留历史资产，不是当前候选或正式 Release。

模块已公开于 [nearpane-modules-0.0.0-101](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)，Release **462330008**、target 为上述完整源码、prerelease=true。音乐 asset **808298316**、截图 asset **808298317**；GitHub 返回的 digest/size 与本表一致。公开模块不等于宿主发行，旧 build 100 资源字节保持不变。

`scripts/public-release.py` 的 build 101 pin 只登记上述实际公开 Riftlet seal；旧 `b0f2deb` pin 是被并行证据提交带入的错误候选指向，纠正记录不会替换任何公开资产。

## 7f 历史观察结果与边界

- 本轮发行操作者报告：同一 `7f1a316` App、音乐模块和 DMG 均获 Apple Accepted；App 与 DMG 附票和 Gatekeeper 通过。原始收据：`/private/tmp/nearpane-public-000-20261129/native-notarization-7f1a316.json`；工程草稿同名资产 **808295853**，SHA-256 `78c93fab54d4e745690ae3dde213fc8e2bdd2b011f2fe1fd5c870670b0a08c54`。
- 本机真实业务证据目录：`/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`。[独立回读收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-transport-7f1a316.json)核对了 19 份原始记录、动作的 PID/birth/path 及同一 Host 哈希：pause 42.405 秒 → 约 65.46 秒后音乐板仍保留 → resume 43.452 秒 → next 到 Go（persistent ID `3960A29D13DC1058`）→ 一次物理 seek 到 139.463 秒 → 后续 pause 148.348 秒。226.453 秒是歌曲总时长，并非第二次跳转。仅这些实际操作通过，不授予整项歌词、播放器退出或首次权限门禁 PASS。
- [源码验证收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/ci-7f1a316.json)：exact 7f 本机模块专项 23 项通过；CI PR merge 与 7f 的完整 Git tree 相同，1,149 项 / 182 套件通过；exact 7f 优化编译通过。两条 workflow 整体仍为 CANCELLED，后续原生界面步骤未运行，不将局部成功写成完整 CI 或产品验收通过。
- [独立匿名回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/7f-publication-independent-readback.json)已验证公开模块 Release 的全部 5 项资产 HTTP 200、长度与 SHA，两个 ZIP 解封/CRC/严格签名及原候选目录字节一致；原生音乐 ZIP 的 Apple 日志再次确认 Accepted、0 issues。Riftlet 是签名纯资源包，不称其为独立公证应用。
- 本轮正常模块 UI 下载 build 101 Riftlet 已成功，并保留既有启用意图；此事实不代替其后截图、附加和拖拽验收。
- [新增实际业务回读](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)：两张系统窗口截图写入已选任务目录后被 Riftlet 收录，原文件/存储文件的 PNG 尺寸、长度和 SHA 与库记录一致；这是指定目录 watcher 链，不是默认系统快捷键或 SCK 成图验收。区域选择等待阶段的真实鼠标 X 撤下选择层，约 147.73 秒后没有新增资产；在途帧取消仍未测。音乐删除、原装重装、显式启用后，三份既有歌词资料及两张 Riftlet 资产保持；真实 Music 退出后音乐板撤下、侧栏高度由 344 降至 144。上述结果不授予 Host 退出/重启、Riftlet 删除重下或首次 TCC 通过。
- [真实浏览器访问阻塞原始收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/browser-attachment-blocker-7f1a316.json)：连接的 Edge 访问 ChatGPT 被浏览器宿主安全策略拒绝、未授予站点访问；宿主到真实草稿附加、连续附加、拖拽和不发送仍 **NOT_RUN/BLOCKED**。不改记产品 FAIL 或 PASS，不借其他通道绕过。
- **最终包的干净安装、首次启动、正常退出及重启通过。** [实际收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-pass.json) / [run 46266578227](https://github.com/haohongfei2001-png/nearpane/actions/runs/46266578227)：driver `11694c141d928d20c432e46406a363829c5651d3`，受测仍是同一冻结 7f DMG；macOS 26.7.2 / arm64，固定下载字节、Developer ID/附票/Gatekeeper、正常一次 Open、原 App 与 AppTranslocation 副本身份均通过。首次与重启后退出均有 kernel waitStatus=0；正常 HOME、无旧产品资料、无 fixture/TCC 修改/去 quarantine；同一 profile 和预装音乐收据保持，Riftlet 未安装且停用。主窗 920×674 有实际 WindowServer 记录，紧邻 Open 的截图不证明主窗内容。原始 ZIP 和两份小收据已保全在同一 Draft；[持久化回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-draft-persistence.json)另存。前三次失败/阻塞不改写；此 PASS 不包含真实播放器、截图、首次权限拒绝恢复或官网下载。
- [宿主避让与本机退出增量](../../verification/public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json)：任务自有普通窗口启用时 x1650→1414，关闭后恢复，再启用后随 Host 普通退出恢复，尺寸 250×202 始终不变、journal 清空。本机只记录接受正常退出请求和进程消失，没有 kernel exit status；与上述 CI 的两次 kernel0 分开。未知关联的第三张 applicationScreenshot 保持 UNATTRIBUTED，不给 SCK 成图通过。
- [最终原生增量汇总](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-final-safe-summary-7f1a316.json)补充同一冻结 DMG 的 `/Applications/Nearpane.app` 安装与个人资料下正常启动/重启。[后续独立复核](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/native-final-closeout-independent-review.json)明确：57 份原文件比较发生在首启后，无缺失、56 份字节相同；唯一 host-configuration 变化包括 V2.2 与既有 Tasks→Memo 历史归并，模块数组从 6 项变为 5 项，5 个共同模块的 enabled/pinned 选择保持。重启另有同一 generation、窗口和进程证据，不冒称又完整比较了 57 份文件。初次主窗实际可见；重启窗存在但被用户置于后台。本机正常退出没有内核退出码，不移用 CI 的 kernel0。私有原始文件保持本机，公开材料仅含范围与哈希；这些证据不替代每种删除状态跨升级或全部资料场景。
- 下一步优先补产品内受控截图成图/收录/排除宿主、真实 AI 两附件与拖拽且不发送、必要权限拒绝与正常恢复。其余项目按 [具体接续说明](CODEX_REMAINDER.md) 的 17 项映射复用已有且适用的证据；未取得当前范围证据的门禁保持未完成，历史/DEBUG/局部结果不自动升级为最终业务 PASS。官网最终安装包下载回读仍需在满足预发布门禁后完成。
- 历史 Good To Go 在线歌词来源错误仍保留其来源范围；本地导入或另一首歌曲成功不覆盖该记录。

## 接续纪律

1. 本轮只验收、复用和分发上述已冻结字节。源码不变的证据可按子范围复用，保留原 SHA、结果与适用性。
2. 冻结后的文档、验收工具或公开资源 pin 元数据提交不是新的 App 源码，不要求 App 重构建、公证或换哈希。本次元数据修正使用 `[skip ci]` 避免重复候选编译；这不替代或跳过最终 `7f1a316` 自身 CI、原有发行门禁和实际验收。
3. 不改生产门禁、不伪造 PASS、不将旧包公证移植给新包。原有 gate 顶层仍绑定上述源码及可执行文件哈希。
4. [官网最小修复 PR #34](https://github.com/haohongfei2001-png/nearpane/pull/34)已合入 main `cd75dfd3f0d9ffa37b97cd16452585a5a94ec12f`，Pages run 46268589016 成功。[线上回读](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/website/2026-11-29/website-download-gate-deployment.json)核实脚本可区分 READY_FOR_PUBLIC_READBACK（发布验证中）与 GO（正式发行），完整资格检查保留，当前清单仍 HOLD / download=null。只有其他真实门禁全部通过后才能使用该过渡；这不是已完成正式安装包的官网下载回读。
5. 仅在全部必要门禁成立后发布 `nearpane-v0.0.0` 并开放官网。当前 [nearpane.com](https://nearpane.com) 继续 HOLD / download=null；更新机制仍按真实手动通道说明。

若后续真实验收确认必须修改生产源码，先明确退役本候选并递增构建号，使用新的模块资源标签；不得在已公开的 build 101 URL 覆盖字节。保留现有证据的原始范围，重新验证实际受影响部分。

</details>
