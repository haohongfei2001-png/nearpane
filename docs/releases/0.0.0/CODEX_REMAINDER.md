# Nearpane 0.0.0：具体剩余验收与发行操作

**当前 HOLD。最近实测的是历史 build 100 / 88d623b，首次资料创建和部分真实控制通过；next、后续 -600 前读失败、未归因的进程消失及剩余业务/安装门禁未闭环。下一候选确定为 Nearpane 0.0.0 build 101 / nearpane-modules-0.0.0-101，尚无已登记 SHA、构建或公开资产。** 本文更新于 2026-11-29，只继续下面的具体剩余工作；官网展示、模块集成和既有发行工具不需重做。

## 1. 从准确的候选与证据接续

| 当前已完成 | 精确范围 |
| --- | --- |
| 源码 / 可执行文件 | 88d623b0176aa87e29d0d401d295e7b12362fe95 / SHA-256 85f3528a6124d18e9ff2fecb47d6d2c1fe3f48eecff1fc44cf9645121fbc035b；目录 /private/tmp/nearpane-public-000-20261129/source/build/public-0.0.0-100-88d623b |
| 本机源码测试 | [收据](../../verification/public-release-0.0.0/native/2026-11-29/source-tests-88d623b.json)：1,132 项 / 179 套件、40.951 秒；针对性 72 项 / 8 套件、1.316 秒。均为源码/离屏夹具范围。 |
| CI | [收据](../../verification/public-release-0.0.0/native/2026-11-29/ci-88d623b.json)：原 88d 两 run CANCELLED；仅文档变化的同产品树 5c Public SUCCESS。QuickNotes 源码测试也通过，但原生菜单检查因查旧 system 而 FAIL，已准备 defaultMode 单行修正；新 CI 未完成前不改原结论。 |
| 签名与包 | [包装](../../verification/public-release-0.0.0/native/2026-11-29/package-verification-88d623b-pre-notary.json)、[回读](../../verification/public-release-0.0.0/native/2026-11-29/native-package-readback-88d623b-pre-notary.json)：Developer ID 与嵌套组件完整性通过；未公证/无附票，Gatekeeper 实际拒绝。公证 profile 已可用，不再使用旧“凭据缺失”解释。 |
| 正常启动与真实音乐 | [Phase 4 early](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-early.json)：只含 Downloads 的新 home 自动创建 Library/AS；音乐预装启用，真实悬停、play/pause/resume、播放态物理 seek 有限定 PASS；其余失败见下文。 |
| Riftlet 当前范围 | [Phase 4 下载启用](../../verification/public-release-0.0.0/native/2026-11-29/native-riftlet-88d623b-phase4.json)：公开包正常 UI 下载后 installed/off，显式启用后连接独立库。目录选择未完成，不能记本轮截图或目录权限通过。 |
| 会话结束 | [关闭补充](../../verification/public-release-0.0.0/native/2026-11-29/native-ui-88d623b-phase4-closed-observation.json)：候选随后不再存在，未发退出/kill，原因未明；没有匹配用户 crash report 也不证明无 crash。5 个新增偏好键已恢复缺省、0 冲突/失败、原 2 键保留。 |

