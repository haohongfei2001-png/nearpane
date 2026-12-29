# Nearpane 开发入口

0.0.24 在 [dev/stable-024](https://github.com/haohongfei2001-png/nearpane/tree/dev/stable-024) 统一集成。请从该分支读取现行规范。

从本轮目标和[现有问题](ISSUE_CENTER.md)开始，先核对 GitHub 目标分支、实际提交、在途 PR 与 CI。续做时只复查变化和缺口。产品意图以所有者最新明确裁决和[产品宪章](PRODUCT_CONSTITUTION.md)为准，按[主题索引](docs/governance/README.md)查相关设计。旧测试、旧版授权和聊天进度不改变现行规则。[历次裁决](https://github.com/haohongfei2001-png/nearpane/blob/a47a8ac66d42d3daa91dc54a1f43279b77a2e339/AGENTS.md)供追溯。

每轮由本轮开发及集成负责人先读[实现中心](IMPLEMENTATION_CENTER.md)，自主统筹现有各中心、根因减法、实际产品实现、真实验收与收敛。保留所有者定义的产品行为、设计和体验预期。发现分歧，保持现状、在[问题中心](ISSUE_CENTER.md)标明“设计分歧”，交付时主动说明。其余常规判断和发现问题由开发者承担。

- **开工**　遵循[开发规范](DEVELOPMENT_STANDARD.md)，使用独立工作区。按[额度控制中心](EFFICIENCY_CENTER.md)检查重叠和已有回执。[开发与测试](IMPLEMENTATION_CENTER.md#开发与测试环境)优先用云端，本机优先后台，必须开窗时尽量用空闲副屏，避开画面中央，不抢焦点。只改本任务范围，推送前重查远端，禁止强推或覆盖在途工作。
- **设计**　24 版及后续版本的开发、修复和集成都沿用[24 版视觉基准与原图](design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计)。涉及界面或交互时，同时读取[审美中心](AESTHETIC_CENTER.md)中相关的判断和案例。遵守[长期设计原则](design/NEARPANE-DESIGN-FOUNDATION.md)和相应专项，自主决定未定细节，用实际界面和操作验证取舍。结合所有者反馈和验收结果，及时[更新可复用的审美判断](AESTHETIC_CENTER.md#怎么维护)。
- **实现**　凡会影响响应、动效、加载或资源占用，先查[性能与体验中心](PERFORMANCE_EXPERIENCE_CENTER.md)的对应任务与预算，改后用连续操作和实测核验。从共同根因修复。保护资料、权限、用户明确关闭的选择及正常退出。改变行为时同时修正对应规范、测试预期和用户指引。已冻结的成品和历史证据保留原样。
- **验收**　每轮由本轮开发者按[审查中心](REVIEW_CENTER.md)主动自审，按[改动范围](DEVELOPMENT_STANDARD.md#日常执行)验证。集成者复核完整差异，发行前全审。缺实测就标待验，不另设审批者。
- **交付**　`main` 是唯一长期主线。正式版本与回退资料见[使用与发行](README.md#使用与发行)。[Beta R4](https://github.com/haohongfei2001-png/nearpane/pull/16) 独立推进。发行、替换日用安装、官网及更新源按相应授权操作。不得提交个人资料、凭据、临时产物或未经授权的截图。
