# 交付前版本与并行发行复核

**核查时间：2026-12-10 10:05—10:07（北京时间）。** 本页只记录本轮只读GitHub核查得到的产品身份与发布状态；不改变应用、正式设计、发行资产或活跃开发分支。它是本研究的版本证据附件，不是第二套开发台账。

## 当前结论

**公开正式宿主仍为0.0.9（129）。本轮操作的0.0.10（130）是已有固定签名公证成品的工程候选；宿主正式Release尚未公开。** 模块资源已独立公开，不能把模块Release等同宿主正式发布。并行0.0.10分支继续前进，但固定成品源码保持不变。

| 核查对象 | 本次实际返回 | 依据 |
| --- | --- | --- |
| main | `4937e3f1e4657e00b3802d5b2053ea4c60ebc9c8`；与本轮开始核对相同 | [main API](https://api.github.com/repos/haohongfei2001-png/nearpane/branches/main) |
| PR #66 | `open`、`draft=true`、`merged=false`；head为`2bea09359f6ab3b8bf424b0abf05ab37cbda60b9`，base为上述main；最新更新时间为2026-12-10 09:54:35北京时间 | [PR #66](https://github.com/haohongfei2001-png/nearpane/pull/66) |
| 0.0.10正式宿主 | `releases/tags/nearpane-v0.0.10`返回404 | [对应Release API](https://api.github.com/repos/haohongfei2001-png/nearpane/releases/tags/nearpane-v0.0.10)；仅描述本次核查时点 |
| 最新公开宿主 | `nearpane-v0.0.9`，Release `475059738`，`draft=false/prerelease=false`，source为`ef3ba8739587fe2cc17217132878a9bd9b20d6f9` | [latest API](https://api.github.com/repos/haohongfei2001-png/nearpane/releases/latest)、[正式129](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.9) |
| 0.0.10工程候选 | Release `475972127`，tag名称`nearpane-engineering-0.0.10-130-0481d85`，`draft=true/prerelease=true/published_at=null`；source为`0481d85844d4f463cc747de7622e0d68703e8582` | [工程候选API](https://api.github.com/repos/haohongfei2001-png/nearpane/releases/475972127) |
| 0.0.10模块资源 | Release `476051224`，`nearpane-modules-0.0.10-130`，`draft=false/prerelease=false`；2026-12-10 09:34:36北京时间公开；source为同一`0481d858…` | [模块资源Release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.10-130) |

PR API同时返回一个可合并结果的`merge_commit_sha`，但`merged=false`且`merged_at=null`；该字段不能单独解释为已经合入main。

## 固定130成品身份

以下为工程候选Release的资产元数据。本次只读核对远端资产ID、长度和GitHub提供的SHA-256摘要，没有以读取元数据冒称重新下载并校验全部成品字节。

| 资产 | ID | 字节数 | SHA-256 |
| --- | --- | ---: | --- |
| Nearpane-0.0.10-130-arm64.dmg | `857792719` | 29,455,503 | `5a1a77415d1171e1b53af37854ac7cf5db681984f57592818d4c08cd3df129bd` |
| Nearpane-0.0.10-130-arm64.zip | `857792744` | 25,311,242 | `2f0aed32a2df556d261057e052d2094f03bdc71cf23106b124edf6c705ffa2a4` |
| Nearpane-0.0.10-130-lyrics.zip | `857792723` | 66,051 | `62d0001f9fcb21a8d9d19e59779a09bf081127c7bf33695ff3ecde8b7942e9b8` |
| Nearpane-0.0.10-130-riftlet.zip | `857792741` | 284,765 | `6050049b5cd0cd438c289587f99a7ba4a499c699adb6db6443cc83180f6d4a41` |

公开模块Release中的音乐/截图资源长度与摘要分别与上表对应模块一致。它提供候选能够实际取得的模块资源，仍不能据此称130宿主已正式发行。

## 与本轮源码分析的对应关系

研究最初分析的PR快照为`36cdf51a2883cd07bc5470339e61018a7c51e50e`。固定130成品源码到该快照，在`Sources/NearpaneTray`、`Sources/NearpaneUI`、`Products/LyricTile/Sources`没有差异，已通过定向Git diff复核；内容分册使用该快照的上述目录可以对应本轮固定候选。

最新[0481d85→2bea093比较](https://github.com/haohongfei2001-png/nearpane/compare/0481d85844d4f463cc747de7622e0d68703e8582...2bea09359f6ab3b8bf424b0abf05ab37cbda60b9)返回18个后续提交、17个变更文件。变更位于工作流、发行/验收脚本、问题中心、模块发布记录和验证证据；**未出现产品Sources、Products或正式设计文件变化**。因此本轮固定130应用观察没有因为这些并行文档和验收提交而自动失效；新的验证记录也不反向改变本轮观察范围。

本轮研究分支只追加有证据的研究材料与统一台账记录，不改PR #66、main的并行成果、Beta R4、任何正式Release资产、官网或更新源。后续若130公开，应将其正式发布状态作为新的时间点补充；不回写本页使本轮开始时的工程候选被误认为已经公开成品。

## 交付时复核（2026-12-10 10:27:38，北京时间）

`main`已前进至`398bb9d8e8fe76b8de857f46d4c3c3daf6d9f161`。相对于上次记录的`4937e3f1…`，仅新增一个提交，标题为“audit: distinguish notarized board drag recovery from warehouse coverage”，仅修改`ISSUE_CENTER.md`；没有产品源码或正式设计变化。该并行提交进一步区分工作板拖出恢复与仓库覆盖范围，后续整合本研究台账时应保留这项澄清。[提交及文件比较](https://github.com/haohongfei2001-png/nearpane/compare/4937e3f1e4657e00b3802d5b2053ea4c60ebc9c8...398bb9d8e8fe76b8de857f46d4c3c3daf6d9f161)

其余本次复核对象无变化：PR #66仍为未合并的开放草稿，head仍为`2bea09359f6ab3b8bf424b0abf05ab37cbda60b9`；正式宿主`nearpane-v0.0.10`的Release API仍返回404；工程130仍为未公开草稿，source仍为`0481d85844d4f463cc747de7622e0d68703e8582`，DMG和ZIP资产ID、长度及SHA-256均与上表一致。因此本研究的固定成品基线没有发生变化。[PR #66](https://github.com/haohongfei2001-png/nearpane/pull/66) · [正式130 Release API](https://api.github.com/repos/haohongfei2001-png/nearpane/releases/tags/nearpane-v0.0.10) · [工程130 Release API](https://api.github.com/repos/haohongfei2001-png/nearpane/releases/475972127)

## PR #67 提交后的并发整合复核

`main` 随持续巡检继续推进到 `04e91eadb94834435d133cd25546e697bcaba2db`，新提交只在问题中心追加首份长时产物与失败文件预检的覆盖解释，没有产品源码变化。正式 `nearpane-v0.0.10` Release 再查仍为404。本研究保留 `398bb9d8`、`04e91ead` 的全部台账新增，把研究入口移到历史批次之前，使持续巡检可继续在末尾追加。该整合是资料合并，固定130成品、Stable/Beta和正式发行边界均不改变。
