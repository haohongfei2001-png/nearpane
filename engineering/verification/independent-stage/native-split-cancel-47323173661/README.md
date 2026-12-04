# 独立取消的真实输入、窗口归还与全类型 Space 清册失败

**独立取消专项 FAIL。** [GitHub Actions 47323173661](https://github.com/haohongfei2001-png/nearpane/actions/runs/47323173661/job/145007565156) 使用全新 runner 1000063118，独立事务 `8c384c71-2ff9-4205-8c1c-cb6865c19697`。Host 为源码 `be4454f8` 的 ad-hoc Release，PID 3445、birth 1796382918265422，实跑映像 SHA-256 为 `8f9ae261a28816cbf949384d35a6bfc0b8922c09090482efd8d70131da7947c5`。原供体与实跑 Mach-O 指令区一致。外部工具为 `73e04573`。[身份、路径、版本及签名原值](host-identity.json)

| 项目 | 结果 | 实际观测 |
| --- | --- | --- |
| 识别原半屏、原选择器和原生 Space | PASS | source 51、sibling 53 同属原 PID 3204、birth 1796382912728749，原普通桌面 12。两次请求独立确认原 divider 82 和 Space 16，关联原 tile 的 nonce、窗口号、进程和时间。 |
| 检查普通侧栏是否持续撤下 | FAIL | 同一显示器 (0, 0, 1024, 768) 上，原 Host 面板 68 在 238.041830 读到 clear，238.229447 再次相交。交集高度从 20 变为 184、20、376，原 51 的成员始终为 `[20,16]`。240.564444 至 244.274691 的 20 次原半屏采样均读到原生 Space 16、面板 68 可见及在屏、alpha=1，实际交集 (778, 35, 240, 376)。其中前 19 次产品快照标记 `snapshotFresh=false`，最后一次 `appKitPanelVisible=false` 且 `demandBlocked=true`，WindowServer 此时仍报可见。244.542721 开始的 pair 以及之后的 cancelPicker 采样才均为 clear。 |
| 取消动作与普通全屏保护 | PASS | 强制取消的夹具拒绝配对输入。确认原分隔/来源后于 uptime 245.155905–245.162431 向选择器发送 Escape。route 为 `originalChooser`，`exitRequests=[]`，无全屏切换。 |
| 取消后原窗回家 | PASS | 245.531888 与 245.619976 两次确认原 AX 对象、AXFullScreen=false/error0、原 frame、在屏及原普通桌面 12。末次外部检查也核实 51、53、54 的原身份、原 frame 和双向归属。 |
| 恢复后宿主后续状态 | FAIL | `sourceReturnBeforeOwnerFocus=[]`、`ownerFocusCommandIssued=false`、`returnObservations=[]`。Host 收尾两读成功，专项要求的原调度组恢复证据缺失。 |
| 原 worker 与 fixture | PASS | Worker 3461/birth 1796382920601826 及 3744/birth 1796382933125467 都 closed、engineDestroyed、pendingDrained、owned=0，独立控制器按原 birth 两次分别确认进程已消失。两 fixture 正常退出。两 worker 日志中创建的 14、15、22、23、24 均有 destroy 返回 0。 |
| 所有类型 Space 清册 | FAIL | 三份只读外部收据 `split-home-and-worker-exit-{0,1}.json` 和 `split-original-home.json` 依次于 269.419760、289.492931、309.600269 观察到初始 `[1,4,5,6,7,8,10,11,12]` 外多出 21。末次 opening 与 closing 相同，Space 21 type=3、occupants=[]。上述两个原 worker 的原件中没有创建 21 的记录，其来源 UNKNOWN。 |
| 借用的普通桌面和末次全类型清理 | PASS / UNKNOWN | CI 系统收据证明清除普通桌面 12 并回到原桌面 1。`ci-workspace-state.json` 的 original/latest managed-display 目录都只含 1(type0)；此目录没有全类型 Space 列表。此后 Space 21 是否消失 UNKNOWN。 |

原件把 `nativeSplitCancel` 标为 FAIL、`overall` 标为 INCOMPLETE。后续桌面操作已停止。77 件原始证据逐项核验。全部原始日志独立保存，3 个相同图片成员引用前一次校验过的工件。[原始文件](raw-evidence.zip) · [完整工件及逐项 SHA-256](manifest.json)
