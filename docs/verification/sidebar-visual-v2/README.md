# 侧栏 V2：实现与原生验收

**当前桌面精修与正常透明度验收见[最新运行记录](../sidebar-desktop-polish/README.md)。** 本页保留初版 V2 的实现与原生检查证据，不能替代后续完整桌面的材质与动态窗口尺寸复核。日期：2026-11-29（北京时间）。

依据[当前视觉权威](../../../design/NEARPANE-VISUAL-AUTHORITY.md)实现。开发基线为 main `e16798e90343b859f485e623ee902b2b37814777`；对应 [PR #20](https://github.com/haohongfei2001-png/nearpane/pull/20)。批准的设计稿、SVG 与原始参数保存在[设计资产目录](../../../design/assets/sidebar-v2-20261128/)。

## 已落地的行为

- 独立中性玻璃面板，工具之间的间距透空；透明度只作用于底面，文字、窗口截图与控件保持清晰。
- 默认语音 → 截图文件 → 歌词／随手记／时钟 → Spaces，保留用户排序；未显示模块不留槽，没有 Spaces 时自然结束。
- Spaces 使用完整显示器坐标和统一缩尺，只合成窗口内容。窗口外区域为共享透明度的中性材质，不绘制或采样桌面壁纸。数量增加先收紧、收纳工具，再沿排列轴滚动；原生覆盖式滚动条不挤裁卡片。
- 默认纵向厚度 240 pt、横向厚度 192 pt、边缘留距 16 pt。16:9 卡片为 240×142 / 328.89×192；9:16 副屏横向为 115×192。各数量场景保持对应尺寸。
- Saytile 复制 30×26、捕获 54×26，精修复制描边与共享五条声波。完整、受压、收纳与横向形态仍保留既定正文、底部控件和同一个会话。
- LyricTile 沿用成熟排版、状态与控制，仅继承宿主中性底面；主线统一随手记及其资料迁移保持不变。

## 可复查的结果

[macOS Actions 运行](https://github.com/haohongfei2001-png/nearpane/actions/runs/46198304841) · [机器可读汇总](e72eb817/verification-summary.json) · [文件 SHA-256](e72eb817/SHA256SUMS)

| 验收 | 结果 | 证据 |
| --- | --- | --- |
| 完整源码测试 | 1039 个测试、166 个 suite 全部通过 | [摘要](e72eb817/source-tests.txt)；完整日志在运行的 source-diagnostics artifact |
| 完整 Host 构建与包完整性 | 通过 | [包验证](e72eb817/quick-notes-evidence/package-verification.log)；构建日志与候选 ZIP 在 Actions |
| 原生工作台回归 | 57 项检查，35 张 WindowServer 截图 | [原生收据](e72eb817/unified-workbench-evidence/native/native-workbench-receipt.json) |
| 随手记原生输入与界面 | 53 项检查，14 张截图 | [原生收据](e72eb817/quick-notes-evidence/native/ui/native-quick-notes-receipt.json) |
| 正常退出、重启、强制终止恢复、旧资料迁移 | 通过，跨 6 个独立进程 | [运行收据](e72eb817/quick-notes-evidence/runner-receipt.json) |
| V2 外观 | 浅／深、材质／实色策略、Voice 4 种密度、3／5／8 个 Spaces 横纵及竖屏；窗口像素不随底面淡化 | [原生组件 PNG](e72eb817/components/) |
| 实际生产 Spaces 列表 | 稳定尺寸、溢出边界、历史窗口几何和原色 | [Spaces 原生 PNG](e72eb817/spaces/) |

源码测试还覆盖 0／1／3／4／5／8 组的预算、用户排序、工具收纳／展开、配置升级、隐藏状态、工作区预留和跨方向几何。四边检查使用真正的 `EdgeWindowController` / `NSPanel`，验证 16 pt 留距与相应默认厚度。无 Space 的初始状态不占一个虚拟卡片；溢出测试同时检查卡片尺寸与实际 `NSClipView` 的交叉轴边界。

### 快速看图

- 语音：[浅色](e72eb817/components/voice-full-light.png)、[深色](e72eb817/components/voice-full-dark.png)、[受压](e72eb817/components/voice-compressed-light.png)、[横向收纳](e72eb817/components/voice-horizontal-stowed-light.png)。
- 完整工具侧栏：[左](e72eb817/unified-workbench-evidence/native/sidebar-native-left.png)、[右](e72eb817/unified-workbench-evidence/native/sidebar-native-right.png)、[上](e72eb817/unified-workbench-evidence/native/sidebar-native-top.png)、[下](e72eb817/unified-workbench-evidence/native/sidebar-native-bottom.png)、[深色横向](e72eb817/unified-workbench-evidence/native/sidebar-native-bottom-dark.png)。
- Spaces：[浅色底面](e72eb817/components/space-backing-light-glass.png)、[深色底面](e72eb817/components/space-backing-dark-glass.png)、[纵向 8 组](e72eb817/components/vertical-8-spaces.png)、[横向 8 组](e72eb817/components/horizontal-8-spaces.png)、[竖屏 8 组](e72eb817/components/portrait-spaces-8-spaces.png)。
- 歌词：[播放](e72eb817/unified-workbench-evidence/native/lyrics-playing-sidebar.png)、[暂停](e72eb817/unified-workbench-evidence/native/lyrics-paused-sidebar.png)、[暂停悬停](e72eb817/unified-workbench-evidence/native/lyrics-paused-native-hover.png)、[有歌无歌词](e72eb817/unified-workbench-evidence/native/lyrics-noLyrics-sidebar.png)。播放器退出撤下与释放空间由原生收据中的对应检查记录。

## 证据范围与版本

测试分支提交为 `e72eb8170012d486a01b725a8f031ab02fc9ae16`；Actions 的 PR 合并检出提交为 `dd637b4a1a1f7c3784e24e8e856576780adc3791`。源码子树、构建输入与候选校验值保存在汇总／收据内。随后归档证据和更新入口的文档提交不改变已测实现；PR 的最新 CI 状态独立可查。

这些 PNG 为原生 AppKit／SwiftUI 缓存渲染或 WindowServer 捕获，保留原始字节，没有重绘界面。内容为隔离的验收数据；组件图中颜色块代表合成窗口像素。`opaque-policy` 图直接验证生产渲染视图的实色策略，不宣称完成了人工切换系统设置的截图验证。

本轮验收确认外观、布局、原生控件与数据回归。真实播放器元数据／控制、真实其他应用的连续窗口调度、多显示器避让和原生全屏进出仍按各专项证据判断；[Spaces PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16) 资格独立。候选构建未替换日常安装，也不是签名、公证或正式发行。
