# Nearpane 额度控制中心

按[改动范围](DEVELOPMENT_STANDARD.md#日常执行)复用已有验证。日常优先用共同组件的自动回归覆盖同类用法。实机补足系统交互、真实屏幕等无法等价替代的部分。整版仍按[审查中心](REVIEW_CENTER.md#完工标准)核对同一候选。

## 协调

- `scripts/dev doctor --paths 路径…` 只读检查关联工作区。已识别系列按分支归组，其他命名默认显示全部，可加 `--series 024` 限定范围。PENDING / INCLUDED 只指提交关系，DIRTY 指未提交内容。TOUCH 列改动，OVERLAP 提示与当前或计划路径相交，需看实际差异。
- 集成或发起云端任务前加 `--ci` 查看最近 50 次 Stable 工作流的在途和当前提交结果。核对提交、分支与场景后复用。DUPLICATE? 仅提示，不自动取消。其他工作流按需查 Actions。
- Stable 原生全量回归按需启动。可用 `review_base` 指明任务起点，`check_lyrics` 用同一新候选补测歌词。已有成功包可指定 `candidate_run` 复测拼音、恢复或总览。核对分支、包内提交和工具版本，不能用新工具的提交冒充原包源码。
- 同一工作区构建互斥，同仓库 AppKit 测试互斥。BUSY 时做独立工作或加 `--wait`。其他克隆及真实桌面另行协调。工具不一致时可用可信入口 `scripts/dev -C <目标工作区> doctor` 检查旧线。

## 验证与复用

同一批操作可以同时回答功能、视觉、时延和资源问题，共用原始证据，按实际覆盖分别判断。复用前确认源码、工具、依赖、成品、场景、输入与环境等效。变化只使相关结论失效。换包仍按新身份验收，不能拼接不同候选。按需使用既有探针，不新增常驻采集、定时巡检、报表或重复审批。

- `scripts/dev report` 核对本工作区最新回执。`report --suite panel visual` 或 `report --filter '原表达式'` 按范围查找，专项可由更大范围覆盖，自定义条件须原文相同。旧成功不抵消后来的失败和跳过。
- REUSE? 仍需确认环境、场景与关联成品。RELATED 仅提示其他工作区或只改顶层说明的同输入开发测试，保留原提交与回执路径，退出码 2。可据此复查已验证的局部行为，不折算为当前构建或发行通过。
- 按[实现中心](IMPLEMENTATION_CENTER.md#开发与测试环境)优先选云端 Mac。[Stable 原生回归](.github/workflows/stable-006-development.yml)包含工作台和设置。只测设置可用[设置专项](.github/workflows/stable-settings.yml)，只看侧栏实物可用[侧栏专项](.github/workflows/experience-v24.yml)的 `scope=gallery`。核对实际执行项。
- `scripts/dev verify panel visual` 合并相关专项，另有 `screenshot`、`music`、`dot`。`test --filter 'BoardDragGestureTests'` 定向测试，`build` 仅构建并校验调试包，`verify all` 执行策略、全量原生和调试包检查。
- 只有确需本机整套桌面验收时，才在已授权且空闲的 Mac 上从干净提交运行 `scripts/dev verify all --desktop --wait`，串行验证隔离工作台、设置和桌面场景。此命令可能居中开窗或激活应用，`--wait` 只等 AppKit 锁，不判断用户空闲，也不自动选副屏。只在当前会话从最近一次同源码、工具、环境与包的完整步骤接续，失败项单独重做，保留跳过和失败。换机、换屏或条件变化需重新验证时先运行普通 `verify all`。原速体验、真实账号和发行资格另核。
