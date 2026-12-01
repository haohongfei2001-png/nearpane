# V2.4 CI：普通桌面基线的 AX 窗口身份缺口

日期：2026-12-01。调查阶段只读回读真实 CI 的日志和原生收据，静态核对相同源码；随后经发行主任务批准落实最小 C shim 修复。未重跑任务、修改 CI、改变系统权限或启动 Mac 界面。本文记录**失败原因、已完成源码修复及待完成的原生验证**，不计原生验收通过。

## 实际失败及证据

[运行 46647602101](https://github.com/haohongfei2001-png/nearpane/actions/runs/46647602101) 对应源码 `db9053e023b03e47ecbc6cd46610c62a71750e59`，[native job 142643112286](https://github.com/haohongfei2001-png/nearpane/actions/runs/46647602101/job/142643112286) 的依赖准备、变更契约测试、候选构建均成功。

失败发生于第 7 步 `Exercise the real native board in an isolated profile`，12:50:20—12:50:51，命令为：

```sh
python3 -B scripts/acceptance/experience-v24.py build/debug/Nearpane.app --empty-desktop
```

Host 与独立目标 `.app` 的签名准备完成。原生收据返回：

```json
{"status":"FAIL","checks":9,"error":"Native state did not complete: ordinary-desktop-before-fullscreen"}
```

进程退出码为 3。继承 V2.3 截图验收因前序失败跳过；证据上传成功。取回 artifact `15488653842`（37,947,884 bytes），从内存解读 `native/receipt.json` 与 `native/native.log`，未执行其中内容。

脱敏诊断摘录保存于 [ci-db9053e0-fullscreen-baseline.json](ci-db9053e0-fullscreen-baseline.json)，保留来源、步骤、全部检查名称和结果及最后一次实际状态；它明确标为字段摘录，不伪称原始收据全字节副本。

| 实际原生字段 | 结果 |
| --- | --- |
| 屏幕录制、物理输入权限 | 均为 `true` |
| AX 状态 | `available` |
| 快照 | `fresh`、`nativeFresh=true`、结构与拓扑有效、未达窗口上限 |
| Mission Control | `ordinary`，证据为 `signedDockAXListWithoutMC` |
| 独立目标身份 | `.app`，Bundle ID 为 `com.nearpane.acceptance.fullscreen-target`，自身及 Host 的 NSRunningApplication 读取一致 |
| 当前窗口 | 唯一 work window，PID 23080 / window 37，目标屏归属正确 |
| 目标窗口状态 | `fullScreen=false`、`minimized=false`、`presentation=confirmed`、`elementKnown=true`、`processBirthKnown=true` |
| 匹配置信度 | `corroboratedMetadata` |
| 精确 AX / CG 编号匹配 | **`standardNumberMatches=false`** |
| 最终呈现观察 | `unknown`，普通板已可见，但状态资格未成立 |

因此，本次失败不是 runner 无法启动、编译失败或 TCC 未授权。也不是此前裸可执行文件缺少应用 Bundle ID 的问题；本次独立目标 `.app` 身份已通过。空桌面阶段尚未到达，明确为 `not_exercised`。

## 静态定位：AX 身份桥复用了 Space ABI 门禁

CI `Set up job` 原始日志明确给出 **macOS 26.7.2，系统构建 25G332，镜像 macos-26-arm64 20261123.0526.1**。

该版源码链如下：

1. `AXMetadataReader` 读取标准窗口的角色、子角色及真实 `AXFullScreen`，随后调用 `AdmissionAXRead.windowNumber`。
2. `AdmissionAXRead.windowNumber` 先读 `AXWindowNumber`；没有有效正整数时，回退到 C shim `NPReadAXWindowNumber`。
3. `NPReadAXWindowNumber` 首先调用 `readOnlyABISupported()`；这个与 Space 私有读取共用的门禁只接受 arm64，且 `kern.osversion` 必须以 **`26`** 开头。
4. 当前 CI 的实际构建 **`25G332` 必定被此门禁拒绝**，因此不会尝试 `_AXUIElementGetWindow` 的只读符号查询。
5. `DesktopFullscreenObservation.fullscreenSampleIdentity` 仍要求 `axStandardWindowNumber == number`。失去精确编号后返回 `unknown`，最终普通桌面基线等待超时。

`Reader` 在非空但冲突的标准编号下会把置信度改为 `ambiguous`；本次仍为 `corroboratedMetadata` 且 `standardNumberMatches=false`，可据源码确定输出的标准编号为 `nil`，并非静默接受错号。目标是未覆写 AX 行为的常规 AppKit `NSWindow`，没有发现需要伪造其窗口号的夹具缺陷。

**证据边界：** 当前收据没有保存 `AXWindowNumber` 原始错误码或原始 role/subrole，不能把其公开属性失败精确写成某一个 AXError。已直接证实的是：精确编号没有进入快照，且现有回退在这次系统构建上被自身 ABI 门禁必然禁止。门禁实际比较的是 `kern.osversion` 系统构建族；其前缀不能等同 macOS 营销版本或 `kern.osrelease`。这是产品兼容范围问题，不能通过延长 timeout、修改目标窗口号或直接放宽普通窗口资格掩盖。

源码 `6b454f637c559e3b6583967e6eb7f10b81bdb4a1` 相对此失败版本没有修改上述读取链、身份分类器或目标实现；其恢复窗口修订不解决该缺口。

## 已落实的最小源码修复，等待原生验证

将 **AX 窗口编号只读桥的资格**与 **Space 私有 ABI 资格**分开。前者现仅允许 arm64 的 `kern.osversion` 系统构建族 25、26 尝试读取；每次仍检查 AX 元素类型、运行时符号存在、调用成功及正窗口号，并由既有 PID／出生时间／CG 编号／角色／几何和唯一映射核对共同决定身份。`_AXUIElementGetWindow` 仍是未文档化符号，本修复没有将其称为 Apple 保证的公开 API。

`ReadOnlySpaces.c` 的独立 AX 门禁调用 `include/AXWindowNumberABI.h` 中的小型纯解析函数。它校验 `kern.osversion` 的返回长度、终止 NUL、明确构建族及构建语法；符号函数指针改为准确的 `AXError (*)(AXUIElementRef, CGWindowID *)`，编译时检查对应宽度，输出仍从零初始化。空符号、错误结果、零窗口号及未支持的平台继续返回不可用。

Space 读取和调度的现有系统门禁保持不变；不扩大原生 Space 引擎支持范围，不移除 `fullscreenSampleIdentity` 的精确编号要求，也不把 title/geometry 匹配提升为正式编号证据。

测试新增 `Tests/NearpaneUITests/FullscreenAXWindowNumberABITests.swift`，沿用现有 `Fullscreen` CI 筛选，不创建新的测试框架。覆盖实际失败构建 `25G332`、现有 26 家族、合法 seed 后缀，并拒绝其他族、营销版本、畸形/嵌入 NUL/未终止/超长/截断响应。

本地已直接编译并执行生产解析函数，23 个输入断言通过，同时启用 ASan 越界检查和 UBSan。运行容器的 ptrace 条件不支持 LeakSanitizer，因此仅关闭泄漏检测；这段解析函数不分配内存。该检查不包含 macOS 框架、Swift 测试编译或实际私有符号读取，不能替代后续 Mac 与 CI 的原生验证。

后续必要验证为：同一 CI 环境返回真实 `standardNumberMatches=true`，完成普通桌面→原生全屏→普通桌面及空桌面路径；另在已支持 Mac 环境完成对应增量回归。若实际 `_AXUIElementGetWindow` 在目标系统上也不提供有效编号，仍应保持未知，记录真实兼容限制，不能据“允许尝试”声称支持已验证。
