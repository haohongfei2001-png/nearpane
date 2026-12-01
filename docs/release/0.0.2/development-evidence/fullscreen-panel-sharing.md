# 全屏工具板原生捕获为空：同窗配对诊断

日期：2026-12-01。此诊断只确定原生窗口共享属性的影响，**不替代 V2.4 实际产品点击、截图取消、连续性和安装升级验收**。

## 现象与受控实验

实际 V2.4 验收已观察到工具板的 AppKit / WindowServer 身份、可见状态、几何和 alpha 稳定，但 SCScreenshotManager 返回 `44×82`、全部 `3608` 像素 RGBA 为零的图。生产工具板继承了旧实现的 `sharingType = .none`。

为避免反复重编应用猜测，使用独立 [原生探针](../../../../scripts/acceptance/fullscreen-panel-sharing-probe.swift) 创建一扇自有 `NSPanel`，只绘制完全不透明的中性底面、两个圆角方块及数字 1 / 2。窗口样式、浮动层级、全屏 auxiliary / 跨应用 collection behavior 与产品工具板对应。没有读取或捕获其他应用像素，没有更改录屏权限。实际编译执行的探针源码 SHA-256 为 `b1ec5ac3ce3953b465842d224365d9e9ac762a772e1842b06238ca3a1d2ce94e`。

同一 NSPanel / WindowID `132678` 依次设为 `.none → .readOnly → .none`；每次使用只包含该 PID / WindowID 的 `desktopIndependentWindow` filter，不进行屏幕或矩形区域捕获。记录实际 OS、AppKit 和 CG 几何、alpha、共享状态、配置、像素统计和原始 PNG。

实际环境如下，保留系统原始返回值，不由构建号推算版本：

- `ProcessInfo.operatingSystemVersionString`：`Version 27.0 (Build 26A428)`。
- `kern.osversion`：`26A428`；`kern.osrelease`：`27.0.0`；`hw.machine`：`arm64`。
- 同一窗口逻辑大小 `44×82`，backing scale / SCK filter scale 都为 `2`。
- 捕获前后 `alpha=1`、onScreen / visible 为真，窗口身份和几何稳定。
- 原始收据：[receipt.json](panel-sharing-probe/receipt.json)。

| 阶段 | 配置 | 原生结果 | 资格 |
|---|---|---|---|
| `01-none` | `.none`，请求 `88×164` | 捕获前后 AppKit 将 styleMask 从 128 更新到 136 | 严格同窗状态 guard 拒绝；不作为有效样本，不保存图片 |
| `02-readOnly` | `.readOnly`，请求 `88×164` | 返回 `88×164`；14432 / 14432 像素 alpha=255 | 前后窗口状态完全相同；有效正对照 |
| `03-none` | 仅将同窗共享属性改回 `.none`，仍请求 `88×164` | 返回 `44×82`；3608 / 3608 像素 RGBA=0 | 前后窗口状态完全相同；复现实际产品的全透明结果 |

后两个阶段仅共享属性不同，其余受测窗口状态和 SCK 配置相同。它们证明在这台实际系统上 `.none` 使该原生单窗捕获失去内容；不能把“有窗口、有控件、SCK 没抛错”算作视觉通过。首阶段严格拒绝仍保留在收据中，`allCapturesCompleted=false` 不改写为总体 PASS。

原生原图及 SHA-256：

- [02-readOnly.png](panel-sharing-probe/02-readOnly.png)：`eddb5c1785cf8c68de8f0d2acc144a399a788f7b73e72486578f2541025f48d5`。
- [03-none.png](panel-sharing-probe/03-none.png)：`544dd0ceeacc64bc3a182ff1e4a869ea5b5d4d2117f9de741c58a6790273efa1`。

两张文件从 Mac 原始输出回读后再次核对字节 SHA-256，未合成、重绘或改像素。正对照原图已实际目视检查，仅包含探针的纯色和数字。

探针 PID `95978` 正常退出，原生自有面板已关闭；前后 frontmost PID 都为 `87774`，没有改变用户前台应用。Mac 原输出目录为 `build/experience-v24/panel-sharing-probe-20261201-first/`。

## 产品契约与最小修复

产品宪章没有“全屏工具板必须防止其他应用截取”的所有者规则。正式视觉权威第 6.2 节要求的是 **Nearpane 自己截图时排除自身窗口与选择层**，并尊重系统录屏权限。普通桌面 EdgePanel 也没有设置 `.none`。

Apple 的现行 [NSWindow.SharingType.none 文档](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none) 将它列为 legacy，并明确说明它可能让某些共享场景无法取得内容，不应把它作为防止捕获的保证。[readOnly 文档](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/readonly) 定义其为允许其他进程读取、不能修改窗口内容。此修复恢复全屏工具板与普通桌面板一致的系统窗口行为，不新增“禁止录屏”的承诺。

经本次证据确认，生产改动仅为 `FullscreenToolPanelController.makePanel()` 使用 `.readOnly` 并说明依据。未修改实验窗口过渡层、R4、系统权限或截图 filter。

## 自截图排除路径核对

以下既有正式路径均未修改，不能把 alpha 隐藏误当成唯一保障：

1. `Dependencies/riftlet-filtered-capture.swift` 的区域 / 全屏后端明确 `excludesHostWindows=true`；必须在当前 SCK applications 中找到本进程 PID，否则拒绝捕获。其 filter 为 `SCContentFilter(display:excludingApplications:[own],exceptingWindows:[])`，因此排除该 Host 的所有板和选择层，不依赖单个窗口的 sharingType。Apple [SCK filter 文档](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init(display:excludingapplications:exceptingwindows:)) 与 [WWDC22 10155](https://developer.apple.com/videos/play/wwdc2022/10155/) 说明了这一应用排除语义。
2. 窗口模式的 `InteractiveScreenshotWindowDiscovery` 明确拒绝 `pid == excludingPID`；控制器传入 Host 自己的 PID。后续按选中的真实外部窗口身份取图，没有以全部显示内容替代。
3. 控制器的 `hideHost = request.mode != .window && !capturer.excludesHostWindows` 保留原行为。正式 filtered 后端刻意保持取消板可见、可点击；非 filtered / 系统路径才通过 `onCaptureVisibilityChanged` 暂时隐藏工具表面。Host 的 `captureSuppressed` 和全屏板 alpha 接线继续存在，未改变会话或取消生命周期。

后续必须使用新候选重跑 V2.4 真实原生图像及操作门槛。独立探针已定位因果，但它的纯色板不是产品图，不能作为精简侧栏视觉验收成品。
