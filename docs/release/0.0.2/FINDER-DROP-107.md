# 普通原签 107：Finder 两文件拖入的最小入口

状态：**工具源码已准备，尚未在 Mac 编译或执行；没有新增产品 PASS。**

入口：[public-finder-drop-107.swift](../../../scripts/acceptance/public-finder-drop-107.swift)。它只完成一次 Finder → 普通桌面 `tray-content` 的原生鼠标拖放。默认预检；只有 `--perform` 才发出事件。现有 `public-native-input.swift` 保持不变，它的合法方向是 Nearpane 缩略图 → 外部可编辑输入，不能用于证明 Finder 导入。

## 准备两份自有文件

在获准的 Mac 验收时段编译一次；这不会修改或重签 Nearpane。输出 helper 不放进产品 App。

```sh
NP_DROP_HELPER="$PWD/build/public-finder-drop-107"
xcrun swiftc -parse-as-library scripts/acceptance/public-finder-drop-107.swift -o "$NP_DROP_HELPER"
NP_DROP_NONCE="$(uuidgen | tr '[:upper:]' '[:lower:]')"
NP_DROP_ROOT="/private/tmp/nearpane-v002-finder-drop-$NP_DROP_NONCE"
"$NP_DROP_HELPER" prepare "$NP_DROP_ROOT"
```

`prepare` 要求全新的指定前缀目录，创建 0700 根目录、0700 `files/`、两份 0600 固定内容文件，以及 `fixture.json`。两文件是 `Nearpane-107-Owned-A.txt` 与 `Nearpane-107-Owned-B.csv`；正文只含本次 nonce 和自有测试内容。它记录原文件的 SHA-256、大小、设备、inode、修改时间；不读取用户文件或旧托盘内容。

随后由操作者在 **Finder 实际打开这个 `files/` 目录并选中两个文件**，保持该窗口为前台，同时让已经运行的普通签名 107 侧栏托盘可见。helper 不打开 Finder、不激活应用、不改选择、不设置剪贴板、不调用 `NSItemProvider` 或托盘内部方法。Finder 自行产生的 `.DS_Store` 不是第三个输入，不会被选作样本或复制入证据。

## 从真实观察填入一次性请求

复用已有 `public-000-session inspect PID` 取两进程的完整 `target` 身份；复用 `public-000-ui PID BUNDLE_ID APP_PATH windows`、`tree WINDOW_ID` 观察指定窗口。只对本次自有 Finder 窗口和 Nearpane 板取树，不保存其他 Finder 内容。请求中进程、WindowServer 编号／边界、`tray-content` AX 边界都必须来自当次观察。

`revision`、`binarySHA256`、`infoSHA256` 填入唯一冻结签名候选的真实值。版本必须是 `0.0.2`／`107`、`NearpaneSourceState=clean`、`NearpaneReleasePreset=0.0.2`，并且没有 DEBUG 验收 nonce；工具还核对真实运行进程的 Developer ID、团队、CDHash、内核 birth、可执行路径与封印。不能使用 DEBUG 夹具或以 105 身份替代。

将请求保存在本次根目录的 `request-<本次标记>.json`。下列值只是字段说明，**不是可直接执行的成品身份**：

```json
{
  "schema": 1,
  "expiresUptime": "当前 ProcessInfo.systemUptime + 90，填数值",
  "fixtureRoot": "/private/tmp/nearpane-v002-finder-drop-<nonce>",
  "nonce": "<小写 UUID>",
  "revision": "<40位源码 SHA>",
  "binarySHA256": "<最终 NearpaneHost 的64位 SHA-256>",
  "infoSHA256": "<最终 Info.plist 的64位 SHA-256>",
  "finder": {
    "target": {
      "pid": "<实际 PID，填整数>",
      "birthSeconds": "<实际值，填整数>",
      "birthMicros": "<实际值，填整数>",
      "bundleID": "com.apple.finder",
      "bundlePath": "/System/Library/CoreServices/Finder.app",
      "liveCDHash": "<session inspect 的实际值>"
    },
    "window": {"number": "<实际整数>", "bounds": ["x", "y", "width", "height"]}
  },
  "host": {
    "target": {
      "pid": "<实际 PID，填整数>",
      "birthSeconds": "<实际值，填整数>",
      "birthMicros": "<实际值，填整数>",
      "bundleID": "com.holdsnow.nearpane.alpha",
      "bundlePath": "<原签候选的绝对 canonical App 路径>",
      "liveCDHash": "<session inspect 的实际值>"
    },
    "window": {"number": "<实际整数>", "bounds": ["x", "y", "width", "height"]}
  },
  "trayBounds": ["tray-content 实际 x", "y", "width", "height"]
}
```

