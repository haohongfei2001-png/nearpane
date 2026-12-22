# Nearpane 0.0.18（139）发行验证

2026 年 12 月 21 日发布[正式安装包](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.18)。[产品提交](https://github.com/haohongfei2001-png/nearpane/commit/24bb441600b13345165098d745dd059327728ec6)通过 [PR #108](https://github.com/haohongfei2001-png/nearpane/pull/108) 合入。合并时仅官网文件有额外更改，保留新 R2 首页。

## 构建与升级

- [完整构建](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708079251)和本地 2,089 项 Swift 测试通过。正式签名包经过 Developer ID、Apple 公证、装订、Gatekeeper 和[干净安装及重启](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708490076)验证。
- 136 到 139 的隔离 Sparkle 验证使用正式签名和本地更新源。[立即更新](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708498937)、[正常退出时安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708494403)、[取消、HTTP 503 和重试](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708502752)均保留笔记并重新读回。
- 正式安装镜像和升级 ZIP 已从公开地址读回。更新源仅提供 139，历史发行资产保留供回退。

## 实机范围

- 签名版在隔离资料上通过记事本拖动、收起再打开与持久化（112 → 198 pt），以及截图取消、区域成图（320 × 200 pt 对应 640 × 400 px）和窗口成图。全屏恢复提示及重试退出也在本地通过。未评定物理触控板手感或逐帧闪烁。
- [播放器、记事本和文件](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708622066)中 Apple Music 播放、暂停、跳转、切歌和完整歌词，笔记重启读回，文件拖放成功。云端辅助功能权限不足，窗口避让改在本地验证。
- [截图和模块](https://github.com/haohongfei2001-png/nearpane/actions/runs/50708853914)中系统截图收集、拖入 Chrome 本地草稿、模块下载和卸载重装保留历史通过。直接截图脚本在云端未进入预期选择状态，改用本机复验窗口和区域。未覆盖全部显示器、播放器、站点、全屏截图和睡眠组合。四边、明暗外观和权限变化含受控回归测试，未重置个人权限。
- 台前调度下退出应用窗口总览时观察到窗口几何变化，后续仍需排查。以上两组工作流包含失败的子任务，按分项记录结果。
