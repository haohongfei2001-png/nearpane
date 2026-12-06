# Nearpane Beta 0.1.0 发行预设

本轮 Beta 预设为 **0.1.0（124）**，Stable **0.0.5（123）** 保持原发行。当前参数取自 `PublicReleasePreset.swift`；构建号高于已发行前序，避免正常资料和模块升级被旧的 121 编号拒绝。签名前仍核对 main 的已发布清单与在途发行配置，确认没有新的构建号冲突。旧收据只证明其受测版本，本预设本身不声明 R4 已通过或 Beta 已发行。

Beta 使用独立签名更新地址 `https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-beta-updates/appcast.xml`，配置在 `Dependencies/nearpane-beta-update-channel.json`。复用既有签名账户、公钥、应用身份及资料路径；首次从 Stable 转为 Beta 由用户主动下载安装，Stable 更新源不推送 Beta。Beta Host 与模块 Release 均设 `prerelease=true`、`make_latest=false`，不改 main、官网默认下载或 Stable appcast。

在同一 shell 设置 `export NEARPANE_PUBLIC_PRESET=spaces-r4` 后使用现行 `scripts/build-public-release.sh`、`scripts/public-release.py` 和 `scripts/prepare-update-appcast.py`。所有步骤都须使用此预设和同一候选目录。准备、Developer ID 封签、公证、staple、Gatekeeper 和最终门禁沿用首发入口。启动生产资格测试前应先核实实际运行的是最终签名宿主及已安装的已签名 Spaces 模块。

- 新安装默认启用音乐板与连续记事本。文件板、待办板是独立宿主能力；截图板与 Spaces 在模块页按需下载。三个模块使用本预设生成的独立模块标签 `nearpane-modules-<version>-<build>`，模块安装目录与删除标记沿用原 ID。101 与已发行的后继旧版均须核验同一用户的资料、模块删除与启用状态及顺序。构建时传入当前正式 0.0.5（123）的原签名成品作为 `--upgrade-from /path/to/Nearpane.app`。打包器从该版本经正式签名、公证装订的原应用复制并封存模块目录。升级只接受该目录与宿主封存摘要、原安装收据和模块签名共同确认的资源。待发布版本占用 build；实际已公开的前序还须提供其装订的原 Host。最终 GO 和生成 appcast 前会再读清单，拒绝冻结后的冲突或缺失的已公开迁移来源。
- Spaces 模块归档含已签名的实际 worker。签名后的摘要写入 Host 和模块清单。Host 保留本身的 SpaceAction 和 Guardian 助手。模块未安装或签名、ABI、原始字节不匹配时须拒绝启动。卸载前须先停用并归还窗口。
- 在隔离目录保留三个模块 ZIP、Host ZIP 和 DMG。正式 Host 标签为 `nearpane-v0.1.0`，仅接收 Host ZIP 和 DMG。模块资源单独发行，不从历史工程 Draft 批量复制资产。
- 公证后将最终 `package-verification.json` 的 `app.bundleTreeSHA256` 与 `app.spacesWorkerSHA256` 绑定至真实验收记录。未变更成熟功能可继承范围可核对的有效证据；有改动的功能与新增集成做对应验证。新增 6 组 R4 项及每个分项名称列在 `scripts/public-release.py` 的 `R4_QUALIFICATION`。验收记录顶层 `r4Environment` 记录实际物理设备、内核、SIP、现场会话、hostCDHash 和预分配的 evidenceID（大写 UUID）。每组的 `observation` 指向同组按 SHA-256 索引的 JSON，包含 schema 1、scenario、精确 sourceRevision、executableSHA256、spacesWorkerSHA256、physicalConsole、cleanup；每条 observations 对应实际观测的 status 及同组 raw 路径。连续选择项还记录七种 measurements 样本。原始证据需要能复核各结论及实测条件。
- 先完成当前候选适用的实体、模块和原 101、当前正式 123 的资料迁移验证。预发布检查允许 Beta 独立下载一项待回读。发布后完成回读及完整 GO，才准备新条目的签名 appcast。Beta 通道使用上述独立 GitHub appcast；`beta_download_readback` 读取 Beta Release 原件，不要求官网改为 Beta。

[安装与资料升级验收](INSTALL-ACCEPTANCE.md)列出同一 DMG 的安装、原 101 的资料和模块偏好、独立 Sparkle 传输及重开原件。

