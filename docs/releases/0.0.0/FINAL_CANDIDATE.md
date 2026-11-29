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
- 本机真实业务证据目录：`/Users/hhf/Library/Caches/NearpanePublicAcceptance/final101-7f1a316`。操作者已观察原生音乐板 pause 42.405 秒 → resume 43.452 秒 → next 到 Go（persistent ID `3960A29D13DC1058`）→ 物理 seek 139.463/226.453 秒 → 后续 pause 148.348 秒。仅这些实际操作已通过，不据此授予整项音乐/歌词/播放器退出门禁 PASS。
- 本轮正常模块 UI 下载 build 101 Riftlet 已成功，并保留既有启用意图；此事实不代替其后截图、附加和拖拽验收。
- 真实浏览器 ChatGPT 访问被当前工具访问策略阻塞，宿主到草稿附加仍 **NOT_RUN/BLOCKED**；不能改记产品 FAIL 或 PASS，云浏览器与夹具不能替代。
- 正常退出/重启、系统及产品内截图、取消和宿主排除、拖拽、必要权限恢复、最终普通安装及官网下载回读等以本轮新增收据逐项接续，尚未完成的结果不得预填。
- 历史 Good To Go 在线歌词来源错误仍保留其来源范围；本地导入或另一首歌曲成功不覆盖该记录。

## 接续纪律

1. 本轮只验收、复用和分发上述已冻结字节。源码不变的证据可按子范围复用，保留原 SHA、结果与适用性。
2. 冻结后的文档、验收工具或公开资源 pin 元数据提交不是新的 App 源码，不要求 App 重构建、公证或换哈希。本次元数据修正使用 `[skip ci]` 避免重复候选编译；这不替代或跳过最终 `7f1a316` 自身 CI、原有发行门禁和实际验收。
3. 不改生产门禁、不伪造 PASS、不将旧包公证移植给新包。原有 gate 顶层仍绑定上述源码及可执行文件哈希。
4. 仅在全部必要门禁成立后发布 `nearpane-v0.0.0` 并开放官网。当前 [nearpane.com](https://nearpane.com) 继续 HOLD / download=null；更新机制仍按真实手动通道说明。
