# 0.0.1 (104) / a44ef12 原始验收证据

冻结源码：a44ef12f6ccc404814a0082df68f9135f1e64d34。

**正式发行仍为 HOLD。** 本目录记录已完成的范围，不是整体验收或更新推送授权。

**104 已有明确发行阻断：** 最终签名 App 的历史图点击 unsupported 附加目标后，长错误 overlay 覆盖最新端 52pt 截图/文件按钮；发行负责人保留了真实原生画面与输入 guard 拒绝。此版本不得正式发行，105 将修正反馈布局与可及性命中。下列已通过结果和所有原始文件保持原身份、原范围；104 私有升级 feed / seal 仅准备完毕，未运行升级。

- 全量候选 CI：1191 tests / 187 suites PASS；focused attempt 2：276 tests / 37 suites PASS。
- 原生 Core：**61 checks / 35 pictures PASS**。原生 Visual：**35 checks / 27 pictures PASS**。
- CI 的 Visual 比 Mac 的 23 项多 12 项实际 Reduce Transparency 像素证明，仍是同 12 个布局状态。Mac 虽已完成这 23 项检查，最终菜单 popup 截图被实际 WindowServer 光标表面的隐私守卫拒绝，原整体 FAIL 保留；不能把局部检查通过写成 Mac 整轮 PASS。
- 原始菜单展开画面已目视复核；收据记录真实菜单 tracking、popup 窗口与按钮锚点。该菜单入口使用 NSStatusBarButton.performClick，不冒称物理鼠标测试。原 Mac 菜单截图被隐私守卫拒绝的 FAIL 保留，不作改写。
- public-owned-window-comparison.json 是最终签名 104 的两个受控重叠窗口成图摘要：同一点、同截图会话，alpha/beta 各自与系统参考 PNG 完整字节一致。原始私有收据和图片留在 Mac；这里没有普通资料库、私人路径或真实音乐画面。
- full-native-input.json 属全量候选的原始构建输入；runner.json 属 focused DEBUG 原生进程。两者来源相同，二进制身份各自记录。
- focused 和安装烟测的 attempt 1 均未取得 hosted macOS runner，steps 为空，保留平台容量取消记录；各自 attempt 2 的实际成功结果另行记录。

保留全部 69 张受控原始 PNG（含两份收据引用的 62 张及 7 张系统参考），总计约 2.4 MB。未裁切、重绘、合成或重编码；file-manifest.json 给出逐文件哈希。animation-0...7.png 是取消滑块关键帧，仍须审阅实际运动，帧数或哈希差异本身不构成设计通过。

这些是范围明确的工程与真实成图证据；正式 Host 发布、浏览器附加、真实音乐和安装烟测资格单独判断。安装首轮未取得 macOS runner，其容量取消记录保留；同 run 的第二轮已 PASS_CLEAN_INSTALL_START_RESTART。原始安装收据绑定最终签名 Host、DMG asset 与 a44 源码，真实首次启动、正常退出和重启资料一致；音乐默认安装启用、截图板默认未启用。测试没有移除 quarantine、没有修改 TCC 或强制终止。安装烟测自身仍保留 decision=HOLD，不代替真实业务总验收。
