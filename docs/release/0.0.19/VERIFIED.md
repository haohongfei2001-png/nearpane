# Nearpane 0.0.19（140）发行验证

2026-12-22 发布，适用于 Apple 芯片 Mac 和 macOS 26.0 或更高版本。[发行下载](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.19) · [产品源码](https://github.com/haohongfei2001-png/nearpane/commit/cfe150f996fa2b2c7f73873bdcc29502a4ce1209) · [主线合并](https://github.com/haohongfei2001-png/nearpane/pull/112)

## 发布文件

Developer ID 签名。主应用、音乐模块及 DMG 通过 Apple 公证。已核验 Gatekeeper、公开下载文件及 Sparkle 签名。官网[下载清单](https://nearpane.com/release.json)及[更新源](https://nearpane.com/updates/nearpane/appcast.xml)已从正式域名回读。

| 文件 | 字节数 | SHA-256 |
|---|---:|---|
| Nearpane-0.0.19-140-arm64.dmg | 161137695 | d2e7338ed1de6b02c8668e41d16d1a667e74782e863343e669404d0de4126de4 |
| Nearpane-0.0.19-140-arm64.zip | 146012671 | ef4593405817bb19b4b01d72c72da862cd69625a807037c61065c928260d0378 |
| appcast.xml | 1347 | 0466dde846c1e5e67f8b3e4c1743ec0e07fc850c33cd1dd86b086b3f5abff0af |

## 验收范围

本机测试共 2,062 项，通过 2,044 项，按运行条件跳过 18 项。正式成品另按 19 项发行检查核验，最终结论为 GO。[官网回归](https://github.com/haohongfei2001-png/nearpane/actions/runs/50985227667)和 [Pages 部署](https://github.com/haohongfei2001-png/nearpane/actions/runs/50985485434)完成后，用 Chrome 在 1,440 和 390 像素宽度分别打开正式首页和版本说明页，核对所有当前版本的下载按钮。

- [源码验收](https://github.com/haohongfei2001-png/nearpane/actions/runs/50971555169)及[安装、首次启动与重启](https://github.com/haohongfei2001-png/nearpane/actions/runs/50977385650)。安装测试按四个初始选项核验，旧版仍按五项核验，见[测试修订](https://github.com/haohongfei2001-png/nearpane/commit/e5cebf14deae46d31d2b32eedcf1a9b115fb992e)。
- 在隔离环境通过真实 Sparkle 流程验证 0.0.15 [立即安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/50977708196)、[退出时安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/50977391627)、[取消及 HTTP 503 后重试](https://github.com/haohongfei2001-png/nearpane/actions/runs/50977402671)和 [0.0.18 立即安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/50977408314)。升级后核对记事本内容和旧版文件样本的路径与摘要。0.0.18 的额外异常恢复测试受 DNS 预检影响，未计入通过项。
- [音乐联动](https://github.com/haohongfei2001-png/nearpane/actions/runs/50979327526)覆盖 Apple Music 两首曲目、暂停隐藏、恢复显示、切歌和歌词定位。[截图与拖放](https://github.com/haohongfei2001-png/nearpane/actions/runs/50981299870)覆盖系统截图、历史区再次拖入本地 Chrome 草稿和模块重装后保留。没有发送聊天消息。
- [窗口恢复](https://github.com/haohongfei2001-png/nearpane/actions/runs/50979496677)覆盖授权环境中双窗口避让、从设置关闭避让、全屏返回后重试退出及恢复记录清空。上述链接按具体场景列示，未把无授权环境、跳过的用例或未覆盖的组合算作通过。

## 升级注意事项

文件板和文件仓库不再显示，已有资料保留在原位置。需要副本请在升级前从旧版导出。dot 为可选项，内嵌页使用 Apple 账户时请选择密码登录，暂不支持系统通行密钥。台前调度开启时的最小化、跨屏恢复、真实输入法焦点、dot 附件与剩余视觉细节见[问题中心](../../../ISSUE_CENTER.md)。
