# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。**0.0.9（129）** 使用按钮板选择功能、工作板直接操作，集中完善记事本保存与查找、长列表待办、文件交付、截图和原生窗口交互。音乐板和记事本默认启用；截图板按需下载安装，文件板与待办板内置、默认关闭。

**唯一产品开发主线：`main`。** 本分支保存最新集成产品；正式成品由不可变版本标签确定。产品定义与现行裁决见 [PRODUCT_CONSTITUTION.md](PRODUCT_CONSTITUTION.md) 和[视觉设计权威](design/NEARPANE-VISUAL-AUTHORITY.md)，开发遵守 [AGENTS.md](AGENTS.md)。

**下载与发行状态：** 适用于 Apple 芯片 Mac、macOS 26.0 或更高版本。打开 DMG，将 Nearpane 拖入“应用程序”。实际发布版本、安装包与校验信息以[官网下载](https://nearpane.com/#download)及[发行状态](https://nearpane.com/release-notes.html)为准；既有用户继续使用[签名自动更新通道](https://nearpane.com/updates/nearpane/appcast.xml)。

**0.0.9 的安装与操作：** [发行说明](docs/release/0.0.9/RELEASE-NOTES.md) · [安装与使用](docs/release/0.0.9/INSTALL.md)。按钮板最多保留四个常用入口，其余从“更多”访问；选择入口后呈现一个工作板，再次点击当前入口可收起。截图入口先打开工作板，再由窗口、区域、全屏三个按钮开始截图，图片区保留连续历史。侧栏最小化与原生全屏采用同一个 44 × 82 pt 可见竖条，四边均保持纵向，点击恢复同一侧栏。

**验证范围：** 本轮签名构建已取得记事本查找首键与选区、15 条旧待办、已确认中文的保存与重启、真实网页草稿文件附加等定向通过证据；各项记录保留其实际源码和成品身份。未变更新机制按[自动更新继承说明](docs/verification/stable-0.0.9-native/automatic-update-inheritance.md)继承证据，本轮未重新执行 127 → 129 的完整自动安装周期。成品资格、安装及分发结果由正式发行记录分别说明。历史截图拖出时的 malloc 内存损坏仍未定位，继续保留为开放问题；详见 [ISSUE_CENTER.md](ISSUE_CENTER.md)。Beta Spaces/R4 的未完成项单独推进。

**0.0.7 历史成品：** 正式包冻结于 [454d67e0](https://github.com/haohongfei2001-png/nearpane/commit/454d67e0e26c2c8efcc51f3129ac598c5c95177f)，[0.0.7（127）DMG](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.7/Nearpane-0.0.7-127-arm64.dmg)与[原始发行记录及校验信息](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.7)保持可用。127 的签名、公证、干净安装、资料升级及其 Stable 变更范围已验证；历史标签与成品保留原字节。

**0.0.9（129）正式成品：** [DMG 安装包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.9/Nearpane-0.0.9-129-arm64.dmg) · [GitHub Release 与校验信息](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.9)。成品固定于 `ef3ba8739587fe2cc17217132878a9bd9b20d6f9`，官网、完整 DMG 与生产签名更新源已完成公开读回，原发布校验给出 [GO](docs/releases/0.0.9/release-verification.json)；[公开分发原始收据](docs/releases/0.0.9/public-distribution-129.json)和[线上 GO 读回](docs/releases/0.0.9/website-go-readback-129.json)保留准确字节身份及验证范围，既有历史资产保留原字节。

## 当前产品与独立开发

| 范围 | 当前入口 |
| --- | --- |
| App 图标与 Logo | [品牌权威](design/NEARPANE-BRAND-AUTHORITY.md) · [批准校正图](design/assets/brand-20261205/brand-reference-approved.png) |
| 按钮板、工作板、连续截图与独立文件板 | [双板交互规范](design/DUAL-SURFACE-INTERACTION.md) · [现行设计权威](design/NEARPANE-VISUAL-AUTHORITY.md) · [0.0.9 安装与使用](docs/release/0.0.9/INSTALL.md) |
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
