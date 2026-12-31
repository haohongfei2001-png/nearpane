# Nearpane 额度控制中心

按[改动范围](DEVELOPMENT_STANDARD.md#日常执行)验证。共用应用候选，升级保护并入原场景。保留共享依赖核验、实机差异和[整版验收](REVIEW_CENTER.md#完工标准)。

## 协调

- `scripts/dev doctor --paths 路径…` 只读检查工作区。按分支归组，未识别时默认全部。`--series 024` 可限定范围。PENDING / INCLUDED 只指提交关系，DIRTY 指未提交。TOUCH 列改动，OVERLAP 提示路径交集，需看实际差异。
- 集成或发起云端任务前加 `--ci`，核对最近 50 次 Stable 工作流的提交、分支、场景和在途结果。DUPLICATE? 仅提示，不自动取消。其他工作流按需查 Actions。
- 按需启动 Stable 原生全量回归。`review_base` 指明起点，`check_lyrics` 用同一新候选补测歌词。成功包可用 `candidate_run` 复测拼音、恢复或总览。区分分支、包内提交和工具版本。
- 同工作区构建互斥，同仓库 AppKit 测试互斥。BUSY 时做独立工作或加 `--wait`。其他克隆与真实桌面另协调。工具不一致时可用可信入口 `scripts/dev -C <目标工作区> doctor` 检查旧线。

## 验证与复用

同一根因用一个能暴露旧错的场景覆盖共同路径，按差异补入口、权限或恢复结果。撤去的模式只验证退出、迁移和剩余风险，不保留整套旧流程。功能、外观与[性能](PERFORMANCE_EXPERIENCE_CENTER.md#测量和判定)共用一次操作，按覆盖分别判断。无新增配额、采集、巡检或报表。

复用前核对源码、工具、依赖、成品、场景、输入与环境。局部变化只影响相关结论，换包不拼接候选。

- `scripts/dev report` 核对本工作区最新回执。`report --suite panel visual` 或 `report --filter '原表达式'` 按范围查找，专项可由更大范围覆盖，自定义条件须原文相同。旧成功不抵消后来的失败和跳过。
- REUSE? 需确认等效。RELATED 只提示其他工作区或仅改顶层说明的同输入开发测试，保留原提交与回执路径，退出码 2。只复用对应局部结论，不折算构建或发行通过。
- 按[开发中心](DEVELOPMENT_CENTER.md#开发与测试环境)优先选云端 Mac。[Stable 原生回归](.github/workflows/stable-006-development.yml)包含工作台和设置。只测设置可用[设置专项](.github/workflows/stable-settings.yml)，只看侧栏实物可用[侧栏专项](.github/workflows/experience-v24.yml)的 `scope=gallery`。核对实际执行项。
- 本机通过 `scripts/dev test --filter` 验核心、几何及[已审查的隔离后台场景](scripts/acceptance/desktop_policy.py)，不开放整套前台 UI 测试，`scripts/dev build` 只构建和校验调试包。`scripts/dev verify all` 在本机继续完成后台部分，依赖桌面的原生项目保留待验，返回 PARTIAL（退出码 2）。`--wait` 只等构建锁，`--desktop` 不授予使用当前桌面的权限。
- [被动副屏](scripts/native-acceptance.py)只在已准备好的临时会话显式使用 `launch --secondary-only --session <会话>`，无合适显示条件即停止。原生焦点、跨屏、全屏、真实键鼠和整套 AppKit 在隔离的托管 Mac 验收。沿用现有原生工作流，分别记录实物、授权账号及发行证据。
