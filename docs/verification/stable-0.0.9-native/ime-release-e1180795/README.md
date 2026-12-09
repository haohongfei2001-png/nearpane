# 0.0.9：e1180795 签名 Release 的 WeType 与空闲样本

## 结论

2026-12-09 在授权 Mac 上，用源码 `e1180795f388bce091b349bdb7a1e8d8b6417110` 的 **clean、Release 优化、Developer ID 签名 Stable 0.0.9（129）** 完成了两条真实 WeType 路径。未确认输入后切到待办、再回记事本，主窗与侧栏正文一致；正常退出并重启后，两次新增的 `nihao` 均保留。7 条合成待办没有变化。

这补齐了 [原生客户端回归](../ime-handoff-regression/report.md) 之外的签名 Release 业务复验。它不是全套系统验收、正式发布或公证结果。原先签名 `acf4177` 的实际丢字回执仍保留在 [原失败证据](../ime-page-switch-acf4177.json)。

## 包身份

| 项目 | 实际值 |
| --- | --- |
| Git source | `e1180795f388bce091b349bdb7a1e8d8b6417110` |
| Git tree | `3125e7614c23054bdaae21bf0060955942effd74` |
| 源码状态 / 配置 | clean / Release |
| 产品 | Stable `0.0.9 (129)`，`com.holdsnow.nearpane.alpha` |
| 签名 | Developer ID Application: hongfei hao，Team `ZB9D4T66QB` |
| Host SHA-256 | `f9c8541362421f05f34351b1b34ddce97472840f11762e42065dd7053a83b11b` |
| ZIP SHA-256 | `bc6bf9ea90c91d79d8fef356fc38711cbcc07d775ed4be734c6c507da2049043` |
| ZIP 大小 | 25,118,323 字节 |
| 签名验证 | `codesign --verify --deep --strict` 退出码 0 |
| 实机 | macOS 27.0（26A428），arm64，10 个逻辑 CPU |

包在授权 Mac 的 `/private/tmp/nearpane009-ime-release-signed-e1180795/Nearpane.app`，ZIP 在同目录。使用现行 `build-app.sh release --candidate-base …` 和 `public-release.py prepare … --identity installed-product`，没有修改签名流程、库验证或产品来源信息。初次构建暴露了复制编译缓存内的旧绝对路径；只删除独立工作树的 Release ModuleCache 后正常重建。

打包时生成的 `package-verification.json` 如实保留 `notarization=NOT_RUN`、`realProductAcceptance=NOT_RUN`，没有事后改写为已发布。它之后发生的本次实机结果独立记录在 [evidence.json](evidence.json)。

## 真实输入与持久化

测试使用克隆的独立合成 home。调用真实 WeType（`com.tencent.inputmethod.wetype.pinyin`），按键为 n / i / h / a / o 的 native key-code 事件；聚焦和读回使用辅助功能，切页使用 HID 鼠标点击实际导航按钮。没有用整段 Unicode 注入冒充拼音输入。

| 路径 | 前置和动作 | 观察结果 |
| --- | --- | --- |
| 普通切页 | 主窗文末输入句号，再输入未确认的 `nihao`；点击待办，再点记事本 | 切页前主窗显示有下划线的 `ni'hao`，侧栏仍为已提交正文；返回后两处均增加普通正文 `nihao`。 |
| Escape 前置 | 主窗文首先组合 `nihao`，按 Escape 取消；确认两处恢复原正文，再移到文末输入句号和未确认的 `nihao`；同样切页 | 取消没有写入前置拼音；切页后新增末尾 `nihao`，两处正文一致。 |
| 正常退出、重启 | 正常退出 PID 75721，读取盘上文件；同一签名包和同一合成 home 重启为 PID 76089，打开记事本 | 主窗和侧栏都精确读回完整预期正文，包含上述两次新增的 `nihao`；待办仍为 7 条。 |

首次进程正常退出于 `2026-12-09T07:01:39.649153Z`。重启复验完成后，使用原生 AXCloseButton 关闭管理窗，结束空闲样本后 PID 76089 正常退出于 `2026-12-09T07:07:05.297915Z`。共享 UI lease、临时 pause-worker 均已释放，前台归还 Chrome，没有退出或改动日用 127 进程。

原始业务回执包含各阶段 AX 正文、盘上 snapshot/journal 和两次正常退出的 controller 回执。请求及返回在 [ui-actions.jsonl](ui-actions.jsonl)；其中 tree 是明确标注的相关控件投影，不包含无关系统菜单或最近项目。输入脚本为 [run-ordinary.py](run-ordinary.py) 和 [run-escape.py](run-escape.py)。

自有窗口原图及 SHA-256 均已保留：

- [普通路径：marked 输入](ordinary-composing.png)
- [普通路径：切页返回](ordinary-return.png)
- [Escape 前置：文首 marked 输入](escape-precondition-composing.png)
- [Escape 后：文末 marked 输入](escape-tail-composing.png)
- [Escape 路径：切页返回](escape-return.png)
- [正常重启后](after-restart.png)

采样前，控制 helper 的 Cmd-W 键码请求未关闭管理窗，随后原生关闭按钮正常完成关闭。这些动作原样记录，没有将 Cmd-W 宣称为通过，也没有为此增加重复测试。

## 60 秒空闲样本

同一个签名 Release、相同 7 条待办及 90 个 UTF-16 单元的合成记事本正文。管理窗关闭，记事本侧栏可见，没有编辑、输入或文件操作，Chrome 前台。音乐板停用，截图模块在该克隆 profile 中显示暂不可用，文件板、记事本和待办启用；因此此样本代表该轻量状态，不能外推到全部模块同时运行。

测量区间为 `2026-12-09T07:05:37.800718Z` 至 `07:06:37.873240Z`，实际首尾样本间隔 **60.039610167 秒**。每秒采样一次，共 61 点。使用 `ps TIME` 的累计 user+system CPU 差，不使用瞬时 `%CPU`；计时精度为 0.01 秒。百分比按一个逻辑核心满载为 100% 计算。

| 进程范围 | 观察到的 CPU 时间 | 整段单核百分比 | 其他观察 |
| --- | ---: | ---: | --- |
| Host，PID 76089，完整区间 | 0.54 秒 | 0.899% | RSS 164,576–164,656 KiB，约 160.72–160.80 MiB |
| 3 个被采到的 DesktopReader 新 PID | 0.07 秒 | 0.117% | PID 76461 / 76500 / 76539，各只被一个样本捕获 |
| 上述实际采到的进程合计 | 0.61 秒 | 1.016% | 仅为可见范围合计，不能冒称全部 helper 成本 |

Host 与 helper 根据准确包路径及父子关系归属。**一秒快照可能漏掉在两个采样点之间启动并退出的短进程，也可能未读到某个 helper 退出前最后一点 CPU 时间。** 因而“3 个新 PID”和 helper CPU 都是观察下界，不能据此声称全部启动总数、全部家族 CPU，或比 0.0.8 降低了多少。

所有 61 点均未观察到编译进程，另一位开发者在此区间暂停启动本轮构建。机器接交流电、电池 100%，逻辑 CPU 数 10；load average 从 `[1.1475, 1.6587, 2.1396]` 到 `[1.1646, 1.5894, 2.0811]`。日用进程和 Chrome 仍可运行，因此没有称整台机器为隔离的基准测试环境。

原始 61 点、每个已观察进程的累计 CPU/RSS、负载与电源信息见 [idle-60s.json](idle-60s.json)，采样方法为 [sample-idle.py](sample-idle.py)。这是短时实际成本观察，不替代长期驻留、全部模块、所有 helper 启动或内存泄漏验收。
