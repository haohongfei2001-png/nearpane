# 原生材质对比

本目录是同位置、同内容的独立材质样片，不是 Nearpane 产品截图。完整产品以[本轮原生验收](../README.md)为准。

在正常透明度、1920×1080 的 macOS 桌面上，比较 `popover`、`sidebar`、`underWindowBackground`、`hudWindow` 各自的浅／深色与两组中性覆盖，共 16 个场景。选择 `underWindowBackground` / `behindWindow`，默认工具覆盖 0.58、Space 空白覆盖浅 0.18／深 0.24；全局透明度设置及用户既有值保持。最终外缘与内容还须在完整产品图中检查。

| 外观 | 上轮材质／覆盖 | 采用的材质／覆盖 |
| --- | --- | --- |
| 浅色 | [popover / 0.76、0.36](light-popover-current-desktop.png) | [underWindowBackground / 0.58、0.18](light-underWindowBackground-lower-desktop.png) |
| 深色 | [popover / 0.76、0.44](dark-popover-current-desktop.png) | [underWindowBackground / 0.58、0.24](dark-underWindowBackground-lower-desktop.png) |

以上均为未修饰的 WindowServer 原图。比较只说明同一测试背景下的材质选择，不是所有桌面背景的量化结论。完整 32 张原图保留在 [macOS 材质测试运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46226514505) 的 artifact `15295289226`；此处保留四张选择依据和原始收据。

[16 场景原始收据](material-study.json) · [环境与恢复](environment.json) · [来源与文件哈希](provenance.json) · [SHA-256](SHA256SUMS)
