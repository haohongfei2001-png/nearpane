# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。当前正式版 **0.0.5（123）** 完善连续截图与直接附加，并将截图板、文件板、记事本和待办板分别独立。音乐板和记事本默认启用；截图板按需下载安装，文件板与待办板内置、默认关闭。

**唯一产品开发主线：`main`。** 本分支保存最新集成产品；正式成品由不可变版本标签确定。产品定义与现行裁决见 [PRODUCT_CONSTITUTION.md](PRODUCT_CONSTITUTION.md) 和[视觉设计权威](design/NEARPANE-VISUAL-AUTHORITY.md)，开发遵守 [AGENTS.md](AGENTS.md)。

**0.0.5（123）已正式发行，沿用原有签名自动更新通道。** 适用于 Apple 芯片 Mac、macOS 26.0 或更高版本。打开 DMG，将 Nearpane 拖入“应用程序”。[官网下载](https://nearpane.com/#download) · [DMG 安装包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.5/Nearpane-0.0.5-123-arm64.dmg) · [GitHub Release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.5) · [签名自动更新清单](https://nearpane.com/updates/nearpane/appcast.xml)

正式包冻结于 [`2d0789cd`](https://github.com/haohongfei2001-png/nearpane/commit/2d0789cd61cc1067d6008e56419e1c685acca9df)。截图只有一个连续序列，相机始终末位；Chrome 与 Edge 中的 ChatGPT 首页、普通对话、项目、已有草稿与重复附加均已实机验证，消息由用户发送。记事本侧栏只有连续正文，日期与全文搜索在仓库，待办在独立板中使用。安装、资料继承及异常恢复已验证，音乐等未改能力按明确范围继承有效证据；物理触控板的主观手感保留限定。实际兼容版本、成品哈希和验证范围见[发行说明](https://nearpane.com/release-notes.html)及[本次集成 PR #49](https://github.com/haohongfei2001-png/nearpane/pull/49)。

**0.0.7 开发状态：** 本轮源码测试与对应的云端原生验收已完成，主线集成见 [PR #59](https://github.com/haohongfei2001-png/nearpane/pull/59)，验证范围和仍待实机观察的事项见 [ISSUE_CENTER.md](ISSUE_CENTER.md)。0.0.7 尚未正式发行，当前下载与自动更新仍对应上述正式版本。

## 当前产品与独立开发

| 范围 | 当前入口 |
| --- | --- |
| App 图标与 Logo | [品牌权威](design/NEARPANE-BRAND-AUTHORITY.md) · [批准校正图](design/assets/brand-20261205/brand-reference-approved.png) |
| 连续截图、末位相机、直接附加及独立文件板 | [现行设计权威](design/NEARPANE-VISUAL-AUTHORITY.md) · [交互规范](design/INTERACTION-SPEC.md) · [0.0.5 安装与使用](docs/release/0.0.5/INSTALL.md) |
| 纯书写记事本与独立待办板 | [连续记事本权威](design/CONTINUOUS-NOTEBOOK.md) · [产品宪章](PRODUCT_CONSTITUTION.md)；侧栏正文不内联待办、日期或搜索。 |
| 统一主窗口、模块、仓库与设置 | [工作台结构](docs/design/2026-11-28-unified-workbench.md) · [设置结构](docs/design/2026-11-28-settings-convergence.md)；冲突处以现行产品与设计裁决为准。 |
| 原生全屏精简侧栏与同表面展开 | [现行视觉与交互范围](design/NEARPANE-VISUAL-AUTHORITY.md) |
| Spaces / R4 独立开发（未正式交付） | [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) · [现行技术路线](engineering/research/NEARPANE-INDEPENDENT-STAGE-DECISION.md)；Stable 不包含其未成熟引擎。 |
| 既有 LyricTile 独立发行 | [原独立发行记录](https://github.com/haohongfei2001-png/nearpane/releases/tag/lyrictile-v1.0.0-build49)；保留兼容通道。 |

各模块共享中性玻璃材质、共同边缘及成熟的桌面和全屏呈现。侧栏用于实际使用，仓库管理资料；截图与文件不混排，待办不进入记事本正文。空间调度的开发与发行独立推进，成熟产品增量同步至 Beta，保留正在进行的 R4 工作。

历史设计、版本与验收记录由[仓库历史索引](docs/repository-history.md)保留；历史证据只适用于其明确受测范围。

## 仓库导航

| 目录 | 内容 |
| --- | --- |
| `Sources/`、`Products/LyricTile/Sources/` | 当前宿主、内置模块与共享歌词领域（一个集成产品，不是第二个开发主线） |
| `Engine/` | 原生窗口调度引擎 |
| `Tests/`、`Resources/`、`Dependencies/` | 测试、产品资源、上游共享组件锁 |
| `scripts/`、`.github/workflows/` | 构建、真实验收、CI 与发行工具 |
| `docs/`、`engineering/` | 当前设计、技术、证据入口；历史资料由[历史索引](docs/repository-history.md)指引 |
| `website/` | 唯一官网源码（GitHub Pages 从 main 发布） |

## 构建

macOS 26+、Swift 工具链、Python 3。首次全量构建按 [依赖锁](Dependencies/README.md)获取共享组件；校验缓存后可使用 `NEARPANE_OFFLINE=1`。

```sh
scripts/test.sh
scripts/build-app.sh debug
scripts/build-app.sh release
scripts/verify-standalone.sh
```

真实窗口专项入口：

```sh
python3 -B scripts/acceptance/independent-stage/run.py /private/tmp/nearpane-independent-01 --scope all --iterations 3
```

[专项验收说明](scripts/acceptance/independent-stage/README.md)。构建不替换日常安装、不发布安装包；候选构建与正式签名发行分别记录。

## 开发方式

每项新工作从最新 `main` 建立一个短期 `feature/<功能>` 或 `fix/<问题>` 分支；PR 直接指向 main。完成验收后合并，删除功能分支。不得建立永久 develop、每版本分支、按 AI 工具或日期分裂的主线。正式发布使用不可变 Git tag 和 GitHub Release。当前例外和历史回查见[仓库治理与历史索引](docs/repository-history.md)。
