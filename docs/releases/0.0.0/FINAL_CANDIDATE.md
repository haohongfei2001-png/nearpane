# Nearpane 0.0.0（101）：唯一最终候选

更新：2026-11-29（北京时间）。**宿主正式发行仍为 HOLD。** 本文件是当前候选身份与接续状态入口；本目录早期 README、CODEX_REMAINDER 及历史收据保留其原源码范围，不再指定新的发行候选。

## 冻结身份与不可变字节

- 唯一受测产品源码：`7f1a3166a0b5c5536fc07c0d0c6be726f16a2822`。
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

工程草稿 Release **462329518**：`nearpane-engineering-0.0.0-101-7f1a316`，target 为上述完整源码；最终 DMG asset **808295704**。它仍是未公开工程草稿，不是正式 Release。

模块已公开于 [nearpane-modules-0.0.0-101](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-101)，Release **462330008**、target 为上述完整源码、prerelease=true。音乐 asset **808298316**、截图 asset **808298317**；GitHub 返回的 digest/size 与本表一致。公开模块不等于宿主发行，旧 build 100 资源字节保持不变。

`scripts/public-release.py` 的 build 101 pin 只登记上述实际公开 Riftlet seal；旧 `b0f2deb` pin 是被并行证据提交带入的错误候选指向，纠正记录不会替换任何公开资产。

## 当前已观察结果与边界

- 本轮发行操作者报告：同一 `7f1a316` App、音乐模块和 DMG 均获 Apple Accepted；App 与 DMG 附票和 Gatekeeper 通过。原始收据：`/private/tmp/nearpane-public-000-20261129/native-notarization-7f1a316.json`；工程草稿同名资产 **808295853**，SHA-256 `78c93fab54d4e745690ae3dde213fc8e2bdd2b011f2fe1fd5c870670b0a08c54`。
- 本机真实业务证据目录：`/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`。[独立回读收据](../../verification/public-release-0.0.0/native/2026-11-29/real-music-transport-7f1a316.json)核对了 19 份原始记录、动作的 PID/birth/path 及同一 Host 哈希：pause 42.405 秒 → 约 65.46 秒后音乐板仍保留 → resume 43.452 秒 → next 到 Go（persistent ID `3960A29D13DC1058`）→ 一次物理 seek 到 139.463 秒 → 后续 pause 148.348 秒。226.453 秒是歌曲总时长，并非第二次跳转。仅这些实际操作通过，不授予整项歌词、播放器退出或首次权限门禁 PASS。
- [源码验证收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-7f1a316.json)：exact 7f 本机模块专项 23 项通过；CI PR merge 与 7f 的完整 Git tree 相同，1,149 项 / 182 套件通过；exact 7f 优化编译通过。两条 workflow 整体仍为 CANCELLED，后续原生界面步骤未运行，不将局部成功写成完整 CI 或产品验收通过。
- [独立匿名回读](../../verification/public-release-0.0.0/native/2026-11-29/7f-publication-independent-readback.json)已验证公开模块 Release 的全部 5 项资产 HTTP 200、长度与 SHA，两个 ZIP 解封/CRC/严格签名及原候选目录字节一致；原生音乐 ZIP 的 Apple 日志再次确认 Accepted、0 issues。Riftlet 是签名纯资源包，不称其为独立公证应用。
- 本轮正常模块 UI 下载 build 101 Riftlet 已成功，并保留既有启用意图；此事实不代替其后截图、附加和拖拽验收。
- [新增实际业务回读](../../verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)：两张系统窗口截图写入已选任务目录后被 Riftlet 收录，原文件/存储文件的 PNG 尺寸、长度和 SHA 与库记录一致；这是指定目录 watcher 链，不是默认系统快捷键或 SCK 成图验收。区域选择等待阶段的真实鼠标 X 撤下选择层，约 147.73 秒后没有新增资产；在途帧取消仍未测。音乐删除、原装重装、显式启用后，三份既有歌词资料及两张 Riftlet 资产保持；真实 Music 退出后音乐板撤下、侧栏高度由 344 降至 144。上述结果不授予 Host 退出/重启、Riftlet 删除重下或首次 TCC 通过。
- 真实浏览器 ChatGPT 访问被当前工具访问策略阻塞，宿主到草稿附加仍 **NOT_RUN/BLOCKED**；不能改记产品 FAIL 或 PASS，云浏览器与夹具不能替代。
- [干净安装的两次实际记录](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-attempts.json)：macOS 26.7.2 / arm64 的新 run 46262693805 已从 Draft 下载最终 DMG，核对固定字节、保留 quarantine、确认 Gatekeeper 开启、Developer ID / 附票 / Gatekeeper 与安装后 7f 身份通过。随后旧驱动的 `open` 调用 30 秒超时，原结果仍为 FAIL。[第三次原始诊断](../../verification/public-release-0.0.0/native/2026-11-29/clean-install-smoke-7f1a316-standard-open.json)与真实截图确认标准首次 Open/Cancel 窗口正在等待，Apple 检查已通过；App 处于 AppTranslocation 路径、尚未 finishedLaunching，未取得崩溃证据。新的验收工具只在核对原副本/实际运行副本完整签名、源码和字节及唯一 Apple 系统窗口后请求一次正常 Open，继续原启动/资料/退出标准；这不是自动授予业务、首次 TCC 或安装 PASS。
- 正常退出/重启、系统及产品内截图、取消和宿主排除、拖拽、必要权限恢复、最终普通安装及官网下载回读等以本轮新增收据逐项接续，尚未完成的结果不得预填。
- 历史 Good To Go 在线歌词来源错误仍保留其来源范围；本地导入或另一首歌曲成功不覆盖该记录。

## 接续纪律

1. 本轮只验收、复用和分发上述已冻结字节。源码不变的证据可按子范围复用，保留原 SHA、结果与适用性。
2. 冻结后的文档、验收工具或公开资源 pin 元数据提交不是新的 App 源码，不要求 App 重构建、公证或换哈希。本次元数据修正使用 `[skip ci]` 避免重复候选编译；这不替代或跳过最终 `7f1a316` 自身 CI、原有发行门禁和实际验收。
3. 不改生产门禁、不伪造 PASS、不将旧包公证移植给新包。原有 gate 顶层仍绑定上述源码及可执行文件哈希。
4. 仅在全部必要门禁成立后发布 `nearpane-v0.0.0` 并开放官网。当前 [nearpane.com](https://nearpane.com) 继续 HOLD / download=null；更新机制仍按真实手动通道说明。
