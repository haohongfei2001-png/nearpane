# 4f15a61f 工程 Release 与 R4 预设

干净源码 `4f15a61f9185e44abfb6b55739264f832af73715` 在独立可写目录以 macOS 27 SDK 离线完成完整 Release 构建及 `spaces-r4` 工程封装。Saytile 130 个文件、Riftlet 103 个文件、Sparkle 2.10.1 和锁定的 Yams revision 均由已有本地依赖校验。Host、worker 和模块均从此次构建取得。

| 对象 | 产品身份 | 实际结果 |
| --- | --- | --- |
| 原生构建输入 | `com.holdsnow.nearpane.host`，源码 Info.plist 0.0.1（105），位于临时树 | 56 个资源静态校验通过，资源摘要 `8e363600c9d258d63e43ee64c165d6a1aafc84d82a28bc3fc37f26acbad380ee`。Host 资源自检和 ABI 1 自检通过，Corner 和 Spaces 均拒绝无资格的虚拟目标并关闭。 |
| R4 工程包 | `com.holdsnow.nearpane.alpha`，0.1.0（108），hardened ad-hoc | 正式预设完成工程封装，包树静态校验通过。Host ZIP 31,040,807 字节，SHA-256 `82111335e1c7ba897e296defa9271ca8094c473d4416fa491bcf18403d12a019`。最终 Host ABI 运行检查在进入 Host 前被 dyld 拒绝。 |
| Spaces 模块 | `com.holdsnow.nearpane.desktop`，兼容 build 108 | 模块归档中的 `Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine`、本次模块展开对象及最终 Host 指纹一致，SHA-256 为 `d2a6c65f27c1eda632a2c85a01e35e561a40342e7a9894aee1e82394690f0a1b`。原 worker 协议自检通过并读回 0.1.0（108）。 |

原生输入的 Helpers 含 DesktopReader、OrdinaryWindowController、SpaceAction、CornerGuardian 和 SpacesEngine。最终 Host 含前四项及 NearpaneAutomation，SpacesEngine 在独立模块中。目录内 LyricTile 预装、Riftlet 和 Spaces 可下载，三份模块归档均校验目录摘要与字节数。最终包内 Sparkle.framework 的 Sparkle、Autoupdate、Updater.app 与两个 XPC 服务均有实际指纹，更新配置保留固定正式通道和签名 feed 要求。[成品与模块逐项读回](readback.json)

最终 Host 和 Sparkle 都使用无 TeamIdentifier 的 hardened ad-hoc 签名。框架位于正确 runpath 且通过静态校验。dyld 拒绝映射，报告二者 Team IDs 不同。最终 Host ABI 自检以 SIGABRT 退出，随后没有再尝试包装后 Host 的资源运行自检。原生输入的 ABI 成功仅适用于其自身可执行文件。本次未更改 Library Validation 或重签失败对象。

此包没有 Developer ID 签封、公证、Gatekeeper 或产品资格。没有安装、访问公开更新源、执行桌面操作或发行。此前已独立签封的 `90e5166c` 对应另一份成品。[原始构建、静态校验及 dyld 日志](raw-build-receipts.zip) · [原件摘要](manifest.json) · [历史签封](../r4-108-signed-90e5166c/package-verification.json)
