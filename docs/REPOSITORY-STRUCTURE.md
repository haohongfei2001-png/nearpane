# Nearpane 仓库结构与清理

从[开发入口](../AGENTS.md)开始，按[规范索引](governance/README.md)定位现行规则，按[仓库首页](../README.md)核对版本。[历史索引](repository-history.md)保留历版依据。历史报告只证明当时的源码、场景和结果。

## 目录边界

- **产品实现：** `Sources/`、`Products/`、`Engine/`、`Resources/`、`Dependencies/`、`services/`。
- **质量保障：** `Tests/`、`scripts/`、`.github/workflows/`。文件可能由 Package.swift、工作流、打包或验收脚本调用；删除前必须做引用检查。
- **设计与架构**　当前产品设计见 `design/`。`architecture/`、`decisions/` 保留方案背景及适用范围，旧提案不自动成为现行需求。
- **产品与历史文档：** `docs/`。发行记录、产品研究、原生验收和历史证据均保留其版本身份。
- **Beta R4 / 原生工程研究：** `engineering/`。其中 `engineering/verification/native-spaces/`、`independent-stage/`、`window-engine/`、`stage-groups/` 保留 PR #16 的研究结论、回放脚本和测试所需的原生输入；在 R4 完成前不得整体删除。
- **官网：** `website/`。它是正式下载、更新信息和产品说明的来源，不能作为一般清理对象。

## 历史验收与恢复

0.0.18 清理前的 [完整目录](https://github.com/haohongfei2001-png/nearpane/tree/537fa8021d05b43d54a07b55303deb6dc5f3d2fb) 固定在主线提交 `537fa8021d05b43d54a07b55303deb6dc5f3d2fb`。早期截图、录屏、运行日志、候选验收包、失败回执和对应校验清单均可按原路径回看。历史清单按当时的完整目录校验。

- [界面与交互验收](https://github.com/haohongfei2001-png/nearpane/tree/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification)
- [空间调度和窗口实验](https://github.com/haohongfei2001-png/nearpane/tree/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/engineering/verification)
- [0.0.2 早期开发记录](https://github.com/haohongfei2001-png/nearpane/tree/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/release/0.0.2/development-evidence)
- [历次问题与验证范围](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md)

在包含历史的仓库中用 `git show 537fa8021d05b43d54a07b55303deb6dc5f3d2fb:原路径` 读取单个文件。重放旧版请基于该提交创建独立工作树。不要把整批旧产物放回当前主线。

## 日常维护

- 构建输出写入 `build/` 或工作流临时目录。保留能够重跑的测试、最小输入和直接支撑判断的记录。新增大体积证据使用有期限的 Actions 产物，持续依赖的数据需要独立保管。
- 回归测试、签名模块、设计原图和正式更新链路仍需的文件随源码保留。移动证据前检查清单、摘要、相对路径与动态路径。
- 清理分支前核对当前提交、集成关系、在用 PR、任务与发布依赖。保留正式标签和回退资产，保护尚未合并的独立成果。
