# 已安装 0.0.1（105）的正常避让关闭与恢复观察

日期：2026-12-01。此记录是旧版运行进程的受控恢复观察，**不是 105 → 107 安装升级通过证明**。

## 对象与原态

- 应用：`/Applications/Nearpane.app`，bundle `com.holdsnow.nearpane.alpha`，PID `68771`，kernel birth `1796105204397318`。
- 既有唯一主窗口：WindowServer ID `131841`，AX 标识 `nearpane-main-window`，窗口几何 `[81,33,920,692]`，已在“设置 / 通用”页。
- active profile：`Nearpane Alpha Profiles/generations/6ee8ee2b-fae4-456f-864c-24a6a7836517/Nearpane/PublicBoundary`。
- `preferences.json` 原本不存在。正式 105 使用默认 `enabled=true`；实际设置控件 `settings-public-boundary-enabled` 的 AX value 为 `1`，与默认值一致。
- 关闭前 `recovery.json` 有 6 条记录，设置页面也显示“还有 6 个窗口等待恢复”。旧版在退出恢复失败后继续运行普通避让，已新增独立验收目标和其他普通窗口记录。

## 第一阶段：正常设置关闭

先用既有 `public-000-ui` helper 读取该进程的窗口列表和完整主窗 AX 树，确认版本 `0.0.1（105）`、进程身份、目标控件位置与开启状态。随后只对实际控件执行一次 `AXPress`：

```text
windowID: 131841
identifier: settings-public-boundary-enabled
role: AXCheckBox
controlBounds: [457.5,495,44,20]
actionUptime: 1093644.1729885
issued: true
axError: 0
```

未直接修改任何偏好或 journal，未强退进程，未关闭浏览器窗口，未执行 Chrome Dock / 最小化 / 全屏切换操作，未截图个人内容。恢复产生的窗口调整由已安装 105 自己的正常“关闭窗口避让”流程执行。

## 读回结果与几何范围

执行后，以 1 秒间隔读取 3 次：每次偏好均为 `{"format":1,"enabled":false}`，journal 均稳定为 **1 条**。最终真实主窗 AX value 为 `0`，状态为“部分窗口暂不可恢复，恢复记录已保留”，页面显示“还有 1 个窗口等待恢复”。

以下是操作前 journal 的原始 / 避让几何，单位为 WindowServer 逻辑点，格式为 `(x,y,width,height)`。本次仅回读恢复记录的收敛，没有再次采集每扇已清理窗口的最终 AX/CG 几何，因此不把记录消失独立表述为所有最终几何均已验证。

| 对象 | PID / WindowID | 原始几何 | 记录的避让几何 | 操作后 journal |
|---|---|---|---|---|
| Edge | 62872 / 122958 | `(123,33,1224,923)` | `(0,33,1224,923)` | 已由 105 清理 |
| Chrome | 87774 / 123707 | `(0,33,1470,923)` | `(0,33,1224,923)` | 保留 |
| 已退出验收 target | 90639 / 132480 | `(0,33,1470,923)` | `(0,33,1224,923)` | 已由 105 清理 |
| 已退出验收 target | 91966 / 132529 | `(0,33,1470,923)` | `(0,33,1224,923)` | 已由 105 清理 |
| 已退出 QQ 音乐 | 92292 / 132575 | `(209,58,1052,874)` | `(172,58,1052,874)` | 已由 105 清理 |
| Clash | 966 / 235 | `(139,35,1222,921)` | `(2,35,1222,921)` | 已由 105 清理 |

### 唯一剩余记录

Chrome PID `87774`，kernel birth `1795498997565172`，WindowID `123707`，bundle `com.google.Chrome`，`pendingFrames=[]`。此前同一身份的只读观察已见 CG frame 回到原始 `(0,33,1470,923)`，但 AXWindows 持续成功返回空数组；AppleScript 报告一扇可见、未最小化窗口。AppleScript 的 browser session id 不等同于 CGWindowID，不能据此代替精确窗口身份与普通窗口证明。

这一阶段 105 仍保留这条恢复记录，尚未退出。

## 第二阶段：Chrome 正常呈现与明确的手动恢复

后续由主执行者对 Chrome 的正常 Dock 入口执行一次 `AXShowExpose`。Chrome 的 AXWindows 从成功返回空数组变为 1 扇窗口；App Exposé 在下一次读取前已自行结束，因此没有发送 Escape。没有修改 Chrome 的辅助功能模式或使用私有窗口内容。

105 随后自行将 journal 清空为 **0 条**。但对同一 PID `87774`、kernel birth `1795498997565172`、WindowID `123707` 重新确认后，`AXFullScreen=false`、`AXMinimized=false`，AX 与 CG 几何均为 `(0,33,1224,923)`，仍是先前避让后的宽度，**没有回到登记的原始宽度 1470**。没有观测到完整中间帧，不能把 journal 清理原因确定归因于 App Exposé，也不能将记录消失记作 105 自动恢复成功。

为完成用户窗口的恢复，主执行者在核实原进程、精确窗口身份及正向普通窗口状态后，只对该窗口执行一次 `AXSetSize`，恢复至 `1470 × 923`。返回 AX error `0`；随后 AX 与 CG 均回读为原始 `(0,33,1470,923)`。这是**明确的手动恢复**，`automaticHostRecovery=false`，不能算作 105 或 107 的自动恢复验收。

原始操作记录位于授权 Mac 的 `build/experience-v24/legacy-chrome-manual-restore.json`；临时执行 helper 为 `restore-original-chrome.swift`。之后只提交一次正常 terminate，确认旧版 PID `68771` 已退出。`/Applications/Nearpane.app` 的原 105 文件没有被改写，没有强杀、编辑 journal 或关闭浏览器窗口。

当前结论仅为：旧版已正常退出，目标 Chrome 窗口经单独手动恢复并由两套原生几何确认。**105 → 107 安装、升级和新版自动恢复仍须各自取得证据。**

## 偏好恢复责任

**`enabled=false` 是本次恢复与验收的临时设置，原用户状态为默认开启。** 在 107 成功接管后，应通过应用同一个正常设置 UI 恢复为 `true`，并保留真实读回。若最终不能启动 107，则应重新启动原 105 并通过正常 UI 恢复原设置。105 退出前保持关闭，避免它重新避让已恢复的窗口或新的验收目标；不通过直接编辑偏好文件恢复。
