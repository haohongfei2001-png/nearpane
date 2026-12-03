# f0b73f5e：保留原失败与独立恢复事实

日期：2026-12-01。来源提交：`f0b73f5e91d78a7d93731096408f0540bb281b2f`。

**原始验收结果仍为 FAIL，不改写为通过。** 实际执行记录共 104 项：102 项 `passed=true`；`empty-return-hide-requests-accepted` 为实质失败，另一条 `passed=false` 是保留失败现场的 `failure-context-before-target-cleanup`。runner 退出码为 3。

## 已实际走通的范围

这次真实原生运行已走过四边窄条／展开、同一面板与领域保持、截图三模式、活跃截图收起后的取消、歌词板静止／真实悬停、全屏功能关闭及回到普通桌面等关键交互。回执记录 21 张 WindowServer 图像；负责人已经审阅本轮重要画面。本目录不复制 PNG，原图仍在下述 Mac 目录；最新完整成功取证时再归档相应新图。

这些证据来自可执行文件绑定的 DEBUG 原生夹具和一次性资料，不能代替普通原签 107 的实播、公开成品或正式发行资格。歌词内容是明示的隔离夹具，不能据此宣称真实 Music／QQ 选源与同步通过。

## 空桌面入口失败及旧恢复字段的缺陷

可选空桌面阶段对 9 个原来可见的常规应用发出了 `hide()`。9 次同步返回均为 false，但后续真实 `isHidden` 读回均为 true。旧夹具把同步 Bool 当成成功资格，因而在 `empty-return-hide-requests-accepted` 失败，**尚未完成全屏退出到严格空桌面的最终正向证明**。

同一个错误还进入了旧恢复条件：它只恢复 `hideAccepted=true` 的对象，排除了上述全部 9 个已被实际隐藏的应用。因此原 `empty-desktop-restoration.json` 中的 `restoredOrTerminated=true` **不是有效恢复证明**。原件同时保留了九项 `currentlyHidden=true`、`restoreRequested=false`，能直接揭示该错误。本归档完整保留这个自相矛盾的失败原件，不修字段、不补写成功结果。

后续源码修正只涉及验收夹具：将已发出的请求与同步返回分开，保留原 `NSRunningApplication` 实例，以让主 RunLoop 前进后的真实可见状态验收，并在成功和失败路径都等待恢复读回。Apple 对动态属性缓存及主 RunLoop 更新的说明见 [NSRunningApplication 官方文档](https://developer.apple.com/documentation/appkit/nsrunningapplication)。新源码尚需其自身的实际运行证据，本轮原 FAIL 不被追溯修改。

## root 随后的独立恢复

负责人另行以原 PID 和同来源内核进程 birth 绑定，执行正常 `unhide()` 并实际读回。恢复清单与原夹具发出 hide 的九个原可见 PID 集合完全相同：其中 1 个在外部恢复读回前已自行可见，8 个仍隐藏；最终 **9 个全部 `afterHidden=false`，9 个仍在运行**。9 次 `unhide()` 的同步返回也均为 false，再次说明该返回值不能代替后续实际可见状态。

外部恢复原件含应用 bundle 名称，保留在授权 Mac 上；本目录仅发布原件大小、SHA-256 与 [匿名读回摘要](external-visibility-recovery-anonymous.json)，不公开应用清单。恢复事实用于说明用户桌面已恢复，**不增加任何产品验收 PASS**。

## 原字节与 SHA-256

来源目录：`/Users/hhf/Documents/GitHub/nearpane-v002-experience/build/experience-v24/native-f0b73f5e/`。

前三份 JSON 已按原字节复制到本目录，复制后重新核对大小及 SHA-256；未重新序列化。第四份只发布哈希与匿名摘要。

| 原文件 | 字节数 | SHA-256 | 保存范围 |
| --- | ---: | --- | --- |
| `receipt.json` | 88,767 | `9ce9f046677b9a5e9a3b7af75cbcfff7bd609f7f32f971a268c92cfa82bdc616` | 原字节 |
| `runner.json` | 855 | `16ca910f580a25dc0731ebe965c80de957213ddfebb97b61a331079c8a630cd3` | 原字节 |
| `empty-desktop-restoration.json` | 3,489 | `3e6e8f047ba6a7d0970bf5a2f0850ec3015bf2244aab532b3fe9edb3400b2c9f` | 原字节；错误恢复字段明确失去证明资格 |
| `external-visibility-recovery.json` | 2,203 | `a51a97fddc9a0ce71384d40d8d80b66715986b36dd0110c7926be39d682c4a84` | 原件留 Mac；匿名摘要进入仓库 |

机器可读文件清单见 [manifest.json](manifest.json)。本次保存没有操作 Mac GUI、播放器或应用可见性，也没有重新运行验收。
