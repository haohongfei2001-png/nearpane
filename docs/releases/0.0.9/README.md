# Nearpane 0.0.9（129）正式发行记录

**最终结论：GO。** 正式成品固定源码为 `ef3ba8739587fe2cc17217132878a9bd9b20d6f9`，可执行文件 SHA-256 为 `936d65b37c7966d72c776308822a8351d2de3cbe1ac0ea28a30251bbea0090f6`。PR #64 合并提交及后续官网／证据提交不重建或重新标记成品字节。

[正式 Release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.9) · [DMG 安装包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.9/Nearpane-0.0.9-129-arm64.dmg) · [完整最终证据包](https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.9/qualification-final.zip)

| 阶段 | 原始记录与实际结果 |
| --- | --- |
| 源码与原生 CI | [f953 完整检查](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/stable-0.0.9-native/ci-f953bc2/README.md)：1575 tests／247 suites passed，6 项明确 opt-in skipped；当前轮 Stage Manager A/B 为 NOT_RUN。 |
| 合并后集成 | [main b642 的自动原生工作流](https://github.com/haohongfei2001-png/nearpane/actions/runs/48292466034)整体 success，保留与前述发行源码 CI 的不同执行身份。 |
| 最终签名与安装 | [签名、公证原件](package-verification.json)与 [129 干净安装](clean-install-129.json)：固定最终 DMG 标准首次打开、两次正常退出及新进程恢复。 |
| 发布前资格 | [release-readiness.json](release-readiness.json)：READY_FOR_PUBLIC_READBACK；18 PASS，网站项 NOT_RUN。原件保留。 |
| 公开分发 | [public-distribution-129.json](public-distribution-129.json)：完整 DMG、此前精确 Host ZIP、模块和生产签名 feed 公开字节通过。七份网站响应对应 b642 的首次部署。 |
| 最终发行校验 | [原 gate 执行状态](final-gate-state.json)与 [release-verification.json](release-verification.json)：原脚本未变，19 项证据完整后返回 GO。 |
| 官网最终状态 | [website-go-readback-129.json](website-go-readback-129.json)：6bebde2e 部署成功后，从 canonical URL 读回 GO manifest 与原签名 feed，并核对三个公开最终收据。 |
| 网站回归 | [四视口与 HOLD 原件](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/stable-0.0.9-native/website-6bebde2e/README.md)：修正历史版本枚举后，原浏览器工作流完成全部检查；旧失败保留。 |
| 证据包公开读回 | [qualification-archive-readback-129.json](qualification-archive-readback-129.json)：109 文件、155 处验收证据引用全部 SHA 匹配；原七项发布资产身份不变。 |

完整证据包 303,686 bytes，SHA-256 `a5cc3cde704447635467b8b7e639ffa3ccd0eef297095cac093c215ed0794e4e`。其中 `acceptance.json` 是发布前原件，`acceptance-final.json` 是最终 gate 输入；两者并存。`release-verification.json` 是原 gate 的 GO 输出，`website-go-readback-129.json` 是后续线上 GO 状态观察，未改写先前的 READY 快照。证据文件按验收 JSON 中的相对路径完整收录。

## 保留的边界

这是按变化验证的增量资格，各原生／真实使用结果保留其实际源码和包身份，未把早期 c909/aaf 执行重新命名为 ef3ba 实测。新的完整 127→129 自动安装周期仍为 **NOT_RUN**，未声称物理触控板手感、所有多屏组合或整机长期能耗已重新验证。

问题中心共 66 个 NP 编号：61 项在各条证据范围内已验收；历史 `NP-TRAY-DRAG-CRASH-001` 的首次 allocator 内存破坏仍 **OPEN**；另有常设工程规则、所有者允许暂缓的反馈身份迁移及两个 Beta 专项。GO 不等于所有历史问题清零。详细当前状态以根目录 [ISSUE_CENTER.md](../../../ISSUE_CENTER.md) 为准。

`acceptance-plan.json` 保留 c909 的历史规划快照，以 `supersededBy` 指向本次最终 GO；不把旧失败、未运行结果或草稿检查改成后来已经通过。
