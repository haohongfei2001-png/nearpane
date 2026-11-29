# Nearpane 0.0.0（101）：自动更新候选收敛

更新：2026-11-29（北京时间）。**所有者已要求改为自动更新；宿主正式发行仍为 HOLD。** 新宿主正在完成 Sparkle 自动检查、后台下载和正常退出安装，新的产品源码及成品哈希将在构建后冻结。本文件下方 7f 手动候选已退役，仅作旧证据与不可变模块资源来源，不能继续发布为最终宿主。工程 Draft 462329518 已标记 RETIRED，25 项资产保留原字节。原有三项业务缺口继续有效；新增 `application_automatic_update`，共 18 项发行门禁。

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

[当前工程草稿 Release **462329518**](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-57a2ddd1db30bb4ec5cf)：`nearpane-engineering-0.0.0-101-7f1a316`，target 为上述完整源码；最终 DMG asset **808295704**。它仍是未公开工程草稿，不是正式 Release。

模块已公开于 [nearpane-modules-0.0.0-101](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)，Release **462330008**、target 为上述完整源码、prerelease=true。音乐 asset **808298316**、截图 asset **808298317**；GitHub 返回的 digest/size 与本表一致。公开模块不等于宿主发行，旧 build 100 资源字节保持不变。

`scripts/public-release.py` 的 build 101 pin 只登记上述实际公开 Riftlet seal；旧 `b0f2deb` pin 是被并行证据提交带入的错误候选指向，纠正记录不会替换任何公开资产。

## 当前已观察结果与边界

