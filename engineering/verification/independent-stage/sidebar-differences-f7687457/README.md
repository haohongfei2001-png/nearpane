# f7687457 五模块左边与六模块右边

在 macOS 27.0.1（26A434）的完整 Debug Host 上，六模块右边完成普通 0→3→8→0、原托盘布局和普通桌面归还。第八组时外层真实滚动 170pt，组可见区从 15pt 变为 185pt，下一次未命中要求的原滚动容器。末卡未证。整次作业为 FAIL。[运行 46508274211](https://github.com/haohongfei2001-png/nearpane/actions/runs/46508274211)

五模块左边在原 clip 真实滚动三次至 510pt，随后原面板收到一次无位移的滚轮。返回零窗时一个原预览流的启动请求完成并返回 CoreGraphicsErrorDomain 1003（invalidContext），随后的原 stop 请求返回 ScreenCaptureKit -3808。尚未收到该流的原生终止回调，观察器保留拒绝。末卡和零窗布局未通过。创建的桌面及原显示模式归还。原始 JSON 和日志压缩件的 SHA-256 为 `6646dfc6a71edc09caaedc85d64d37795746d052c828285f306de34236c8b63c`。[原生读回](raw-receipts.zip)
