# 0.0.0 SCK 真实验收工具

这些工具仅用于任务自有窗口的实际验收，不是产品后端、模拟截图或验收通过证明。普通用户候选仍按正式预设启动；不得注入 fixture 播放、资料库或捕获结果。本次浮动层修订只做独立编译验证，不启动目标窗口、不执行输入或捕获。由主控逐项决定执行时机，并在用户停止使用桌面后等待充分空闲。

## 工具及现有位置

- `public-000-sck-target.swift`：不透明颜色／文字窗口。`--cross-display` 在 Quartz `(-128,200,256,128)` 两侧各建一个窗口；`--full-screen 3` 或 `2` 覆盖指定完整显示器；`--screens` 只读拓扑，不建窗口。程序本身不截图、不发输入、不改显示设置。
- `public-000-sck-input.swift`：`preflight REQUEST.json` 只核对；`perform REQUEST.json` 只发一个原生手势。支持 `drag-cross`、`full-click`、`cancel-click`、`escape`，不启动／激活应用，不操作浏览器，不重试，不恢复鼠标。
- Mac 原目标位置为 `/private/tmp/nearpane-public-000-20261129/OwnedFilteredCaptureTarget-20261129.app`，bundle ID `com.holdsnow.nearpane.acceptance.sck-target.20261129`；原输入工具位于同目录 `public-000-sck-input`。[旧工具收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/sck-acceptance-tooling.json)保留旧层级版本的源码与摘要。本次修订在独立临时目录编译，路径和新摘要见 [浮动层编译收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/sck-floating-level-tooling-7f1a316.json)，没有覆盖原二进制。使用前由主控明确部署同一修订的目标与输入工具，并重新核对运行身份；不能把旧二进制当成当前源码。临时目标使用 ad-hoc 签名，不能冒充正式应用签名验收。

输入工具复用 `public-000-session.swift` 的 kernel birth、same UID、运行路径和 live signature 校验。每个请求绑定候选／目标的实际 PID、出生时刻、bundle 路径、ID 和 live CDHash；目标重编译后必须重新 inspect，不沿用旧 hash。候选只允许任务目录内的 `com.holdsnow.nearpane.alpha`，目标限制到上述独立 `.app`。

动作前两次核对前台、解锁 console、已有 AX／PostEvent 权限、无按下键鼠、当前物理槽位、唯一 X、实际窗口号／边界／层级。本修订将选择窗和自有目标绑定到 `.floating`（7f 实际 CG layer **3**），活动控制板仍为 **26**；先建立目标，再开启 Host 选择层，并由实际 topmost 读回确认顺序。鼠标目标还需 WindowServer topmost 与 AX hit 身份一致，X 须命中所观察的取消按钮。0.25 秒硬件空闲只是最低拒绝门槛，不代替主控额外等待，也不能在用户正在使用桌面时发动作。

修订依据是最终 `7f1a3166…` 的 `region-selection-windows.json`、`region-before-physical-cancel.json` 与 `region-cancel-refreshed-windows.json` 三份实际窗口读回，摘要见 [业务收据](../../docs/verification/public-release-0.0.0/native/2026-11-29/real-module-lifecycle-7f1a316.json)。产品源码声明 `.statusBar` 后还设置 `isFloatingPanel=true`，但该顺序是否造成层级变化本轮没有原生 probe；不把推断写为已证实因果。此次只纠正验收工具对已观察候选的假设，不修改产品或验收标准。

区域／全屏请求额外验证：剔除候选自己的窗口之后，捕获矩形的每一部分都由同一已绑定目标进程的已知不透明窗口覆盖。任何其他窗口遮挡、边界／进程变化或未覆盖区域都会拒绝。系统菜单栏等较高层若遮挡整屏目标，`full-click` 必须继续拒绝；不能为完成全屏测试忽略它们或放松完整覆盖。只检查整块矩形的覆盖关系，不读取其他应用内容。

## 请求 schema

请求必须保存在 `/private/tmp/nearpane-public-000-20261129/` 下。以下零值都是占位，必须用新鲜的 `public-000-session inspect`、`public-000-ui windows/tree` 和目标启动 JSON 填入；工具会拒绝零值。`expiresUptime` 为本机 system uptime，最多未来 120 秒。`host` 和 `fixture` 可直接复制对应 inspect 回执的 `target` 对象。

```json
{
  "action": "drag-cross",
  "mode": "region",
  "expiresUptime": 0,
  "host": {
    "pid": 0, "birthSeconds": 0, "birthMicros": 0,
    "bundleID": "com.holdsnow.nearpane.alpha",
    "bundlePath": "/private/tmp/nearpane-public-000-20261129/EXACT-CANDIDATE/Nearpane.app",
    "liveCDHash": "FRESH_INSPECT_HASH"
  },
  "board": {"number": 0, "bounds": [0, 0, 240, 200]},
  "selection": [
    {"number": 0, "bounds": [-800, 0, 800, 1280]},
    {"number": 0, "bounds": [0, 0, 1920, 1080]}
  ],
  "fixture": {
    "pid": 0, "birthSeconds": 0, "birthMicros": 0,
    "bundleID": "com.holdsnow.nearpane.acceptance.sck-target.20261129",
    "bundlePath": "/private/tmp/nearpane-public-000-20261129/OwnedFilteredCaptureTarget-20261129.app",
    "liveCDHash": "FRESH_INSPECT_HASH"
  },
  "fixtureWindows": [
    {"number": 0, "bounds": [-128, 200, 128, 128]},
    {"number": 0, "bounds": [0, 200, 128, 128]}
  ]
}
```

