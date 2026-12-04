# Chromium 辅助功能初始化：0.0.2 只读调查

日期：2026-12-01。范围：核对已安装 Nearpane 0.0.1（105）退出恢复时，Chrome 的 `AXWindows` 返回成功但数组为空的原因。此调查没有修改产品逻辑，没有写入 `AXManualAccessibility`／`AXEnhancedUserInterface`，没有修改恢复记录，也不构成浏览器窗口恢复或全屏识别已通过的证据。

## 官方来源与准确语义

1. **`AXManualAccessibility` 是 Electron 提供的扩展。** [Electron 官方文档](https://www.electronjs.org/docs/latest/tutorial/accessibility) 将其描述为第三方辅助工具在应用元素上设置的手动开关；不能据此假定 Chrome／Edge 提供同名属性。本次两个浏览器读取该属性均返回 `attributeUnsupported`（-25205），没有尝试写入。

2. **Chromium 的 `AXEnhancedUserInterface` 代表完整屏幕阅读器支持。** [当前 BrowserCrApplication 源码](https://chromium.googlesource.com/chromium/src/+/HEAD/chrome/browser/chrome_browser_application_mac.mm) 明确称该属性未公开文档化。其设置路径进入 `kAXModeComplete | kScreenReader | kFromPlatform`。源码为启用请求设置 2 秒防抖；反复请求会重启等待，迅速 true→false 可取消启用。[官方浏览器测试](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/chrome_browser_application_mac_browsertest.mm) 等待 3 秒后检查状态，并验证 VoiceOver 启用时忽略其他客户端的关闭请求。

3. **该设置不属于外部调用者的独立租约。** 上述源码将模式保存在浏览器进程自己的 `ScopedAccessibilityMode` 中；它不会随外部 `AXUIElement` 释放或探针退出自动撤销。防抖启用完成后，内部请求计数归零；后续 false 可以撤销非 VoiceOver 的完整模式。因此，“先读 false、设置 true、结束时写回 false”不能证明不会影响另一辅助工具。它不适合在 Nearpane 的短命只读 reader 中每次采样启停。

4. **公开的应用 `AXRole` 读取存在更小的按需初始化路径。** [Apple 的 `kAXRoleAttribute` 文档](https://developer.apple.com/documentation/applicationservices/kaxroleattribute) 定义角色为每个辅助功能对象必须提供的属性；[读取 API 文档](https://developer.apple.com/documentation/applicationservices/1462085-axuielementcopyattributevalue) 定义 `AXUIElementCopyAttributeValue`。Chromium 的 `accessibilityRole` 实现会按需启用 general 模式；启用 Sonoma refinements 时为 `kNativeAPIs`，否则为 basic 模式。上述官方测试明确验证应用 Role 读取立即启用 native 模式。[2020 年原始变更](https://chromium.googlesource.com/chromium/src/+/95ffeb855c7b84cc6654ff4c4c9e7303785dc241%5E!/) 将该路线归因于与 Apple 讨论后的建议；这不是 Apple 对所有第三方应用行为的保证。

5. **Native 模式与完整网页辅助功能有区别。** [Chromium 模式说明](https://chromium.googlesource.com/chromium/src/+/HEAD/content/browser/accessibility/README.md) 区分浏览器自身 UI 的 `kNativeAPIs` 与网页的 `kWebContents`；[AXMode 定义](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/ui/accessibility/ax_mode.h) 定义 complete 模式还包括网页树、行内文本框和扩展属性。`AXEnhancedUserInterface == false` 并不证明 native 模式关闭，也不证明顶层窗口应当为空。官方测试证明模式变化，没有保证它能修复任意 `AXWindows == []`。

## 当前实现核对

`AXMetadataReader.readAX` 和 `PublicBoundaryAvoidance.snapshot` 直接读取应用的 `AXWindows`，没有预读应用 `AXRole`，也没有设置上述两个扩展属性。窗口级 Role 检查只发生在已取得窗口元素之后。

这是一个可检验的初始化假设。不能只凭源码存在按需初始化就认定该假设解释了本机症状。

## 本机实际探针

由发行主任务执行，仅记录窗口级元数据，没有读取或保存网页 URL、页面内容、窗口标题。没有设置上述扩展属性。

| 项目 | Chrome，PID 87774 | Edge，PID 62872 |
| --- | --- | --- |
| 读取 `AXManualAccessibility` | -25205，unsupported | -25205，unsupported |
| 读取 `AXEnhancedUserInterface` | success，false | success，false |
| 读取应用 `AXWindows` | success，0 个 | success，1 个 |
| 读取应用 `AXChildren` | success，1 个 | success，2 个 |
| 读取 `AXFocusedWindow` | -25212，无值 | 存在 |

Chrome 的最小公开探针结果：

- 预读前，`AXWindows` 为 0 个。
- 读取应用 `AXRole` 成功，值为 `AXApplication`。
- 随即重读及 500 ms 后重读，`AXWindows` 仍为 0 个。

**因此，应用 Role 预读在本次实机状态下没有恢复窗口清单，不作为已验证修复进入产品。** 没有继续设置进程级 Enhanced 模式。

同期 AppleScript 报告 Chrome 有一个窗口，`visible=true`、`minimized=false`，bounds 为 `(0, 33, 1470, 956)`。这里 bounds 是四条边坐标，不是 `(x, y, width, height)`。恢复记录中的 WindowServer 编号 `123707` 仍能通过指定编号查询取得，返回中没有 on-screen 键。**这些观察尚未将 AppleScript 的窗口与恢复记录的 WindowServer 编号绑定为同一窗口。** 不据此判定旧窗口关闭、删除恢复记录，或将未知全屏状态放行为普通桌面。

## 对 0.0.2 的结论

- 保留现有权限、进程代际、窗口身份及几何所有权检查。
- 不加入 `AXManualAccessibility`／`AXEnhancedUserInterface` 自动写入，不改变用户辅助功能状态。
- Chrome 的空 AX 清单原因仍未被本调查确定；不可把“可能按需初始化”写成实际根因或修复结果。
- 已完成的退出恢复锁与分原因提示独立成立：暂不可访问的窗口保留恢复记录，已恢复窗口保持原位，不因另一窗口待恢复而重新避让。
