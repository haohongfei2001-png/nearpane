# 横向截图板与用户预留厚度

PR #16 的两项自动运行对同一个旧断言各报告两处失败。公开候选检出 PR head `646e9114b230d7f98ae834d0cadeb1940baf88e9`，Quick Notes 检出合并结果 `3d1a2f0fdcc1c21429a4b227184a396afdbdc155`。两次均执行 227 组、1,521 项测试。这里保留出错断言与原运行摘要的逐行摘录。[公开候选](https://github.com/haohongfei2001-png/nearpane/actions/runs/47108404080) · [Quick Notes](https://github.com/haohongfei2001-png/nearpane/actions/runs/47108404056)

输入包括八个工作组、用户指定的模块顺序和两行截图。左右边栏共享宽度为 240 pt。上下边栏预留 192 pt，共享区域内的截图板保持两行的 144 pt，顶部从 0 开始，底部从 48 pt 开始。拉伸截图板会在最新内容下方露出历史行。统一宿主已在 `74757d5b` 实现这项行为，四边排序和持久预留区同时受 V2.4 约束。[既有实现](https://github.com/haohongfei2001-png/nearpane/commit/74757d5bfb68b13510d18427a7a2ace64a9ac53d) · [V2.4 §6.4](../../../../design/NEARPANE-VISUAL-AUTHORITY.md#64-屏幕贴边顶部对齐及组合布局)

本地在 `9fb1d92e` 重放旧断言，取得两处相同失败。更新断言后，`SidebarUsageAllocationTests`、`SidebarVisualV2LayoutTests` 和 `WorkbenchVisualPolicyTests` 共 30 项通过。此项核验覆盖布局几何，签名 108 的实体呈现仍需其对应收据。