自动更新保留独立 `application_automatic_update` 检查，不再要求模块迁移项重复执行一次 Sparkle 安装。可继承的真实原件为 [`r4-108-private-sparkle-46861487370`](../../../engineering/verification/independent-stage/r4-108-private-sparkle-46861487370)：受测版本是 **0.1.0（108）**，源码为 `90e5166c344625d0afe19972a2f578e208b3c422`，结果为 `PASS_PRIVATE_SIGNED_SPARKLE`，当时产品发行仍为 `HOLD`。原 ZIP、安装收据、版本、源码和结果保持原样；该证据只支持经 Stable 123 保持未变的 Sparkle 2.10.1 安装、正常退出和重开核心，不能声明 124 已执行自动安装，也不能证明非空用户资料迁移。124 的独立 Beta feed、公钥、实际 ZIP 签名及包身份仍须重新核验；从原签名 Stable 123 到 124 的非空资料、模块状态及正常重开仍须实际验证。

原生系统协同按实际行为验收：同一完整 Host 原件须证明桌面切换、Mission Control、App Exposé 的进入与退出、原窗归还、组恢复和准确焦点；原生 Split View 的配对与取消另按实际场景核验。系统快捷键和原生控件产生的结果保留真实输入来源，不声称执行过物理三指操作。依据现行产品宪章和开发规范，不再把历史物理三指全矩阵作为发行的额外前提；连续触控半程保持、反向取消及主观手感未实测时明确记录 `NOT_RUN`。真实物理原件若被提供，仍按原解析器验证。已知的原生行为或窗口恢复失败继续阻止发行。

### 同一签名候选的独立物理资格

构建前由独立物理验收签发方预分配一个 UUID 和 P-256 签名公钥。创建只含 `evidenceID` 和 `publicKeyDER`（X9.62 uncompressed SPKI DER 的 Base64）的 JSON，将其路径作为 `--qualification-pin <pin.json>` 传入 `build-public-release.sh <candidate>`。Developer ID 构建要求此输入。工程 ad hoc 包可不提供 pin，此时正式能力保持未授权。只交接公钥，Sparkle 更新签名账户继续专用于既有通道。

公证、staple 及 Gatekeeper 验证完成后，在受控实体 Mac 上以同一 Host、同一模块内的 worker 和同一显示配置测量。原始资料由验收方保留。将实测 worker 的 SHA-256 与完整 `StageEngineQualification` 写为一个 JSON 对象，字段分别为 `workerSHA256`、`record`。记录必须有原定 evidence ID、实际运行 Host 的 arm64 CDHash、源码、硬件、拓扑、系统构建、SIP、权限、逐项结果和独立性能比较。缺项、超限或指纹不符会阻止生成待签字节。

```sh
python3 scripts/public-release.py qualification-payload "$candidate" --measurement "$measurement" --out "$payload"
# 独立实体验收签发方复核原始证据，对 payload 原始字节作 ECDSA P-256 / SHA-256 签名，交回 ASN.1 DER 签名文件。
python3 scripts/public-release.py qualification-envelope "$candidate" --payload "$payload" --signature "$signature"
```

工具验证签名后在候选目录产生 `Nearpane-<version>-<build>-r4-evidence.json`。仅将此 sidecar 与对应三个模块 ZIP 发布到 `nearpane-modules-<version>-<build>`。Host 的 ZIP 与 DMG 保持签发前的成品字节。普通用户显式下载 Spaces 时验证签名与正确模块；卸装保留必要的窗口恢复资料。真实 ABI、权限与可恢复性检查保留。测试机硬件或显示拓扑不得作为普通用户的资格白名单，按现行产品宪章第 6.1 条处理。

### 模块先行与 Host 发行门禁

1. 在受控目录保留同一份装订的候选 `.app`，向 `signed_cohort.py` 和 issuer 的 `approve`、`issue` 都传入同一个 `--app /实际路径/Nearpane.app`；省略时仍默认 `/Applications/Nearpane.app`。监督器使用独立 profile，不替换日常 Stable 或读取它的资料，安装原 Spaces 模块并测量已授权的夹具原窗。完成真实实体和性能测量，独立签发候选的 sidecar。此时需要公网资源的安装族可记录 `NOT_RUN`。
2. 运行 `python3 scripts/public-release.py module-assets "$candidate"`。工具重新核对源码、正式成品、前序版本、嵌套模块以及实际 sidecar 的签名，输出模块 tag、准确的 target commit 和四个文件的哈希与大小。只将清单中的三个模块 ZIP 和 sidecar 上传到该固定 commit 对应的新公开 **prerelease** 模块标签。该阶段保留 Host 决策为 `NOT_RUN`。
3. 运行 `python3 scripts/public-release.py module-assets "$candidate" --public-readback`，再按 [安装与升级验收](INSTALL-ACCEPTANCE.md) 从普通模块页实际下载、安装、删除，取得原 101 和当前正式 123 到候选的资料保留收据。自动更新证据按上文的实际受测范围记录。
4. `gate --prepublish` 重新核对这四个公开文件及全部适用验收。只容许 Beta 下载回读待完成，输出 `READY_FOR_PUBLIC_READBACK`。在原 Beta 分支的已验证 commit 发布独立 Host prerelease，仅上传原 DMG、Host ZIP；不合入 main、不修改官网默认下载。回读 Beta Release 后执行完整 `gate`。
5. 准备签名 appcast 时工具重新执行完整 GO，独立核对两个标签、两个标签的确切文件集合和每件匿名下载的大小及 SHA-256，再运行 Sparkle 签发并发布到 `nearpane-beta-updates`；Stable 更新地址和内容保持不变。

