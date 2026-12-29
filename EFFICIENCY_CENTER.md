# Nearpane 额度控制中心

按[改动范围](DEVELOPMENT_STANDARD.md#日常执行)验证。用共同组件的自动回归覆盖同类用法，实机补系统交互、真实屏幕等差异。整版按[审查中心](REVIEW_CENTER.md#完工标准)核对同一候选。

## 协调

- `scripts/dev doctor --paths 路径…` 只读检查工作区。按分支归组，未识别时默认全部。`--series 024` 可限定范围。PENDING / INCLUDED 只指提交关系，DIRTY 指未提交。TOUCH 列改动，OVERLAP 提示路径交集，需看实际差异。
- 集成或发起云端任务前加 `--ci`，核对最近 50 次 Stable 工作流的提交、分支、场景和在途结果。DUPLICATE? 仅提示，不自动取消。其他工作流按需查 Actions。
- 按需启动 Stable 原生全量回归。`review_base` 指明起点，`check_lyrics` 用同一新候选补测歌词。成功包可用 `candidate_run` 复测拼音、恢复或总览。区分分支、包内提交和工具版本。
- 同工作区构建互斥，同仓库 AppKit 测试互斥。BUSY 时做独立工作或加 `--wait`。其他克隆与真实桌面另协调。工具不一致时可用可信入口 `scripts/dev -C <目标工作区> doctor` 检查旧线。

## 验证与复用

同一操作共用功能、视觉、时延和资源证据，分别判定。优先从已有轨迹复算[分位数与长期趋势](PERFORMANCE_EXPERIENCE_CENTER.md#测量和判定)，样本不足只补受影响项。一次能稳定检出整类故障的回归可替代重复例子，保留独立风险与真实场景。不把压力测试变成逐版手工任务、不加常驻采集、定时巡检、报表或审批。

复用前核对源码、工具、依赖、成品、场景、输入与环境。局部变化只影响相关结论，换包按新身份验收，不拼接候选。

- `scripts/dev report` 核对本工作区最新回执。`report --suite panel visual` 或 `report --filter '原表达式'` 按范围查找，专项可由更大范围覆盖，自定义条件须原文相同。旧成功不抵消后来的失败和跳过。
- REUSE? 需确认等效。RELATED 只提示其他工作区或仅改顶层说明的同输入开发测试，保留原提交与回执路径，退出码 2。只复用对应局部结论，不折算构建或发行通过。
- 按[实现中心](IMPLEMENTATION_CENTER.md#开发与测试环境)优先选云端 Mac。[Stable 原生回归](.github/workflows/stable-006-development.yml)包含工作台和设置。只测设置可用[设置专项](.github/workflows/stable-settings.yml)，只看侧栏实物可用[侧栏专项](.github/workflows/experience-v24.yml)的 `scope=gallery`。核对实际执行项。
- `scripts/dev verify panel visual` 合并相关专项，另有 `screenshot`、`music`、`dot`。`test --filter 'BoardDragGestureTests'` 定向测试，`build` 仅构建并校验调试包，`verify all` 执行策略、全量原生和调试包检查。
- 确需整套本机验收时，在授权且空闲的 Mac 上从干净提交运行 `scripts/dev verify all --desktop --wait`，串行验证隔离工作台、设置和桌面场景。可能居中开窗或激活应用，`--wait` 只等 AppKit 锁，不判断用户空闲，也不自动选副屏。只在当前会话从最近一次同源码、工具、环境与包的完整步骤接续，失败项单独重做，保留跳过和失败。换机、换屏或条件变化需重新验证时先运行普通 `verify all`。原速体验、真实账号和发行资格另核。
