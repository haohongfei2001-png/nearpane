# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。它把截图、文件、音乐、连续记事本、待办及桌面空间调度整合为一个产品；日常操作以侧栏内的直接使用为主，主窗口负责模块管理、资料仓库和设置。

## 当前开发与发行状态

- **最新公开 Stable 正式版为 [0.0.15（136）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.15)**，适用于 Apple 芯片 Mac 和 macOS 26 或更高版本。[官网下载](https://nearpane.com/#download) · [使用说明](https://nearpane.com/help.html) · [版本说明](docs/release/0.0.15/RELEASE-NOTES.md)
- [PR #81](https://github.com/haohongfei2001-png/nearpane/pull/81) 和[更新源 PR #105](https://github.com/haohongfei2001-png/nearpane/pull/105) 已合并。安装包对应[源码 d8027518](https://github.com/haohongfei2001-png/nearpane/commit/d80275188a53067c27cdc23252908cd3d6a4cab9)。已安装旧版可从菜单栏选择「检查更新」。[发行验证](docs/release/0.0.15/VERIFIED.md)
- **Beta R4：** 由 [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 独立推进，尚未正式发行。R4 的工程候选和未完成能力不属于 Stable 正式版。

候选构建、签名/公证、安装升级验收和公开发行是不同阶段。不得把工程构建或 PR 状态描述成已公开发行。

## 当前产品规则

[0.0.13 起的连续记录与自适应工作台规范](design/ADAPTIVE-WORKBENCH-013.md) 适用于记事本换日、按实际尺寸避让、最小化和截图操作。

- 侧栏不提供进入 Nearpane 主窗口的按钮、菜单或跳转；菜单栏原有「打开 Nearpane」和「设置」入口保留。
- 点击相机按默认方式开始截图，同时显示截图板。三种模式和取消按钮位于按钮板。取消截图后仍可使用截图板。
- 截图板和文件板彼此独立。每个板默认呈现最近四项；第五项及更早历史在同一侧栏托盘内向下滚动查看，向上回到最新端。不得增加「更多」、仓库入口或引导页替代连续历史。
- 临时呈现、使用和自动收起不删除历史，也不改写原始时间顺序。
- 记事本是一份连续正文。跨日且约 30 分钟未编辑后，侧栏留出新一天的书写区，向下滚动可查看之前的内容。侧栏只呈现可直接编辑的正文，不显示日期、搜索或待办。日期与内容检索属于主窗口仓库；待办是独立模块。
- Stable 与 Beta R4 保持发行和开发边界。Stable 不因 R4 尚未完成而改变产品定位或引入未经验证的调度能力。

## 权威文档

| 主题 | 唯一主要依据 |
| --- | --- |
| 产品定位、所有者裁决、产品边界 | [PRODUCT_CONSTITUTION.md](PRODUCT_CONSTITUTION.md) |
| 开发流程与工程原则 | [DEVELOPMENT_STANDARD.md](DEVELOPMENT_STANDARD.md) · [AGENTS.md](AGENTS.md) |
| 视觉、布局和侧栏行为 | [视觉设计权威](design/NEARPANE-VISUAL-AUTHORITY.md) |
| 按钮板与领域工作板 | [双板交互规范](design/DUAL-SURFACE-INTERACTION.md) |
| 连续记事本 | [连续记事本规范](design/CONTINUOUS-NOTEBOOK.md) |
| App 图标与 Logo | [品牌设计权威](design/NEARPANE-BRAND-AUTHORITY.md) |
| 当前缺陷、状态与验收要求 | [ISSUE_CENTER.md](ISSUE_CENTER.md) |
| 历史决策与版本索引 | [仓库历史索引](docs/repository-history.md) |

遇到冲突时，以最新明确的所有者裁决和产品宪章为准；旧设计稿、历史报告、代码和测试夹具不能反向改变现行产品目标。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `Sources/` | Nearpane 宿主、界面、模块和应用服务源码 |
| `Products/LyricTile/` | 集成在 Nearpane 中的音乐模块源码及供应组件 |
| `Engine/` | 原生窗口与空间调度引擎 |
| `Tests/` | 单元、集成、原生行为和回归测试 |
| `Dependencies/` | 固定版本的上游共享组件及依赖锁 |
| `Resources/`、`services/` | 产品资源与服务 |
| `scripts/`、`.github/workflows/` | 构建、验证、CI 和发行自动化 |
| `design/`、`architecture/`、`decisions/` | 当前设计权威、架构和决策依据 |
| `docs/` | 产品文档、发行记录、研究与验收证据 |
| `engineering/` | 原生窗口引擎、R4 Beta 和底层工程研究/验证 |
| `website/` | Nearpane 官网源码 |

仓库清理原则和历史资料保留边界见 [docs/REPOSITORY-STRUCTURE.md](docs/REPOSITORY-STRUCTURE.md)。

## 构建与测试

要求 macOS 26 或更高版本、Apple 芯片 Mac、Swift 工具链和 Python 3。首次全量构建按 [依赖锁](Dependencies/README.md) 获取共享组件；校验缓存后可使用 `NEARPANE_OFFLINE=1`。

```sh
scripts/test.sh
scripts/build-app.sh debug
scripts/build-app.sh release
scripts/verify-standalone.sh
```

构建产物是候选，不会自动替换日常安装或发布安装包。真实 macOS 行为、签名/公证、干净安装、自动升级和正式发行必须分别按其实际证据记录。

## 开发分支

- `main` 是长期集成与正式发行基线。后续 Stable 从最新 `main` 开始，保留[问题中心](ISSUE_CENTER.md)中未完成的验证。
- Beta R4 继续留在 PR #16 和 `pro/independent-stage-engine-20261126`，不得覆盖 Stable、官网正式下载、更新源或日常安装。
- 不建立永久 develop、每版本分支、按 AI 工具或日期分裂的产品主线。合并前核对提交继承和 PR 依赖；删除分支前确认没有活跃 PR、自动化或发行流程引用。
