# 混合组测量 46551584109

[云端运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46551584109) 在首次受测单窗组点击后失败。原三个窗口全部归还，独立 Space 清册仍多出 18。未取得本次混合场景资格。

[Actions 原件](raw-evidence.zip) 为 artifact 15442670746，262373 字节，SHA-256 为 `59f38626d2d422ae39a9b23ad8227989fd0a54e339d10c0cea356894ea41b966`。原运行 revision 为 `9e0b681aa8b92a677238cb0d23b828f7eaab97d2`，job 为 142316047669。压缩包保留两个夹具日志、Host 原始 trace、受测请求、成对显示帧、逐输入计时、worker 日志及独立清理读数。

| 实际输入 | 点击至真实反馈帧 | 首次观察到窗口变化 | 完整目标组可用 | 双物理确认 | 事务结束 | 保留任务结束 | 接受到实际出队 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 准备阶段冷启，选中 53 | 未观察 | 1885.774 ms | 2205.108 ms | 2270.499 ms | 2472.503 ms，成功 | 2472.393 ms | 5.713 ms |
| 第一笔混合单窗组，目标 55 | 未观察 | 306.250 ms，系统接管归还期间 | 未观察 | 未观察 | 61.295 ms，失败 | 318.339 ms | 9.608 ms |

逐笔源为 `runtime/product/selection-timing.json`。两笔接受时均无正在运行的前序事务。准备阶段完成后已组建真实跨应用双窗组 53/56 与单窗组 55。计划的 12 笔测量只发出第一笔，未发出双窗组或指定成员点击。两笔输入由真实 AX 按钮发出。第一笔受测输入前，独立实屏流与排除原面板流在同一显示 tick 21896012000 读到原卡及干净基线；同一作用域内缺少动作后可归因的虚线呈帧。受测点击至模型接受为 4.853 ms。

## 首个拒绝边界

原始 `runtime/product.stderr.log` 中，桌面 reader 的 revision 57 从 913.086001375 到 913.128638875，跨过 913.101230042 的 AXPress。两端均实际读取 7 个 owner，3 个 regular、4 个 nonregular、0 个 lookup unavailable。公开 CG 行 38→37，扩展行 42→41，符合初筛条件的行 25→24，接受行 20→19。唯一目录问题为 `windowRosterChanged`。Host 在 913.132717292 发布这份不完整目录，在 913.132920417 接管，随后原任务失败并归还。原 Dock 读数为 ordinary，产品预览暂停和 drain 都已完成。

B 夹具的 AppKit 日志 `runtime/FixtureB/stderr.log` 在 912.970256125 观察到其 `NSLocalWindowSharingWindow` 78（PID 22783，birth 1796088401547292），在 913.15663575 第一次观察到它消失。原目录的消失行未附窗口号。这一时间范围包含 revision 57，仍缺将 78 指认为该行、或将其归因给哪一条录屏流的直接读数。A 夹具的共享辅助窗 76 在此前已观察为消失。

## 归还与额外 Space

三个原窗 53/55/56 在两次独立读数中均为原 frame、可见、位于原验收桌面 12。两个受控夹具均正常退出。三个 worker 的终态全部为 closed、pendingDrained、engineDestroyed、owned=0，确认销毁的 worker Space 为 13/14/15/16/17/19/20。CI 清理确认其创建的普通桌面 12 已移除，原 current 为 1。

`runtime/product/feedback-frames.jsonl` 的第一轮排除流启动后，910.851101750–910.911980167 的普查仍只有 17 等原有 Space；主显示流调用启动前的下一次普查 910.912166708–910.916240375 已出现 18。此时仅排除流已启动。额外 18 在观察器终止后仍存在。`runtime/product/mixed-original-home.json` 连续独立读到它为 type 3，未读到 occupant 或 owner。此记录定位了出现的时间边界，未取得创建者身份。外层 `allFixtureAndDesktopCleanupConfirmed=false`；内部 Host 的原窗归还和普通桌面清理不足以签发混合资格。
