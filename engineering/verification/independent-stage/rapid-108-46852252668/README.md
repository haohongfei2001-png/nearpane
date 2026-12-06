# 108 工程 Release 连续选择与全屏接管

[运行 46852252668](https://github.com/haohongfei2001-png/nearpane/actions/runs/46852252668) 使用 harness `05e4a1c1` 和原 `4bc373e6` 工程验收包。原 source bundle、Host（SHA-256 `49833f9a1bc969adc61e0e715c29182021b32c3cc53cadfd0397a5b48a52e49c`）、worker（`dc292b4fce69ff4eb3700579de8a07fa6c8bdc712a832204bc79034629755d3f`）、原 Info.plist、CodeResources 及工程签名均经回读。验收包使用 ad-hoc 签名。外部录屏未启动。正式签名成品另有独立门禁。

## 三次选择与最终焦点

侧栏原 AX 按钮依次选中窗口 51、53、60。三次输入之间相隔 455.349、353.756 ms。B 和 C 接受时，前一任务分别还有 169.407、304.662 ms 才结束。A 和 B 都完成了取消后的收尾，留下后继的原 pending UUID。C 成功结束时只清除了自己的 pending。C 的前台 PID 2195、原窗口 60、三个原窗的成员关系与几何均有连续两次独立读回。生产手势、实体 Mac 和呈帧在此次均无读数。

| 点击后的毫秒数 | 首次窗口变化 | 整组可用 | 双物理确认 | 事务结束 | 保留任务结束 | 接受到实际出队 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 未观察 | 未确认 | 未确认 | 627.071 | 626.961 | 8.458 |
| B | 未观察 | 未确认 | 未确认 | 659.992 | 659.894 | 169.455 |
| C | 1111.876 | 1400.399 | 1469.013 | 1594.672 | 1594.574 | 304.875 |

## 全屏期间的普通面板

全屏接管子项失败。175.410347–175.411721 首次完整入场时，原 C 确实占用系统全屏 16，普通 NSWindow 68 已收起。175.456943 的 Dock AX 观察重新发布 ordinary，它表示此时没有调度中心。175.527220–175.529753 的最后一次伴窗归还后观察仍确认 C 属于同一全屏，唯一拒绝项为 `panelVisible`。此处读取的对象是原 primary EdgeWindowController.window；全屏精简工具使用独立 FullscreenToolPanelController。原件记录 #68 的 AppKit isVisible=true，未记录其像素或 alpha。

系统随后确认退出全屏 16 并回到原桌面 12。独立控制器读回原三窗、frame、成员关系、完整 Space 清册和原 worker 退出，两个夹具正常退出，CI 创建的普通桌面已移除。Host 以 1 退出，接管子项及整轮保持 INCOMPLETE。A→B→C 的独立 overlap 验证为 true。

[原始附件](raw-evidence.zip) 为 artifact 15589727707，154248 字节，SHA-256 为 `ecd5d7f35f5d7e2d49871ed14f5b27fa0b952e6f83304ba04fdf2b95329700d2`。
