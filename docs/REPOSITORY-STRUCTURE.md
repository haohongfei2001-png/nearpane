# Nearpane 仓库结构与清理策略

**基线：** 2026-12-12，`main` 当前提交 `00c259afd31725efb9d2c8a40dfa5f445d2bc068`；Stable 0.0.12（132）已公开发行，Stable 0.0.13 由 PR #75 开发。  
**目的：** 降低日常开发的检索成本和历史资料噪声，不破坏产品源码、正式发行证据、Beta R4 研究或可追溯性。

## 1. 单一职责

| 文件/目录 | 唯一职责 |
| --- | --- |
| `README.md` | 产品简介、当前状态和仓库导航 |
| `AGENTS.md` | 开发任务执行入口与必须遵守的简明规则 |
| `PRODUCT_CONSTITUTION.md` | 产品定位、所有者裁决和产品边界 |
| `DEVELOPMENT_STANDARD.md` | 工程原则、开发和验证方法 |
| `design/NEARPANE-VISUAL-AUTHORITY.md` | 视觉与侧栏产品权威 |
| `design/DUAL-SURFACE-INTERACTION.md` | 按钮板与领域工作板交互权威 |
| `design/CONTINUOUS-NOTEBOOK.md` | 连续记事本数据和交互权威 |
| `design/NEARPANE-BRAND-AUTHORITY.md` | App 图标与 Logo 品牌权威 |
| `ISSUE_CENTER.md` | 当前未解决问题、状态和验收要求 |
| `docs/repository-history.md` | 历史版本、决策和验收资料索引 |
| `docs/REPOSITORY-STRUCTURE.md` | 本仓库结构、归档和清理规则 |

规则冲突时，以最新明确的所有者裁决和产品宪章为准。历史报告只证明其明确记录的版本、源码和测试范围。

## 2. 目录边界

- **产品实现：** `Sources/`、`Products/`、`Engine/`、`Resources/`、`Dependencies/`、`services/`。
- **质量保障：** `Tests/`、`scripts/`、`.github/workflows/`。文件可能由 Package.swift、工作流、打包或验收脚本调用；删除前必须做引用检查。
- **当前设计与架构：** `design/`、`architecture/`、`decisions/`。
- **产品与历史文档：** `docs/`。发行记录、产品研究、原生验收和历史证据均保留其版本身份。
- **Beta R4 / 原生工程研究：** `engineering/`。其中 `engineering/verification/native-spaces/`、`independent-stage/`、`window-engine/`、`stage-groups/` 保存 PR #16 的持续研究、原生输入、失败证据和恢复实验；在 R4 完成前不得整体删除。
- **官网：** `website/`。它是正式下载、更新信息和产品说明的来源，不能作为一般清理对象。

## 3. 当前仓库体量（Git Tree 精确统计）

统计基线为 `main` 提交 `00c259afd31725efb9d2c8a40dfa5f445d2bc068`。递归 Git Tree 共 **8,353 个条目**，其中 **935 个目录、7,418 个文件 Blob**；所有文件未压缩大小合计 **266,184,324 bytes（253.85 MiB）**。这是文件树中的 Blob 大小之和，不等于 GitHub 实际对象存储、pack 大小或本地克隆体积。

| 区域 | Tree 条目数（含子目录） | 文件数 | 未压缩大小 |
| --- | ---: | ---: | ---: |
| `docs/` | 2,355 | 2,056 | 108.96 MiB |
| `engineering/` | 4,241 | 3,733 | 95.69 MiB |
| `design/` | 133 | 116 | 28.21 MiB |
| `scripts/` | 634 | 612 | 6.19 MiB |
| `Sources/` | 365 | 349 | 4.55 MiB |
| `Tests/` | 273 | 261 | 2.88 MiB |
| `website/` | 37 | 29 | 3.87 MiB |
| `ISSUE_CENTER.md` | 1 | 1 | 0.03 MiB |
| `ISSUE_HISTORY.md` | 1 | 1 | 1.01 MiB |

按扩展名统计，PNG **852 个 / 137.31 MiB**，JSON **3,699 个 / 36.55 MiB**，PDF 3 个 / 12.09 MiB，MP4 39 个 / 7.47 MiB。主要体量来自历史原生截图、机器收据和研究记录，不是应用源码；视频并非当前仓库体量的主要来源。不要通过删除源码、测试或关键证据来追求表面体积下降。

## 4. 明确保留的历史证据

以下资料目前仍有设计引用、历史迁移价值或 Beta 研究价值，应保留核心报告、原始 SHA/收据及关键失败对照：

