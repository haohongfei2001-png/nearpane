# Riftlet 内建截图：连续会话、等待取消与文件归属

**2026-11-29 · 0.0.0 发行修复。** 产品依据为 [产品宪章](../../PRODUCT_CONSTITUTION.md) 的固定槽位和可点击取消盖片裁决。本页描述当前实现与待验收项，不代表正式发行或真实截图已通过。

## 使用与捕获路径

区域、窗口、全屏和默认模式保持原四个槽位。当前模式的取消盖片可以点击；Escape 使用原选择层的本地按键响应，不新建管理窗口或全局键盘监听。完成一张截图后保留同一连续会话；切模式只改变下一次选取，不能改写已确认请求的模式和目标。取消终止会话及未完成请求，已承认的截图保留。

区域和全屏使用 ScreenCaptureKit 显示器过滤器，按进程身份排除当前 Nearpane 的所有窗口。原侧栏与取消入口在取帧、编码和文件处理期间保持可见；选择覆盖层沿用原会话。窗口模式继续使用上游已选定窗口的 `screencapture -l`，不会切换到交互式系统选择器。两条路径都保留真实屏幕录制权限检查，不绕过 TCC，也不启动 Spaces。

## 流与取消的生命周期

完整选区与显示器拓扑在确认时冻结。区域横跨多块屏幕时，每块相交显示器贡献一个 tile，保留完整矩形及显示器间间隙；不得缩成单屏、裁掉另一侧或静默回退到隐藏取消入口的捕获方式。每块显示器只接收第一个状态为 complete、尺寸正确的 BGRA 帧，然后停止对应流。原生队列深度使用 Apple 明确支持的最小值 3，单帧接收由独立的输出门限制。

取消和 30 秒请求期限同时使读取无效并发起所有已拥有流的停止。先得到某块屏幕的停止回执，不代表其他流已释放；失败的停止或输出移除继续保留所有权，后续请求先等待上一请求及其排空。晚到的内容发现、流准备或图像回调不能复活取消请求。

OS 的异步 start／stop 回调何时到达由系统决定；实现不会把仍未确认的 teardown 标为完成。原生 start 和并发 stop 都失败时，当前按启动失败处理；真实系统行为仍需在候选包中验证。

## 文件发布与完成的边界

PNG 合成、编码、完整性读回与原文件发布在 AppKit 之外进行。文件使用私有目录中的独占 reservation、描述符相对操作、禁止跟随符号链接和不覆盖目标的硬链接发布；不制造 macOS 系统截图 xattr。收录来源仍为 `applicationScreenshot`。

文件发布完成不等于本次交付已经完成。过滤后端把已发布文件与待承认的所有权记录一起返回；Controller 在最后一次会话与启用状态检查后，紧邻 `onCapture` 同步承认，中间没有 await 或状态回调。承认与取消通过锁建立确定顺序。

- 承认前取消、异常、丢弃结果或提前返回，仅清理与原 reservation 的 device／inode／birth 和完整 FileSignature 匹配的本次 stage／final 文件。
- 空 stage 已删除时仍能清理本次 final，避免取消图片在后续恢复中重新出现。
- 已承认文件不因随后取消而删除，仍按成熟的收录、重试及恢复规则交给 Riftlet。
- 名字被替换、文件内容改变、目录改变或出现符号链接时不误删其他文件；不搜索和追删已改名文件。

窗口模式保留上游的完成与恢复语义，不套用过滤后端的待承认记录。

## 构建与可复验测试

上游锁定 Riftlet 1.0.12（69）、提交 `51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f`。与先前 1.0.11 相比，103 份选定原件（含 8 份浏览器资源）逐字节相同，捕获适配、资源路由补丁和各自摘要保持不变；三处独立应用 UI 修复与 Nearpane 现有槽位／取消／历史保护逐项对照，见 [上游核对收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)。适配锁、两个补丁和新增源码由 [依赖流程](../../Dependencies/README.md) 核验。Host 单独记录捕获适配来源；更新上游来源元数据需使用 build 101 的新模块资源，不覆盖已公开 build 100 ZIP。

`Tests/NearpaneTrayTests/FilteredScreenshotCaptureTests.swift` 使用正式 Swift Testing，覆盖完整跨屏几何、显式倍率策略、间隙、不合法选区、晚回调丢弃、停止回执屏障、失败所有权保留、真实文件发布后的 Task 取消和替换路径保护。测试不启动 SCStream、不捕获屏幕、不打开窗口、不申请 TCC。`TrayCaptureSessionTests` 的正常连续交付与取消后迟到输出用例也使用同一待承认文件记录，验证 Controller 的实际接线及旧会话隔离。

复验入口：

```bash
python3 -B scripts/test-dependencies.py
python3 -B scripts/test-public-release.py
bash scripts/test.sh --filter 'FilteredScreenshotCaptureTests|TrayCaptureSessionTests'
```

2026-11-29，新正式测试文件已在 Mac 的独立 SwiftPM 验证包中以相同捕获源码运行，9／9 通过，记录见 [原生 Swift Testing 收据](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/filtered-capture-formal-spm-tests.json)。这不是完整 Nearpane target：增强的 Controller 集成用例、完整 Host suite、正式 App 构建和原生候选仍必须各自复验。先前 scratch CLI 的 9 项探针另存原始收据，不替代这些门槛。

## 尚未取得的实际证据

当前已知设备有两块 2x 显示器，没有观察到真实 1x／2x 混合组合。后端显式使用发起选区的参考屏倍率；可参数化为最大原生倍率进行比对，二者都保留完整选区。混合倍率像素规则、跨屏时序、间隙透明度和实际 SCK 图像方向尚未验收，不能对外宣称通过。

Controller 的 `quartzFrame` 来自 `CGDisplayBounds`；创建流前要求同 display ID 的 `SCDisplay.frame` 与冻结边界一致。该比较防止坐标混用，不能替代真实快照及像素读回。最小同 2x 实验是在 Quartz 矩形 `(-128, 200, 256, 128)` 两侧分别放置任务自有不透明窗口，确认覆盖完整，再以 `screencapture -R` 保留原始图像，核对 512×256 尺寸、两侧标记、接缝及方向，与候选过滤输出比较；不得捕获其他应用内容充当材料。

合入后的真实验收还需确认：区域和全屏等待中鼠标 X 可达、输出排除仍可见的 Nearpane、X／Escape 真正停止且无迟到收录、连续截图和切模式正常、原窗口路径保持可用。系统截图目录监听及 AI 草稿附加各有独立验收，不因本后端源码测试通过而自动计为通过。

API 依据：[Apple queueDepth](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/queuedepth)、[WWDC22 ScreenCaptureKit](https://developer.apple.com/videos/play/wwdc2022/10155/)、[SCDisplay.frame](https://developer.apple.com/documentation/screencapturekit/scdisplay/frame)。
