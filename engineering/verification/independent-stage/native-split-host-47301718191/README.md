# 完整工程宿主原生分屏单项 47301718191

原 PR 源码 `7b12a9d5e3e296ddf78005f11a654afdf403331e` 在标准 `xcode-27` runner 执行 `native-split-host`。完整 Release 构建及 bundle 签名检查通过。运行环境是 26A434、SIP disabled。该次 `fullScreenSplitView=FAIL`，`R4ProductPath=INCOMPLETE`。[GitHub 作业 144934636666](https://github.com/haohongfei2001-png/nearpane/actions/runs/47301718191/job/144934636666) · [完整原件 15825980963](https://github.com/haohongfei2001-png/nearpane/actions/runs/47301718191/artifacts/15825980963)

## 第一处失败

Controller 双读了原三窗及目录。Host 通过侧栏的一次真实 AXPress 选中原窗 52，`R4SwitchConfirmed` 两读和 `R4SelectionSettled` 为同次选择。原 home 是 12，窗口 54、55 的单窗组分别持有在 Space 14、15。原窗 52 左平铺的系统菜单唯一，AXPress 返回 0。

原窗 52 随后在原生半屏 Space 16，正向清册为 [20, 16]，显示器的当前普通桌面仍为 12。45 次完整观察均读到原宿主面板 69 的 AppKit 可见、CG onscreen 及唯一 CG 可见描述；`demandBlocked` 全部为 false。首次读开始的 uptime 为 1011.358803，末次读结束为 1018.243197。等待面板让位的条件始终未成立，分屏验收器的同伴观察和配对均未开始。产品的独立系统接管记录另证实 54、55 已回 home 12：54 在 uptime 1012.553988、1012.572630 两读确认，55 在 1012.583172、1012.591391 两读确认；1012.591414 完成两窗归还。配对输入、两窗共享半屏及本次配对分隔窗均无成功收据。

## 原窗口和清理

取消探测识别出原靶窗的唯一 nonce 标记，原窗 54 的 AX 与 CG frame 仍为 [400, 386, 250, 202]；`targetNotInRightHalf` 后未发送取消输入。夹具对原窗 52 发出的退出收到了 ACK，原 AXFullScreen 再读为 false。实际原窗仍在 type-3 Space 20，原 frame 保留、offscreen、home 12 反向匹配为 0。关闭宿主时原窗 54、55 在 home 12，原 frame 与身份均匹配。关停事件报告 released，三窗合并归还未通过。

独立 Controller 的原目录读回仍多出 16（原始清册含两笔 16）、20、21。原 worker JSONL 记录三次创建（13、14、15）及其对应的三次成功销毁。14、15 分别在 uptime 1012.456922、1012.512744 销毁，落在原生半屏观察期内。其终态为 closed、engineDestroyed、pendingDrained、owned=0。该独立读回另证实原 worker 34592/birth 1796375425659902 已消失（内核 errno 3）。同一 profile、Host 配置和 ledger 的匹配收据 `confirmed=true`，独立原三窗及目录归还 `independentWorkersAndHomeReturned=false`。两个原夹具均经 `ownedWindowQuit` 正常退出。CI 桌面清理程序 exit 0，但清理收据为 `FAIL/systemObservationTimedOut`，current 12、originalCurrent 1。重启、新窗、关闭、应用退出生命周期未执行。

`raw-evidence.zip` 保留产物选定 JSON/JSONL、日志和三张正常选择阶段的 PNG 原字节，包括三窗基线、Host 事件、tile/cancel 请求及收据、独立归还、worker 与各清理记录。`manifest.json` 记录 Actions 完整 ZIP、候选 ZIP、选集和每个选定文件的 SHA-256。
