# Nearpane 规范索引

## 裁决顺序

最新明确的所有者要求在其适用范围内优先。跨版本边界看[产品宪章](../../PRODUCT_CONSTITUTION.md)，当前产品按下表查对应主题。设计定稿规定画面与操作，不能用示例数据、旧实现或测试推断额外功能。开发规范决定怎样交付，不改写产品意图。

新裁决直接改对应正文，同时清理失效引用和旧预期。标明适用范围，提交记录保留历史。普通细节由开发者按现行规则解决，重大方向未决定时保留原有边界。版本记录不追溯改写已发行产品。更晚的提交时间本身不构成产品裁决。

## 当前入口

| 要解决的问题 | 详细依据 |
|---|---|
| 用户意图、非目标、模块边界和退出 | [产品宪章](../../PRODUCT_CONSTITUTION.md) |
| 侧栏、截图、音乐、dot 和跨状态行为 | [交互规范](../../design/INTERACTION-SPEC.md) |
| 020 定稿页码、图形、命中、四边与避让几何 | [视觉规范](../../design/NEARPANE-VISUAL-AUTHORITY.md) |
| 工作区、模块、菜单、同窗设置 | [主窗口与设置](../../design/SETTINGS.md) |
| 连续记录、日期、持久化和兼容 | [记事本与待办数据](../../design/CONTINUOUS-NOTEBOOK.md) |
| 品牌资产与适配 | [品牌规范](../../design/NEARPANE-BRAND-AUTHORITY.md) |
| 协作、验证、交付 | [开发规范](../../DEVELOPMENT_STANDARD.md) · [审查中心](../../REVIEW_CENTER.md) · [额度控制中心](../../EFFICIENCY_CENTER.md) |
| 分支实现、已集成、实测与待办 | [问题中心](../../ISSUE_CENTER.md) |

## 历史与独立产品线

[重构前完整快照](https://github.com/haohongfei2001-png/nearpane/tree/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1)保存原始措辞、示例、授权及其版本范围。[原宪章](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/PRODUCT_CONSTITUTION.md)、[原交互](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/design/INTERACTION-SPEC.md)、[原视觉](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/design/NEARPANE-VISUAL-AUTHORITY.md)、[原开发规范](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/DEVELOPMENT_STANDARD.md)仅供追溯。发行依据查对应标签，[历史追踪表](REQUIREMENT-TRACEABILITY.md)只说明 0.0.13。[历史索引](../repository-history.md)保留旧研究和方案入口。

Beta R4 的主动工作组能力仍按 [PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 和[工作组专项裁决](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/PRODUCT_CONSTITUTION.md#L104-L130)独立推进。保留原生台前调度与自有工作组互斥、真实窗口平铺、组内相对几何、手动比例、最近焦点、可访问性与退出恢复要求。识别工作组使用真实窗口联合边界，切回不能重套初始模板。副屏只按需显示所属屏幕的工作组，不复制工具。既有[工作组交互](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/design/INTERACTION-SPEC.md)和[缩略图视觉](https://github.com/haohongfei2001-png/nearpane/blob/0c851a7946316d4d597fb8bb1e67bfab4e8c3dd1/design/NEARPANE-VISUAL-AUTHORITY.md)中与独立分支相容的要求继续适用。该范围不扩展到 Stable 普通窗口。
