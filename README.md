# Nearpane

Nearpane 是 macOS 桌面伴随式工作台。侧栏提供截图、音乐、连续记事本、待办、语音板、空间管理和可选的 dot 入口。主窗口管理模块、历史和设置。

## 使用与发行

当前正式版为 [0.0.23（147）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.23)，适用于 Apple 芯片 Mac 和 macOS 26 或更高版本。可在应用内检查更新或从[官网](https://nearpane.com/)下载。

本次按已核验的安装和升级范围分阶段推送，完整产品验收尚未完成。[安装与升级](docs/release/0.0.23/INSTALL.md) · [验收范围](docs/release/0.0.23/UPDATE-RELEASE.json) · [成品与更新源](docs/release/0.0.23/PUBLICATION.json) · [上线回读](docs/verification/0.0.23/READBACK.json) · [发行源码](https://github.com/haohongfei2001-png/nearpane/commit/f4367346a46922f7f3a110ff86d48797f13732e1)

上一正式版为 [0.0.22（145）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.22)。回退前请先备份资料。

## 开发导航

当前开发统一在 [dev/stable-024](https://github.com/haohongfei2001-png/nearpane/tree/dev/stable-024)。24 版起沿用[统一视觉规范与基准图](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)。以下操作适用于开发版。

**按钮板**　新资料从记事本、待办、语音、截图开始，音乐跟随播放自动显示。横向至少四键宽，竖向至少两键高。沿按钮板滑动可查看其余功能。在主窗口「模块」把入口移到状态栏菜单，点菜单中的功能即可切换侧栏内容。Dot 入口在「通用」管理。升级保留原来的选择。

使用 macOS 台前调度时，侧栏优先避开缩略图。原边连两键高的按钮板都放不下时，侧栏会临时悬浮在缩略图上方。可沿原边拖开，空位恢复后自动避让。

**0.0.23 仓库操作**　在记事本仓库的正文里右键选择「插入文本文件…」，选一个不超过 2 MB 的 UTF-8 纯文本文件。文字会插在光标处或选区末尾，可一次撤销。待办仓库的「导出待办」会保存全部已建立的待办，包含已完成项。完整日期和结构仍通过备份保存。

清除待办搜索可回到搜索前读到的位置。主窗口歌词可跨行拖选复制。未选中文字时，单击带时间的歌词可在支持定位的播放器中跳到该句。

在已有备份的独立副本中核对取回的记录，可单独加入缺少的笔记或待办。展开「查看冲突原文」可选择复制，不会覆盖现在的内容。截图仓库打开一张原图后可选择「复制图片中的文字」，再次点按可取消。识别只在本机进行。

**dot**　打开 dot 后，在顶行输入或点「粘贴」，确认内容后点发送。网页显示新消息后，首行变成题目。读完回复，点题目或「再问」继续输入。点右上角的省略号可使用附件和个人菜单。

- 从 [AGENTS.md](AGENTS.md) 进入，查看[当前问题](ISSUE_CENTER.md)、[产品宪章](PRODUCT_CONSTITUTION.md)及[规范索引](docs/governance/README.md)。
- [开发规范](DEVELOPMENT_STANDARD.md)负责协作与版本交接，[额度控制中心](EFFICIENCY_CENTER.md)避免重复工作；[设计基础](design/NEARPANE-DESIGN-FOUNDATION.md)和专项保留长期约束，[审美中心](AESTHETIC_CENTER.md)沉淀可演进的判断与实践，[审查中心](REVIEW_CENTER.md)负责质量和发行判断。
- `main` 是长期集成与正式发行基线。独立的 [Beta R4](https://github.com/haohongfei2001-png/nearpane/pull/16) 不进入 Stable 发行范围。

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

要求 macOS 26 或更高版本、Apple 芯片 Mac、Swift 工具链和 Python 3。首次全量构建按 [依赖锁](Dependencies/README.md) 获取共享组件。校验缓存后可使用 `NEARPANE_OFFLINE=1`。

```sh
scripts/test.sh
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