全部坐标采用现有 AX／WindowServer 的 Quartz 屏幕坐标，不能用设计参数或截图估计填值。新请求有效期最多 120 秒，起拖前至少剩余 4 秒；过期后重新观察。拖放目标固定为普通板内唯一 `tray-content`，拒绝全屏表面、活跃截图取消状态及移位／遮挡后的命中。Nearpane 非激活板无需成为前台。

## 预检与执行

```sh
"$NP_DROP_HELPER" "$NP_DROP_ROOT/request-preflight.json"
# 完成真实观察后，用新的期限保存 request-perform.json；先停手鼠标与键盘。
"$NP_DROP_HELPER" --perform "$NP_DROP_ROOT/request-perform.json"
```

默认命令只读取身份、文件与界面，结果最多为 `READY_NO_EVENTS`。预检在实际 Finder 窗口有界查找 `AXSelectedChildren`／`AXSelectedRows`；每个选中项的子树必须提供唯一实际 `AXURL`，两 URL 必须精确等于本次两文件，节点框与系统 AX 命中也要一致。**仓库尚无 Finder 对此属性组合的实机证据**；本工具不会把文件名标签、窗口标题或 Dock 应用 URL 当作替代证明。若系统不提供这些信息，结果会是 `exactFinderTwoFileSelectionURLsAndFramesUnavailableOrAmbiguous`；先保留拒绝回执，再由操作者查看当前实际 Finder AX，不能改成假选中或伪造拖拽数据。

`--perform` 只先移动鼠标到已选项目，复核稳定选择后直接按下并拖动；没有一次会清掉多选的先行 click。手势期间检查鼠标／键盘、进程 birth、目标窗口和托盘几何；投递前均预分配事件。发现端点变化或外部输入时，若原 Finder 进程、控制台及实际前台 AX 接收者仍然绑定，才向该未完成拖动发 Escape 取消请求，再释放本工具的鼠标键；否则只释放自己的鼠标键，并记录取消接收者未确认，不把事件投递冒称取消已完成。不重试、不恢复鼠标、不退出应用。同一原始请求只可执行一次；失败后必须独立观察现场，生成新请求才能再试。

每次调用在自有根目录下生成新的 `evidence-<UUID>/`，保存：

- 原始输入 `request.json`，以及 receipt 中的请求 SHA-256。
- `files-before.json`：两份自有原文件的身份、字节数及 SHA-256。
- `files-after.json`：实际后读哈希与身份；若文件缺失、路径／类型改变或不可读，逐项记录错误，不虚构哈希。
- `receipt.json`：实际选择 URL、两个 AX 框、原生输入事件、是否完成鼠标手势、原文件是否保持，以及明确的 `businessResult=NOT_OBSERVED`。

所有回执都是私有目录中的验收证据。`EVENTS_POSTED` 只表示事件已投递；原文件发生变化会产生 `INCOMPLETE`，不能把一次 mouseUp 当成导入成功。工具不截图，不扫描或输出其他应用／文件名称。

## 独立业务读回

操作者还需在相同原签 107 上独立核对：两个自有文件分别出现在托盘中、内容／原路径正确、原有截图和文件保持、托盘实际可操作；随后按本轮保存与重开要求核对资料保持。可用已有 Host AX／仅自有板图像观察器及准确当前 profile 的只读业务记录，不能用本 helper 回执代替。视觉、文件收录、恢复／重开各结论应绑定同一候选二进制身份。

规范来源：[Apple `kAXSelectedChildrenAttribute`](https://developer.apple.com/documentation/applicationservices/kaxselectedchildrenattribute) 与 [Apple `kAXURLAttribute`](https://developer.apple.com/documentation/applicationservices/kaxurlattribute)。这两份 API 文档定义了属性含义，并不承诺每个 Finder 视图都会提供此验收链所需的完整节点与 URL。
