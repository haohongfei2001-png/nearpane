# 6bebde2e 官网完整浏览器回归

**结论：原 push workflow 完整通过，四个视口与 HOLD 分支均实际执行。**

- 来源：`6bebde2e2fc8fc1db6cd36ecdd239768294e94aa`，main，attempt 1。
- [Workflow 48294259470](https://github.com/haohongfei2001-png/nearpane/actions/runs/48294259470) / [job 148269393989](https://github.com/haohongfei2001-png/nearpane/actions/runs/48294259470/job/148269393989)：全部步骤 success；2026-12-09 北京时间 19:43:25–19:44:33。
- 实际浏览器：Chrome/158.0.8127.91，隔离 profile、本地静态服务器。

| 检查 | 实际结果 |
|---|---|
| 桌面 1152×900、1440×900、1536×960 | 三个视口均完成；GO 下载目标、原始图片、音乐展示切换、页面与帮助页溢出检查通过 |
| 移动端 390×844 | 同一组既有检查完成并通过 |
| HOLD manifest 分支 | 当前包下载禁用，七项历史正式下载保留，校验信息按状态隐藏 |
| 浏览器页面错误 | `errors=[]` |
| 发行 manifest 测试 | GO / READY 固定下载、过渡文案、HOLD / 未知状态拒绝、必要证据、过期 build 与损坏元数据检查通过 |

原始回执字节保存在 [verification.json](verification.json)，SHA-256 为 `2fb7b20016aa8a1ebde5135625836300361e1d6cc21886df41c54a7571c452b4`。完整步骤、来源与归档身份见 [run-summary.json](run-summary.json)。

## 原失败与最小修正

[b6423a52 的失败 run 48292465951](https://github.com/haohongfei2001-png/nearpane/actions/runs/48292465951/job/148263215019) 在发行说明历史下载的精确 URL 断言处失败：测试白名单漏列已公开的 [0.0.7（127）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.7) 和 [0.0.5（123）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.5)。两者实际公开 metadata 均为非草稿、非预发行，DMG 名称与固定 URL 匹配。

修正只向 `website/tests/browser.cjs` 的历史数组加入这两项。精确 URL、单独历史标题、版本/build 标签、原始发行记录、唯一性与总数断言全部保留；CSS、DOM、浏览器配置与容差未修改。旧失败仍保留，不因本轮成功改写其结论。

## 原始截图归档与边界

[Artifact 16279394477](https://github.com/haohongfei2001-png/nearpane/actions/runs/48294259470/artifacts/16279394477) 包含 **17 张 PNG 与原始 verification.json，共 18 个文件**；ZIP 为 **3,031,561 bytes**，SHA-256 **`647a6f4d4ad884846b80263ba02784451c74a112858cbcd2c739e4404d19db75`**，下载后与 GitHub digest 实际核对一致。当时报告到期时间为 2027-03-09 11:43:22 UTC。此目录保留完整机器回执与归档身份，没有重复复制截图。

该测试执行既有 DOM、响应式溢出、图片加载、交互、下载链接及状态断言并产生截图；它不执行像素基线比较，也不替代公网 CDN / 安装包字节读回或原生应用验收。本次只读跟踪自动触发的原 run，没有重跑 workflow、触发 native 测试或操作 Mac。
