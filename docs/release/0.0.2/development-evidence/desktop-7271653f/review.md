# 7271653f：桌面矩阵与三模式通过，菜单图标人工审阅发现取证缺口

原始自动化结果为 **产品 73/73 PASS、视觉矩阵 23/23 PASS、runner 退出码 0**。实际图片审阅确认了本次选取的侧栏布局与全屏模式取消盖片，但菜单图标裁片不合格：其中不是 Nearpane 的 `n + 竖轨` 标记。**原始 PASS 收据保留不变；这份归档不将菜单图标或完整发行视觉记为合格。**

源提交：`7271653f1122cc95910841e19a4826789fa835c6`。Mac 原目录：`/Users/hhf/Documents/GitHub/nearpane-v002-experience/build/experience-v24/desktop-7271653f`。本目录收录 3 份原始 JSON 和 9 张选定 PNG，共 **837,456 字节**，逐项字节数与 SHA-256 已核对，见 [manifest.json](manifest.json)。没有复制完整桌面、全屏原图或日志。

## 已完成且能限定继承的结果

产品链继承并再次完成 [6b454f63 的三模式、取消与历史保留范围](../desktop-6b454f63/review.md)。新增的 [05b-full-screen-cancel-active.png](05b-full-screen-cancel-active.png) 实际显示取消盖片停在全屏槽，窗口和区域槽图标保持可见，已有截图仍在原板内。这补上了上一轮只有取消后画面、没有全屏槽取消盖片像素的缺口。

本轮完整执行双模块的四边 × 浅色/深色布局，以及右侧仅音乐、仅托盘两种组合；有托盘的 10 个场景同时检查了到期后的最新视口。选图均已实际查看：纵向板保持独立卡片和 8 pt 间距，横向空托盘维持自然高度，与歌词板按顶部或底部边缘对齐，没有把空托盘强行拉高。单模块状态也保留正常尺寸。音乐内容是固定暂停夹具，不代表真实播放器资格。

外窗取整现已有请求值与接受值的原始证据。右侧请求高度为 `252.00000000000003` pt、实际接受 253 pt；请求顶部间距 4 pt、实际 3 pt。上/下侧请求宽度约 448 pt、实际接受 449 pt。夹具仅给外框 1.01 pt 容差，模块尺寸、8 pt 内间距等要求仍保留；不能把该容差扩展为内容布局随意偏移。

本轮只覆盖一台实际显示器的 **2×、1470 × 956 pt** 环境。系统减少透明度为 false；临时隐藏 Dock 的夹具不构成正常 Dock 避让资格。没有补做第二显示器、1× 菜单图标或系统减少透明度矩阵。

## 菜单图标的人工不合格结论

直接查看 [visual-menu-icon.png](visual-menu-icon.png) 可以看到：44 × 46 像素裁片的右侧边缘只有被裁断的左向尖括号/箭头，缺少 Nearpane 产品图标应有的 `n` 和竖轨。此图保留为**未合格诊断**，不能展示为正确菜单栏图标。

当前 `captureStatusItem` 验证了同一个 NSStatusItem/button、稳定的 AppKit 代理窗口几何、真实签名菜单栏覆盖，以及裁片存在亮度差。这些条件仍可能取到邻近的可见标记，不能独立确认图形身份。本轮原始视觉收据记录的菜单表面代理窗口编号为 `2^32`，因此不能把它当成实际 CGWindowID 截图；实际裁片定位和图形验证仍需修正并用新运行证明。

菜单当前只观测系统 VibrantDark 外观与 2×；菜单弹出使用 `NSStatusBarButton.performClick(nil)`，不是实际指针点击。没有将它提升为完整菜单操作资格。这个发现说明自动 PASS 与真实像素审阅必须同时保留，不能靠改写收据消除差异。

## 选定原始文件

| 文件 | 范围 |
| --- | --- |
| [receipt.json](receipt.json) | 产品原始 73/73 PASS。 |
| [visual-receipt.json](visual-receipt.json) | 视觉原始 23/23 PASS、27 个图像记录及原生几何。 |
| [runner.json](runner.json) | 源提交、二进制摘要、退出码 0。 |
| [05b-full-screen-cancel-active.png](05b-full-screen-cancel-active.png) | 全屏槽上的真实取消盖片。 |
| [右侧浅色](visual-0-both-right-light-panel.png)、[右侧深色](visual-0-both-right-dark-panel.png) | 两模块的纵向形态与外观。 |
| [左侧浅色](visual-0-both-left-light-panel.png) | 左侧双模块。 |
| [顶部浅色](visual-0-both-top-light-panel.png)、[底部浅色](visual-0-both-bottom-light-panel.png) | 横向模块自然高度与对应边缘对齐。 |
| [仅音乐](visual-0-music-right-light-panel.png)、[仅托盘](visual-0-tray-right-light-panel.png) | 单模块组合。 |
| [菜单裁片](visual-menu-icon.png) | **人工未合格的原始诊断图**；不代表 Nearpane 图标资格。 |

当相关业务实现未再改变时，已经完成的窗口/区域/全屏捕获和历史链可限定继承，菜单定位修正可以用独立菜单验收完成，避免重新执行 73 项截图业务。V24 原生全屏交互、真实拖入/删除及附加、真实音乐，以及最终签名公证成品的安装、升级和发行仍分别需要对应证据。

收录过程只读 Mac 原文件，未进行 GUI、源码或 Git 操作。原收据和图片均保留原字节；前一轮失败证据没有覆盖或改写。
