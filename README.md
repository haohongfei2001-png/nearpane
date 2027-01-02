# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。在主应用旁记事、处理待办、截图、转写、读歌词或使用 Dot。主窗口管理模块、历史与设置。

## 使用与发行

当前正式版为 [0.0.24（151）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.24-b151)，适用于 Apple 芯片 Mac 和 macOS 26 或更高版本。可在应用内检查更新或从[官网](https://nearpane.com/)下载。

本次按已核验的安装、草稿恢复、升级和中断恢复范围分阶段推送，完整产品验收尚未完成。升级前请先备份并保存重要草稿。[安装与升级](docs/release/0.0.24/INSTALL.md) · [验收范围](docs/release/0.0.24/151/UPDATE-RELEASE.json) · [成品与更新源](docs/release/0.0.24/151/PUBLICATION.json) · [上线回读](docs/verification/0.0.24/151/READBACK.json) · [发行源码](https://github.com/haohongfei2001-png/nearpane/commit/4cd22b35b23f231b460cf4ced467a466ce5c5d90)

上一正式版为 [0.0.24（149）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.24)。回退前请先备份资料。

## 开发导航

当前开发统一在 [dev/stable-024](https://github.com/haohongfei2001-png/nearpane/tree/dev/stable-024)，沿用[24 版视觉基准](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)。以下为目标行为。

**24 版已按限定范围发行。** [产品定义](PRODUCT_DEFINITION.md)与[实际进度](ISSUE_CENTER.md)分开查看。内置能力随应用更新。新资料的按钮板依次为记事本、待办、语音、截图。音乐随播放自动显示。Dot 与其他入口在「模块」管理。横向至少四键宽，竖向至少两键高。沿按钮板滑动，或把入口移到状态栏菜单。窗口行为统一在[空间管理](design/INTERACTION-SPEC.md#空间管理)选择。

使用 macOS 台前调度时，侧栏优先避开缩略图。原边连两键高的按钮板都放不下时，侧栏会临时悬浮在缩略图上方。可沿原边拖开，空位恢复后自动避让。

**主窗口**　首次打开进入「模块」，之后回到上次可用页。停用后已有资料在原仓库只读。暂停与演示从 Nearpane 菜单操作。

记事本直接粘贴正文。待办在原位输入并连续提交，清空搜索回到原位置。「导出待办」保留所有已建立任务和完成状态，日期与结构用备份保存。主窗口歌词可跨行拖选复制，无选区时点同步歌词可在支持的播放器中跳到该句。

在备份的独立副本中核对内容，可分别加入缺少的笔记或待办，展开冲突原文可复制。截图仓库按日期浏览网格。选择「复制图片中的文字」在本机识别，再点可取消。

**Dot**　在首行输入或点「粘贴」，确认后点发送，继续在原处提问。原问题留在对话里。右上角省略号提供附件与个人菜单。

**每次开发先读[开发中心](DEVELOPMENT_CENTER.md)**，按[开发入口](AGENTS.md)接续，以[规范索引](docs/governance/README.md)定位负责的中心与专项。

`main` 是长期集成与正式发行基线。独立的 [Beta R4](https://github.com/haohongfei2001-png/nearpane/pull/16) 不进入 Stable 发行范围。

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
| `design/`、`architecture/`、`decisions/` | 现行设计与历史技术决策，适用范围见规范索引 |
| `docs/` | 产品文档、发行记录、研究与验收证据 |
| `engineering/` | 原生窗口引擎、R4 Beta 和底层工程研究/验证 |
| `website/` | Nearpane 官网源码 |

仓库清理原则和历史资料保留边界见 [docs/REPOSITORY-STRUCTURE.md](docs/REPOSITORY-STRUCTURE.md)。

## 构建与测试

本机按[开发与测试环境](DEVELOPMENT_CENTER.md#开发与测试环境)运行后台检查，完整 AppKit 套件在独立托管 Mac 运行。

要求 macOS 26 或更高版本、Apple 芯片 Mac、Swift 工具链和 Python 3。首次全量构建按 [依赖锁](Dependencies/README.md) 获取共享组件。校验缓存后可使用 `NEARPANE_OFFLINE=1`。

```sh
scripts/dev test --filter 'NearpaneCoreTests|WindowGeometryCoreTests'
scripts/build-app.sh debug
scripts/build-app.sh release
scripts/verify-standalone.sh
```

构建产物是候选，不会自动替换日常安装或发布安装包。真实 macOS 行为、签名/公证、干净安装、自动升级和正式发行必须分别按其实际证据记录。

## 知识产权声明 | Intellectual Property Notice

**Copyright © 2026 Hongfei Hao. All Rights Reserved.**

本仓库公开用于作品展示、技术交流与学术研究，未采用开源许可证。公开展示不授予额外的使用权。

作者依法保留对其原创源代码、界面设计、视觉资产、交互设计的具体表达、技术文档及其他原创成果的全部相关权利。

除法律另有规定、GitHub 服务条款允许或已有有效授权外，未经作者事先书面许可，任何个人、团队、组织或企业，无论规模大小、是否营利，均不得：

- 复制、修改、移植、分发或重新包装上述受保护的成果。
- 通过人工或人工智能等方式，对上述成果进行实质性复制或复刻。
- 将上述成果全部或部分整合到其他产品、服务或商业项目中。
- 通过更换品牌、修改外观或重构代码等方式掩盖未经授权的复制和使用。

第三方内容的权利归原权利人所有，适用其各自的许可条款。作者欢迎交流与授权合作，并保留依法追究侵权责任的权利。

*我愿意公开自己的创造，也希望每一位创造者都能尊重他人为原创所付出的时间、思考与劳动。*

<details>
<summary>English · Public repository, no open-source license</summary>

This repository is public for demonstration, technical discussion and academic research. Publication grants no additional rights. Hongfei Hao reserves all rights to his original source code, interface designs, visual assets, creative expression of interactive features, technical documentation and other protected works.

Except as permitted by law, the GitHub Terms of Service or an existing valid license, individuals and organizations of any size, whether commercial or nonprofit, need the author’s prior written permission to copy, modify, port, distribute, repackage or substantially reproduce this work, including with AI tools, or to incorporate any part of it into another product, service or commercial project. Rebranding, visual changes or code refactoring do not excuse unauthorized copying or use.

Third-party materials remain subject to their respective licenses. The author welcomes inquiries about licensing and collaboration and reserves the right to pursue legal remedies for infringement.

</details>
