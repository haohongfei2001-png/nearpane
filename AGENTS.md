# Nearpane 开发入口

## 当前规则

- 产品行为按最新所有者裁决和[产品宪章](PRODUCT_CONSTITUTION.md)执行。工作台按[自适应规范](design/ADAPTIVE-WORKBENCH-013.md)的 0.0.19 增补执行，旧单槽相机、文件板和音乐规则已被取代。[历次裁决原文](https://github.com/haohongfei2001-png/nearpane/blob/a47a8ac66d42d3daa91dc54a1f43279b77a2e339/AGENTS.md)仅供追溯。
- 侧栏无主窗口入口，菜单栏保留打开与设置。同一意图只有一个直接入口。截图托盘首屏最多四项，四边均纵向滚动，收起不删除或重排历史。进入截图时三枚全尺寸键接管按钮板，× 替换当前图标。取消、使用已有截图、切换功能退出活动截图。
- 三、四键同宽同字号。外缘贴合系统可用边界，普通窗口统一留白，不覆盖手动尺寸。连续记事本侧栏只编辑正文，日期与搜索在主窗口，待办独立。文件板及仓库退出正式构建，保留源码与资料。音乐仅播放且无手动板时自动显示，不占按钮。
- 涉及对应模块时补读[视觉](design/NEARPANE-VISUAL-AUTHORITY.md)、[跨模块交互](design/INTERACTION-SPEC.md)、[记事本](design/CONTINUOUS-NOTEBOOK.md)、[品牌](design/NEARPANE-BRAND-AUTHORITY.md)规范。

## 开发与验收

- 每轮开发、修复、集成及发行前后主动按[审查中心](REVIEW_CENTER.md)复核，无需提醒。局部看影响范围，候选和发行独立全审。先质疑行为是否必要，再验证实现。确认的问题按根因去重，补入唯一问题中心。候选签收须指定未参与该改动的独立审查者，先独立判断再读开发结论。未完成时标为待审，不以扫描成功替代。
- 按任务查[开发规范](DEVELOPMENT_STANDARD.md) §12.1、相关章节与[问题中心](ISSUE_CENTER.md)未结项。续做只补读变更，冲突查 §2.1。问题只记在问题中心。
- 开工和推送前核对本地、远端、PR 和在途 CI。独立工作区，共享文件约定单一修改方。小步提交推送，禁止强推、重写他人提交或覆盖在途工作。
- 云端优先，必要时用授权 Mac。修复根因，保护权限、用户资料和恢复路径。按 §10、§12.1 分阶段验证，合并相关专项，保留失败和跳过项。交付说明改动、提交、证据、缺口和风险。

## 版本边界

- main 是长期集成与正式发行基线。[Stable 0.0.19（140）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.19) 为当前正式版。[Stable 0.0.18（139）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.18)保留回退。Beta R4 仅在 PR #16 的 `pro/independent-stage-engine-20261126` 推进。
- 发行、日常安装、官网、下载和更新源按所有者授权操作。更新验证绑定准确源码与成品，签名、公证、Gatekeeper、安装升级、取消与失败恢复、资料保留及重启分别验证。
- 一个主题一个权威。清理前核对引用、验收材料、活动分支和发布依赖，不按文件名删除。不提交临时构建、缓存、个人资料或未经授权的截图。
