# Nearpane 仓库结构与清理策略

**基线：** 2026-12-12，Stable PR #70 当前候选提交 `a3a170d5b7a874a3ea4e36912b310b0bbfc493fb`。  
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

## 3. 当前仓库体量（文件树统计）

在上述基线提交中，Git Tree 包含 8,424 个条目，所有文件大小合计约 255.21 MB（这是未压缩文件大小总和，不等于 GitHub 仓库实际存储或克隆体积）。

| 区域 | 条目数 | 文件大小合计 |
| --- | ---: | ---: |
| `docs/` | 2,428 | 110.40 MB |
| `engineering/` | 4,241 | 95.69 MB |
| `design/` | 132 | 28.20 MB |
| `scripts/` | 634 | 6.19 MB |
| `Sources/` | 365 | 4.55 MB |
| `Tests/` | 273 | 2.87 MB |
| `website/` | 37 | 3.88 MB |
| `ISSUE_CENTER.md` | 1 | 约 0.98 MB |

主要体量来自历史原生截图、窗口/空间调度录屏、验收收据和研究记录，不是应用源码。不要通过删除源码、测试或关键证据来追求表面体积下降。

## 4. 明确保留的历史证据

以下资料目前仍有设计引用、历史迁移价值或 Beta 研究价值，应保留核心报告、原始 SHA/收据及关键失败对照：

- `docs/verification/sidebar-v21/`（约 40.93 MB）和 `sidebar-v22/`（约 18.63 MB）：仍由视觉权威和历史设计说明引用。
- `docs/verification/inline-boards/`、`unified-workbench/`、`quick-notes/` 及 `quick-notes-visual-alignment/`：保留旧版原生验收、记事本迁移和设计变化的历史证据。其旧 UI 不得作为当前行为规范。
- `docs/research/stable-0.0.10-product-review/` 与 `stable-0.0.11-product-review/`：保留实际用户体验研究及其受测成品身份。
- `engineering/verification/native-spaces/`、`independent-stage/`、`window-engine/`、`stage-groups/`：R4 仍在独立开发，必须保留可复现的成功、失败和性能证据。
- `design/assets/sidebar-v2-20261128/`：含设计原件、SVG、PDF 和预览。先核对现行视觉权威、历史报告和 SVG 生成源的引用，再决定是否精简。

归档不等于认可旧设计。历史资料应保留版本身份、结论和原始证据，不得将旧截图改标为当前产品验收。

## 5. 重复资料与 Git 存储

在该基线树中，扫描到 242 组相同 Blob SHA，涉及 642 个重复路径。相同内容在 Git 对象库中按 Blob SHA 复用；删除重复路径主要减少树路径和引用噪声，不会按文件大小等量回收 Git 对象存储。

**0.0.1 预发布证据去重已完成（PR #72，2026-12-12）：**

- `acceptance-prepublish/acceptance.json` 仍独立记录 `READY_FOR_PUBLIC_READBACK`；最终 `acceptance/acceptance.json` 仍独立记录 `GO`。
- 从预发布目录移除 49 个与最终 `acceptance/` 完全相同的支持/证据路径；预发布决策中的 160 处路径引用（47 个唯一目标）改为指向 `../acceptance/` 中的共享原件。
- 已逐一确认 47 个唯一目标存在；预发布决策的 sourceRevision、decision、全部非路径字段和证据 SHA-256 均保持不变。
- `acceptance-prepublish/README.md` 说明共享关系。若未来预发布证据与最终证据不同，应新增独立文件，不得覆盖共享原件。

这次修改减少重复路径，不减少相同 Blob 已被 Git 复用的对象存储体积。其他重复文件仍须先完成入站链接、脚本、清单和 SHA 引用检查，不能仅凭相同 SHA 批量删除。

## 6. 分支与 PR 清理状态

| 对象 | 处理 |
| --- | --- |
| PR #60 / `design/warehouse-workspace-007` | 已于 2026-12-12 关闭（未合并），旧 0.0.7 提案已被现行产品宪章和 V2.8 设计权威取代；PR 历史保留。分支仍存在，需在确认无引用后手动删除。 |
| PR #69 / `fix/011-module-uninstall-target` | 已合并到 `feature/continuous-workbench`，且 0.0.12 已继承；分支仍存在。现有自动清理工作流只删除合入 `main` 的 feature/fix 分支，不覆盖本次合入其他功能分支的情形。 |
| PR #66 / `feature/stable-010-experience` | 0.0.12 已继承其提交；等 PR #70 合并后再关闭旧 PR 并清理分支。 |
| PR #68 / `feature/continuous-workbench` | 0.0.12 已继承其提交；等 PR #70 合并后再关闭旧 PR 并清理分支。 |
| PR #70 / `feature/stable-012-continuity` | 当前 Stable 0.0.12 候选主工作分支，保留。 |
| PR #71 / `chore/repository-cleanup-20261212` | 已合并到 Stable 候选分支；临时 chore 分支仍存在，当前自动清理工作流不覆盖 chore 前缀及非 main 目标。 |
| PR #72 / `chore/prepublish-evidence-dedup-20261212` | 已合并到 Stable 候选分支；临时 chore 分支仍存在，原因同上。 |
| PR #16 / `pro/independent-stage-engine-20261126` | Beta R4 持续开发，保留。 |
| `audit/stable-latest-usage-20261210` | 持续巡检使用，保留。 |

删除已关闭或已合并的分支前，仍须核对远端 HEAD SHA、打开的 PR、自动化和持续巡检依赖。最近的自动清理工作流运行多次出现 `startup_failure`，没有实际删除任何分支；当前可用 GitHub 连接不提供删除 Git ref 的操作，因此上述分支删除尚未执行。不得强推、重写历史或删除仍被活动工作引用的分支。

## 7. 后续清理顺序

1. 先完成 PR #70 的产品交付，不把历史资料清理混入 Stable 功能修复。
2. 关闭已被后续版本完全取代的旧 PR；删除分支前再次确认 SHA 和依赖。
3. 将 `ISSUE_CENTER.md` 分成“当前开放问题”和“历史关闭问题”时，保留稳定问题 ID、原始证据、外部锚点和所有入站链接；完成链接扫描前不拆文件。
4. 对大体积截图/录屏按“被现行规范引用、支撑关键结论、重复且可验证”分类。只删除已确认无入站引用、无唯一证据价值的副本；不要整体清空版本目录。
5. 工作流和脚本按真实调用关系清理；保留当前 Stable、Beta R4、发行、网站和必要原生验收入口。不要只按文件名中的版本号判断过期。
6. 不重写 Git 历史。历史 SHA、正式标签、签名发行依据和 PR 可追溯性优先于压缩 Git pack 的表面收益。

本轮仓库整理只更新导航、执行规则和治理说明；不删除源码、测试、设计原件、发行证据或 R4 工程资料。
