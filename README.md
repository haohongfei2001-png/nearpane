# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。侧栏提供截图、音乐、连续记事本、待办和可选的 dot 入口。主窗口管理模块、历史和设置。

## 当前开发与发行状态

- 最新正式版为 [0.0.19（140）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.19)，适用于 Apple 芯片 Mac 和 macOS 26 或更高版本。可在应用中检查更新或从[官网](https://nearpane.com/)下载。
- [PR #112](https://github.com/haohongfei2001-png/nearpane/pull/112) 已合并。[发行源码](https://github.com/haohongfei2001-png/nearpane/commit/cfe150f996fa2b2c7f73873bdcc29502a4ce1209) · [安装与升级](docs/release/0.0.19/INSTALL.md) · [分项验收](docs/release/0.0.19/VERIFIED.md)。
- **Beta R4：** 由 [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 独立推进，尚未正式发行。R4 的工程候选和未完成能力不属于 Stable 正式版。

候选构建、签名/公证、安装升级验收和公开发行是不同阶段。不得把工程构建或 PR 状态描述成已公开发行。

## 规范与开发入口

[产品宪章](PRODUCT_CONSTITUTION.md) · [现行设计和历史索引](docs/governance/README.md) · [开发入口](AGENTS.md) · [问题中心](ISSUE_CENTER.md)

0.0.20 在 `dev/stable-020` 开发。设计是验收目标，专题分支的实现与实测范围见问题中心。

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
| `design/`、`architecture/`、`decisions/` | 现行设计入口及有版本范围的架构与决策记录 |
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

- `main` 是长期集成与正式发行基线。提前开发的 Stable 在集成时核对最新正式版与未结问题。
- Beta R4 继续留在 PR #16 和 `pro/independent-stage-engine-20261126`，不得覆盖 Stable、官网正式下载、更新源或日常安装。
- 版本和专题分支仅用于在途任务。合并前核对提交继承和 PR 依赖，删除前核对未合入工作、自动化和发行引用。
