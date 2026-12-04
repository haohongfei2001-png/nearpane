# 原 Window 菜单打开后的第一次原窗口复读

[GitHub Actions 47321624341](https://github.com/haohongfei2001-png/nearpane/actions/runs/47321624341/job/145002296306) 使用新 runner 1000063116。原 R4 侧栏选择已经执行。实际验收 Host 为源码 `be4454f8` 的 ad-hoc Release，外部验收工具为 `90ae70f4`。Host 自报 PID 2602、birth 1796382288698976，包版本 0.0.1（105），包标识为 `com.holdsnow.nearpane.independent-stage-candidate`。对照存档中真正运行的可执行文件，SHA-256 是 `8f9ae261a28816cbf949384d35a6bfc0b8922c09090482efd8d70131da7947c5`，CDHash 与原进程一致，Mach-O 指令区与首次编译供体一致。进程所有者回收 Host 并记录退出码 1。[完整身份、路径及指令哈希](host-identity.json)

验收在发出左分屏操作之前停止。原进程 2364 的原 Window 菜单于 uptime 172.001780 发出 AXMenuOpened，172.121133 的首次失败为 `originalWindow`。失败后的 AXWindows 复读返回 0，列出 52、54。这项复读只含窗口号。原身份检查还包括唯一匹配、PID、角色、子角色、最小化状态、nonce 标题和与原 AX 对象相等，现有证据无法确定其中的具体失败项。左分屏操作、选择器、侧栏退出、第二窗命中、配对、拆分和独立取消均 NOT RUN。

收尾两次独立读取确认原窗 52、54（PID 2364）和 55（PID 2373）的原 frame、可见性和借用普通桌面 12 的双向归属。原 worker 2612 销毁所管 Space 15，终态 closed、engineDestroyed、pendingDrained、owned=0。两个 fixture 均正常退出。系统清理收据为 cleanup=true、current=originalCurrent=1，临时桌面 12 已移除。整项宿主分屏专项仍为 FAIL。[61 件原始文件](raw-evidence.zip) · [完整及逐项 SHA-256](manifest.json)
