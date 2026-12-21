# Nearpane 内嵌工具

截图托盘和语音模块随 Nearpane 一起构建。在设置的版本信息中可以看到两个内嵌引擎的上游版本、构建号、渠道和源码提交。构建、设置和验收共用 [domains.lock.json](domains.lock.json)。安装独立应用不会改变 Nearpane 已打包的引擎。

| 工具 | 本次接入 | 在 Nearpane 中的行为 |
| --- | --- | --- |
| Riftlet | [1.0.12（69）正式源码](https://github.com/haohongfei2001-png/Riftlet/tree/51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f) · [正式发行](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12) | 复用已发行的 Chrome / Edge × ChatGPT 附加核心；点击移入最近 20 张截图、历史再次点击、完整仓库恢复和原文件拖拽。Nearpane 集成与最终发行包仍须分别完成真实验收。 |
| Saytile | [0.20（533）内测源码](https://github.com/haohongfei2001-png/saytile/tree/7c0df4728b113c17297a0cded20472de4ffc3337) · [上游 PR #49](https://github.com/haohongfei2001-png/saytile/pull/49) | 收音、识别、文字修订和手动插入使用同一提交。重开资料时先核对本地音频日志，恢复已落盘的录音帧。Nearpane 默认使用 Apple 本机识别，麦克风由用户启动，资料和凭据各归当前 Nearpane 配置。 |

2026-11-29 重新核对 Riftlet 正式 Release 与 tag，锁定当日 09:07:38 UTC 发布的 1.0.12（69），不采用未正式发布的 1.1.0（68）QA 候选。103 份选定上游文件与 1.0.11 逐字节相同，8 份浏览器资源和现有适配摘要全部保留。1.0.12 的三处独立应用 UI 变更，对应 Nearpane 已有的固定槽位、实际选中模式取消盖片、连续会话及历史入口保护；不引入独立产品窗口。源码、正式资产与上游验收范围见 [1.0.12 核对收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)。Saytile 上述记录属于保留的开发集成，不在 Nearpane 0.0.0 可下载或运行目录。包内 `source.json` 分别记录编译来源 `upstreamBuild` 和最近正式发布 `latestStableRelease`，后者为 `null` 表示核对时没有正式发布。[Riftlet 正式版](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12) · [Saytile Releases](https://github.com/haohongfei2001-png/saytile/releases)

独立 Saytile 的 iCloud、iPhone 与记住待命涉及独立账户、权限或启动策略。Nearpane 的上游版本号说明编译进包的组件；端到端验收范围见[工具验证收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/engineering/verification/embedded-tools/5.22-90/verification.json)。

## 构建与核对

`bash scripts/test.sh` 和 `bash scripts/build-app.sh debug` 从固定 GitHub 提交取用领域文件。首次取源需要网络，缓存完整后可使用 `NEARPANE_OFFLINE=1`。基础 Host 可用 `NEARPANE_FOUNDATION_ONLY=1` 在空的领域缓存中构建。

锁文件记录来源仓库、完整提交、逐文件 SHA-256、资源范围、原始声明和上游构建信息。解析器核对提交归档和文件类型，重新验证命中的缓存，并原子写入新缓存。打包逐个核对上游资源的相对路径和实际字节。成品的 `Contents/Resources/Upstream/{saytile,riftlet}/source.json` 保存同一来源收据和适配补丁的指纹。

Nearpane 保留经过摘要校验的宿主适配。[语音收音补丁](saytile-capture-readiness.patch) 供开发模块使用。Riftlet 的 `resourceRouting` 补丁只把当前脚本、历史观察脚本和历史指纹的资源查找移入已验证的官方模块目录；当前附加、目标冻结、逐张队列、回执算法直接复用上游。提供了模块目录但资源缺失时不回退到宿主或开发缓存。旧 `riftlet-draft-witness.patch` 及隔离草稿包装只保留历史测试用途，不参与 0.0.0 的普通用户附加。SwiftPM 编译派生副本，缓存中的 103 个上游原件可单独复核。


## Riftlet 内建截图的宿主适配

`filteredCapture` 在保持上游 `51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f` 与 103 份原始文件不变的前提下，给当前捕获模块增加可停止的 ScreenCaptureKit 单帧后端。两个逐文件补丁调整原 Controller 和受保护的输出写入；`riftlet-filtered-capture.swift` 是新增后端。解析器逐一核对新增源码、补丁和生成结果的 SHA-256，构建独立的 `capture-<上游键>-<适配摘要>` 编译目录；未改变的文件继续指向已核验原件。SwiftPM 不会改写领域缓存，也不再编译旧的未适配 Controller。

区域／全屏按所选完整矩形捕获并排除当前 Nearpane 进程，使原有取消盖片在等待中保持可点击。窗口截图沿用上游 `screencapture -l`。停止、超时、流排空、文件承认与取消清理的细则，以及真实验收边界，见 [Riftlet 捕获模块](../docs/modules/riftlet-capture.md)。测试覆盖源码与生命周期，不代替实际截图；混合 1x／2x 显示器尚未实测。

这部分 Swift 代码静态编入 Host，不在 Riftlet 纯资源 ZIP 内。Host 成品另存 `Contents/Resources/Upstream/riftlet-capture/source.json` 并严格核对。此次更新正式上游提交与版本会改变模块内 `Upstream/riftlet/source.json` 的来源元数据，即使浏览器资源字节没有变化，也必须发布新的 `nearpane-modules-0.0.0-101` 资源与 Nearpane 0.0.0 build 101；既有 build 100 资源、签名和校验和保持历史原件，不覆盖同 URL。捕获修复需要新的 Host 构建，不能仅靠下载资源包获得。

## 更新流程

1. 核对上游发布、最新产品 PR 和实际产品源码。分别记录产品版本、构建号、渠道以及经过验证的完整提交。如果 PR 尾部只更新证据，比较所选产品提交与 PR HEAD 的源码和资源。
2. 对每个变更的领域运行 `python3 scripts/prepare-domains.py --propose <riftlet或saytile> <40位提交> <新的候选锁文件>`。对照 Git blob 审查源文件、资源、许可证、资料格式和宿主适配。更新锁文件的 `upstreamBuild` 和适配摘要。
3. 运行 `python3 -B scripts/test-dependencies.py`、`bash scripts/test.sh` 和 `bash scripts/build-app.sh debug`。核对旧资料重开、语音与截图主入口及包内来源，在同一 PR 保存验证收据。
4. 截图使用 `python3 -B scripts/acceptance/run-local-adapter.py --product --browser chrome` 或 `--browser edge` 做隔离页面验收。登录服务、系统 Apple Events 和物理麦克风分别记录实测结果。回退时一并还原源码、锁和桥接补丁，对新格式资料使用先前保存的独立配置或副本。

Saytile 和 Riftlet 的原始第三方声明随包保留。可选识别模型仅包含清单，模型权重仍由其单独的分发与许可条件约束。
