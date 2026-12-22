# 首次实际运行修复后的工程 Host

[GitHub Actions 47320333092](https://github.com/haohongfei2001-png/nearpane/actions/runs/47320333092/job/144997899884) 使用 runner 1000063115。宿主源码为 `be4454f8`，外部验收工具源码为 `18f407b2`。同一次运行的宿主自报 PID 2372、birth 1796381783722797、源码、运行路径和 CDHash。原始 runtime 可执行文件 SHA-256 为 `8f9ae261a28816cbf949384d35a6bfc0b8922c09090482efd8d70131da7947c5`；签名回读与原进程 CDHash 一致，签名为 ad-hoc。该映像与供体 ZIP 的 Mach-O 指令区 SHA-256 相同。工程标识 `com.holdsnow.nearpane.independent-stage-candidate`，包内 0.0.1（105），四项权限均由实际 Host 读到 true。[完整运行身份](host-identity.json)

原侧栏选择通过。原 Window 菜单 AXPress 于 uptime 163.492231 返回 0，原应用 PID 2328 在 163.577670 对原 windowMenu 发出 AXMenuOpened。最后的几何/命中读数 163.489965 早于 AXPress；后续没有菜单实屏命中读数。第一次观察前的上下文和原菜单链检查未在本版分项记录，无法确定其中哪项改变。Left 操作未发出。验收器报告 originalMenuTrackingOrFinalReceiverUnverified。原生侧栏撤下、第二窗命中、配对及取消均 NOT RUN。

独立收尾两读确认原窗 52、54、55 的身份、frame、可见与 home 12 双向归属，清册回归；原 worker 2551 已消失，终态 closed、engineDestroyed、pendingDrained、owned=0。两个原 fixture 正常退出，借用 CI 桌面系统收据 cleanup=true、current=originalCurrent=1。[61 件原始文件](raw-evidence.zip) · [SHA-256 清单](manifest.json)
