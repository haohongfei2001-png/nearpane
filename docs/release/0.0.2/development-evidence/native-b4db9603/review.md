# b4db9603：原生空桌面与菜单失败原件

日期：2026-12-01。来源提交：`b4db9603b7c814e7ee4ff8f78d234cbd1a5b5ed0`。

**两轮原始结果均为 FAIL，原件未改写。** 本目录保存 6 份原始 JSON；每份复制后均按大小及 SHA-256 核对，完整来源路径和哈希见 [manifest.json](manifest.json)。不复制 PNG，也不从删除或不合格的菜单画面补造证据。

## 原生 V2.4：主要交互走通，空桌面恢复尚未取得正证据

[原始回执](receipt.json)共 105 项，103 项 `passed=true`。失败项是 `timeout-native-exit-restores-empty-desktop`；另一条 `failure-context-before-target-cleanup` 保留同一失败现场，不算第二个独立产品缺陷。[runner](runner.json)退出码为 3。

此前实际走过真实原生全屏识别、四边 44pt 窄条及同窗口展开／收起、截图三模式、活跃截图收起后的可达取消、暂停歌词板真实鼠标进入／离开、关闭全屏工具与重新开启、返回仍有普通窗口的桌面。回执记录同领域及资料保持，也记录了 20 张 WindowServer 图像；本次归档没有复制或重新评审这些图像。代码检查及图像存在本身不代表视觉品质已经通过。

可选空桌面阶段已从真实原生全屏开始，并实际观察到其他应用隐藏。失败时自有目标已是 `phase=ordinary-hidden`、`nativeFullscreen=false`；生产只读快照仍为 `observation=unknown`，`ordinaryPanelVisible=false`。`emptyDesktopProofPresent=true` 仅说明字段存在，实际 `emptyDesktopDisplayIDs=[]`，目标屏没有合格的空桌面正证据。快照同时记录 AX 可用、数据新鲜、拓扑一致、无截断、工作窗口数为 0；**不能把零工作窗口直接等同于通过空桌面资格，也不能把 unknown 改写为 ordinary**。本轮没有证明这一返回路径成功。

这些证据来自绑定可执行文件的隔离 DEBUG 夹具；歌词使用明示的暂停夹具，只证明模型和选择连续性，不证明真实 Music／QQ 选源或同步。这里也没有宣称普通原签 107、Mission Control／Dock／触控板手势或正式发行通过。

## 本轮清理已实际恢复九个应用

[清理原件](empty-desktop-restoration.json)为 schema 2。九个原来可见的应用均记录 `hideRequested=true`，随后真实观察到隐藏；恢复继续绑定原 `NSRunningApplication` 实例，不依赖重新查找 PID。每项均发出恢复请求，并在主 RunLoop 前进后读回 **`currentlyHidden=false`、`terminated=false`**。总结果为 `visibilityVerifiedAcrossRunLoopTurns=true`、`restoredOrTerminated=true`；自有 target 和 Host 未进入外部应用的 hide／restore 集合。

九次 hide 与九次 unhide 的同步 Bool 均为 false，但实际状态分别确实隐藏、随后可见。这轮原件证明夹具新的异步清理路径完成了恢复，不再重现 [f0b73f5e 的错误恢复判断](../native-f0b73f5e/review.md)。该清理事实不增加任何空桌面产品验收 PASS，也不改变本轮原始 FAIL。JSON 只记录匿名 PID 与可见性，不公开第三方应用名称清单。

## 菜单：隐私／身份门禁拒绝，没有合格图片

[菜单回执](menu/menu-receipt.json)在 nonce 身份检查后失败：`An unauthenticated front surface intersects the small status-button rectangle`。[菜单诊断](menu/visual-menu-icon-diagnostic.json)保留有界状态按钮几何，并明确 `qualification=UNQUALIFIED`，原始画面因身份／隐私／几何未确认而移除。[菜单 runner](menu/runner.json)退出码为 3。

`pictures=[]`、`composited=false`、`renderFallback=false`；`menuInteractionTested=false`，也未运行完整产品或外观矩阵检查。**本轮没有合格菜单图，也没有菜单交互或图标视觉 PASS。** 几何被记录不等于前景身份或实际图标已经获证；本归档不推测是哪一个真实系统表面导致拒绝，也不放宽该门禁。

## 保存边界

原始目录分别为授权 Mac 上的 `build/experience-v24/native-b4db9603/` 与 `build/experience-v24/menu-b4db9603/`，绝对路径见清单。两个 runner 均记录 `sourceAppModified=false`、`publicReleaseModified=false`。

归档前已检查所选 JSON：内容限于自有夹具身份、进程／窗口编号、二进制哈希、几何及匿名恢复读回，未发现个人文档、歌词、歌曲内容或第三方应用名称清单，因此六份均保存原字节，不做重新序列化或删改。此次工作只读取已有回执并写入仓库，没有操作 Mac GUI、重跑验收、控制播放器或改变应用可见性。
