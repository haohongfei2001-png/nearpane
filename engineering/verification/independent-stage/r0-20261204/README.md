# 2026-12-04 R0 现场

08:48–08:53 UTC，Mac17,3、macOS 27.0（26A428）、SIP 开启。标准路径原 Host 为签名有效的 0.0.3（109），PID 54253，内核 birth 1796370830607937，clean 源码 `a6f19bde`，CDHash `c30144aa5481a838d98b7420b47d9dd4e37d2c19`，Team `ZB9D4T66QB`。该 Host 对本次 nonce 的应答和它自己的系统日志一致，AX、屏幕录制、postEvent、listenEvent 均为 true。109 的已装 Info.plist 无 StageEngine ABI。此时没有运行 R4 候选，它的权限仍未知。[内核与动态签名](live-host.json) · [Host 自报权限](installed-host-permissions.json)

系统两次均有一个在线且活跃的非镜像显示器，1920×1080。08:50:09 UTC 当前为 Space 8640（type 4），普通 Space 为 4。08:52:50 后第二读已是普通 Space 4。初查发现另一验收应用 OwnedCaptureTarget PID 54980，末次精确 ps 查询无此 PID，未取得其 birth。本次只读运行没有启动或终止应用、改变权限或向桌面发送输入。显示器取样只调用 Core Graphics 显示查询、仓库原只读 NPReadOnlySpacesOpen 和 NPReadInventory。[首次目录](displays.json) · [第二次目录](displays-second.json) · [进程范围和观测时间](processes.json)

官网清单、GitHub 最新公开 Release 与固定 appcast 均为 0.0.2（107），公开源码 `3abb28f2`。使用仓库更新公钥对原 appcast 的签名主体进行 Ed25519 验证，返回 0。官网给出的 DMG 实际读取 28,903,634 字节，SHA-256 与官网及 GitHub 一致。[官网原件](website-release.json) · [GitHub 元数据](github-latest.json) · [签名 appcast](appcast.xml) · [DMG 回读](public-dmg-readback.json)

再次核对了原生分屏、最近 full、同源码生命周期及干净工程 Release 的四份归档与逐文件摘要。独立原生分屏三组四次返回成立。646e9114 的 full 在 22 笔选择后止于分屏；同源码独立生命周期在 15 笔后止于黄色退休/归还。两者的原产品结果均为 UNKNOWN 且 cleanup=false。三窗物理归还、原 Host 崩溃与原资料重开尚未在这些运行中完成。4f15a61f 工程 Release 的 ad-hoc dyld 停止保留在原件。各次结果均按其源码和实际成品归属。[归档及 GitHub 摘要核对](r4-archive-readbacks.json)
