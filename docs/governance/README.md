# Nearpane 规范索引

先确认产品线、版本与授权。24 版 Stable 以[产品宪章](../../PRODUCT_CONSTITUTION.md)的职责与退役边界为准。最新明确裁决在批准范围内优先，冻结成品按原提交追溯。

| 要回答的问题 | 维护位置 |
| --- | --- |
| 每次开发先读什么，AI 如何统筹各中心、审视全产品的简化与统一 | [开发中心](../../DEVELOPMENT_CENTER.md) |
| 哪些设计理念和裁决长期稳定 | [设计基础](../../design/NEARPANE-DESIGN-FOUNDATION.md)及下列专项规则 |
| 如何自主探索、精修、学习优秀案例和复用成熟实现 | [审美中心](../../AESTHETIC_CENTER.md)（会随实践进化，不是新的硬性设计规范） |
| 工作恢复、编辑与交付、原图、Dot、语音、音乐与分屏 | [交互与会话](../../design/INTERACTION-SPEC.md) |
| 24 版及后续版本的设计基准、控件形状、材质、默认板幅、横竖几何与无障碍 | [统一视觉与基准图](../../design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计) |
| 每屏每边的位置、尺寸、临时避让与全屏 | [自适应工作台](../../design/ADAPTIVE-WORKBENCH-013.md) |
| 连续正文、换日、待办输入与撤销、保存与恢复 | [连续记事本](../../design/CONTINUOUS-NOTEBOOK.md) |
| 模块、原仓库只读、菜单、首用、设置、权限、反馈与迁移 | [设置](../../design/SETTINGS.md) |
| 独立 Beta R4 工作组、缩略图与窗口归还 | [空间调度专项](../../engineering/research/NEARPANE-INDEPENDENT-STAGE-DECISION.md) |
| 品牌原图、图标和导出 | [品牌](../../design/NEARPANE-BRAND-AUTHORITY.md) |
| 如何共享实现、隔离故障、并行和收尾 | [开发规范](../../DEVELOPMENT_STANDARD.md) |
| 如何避免重复工作、争用资源与重复跑验收 | [额度控制中心](../../EFFICIENCY_CENTER.md) |
| 怎样实测响应、加载、切换、连续动效、操作质感与空闲成本 | [性能与体验中心](../../PERFORMANCE_EXPERIENCE_CENTER.md) |
| 怎样判定影响、回归与发行资格 | [审查中心](../../REVIEW_CENTER.md) |
| 还有什么问题、下一步做什么 | [问题中心](../../ISSUE_CENTER.md) |

上表给出各项判断的唯一维护位置。审美经验不直接成为发行条件。

## 修改规则时

AI 依[开发中心](../../DEVELOPMENT_CENTER.md#唯一的执行统筹)直接修订受影响的原条款与引用，保留其余裁决。只改定义时区分目标与已交付行为。实装时同步产品、测试、指引和发行说明。沿用原问题或 PR 关联组件、回归与证据，按 Git、在途 PR、Actions、成品和发行记录核实进展。

[旧双板设计](../../design/DUAL-SURFACE-INTERACTION.md)、[0.0.13 需求追踪](REQUIREMENT-TRACEABILITY.md)、研究、原型与旧架构记录只供追溯。历史恢复见[仓库索引](../repository-history.md)。