### 首次已签 worker 的单窗实体会话

在受控登录环境中将同一公证成品置于其标准安装位置。安装位置由 worker 对正在运行的父 Host 进行复核。已有日常安装的系统可以另用受控系统卷。准备一个权限为 0700 的只属于验收账户的目录，暂存受控 profile。在同一构建上取得已有的实体 P0 观察收据和已审核签名的双应用夹具包。以下命令在该候选的精确干净源码运行。

```sh
export NEARPANE_PUBLIC_PRESET=spaces-r4
python3 scripts/public-release.py qualification-stage "$candidate" --profile "$profile"
python3 scripts/acceptance/window-engine/host/interactive-pair.py "$session_output" \
  --spaces-cycle --r4-candidate "$candidate" --r4-profile "$profile" --kit "$signed_fixture_kit" \
  --p0-receipt "$physical_p0" --p0-sha256 "$p0_sha256"
```

监督器核对标准安装和原包的签名、整树与已装模块，在原 Host 启动后写出 `$session_output/r4-fixture-request.json`。独立验收签发方在 165 秒内核对真实的 Host PID、进程出生时间、CDHash、源码及 worker 指纹、profile 设备与 inode、夹具身份和 nonce，对文件原始字节（含末尾换行）生成 ECDSA P-256 / SHA-256 DER 签名。以 0600 权限在同目录内原子交回 `r4-fixture-signature.der`。过期或失败的会话保留原始收据，重测使用新的受控 profile 及新的授权。

原 Host 和独立监督器均核对精确原窗、双向归属、隐藏与归还，以及同一 worker 的终态。两侧保留本次权威的请求、签名和收据在私有验收目录。该会话只覆盖一个已注册夹具普通窗，后续全部 StageEngineCheck、真实更新与发行门禁仍按上节完成。正式资格证据沿用原签发流程。


### 已签单窗原件与普通运行环境的复核

单窗授权只许可当前 Host、夹具原窗、原 profile 和有限的往返序列。完成上节后，可从精确干净的成品源码审阅私有会话目录。下列命令只读取封包与原件，并独占创建新的审阅文件。

```sh
export NEARPANE_PUBLIC_PRESET=spaces-r4
python3 scripts/acceptance/window-engine/host/review-r4-fixture.py "$candidate" "$session_output" "$new_review"
```

工具使用成品内的独立公钥验原请求字节和授权签名，关联同一 Host/worker、两个已签夹具、原三窗登记、单窗移入及返回、原 worker 终态和桌面清理。已签 Host 在原会话开始和归还后调用普通产品使用的同一环境读取器，记录实际的 `ordinary-standard` 拓扑及权限。单窗 worker 自己的 `enrolled-fixture-only` 记录继续原样保留。成功的审阅仅证明这次原窗往返。

已取得独立完整的普通资格 envelope 时，可在上述命令末尾加 `--qualification "$signed_sidecar"`。目标产品的资格验证器复核原签名、成品身份、产品场景资格与当前权限，审阅工具再将其与实测签名宿主的完整普通环境逐项对应。产品的真实三组、生命周期、侧栏和更新仍取各自实际运行结果；单窗审阅文件不可作为普通资格 sidecar。

## 签名成品的三窗产品测量

三窗测量使用独立实体验收签发方为本次会话核对的 P-256 授权。监督器和 Host 将真实读数交换到 `/private/tmp/nearpane-r4-product.<nonce>/host.<challenge>/`。请逐项核查本次 `r4-cohort-request.json` 的阶段、当前标准安装 Host 的 PID、出生时间与 CDHash、worker 摘要、源码、可信控制器、资料目录设备/inode，以及两个一次性夹具进程的出生时间、已签可执行文件、三个原窗的编号与 frame、实际显示器和 home Space。独立签发方对请求文件原字节进行 ECDSA P-256 / SHA-256 签名，在同目录以 0600 权限原子交回 `r4-cohort-signature.der`。工程文档只指定签发角色，尚无已核实的签发服务地址。签发方须持有与候选中预先封存的公钥对应的独立验收密钥。

