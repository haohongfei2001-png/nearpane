# Nearpane 应用内更新

Nearpane 复用 Riftlet 已采用的 Sparkle 2.10.1。框架版本、Git revision、官方二进制 ZIP 和 framework 内容摘要固定在 `Dependencies/update-runtime.json`，构建只使用经校验的本地缓存。安装包携带框架及嵌套更新助手，用户运行时无需 Swift、Python 或开发工具。

「设置 → 关于与更新」提供每日自动检查、自动下载并在退出时安装，以及立即检查入口。正式默认值由已签名 Info.plist 提供：自动检查、允许自动更新、自动下载安装均开启；Sparkle 保留用户之后的选择，不在每次启动时覆盖。检查间隔为 86400 秒。后台下载完成后正常退出即可安装，用户也可在同一个主窗口立即安装并重新打开；不额外弹出管理窗口，不强行打断当前任务。系统信息统计和更新说明中的 JavaScript 关闭。

## 独立的发布身份

正式通道固定为 `https://nearpane.com/updates/nearpane/appcast.xml`。Nearpane 的 bundle ID 为 `com.holdsnow.nearpane.alpha`。Riftlet 的 feed、公钥和版本不用于 Nearpane；共享 GitHub 仓库的 latest 也不用于选择 Nearpane 更新。

公开通道配置保存在 `Dependencies/nearpane-update-channel.json`。Nearpane 独立 Ed25519 公钥已通过固定 Sparkle 官方工具产生，私钥保存在发布 Mac 的 Keychain，账户为 `com.holdsnow.nearpane.updates`，未导出到源码或安装包。打包时写入 `SUPublicEDKey`，缺失或不一致时拒绝生产打包。HOLD 阶段的正式通道只允许已签名的空 appcast，不提供尚未取得资格的更新条目。

发布更新时使用该账户签名 appcast 和更新归档，固定版本、build、来源和资源 URL。Developer ID、公证和权限主体兼容继续按发行门禁完成。此前手动 7f 候选未启用更新器，不能自行取得这次自动更新功能；首次换入新宿主需要一次正常安装替换。后续携带有效通道的宿主再由 Sparkle 更新。

## 验证与退出

更新清单必须签名，`SUSignedFeedFailureExpirationInterval=0`，不设置签名失败过期放行。下载包在解压前验证。Nearpane 要求 build 严格增加且营销版本不倒退，允许同一营销版本的更高 build；拒绝无签名、相同或旧 build、营销版本降级及非 HTTPS 资源。完整性和替换由 Sparkle 的安装机制处理。

资料导入和切换同步核对 Sparkle 当前会话，以及已获用户同意的下载或安装。UI 会话结束不会清除安装准入，独立安装器仍可能运行。只有确定发生在安装开始前的下载取消才释放对应准入。安装前再检查当前资料操作，繁忙时保存 Sparkle 的继续安装回调，并在 Settings 提供继续入口。Stable 0.0.20 起，Host 只为真实未保存内容、实际资料写入和不可安全中断的操作协调退出与资料锁。只读统计不占用传输状态。安装条件不足只推迟安装，不否决正常退出。普通避让停止后不回写窗口、不等其他应用，也不留待下次启动处理。按 [NP-020-EXIT](../ISSUE_CENTER.md) 核对实现与实测。Updater 不直接修改资料、不重播附件、也不对窗口发起操作。

`scripts/prepare-update-runtime.py` 获取和核验固定框架。`--offline` 要求已有正确归档。`--embed APP --sign-development` 将框架、许可和来源说明放入候选，清除构建目录 RPATH，并从内向外进行本地签封。`check-alpha-distribution.py` 检查嵌套身份、版本、系统下限及 Host 运行路径，`rehearse-alpha-signing.py` 在副本上演练完整封签。

离线策略测试和固定来源测试不能代替完整下载、替换、重启验收。0.0.0 的发行记录新增 `application_automatic_update` 资格项；使用明确标识的非发行工程低 build 基线、私有 HTTPS 签名 feed 和最终 101 原字节目标完成有限实测，独立核对签名、目标版本、正常退出、资料代际和重启。该结果不冒称旧手动 101 曾具备自动更新。原有业务门禁保持，实际验收结果和最终成品身份见[历史索引](repository-history.md)。

参考 [Sparkle 配置契约](https://sparkle-project.org/documentation/customization/)、[程序接入](https://sparkle-project.org/documentation/programmatic-setup/)，以及 [Riftlet 固定来源的更新器](https://github.com/haohongfei2001-png/Riftlet/blob/44f745a15ecb3682a9da0bda17f17a5d9fc1f07e/Sources/RiftletApp/ApplicationUpdater.swift)。

## 本机安装的权限身份

通过 `scripts/build-candidate.sh` 安装或导出候选包时，沿用 `com.holdsnow.nearpane.alpha` 和 Developer ID 团队 `ZB9D4T66QB`。默认从有效的 Developer ID Application 证书中选择该团队的唯一匹配，有多张时由维护者指定证书指纹。首次安装、从旧临时签名迁移和后续覆盖安装均逐项检查 Host 和七个权限相关助手。正式安装拒绝临时签名、错误团队、改变的助手标识及指向某次构建哈希的指定要求。替换已稳定签名的旧版时还会双向验证双方的指定要求。归档与直接安装都使用 `Nearpane.app` 作为包名，版本号只用于外层 ZIP。开发命令 `scripts/build-app.sh` 使用单独的 bundle ID。可对下载后解包的原件运行 `python3 scripts/check-alpha-distribution.py Nearpane.app --require-install-identity` 复核。

2026-11-19 对实际 build 85 和已安装 build 86 的八个签名主体完成 16 次双向验证。清理旧成品后重新启动 build 86，其实时读数仍为辅助功能和屏幕录制均未授权。旧临时签名的授权需要账户所有者在这两个隐私设置项中移除旧 Nearpane 条目，添加当前 `/Applications/Nearpane.app` 并允许，按系统提示重启。后续符合相同指定要求的版本具备承接该授权的身份条件，用户撤销或系统另行确认时以运行时读数为准。清理已按用户要求移除旧版归档，包括此前收据中记载的 build 85 回退 ZIP。

参考 [Apple 的跨版本代码身份说明](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)。