- `docs/verification/sidebar-v21/`（约 40.93 MB）和 `sidebar-v22/`（约 18.63 MB）：仍由视觉权威和历史设计说明引用。
- `docs/verification/inline-boards/`、`unified-workbench/`、`quick-notes/` 及 `quick-notes-visual-alignment/`：保留旧版原生验收、记事本迁移和设计变化的历史证据。其旧 UI 不得作为当前行为规范。
- `docs/research/stable-0.0.10-product-review/` 与 `stable-0.0.11-product-review/`：保留实际用户体验研究及其受测成品身份。
- `engineering/verification/native-spaces/`、`independent-stage/`、`window-engine/`、`stage-groups/`：R4 仍在独立开发，必须保留可复现的成功、失败和性能证据。
- `design/assets/sidebar-v2-20261128/`：含设计原件、SVG、PDF 和预览。先核对现行视觉权威、历史报告和 SVG 生成源的引用，再决定是否精简。

归档不等于认可旧设计。历史资料应保留版本身份、结论和原始证据，不得将旧截图改标为当前产品验收。

## 5. 重复资料与 Git 存储

在上述 `main` 基线树中，扫描到 **240 组相同 Blob SHA**，涉及 **833 个路径**，其中 **593 个是同一 Blob 的额外路径**；按路径重复计算的文件大小约 **20.86 MiB**。这不是可回收的 Git 对象存储：Git 按 Blob SHA 存储相同内容，删除这些路径通常只减少 Tree 条目和引用噪声，不会按重复文件大小等量缩小仓库对象库。

**0.0.1 预发布证据去重已完成（PR #72，2026-12-12）：**

- `acceptance-prepublish/acceptance.json` 仍独立记录 `READY_FOR_PUBLIC_READBACK`；最终 `acceptance/acceptance.json` 仍独立记录 `GO`。
- 从预发布目录移除 49 个与最终 `acceptance/` 完全相同的支持/证据路径；预发布决策中的 160 处路径引用（47 个唯一目标）改为指向 `../acceptance/` 中的共享原件。
- 已逐一确认 47 个唯一目标存在；预发布决策的 sourceRevision、decision、全部非路径字段和证据 SHA-256 均保持不变。
- `acceptance-prepublish/README.md` 说明共享关系。若未来预发布证据与最终证据不同，应新增独立文件，不得覆盖共享原件。

**2026-12-12 历史资料引用审查：**

- `docs/verification/sidebar-v21/`、`sidebar-v22/` 仍由视觉权威、专项 README、collection manifest 和 SHA256 清单引用；原生截图、失败对照及回执保留。
- `docs/verification/sidebar-visual-v2/` 与 `docs/verification/unified-workbench/` 仍由视觉权威或对应验收说明引用；它们虽然存在相同 PNG Blob，但属于不同报告与运行身份，不按相同 SHA 直接删除。
- `docs/release/0.0.1/acceptance/` 与 `docs/verification/0.0.1/530027f/` 分别承担正式发行验收与原始收据重建核验。相同图片或收据不代表两套来源记录可以直接互相替代。
- `docs/release/0.0.2/development-evidence/native-34eec9a7/` 与 `native-c5beef23/` 有独立的 runner、manifest、receipt 和 review；部分截图字节相同，但对应不同提交和验收范围，不能把一个目录整体视为另一个目录的无用副本。
- `docs/verification/sidebar-v22/1f37dd89/` 中同一份 554,502-byte 原生收据在 investigation 副本和 prior-desktop-attempt 原始归档中各有一份；前者由 original-files 索引，后者被 collection-manifest 与 SHA256SUMS 明确收录。两份均保留，不能只凭 Blob 相同删除。
- `engineering/verification/native-spaces/5.22-p0/`、`5.22-90-window-roster/` 及相关 `stage-groups/` 是 PR #16 Beta R4 的持续研究证据，包含失败与恢复对照，继续保留。
- 本轮媒体清点共 128 个 PDF/WebP/MP4 等文件、31.84 MiB；没有发现这些媒体类型的重复 Blob 组。PNG 截图有大量相同 Blob，但必须结合时间点、清单和运行身份判断，不能按文件名或 SHA 批量删除。

**本轮删除裁决：** 已检查的高体量重复组均能找到现行规范、报告、原始清单或独立运行身份；没有任何候选同时满足「无入站引用、无 manifest/SHA/receipt 记录、无唯一证据价值」。因此本轮没有删除历史截图、录屏或收据。下一轮只对完整引用扫描后确认的孤立副本动手；若需合并两个证据目录，先同步改写所有入站链接和清单并重验 SHA。

## 6. 分支与 PR 清理状态

**2026-12-12 分支清理已执行两轮。** 在授权 Mac 的仓库克隆中通过 `git push origin --delete` 删除远端引用，并以 `git ls-remote --heads origin` 复核；PR 页面、合并提交和本机工作区未被删除或重写。

