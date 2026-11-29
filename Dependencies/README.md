# Nearpane 内嵌工具

截图托盘和语音模块随 Nearpane 一起构建。在设置的版本信息中可以看到两个内嵌引擎的上游版本、构建号、渠道和源码提交。构建、设置和验收共用 [domains.lock.json](domains.lock.json)。安装独立应用不会改变 Nearpane 已打包的引擎。

| 工具 | 本次接入 | 在 Nearpane 中的行为 |
| --- | --- | --- |
| Riftlet | [1.0.11（67）正式源码](https://github.com/haohongfei2001-png/Riftlet/tree/2598c0004d1f897880951e6c8a38c7503eb61948) · [正式发行](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.11) | 复用已发行的 Chrome / Edge × ChatGPT 附加核心；点击移入最近 20 张截图、历史再次点击、完整仓库恢复和原文件拖拽。Nearpane 集成与最终发行包仍须分别完成真实验收。 |
| Saytile | [0.20（533）内测源码](https://github.com/haohongfei2001-png/saytile/tree/7c0df4728b113c17297a0cded20472de4ffc3337) · [上游 PR #49](https://github.com/haohongfei2001-png/saytile/pull/49) | 收音、识别、文字修订和手动插入使用同一提交。重开资料时先核对本地音频日志，恢复已落盘的录音帧。Nearpane 默认使用 Apple 本机识别，麦克风由用户启动，资料和凭据各归当前 Nearpane 配置。 |

2026-11-29 重新核对 Riftlet 正式 Release 与 tag，锁定 1.0.11（67），不采用未正式发布的 1.1.0（68）QA 候选。Saytile 上述记录属于保留的开发集成，不在 Nearpane 0.0.0 可下载或运行目录。包内 `source.json` 分别记录编译来源 `upstreamBuild` 和最近正式发布 `latestStableRelease`，后者为 `null` 表示核对时没有正式发布。[Riftlet 正式版](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.11) · [Saytile Releases](https://github.com/haohongfei2001-png/saytile/releases)

独立 Saytile 的 iCloud、iPhone 与记住待命涉及独立账户、权限或启动策略。Nearpane 的上游版本号说明编译进包的组件；端到端验收范围见[工具验证收据](../engineering/verification/embedded-tools/5.22-90/verification.json)。

## 构建与核对

`bash scripts/test.sh` 和 `bash scripts/build-app.sh debug` 从固定 GitHub 提交取用领域文件。首次取源需要网络，缓存完整后可使用 `NEARPANE_OFFLINE=1`。基础 Host 可用 `NEARPANE_FOUNDATION_ONLY=1` 在空的领域缓存中构建。

锁文件记录来源仓库、完整提交、逐文件 SHA-256、资源范围、原始声明和上游构建信息。解析器核对提交归档和文件类型，重新验证命中的缓存，并原子写入新缓存。打包逐个核对上游资源的相对路径和实际字节。成品的 `Contents/Resources/Upstream/{saytile,riftlet}/source.json` 保存同一来源收据和适配补丁的指纹。

Nearpane 保留经过摘要校验的宿主适配。[语音收音补丁](saytile-capture-readiness.patch) 供开发模块使用。Riftlet 的 `resourceRouting` 补丁只把当前脚本、历史观察脚本和历史指纹的资源查找移入已验证的官方模块目录；当前附加、目标冻结、逐张队列、回执算法直接复用上游。提供了模块目录但资源缺失时不回退到宿主或开发缓存。旧 `riftlet-draft-witness.patch` 及隔离草稿包装只保留历史测试用途，不参与 0.0.0 的普通用户附加。SwiftPM 编译派生副本，缓存中的 103 个上游原件可单独复核。

## 更新流程

1. 核对上游发布、最新产品 PR 和实际产品源码。分别记录产品版本、构建号、渠道以及经过验证的完整提交。如果 PR 尾部只更新证据，比较所选产品提交与 PR HEAD 的源码和资源。
2. 对每个变更的领域运行 `python3 scripts/prepare-domains.py --propose <riftlet或saytile> <40位提交> <新的候选锁文件>`。对照 Git blob 审查源文件、资源、许可证、资料格式和宿主适配。更新锁文件的 `upstreamBuild` 和适配摘要。
3. 运行 `python3 -B scripts/test-dependencies.py`、`bash scripts/test.sh` 和 `bash scripts/build-app.sh debug`。核对旧资料重开、语音与截图主入口及包内来源，在同一 PR 保存验证收据。
4. 截图使用 `python3 -B scripts/acceptance/run-local-adapter.py --product --browser chrome` 或 `--browser edge` 做隔离页面验收。登录服务、系统 Apple Events 和物理麦克风分别记录实测结果。回退时一并还原源码、锁和桥接补丁，对新格式资料使用先前保存的独立配置或副本。

Saytile 和 Riftlet 的原始第三方声明随包保留。可选识别模型仅包含清单，模型权重仍由其单独的分发与许可条件约束。
