# 最后可见 A0 的正式 Host 首次定向实测

工程 Release `9493c6d8` 的真实 R4 单选只保留 A0（52）可见，A1（54）和 B（55）仍在原隐藏租约。原 owner 确认黄色按钮，52 次取样中前台一直为 FixtureA。首样中原 AX 焦点是 A0；随后 51 次原 owner AXFocusedWindow 读得 -25212。第 2 样读到一张独立 Dock 窗口图标但 AXMin 未读到；其后的 50 样均见 A0 原生最小化、仍属于原 home 且 Dock 图标存在。没有键盘输入或恢复组点击。[运行 46520392636](https://github.com/haohongfei2001-png/nearpane/actions/runs/46520392636)

黄钮请求后 755.455ms Host 记录 screen-parameters-observed，759.275ms 停止原最小化观察器，760.215ms 因 NSApplicationDidChangeScreenParametersNotification 清除待处理项。原件在该黄钮区间没有匹配的 AXWindowMiniaturized、已确认的原 notice 或 op14 入口；原解析器给出 NOT_DISPATCHED，严格回读为 NO_MATCHING_REQUEST_IN_TRACE。Host 报 yellowRetirementOrRestoreUnconfirmed。收尾经原夹具确认标准恢复，Host 双读三窗归家。不能把收尾归还作为黄钮退休成功。

原 worker 为 Space 13、14、15 各留下 create/destroy；唯一 lifecycle/WAL 归还，独立进程读取原 worker ESRCH。两个相隔 20.131s 的独立终态样本均确认原 52/54/55 号窗可见、处于原 home 12、frame 正确。两次均多读到 Space 17，原清册的成员均在。此版未输出该差异项的类型和占用者，因此身份和创建者待证，两个独立终态均为 UNKNOWN。两个 fixture 正常退出，CI 创建的普通桌面 12 归还。[逐文件校验及两份目录读回](manifest.json) · [原始工程收据和日志](raw-evidence.zip)
