# Nearpane 开发入口

## 当前规则

- 产品行为按最新所有者裁决和[产品宪章](PRODUCT_CONSTITUTION.md)执行。开发前阅读[自适应工作台规范](design/ADAPTIVE-WORKBENCH-013.md)，0.0.19 增补优先于旧单槽相机、文件板和音乐规则。[历次裁决原文](https://github.com/haohongfei2001-png/nearpane/blob/a47a8ac66d42d3daa91dc54a1f43279b77a2e339/AGENTS.md)仅供追溯。
- 侧栏无主窗口入口，菜单栏保留打开与设置。同一意图只有一个直接入口。截图托盘首屏最多四项，四边均纵向滚动，收起不删除或重排历史。进入截图时三枚全尺寸键接管按钮板，× 替换当前图标。取消、使用已有截图、切换功能退出活动截图。
- 三、四键同宽同字号。外缘贴合系统可用边界，普通窗口统一留白，不覆盖手动尺寸。连续记事本侧栏只编辑正文，日期与搜索在主窗口，待办独立。文件板及仓库退出正式构建，保留源码与资料。音乐仅播放且无手动板时自动显示，不占按钮。
- 涉及对应模块时补读[视觉](design/NEARPANE-VISUAL-AUTHORITY.md)、[双板](design/DUAL-SURFACE-INTERACTION.md)、[记事本](design/CONTINUOUS-NOTEBOOK.md)、[品牌](design/NEARPANE-BRAND-AUTHORITY.md)规范。

## 开发与验收

- 首次进入阅读[开发规范](DEVELOPMENT_STANDARD.md)与[问题中心](ISSUE_CENTER.md)当前版本。续做只补读变动与相关条目，复用已读规则。问题只记在问题中心。
- 用 `scripts/dev doctor` 查本地状态，另核对 GitHub 远端、提交继承、PR、Actions 和并行任务。独立工作区开发，共享文件约定单一修改方。小步提交并推送，禁止强推、重写他人提交或覆盖在途工作。
- 云端优先。只在必要且云端无法等价验证时使用授权的 Mac。修复根因，避免重复检查、固定等待、无必要状态和确认。保护权限、目标、资料与恢复路径。
- 同一轮多专项合并执行，如 `scripts/dev verify panel visual`。需要排队时加 `--wait`。按开发规范 §10、§12 完成集成回归 `scripts/dev verify all`、CI 与实机验收。用 `scripts/dev report` 看摘要，失败再取相关片段。保留失败，不减断言。交付说明改动、提交、证据等级、缺口和风险。

## 版本边界

- main 是长期集成与正式发行基线。[Stable 0.0.18（139）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.18)保留回退。Beta R4 仅在 PR #16 的 `pro/independent-stage-engine-20261126` 推进。
- 发行、日常安装、官网、下载和更新源按所有者授权操作。更新验证绑定准确源码与成品，签名、公证、Gatekeeper、安装升级、取消与失败恢复、资料保留及重启分别验证。
- 一个主题一个权威。清理前核对引用、验收材料、活动分支和发布依赖，不按文件名删除。不提交临时构建、缓存、个人资料或未经授权的截图。
