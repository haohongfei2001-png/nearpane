# 正式产品生命周期 47108389875

标准云端 macOS 在 `646e9114b230d7f98ae834d0cadeb1940baf88e9` 构建完整工程 Release。15 次原侧栏选择完成物理双确认，组合与拆分通过。第 16 次恢复选择尚未发送，原黄色退休已经失败。最终状态为 `UNKNOWN / productionRestoreIncomplete`，全屏、分屏及后续原资料重启、开窗、关窗和应用退出未执行。

原 Host PID 33576 的第三名 worker 35107 在 ticket 30 接手原应用可见性归还义务。原 #52 的 PID 为 33543，birth 为 1796302923528545，原 AXDialog 已最小化，同进程 #54 仍由该 worker 管理。在原应用 hide 后，两次完整读取确认了 macOS 选中的 Finder 桌面接收者（PID 353，birth 1796301984157358）。原应用 unhide 调用返回 false。随后原目标的进程、窗口号、frame、最小化和原桌面仍通过，在读 Finder 的 AXFrontmost 时得到 -25204。错误后系统前台仍是原 Finder PID 和 birth。该次失败未取得有效 AXFrontmost，亦未证实原 AX 根和接收者在出错瞬间仍是同一对象。

原 HIDE_MINIMIZED 自 997.743978 开始，到 998.329898 返回 status 2、detail 218、owned 3。此阶段早于取得 #52 的停车 Space、登记其移动责任和清除原生最小化。后续释放中再次读到 Finder 桌面，不能填回原事务。worker 交回原应用的可见性和已有两窗，并在原 profile 中清空自己的债务。

原 Host 返回 released=true，独立逐窗收尾仍未通过。最后 #52 的匹配 AX 窗口恰好一个，原 PID、birth、executable 与读取后的身份一致；AXMinimized 成功返回 true，ownerHidden 为 false，前向与反向目录均为原 home 12。其 CG 描述数与可见数均为 0，故原 #52 仍处于原生黄色最小化，未能证实可见与原 frame。#54 与 #55 均在 home 12 可见，位置与尺寸保留。三名 worker 均 closed、engineDestroyed、pendingDrained 且 owned=0。两原夹具在受控收尾中退出 0，CI 临时桌面已清除，原当前桌面 1 恢复。外层清理无法替代三窗产品归还。

[原始作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47108389875) · [两层成品与逐文件摘要](manifest.json) · [原始日志与收据](raw-evidence.zip)