| 对象 | 处理 |
| --- | --- |
| PR #60 / `design/warehouse-workspace-007` | 已删除远端分支（原 tip `6d0605cd`）。PR 保持 closed / unmerged；旧 0.0.7 提案已被现行产品宪章和 V2.8 设计权威取代，PR 历史保留。 |
| PR #69 / `fix/011-module-uninstall-target` | 已删除远端分支（原 tip `c6ac90ab`）；PR 已合并，合并提交 `d21d8df1` 已进入后续 Stable 主线。 |
| PR #66 / `feature/stable-010-experience` | PR 已合并并关闭；PR70 合并后于 2026-12-12 删除远端分支（原 tip `2bea0935`，合并提交 `e1f336b0`）。 |
| PR #68 / `feature/continuous-workbench` | PR 已合并并关闭；PR70 合并后于 2026-12-12 删除远端分支（原 tip `8a7d2d27`，合并提交 `9cf3e1cf`）。 |
| PR #70 / `feature/stable-012-continuity` | 已于 2026-12-11 合并到 `main`，合并提交 `14bfba03ae1a091ce03d7e0018cc0da822f7e7cd`。远端分支暂时保留：Actions #48851173107 与 #48851173098 仍在使用该 SHA，待两项工作流结束后删除。 |
| PR #71 / `chore/repository-cleanup-20261212` | 已合并，远端分支已删除；合并提交 `ba9e5e4d` 在 Stable 0.0.12 主线中。 |
| PR #72 / `chore/prepublish-evidence-dedup-20261212` | 已合并，远端分支已删除；合并提交 `056b2e7e` 在 Stable 0.0.12 主线中。 |
| PR #73 / `chore/repository-structure-status-20261212` | 已合并，远端分支已删除；合并提交 `77bcbed6` 在 Stable 0.0.12 主线中。 |
| PR #75 / `feature/stable-013-adaptive` | Stable 0.0.13 开发 PR，开放 Draft，保留。 |
| PR #16 / `pro/independent-stage-engine-20261126` | Beta R4 持续开发，保留。 |
| `audit/stable-latest-usage-20261210` | 由每小时持续巡检使用，保留；不作为临时废弃分支清理。 |

自动清理工作流此前多次出现 `startup_failure`，没有完成删除；本次改用授权 Mac 的 Git 远端连接执行。PR #70 分支的两个在途 Actions 结束前不删除，避免中断仍在使用的验收任务。不得强推、重写历史或删除仍被活动工作引用的分支。

## 7. 后续清理顺序

1. Stable 0.0.12（132）已于 2026-12-12 公开发行；当前 Stable 开发线是 PR #75（0.0.13）。Beta R4 PR #16 保持独立。
2. 等 PR #70 合并后遗留的两个 Actions（#48851173107、#48851173098）结束，再删除 `feature/stable-012-continuity`；不要中断仍在使用的签名候选验收。
3. 对大体积截图/录屏按「被现行规范引用、支撑关键结论、重复且可验证」分类。只删除已确认无入站引用、无唯一证据价值的副本；不要整体清空版本目录。
4. 工作流和脚本按真实调用关系清理；保留当前 Stable、Beta R4、发行、网站和必要原生验收入口。不要只按文件名中的版本号判断过期。
5. 不重写 Git 历史。历史 SHA、正式标签、签名发行依据和 PR 可追溯性优先于压缩 Git pack 的表面收益。

本轮没有删除源码、测试、设计原件、发行证据或 R4 工程资料；历史资料只有在引用与来源关系确认后才允许清理。



1. 先完成 PR #70 的产品交付，不把历史资料清理混入 Stable 功能修复。
2. 关闭已被后续版本完全取代的旧 PR；删除分支前再次确认 SHA 和依赖。
3. 将 `ISSUE_CENTER.md` 分成“当前开放问题”和“历史关闭问题”时，保留稳定问题 ID、原始证据、外部锚点和所有入站链接；完成链接扫描前不拆文件。
4. 对大体积截图/录屏按“被现行规范引用、支撑关键结论、重复且可验证”分类。只删除已确认无入站引用、无唯一证据价值的副本；不要整体清空版本目录。
5. 工作流和脚本按真实调用关系清理；保留当前 Stable、Beta R4、发行、网站和必要原生验收入口。不要只按文件名中的版本号判断过期。
6. 不重写 Git 历史。历史 SHA、正式标签、签名发行依据和 PR 可追溯性优先于压缩 Git pack 的表面收益。

本轮仓库整理只更新导航、执行规则和治理说明；不删除源码、测试、设计原件、发行证据或 R4 工程资料。