`product`、`hostCrash` 和 `restartLifecycle` 共用原 nonce、两夹具与资料，各自使用新 Host 身份和一次性 challenge。Host 仅接纳 A0、A1、B0 的原接收者。重启阶段的一次 A2 到达须由原 A 夹具通过内核可辨认的本地 socket 对新挑战、原两窗、精确新增编号和命令序号独立作证，并经 Host 原 AX/CG 接收者前后复核。过程沿用产品的 ticket、窗口证据、双确认与原 worker 归还；停止或失配时保留已取得的原始收据。普通用户的阶段资格继续依据完整的已签设备收据。此前 A0 单窗授权中的旁观窗仍只作观察。

### 独立实体验收签发器

在原 PR 的干净源码根目录，由签发操作方首次运行以下命令。它在当前设备的 Secure Enclave 建立当前受审版本/build 专用的 P-256 私钥，login Keychain 保存仅该设备能重开的封装句柄，导出文件只含 SPKI 公钥和 evidence ID。相同版本和 build 可从原钥匙重新取得同一 pin。签发器本身留在独立用户目录，成品和监督器只获得公开 pin。输出目录须归当前用户所有、权限为 0700。

```sh
issuer_dir="$HOME/Library/Application Support/NearpanePhysicalIssuer"
mkdir -p -m 700 "$issuer_dir"
read -r r4_version r4_build < <(/opt/homebrew/bin/python3.12 scripts/r4_release_versions.py)
issuer="$issuer_dir/NearpanePhysicalIssuer-$r4_version-$r4_build"
qualification_pin="$issuer_dir/pin-$r4_version-$r4_build.json"
/opt/homebrew/bin/python3.12 scripts/r4_measurement_tools.py build-issuer "$issuer"
"$issuer" init "$qualification_pin"
```

重复使用当前候选的既有签发二进制时直接执行最后一行，保留同一版本和 build 的原 pin。将同一 `$qualification_pin` 交给 `build-public-release.sh --qualification-pin`。签发进程由实际操作者独立启动，在正式成品已装订、候选与标准安装已核为同一份、三扇受控窗口及本阶段请求已就绪时，从精确干净的候选源码运行：

```sh
"$issuer" approve \
  "$phase_directory" "$candidate" "$signed_fixture_kit" "$reviewed_kit_manifest_sha256" \
  "$operator_directory" "$physical_observer" "$reviewed_observer_sha256"
```

两个摘要输入分别取自此前独立审定的夹具清单和物理观察器。签发器另启只读控制器复核真实桌面、原窗与两个方向的 Space membership，核查 Host、模块、worker、相关进程出生时间、代码身份及本阶段原始请求，才将 DER 独占写入 `r4-cohort-signature.pending`。监督器以成品内封存的公钥复核再交付 Host。原窗变化、不同签发密钥、过期/已消费的请求均须重取真实授权。

`approve` 授予限定的一次性夹具会话。正式产品资格使用当前候选的同一签发器，直接审阅该成品的原生产品接受日志：

```sh
"$issuer" issue "$candidate" "$acceptance"
```

`issue` 独占创建当前版本和 build 对应的 `Nearpane-$r4_version-$r4_build-r4-evidence.json`。它核对标准安装、冻结成品、公证、最新发行清单及签名模块，逐项调用 `verify_r4_proof` 检查 `R4_QUALIFICATION` 中的真实原生产品场景。只有全部必需场景通过才签发 `signedProductScenarios`；实际切换耗时、接收者与归还结果留在原回执中。网络安装依赖当前 sidecar 时，只有安装／删除／升级场景可明确记录 `NOT_RUN`，`FAIL` 不可跳过；公开 GO 仍要求该场景真实完成。输出可由普通产品的 `qualification_gate` 验证。

终端列出当前原生场景的观察文件与摘要，供签发操作者核准。全部索引原件、发行档案及候选／标准安装的完整 bundle 摘要在审阅和签名前重新检查。旧配对性能、系统实验记录及其验证器保留用于历史分析；新入口不把未观测的旧检查填成 PASS，也不制造旧 comparison 数据。签发器不接受自填资格 payload 或任意签名输入。
