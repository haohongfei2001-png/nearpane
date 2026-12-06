# Stable 0.0.6 联合开发与原生验证

本轮完成功能可靠性专项与设置专项的联合集成，**未正式发行 0.0.6**。正式 Stable 0.0.5（123）的发行资产、生产更新源与日常安装未由本轮更改。

## 源码身份

- 产品源码：`b34ca0dedbf2f9de6c3da5ec5d5c4f706308927c`
- 产品 tree：`e778b51f794c7af3f62a30b1b62431dce0d6175a`
- 联合 PR：[57](https://github.com/haohongfei2001-png/nearpane/pull/57)
- 原功能专项：[51](https://github.com/haohongfei2001-png/nearpane/pull/51)，独立完成源码 `2c1c4ce3`
- 原设置专项：[50](https://github.com/haohongfei2001-png/nearpane/pull/50)，最终归档 `47433122`
- 联合基线 `aed1156a` 以真实合并父关系保留双方成果及 main `c0254651` 的独立网站更新；后续 `b34ca0de` 仅修正首次保存显示器配置时默认全屏值的权限联动，并补充对应设计说明。
- 本目录后续归档提交不改变上述产品源码；不把归档提交冒充已运行的二进制来源。

## 已实现的产品行为

状态菜单固定为「打开 Nearpane」「设置」「侧栏最小化／恢复侧栏」「检查更新」「退出 Nearpane」。打开和设置复用唯一主窗口；更新使用实际更新机制；正常退出等待资料保存。

全屏收起态遵循44pt厚度、32pt命中、6pt间距与14pt圆角，同一个原生面板展开和收起。系统已确认的 AXFullScreen 不再因为窗口内容框没有铺满显示器、窗口数量或不相关窗口识别失败而被整体否决。普通最大化仍按普通桌面处理。普通避让使用AX与应用／Space事件，低频兜底；关闭停止新的窗口调整，保留仍由产品持有的恢复责任。已管理窗口最小化后仍能恢复；不再通过先恢复再重复避让造成宽度往返。

永久权限页、首次及按需引导使用同一 ProductPermissions 服务。查询已安装但停用模块的权限不会启动模块或目标应用；安装与运行授权分开，已授权复用，未知状态不冒充拒绝。进入永久页撤下引导；关闭、隐藏、最小化或离页撤销相应管理查询和过期引导，已发授权继续有界读回。后来的新有效需求仍可引导。首次保存宽度、位置或外观只将原有默认值落盘，不当成一次新启用而重复弹授权。

记事本使用原生编辑范围与UTF-16增量，后台串行编码、同步落盘及压缩，保留撤销／重做、输入法、自动保存、异常退出恢复和旧格式迁移。正常退出、更新与资料切换先完成已接受编辑的保存。截图保留真实权限回调、取消／历史锚点和设置保存错误；文件板按下一到期时间更新可见内容，减少重复磁盘扫描。音乐、待办的成熟能力未作无依据重构。

设置导航、窗口恢复、偏好保存错误反馈和实际更新状态保留。三处文本冲突按功能合并；权限永久页完成统一服务接线。产品宪章、视觉权威、连续记事本与设置设计同步记录裁决。

## 最终云端验证

以下原生证据全部绑定产品源码 `b34ca0dedbf2f9de6c3da5ec5d5c4f706308927c`，运行环境为 GitHub Actions macOS 26。只统计实际完成的检查，安装与系统授权未执行的部分另行注明。

| 验证范围 | 结果与入口 |
| --- | --- |
| 受影响产品代码与集成 | [定向运行 47644627104](https://github.com/haohongfei2001-png/nearpane/actions/runs/47644627104)：485 tests / 79 suites PASS；整个流程成功，包含候选构建、Stable装配和缓存保存。 |
| 完整产品与原生工作台／记事本 | [完整运行 47644630412](https://github.com/haohongfei2001-png/nearpane/actions/runs/47644630412)：1365 tests / 215 suites PASS；Host、原生工作台、桌面、Notes、归档与缓存全部成功。 |
| 优化构建与包验证 | [优化运行 47644630372](https://github.com/haohongfei2001-png/nearpane/actions/runs/47644630372)：1365 tests / 215 suites PASS；release编译、完整应用、模块与Stable预设打包、包检查和缓存成功。installation-smoke按定义跳过，不计为安装验证。 |
| 原生全屏 | [V24 receipt](stable-006/fullscreen-native/receipt.json)：107/107 PASS。四边几何、32pt实际命中、同一面板展开／收起、三种截图模式与取消、返回普通／空桌面均通过。 |
| 普通窗口避让 | [Boundary receipt](stable-006/boundary-native/receipt.json)：10/10 PASS。实际Host权限、生产journal、窗口几何、单次正常退出和退出后的真实取消最小化读回均核对。 |
| 实际Chrome | [Browser receipt](stable-006/fullscreen-browser/receipt.json)：9/9 PASS。[runner](stable-006/fullscreen-browser/runner.json)确认正常退出与隔离profile清理，无强制退出掩盖结果。 |
| 设置与统一权限页 | [原生设置receipt](stable-settings-evidence/native/native-settings-receipt.json)：34/34 PASS，18张实际截图。所有页面使用同一主窗口；关闭再开保留上下文。权限服务18个测试方法／20个参数实例全部通过。 |
| 原生记事本 | [Notes runner](quick-notes-evidence/runner-receipt.json)：6个独立进程流程及3项退出／迁移检查PASS；精确进程SIGKILL、独立恢复、正常退出和旧资料迁移均有原始回执。 |

完整Notes工作流实际检出PR合成提交 `eb4f0342f57ab2268db74c2a743aa2435d5eca99`；已独立核对其整仓tree与产品提交均为 `e778b51f794c7af3f62a30b1b62431dce0d6175a`，差异为空。优化工作流直接检出 `b34ca0de`。本目录的所有原生小回执来自直接检出 `b34ca0de` 的定向工作流，明确区分这些来源。

**普通避让的实际恢复：**[初始窗口](stable-006/boundary-native/003-observe-target.json)与[最终实际恢复](stable-006/boundary-native/087-observe-target.json)提供独立目标的AX/CG几何；[最小化期间窗口事件](stable-006/boundary-native/081-minimize-sibling-geometry.json)记录无往返缩放；[单次正常退出](stable-006/boundary-native/083-single-normal-quit-kernel-exit.json)与[空恢复记录](stable-006/boundary-native/084-production-journal.json)保留退出链路。目标夹具未代替产品恢复窗口。

**记事本的实际异常恢复：**[写入进程](quick-notes-evidence/native/crash-write/native-quick-notes-receipt.json)确认物理v2日志可重建最后一次已接受的原生编辑后，runner对精确PID执行SIGKILL（exit -9），不经过关闭或flush；[独立恢复进程](quick-notes-evidence/native/crash-readback/native-quick-notes-receipt.json)重新读取身份、次序、正文、任务及完成时间。[正常退出](quick-notes-evidence/native/normal-termination.json)另行确认生产退出代理和磁盘一致性。

**永久权限页：**[实际AX记录](stable-settings-evidence/native/07-permissions-light-accessibility.json)中恰好一个辅助功能状态，label/value均为“已授权”，无引导覆盖。管理页只读、停用模块显式授权、关闭慢读取时取消旧引导及已发授权继续读回由统一服务回归覆盖，不把按钮存在性等同于真实系统授权。

### 代表性原生画面

以下是实际WindowServer捕获，保持CI原始字节。完整画面序列见artifact。

| 紧凑全屏工具 | 同表面展开 | 进行中截图的取消入口 |
| --- | --- | --- |
| ![44pt全屏工具](stable-006/fullscreen-native/02-right-rail-light.png) | ![展开工具](stable-006/fullscreen-native/04-right-expanded.png) | ![收起后可达的取消入口](stable-006/fullscreen-native/08-rail-with-reachable-cancel.png) |

![统一权限页](stable-settings-evidence/native/07-permissions-light.png)

### 原始产物

- Scoped run：`47644627104`，artifact ID：`15986535192`
- 原始ZIP SHA256：`5c90519b33a8792e0b7d0cb8374ec320123a80195e92be6586eb84c51d9704b0`
- 本目录保留25个原始证据文件，共282,900 bytes，不含README和校验清单。
- [SHA256SUMS.txt](SHA256SUMS.txt)只覆盖这些原始文件，逐字节与CI产物核对一致。

## 本目录证据的范围

这里保留少量原始回执、关键窗口读回及真实WindowServer截图，文件内容与CI产物相同；完整日志、动画序列、其他截图和开发候选保留在对应CI artifact。SHA256清单用于确认这些原始文件。截图中的歌词为自有暂停夹具，不能作为真实播放器控制的通过结论。

真实Chrome场景使用实际浏览器、原生全屏菜单与实际鼠标输入；普通避让场景使用独立AppKit目标窗口、生产Host、真实AX/CG几何和正常退出读回，不由目标夹具替产品完成恢复。Settings场景使用真实主窗口、原生控件与独立资料；其临时模块目录未安装实际模块包，权限实图只证明实际显示的辅助功能状态，未在该场景授予录屏或播放器权限。停用模块权限与异步生命周期另由服务回归覆盖。

未把云端结果扩展为物理多显示器热插拔／旋转、真实双应用Split View、正式签名首次安装TCC、真实播放器实播或已登录浏览器草稿上传成功率的结论。没有连接本地Mac或覆盖日常正式安装，也未运行Beta R4开发或修改PR #16。
