# 隐藏原窗口的文本输入焦点

[GitHub Actions 46517636507](https://github.com/haohongfei2001-png/nearpane/actions/runs/46517636507) 的 responder 臂在提交 `e1613173bd87d091f1bf037e920ff18de82d5f27` 上执行。本次在全新 hosted 会话从可见且为 key 的原文档开始。该臂结论为 OBSERVED，组合 workflow 的另一臂有独立结果。manifest.json 保留 responder 上传物的所有文件、原路径、字节数与 SHA-256。

原 FixtureA 进程 PID 3914，birth 1796074445704490，窗口 155。两次可见读回后只执行一次普通 HIDE，原期限内确认窗口已持有且隐藏。期限结束后第一枚带标记 F18 仅递送到原窗口 155。responder-sealed-input.json 将计数与原次序封存在独立操作之前。

精确绑定原文档 AXTextField，进程、原容器、窗口号和当前 AX 元素均吻合。对象公开 AXFocused，可写检查成功，当前值为 true。对该对象唯一一次将 AXFocused 置 false 返回 −25201（kAXErrorIllegalArgument）。其后两次完整读回均显示原字段仍为 true，前台 AXFocusedWindow 仍为 155，夹具进程内原窗仍是 key 和 main。第二枚带标记 F18 也只递送到 155，一次应用接收、零未分派。两枚 F18 均只记录窗口和计数。

Apple SDK 的 HIServices/AXAttributeConstants.h 在 kAXFocusedAttribute 声明（第 478–484 行）明确说明，可接收键盘焦点的元素应支持写入，此属性只接受 true。写入 false 无法使元素失焦。现场返回码与两次读回均符合这项契约。

原三窗可访问且回到原桌面，两个夹具进程正常退出，CI 桌面归还。此结果排除了这个文档上的 AXTextField 单次写入作为交接手段。原生黄钮及 clear-min 的来源在运行 46515702800 中受完整目录分歧阻断，本次只回答了新来源的隐藏收键问题。所有输入后的观察独立于原事务，此批未获产品资格。
