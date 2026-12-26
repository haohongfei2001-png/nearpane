# Nearpane 当前问题中心

**职责：** 本文件是唯一的当前状态、优先级和下一步工作入口；不再重复存放长篇巡检日志。
**当前正式版**　[0.0.18（139）](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.18) 于 2026-12-21 发布。见[分项验收和已知边界](docs/release/0.0.18/VERIFIED.md)。

## 0.0.19（140）开发中

[精修界面的原生实现](design/NEARPANE-VISUAL-AUTHORITY.md) 已进入开发分支。右键点按 dot 可打开仅在本次运行内保留的本地截图草稿，普通点按仍进入原来的 dot。草稿不会上传或代发。设置、按钮操作和未完成的焦点验证见[分项记录](docs/release/0.0.19/DEVELOPMENT.md#visual-019-gui)。macOS 26 的宽度、强调色读回已修复，设置 139 项、模块生命周期 81 项均通过。

**已修复 · 顶部和底部停靠时末键被截断**　四个按钮最小化后按 248 pt 完整排列，恢复时保留原先设置。只留 dot 时也有可用按钮。[四边和受限窗口复核](docs/release/0.0.19/DEVELOPMENT.md#rail-019-final)通过。

**已修复 · 收起记事本后点击相机穿透**　5608cfc8 在透明面板的圆角按键内保留 1.2% 不透明度的底色。系统命中检查与[云端原位点击、取景、取消和全屏回归](https://github.com/haohongfei2001-png/nearpane/actions/runs/50936181223)通过。详见[开发核验](docs/release/0.0.19/DEVELOPMENT.md#input-019)。

本轮聚焦[同宽按键、整板截图、播放时自动出现的音乐板](design/ADAPTIVE-WORKBENCH-013.md)。保留待办，文件板和文件仓库退出正式构建，旧资料不删除。语音尚未接入。开发分支未替换日常安装，未改变正式下载及更新源。

可在「通用」的「按钮板」分组开启 dot。桌面端优先，桌面端不可用时只打开内嵌网页。桌面菜单栏定位及离线弹窗回传通过。已修复刷新意外关闭登录弹窗的问题，离线跨进程持久化测试通过。WebKit 的 Apple 登录仍受阻。Chromium 开发包已通过 Apple 登录及应用完全退出重开后回到原 dot 的实机测试。新版单窗口面板已验证原登录状态、输入和收起。独立首次登录测试中 Apple 首屏显示正常，官网仍显示暂不可用的通行密钥按钮。在隔离环境复现并修正了通行密钥请求长时间不返回、跳转空白页及首屏早于图片显示。官方通行密钥入口仍可能出现。当前内嵌组件缺少网站关联授权和浏览器专用权限，不能使用现有系统通行密钥。隔离试验确认仅打开平台开关会产生可用性误判。新版完整认证、网站缺图与确认步骤、整机重启仍待实证。0.0.19 常规开发构建和 Stable 打包均要求内置 Chromium，缺失组件、开关或源码不一致时停止打包。多屏和全屏切换待验证。见[开发核验](docs/release/0.0.19/DEVELOPMENT.md)。

最小化与全屏的按钮板均可从留白拖动并按屏记住位置。副屏验证覆盖原生全屏出现、避开独立应用按钮、拖动、回到普通位置。历史 121 个编号的来源和判断见[历史问题对照](docs/release/0.0.19/HISTORY-REVIEW.md)，本轮实测及未通过条件见[开发核验](docs/release/0.0.19/DEVELOPMENT.md)。

7f02510b 的[系统拼音与查找焦点复核](https://github.com/haohongfei2001-png/nearpane/actions/runs/50946654355)通过，原机窗口切换时的查找焦点风险按 P0 继续跟踪。台前调度开关两种状态均通过单屏总览返回后普通退出。继续检查退出升级、双屏窗口恢复、真实草稿附加、混合缩放截图、播放中切换与中文歌词覆盖。台前调度开启时单屏专项未观察到目标最小化，无 Nearpane 的对照也出现同样结果。

## 0.0.18（139）正式版

整合 136 正式主线、137 和 138 的成果。记事本实测拖动后保持高度。窗口和区域截图完成本机成图，系统截图保存及拖放、模块重装保留历史、文件复制恢复、待办、Apple Music 切歌及歌词完成对应回归。继续跟踪 NP-AVOIDANCE-CROSS-DISPLAY-001 关联现象，开启台前调度时从应用窗口总览返回，第二个测试窗口的实际位置和宽度出现变化。保留此前未覆盖场景的记录。

[清理前逐项记录与原关闭条件](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L214-L242) · [0.0.14 至 0.0.17 开发记录](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L10-L213) · [历史巡检明细](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/ISSUE_CENTER.md#L252-L540)

## 1. 当前未关闭的 Stable 问题

同一编号仅列一次。历史风险待复测与 139 已观察到的异常分别说明。保留原优先级，不把旧版的复现记录视为新版结论。

| 优先级 | 问题编号 | 当前判断 | 下一步关闭条件 |
|---|---|---|---|
| P0 | **NP-010-QUIT-UPDATE-BLOCK-001** | [#82](https://github.com/haohongfei2001-png/nearpane/issues/82) 的 140 工程包已通过全屏返回后重试、关闭目标、单屏两次总览后正常退出，d0ae59cd 中断重开后稳定位置首次退出通过，台前调度关闭时最小化退出通过，开启时未观察到目标进入最小化 | 验证退出升级、安装失败或取消、异常恢复和资料保留。 |
| P0 | **NP-NOTE-SEARCH-FOCUS-001** | 一次原生面板复测在打开查找后仍将输入送往正文。另实证旧视图覆盖新输入。46b83047 防止重复交接与覆盖，隔离面板 50 轮 300 次输入及正文落盘通过 | 7f02510b 云端两条路径首击后共 10 次焦点读回正确，重开正文一致。ae19b8d0 原机 10 项窗口焦点、组合态与首键测试通过。仍需真实输入法跨应用失焦和回切复测。 |
| P1 | **NP-AVOIDANCE-CROSS-DISPLAY-001** | 140 已过滤台前调度缩略图及自身写入的短暂画面延迟。双屏普通退出恢复通过。总览返回后仍未精确复原，对外只读的测试窗口也从横坐标 70、宽度 1672 变成 246、1428 | 继续核对台前调度开关、无宿主、混合缩放及拔插。区分系统重排与用户调整。 |
| P1 | **NP-SCREENSHOT-NATIVE-EXPERIENCE-001** | 140 单屏七次成图与系统一致。ea182871 修正开始及清空选区的亮度跳变。120/155 Hz 外部遮罩采样稳定，双 2× 屏双向跨屏 8/8 通过 | 真鼠标连续拖动、帧间停顿、全屏和混合缩放跨屏取景。 |
| P1/P2 | **NP-011-LYRICS-TITLE-001、NP-011-LYRICS-VERSION-001、NP-011-LYRICS-CACHE-READ-001、NP-011-LYRICS-INDEX-LIMIT-001、NP-LYRICS-PERSISTENCE-001、NP-011-LYRICS-TIMING-001、NP-011-LYRICS-OFFLINE-MENU-001** | [#83](https://github.com/haohongfei2001-png/nearpane/issues/83) 及 NP-015-LYRICS-COVERAGE-001。140 两次离线读回 9 份自动缓存，简体呈现保留时间轴，旧错版绑定被拦截。侧栏状态测试通过，云端真实音乐测试停在系统授权弹窗。自动匹配率未测定 | 真实中英文曲库分组统计匹配、错版、简体优先、缓存、断网和时间轴。 |
| P1 | **NP-014-EDGE-CLEARANCE-AND-ANCHOR-001** | 四边拖动、顶底边及副屏恢复通过。140 修正外沿起拖、20 点按钮漏检及多处障碍导致的往返。双屏四侧原生按钮识别 16/16 | 台前调度单屏 16 张静帧最小间距 71 像素。复查四边切换、顶部贴合及缩略图动态变化时的实际间距。 |
| P1 | **NP-TRAY-DRAG-CRASH-001** | 140 已修复隐藏后迟到的拖放。独立接收应用多图拖放、按住时刷新及 71 项内存检测通过，未定位旧版堆损坏原因 | 覆盖持有原件、列表刷新、取消和拒收并保留崩溃诊断。 |
| P1 | **NP-010-NOTE-BODY-VISIBILITY-001** | 140 云端主窗口切换后 0、1、2、4 秒的中文正文均可见，采样间隙仍可能漏检 | 检查窗口层级、焦点和可见正文的同步记录。 |
| P1 | **NP-MODULE-REMOVE-001** | 140 在隔离目录实测 139 签名截图与音乐模块中断卸载、清理失败、离线重开及重试，未误启。132 的两份模块卸载重装保留测试资料通过 | 验证正式宿主关闭、重装后真实归档的连续读取。 |
| P1 | **NP-011-OFFLINE-MODULE-001** | 140 已验证 132、133、134、136、139 截图模块离线兼容及改动资源拒绝。另在独立工程包验证 132 的两份签名模块卸载、重装及保留资料 | 升级后断网冷启，检查模块恢复、提示与资料。 |
| P1 | **NP-WAREHOUSE-SCREENSHOT-001** | 有滚动定位回归测试 | 签名实包复查连拍、详情返回、手动滚动后新图到达。 |
| P2 | **NP-013-AX-GRANT-OCCLUSION-001** | 旧包可遮挡授权页面，局部路径已修复 | 验证权限拒绝、重新授权及侧栏恢复。 |

另保留 NP-016-STARTUP-RESPONSIVENESS-001 的启动响应复测，旧版系统诊断尚未归因。

### 140 已退出的旧版功能

**NP-FILE-IMPORT-001、NP-FILE-AUTO-IMPORT-001、NP-011-FILE-RESTORE-IDENTITY-001、NP-011-FILE-DROP-IDENTITY-001、NP-011-FILE-STALE-URL-001、NP-011-FILE-VERSION-LABEL-001** 随文件板和文件仓库退出 140 及后续正式构建。139 的历史记录保留。仍须保证旧资料不被删除、截图历史可用、正式包不随附文件板服务。

## 2. Beta R4 独立待办

Beta R4 继续独立于 Stable 开发和发行，不得把其问题混入 Stable 发布阻断，也不得因 Stable 合并而关闭。

| 优先级 | 问题编号 | 当前状态 | 下一步 |
|---|---|---|---|
| P1（Beta） | **NP-WINDOW-PREVIEW-STREAM-001** | [c9d4ab20 两轮](https://github.com/haohongfei2001-png/nearpane/actions/runs/51898884591/job/160463189424) 第 2 场浅色转深色均有原窗仍显示浅色。失败的两个流最后一次采样早于外观切换，已签收分别为 32/32 和 29/29。旧实现持有采集池原缓冲区，空损坏区域可掩盖字节变化。改为仅在采集队列复制变化帧的有效像素，基线和界面不再留用系统表面，[6f290927](https://github.com/haohongfei2001-png/nearpane/actions/runs/51903864529/job/160473348820) 两轮浅深切换通过，第 7 场各有 7/8 张，最后一扇已有 176 / 168 个原生输出而未发布。四边滚动均未通过，两侧出现 8 路捕获尚在、分组渲染数却变为 0。c9d4ab20 独立滚动底边通过，另三边及拥挤场景滚动中出现原视图归零或脱离，0 组归还通过。 | 保留八个真实窗口，逐窗核对实时帧、身份、尺寸、启动失败、首帧超时及后续变化。保留滚动现场的同一显示快照、分组、面板和原生读取状态，不重建滚动区域以绕过失败。首次签名随原流构造移到后台，绑定两侧复核原进程映像。首帧让可选历史记录等待，已保存的同一图像及分组不重新入库。验收未收齐时只检查本地回执，仍要求在 12 秒内三次完整复核。 |
| P1（Beta） | **NP-R4-LYRIC-VIEWPORT-001** | [1e274216 双轮](https://github.com/haohongfei2001-png/nearpane/actions/runs/51890263704/job/160429794053) 八组下 192 pt 音乐板两次都确认播放和进度控件。第 31 场横向最低高度连续失败，实测 224×160 pt，验收仍期望 192 pt 内容，和正式自适应布局最小阅读高度 160 pt 冲突。另一项四边压力测试在 macOS 26.7.3 / 25G342 无法读取仅支持 Darwin 26 的空间目录，未开始操作。 | 按原生音乐板标识和实际宽高核对最小场景，保留两个方向的滚轮事件和控件完整可见检查，禁止滑出控件。[f3ec2c57](https://github.com/haohongfei2001-png/nearpane/actions/runs/51893638138/job/160440628352) 在 macOS 27 的双轮第 28 场，原生流已收到画面，八组仍有首帧未显示，第 31 场未运行。仅对同一有效流、相同窗口实物和寿命、相同尺寸、逐行一致的重叠帧复用已有图像，仍检查当前权限和归属，保留变化帧与原时间戳。验收等待首帧时减少同步重绘，仍须在原 12 秒内三次完整核实。四边驱动请求已退役文件板而退出。双板版用原生空间分组、八组滚动和 0→3→8→0 回收检查，旧文件板检查只适用旧配置。原生待复验。 |
| P1（Beta） | **NP-R4-RESTART-001** | [02e46dbb](https://github.com/haohongfei2001-png/nearpane/actions/runs/51052918379) 曾全程通过。[954f521d](https://github.com/haohongfei2001-png/nearpane/actions/runs/51060660718/attempts/1) 的 217 已定位到 open-order-timeout。自有探测窗 293.260 ms 配置完，末次焦点检查后达到 311.311 ms，尚未 orderFront。[51da2c6e](https://github.com/haohongfei2001-png/nearpane/actions/runs/51074968232/attempts/4) 的 225 出现在关闭后，后续回收归零，原日志不能区分具体子步骤。 | [1e274216](https://github.com/haohongfei2001-png/nearpane/commit/1e274216c38123c21507e97b587d1c1f360f7ef5) 仅允许 300 ms 内配置完成的探测窗在总计 600 ms 内完成最后核对、单次显示及读回。清理沿用同一 650 ms 截止时间，外部窗口不延时。Mac 回放 217 时间戳、延迟 200 ms 的空间消失和不确认用例通过，不能倒推 225 必属同因。[原生复验](https://github.com/haohongfei2001-png/nearpane/actions/runs/51890263704) 的重启、崩溃归还通过。[f3ec2c57](https://github.com/haohongfei2001-png/nearpane/actions/runs/51893638138/job/160440628820) 产品流程和混切通过，独立引擎第二次读取可见原窗在 310 ms 报 230，操作写入 0 次，清理通过。已复现。仅对完全相同的原窗绑定、未接管且无隐藏空间的瞬时 AX 无响应，允许在原 650 ms 预算内重做一次完整双读，核对权限及空间范围，禁止重新绑定和重发窗口操作。 |
| P1（Beta） | **NP-R4-ORDER-001** | [d557fcd1](https://github.com/haohongfei2001-png/nearpane/actions/runs/51042927734/attempts/1) 拆组后位置、可见性与焦点吻合，目录读取进程在第 213 次请求校验时退出，触发接管和二次选择，原操作无法确认。 | 预览让行已预留的管理请求，迟到和重复请求在进程通信前拦截。[02e46dbb 复验](https://github.com/haohongfei2001-png/nearpane/actions/runs/51052918379)原生产品链通过，12 月 26 日新增复现。A→B 时若结束 A 的活动、回报 A 结果或准备 B 的回调同步提交 C，旧版三种情况均未保证 C 生效。先将 B 入队，再触发相关回调，保持管理操作、恢复责任和最新选择的顺序。[20331439 复验](https://github.com/haohongfei2001-png/nearpane/actions/runs/51099731302/attempts/2) 在 holdCombinedForSplit 失败。隐藏的双向归属 1.598 ms 确认，首次 AX 窗口列表读取耗时 282.812 ms 后返回 -25204，整次读回在 367 ms 报 214，退出归还已确认。仅当首次隐藏读在 120 ms 内发起且因 AX 超时错过短复核期，才允许在原 650 ms 内双读同一对象；再次失败即停止，保留归还责任。[1e274216 混切](https://github.com/haohongfei2001-png/nearpane/actions/runs/51890263704/job/160429794503) 合组请求已接受，旧目录在 6.27 ms 后触发冻结，预览尚未开始排空。旧代码实测迟到的不完整目录覆盖管理证据并触发显示回调。隐藏组编辑从受理起撤销旧观察的发布权，编辑期间独立读取归还后的原窗口，原有权限、输入、归属和完整目录复核继续生效。新观察在实际作业结束后恢复。 |
| P1（Beta） | **NP-R4-SWITCH-001** | [c0415761](https://github.com/haohongfei2001-png/nearpane/actions/runs/51031057199/attempts/2) 全流程 22 次和混合 15 次，目标组可用中位 828/816 ms，P95 2101/2260 ms，未达目标。云端物理轮询只给出上界，不能当作画面呈帧。[3febd8db](https://github.com/haohongfei2001-png/nearpane/actions/runs/51892469774/job/160436864770) 和 [f3ec2c57](https://github.com/haohongfei2001-png/nearpane/actions/runs/51893638138/job/160440628820) 产品流程各 24+15 次，普通热切换整组确认中位 1117/950 ms，混合 1044/885 ms，常规首次 7212/6234 ms。仍未达标，保留独立引擎和目标环境复验。 | [02e46dbb](https://github.com/haohongfei2001-png/nearpane/actions/runs/51052918379) 和 [51da2c6e](https://github.com/haohongfei2001-png/nearpane/actions/runs/51074968232/attempts/4) 各完成 24+15 次，整组确认中位分别为 787/651 和 1216/883 ms，后者常规首次 7731 ms，跨机器和场景波动大，不能视作稳定提速。12 月 26 日在旧全流程的九次热切换中观察到七次局部目录不完整后回退。同进程首次绑定共用一次窗口清单，局部目录对缺失的已绑定编号补入同次精确查询，保留缺失、换主和新增窗口时的完整回退。读前进程身份核对移到各窗口读取任务，读后仍独立复核。每张已受理票据由一个任务读至终态。[1e274216](https://github.com/haohongfei2001-png/nearpane/actions/runs/51890263704/job/160429794503) 常规 9 次热切换的首次可见变化、准确焦点和整组确认中位分别 253、392、819 ms，冷开 4477 ms。[70e4bba9](https://github.com/haohongfei2001-png/nearpane/actions/runs/51891462379) 混合 15 次通过，整组中位 981 ms，首帧仅有 2 次样本。三次连选最终落在第三次，末次输入到整组确认 2503 ms，退出归还通过。[c9d4ab20](https://github.com/haohongfei2001-png/nearpane/actions/runs/51898884591/job/160463189924) 实际操作 24+15 和 13 个进程清理通过，普通热切换整组确认中位 1146 ms，混切 886 ms，冷开 3691 ms。[重叠三选](https://github.com/haohongfei2001-png/nearpane/actions/runs/51900827320) 末次到焦点 965 ms，到整组 1867 ms。[6f290927](https://github.com/haohongfei2001-png/nearpane/actions/runs/51903864529/job/160473349004) 冷开约 6357 ms 完成调度，首次布局回读已核对焦点、可见性和归属，读完到收到相隔 1692 ms，未在原 8 秒确认双读。保留失败及清理通过记录。 |

## 3. 已验证范围与明确边界

**NP-011-AVOIDANCE-JOURNAL-001**　140 在隔离目录验证超限日志、保留未知所有者、四阶段中断及重开恢复。两扇真实自建窗口在测试进程中断后，权限或日志写入受阻仍保留记录，恢复条件后退出成功。持续移动时继续保留记录。总览重排和退出升级单独跟踪。

**NP-010-LIBRARY-AVAILABILITY-001**　140 设置窗口实测全关、无清单安装失败、部分恢复、记事本恢复、再次停用。空仓库可进入模块管理，未安装截图时无截图仓库入口。

**NP-013-MODULE-RECOVERY-SWITCH-001**　140 配合 132 签名截图模块，恢复弹窗实际出现，安装后自行消失，首次操作切到记事本，之后开关截图时配置一致。另有本机原生鼠标事件单击通过。原文件板与音乐按钮组合已退出，正式签名整包、全屏与四边实点未覆盖。

**NP-011-FEEDBACK-PREVIEW-001** 的小窗口回归通过。140 在 360、600 点宽的原生表单上分别从底部预览短文和 120 行内容，首行与确认按钮可见，返回编辑后焦点和草稿保留，未发出请求。

正式版以 [139 分项实测](docs/release/0.0.18/VERIFIED.md) 为准。窗口恢复测试中清理成功只代表退出清理动作完成。该轮普通窗口几何检查失败，退出后的几何恢复未验完。分环境的权限测试不能代替同一次拒绝、重新授权和恢复。

**NP-NOTE-SEARCH-FOCUS-001**（关联 NP-NOTE-IME-COMPOSITION-001）在 140 临时签名工程包 163f456b、macOS 26.7.3 arm64 上完成[系统简体拼音验证](https://github.com/haohongfei2001-png/nearpane/actions/runs/50753677040/artifacts/17417262420)。查找首键、重开与已有查询单击焦点通过，正文组词结果与 TextEdit 对照一致，退出再启动保留全文。此系统拼音范围通过。重开查找后的辅助功能读数已另列复查，保留第三方输入法、跨窗组合态撤销及数字选词的边界。

## 4. 其他明确的状态边界

- **NP-010-NOTE-UNDO-001**　第 36 批按撤销时拼音尚未上屏。[后续已提交输入对照](https://github.com/haohongfei2001-png/nearpane/actions/runs/48832817004/artifacts/16549192293)在 macOS 26.7.2 arm64、132 工程包 `1dc6528` 打开查找，仓库→侧栏→仓库三次撤销和重做均还原预期全文，双面 15 次读回一致，重开后 1,892 字符相同。拼音组合中跨窗切换仍需独立观察。第 70 批在正式签名/公证 Stable 0.0.13（133，源码 `405fd899283e47745b845076f3f5529ff9565a0b`，公开 ZIP SHA-256 `6ef1d07ac8f8dcbb2eea01c78b57ca2f07ed328d151c51b801366abbadf1a346`，macOS 26.7.3 arm64）补得[跨仓库/侧栏撤销分组证据](https://github.com/haohongfei2001-png/nearpane/actions/runs/49076617422/artifacts/16661275923)：用程序化 CGEvent 鼠标经系统命中与候选 PID 验证后分别聚焦侧栏 `quick-notes-editor` 与仓库 `notebook-editor-document` 并实际输入两段令牌后，从侧栏撤销使双面同时回到第一段、重做使双面同时恢复第二段；另在仓库双面同步、侧栏双面同步、仅仓库单面三种输入路径中均只需一次撤销便恢复各自基线。由此把“共享撤销历史、跨表面撤销/重做与单次输入分组”在正式包上的状态提升为已确认；输入法组合态进行中切换窗口仍为待验证边界，不据此整体关闭本项。
- **NP-STAGE-MANAGER-AVOIDANCE-001：** 同侧系统缩略图实际点击与应用切换已有 10/10 证据；132 本轮台前调度开关未开启，不重开已验证范围，也不扩大为所有副屏和锚点均已覆盖。
- **NP-FEEDBACK-001：** 所有者已明确暂缓全面迁移；现有离线协议检查不等于真实网络投递与接收端端到端通过。没有真实用户反馈记录被发送。
- **R4 同步 0.0.19 的焦点观察**　12 月 22 日 Mac 全量回归中，普通及全屏工具面板各有一次新增待办已创建、键盘焦点未到新记录（TaskAdditionFocusTests.swift:482）。两轮定向复验与整套复验通过。保留这次间歇性失败，未据此认定丢失输入或已解决。
- **第 36 批的待办新增观察：** 一次清空查询后点击新增，1.204 秒内未读到新 UUID；相邻轮次成功，但该轮缺少当时焦点和画面证据。作为待验证观察保留，不先创建新缺陷，也不推断数据丢失。

## 5. 当前候选、发行和巡检基线

开发基线为 0.0.19（140），本机及云端已分项核验工程提交 d1fcc7f0，见[本轮实测](docs/release/0.0.19/DEVELOPMENT.md#native-019-d1)及[前轮云端原生复测](https://github.com/haohongfei2001-png/nearpane/actions/runs/50750038996)。主线发行包为 0.0.18（139），产品提交 `24bb441600b13345165098d745dd059327728ec6`。历史巡检仅用于原版本回溯。Beta R4 保持独立。

## 6. 维护规则

1. 本文件只维护当前状态、优先级、下一步和验收剩余项；完整复现过程与原始证据进入 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。
2. 问题 ID 永久稳定。相同根因补证沿用原 ID；不同根因不得为了减少编号而合并。
3. 「已验证」必须写明版本、commit、构建身份（签名/公证/ad-hoc）、macOS、真实操作、结果和证据链接；只关闭被证据覆盖的范围。
4. 未复现不等于已修复；源码测试通过不等于真实签名产品验收；一次候选通过不等于正式发行。
5. 关闭问题时，从第 1 节移至第 3 节或历史归档索引，保留 ID 和证据，不删除原始记录。
6. 明确暂缓的事项标为「暂缓」，不伪装成已关闭；Beta R4 不进入 Stable 发布阻断。
7. 当前巡检批次、版本和候选身份变化时，先更新本节基线，再继续追加证据。

## 7. 历史证据与旧链接兼容

原始完整记录见 [ISSUE_HISTORY.md](ISSUE_HISTORY.md)。下列锚点只用于兼容旧的 ISSUE_CENTER.md#... 链接，不代表对应问题仍未解决；点击后应以本文件第 1–6 节的当前状态为准。

### 问题编号锚点

<a id="np-010-archive-selection-input-001"></a>
- [NP-010-ARCHIVE-SELECTION-INPUT-001](ISSUE_HISTORY.md#np-010-archive-selection-input-001)

<a id="np-010-auto-presentation-001"></a>
- [NP-010-AUTO-PRESENTATION-001](ISSUE_HISTORY.md#np-010-auto-presentation-001)

<a id="np-010-capture-entry-001"></a>
- [NP-010-CAPTURE-ENTRY-001](ISSUE_HISTORY.md#np-010-capture-entry-001)

<a id="np-010-domain-entry-001"></a>
- [NP-010-DOMAIN-ENTRY-001](ISSUE_HISTORY.md#np-010-domain-entry-001)

<a id="np-010-file-inspection-001"></a>
- [NP-010-FILE-INSPECTION-001](ISSUE_HISTORY.md#np-010-file-inspection-001)

<a id="np-010-library-availability-001"></a>
- [NP-010-LIBRARY-AVAILABILITY-001](ISSUE_HISTORY.md#np-010-library-availability-001)

<a id="np-010-library-context-001"></a>
- [NP-010-LIBRARY-CONTEXT-001](ISSUE_HISTORY.md#np-010-library-context-001)

<a id="np-010-main-window-ia-001"></a>
- [NP-010-MAIN-WINDOW-IA-001](ISSUE_HISTORY.md#np-010-main-window-ia-001)

<a id="np-010-note-body-visibility-001"></a>
- [NP-010-NOTE-BODY-VISIBILITY-001](ISSUE_HISTORY.md#np-010-note-body-visibility-001)

<a id="np-010-note-export-001"></a>
- [NP-010-NOTE-EXPORT-001](ISSUE_HISTORY.md#np-010-note-export-001)

<a id="np-010-note-undo-001"></a>
- [NP-010-NOTE-UNDO-001](ISSUE_HISTORY.md#np-010-note-undo-001)

<a id="np-010-quit-update-block-001"></a>
- [NP-010-QUIT-UPDATE-BLOCK-001](ISSUE_HISTORY.md#np-010-quit-update-block-001)

<a id="np-010-task-presentation-001"></a>
- [NP-010-TASK-PRESENTATION-001](ISSUE_HISTORY.md#np-010-task-presentation-001)

<a id="np-010-task-recovery-001"></a>
- [NP-010-TASK-RECOVERY-001](ISSUE_HISTORY.md#np-010-task-recovery-001)

<a id="np-010-tray-feedback-001"></a>
- [NP-010-TRAY-FEEDBACK-001](ISSUE_HISTORY.md#np-010-tray-feedback-001)

<a id="np-010-tray-hit-001"></a>
- [NP-010-TRAY-HIT-001](ISSUE_HISTORY.md#np-010-tray-hit-001)

<a id="np-011-archive-copy-order-001"></a>
- [NP-011-ARCHIVE-COPY-ORDER-001](ISSUE_HISTORY.md#np-011-archive-copy-order-001)

<a id="np-011-archive-delete-ux-001"></a>
- [NP-011-ARCHIVE-DELETE-UX-001](ISSUE_HISTORY.md#np-011-archive-delete-ux-001)

<a id="np-011-archive-drag-reads-001"></a>
- [NP-011-ARCHIVE-DRAG-READS-001](ISSUE_HISTORY.md#np-011-archive-drag-reads-001)

<a id="np-011-archive-query-target-001"></a>
- [NP-011-ARCHIVE-QUERY-TARGET-001](ISSUE_HISTORY.md#np-011-archive-query-target-001)

<a id="np-011-avoidance-journal-001"></a>
- [NP-011-AVOIDANCE-JOURNAL-001](ISSUE_HISTORY.md#np-011-avoidance-journal-001)

<a id="np-011-feedback-entry-001"></a>
- [NP-011-FEEDBACK-ENTRY-001](ISSUE_HISTORY.md#np-011-feedback-entry-001)

<a id="np-011-feedback-preview-001"></a>
- [NP-011-FEEDBACK-PREVIEW-001](ISSUE_HISTORY.md#np-011-feedback-preview-001)

<a id="np-011-file-drop-identity-001"></a>
- [NP-011-FILE-DROP-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-drop-identity-001)

<a id="np-011-file-restore-identity-001"></a>
- [NP-011-FILE-RESTORE-IDENTITY-001](ISSUE_HISTORY.md#np-011-file-restore-identity-001)

<a id="np-011-file-stale-url-001"></a>
- [NP-011-FILE-STALE-URL-001](ISSUE_HISTORY.md#np-011-file-stale-url-001)

<a id="np-011-file-version-label-001"></a>
- [NP-011-FILE-VERSION-LABEL-001](ISSUE_HISTORY.md#np-011-file-version-label-001)

<a id="np-011-horizontal-anchor-001"></a>
- [NP-011-HORIZONTAL-ANCHOR-001](ISSUE_HISTORY.md#np-011-horizontal-anchor-001)

<a id="np-011-lyrics-cache-read-001"></a>
- [NP-011-LYRICS-CACHE-READ-001](ISSUE_HISTORY.md#np-011-lyrics-cache-read-001)

<a id="np-011-lyrics-index-limit-001"></a>
- [NP-011-LYRICS-INDEX-LIMIT-001](ISSUE_HISTORY.md#np-011-lyrics-index-limit-001)

<a id="np-011-lyrics-offline-menu-001"></a>
- [NP-011-LYRICS-OFFLINE-MENU-001](ISSUE_HISTORY.md#np-011-lyrics-offline-menu-001)

<a id="np-011-lyrics-range-001"></a>
- [NP-011-LYRICS-RANGE-001](ISSUE_HISTORY.md#np-011-lyrics-range-001)

<a id="np-011-lyrics-timing-001"></a>
- [NP-011-LYRICS-TIMING-001](ISSUE_HISTORY.md#np-011-lyrics-timing-001)

<a id="np-011-lyrics-title-001"></a>
- [NP-011-LYRICS-TITLE-001](ISSUE_HISTORY.md#np-011-lyrics-title-001)

<a id="np-011-lyrics-version-001"></a>
- [NP-011-LYRICS-VERSION-001](ISSUE_HISTORY.md#np-011-lyrics-version-001)

<a id="np-011-module-enable-save-001"></a>
- [NP-011-MODULE-ENABLE-SAVE-001](ISSUE_HISTORY.md#np-011-module-enable-save-001)

<a id="np-011-note-date-undo-001"></a>
- [NP-011-NOTE-DATE-UNDO-001](ISSUE_HISTORY.md#np-011-note-date-undo-001)

<a id="np-011-note-first-click-001"></a>
- [NP-011-NOTE-FIRST-CLICK-001](ISSUE_HISTORY.md#np-011-note-first-click-001)

<a id="np-011-note-search-index-001"></a>
- [NP-011-NOTE-SEARCH-INDEX-001](ISSUE_HISTORY.md#np-011-note-search-index-001)

<a id="np-011-note-selection-drift-001"></a>
- [NP-011-NOTE-SELECTION-DRIFT-001](ISSUE_HISTORY.md#np-011-note-selection-drift-001)

<a id="np-011-note-task-search-001"></a>
- [NP-011-NOTE-TASK-SEARCH-001](ISSUE_HISTORY.md#np-011-note-task-search-001)

<a id="np-011-offline-module-001"></a>
- [NP-011-OFFLINE-MODULE-001](ISSUE_HISTORY.md#np-011-offline-module-001)

<a id="np-011-selection-transfer-001"></a>
- [NP-011-SELECTION-TRANSFER-001](ISSUE_HISTORY.md#np-011-selection-transfer-001)

<a id="np-011-task-empty-draft-001"></a>
- [NP-011-TASK-EMPTY-DRAFT-001](ISSUE_HISTORY.md#np-011-task-empty-draft-001)

<a id="np-011-toolbar-hit-001"></a>
- [NP-011-TOOLBAR-HIT-001](ISSUE_HISTORY.md#np-011-toolbar-hit-001)

<a id="np-011-tray-drag-original-001"></a>
- [NP-011-TRAY-DRAG-ORIGINAL-001](ISSUE_HISTORY.md#np-011-tray-drag-original-001)

<a id="np-avoidance-001"></a>
- [NP-AVOIDANCE-001](ISSUE_HISTORY.md#np-avoidance-001)

<a id="np-avoidance-cross-display-001"></a>
- [NP-AVOIDANCE-CROSS-DISPLAY-001](ISSUE_HISTORY.md#np-avoidance-cross-display-001)

<a id="np-capture-window-target-001"></a>
- [NP-CAPTURE-WINDOW-TARGET-001](ISSUE_HISTORY.md#np-capture-window-target-001)

<a id="np-dev-001"></a>
- [NP-DEV-001](ISSUE_HISTORY.md#np-dev-001)

<a id="np-dual-surface-001"></a>
- [NP-DUAL-SURFACE-001](ISSUE_HISTORY.md#np-dual-surface-001)

<a id="np-dual-surface-label-contrast-001"></a>
- [NP-DUAL-SURFACE-LABEL-CONTRAST-001](ISSUE_HISTORY.md#np-dual-surface-label-contrast-001)

<a id="np-dual-surface-overflow-state-001"></a>
- [NP-DUAL-SURFACE-OVERFLOW-STATE-001](ISSUE_HISTORY.md#np-dual-surface-overflow-state-001)

<a id="np-edit-menu-localization-001"></a>
- [NP-EDIT-MENU-LOCALIZATION-001](ISSUE_HISTORY.md#np-edit-menu-localization-001)

<a id="np-exit-update-001"></a>
- [NP-EXIT-UPDATE-001](ISSUE_HISTORY.md#np-exit-update-001)

<a id="np-feedback-001"></a>
- [NP-FEEDBACK-001](ISSUE_HISTORY.md#np-feedback-001)

<a id="np-feedback-cancel-001"></a>
- [NP-FEEDBACK-CANCEL-001](ISSUE_HISTORY.md#np-feedback-cancel-001)

<a id="np-feedback-draft-001"></a>
- [NP-FEEDBACK-DRAFT-001](ISSUE_HISTORY.md#np-feedback-draft-001)

<a id="np-feedback-quit-resume-001"></a>
- [NP-FEEDBACK-QUIT-RESUME-001](ISSUE_HISTORY.md#np-feedback-quit-resume-001)

<a id="np-file-auto-import-001"></a>
- [NP-FILE-AUTO-IMPORT-001](ISSUE_HISTORY.md#np-file-auto-import-001)

<a id="np-file-click-attach-001"></a>
- [NP-FILE-CLICK-ATTACH-001](ISSUE_HISTORY.md#np-file-click-attach-001)

<a id="np-file-display-time-001"></a>
- [NP-FILE-DISPLAY-TIME-001](ISSUE_HISTORY.md#np-file-display-time-001)

<a id="np-file-drag-001"></a>
- [NP-FILE-DRAG-001](ISSUE_HISTORY.md#np-file-drag-001)

<a id="np-file-filter-delete-001"></a>
- [NP-FILE-FILTER-DELETE-001](ISSUE_HISTORY.md#np-file-filter-delete-001)

<a id="np-file-import-001"></a>
- [NP-FILE-IMPORT-001](ISSUE_HISTORY.md#np-file-import-001)

<a id="np-file-trash-name-001"></a>
- [NP-FILE-TRASH-NAME-001](ISSUE_HISTORY.md#np-file-trash-name-001)

<a id="np-file-warehouse-001"></a>
- [NP-FILE-WAREHOUSE-001](ISSUE_HISTORY.md#np-file-warehouse-001)

<a id="np-file-warehouse-002"></a>
- [NP-FILE-WAREHOUSE-002](ISSUE_HISTORY.md#np-file-warehouse-002)

<a id="np-file-warehouse-003"></a>
- [NP-FILE-WAREHOUSE-003](ISSUE_HISTORY.md#np-file-warehouse-003)

<a id="np-login-item-guidance-001"></a>
- [NP-LOGIN-ITEM-GUIDANCE-001](ISSUE_HISTORY.md#np-login-item-guidance-001)

<a id="np-lyrics-current-line-001"></a>
- [NP-LYRICS-CURRENT-LINE-001](ISSUE_HISTORY.md#np-lyrics-current-line-001)

<a id="np-lyrics-detail-insets-001"></a>
- [NP-LYRICS-DETAIL-INSETS-001](ISSUE_HISTORY.md#np-lyrics-detail-insets-001)

<a id="np-lyrics-empty-reader-001"></a>
- [NP-LYRICS-EMPTY-READER-001](ISSUE_HISTORY.md#np-lyrics-empty-reader-001)

<a id="np-lyrics-full-window-001"></a>
- [NP-LYRICS-FULL-WINDOW-001](ISSUE_HISTORY.md#np-lyrics-full-window-001)

<a id="np-lyrics-import-001"></a>
- [NP-LYRICS-IMPORT-001](ISSUE_HISTORY.md#np-lyrics-import-001)

<a id="np-lyrics-line-seek-001"></a>
- [NP-LYRICS-LINE-SEEK-001](ISSUE_HISTORY.md#np-lyrics-line-seek-001)

<a id="np-lyrics-persistence-001"></a>
- [NP-LYRICS-PERSISTENCE-001](ISSUE_HISTORY.md#np-lyrics-persistence-001)

<a id="np-lyrics-row-hit-001"></a>
- [NP-LYRICS-ROW-HIT-001](ISSUE_HISTORY.md#np-lyrics-row-hit-001)

<a id="np-lyrics-session-lifecycle-001"></a>
- [NP-LYRICS-SESSION-LIFECYCLE-001](ISSUE_HISTORY.md#np-lyrics-session-lifecycle-001)

<a id="np-main-window-icon-001"></a>
- [NP-MAIN-WINDOW-ICON-001](ISSUE_HISTORY.md#np-main-window-icon-001)

<a id="np-main-window-zoom-001"></a>
- [NP-MAIN-WINDOW-ZOOM-001](ISSUE_HISTORY.md#np-main-window-zoom-001)

<a id="np-module-remove-001"></a>
- [NP-MODULE-REMOVE-001](ISSUE_HISTORY.md#np-module-remove-001)

<a id="np-module-repository-001"></a>
- [NP-MODULE-REPOSITORY-001](ISSUE_HISTORY.md#np-module-repository-001)

<a id="np-music-unavailable-surface-001"></a>
- [NP-MUSIC-UNAVAILABLE-SURFACE-001](ISSUE_HISTORY.md#np-music-unavailable-surface-001)

<a id="np-note-001"></a>
- [NP-NOTE-001](ISSUE_HISTORY.md#np-note-001)

<a id="np-note-cross-surface-001"></a>
- [NP-NOTE-CROSS-SURFACE-001](ISSUE_HISTORY.md#np-note-cross-surface-001)

<a id="np-note-ime-composition-001"></a>
- [NP-NOTE-IME-COMPOSITION-001](ISSUE_HISTORY.md#np-note-ime-composition-001)

<a id="np-note-journal-recovery-001"></a>
- [NP-NOTE-JOURNAL-RECOVERY-001](ISSUE_HISTORY.md#np-note-journal-recovery-001)

<a id="np-note-recovery-001"></a>
- [NP-NOTE-RECOVERY-001](ISSUE_HISTORY.md#np-note-recovery-001)

<a id="np-note-search-001"></a>
- [NP-NOTE-SEARCH-001](ISSUE_HISTORY.md#np-note-search-001)

<a id="np-note-search-focus-001"></a>
- [NP-NOTE-SEARCH-FOCUS-001](ISSUE_HISTORY.md#np-note-search-focus-001)

<a id="np-note-undo-input-001"></a>
- [NP-NOTE-UNDO-INPUT-001](ISSUE_HISTORY.md#np-note-undo-input-001)

<a id="np-permission-guidance-001"></a>
- [NP-PERMISSION-GUIDANCE-001](ISSUE_HISTORY.md#np-permission-guidance-001)

<a id="np-r4-lyric-viewport-001"></a>
- [NP-R4-LYRIC-VIEWPORT-001](ISSUE_HISTORY.md#np-r4-lyric-viewport-001)

<a id="np-screenshot-scroll-001"></a>
- [NP-SCREENSHOT-SCROLL-001](ISSUE_HISTORY.md#np-screenshot-scroll-001)

<a id="np-session-wake-readback-001"></a>
- [NP-SESSION-WAKE-READBACK-001](ISSUE_HISTORY.md#np-session-wake-readback-001)

<a id="np-settings-perf-001"></a>
- [NP-SETTINGS-PERF-001](ISSUE_HISTORY.md#np-settings-perf-001)

<a id="np-sidebar-entry-001"></a>
- [NP-SIDEBAR-ENTRY-001](ISSUE_HISTORY.md#np-sidebar-entry-001)

<a id="np-sidebar-minimize-001"></a>
- [NP-SIDEBAR-MINIMIZE-001](ISSUE_HISTORY.md#np-sidebar-minimize-001)

<a id="np-stable-background-cost-001"></a>
- [NP-STABLE-BACKGROUND-COST-001](ISSUE_HISTORY.md#np-stable-background-cost-001)

<a id="np-stage-manager-avoidance-001"></a>
- [NP-STAGE-MANAGER-AVOIDANCE-001](ISSUE_HISTORY.md#np-stage-manager-avoidance-001)

<a id="np-task-accessibility-001"></a>
- [NP-TASK-ACCESSIBILITY-001](ISSUE_HISTORY.md#np-task-accessibility-001)

<a id="np-task-add-focus-001"></a>
- [NP-TASK-ADD-FOCUS-001](ISSUE_HISTORY.md#np-task-add-focus-001)

<a id="np-task-persistence-001"></a>
- [NP-TASK-PERSISTENCE-001](ISSUE_HISTORY.md#np-task-persistence-001)

<a id="np-task-warehouse-001"></a>
- [NP-TASK-WAREHOUSE-001](ISSUE_HISTORY.md#np-task-warehouse-001)

<a id="np-tray-attach-critical-001"></a>
- [NP-TRAY-ATTACH-CRITICAL-001](ISSUE_HISTORY.md#np-tray-attach-critical-001)

<a id="np-tray-drag-crash-001"></a>
- [NP-TRAY-DRAG-CRASH-001](ISSUE_HISTORY.md#np-tray-drag-crash-001)

<a id="np-tray-drag-readiness-001"></a>
- [NP-TRAY-DRAG-READINESS-001](ISSUE_HISTORY.md#np-tray-drag-readiness-001)

<a id="np-tray-orientation-001"></a>
- [NP-TRAY-ORIENTATION-001](ISSUE_HISTORY.md#np-tray-orientation-001)

<a id="np-tray-refresh-001"></a>
- [NP-TRAY-REFRESH-001](ISSUE_HISTORY.md#np-tray-refresh-001)

<a id="np-ui-scroll-001"></a>
- [NP-UI-SCROLL-001](ISSUE_HISTORY.md#np-ui-scroll-001)

<a id="np-warehouse-screenshot-001"></a>
- [NP-WAREHOUSE-SCREENSHOT-001](ISSUE_HISTORY.md#np-warehouse-screenshot-001)

<a id="np-warehouse-screenshot-002"></a>
- [NP-WAREHOUSE-SCREENSHOT-002](ISSUE_HISTORY.md#np-warehouse-screenshot-002)

<a id="np-window-preview-stream-001"></a>
- [NP-WINDOW-PREVIEW-STREAM-001](ISSUE_HISTORY.md#np-window-preview-stream-001)

### 旧章节锚点

<a id="stable-012-progress"></a>
- [旧章节锚点 stable-012-progress](ISSUE_HISTORY.md#stable-012-progress)

<a id="stable-011-131-audit"></a>
- [旧章节锚点 stable-011-131-audit](ISSUE_HISTORY.md#stable-011-131-audit)

<a id="stable-011-131-followup"></a>
- [旧章节锚点 stable-011-131-followup](ISSUE_HISTORY.md#stable-011-131-followup)

<a id="stable-011-development"></a>
- [旧章节锚点 stable-011-development](ISSUE_HISTORY.md#stable-011-development)

<a id="stable-011-product-review"></a>
- [旧章节锚点 stable-011-product-review](ISSUE_HISTORY.md#stable-011-product-review)

<a id="stable-009-usage"></a>
- [旧章节锚点 stable-009-usage](ISSUE_HISTORY.md#stable-009-usage)

<a id="stable-010-product-review"></a>
- [旧章节锚点 stable-010-product-review](ISSUE_HISTORY.md#stable-010-product-review)

<a id="stable-latest-usage"></a>
- [旧章节锚点 stable-latest-usage](ISSUE_HISTORY.md#stable-latest-usage)
