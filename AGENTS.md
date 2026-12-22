# Nearpane 开发入口

1. 确认任务范围、产品线和目标提交。先看[产品宪章](PRODUCT_CONSTITUTION.md)及[问题中心](ISSUE_CENTER.md)的相关条目，按[索引](docs/governance/README.md)只补读受影响的设计。先核实规则仍适用，再判断代码。
2. 按[开发规范](DEVELOPMENT_STANDARD.md)与[额度控制中心](EFFICIENCY_CENTER.md)在开工和推送前核对远端、工作区、PR、在途 CI 和可复用结果。独立工作区开发，共享路径约定一个修改方。保留其他人的改动，禁止强推和改写他人提交。
3. 开发 AI 按[审查中心](REVIEW_CENTER.md)主动自审，在授权范围内修复并按[验证范围](DEVELOPMENT_STANDARD.md#121-日常执行)复测。沿用原问题编号，写清分支、集成、实测与缺口。未验证不签收。
4. 只执行本轮授权。日常安装、签名公证、正式发行、官网和更新源互不隐含授权。保护凭据与个人资料，不提交临时构建、缓存、私有日志或未经授权的截图。
