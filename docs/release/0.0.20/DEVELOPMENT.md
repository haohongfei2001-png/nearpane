# Nearpane 0.0.20 开发核对

从 0.0.19 的 a92ac05e 分出 dev/stable-020。141 是暂定构建号。正式发行、更新源、日常安装和 R4 保持原状。开发期间按主题检查了产品源码、原生测试和分发脚本。下表区分已有能力、这次实际变更和仍需完成的工作。缺陷状态以 [问题中心](../../../ISSUE_CENTER.md) 为准。

## 面向公开使用的 20 项核对

下表的 Swift 文件名对应仓库 Sources 下的同名实现，脚本位于 scripts 或 scripts/acceptance。

| 项目 | 源码证据及本轮处理 | 限制或待验 |
|---|---|---|
| 崩溃监测 | 新增 LaunchRecovery.swift 和 LaunchDiagnostics.swift。本地记录异常结束，可主动选择 Nearpane 的 .ips，预览脱敏摘要 | 中断可能来自断电或强退。没有自动上传和全体用户的无崩溃率 |
| 启动救援 | 新增 LaunchJournal。相同构建连续两次在启动期中断进入救援面板。可手动预约 | 打开配置和检查数据库早于此阶段。损坏配置导致的早期异常另查 |
| 备份和恢复 | NotebookPersistence.swift 已有日志与恢复副本。新增 NearpaneDataPanel.swift、PersonalArchive.swift、NotebookRecoveryText.swift。截图索引做在线快照，备份带文件摘要，取回到新目录，可选文字历史 | 未做直接覆盖导入、跨机自动合并或账号迁移。用户自行保管明文备份 |
| 资料兼容 | ProfileGeneration.swift、CandidateProfile.swift、OfficialModules.swift 和 NotebookPersistence.swift 已有独占写锁、旧格式迁移和模块校验。旧文件副本新增取回入口 | 019 发行后刷新真实模块身份，旧版读取新版资料不可假定安全 |
| 停推与修复 | prepare-update-appcast.py 已有签名空源，新增 check-update-transition.py 支持 hold、recover、readback 比对和三组升级回执 | 此命令不发布，停推不能撤回已下载包或关闭直接下载 |
| 分阶段更新 | 默认给新正式更新源写入 Sparkle 86400 秒分组间隔。保留立即推送选项 | 需正式签名读回和分组验收。手动检查不受分组限制 |
| 存储空间 | 按五类资料核算可备份文件，低空间提示，目标空间和中断保护，历史旧文件可定位 | 不代表整个磁盘实际占用。系统缓存、浏览状态、个人备份和模块安装包单独管理 |
| 退出与恢复 | ApplicationTerminationPreparation、ApplicationUpdater、PublicBoundaryAvoidance 已有保护。复制时拦截退出和更新，暂停不改写偏好 | 台前调度、多屏、休眠恢复及真实升级必须复测 |
| 首用 | 已有 NearpanePublicWelcomeShown。新增 NearpaneGettingStarted，使用同一权限页，按模块实际状态跳转 | 需要清洁用户样本验证首次成功使用，未把点开算成成功 |
| 登录启动 | MainWindowGeneralSettings.swift 使用 SMAppService 注册、取消、读取系统审核状态 | 复测系统禁止和外部恢复 |
| 安装与卸载 | 正式包已有 LSMultipleInstancesProhibited。新增 InstallationLocation.swift 与重装提示 | 移除应用默认保留资料。未增加自动抹除个人资料、钥匙串与第三方登录的工具 |
| 权限恢复 | ProductPermissions.swift、MainWindowPermissions.swift 已有按需授权和状态回读，补首用快照处理 | 需在独立系统用户下验证拒绝、撤销和重新授权 |
| 临时暂停 | 新增 DesktopPresentationPause.swift，支持两种时长、当前会话和立即恢复，接入原窗口恢复机制 | 定时器不得解除用户仍在使用的演示模式 |
| 演示隐私 | 隐藏宿主、内嵌面板及草稿，暂停截图目录监听。演示保留留白，明确暂停避让才请求恢复窗口 | 无法控制已共享的画面、外部应用或系统截图。恢复后可能补收录 |
| 性能能耗 | 复用现有进程树和能耗计数。新增 stable-maturity/resource-budget.py，支持时间、阈值、子进程和不完整结果 | 短采样不能代表 020、72 小时、电池或低内存机表现 |
| 网络与离线 | OfficialModules.swift 已优先用内置归档，新增临时网络失败有限重试。保留签名、完整性和取消语义 | 无第二分发源、跨网络续传或国内多运营商实测 |
| 使用统计 | UsageMeter.swift、services/usage 已具备自愿参与、活跃和留存汇总。明确区分运行与实际操作 | 141 没有上线验收回执。默认不启用，不拿下载量或参与标识充当人数 |
| 主动诊断 | 复用 ProductFeedbackSettings.swift 的预览和离线草稿。新增本地可复制与导出的启动摘要 | 不自动附加崩溃原件或用户内容 |
| 语言与无障碍 | 首用帮助、安装提示支持简中与英文，保留原中文控件定位，添加辅助功能标签及窄屏回退 | 整体界面仍以中文为主。全流程 VoiceOver、大字和减少动态效果待验 |
| 商业化 | 核对 BuiltinCatalog、PublicReleasePreset、OfficialModuleStore 的稳定 ID、安装与启用边界。当前不要求账户 | 暂无交易、授权、退款或恢复购买。模块安装状态与统计标识均不作付费凭证，收费方式待产品决定 |

## 019 正式发行后

1. 用正式发行记录、源码和官网清单相互核对。将对应 019 的修复合入 020，保留 020 已经验证的能力。若构建号有变化，联动 Info.plist 和 PublicReleasePreset。
2. 从实际签名归档补齐升级基线，包含 019 的产品源码、安装包身份和原模块校验。136、139 的跨版夹具继续保留。官方服务的启用记录按构建独立核对。
3. 执行 scripts/dev verify all --wait，按实际条件复测权限、用户资料及离线旧模块。对同一签名成品执行干净安装、立即升级、退出升级、取消和 HTTP 503 后恢复，检查窗口、记事本、截图、待办与设置。只使用测试资料。
4. 在正式发行授权前，保留官网、公开下载和签名源。分组工具的输出不是发行凭证。脚本 --smoke 接受三份回执，省略时只做更新源比较。
