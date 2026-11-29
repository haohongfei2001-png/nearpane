# V2.2 验收中发现的问题

以下各轮最终均未通过（包括自动检查通过但原图复查拒绝），不计入最终通过数量。原始收据和必要的原图保留，最终有效版本见[当前通过的原生重验](../README.md)，使用同一候选包重新验证全部 36 场景；以下失败记录保持原样。

| 受测分支 | 发现与处理 | 原始依据 |
| --- | --- | --- |
| `96d447ee` | 文档窗口增加时，固定 500 ms 等待早于新窗口发布。改为精确命令、进程身份、窗口数量和几何的有界就绪握手。 | [失败摘要](96d447ee/summary.json) · [原始收据](96d447ee/native-desktop-visual-receipt.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46238326614) |
| `830f881` | 全部 36 场景已捕获，但完整工具组合中旧歌词下限让三个 Space 少 6 pt；原生滚动合法夹到末端，严格恢复断言拒绝。产品改为按实际差额收紧歌词视口，内部保留成熟排版。另发现重叠场景提前截获旧图和旧层级，补入当前实际帧、几何与顺序的最终捕获检查。 | [失败摘要](830f881/summary.json) · [原始收据](830f881/sidebar-desktop-receipt.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46239651534) |
| `a19b3622` | 更严格的当前帧检查在无 Spaces → 单个大窗时超时；已完成此前 19 个场景。真实文档就绪，但该轮缺少失败当刻的 gallery 状态与现场图，不能据此定性为生产流或 DEBUG 收据问题。随后补入细分拒绝原因和单独标记的失败原图，不放宽门禁。 | [失败摘要](a19b3622/summary.json) · [原始收据](a19b3622/native-desktop-visual-receipt.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46242238045) |
| `cc82b360` | 新诊断确认第 18 场景的就绪握手读取了过渡中的旧 CG 宽度 802 pt，实际窗口随后为 1620 pt；图像与快照已正常全宽。文档需在实际 NSWindow、WindowServer 和本命令目标矩形一致后才发布 ready，不能用旧尺寸冻结当前像素要求。 | [失败摘要](cc82b360/summary.json) · [失败现场](cc82b360/failed-18-group-single-work-area-desktop.png) · [原始收据](cc82b360/native-desktop-visual-receipt.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46244231710) |
| `0718c2fc` | 自动测试和全部 36 个原生场景通过，但原图复查发现重叠前后关系反了；夹具错误地把 `.optionAll` 的返回顺序当成实际层级，画布忠实显示了错误输入。改用系统保证前后顺序的 `.optionOnScreenOnly`，不硬编码倒序或改图。 | [调查摘要](0718c2fc/summary.json) · [实际桌面与缩略图反证](0718c2fc/23-group-overlapping-windows-desktop.png) · [原始技术 PASS 收据](0718c2fc/native-desktop-visual-receipt.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46245651947) |
| `1f37dd89` | 正式读取器源码及 1,063 项测试通过；当前重叠原图层级正确，但新增正式 reader 对照被 `unavailable` 拒绝。对同一候选包的隔离复现证明，验收的深度重签会改变 helper 字节并破坏既有摘要。仅签外层 app 可保持 helper 字节且通过严格签名校验；运行器已新增前后摘要守卫，同一候选包的独立重验通过。 | [调查摘要](1f37dd89/summary.json) · [失败现场](1f37dd89/failed-23-group-overlapping-windows-desktop.png) · [签名复现](1f37dd89/signing-reproduction.json) · [CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46248045540) |

第二次失败的原图：[重叠窗口的过渡旧帧](830f881/23-group-overlapping-windows-desktop.png)、[进入三个组](830f881/27-dynamic-three-groups-sidebar.png)、[从八组滚动后返回](830f881/28a-dynamic-three-after-scroll-sidebar.png)。图像未经修饰；前后 6 pt 变化不意味着缩略图被缩小。

源码测试在前两轮为 1,058 项／169 个测试组、第三至五轮为 1,059 项／169 个测试组，均通过；它不代替原生布局与像素验收。各次失败保留各自的 artifact 标识及摘要，不把不同提交的截图拼成同一轮通过证明。[原始文件与 SHA-256](original-files.json) 对应 ZIP 内字节；summary.json 是另外撰写的调查摘要。

层级来源依据：[Apple optionOnScreenOnly](https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optiononscreenonly) 明确约定返回前后顺序；[optionAll](https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optionall) 仅定义全量库存范围。第五轮保留系统原始读数及原图反证，未把技术 PASS 改写为原生自动 FAIL。
