# 34eec9a7：真实原生 V2.4 107 项通过

来源提交：34eec9a73256eb85a6380c8f6b0c73a73b3c91c2。日期：2026-12-01。

**原始 [receipt.json](receipt.json) 为 PASS，107 项全部 passed=true；[runner.json](runner.json) 退出码为 0。** 原件及所有选定图像按原字节复制，大小与 SHA-256 已逐项核对，见 [manifest.json](manifest.json)。本目录只新增这次成功运行的证据，不改写此前 f0b73f5e、b4db9603 的 FAIL。

## 真实运行与资料范围

本轮运行的是 nonce 绑定、隔离资料的 DEBUG 原生夹具，runner 明确记录 signingIdentity=ad-hoc。它通过生产 NativeDesktopProvider.packaged 只读观察自有独立 App 的真实 AppKit toggleFullScreen 与委托完成事件，再由生产 DisplayPanels、FullscreenToolPanelController、EdgeSurfaceView 呈现。没有注入全屏分类，也没有把夹具当作普通原签 107 或正式发行候选。

107 项覆盖真实普通桌面→原生全屏、四边 44pt 窄条／同窗口展开收起、命中区域、无 Spaces、领域连续性、截图三模式及保存默认、活跃截图收起后的可达取消与无迟到截图、暂停歌词的真实鼠标进入／离开、关闭／重新启用全屏工具、完整原生工作区保持、回到有普通窗口的桌面，以及本次首次取得正证据的空桌面返回。

歌词是明示的自有暂停内容夹具，用于验证模型／选择保持和实际控件呈现；没有运行实际 Music／QQ 来证明歌曲、歌词匹配、封面来源或播放时钟。截图选择／取消也不替代普通原签 107 的实际截图提交、Finder 拖入、浏览器附加及保存恢复。

## 空桌面恢复已取得严格正证据

receipt.emptyDesktop.beforeExit 为实际 native，目标 nativeFullscreen=true；退出并隐藏自有目标后，observedReturn 为 ordinary，目标屏 ID 确实出现在 emptyDesktopDisplayIDs，ordinaryPanelVisible=true、workspacePresent=false、fixtureFullscreenSet=false。两份完整只读原始库存匹配，readerGate=eligible、blockingSurfaceCount=0；这不是以“工作窗口列表为空”推导出的放宽资格。

同一目标屏的非交互 Apple Screenshot 表面由生产代码按实际身份识别；诊断如实记录 verifiedNoninteractiveAppleScreenshot。原快照、表面身份／几何与判据保存在回执中，不把这次特定系统环境扩大成所有 OS／屏幕配置均已验证。

[empty-desktop-restoration.json](empty-desktop-restoration.json) 逐项记录本轮暂时隐藏的 9 个原可见应用：均已发出恢复请求，主 RunLoop 前进后全部 currentlyHidden=false 且 terminated=false。同步 hide／unhide Bool 仍为原始信息，恢复依据是实际状态。自有 target／Host 不进入外部应用隐藏集合。本次归档没有再操作这些应用。

## 原生图像与动画关键帧：待负责人视觉审阅

保存全部 21 个本轮命名状态图与对应捕获诊断，使原 receipt 的图片引用可完整回读。所有图片都是仅自有板窗口的 WindowServer SCScreenshotManager 输出，像素尺寸与原回执／PNG 头一致；未复制个人全屏桌面，也未重新绘制、拼图或用设计合成图替代。

| 场景 | 原图 |
| --- | --- |
| 普通桌面与返回 | [进入前](01-ordinary-before-fullscreen.png)、[正常返回](16-ordinary-returned.png)、[空桌面返回](18-ordinary-empty-desktop-return.png) |
| 右侧窄条与展开 | [浅色](02-right-rail-light.png)、[深色](03-right-rail-dark.png)、[展开](04-right-expanded.png) |
| 截图三模式与取消 | [窗口](05-fullscreen-window-capture.png)、[区域](06-fullscreen-region-capture.png)、[全屏](07-fullscreen-screen-capture.png)、[收起时取消](08-rail-with-reachable-cancel.png)、[取消后](09-right-cancelled.png) |
| 暂停歌词与真实悬停 | [静止](10a-paused-lyrics-quiet.png)、[悬停](10b-paused-lyrics-native-hover.png)、[鼠标离开](10c-paused-lyrics-returned.png) |
| 左／上／下 | [左窄条](12-left-rail.png)、[左展开](12-left-expanded.png)、[上窄条](13-top-rail.png)、[上展开](13-top-expanded.png)、[下窄条](14-bottom-rail.png)、[下展开](14-bottom-expanded.png) |
| 再入全屏后转空桌面 | [退出前窄条](17-fullscreen-before-empty-return.png) |

展开保存 04-expand-keyframe-00.png 至 05.png 六张原始帧；收起保存 11-collapse-keyframe-00.png 至 05.png 六张原始帧，包括内容哈希相同的稳定后帧。receipt.transitions 保留每帧请求／完成相对 mouseUp 的实际时间、当时窗口框与哈希。它们是有真实采集延迟的离散关键帧，不是连续录屏，不据此虚构帧率或补造中间帧。

**人工视觉审阅为 PARTIAL_ROOT_REVIEW。** 负责人已亲自查看 02-right-rail-light、04-right-expanded、08-rail-with-reachable-cancel、11-collapse-keyframe-01、18-ordinary-empty-desktop-return 五张原图，确认其中的原生中性窄条与两个入口、成熟原板展开、可见取消入口、桌面返回板，以及没有用设计合成图替代实际界面。逐图结论、SHA 与来源见 [manual-review.json](manual-review.json)。

11-collapse-keyframe-01 的实际 322×420 透明画布内，窄条位于左上方；这张已经看过，但动画呈现是否需修正仍由另一项只读审阅判断。不能写成 flawless、完整动画已通过或连续视频已经验证。其余 28 张尚未人工审阅，像素存在、尺寸／哈希一致或 107 个检查通过不替代视觉判断。原始 capture-diagnostic 的 VISUAL_REVIEW_PENDING 标记保持原字节，后续人工结论单独追加，不追改原件。

## 同源辅助验证的有限结论

[validation-metadata.json](validation-metadata.json) 记录 source-tests-r18.log 的原路径、200137 字节、SHA-256 ba24602439055e4e0ad5750558c106533da9e4556ef760c9501821fa135d6547，以及原结尾：53 tests in 21 suites passed after 0.804 seconds。这是本次选择的 53 项源码测试，不是完整历史测试集；没有复制整份编译日志。

同一记录还保存 Finder helper 的空编译日志身份、源码 SHA 与实际 arm64 Mach-O 大小／SHA。负责人报告编译成功，归档只读确认空日志和输出文件存在；没有执行 Finder 选择预检或拖入，没有新增文件业务 PASS。

本轮 V2.4 通过不包含另一次菜单图标验收，也不证明 Mission Control／Dock／触控板、原签成品的实播与文件业务、安装升级、公证、公开下载或正式发行。以上范围均保持各自独立的实际门禁。

## 归档操作

只在以原源码提交为 parent 的独立 detached Git worktree 内复制证据并提交。没有修改主 checkout、没有推送、没有操作 Mac GUI，也没有运行产品／播放器／Finder。最终视觉审阅及后续 cherry-pick／push 由负责人完成。
