# Nearpane 规范索引

先确认产品线、目标版本与本次授权。所有者最新明确裁决在其适用范围内优先。跨版本原则由[产品宪章](../../PRODUCT_CONSTITUTION.md)承载，详细规则按下表查找。专项只覆盖明确替代的部分，已发行版本按对应提交追溯。

| 要回答的问题 | 维护位置 |
| --- | --- |
| 没有具体图稿时如何自主设计、选择方案、继承审美和复用代码 | [设计基础](../../design/NEARPANE-DESIGN-FOUNDATION.md)（共同设计方法与样本入口） |
| 如何切板、取景、附加、收音、保留草稿和返回原任务 | [交互与会话](../../design/INTERACTION-SPEC.md) |
| 控件形状、材质、默认板幅、横竖几何与无障碍 | [统一视觉](../../design/NEARPANE-VISUAL-AUTHORITY.md#全产品统一设计) |
| 调宽、四边、多屏、留白、紧凑、最小化与全屏 | [自适应工作台](../../design/ADAPTIVE-WORKBENCH-013.md) |
| 连续正文、换日、待办、保存和恢复 | [连续记事本](../../design/CONTINUOUS-NOTEBOOK.md) |
| 首次使用、设置、模块管理和权限 | [设置](../../design/SETTINGS.md) |
| 品牌原图、图标和导出 | [品牌](../../design/NEARPANE-BRAND-AUTHORITY.md) |
| 怎么开发、并行和收尾 | [开发规范](../../DEVELOPMENT_STANDARD.md)及[验收复用](../../EFFICIENCY_CENTER.md) |
| 怎样判定影响、回归与发行资格 | [审查中心](../../REVIEW_CENTER.md) |
| 还有什么问题、下一步做什么 | [问题中心](../../ISSUE_CENTER.md) |

## 修改规则时

把生效范围和替代关系写在负责该主题的文件中，其他入口只引用。同步检查代码、测试、应用内指引和发行说明，保留旧版所需的判据。未授权改变的行为继续有效。遇到相互矛盾的约束，先查所有者裁决和适用版本，按用户结果解决冲突。

对跨模块或高风险变更，在原问题或 PR 中关联规则、责任组件、回归用例和实测证据。无需另抄一份需求台账。工程状态以 Git 提交、在途 PR、Actions、成品和发行记录为准。

[旧双板设计](../../design/DUAL-SURFACE-INTERACTION.md)、[0.0.13 需求追踪](REQUIREMENT-TRACEABILITY.md)、研究、原型与旧架构记录只供追溯。历史恢复见[仓库索引](../repository-history.md)。
