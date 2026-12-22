# b482f5cb 托管侧栏与桌面归还

2026-11-30，提交 b482f5cbac6fbd2ed9310a687e8311d7fd540a81 的完整 Debug 构建和原生随手记 23 项通过。右、左、六模块右、顶、底各启动了独立的 Host 和文档进程。五个候选均在首次呈现面板前拒绝了窗号与 AppKit 事件循环的联合检查，未执行侧栏压力场景或滚轮输入。EdgePanel 延迟分配 WindowServer 窗号，原日志没有拆分两个前置条件。[运行 46443808897](https://github.com/haohongfei2001-png/nearpane/actions/runs/46443808897)

显示模式恢复，原普通桌面重新选中。清理对窗口 129 读得精确 CG 行、所创建桌面的成员关系、PID 357、birth 1796050277141946 和低于桌面层两级的 layer -2147483625。其活动进程代码通过 Apple 签名检查，标识为 `com.apple.wallpaper.agent`。加入前原桌面的壁纸成员列表为空，既有门禁拒绝移除新建桌面。此次清理未记录该窗是否覆盖完整显示器。

原始 artifact 为 80,217 字节，SHA-256 为 `f36da00296b60b723ac60cbcbf53bd90952ad16a6371ff02347fde11e0dd2b45`。[原始 artifact 15391687397](https://github.com/haohongfei2001-png/nearpane/actions/runs/46443808897/artifacts/15391687397)

归档保留原路径及全部 34 个 JSON、24 个 log 的原字节，SHA-256 为 `c1b1c8e3256663157a63684c651d1e13039b6e72b9456660b15c5f16d8fa8ce7`。[原始读回与日志](raw-receipts.zip)
