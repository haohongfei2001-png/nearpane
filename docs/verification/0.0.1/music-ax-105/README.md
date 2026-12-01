# 音乐板辅助功能命中：自有原生复现

这是自有 3 秒 AppKit/SwiftUI 窗口的原始诊断，未启动 Nearpane、播放器或真实 profile，未投递输入。它验证修复机制，**不是最终签名 105 的业务验收**。

在首次读取辅助功能树后，再显示控制按钮：`before.jsonl` 的三个按钮中心全部命中整板歌词元素；`after.jsonl` 的三个中心均命中各自按钮，原标识仍然不同。两态均保留唯一完整歌词，已有 `nearpane-lyrics-card` 仍是唯一、同尺寸的 `AXScrollArea`。原生字形视图尺寸始终为 212×27。SwiftUI 仍将歌词的 AX frame 扩到整板；本修复消除了额外容器对同级控制的命中截获，不宣称 AX 几何已全部修正。

生产差异仅为删除 `LyricPanelView` 上的 `.accessibilityElement(children: .contain)` 和 `lyric-panel` 标识。绘制、歌词内容、VoiceOver 文本、hover、按钮和鼠标事件逻辑不变。整板观察改用已有的外层滚动区域。

`before.swift` / `after.swift` 是实际编译运行的诊断原字节，`receipt.json` 记录哈希及前后断言。两者使用 `a44ef12f6ccc404814a0082df68f9135f1e64d34` 的下列源文件：

- `Products/LyricTile/Sources/LyricCore/Domain.swift`
- `Products/LyricTile/Sources/LyricCore/PlaybackClock.swift`
- `Products/LyricTile/Sources/LyricUI/LyricGlyphText.swift`，仅在诊断副本中去掉 `import LyricCore`，以同一编译单元构建。
- `Sources/NearpaneUI/OverlayScrollbars.swift`

复现时将这些源文件和一个诊断文件复制到新的私有目录，诊断文件命名为 `OwnedLyricAXProbe.swift`。既有辅助功能权限不足时应记录未完成，工具不会申请权限。编译与执行入口：

```sh
xcrun swiftc -swift-version 6 -target arm64-apple-macos26.0 -O \
  -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -parse-as-library Domain.swift PlaybackClock.swift LyricGlyphText.swift \
  OverlayScrollbars.swift OwnedLyricAXProbe.swift -o OwnedLyricAXProbe
./OwnedLyricAXProbe > probe.jsonl
```

执行只创建自己的短暂窗口和只读子观察进程；需安排在原生验收空档。最后仍须在最终签名应用上用实际窗口、进程签名和控制节点完成三控件的物理验证。
