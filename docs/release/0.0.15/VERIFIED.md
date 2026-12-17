# Nearpane 0.0.15（136）发行验证

2026-12-17 22:49（北京时间）发布[正式版](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.15)。安装包对应源码 `d80275188a53067c27cdc23252908cd3d6a4cab9`。[产品合并](https://github.com/haohongfei2001-png/nearpane/pull/81) 仅引入主线已有的官网差异。[正式更新源](https://github.com/haohongfei2001-png/nearpane/pull/105) 单独合并。

| 产物 | SHA-256 |
|---|---|
| DMG | `e23d85486e8abd1f7675369390fb5bc5d97cd9f23ae339465c7d8254a9bd5f9c` |
| Sparkle ZIP | `009daa09859ecd0a15dcf77dd9ffecba84decb5e54a4504a2fc38d610ed742a7` |
| 已签名 appcast.xml | `dfdcd65ce782ea21e4dfbf32c39918beaca9b261a445fa32ce6b3a9beed43d5c` |
| NearpaneHost | `f0e88b80ec15010c1f107c860127a3005b22dcd6a51a034297b838b1267ac106` |

## 安装与升级

- [干净安装及重启](https://github.com/haohongfei2001-png/nearpane/actions/runs/49934900442)、[集成构建](https://github.com/haohongfei2001-png/nearpane/actions/runs/50072865129)和[公开下载校验](https://github.com/haohongfei2001-png/nearpane/actions/runs/50080326634)通过。DMG 只读挂载复制出的应用与 Sparkle 升级结果的文件树哈希一致。
- [134 正常退出安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/50074174019)通过，重启后读回旧笔记。[取消下载与 503 故障测试](https://github.com/haohongfei2001-png/nearpane/actions/runs/50072852891)验证旧程序和数据保留、正常重启、完整重试下载。该轮脚本在选择退出时安装后仍等待立即安装按钮，未完成替换。
- 22:51 在实际安装的 134 中选择菜单栏「检查更新」，线上返回 136。点击「下载更新」和「安装并重新打开」，原位置替换并自动重启。开发者签名、Gatekeeper、应用文件树和运行版本核验通过。当前资料代、模块选择和笔记文件摘要与升级前一致。再次检查提示「您使用的就是最新版！」。

## 音乐与截图

- [签名应用实测](https://github.com/haohongfei2001-png/nearpane/actions/runs/50075084088)通过 Apple Music 切歌、暂停恢复、完整歌词，以及系统截图收集、保存原件和拖入 Chrome 本地草稿。该项不涵盖直接选区截图或外部网页发送。
- [新增来源实测](https://github.com/haohongfei2001-png/nearpane/actions/runs/50077664505)使用自制音频和曲目信息。网易云音乐《有何不可》54 条及 LRCLIB《The Less I Know The Better》32 条的阅读器内容均与预期一致，封面像素通过。该轮后续权限撤销前未命中播放控件，未完成权限恢复。样本不代表整库覆盖率。
- [云端独立窗口测试](https://github.com/haohongfei2001-png/nearpane/actions/runs/50074325501)确认截图模块安装和目标窗口归属，未观察到进入选区。在线升级后的 Mac 以原生控件实测相机入口、窗口 → 区域 → 全屏 → 窗口和取消，模式按钮随选择正确变化，取消后退出截图状态。未在日常桌面保存测试图片，因此该检查不证明直接截取的像素与原窗口逐点一致。

## 验收边界

[故障恢复完整复跑](https://github.com/haohongfei2001-png/nearpane/actions/runs/50078026266)的云端执行机仍把测试域名解析到公网，隔离检查在启动测试前停止。下载取消、503、资料恢复和完整重试下载均有先前实测，线上立即安装和自动重启另有实际安装验证。未将分次结果记为一次完整的故障恢复测试。
