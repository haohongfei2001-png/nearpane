# 工程 Release 生命周期 47084502035

完整 Release 与签名候选来自 `95b43b1646ea5219f646796f1ed41d9bca09f466`。该次正常产品流程为 FAIL。10 次单窗循环选择、离开与恢复组合组、指定组合组成员选择共 13 次取得双重物理确认。第 14 次为拆组前选择 A1 的 `holdCombinedForSplit`，未取得双读。

原 worker 36988 正在健康巡检已隐藏的 A1（进程 35821、birth 1796293964876908、窗口 55、home 12、parking 28）。CG 读取得到相同进程 birth，窗口仍离屏。AXWindows 列表返回后，原进程列表中下标 0 的 AX 元素通过进程检查，但取其窗口号返回 `-25201`、输出号为 0。原始记录未确定该项对应 A0、A1 或其他表面。绑定扫描的 uptime 为 1058.633233 至 1058.688725；第 14 次按钮 AXPress 开始于 1058.635646，返回 0。被动健康读以 206（身份未确认）停止，已用 102 ms，原预算 650 ms，完整观测数为 0。下一笔 HEALTH 回执于 1059.049276 报 218（须先归还）。至 1059.381790 才在归还路径再次观察到原 A1 正向绑定，此时原巡检期限已过。该次数据不能证明原期限内自然收敛。

Host 正常关闭前的两次读数均显示 53、55、56 在原 home 12 可见，原框保留。两名原 worker 末行均为 closed，owned=0、pendingDrained=true、engineDestroyed=true。A、B 夹具均正常退出，CI 清理创建的普通桌面 12，回到原 current 1。黄色恢复、原生分屏、原 Host 崩溃、同 profile 重启、自动新窗与关闭退出均未执行。独立原生分屏系列另有证据。

[原始作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47084502035) · [作业与原件 SHA-256](manifest.json) · [原始日志、收据及候选构建摘要](raw-evidence.zip)
