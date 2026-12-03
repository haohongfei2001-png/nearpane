# 26de 原签名窗口避让：第二轮实际验收

**原结果仍为 FAIL；6 项实际检查通过。** 本轮使用同一份已签名的 0.0.2（107）候选，源码 `26de1d48713d110eb5b4c1ceffdf440b2bd979f2`，没有重建或重签 Host。仅 observer/runner 更新至 `8c822eb890303dbbe88ed132e2f151adf05f0a18`；5 个脚本在独立私有 stage 中逐一核对 SHA，未修改 Mac 主 checkout。runner 实际 exit 2，耗时 39.46 秒。

## 已完成的真实增量

原签名 Host/自有 target 身份、外部普通窗口隔离、正常无参数启动与私有资料锁、两窗真实 AX/CG 避让及原始 journal 一致、真实 App Exposé、真实 Mission Control 均通过。两个 `pendingFrames` 均为空；两次系统总览期间恢复记录没有丢失。此次实际原生编译了新增 observer，并保留它的详细诊断。

Host PID 为 27969，CDHash 为 `592f18bc47e870425f0bdbc33fcd3b248fca6c8c`；target PID 为 27944，进程出生标识为 `1796149613367829`。这些身份及真实 App 原字节 SHA 见 `receipt.json`。它们不构成尚未完成的最小化恢复或整体发行 PASS。

## 已定位的观察器拒绝原因

`077-target-command-minimize-first.json` 的命令由精确 nonce/进程的自有 target 接收。`133-final-owned-target-manifest.json` 保存实际 `windowDidMiniaturize` 事件：uptime `1112864.59555975`，WID `133263`，`minimized=true`、`visible=false`。事件与命令 ID `60ad658f-ee0c-4888-a90a-954fca076e55` 相同。

新增诊断发现：最小化后的 exact owned 元素仍是 `AXWindow`，PID、唯一 identifier、标题及 applied frame 一致；`AXMinimized=true`、`AXFullScreen=false`。但 macOS 27 报告的子角色变成了 **`AXDialog`**，不是 observer 限定的 `AXStandardWindow`。078 和 101 的两次 fresh AXWindows 读取均明确呈现这一事实，元素 hash 相同。runner 记录的 24 次失败原因均为 `ownedAXWindowIdentityChanged`。

078 的精确 CG 窗口行仍在动画阶段，`onscreen=true`；101 中针对 WID `133263` 的 `CGWindowListCopyWindowInfo(.optionIncludingWindow, ...)` 调用成功，但精确行为空。不能把这一状态视为窗口已经关闭，也不能把 AX 子角色变化写成产品取消了最小化。本次错误文本准确表达为“无法验证已最小化窗口”，原始 FAIL 保持不变。

## 最小化恢复仍未确认

076 与 110 的两条 journal 完全一致，SHA 均为 `f0ae4b90a4cf20b9d715fd6e91f5cfb7f918baba3588a3cd92067fbbbb18b59c`。110 是 cleanup 显式关闭本次隔离 profile 避让时、恢复尚未完成的读取；111 变为空 journal。

133 显示第二窗 AppKit frame 回到 original `[70,90,1400,763]`；第一窗一直最小化，其 AppKit frame 仍报告 applied `[0,0,1224,923]`。事件序列中没有 `windowDidDeminiaturize`。**没有走到取消最小化后的真实 AX/CG 原框读回，因此不得据空 journal 或正常退出宣称完整恢复通过。** 这也不是对隐藏恢复框的最终产品判定。

这组事实对生产恢复逻辑有直接诊断价值：生产 `windowLookup` 也使用 `.optionIncludingWindow`，当前 restore 先以 absence 退休记录，`ordinary` 还限定 `AXStandardWindow`。应使用严格绑定自有窗口的正确最小化观察资格，再验证正常 Quit 后取消最小化的真实结果；不把任意 dialog 接受为普通可管理窗口。

## 清理和系统状态均已恢复

cleanup 通过本次隔离资料的真实设置控件关闭避让，然后正常 Quit。113 的 Host kernel exit `waitStatus=0`；target 正常退出。原先临时隐藏的 PID 966、62872、87774 全部恢复可见，`externalVisibilityIssues={}`。此 cleanup 不等于“保持避让启用并单次 Quit”的尚未完成验收。

Stage Manager 在运行前经真实 Control Center checkbox 从 ON 改为 OFF，结束后恢复 ON（`2026-12-01T18:27:55Z`），UI 值和只读偏好值均为 1。随后关闭 Control Center，最终读取 AXWindows count=0；Host/target 列表为空。Music 保持原 PID 71702，未出现 onscreen 窗口；没有操作其界面或 transport，也未读取歌曲或歌词。GUI 已明确归还 root，随后仅执行原件读取与本地归档。

本目录收录 31 份原字节证据，共 75,081 字节，每份均按 Mac 原件的大小与 SHA 校验。`archive-manifest.json` 另列出运行目录全部 135 份文件的身份；未全量复制。没有桌面截图、个人窗口图像或文档内容。原始第一轮 FAIL 仍保留在相邻目录。
