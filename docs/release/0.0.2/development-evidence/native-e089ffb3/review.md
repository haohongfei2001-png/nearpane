# e089ffb3：失败运行中的真实全屏窄条静态证据

本次 V24 原生验收整体为 **FAIL**，错误为 `Native state did not complete: 02-right-rail`，runner 退出码为 3。失败现场保留下来的窄条 PNG 是有效的系统采集图像，可以确认这一个静态界面与其窗口身份、几何；它不证明按钮可点击、展开可用或完整全屏流程通过。

源提交：`e089ffb3df1af6316f292458a0f6d9882742a09e`。原目录：`/Users/hhf/Documents/GitHub/nearpane-v002-experience/build/experience-v24/native-e089ffb3`。

## 实际图像与采集边界

![失败现场的真实全屏窄条；仅静态外观证据](failed-fullscreen-state.png)

原图为 **88 × 164 像素**，对应 **44 × 82 pt、2×** 的窄条。实际查看可辨认出相机与音乐两个入口，控件在同一窄圆角表面内纵向排列，图标、分组间距与外轮廓清楚。图像是实际窗口的 WindowServer / ScreenCaptureKit 结果，没有采用视图重绘或设计合成。

诊断记录了采集前后相同的窗口编号、44 × 82 pt AppKit/CG 外框、内容视图实例、2× 缩放、层级 3，以及值为 1 的 sharing 属性；全部状态与像素尺寸断言通过。系统返回图像共有 14,432 个像素，其中 13,832 个 alpha 大于 0、13,500 个完全不透明、600 个透明，排除了此前“全透明 PNG 看起来只是黑底”的问题。

本次配置显式设置 `scalesToFit=true`、88 × 164 输出、不包含光标；filter 也报告 2× 和相同的源区域。原诊断状态为 `CAPTURE_CHECKS_PASSED`，原资格字段仍为 `VISUAL_REVIEW_PENDING`，这两项原始字段没有因本文的静态审阅而重写。

## 失败发生在哪里

收据已经记录普通桌面的真实观察；超时时，生产 `NativeDesktopProvider.packaged` 的只读快照把独立应用目标识别为原生全屏，快照 fresh、结构有效，原普通侧栏已隐藏，Spaces 处于 disabled。现场窄条存在，但记录中的 `panel.controls` 是空数组，夹具无法等到期望控件而超时。

原收据共有 12 项检查，其中 10 个 true、2 个 false；两个 false 分别记录超时和清理前的同一失败上下文。它们不能被重算成两个独立产品缺陷，也不能把其余预检和图片留存检查当作完整交互资格。

后续源码复核发现，原 `NativeVerificationAccessibility` 的 DEBUG 验收环境包含 V23 nonce，却未包含 V24；后续修订在原有 checkout、bundle 与运行参数限制下为 V24 加入同等条件。**这份归档没有验证该修订，也没有把缺少控件记录解释为已证明按钮真实不可点击。** 新运行仍需验证实际控件识别、输入、原位展开/收起与状态延续。

本图不覆盖截图中途取消、四边和多屏、Mission Control、原生全屏返回空桌面、最终签名公证安装、升级或正式发行。

## 原始文件完整性

只收录以下 **4 个原始文件，共 30,822 字节**。逐项大小及 SHA-256 见 [manifest.json](manifest.json)，均已与 Mac 原字节核对一致：

| 文件 | 用途 |
| --- | --- |
| [failed-fullscreen-state.png](failed-fullscreen-state.png) | 失败现场的真实窄条静态像素。 |
| [failed-fullscreen-state-capture-diagnostic.json](failed-fullscreen-state-capture-diagnostic.json) | 配置、源区域、窗口身份、几何与像素统计。 |
| [receipt.json](receipt.json) | 原始 FAIL 状态、真实观察及控件空数组上下文。 |
| [runner.json](runner.json) | 原提交、候选/目标二进制摘要与退出码。 |

Mac 侧只读取这四个任务输出文件，没有操作 GUI、修改源码或 Git 状态。没有复制普通桌面大图、全屏原图、个人内容或其他文件。原始 FAIL 收据保留原样，后续成功结果应另行归档。