- 本轮发行操作者报告：同一 `7f1a316` App、音乐模块和 DMG 均获 Apple Accepted；App 与 DMG 附票和 Gatekeeper 通过。原始收据：`/private/tmp/nearpane-public-000-20261129/native-notarization-7f1a316.json`；工程草稿同名资产 **808295853**，SHA-256 `78c93fab54d4e745690ae3dde213fc8e2bdd2b011f2fe1fd5c870670b0a08c54`。
- 本机真实业务证据目录：`/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`。[独立回读收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-transport-7f1a316.json)核对了 19 份原始记录、动作的 PID/birth/path 及同一 Host 哈希：pause 42.405 秒 → 约 65.46 秒后音乐板仍保留 → resume 43.452 秒 → next 到 Go（persistent ID `3960A29D13DC1058`）→ 一次物理 seek 到 139.463 秒 → 后续 pause 148.348 秒。226.453 秒是歌曲总时长，并非第二次跳转。仅这些实际操作通过，不授予整项歌词、播放器退出或首次权限门禁 PASS。
- [源码验证收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-7f1a316.json)：exact 7f 本机模块专项 23 项通过；CI PR merge 与 7f 的完整 Git tree 相同，1,149 项 / 182 套件通过；exact 7f 优化编译通过。两条 workflow 整体仍为 CANCELLED，后续原生界面步骤未运行，不将局部成功写成完整 CI 或产品验收通过。
- [独立匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/7f-publication-independent-readback.json)已验证公开模块 Release 的全部 5 项资产 HTTP 200、长度与 SHA，两个 ZIP 解封/CRC/严格签名及原候选目录字节一致；原生音乐 ZIP 的 Apple 日志再次确认 Accepted、0 issues。Riftlet 是签名纯资源包，不称其为独立公证应用。
- 本轮正常模块 UI 下载 build 101 Riftlet 已成功，并保留既有启用意图；此事实不代替其后截图、附加和拖拽验收。
- [新增实际业务回读](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)：两张系统窗口截图写入已选任务目录后被 Riftlet 收录，原文件/存储文件的 PNG 尺寸、长度和 SHA 与库记录一致；这是指定目录 watcher 链，不是默认系统快捷键或 SCK 成图验收。区域选择等待阶段的真实鼠标 X 撤下选择层，约 147.73 秒后没有新增资产；在途帧取消仍未测。音乐删除、原装重装、显式启用后，三份既有歌词资料及两张 Riftlet 资产保持；真实 Music 退出后音乐板撤下、侧栏高度由 344 降至 144。上述结果不授予 Host 退出/重启、Riftlet 删除重下或首次 TCC 通过。
- [真实浏览器访问阻塞原始收据](../../verification/public-release-0.0.0/native/2026-11-29/browser-attachment-blocker-7f1a316.json)：连接的 Edge 访问 ChatGPT 被浏览器宿主安全策略拒绝、未授予站点访问；宿主到真实草稿附加、连续附加、拖拽和不发送仍 **NOT_RUN/BLOCKED**。不改记产品 FAIL 或 PASS，不借其他通道绕过。
- **最终包的干净安装、首次启动、正常退出及重启通过。** [实际收据](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-pass.json) / [run 46266578227](https://github.com/haohongfei2001-png/nearpane/actions/runs/46266578227)：driver `11694c141d928d20c432e46406a363829c5651d3`，受测仍是同一冻结 7f DMG；macOS 26.7.2 / arm64，固定下载字节、Developer ID/附票/Gatekeeper、正常一次 Open、原 App 与 AppTranslocation 副本身份均通过。首次与重启后退出均有 kernel waitStatus=0；正常 HOME、无旧产品资料、无 fixture/TCC 修改/去 quarantine；同一 profile 和预装音乐收据保持，Riftlet 未安装且停用。主窗 920×674 有实际 WindowServer 记录，紧邻 Open 的截图不证明主窗内容。原始 ZIP 和两份小收据已保全在同一 Draft；[持久化回读](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-draft-persistence.json)另存。前三次失败/阻塞不改写；此 PASS 不包含真实播放器、截图、首次权限拒绝恢复或官网下载。
- [宿主避让与本机退出增量](../../verification/public-release-0.0.0/native/2026-11-29/real-host-boundary-exit-increment-7f1a316.json)：任务自有普通窗口启用时 x1650→1414，关闭后恢复，再启用后随 Host 普通退出恢复，尺寸 250×202 始终不变、journal 清空。本机只记录接受正常退出请求和进程消失，没有 kernel exit status；与上述 CI 的两次 kernel0 分开。未知关联的第三张 applicationScreenshot 保持 UNATTRIBUTED，不给 SCK 成图通过。
- [最终原生增量汇总](../../verification/public-release-0.0.0/native/2026-11-29/native-final-safe-summary-7f1a316.json)补充同一冻结 DMG 的 `/Applications/Nearpane.app` 安装与个人资料下正常启动/重启。[后续独立复核](../../verification/public-release-0.0.0/native/2026-11-29/native-final-closeout-independent-review.json)明确：57 份原文件比较发生在首启后，无缺失、56 份字节相同；唯一 host-configuration 变化包括 V2.2 与既有 Tasks→Memo 历史归并，模块数组从 6 项变为 5 项，5 个共同模块的 enabled/pinned 选择保持。重启另有同一 generation、窗口和进程证据，不冒称又完整比较了 57 份文件。初次主窗实际可见；重启窗存在但被用户置于后台。本机正常退出没有内核退出码，不移用 CI 的 kernel0。私有原始文件保持本机，公开材料仅含范围与哈希；这些证据不替代每种删除状态跨升级或全部资料场景。
- 下一步优先补产品内受控截图成图/收录/排除宿主、真实 AI 两附件与拖拽且不发送、必要权限拒绝与正常恢复。其余项目按 [具体接续说明](CODEX_REMAINDER.md) 的 17 项映射复用已有且适用的证据；未取得当前范围证据的门禁保持未完成，历史/DEBUG/局部结果不自动升级为最终业务 PASS。官网最终安装包下载回读仍需在满足预发布门禁后完成。
- 历史 Good To Go 在线歌词来源错误仍保留其来源范围；本地导入或另一首歌曲成功不覆盖该记录。

## 接续纪律

1. 本轮只验收、复用和分发上述已冻结字节。源码不变的证据可按子范围复用，保留原 SHA、结果与适用性。
2. 冻结后的文档、验收工具或公开资源 pin 元数据提交不是新的 App 源码，不要求 App 重构建、公证或换哈希。本次元数据修正使用 `[skip ci]` 避免重复候选编译；这不替代或跳过最终 `7f1a316` 自身 CI、原有发行门禁和实际验收。
3. 不改生产门禁、不伪造 PASS、不将旧包公证移植给新包。原有 gate 顶层仍绑定上述源码及可执行文件哈希。
4. [官网最小修复 PR #34](https://github.com/haohongfei2001-png/nearpane/pull/34)已合入 main `cd75dfd3f0d9ffa37b97cd16452585a5a94ec12f`，Pages run 46268589016 成功。[线上回读](../../verification/public-release-0.0.0/website/2026-11-29/website-download-gate-deployment.json)核实脚本可区分 READY_FOR_PUBLIC_READBACK（发布验证中）与 GO（正式发行），完整资格检查保留，当前清单仍 HOLD / download=null。只有其他真实门禁全部通过后才能使用该过渡；这不是已完成正式安装包的官网下载回读。
5. 仅在全部必要门禁成立后发布 `nearpane-v0.0.0` 并开放官网。当前 [nearpane.com](https://nearpane.com) 继续 HOLD / download=null；更新机制仍按真实手动通道说明。

若后续真实验收确认必须修改生产源码，先明确退役本候选并递增构建号，使用新的模块资源标签；不得在已公开的 build 101 URL 覆盖字节。保留现有证据的原始范围，重新验证实际受影响部分。