应用 PR 仍为 [#27](https://github.com/haohongfei2001-png/nearpane/pull/27)，保留 main 6a3a7ec、V2.2 与其他并行开发。C bridge 缓存/出生身份、ScreenCaptureKit 适配与主窗口可见区约束已提交（fd0bce0e / c2715c82），须在新包做对应真实复验。88d 已同步正式 Riftlet v1.0.11，但任务期间 09:07:38Z 新发布[正式 v1.0.12](https://github.com/haohongfei2001-png/Riftlet/releases/tag/v1.0.12)（Release 462210575），已完成实际源码、正式资产和宿主行为对照，锁定 51a54242c2bd529bf8a1e6c554ff1d6df3ee5a4f / 1.0.12（69）；见[上游收据](../../verification/public-release-0.0.0/native/2026-11-29/riftlet-1.0.12-upstream-review.json)。不要把独立 1.1.0 QA 当正式。新版本真实来源 metadata 改变下载包，工程身份因此已裁定升到 build 101 和新资源标签；源锁同步已完成，冻结新源后登记新 App、模块、DMG 哈希再验收。仅提交文档或证据不会替换 88d 的产品身份，旧 9e 公证不能授予新包资格。

## 2. 必须闭环的当前问题

### 音乐控制：按每次实际事件和回读验证

88d 的早期真实 play/pause/resume 成功仍有效：暂停两次为 144.039 秒，音乐板保留，恢复后实际进度为 146.974/178.366 秒。随后同一会话出现两个不同失败：

- 第一次 next 已 bridge_delivered，但 unconfirmed，独立 Music 仍为 Good To Go。
- 完整自有播放列表准备后，第二次 next 在 entry_missing_application(-600) 的 pre-read 被拒绝，**没有发送命令**。18:53:15（日志 +0800）的 later pause 同样未发。
- 单独 AppleScript next 后 Music 到 Go 仅为外部诊断，不能算 Host next。Host previous 只把 Go 回到 2.617 秒，尚未证明上一首换曲。
- 物理 slider 点击随后为 playing 115.816/143.712 秒，仅证明播放态 seek。原文件名中的 paused 错误；暂停拖动及保持暂停仍未测。

C bridge 新修正复用已按 bundle 和 kernel birth 验证的连接，防止 AppKit 一次缺失查询抹掉有效缓存；PID 复用、未知出生时间、错误播放器仍拒绝。独立子进程测试覆盖真实 C 实现，但**不证明 next 的实际业务已经修复**。新候选须用正常音乐板控件，在完整自有播放列表 4664（Good To Go → Go、均 enabled、shuffle/repeat 关闭）上复测暂停/恢复、next、previous 的实际曲目身份、播放态与暂停态 seek、重连及长短间隔后的连续控制。

每次保存：候选身份、原生动作、发送/未发送与确认阶段、独立 Music 的状态/曲目/进度。不要自动重发切歌，不因 AX press 或 bridge delivered 就宣布成功。已有 CC 素材和自有测试播放列表可复用；无需接触个人歌单。自动模式多播放器竞争、播放器真正退出后撤板、无歌无占位还需真实操作。

### 普通启动、正常退出与主窗口可见性

88d 已实际通过“只含 Downloads、未预建父目录”的正常首次启动，不需重新手工补目录。但旧 35be 的启动错误后退出失败尚需新包复验；88d 后来在发行操作者未发退出/kill 的情况下不再存在，不能替代正常退出。结合准确 PID/出生时间调查其结束原因；没有匹配 crash report 不能排除异常。

新候选要完成正常退出、锁释放及重启恢复，并在早期故意初始化失败时正常结束，不能靠 SIGTERM 算通过。保留日常 5.22 App、TCC 和个人资料；已授权隔离测试的偏好只按 compare-and-restore 恢复实际改动，不全域重置。

主窗口初始为 [-891,240,800,692]，已观察的主屏 [0,0,1920,1080]、左屏 [-800,-200,800,1280] 下左边 91 pt 不在屏内。原先同名 frame 偏好不存在，不能归因为旧同名 frame 恢复。源码先创建 920×660 再居中，缺少最终尺寸/可见区域 clamp，重现/屏幕变化也未校正主窗口。修正后验证窄副屏、主屏及屏幕变化，保留合法用户位置；宿主避让排除自身 PID，当前没有证据把移动归因于避让。Open/GoTo 面板的后续移动仍未归因，不先写成确定产品 bug。

### Riftlet：从已连接库继续到实际截图与草稿

88d 已观察正常下载 → installed/off → 显式启用 → 独立库 connected。目录面板已打开，但设置目录的 helper 因窗口/前台保护拒绝而未发输入，随后候选消失。**本轮还没有目录授权或实际截图 PASS。** 后续只在已获授权且无用户输入冲突时继续，不抢活跃应用焦点。

新候选完成正常目录选择、真实 macOS 系统截图、连续多图、固定模式槽位和取消覆盖、历史/仓库/翻页、失败恢复。然后在已验证浏览器的真实 AI 草稿中附加自有测试截图，确认只附加不发送，并验证拖拽、无目标草稿、不支持浏览器和权限拒绝反馈。Safari 和更多平台不作为未验证宣传范围。

复验停用不监听、删除保留资料、正常网络重新下载、失败重试与重启恢复。[9e 的 5 连图与生命周期 PASS](../../verification/public-release-0.0.0/native/2026-11-29/real-riftlet-lifecycle-9e53cd4.json)保留为历史；目录、捕获、取消及布局已有变更，不能直接移植。音乐板删除后应显式从签名 App 原装包“重新安装”，防止自动复活，恢复后仍停用并保留资料；此路径不能记作网络下载。

### 歌词正确性仍有独立未完成项

[9e 真实音乐读取](../../verification/public-release-0.0.0/native/2026-11-29/real-music-reading-9e53cd4.json)已证明 Good To Go 的本地 LRC 导入及时生效，并在后续 146.316、159.209/162.876/167.370 秒样本响应；“导入后仍旧歌词”的判断已被哈希证伪，不再交接为 bug。Go 的在线记录 28963053 两个采样点正确，但不证明整曲/听觉同步，169.77 秒后未展开副歌的来源限制仍保留。

Good To Go 的 [LRCLIB 10481852 错正文](../../verification/public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)仍是 FAIL。不能用手工导入、换曲或改元数据覆盖它。接续真实核对在线歌词选择与反馈、合法本地导入恢复、封面、时钟及完整歌段；全部以新候选的真实歌曲会话为准，不注入模拟快照或手写缓存。

## 3. 其余真实门禁

| 尚待范围 | 具体结果 |
| --- | --- |
| 首次权限、拒绝与恢复 | 使用真正新的 TCC 状态，按需触发播放器、截图目录和浏览器授权；检测结果、拒绝后保留其他能力、后续重新授权。工具已有 AX/屏幕权限与当前用户授权不代替此项。 |
| 两模块组合与视觉 | 无歌、仅音乐、仅截图、同时显示；四边、浅深色、空间不足、V2.2 160–192 歌词视口、固定 2×2 截图菜单与取消交互。不要启用未发行 Spaces 业务来完成布局验收。 |
| 宿主避让与资源 | 独立宿主授权、关闭、退出恢复；模块停用停止业务，Saytile/Spaces/Notes 不运行；持续资源与重启后选择/设置/资料恢复。 |
| 干净安装与最低系统 | 无旧软件、旧资料和开发工具依赖，用最终 DMG 普通下载、挂载、安装、首次启动。当前真实会话是 Mac 27，macOS 26 CI 不是 26 上的真实播放器验收；兼容声明依据最终实际结果。 |

这些本机项目仍可由可用的授权 Mac 继续完成；仅将确实需要用户系统同意、实体设备或本地条件的具体项交给 Codex。不要重做网站或整个集成项目，也不操作无关个人资料。

## 4. 严格接续正式分发

沿用[现有工程工具](../../release/0.0.0/ENGINEERING.md)，不改 17 项门禁、签名身份、长期主线或托管平台：

1. **冻结 build 101 新源码与包。** Riftlet v1.0.12 源码与锁已同步；继续完成新包的源码/原生检查、Developer ID 与嵌套签名、模块包提取和 SHA/长度核验。本次来源 metadata 已改变包，不能把旧 100 ZIP 作为新版包复用。新原生音乐 ZIP 先获 Apple Accepted，旧 9e 公证不继承；101 当前仍未构建。
2. **使用新不可变资源目的地。** 101 通过实际签名/适用公证与提取核验后，接续 nearpane-modules-0.0.0-101，prerelease=true、make_latest=false，保持 Host 目录/URL/SHA/长度与真实资产一致；发布前复核 immutable 设置。新标签可先公开合格的零 Mach-O Riftlet 资源，原生音乐须先获 Apple Accepted。[旧 100 标签](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.0-100)现有三资产和 284,535 字节 / SHA-256 0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792 原封保留，不覆盖、不挪标签、不改保护规则。
3. **真实网络与模块验收。** 匿名 HTTPS 回读与签名 Host 目录逐字节匹配，再从候选正常模块管理完成相应安装、启停、删除、保资料、重下与失败重试。原装恢复、认证 Draft 下载或本地夹具不能冒充普通网络下载。
4. **最终 App/DMG。** 对同一受测新候选完成 Apple 公证、附票、Gatekeeper、实际挂载内容回读和干净安装。当前 88d DMG 未公证，旧 9e [工程 Draft](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-9c31053b998b5c2d9292)亦不能充当修复后候选。不得删除 quarantine 或关闭 Gatekeeper 来制造通过。
5. **发行过渡与最终 GO。** 全部其他真实门禁通过并绑定同一 source/App hash 后，运行原有 prepublish 门禁。它仅允许最后的 website_download_readback 为 NOT_RUN，产出 READY_FOR_PUBLIC_READBACK，**不是 GO**。受测代码进入 main、正式标签 nearpane-v0.0.0 与资产一致后，才进行正式 Release 和既有官网清单的下载过渡。
6. **普通用户下载回读。** 从 nearpane.com 真实入口取得最终 DMG，核对固定 URL、版本、兼容性、字节长度、SHA、签名及公证；补真实回读后再运行不带 --prepublish 的同一门禁。实际返回 GO 才宣布正式发行。Nearpane 保持独立更新通道，不按仓库 latest 选中 LyricTile。

现有命令，不另造门禁：

    python3 scripts/public-release.py gate "$NEARPANE_PUBLIC_OUTPUT" \
      --acceptance PATH_TO_REAL_ACCEPTANCE.json --prepublish

官网继续 GitHub Pages / nearpane.com，不改首页或整体设计；未达标保持 release.json 为 HOLD、download=null，不以历史候选替代。本轮不先改网站；后续正式过渡时版本仍为 0.0.0，构建字段须与实际 101 包一致。最终交回新源码 SHA、实际 App/模块/DMG 哈希、固定下载地址、17 项真实结果、经过验证的系统/播放器/浏览器范围和日常环境恢复结果。

**build 101 的源码、成品及验收尚未登记；所有未跑项保持 NOT_RUN，失败保留 FAIL，正式发行保持 HOLD。**
