# Nearpane

Nearpane 是可自由组合的 macOS 桌面伴随式工作台：在同一应用中使用语音、截图、歌词、空间调度及其他工具。官网：[nearpane.com](https://nearpane.com)。

**唯一产品开发主线：`main`。** 本分支保存最新集成产品；不是对正式发行资格的承诺。产品规格只以 [PRODUCT_CONSTITUTION.md](PRODUCT_CONSTITUTION.md) 为准，开发遵守 [AGENTS.md](AGENTS.md)。

**0.0.0（101）首次公开发行：HOLD。** 唯一当前候选为自动更新宿主 `51e81b8`：默认每天自动检查、后台下载、正常退出时安装。Developer ID 签名、公证、附票、Gatekeeper、真实自动升级、最终同包干净安装 CI 及本机安装/重启已通过；真实封面与本地导入正确歌词短段、既有 Music 自动化权限撤销后恢复、Riftlet 公开原包下载与安装已有限定通过证据；两张连续受控产品截图已成功收录并排除 Nearpane，一次真实执行中取消也已完成；唯一剩余本机业务为同机真实浏览器草稿用两张不同内容的无隐私自有图片点按追加、确认双附件、不发送及基本拖拽，正式 App/DMG 下载尚未开放。LRCLIB 10481852 的历史自动歌词来源 FAIL 保留。音乐与 Riftlet 的 101 模块资源已公开并保持原字节。当前源码、成品哈希、准确证据范围及有限剩余操作见 [0.0.0 发行专项](docs/releases/0.0.0/README.md)。

## 当前开发与验收

| 范围 | 当前入口 |
| --- | --- |
| 侧栏视觉 V2.2 与原位工具板 | [当前设计权威](design/NEARPANE-VISUAL-AUTHORITY.md) · [工作组缩略图与动态布局验收](docs/verification/sidebar-v22/README.md) · [原位板与随手记验收](docs/verification/inline-boards/README.md) |
| 统一主窗口、模块、仓库、设置与动态侧栏 | [设计](docs/design/2026-11-28-unified-workbench.md) · [设置](docs/design/2026-11-28-settings-convergence.md) · [原生 UI 验收](docs/verification/unified-workbench/8c884573/README.md) |
| Spaces 独立真实窗口调度 | [PR #16（Spaces 引擎专项）](https://github.com/haohongfei2001-png/nearpane/pull/16) · [现行技术路线](engineering/research/NEARPANE-INDEPENDENT-STAGE-DECISION.md) · [工程证据](engineering/verification/independent-stage/README.md) |
| 随手记：统一便签与待办 | [设计与交互](design/QUICK-NOTES.md) · [当前原生截图与验收](docs/verification/inline-boards/README.md) · [首版数据迁移证据](docs/verification/quick-notes/README.md)；[PR #26](https://github.com/haohongfei2001-png/nearpane/pull/26) 将模块恢复为侧栏内直接使用的板，待办由清单按钮初始收起、原位向下展开，移除放大随手记和整个模块预览。 |
| 全屏临时工具工作台 | [设计与实现范围](docs/design/2026-11-28-fullscreen-workspace.md) |
| 既有 LyricTile 独立发行 | [已发布 build 49](https://github.com/haohongfei2001-png/nearpane/releases/tag/lyrictile-v1.0.0-build49)；原更新通道仅为兼容保留，不是产品主线 |

当前 V2.2 以调度工作组为缩略图单位：常见单窗工作区或同组双窗平分，手动比例、位置和层级忠实保留。共享中性材质、共同厚度与成熟语音／歌词结构继续沿用；Space 保持正常尺寸。

最新设计的空间分配优先级为：正在使用的语音板 → 有截图或文件的托盘 → 正在使用的其他功能 → Spaces 空间缩略图 → 暂未使用的语音板与功能。使用中的语音板不因空间不足收起。空间不足时的“缩小”仅指展开／收起状态和可见内容单元数量的变化（例如托盘两行收为一行），绝不是缩放界面；按钮、图标、文字、操作命中区和单个内容单元的正常尺寸不变。规范已更新，布局实现与验收尚待同步，既有 V2.2 图像只证明原受测版本。

正文、任务和语音修订在所属板内完成；空间不足时原位滚动，不打开第二层模块界面。完整测试、实际工作组图像与动态恢复见[V2.2 验收记录](docs/verification/sidebar-v22/README.md)；随手记输入与恢复另见[原位板验收](docs/verification/inline-boards/README.md)。真实播放器、连续 Spaces 调度、多显示器普通窗口避让、原生全屏进出、模块按需下载安装及发行链继续按各专项证据判断；候选构建不是正式发行。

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
