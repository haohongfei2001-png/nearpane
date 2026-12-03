# 工程 Release 生命周期 47089460278

本次完整 Release、验收 Host 和 worker 来自 `6d034f063c5a1386fa6bbade54c014cb8d5ffbfc`。正常产品流程停在拆组，结果为 FAIL。14 次正式选择均取得双重物理确认，其中包括上一轮中断的拆组前 A1 选择。本次未出现前次 `listed-window-number/-25201`，没有实测到该错误后的有界重读。

拆组操作先交回原 worker，然后为拆出的组创建新 worker。新 worker 39110（birth 1796295826435916）须先通过对自身透明测试窗 89 的资格检查。原 home 12 的两次初始读取一致。移到 parking 30 在 5.475 ms 取得归属确认，在 37.322 ms 内取得两份完整隐藏读数。随后它将同一窗口发往原 home 12。第一次读取在 0.161 ms 时仍只看到源 30。返程共进入两次归属读取，497.163 ms 时结束，原有 120 ms 归属确认期限内没有取得成功证据，完整窗口读取数为 0。`restore-member` 和 `finish-canary` 均为 status 4、detail 214。Host 的 LAUNCH 回执还持有两项资源，接着冻结并归还。同一段时间内，Host 的第 347 次桌面读取已于 1149.840403 返回，至 1150.332839 才结束本次处理，余下处理时间为 491.801 ms。两进程的时间区间重叠。worker 原记录只有首轮分项，第二轮和两轮间的耗时无法归属于某一系统调用。

在单独的 shutdown 中，测试窗 89 归 home 12、关闭，parking 30 成功销毁。原三窗 53、55、56 在 1150.689786–1150.694233 和 1150.878073–1150.910708 两轮均在 home 12 可见且保留原 frame。三个 worker 的末行均为 closed、pendingDrained=true、engineDestroyed=true、owned=0。两夹具退出码均为 0。CI 删除临时普通桌面 12，完整桌面清册与原始清册一致，当前桌面回到 1。黄色恢复、原生分屏、原 Host 崩溃与同资料恢复、新窗接入、窗口关闭、原应用退出的生命周期验收均未执行。

同一 profile 的 `stage-groups-v2.json` 最终保存了 53、55、56 三个单窗组，均无 `activeGroup` 或 `verifiedActive`。可见性账本 `stage-visibility-v1.json` 的 `owned` 为空。拆出的 56 已持久化为独立组，随后选择它的操作未取得单窗可见和精确焦点。上面的 FAIL 包含了这一步。

[原始作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47089460278) · [成品及 112 份原件的 SHA-256 与运行结论](manifest.json) · [原始日志、收据与构建摘要](raw-evidence.zip)
