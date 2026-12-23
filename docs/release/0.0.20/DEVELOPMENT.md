# Nearpane 0.0.20 开发核对

dev/stable-020 从 a92ac05e 分出，现以正式 0.0.19（140）为基线，开发版本 0.0.20（141）。缺陷状态以[问题中心](../../../ISSUE_CENTER.md)为准。

## 2026-12-23 签名候选对照

在同一台 Apple 芯片 Mac 上，逐件核对 140 和 141 的签名与 SHA-256。应用大小只合计常规文件，排除符号链接，单位为字节。下表不代表运行内存或启动速度。

| 成品 | 0.0.19（140） | 0.0.20（141） |
|---|---:|---:|
| 应用 | 352,402,840 | 332,254,978 |
| DMG | 161,137,695 | 152,197,673 |
| 更新 ZIP | 146,012,671 | 138,173,464 |

候选源码为 `8d70b9f5cd4596e24b132b10025a7959ce36a592`。本机全量测试通过 2,230 项，跳过 9 项。签名包另验[全新安装](https://github.com/haohongfei2001-png/nearpane/actions/runs/51212370849)、[立即更新](https://github.com/haohongfei2001-png/nearpane/actions/runs/51212390391)、[退出时更新](https://github.com/haohongfei2001-png/nearpane/actions/runs/51212382069)和[取消与失败重试](https://github.com/haohongfei2001-png/nearpane/actions/runs/51212577468)。链接只定位验收任务，须读取其实际结果。

## 面向公开使用的 20 项核对

下表的 Swift 文件名对应仓库 Sources 下的同名实现，脚本位于 scripts 或 scripts/acceptance。

| 项目 | 源码证据及本轮处理 | 限制或待验 |
|---|---|---|
| 崩溃监测 | 新增 LaunchRecovery.swift 和 LaunchDiagnostics.swift。本地记录异常结束，可主动选择 Nearpane 的 .ips，预览脱敏摘要 | 中断可能来自断电或强退。没有自动上传和全体用户的无崩溃率 |
| 启动救援 | 新增 LaunchJournal。相同构建连续两次在启动期中断进入救援面板。正常启动时可查看诊断摘要 | 打开配置和检查数据库早于此阶段。损坏配置导致的早期异常另查 |
| 备份和恢复 | NotebookPersistence.swift 已有日志与恢复副本。新增 NearpaneDataPanel.swift、PersonalArchive.swift、NotebookRecoveryText.swift。截图索引做在线快照，备份带文件摘要，取回到新目录，可选文字历史 | 未做直接覆盖导入、跨机自动合并或账号迁移。用户自行保管明文备份 |
| 资料兼容 | ProfileGeneration.swift、CandidateProfile.swift、OfficialModules.swift 和 NotebookPersistence.swift 保留独占写锁、迁移和模块校验。已增加旧文件取回及 140 的截图模块校验 | 尚未验证旧版读取新版资料是否安全 |
| 停推与修复 | prepare-update-appcast.py 已有签名空源，新增 check-update-transition.py 支持 hold、recover、readback 比对和三组升级回执 | 此命令不发布，停推不能撤回已下载包或关闭直接下载 |
| 分阶段更新 | 默认给新正式更新源写入 Sparkle 86400 秒分组间隔。保留立即推送选项 | 需正式签名读回和分组验收。手动检查不受分组限制 |
| 存储空间 | 按五类资料核算可备份文件，低空间提示，目标空间和中断保护，历史旧文件可定位 | 不代表整个磁盘实际占用。系统缓存、浏览状态、个人备份和模块安装包单独管理 |
| 退出与恢复 | 按 [NP-020-EXIT](../../../ISSUE_CENTER.md) 已移除普通窗口恢复对退出和升级的阻塞。暂停和退出均保留第三方窗口当前布局，保留资料保存保护 | 台前调度、多屏、休眠恢复及真实升级必须复测 |
| 首用 | 已有 NearpanePublicWelcomeShown。新增 NearpaneGettingStarted，使用同一权限页，按模块实际状态跳转 | 需要清洁用户样本验证首次成功使用，未把点开算成成功 |
| 登录启动 | MainWindowGeneralSettings.swift 使用 SMAppService 注册、取消、读取系统审核状态 | 复测系统禁止和外部恢复 |
| 安装与卸载 | 正式包已有 LSMultipleInstancesProhibited。新增 InstallationLocation.swift 与重装提示 | 移除应用默认保留资料。未增加自动抹除个人资料、钥匙串与第三方登录的工具 |
| 权限恢复 | ProductPermissions.swift、MainWindowPermissions.swift 已有按需授权和状态回读，补首用快照处理 | 需在独立系统用户下验证拒绝、撤销和重新授权 |
| 临时暂停 | 新增 DesktopPresentationPause.swift，支持两种时长、当前会话和立即恢复，暂停时保持其他窗口原位 | 定时器不得解除用户仍在使用的演示模式 |
| 演示隐私 | 隐藏宿主、内嵌面板及草稿，暂停截图目录监听。演示保留留白，单独暂停避让的行为见 NP-020-EXIT | 无法控制已共享的画面、外部应用或系统截图。按文件创建时间跳过演示期间的系统截图，仍需在真实授权目录验证 |
| 性能能耗 | 复用现有进程树和能耗计数。新增 stable-maturity/resource-budget.py，支持时间、阈值、子进程和不完整结果 | 短采样不能代表 020、72 小时、电池或低内存机表现 |
| 网络与离线 | OfficialModules.swift 已优先用内置归档，新增临时网络失败有限重试。保留签名、完整性和取消语义 | 无第二分发源、跨网络续传或国内多运营商实测 |
| 使用统计 | UsageMeter.swift、services/usage 已具备自愿参与、活跃和留存汇总。明确区分运行与实际操作 | 141 没有上线验收回执。默认不启用，不拿下载量或参与标识充当人数 |
| 主动诊断 | 复用 ProductFeedbackSettings.swift 的预览和离线草稿。新增本地可复制与导出的启动摘要 | 不自动附加崩溃原件或用户内容 |
| 语言与无障碍 | 首用帮助、安装提示支持简中与英文，保留原中文控件定位，添加辅助功能标签及窄屏回退 | 整体界面仍以中文为主。全流程 VoiceOver、大字和减少动态效果待验 |
| 商业化 | 核对 BuiltinCatalog、PublicReleasePreset、OfficialModuleStore 的稳定 ID、安装与启用边界。当前不要求账户 | 暂无交易、授权、退款或恢复购买。模块安装状态与统计标识均不作付费凭证，收费方式待产品决定 |

## 2026-12-22 · 正式 019 整合

产品提交 `5cdf05b3c22527f0cda0511f6f0ddd1c70322291` 的两个父提交为 020 的 `118b871b` 和主线 `225dd9c1`。后者的文件树与发行标签 `nearpane-v0.0.19`（`cfe150f9`）相同。另取 `ecd51056` 的[发行记录](../0.0.19/VERIFIED.md)、[模块身份](../0.0.19/published-modules-pin.json)及跟进项。官网及更新源文件未随之改动。

以下原生回归和工程包记录绑定本地提交 `bd68e0c55fb75c1d03454225f719acfee2fd22bd`。首次推送被 GitHub 邮箱保护拒绝，改用隐私邮箱后，已核实两次合并的父提交相同，Git 文件树同为 `b2e69037a8a471393b51a15209f5686326ebe801`。后续仅改手动工作流和文档，工作流通过本地 YAML、参数与 Shell 语法检查，未触发远端演练。

- 实发 ZIP 资产 919661295，146012671 字节。核对 GitHub、线上清单和 appcast，验证 ZIP 的 SHA-256 与 Ed25519 签名、解包后的可执行文件和整包目录摘要、开发者团队 ZB9D4T66QB、公证票据与 Gatekeeper。两代宿主的更新公钥一致。140 与 141 的 Riftlet 归档中 14 个资源文件逐一相同。仅允许已审核的资源模块沿用原签名，音乐模块不放宽版本限制。
- macOS 27 arm64 执行 `scripts/dev verify all --wait`，运行目录 `20261222-141537-n3fwvngo`。原生 2084 通过、0 失败、9 跳过，Chromium 策略 7 通过，调试构建与包校验通过。使用 132、133、134、136、139、140 的签名截图模块和 139、140 音乐模块，开发测试资源来自带 OfficialModules.json 的 141 工程副本。140 离线冷启、改动资源拒绝、卸载中断重启与资料保留通过。
- 首轮选择未带目录的开发资源副本导致 4 项失败，换用完整副本后通过。第二轮待办焦点 3 项失败，未修改断言，专项 11 项及最终全量通过。9 个条件项中另验离屏词典通过，语音可用性检查返回 BLOCKED（本机模型未安装）。未跑独立拖放、全屏恢复、跨应用预览和窗口几何等桌面场景及冷文件语料。旧 P5.2 迁移两套脚本缺少配套原生夹具，未计入通过。
- 更新、升级、分发脚本 63 项，统计服务 3 项，随包辅助程序 5 项通过。141 没有对应的 services/usage/verified.json，140 正式包与 141 工程包均无 NearpaneUsageChannel。没有部署或发送用户数据。
- 141 工程 ZIP 162277615 字节，SHA-256 `1e78ae4583199bff5de66bc2b695e41f4b54f42a506ba24f9dd4bc29690ca60f`，仅本地临时签名（ADHOC_ENGINEERING_ONLY，HOLD）。隔离测试中先由正式 140 宿主解析设置，再由 141 验证同一配置。两版辅助程序均执行 status、recover、status，141 重复一次。活动代、模块选项、时区及 7 个文件摘要保持一致。笔记、待办、截图、旧文件与歌词使用占位内容，仅验证字节保留，未验证界面重开这些内容。

**待签名成品验证**　141 工程包被正式升级预检按预期拒绝。待另行授权并取得同一份签名、公证成品后，在独立环境验收干净安装、立即升级、退出时升级、取消和 HTTP 503 恢复，并检查真实内容与窗口。准备和执行私有演练都指定 `--baseline-build 140`，手动工作流选择 `upgrade_baseline_build=140`。136 仍为兼容默认值，139 可选。三个模式的回执须与同一成品匹配。未运行线上签发或演练。
