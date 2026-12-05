# Nearpane 品牌图标原生检查

本目录记录 2026-12-05 对实现提交 `a82e59322494f8fa038149285af2fea496efeefa` 的定向原生检查。批准母图与生产资源来源仍以同级品牌清单为准。

## 菜单栏模板

在 macOS 27.0（26A428）、Swift 6.4 上，将该提交的 `NearpaneMenuBarIcon.swift` 与 `scripts/acceptance/brand-icons.swift` 独立编译并运行。检查使用 AppKit 离屏渲染，没有启动 Nearpane、创建窗口或创建系统状态栏项目。

| 表示 | 像素画布 | 实体边界（含端点） | 两个主体的像素数 | 结果 |
| --- | --- | --- | --- | --- |
| 1× | 18 × 18 | x 1–16，y 3–14 | 99 / 66 | 居中、透明外沿、两部分可分辨 |
| 2× | 36 × 36 | x 2–33，y 6–29 | 404 / 268 | 居中、透明外沿、两部分可分辨 |

图形宽 16 pt，保持批准图的宽高比例；S 形中缝以 1 pt 光学校正适配小尺寸。模板由系统着色。

![浅色表面的原生模板预览，2×](menu-light-2x.png)
![深色表面的原生模板预览，2×](menu-dark-2x.png)

这些预览把实际 AppKit 渲染的透明度蒙版着色后置于中性底上，**不是实时菜单栏截图**。原始透明模板和 1× 预览也保存在本目录；机器可读结果见 [menu-review.json](menu-review.json)。

## 应用图标

同一提交的 `Resources/Nearpane.icns` 经系统 `iconutil --convert iconset` 成功解包，得到全部 10 个 PNG 表示。此检查证明原生图标容器可解码；不代表已有签名安装包或用户安装已更新。

## 关联检查

- 应用图标来源与打包约束：`scripts/test-app-icon.py` 的 5 项测试通过。
- 官网桌面与移动端浏览器回归：[Actions 47528635584](https://github.com/haohongfei2001-png/nearpane/actions/runs/47528635584) 通过。
- 完整候选构建与其他产品测试以 [PR #48](https://github.com/haohongfei2001-png/nearpane/pull/48) 对应的工作流记录为准；本文件不替代其验收范围。