`full-click` 使用 `mode: "fullScreen"`，另填 `displayID: 3` 或 `2`，目标窗口改成该整屏边界。`cancel-click` 使用实际活动的 `mode`，`selection` 可为空，省略 fixture 两字段；`escape` 仍需所观察的选择层，且其中一个必须是候选实际 focused AX window。所有动作均为独立请求。每次读回后重新填写身份／窗口／期限，不能自动重放失败请求。

```bash
/tmp/nearpane-public-000-20261129/public-000-sck-input preflight /tmp/nearpane-public-000-20261129/request.json
/tmp/nearpane-public-000-20261129/public-000-sck-input perform /tmp/nearpane-public-000-20261129/request.json
```

鼠标手势为完整 down／drag／up 或 down／up；Escape 为 key 53 down／up。所有 guard 和事件分配都在首次 down 之前完成，之后只有一次不可抛错的有限投递循环，没有等待、AX 读取或失败后重试。若 Swift 控制流在本工具的 down 后、匹配 up 前提前退出，`defer` 仅发已预分配的对应 leftMouseUp 或 Escape keyUp；不释放其他键。该机制不保证进程遭 SIGKILL、崩溃或系统拒收事件时仍能清理；输入投递没有同步业务成功回执，必须观察实际结果。

## 最小真实验收

1. **冻结基线。** 绑定最终 build 101 的实际 PID／birth／CDHash，确认 Riftlet 真实安装启用。只对本轮 profile 的 `queue.sqlite` 与新截图文件记录原始资产 ID、数量、SHA-256 和目录项，不读取其他用户资料。
2. **跨屏基准。** 先启动目标 `--cross-display`，确认两窗口完整覆盖 Quartz `R=(-128,200,256,128)`、onScreen 且无遮挡。在尚未开启 Nearpane 选择层时，由主控用 `/usr/sbin/screencapture -x -R-128,200,256,128 TASK/baseline.png` 只捕获这块自有区域。保存原始尺寸和上下／左右色标，不提前假定系统输出倍率。
3. **两次真实区域截图。** 通过既有主控入口激活候选，再按 `tray-camera-entry`、`tray-capture-mode-region`。读取新选择层和控制板；执行两次独立 `drag-cross`，每次手势从 Quartz `(-128,200)` 到 `(128,328)`，中间等待实际 PNG 和收录读回。当前 SCK 参考屏策略配置 **512×256**，接缝在输出 x=256，颜色顺序应为左上红／左下蓝／右上绿／右下黄。两张都应独立收录，第一张 ID／hash 保持，X 仍在 region 槽位；不得以 helper 的 issued=true 代替成功。
4. **模式与退出。** 在同一活动会话中切到 `tray-capture-mode-fullScreen` 再切回 region，观察盖片移动但四键不换位；不对未完全遮盖的屏幕点击。`cancel-click` 用真实鼠标命中 X，应撤下选择层、恢复板窗口层级、不新增文件。另启一个会话，`escape` 验证真实本地按键退出，随后不出现迟到新资产。
5. **全屏与 Host 排除。** 正常退出跨屏目标，启动 `--full-screen 3`，然后重新进入四槽位 fullScreen 会话。目标需覆盖整屏，选择层在其上，Host 取消板仍在更高层 26；不能改用 `captureFromFullscreen()` 的旧 system 路线。执行 `full-click`，从候选输出确认完整画面、方向、预期 **3840×2160** 和任务色标；真实可见的 Host 控制板必须在 PNG 中消失，其下方应是完整任务色块。显示器 2 的独立预期为 **1600×2560**，旋转 90° 的方向也需实际验证，不能用尺寸 alone 判定。
6. **承认与取消边界。** 对每张成功图核对真实 PNG、`assets.image_json` 的 `applicationScreenshot`、尺寸／hash、`media/file_name` 实际文件，以及原有资产不变。取消读回需同时检查 `captures/.capture-*` 与 `captures/.*.png` 暂存／未承认结果，不能只看托盘数量。已承认图片应保留。默认 delay=0，选择中 X、曝光中 X、完成后 X 是三种不同证据；只有确认请求尚未承认时实际取消，且等待后没有新 PNG／收录，才能记录未完成请求取消通过。若取帧已完成，不为了得到“取消成功”删除新图或改变判定。源码的流停止测试不等于本次真实 SCStream 排空已通过。

当前两屏的 `CGDisplayCopyDisplayMode` 分别报告逻辑 1920×1080／800×1280、pixel 3840×2160／1600×2560，均 backingScale=2；`CGDisplayPixelsWide/High` 却报告逻辑尺寸。上述 SCK 尺寸是当前实现的明确预期，不是系统截图已经验证的结果。真实混合 1x／2x 不在当前设备证据范围。

不要求不同后端 PNG 字节完全相同：保留各自 hash，并对照尺寸、色标方向、跨屏接缝、Host 排除与用户选择范围。结束后仅用 `public-000-session` 的精确身份绑定普通 `terminate` 退出目标；没有自动强退或修改系统设置。

## 编译

两份源码使用 macOS 26.5 SDK，可在独立 task scratch 以 `swiftc -sdk "$SDKROOT" -parse-as-library SOURCE -o OUTPUT` 编译。目标二进制必须放入上述独立 `.app/Contents/MacOS/OwnedFilteredCaptureTarget`，配备对应 bundle ID、`CFBundleExecutable=OwnedFilteredCaptureTarget`、`CFBundlePackageType=APPL`、`LSUIElement=true`、`NSHighResolutionCapable=true` 的 Info.plist，进行 ad-hoc 签名和 strict 验证。重新编译后使用新的 live CDHash；不沿用收据里的历史 hash。只编译不应运行任何动作命令。
