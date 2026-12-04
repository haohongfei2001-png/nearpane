# 26de1d48：107 原始签名候选归档

## 资格与当前用途

Nearpane 0.0.2（107），源码 `26de1d48713d110eb5b4c1ceffdf440b2bd979f2`，已完成原始 release build、prepare、notarize 和 distribution verify，四个阶段均退出 0。本目录保存原回执，以及对候选原字节重新进行的只读核对。

**发行决策仍为 HOLD。** 实际音乐 seek 验收随后发现需修复的行为，最终候选将重建。26de 保留为私有工程归档；没有触发新的干净安装 CI，没有操作普通用户资料、安装 App、打开 GUI、发布正式 Release、公开模块或更新官网/appcast。

## 原始资产

| 原文件 | 字节数 | SHA-256 |
| --- | ---: | --- |
| `Nearpane-0.0.2-107-arm64.dmg` | 28,744,028 | `6027a3e2dc7656c9faaa9a9645724ad06c18124440863c10dee81cf5f90a2555` |
| `Nearpane-0.0.2-107-arm64.zip` | 24,829,981 | `386612075144cfdc11b9322fabcf32c51f35daea82950921f2560d6a5a938b23` |
| `Nearpane-0.0.2-107-lyrics.zip` | 66,054 | `5357bde1b8768384aef0cbff42312596d5f29c4343879c7abc4a198be76751cf` |
| `Nearpane-0.0.2-107-riftlet.zip` | 284,535 | `47266e65142f22b181de7d373ed96410983830764228b2a08558c59ed65bd912` |

上述大小与 SHA 均重新读取原文件计算，并与原 `package-verification.json` 相同。最终 Host ZIP 通过 CRC 检查，其 `Info.plist`、Host 可执行文件和 `OfficialModules.json` 分别与候选 App/原 catalog 的实际字节一致。本次独立比较不冒称重新计算了整棵 App tree；原完整 distribution verify 回执另行保留。

Host 可执行文件为 `NearpaneHost`，49,181,648 字节，SHA-256 `dc109ab1c3fd54270cbd34a17032f7330788de05e4dce8be7e3b9221b6a79987`，CDHash `592f18bc47e870425f0bdbc33fcd3b248fca6c8c`，团队 `ZB9D4T66QB`。正式包内源码为精确 26de，状态 clean，版本和构建号为 0.0.2/107。

## 签名、公证与票据

- App 公证：`6549446c-b99b-4ac0-8b15-e1819c607163`，Accepted；保留的 `.pre-staple` ZIP SHA 与提交回执一致。
- LyricTile ZIP 公证：`b569acd0-9670-44e2-9edd-6ecec00c2a59`，Accepted；提交 SHA 与最终模块 ZIP 一致。
- DMG 公证：`baf8848c-650a-434c-bc85-f3bfad6aa5b8`，Accepted；当前原文件匹配回执的 `stapledSHA256`。没有把提交前的 DMG SHA 与 staple 后文件混为一谈，也没有宣称重新取得或核对了未保留的提交前 DMG。

本次独立只读执行的七项验证均退出 0：Host、LyricTile、Riftlet 的 `codesign --verify --deep --strict`；App 与 DMG 的 `stapler validate`；App execute 与 DMG open 的 Gatekeeper assessment。对应原始输出位于 `readonly-verification/`。Riftlet 是签名资源包，不宣称存在独立的 Riftlet Apple 公证提交。

## 可限定继承的资源

107/26de Riftlet 的全部 14 个 `Contents/Resources` 文件与此前 101、103、105 的已核实映射相同，也与 Mac 上保留的 c5 候选 ZIP 逐字节相同。统一映射 SHA-256 为：

`93e549fb70638cdf2110c87972e9e505d73202cad98896632adc91b981188231`

`resource-comparison.json` 保留每个路径的 SHA、实际 ZIP 身份、原 manifest 和历史比较文件身份。原 101/103/105 manifest 的 host 边界继续分别保持原值；新 107 包的 min/max 均为 107。模块签名、manifest 与 ZIP 封装本身没有被伪称为跨版本相同；只有明确列出的资源字节相同。

此结论不覆盖 Host 内编译的截图、附加、仓库或音乐行为，不替代最终候选的实际模块下载、使用、资料迁移或升级验收。

## 私有工程持久化与安装验收

唯一工程 tag 为 `nearpane-engineering-0.0.2-107-26de1d48713d`。`draft-release.json` 记录实际 release ID、全部 asset ID、上传后的字节数和 GitHub SHA digest，以及仍为 draft/prerelease、未 published、精确 target source 的回读。草稿保存四份原资产与三个原始小型封包文件；它不是正式 Host 或模块 Release，也不提供生产更新。

实际 Release ID 为 `465164869`，Host ZIP asset 为 `818558828`，DMG asset 为 `818558823`。创建及上传命令退出 0；随后 `GET releases/tags/<engineering-tag>` 返回 404，这是未发布 draft 的检索限制。已通过唯一受认证 Release 列表取得同一 ID，再用 `GET releases/465164869` 完成七份资产的回读，没有再次创建、删除或重传。另实测 `gh release view … --json databaseId` 能直接取得该 draft ID；执行清单已作这一处窄修正。

既有 clean-install workflow 与 `public-000-install-smoke.py` 的 26de Git blob，均与成功运行 `46691285569` 使用的 driver 源码完全相同。**这仅确认执行入口可以复用，不能把旧 c5 的干净安装 PASS 移给 26de。** 负责人已明确暂缓这次 dispatch，最终音乐修复后的候选再做安装与升级。

原构建、公证等执行日志仅保存文件路径、字节数与 SHA，不复制其正文。归档不包含用户资料、签名下载临时 URL 或凭据。原始包通过私有工程资产保存，不把大二进制写入源码 Git。
