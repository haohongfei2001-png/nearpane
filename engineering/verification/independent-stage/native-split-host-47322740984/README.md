# 原侧栏退出及拒绝未经命中的第二窗口

[GitHub Actions 47322740984](https://github.com/haohongfei2001-png/nearpane/actions/runs/47322740984/job/145006097183) 使用新 runner 1000063117。实际运行 Host 为 `be4454f8` Release，PID 2313、birth 1796382694840887、ad-hoc 签名。执行文件 SHA-256 为 `8f9ae261a28816cbf949384d35a6bfc0b8922c09090482efd8d70131da7947c5`，指令区与原供体一致。外部工具 `73e04573`，事务 `16494ea1-9789-4824-94d6-ee3c9fe911ba`。[实际进程、签名与来源](host-identity.json)

- **PASS 原生选择器出现。** 原窗口 50、52 属于 PID 2123、birth 1796382692445229。原左分屏菜单接收了 AXPress，之后当前普通桌面 12 上的原窗 50 转入原生 Space 16，原生 divider 83 的 AX/CG 边界为 (510, 0, 13, 768)，原窗 AX/CG 边界为 (0, 0, 510, 768)。
- **PASS 已采样的原选择器侧栏退出。** Host 原普通侧栏为 67，显示器边界为 (0, 0, 1024, 768)。tile 内它从可见交集 (778, 35, 240, 568) 的 15 个采样转为 21 个 clear，首次 clear 在 uptime 116.304554。pair 阶段两次、cancel 阶段三次均 clear，且均绑定同一面板和 Host。即使系统仍能描述 (778, 35, 240, 20)，原窗不在 on-screen 列表且没有置位 onscreen。时间离散采样，不能据此量出两次采样间的每一帧。
- **BLOCKED 第二原窗命中。** 原目标窗口 52 的 nonce/marker 匹配，AX 和 CG 均读到 (400, 386, 250, 202)。右半选择器的投影前提 `targetNotInRightHalf` 未通过，helper 未发出选择。配对和拆分 NOT RUN。
- **PASS 本作业故障退出的取消与归还。** 两次原浮动分隔条及原生 Space 证明后，原选择器收到一次 Escape，原窗已归还。两次独立物理读取确认 50、52、53 的原 frame、双向 Space 归属、身份、可见性和清册。worker 2320 与 2343 的终态均为 closed、engineDestroyed、pendingDrained、owned=0。两 fixture 原进程正常退出，CI 临时普通桌面 12 撤销，系统实读 current=originalCurrent=1。独立取消另组证据单列。

原始非二进制资料 73 件。归档保留该次全部原始日志。与前一工件逐字节相同的图片在清单中引用原成员，已逐项回读核对。[原始证据](raw-evidence.zip) · [完整上传工件与逐项 SHA-256](manifest.json)
