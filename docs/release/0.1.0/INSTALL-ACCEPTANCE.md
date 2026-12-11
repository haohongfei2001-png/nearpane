# 正式成品的安装与资料升级验收

每条路径使用受控测试账户或系统卷、真实 `/Applications/Nearpane.app`、该账户原来的 Application Support 和 CFPreferences。验收工具可从后续审核的工具提交运行。`frozen_source` 指向原签名成品的干净源码 checkout，观察器复核 Git 身份并载入其中的发行验证器。`candidate` 指向同一批经过公证装订的包，`prior_dmg` 是从公开 Release 下载的前版 DMG。程序以原公开 GO 清单和签封目录核对输入。每个 `evidence` 目录使用新的外部规范路径。原始目录权限为 0700，收据为 0600。资料内容、歌词、窗口标题和屏幕画面不写入收据。

### DMG 干净安装和覆盖安装

在没有 Nearpane 应用、进程及资料的新账户/系统卷上使用 `--kind clean`。覆盖安装使用确实运行过旧版的验收账户，准备自己可用于测试的截图文件或已绑定歌词，保留一个真实安装的模块和另一个已删除模块。两个原模块的顺序与启用选择按旧账户实况记录。正常退出旧版。观察器在停止时独占原资料锁进行只读指纹采集，启动时检查实际 Host 进程身份和锁的唯一持有者。

```sh
export NEARPANE_PUBLIC_PRESET=spaces-r4
runner=scripts/acceptance/r4_install_upgrade.py
python3 "$runner" begin --kind upgrade --candidate "$candidate" --candidate-source "$frozen_source" --prior-dmg "$prior_dmg" --evidence "$evidence"
python3 "$runner" install-dmg --candidate "$candidate" --candidate-source "$frozen_source" --evidence "$evidence"
python3 "$runner" installed --candidate "$candidate" --candidate-source "$frozen_source" --evidence "$evidence"
```

干净安装的第一条改用 `begin --kind clean` 并省去 `--prior-dmg`。安装步骤从只读挂载的最终 DMG 复制到目的卷，在目录 ID、签名、进程、资料锁与成品指纹复核后原子交换或排他创建。覆盖时隐藏的 staging 目录保留原版，路径记录在 `install-intent.json`。遇中断，先核对该收据内两个 inode 与实际签名，再处理两份安装；程序不会自动重放一次未确认的交换。之后的 `installed` 打开、正常退出、再打开并正常退出原位置的 Host。若遇 macOS 标准首次打开确认，由现场操作者处理系统提示。各次进程出生时间、代码哈希、内核退出状态、资料索引与 generation、模块顺序、所装模块与删除标记、两个偏好作用域均进入收据。SQLite 按含原 WAL 的临时副本核对逻辑行，媒体和受保护歌词只留会话内摘要。

分别对公开 0.0.0（101）的原资料迁移和候选绑定的当前正式前版执行覆盖验收。两条路径各用对应签名原包与该版原有资料；当前前版的发布版本、源码和模块目录须与候选中的前版迁移 pin 匹配。

托管安装验收使用同一签封批次的 DMG 和 Spaces ZIP。把 `package-verification.json` 存入工程验证目录，并将这两个原件放入仅供验收的 draft/prerelease，target 为冻结源码的完整提交。其 tag 格式为 `nearpane-engineering-r4-install-<version>-<build>-<源码前12位>`。记录草稿 ID、两个资产各自的 ID、DMG 的 SHA-256 和签封清单路径。

从包含签封清单与观察工具的原 PR 分支启动 `public-release-000.yml`。分别选择 `r4-installation-smoke` 和 `r4-public-profile-upgrades`，两次传入相同的 `expected_source`、`engineering_release_id`、`dmg_asset_id`、`dmg_sha256`、`module_asset_id`。升级运行可设置 `observe_ordinary_105=true`，在 105 升级后的普通 Host 中一并采集模块管理页。直接安装场景通过后保存每个干净账户的原始收据。

### 模块下载与删除

完成原 101 覆盖的 `installed` 后，正常打开该 R4，在同一账户的模块管理页展开未安装的 Spaces。将真实可见管理窗口的 WindowServer 编号交给观察器。

```sh
python3 "$runner" modules --candidate "$candidate" --candidate-source "$frozen_source" --evidence "$evidence" --window "$module_window"
```

观察器对该进程/窗口唯一的 Spaces 下载按钮执行一次标准 AX 操作，观测 Host 成功 HTTP 下载后产生的临时 ZIP、正式模块收据、嵌套签名及 worker 摘要，再通过该窗口的删除按钮卸载，实读原模块、文件与删除标记并正常退出。临时 ZIP 未采到、签发 sidecar 未发布或返回错误均保留 HOLD。已安装 worker 的实际资格、归还和终态原件来自同成品的原生资格流程。

### 独立的 Sparkle 真升级

直接覆盖与私有 Sparkle 升级可在新 appcast 发布前验收。私有通路复用 PR #35 已审核的签名 feed 和安装流程，前版由实际公开 Release、tag、固定 appcast、官方 ZIP 及已签名公证的 App 共同绑定。`prior_source` 是该前版精确提交的独立干净 checkout；`helpers` 指向三份 SHA-256 与原工具 pin 匹配的现存工具。`private_root` 为另建的 0700 私有输出目录。准备仅在独立 checkout 中临时修改更新策略、编译工程 Host 并还原源码；工程 App 保留前版真实版本/build 和全部原资源，不能作为正式前版的公开更新证据。

```sh
export NEARPANE_PUBLIC_PRESET=spaces-r4
private_runner=scripts/acceptance/r4_private_update.py
python3.12 -B "$private_runner" check-inputs --helpers "$helpers" \
  --predecessor-source "$prior_source" --predecessor-app "$prior_app" --predecessor-zip "$prior_zip"
baseline="$private_root/predecessor-prepared"
python3.12 -B "$private_runner" prepare-baseline --helpers "$helpers" \
  --predecessor-source "$prior_source" --predecessor-app "$prior_app" --predecessor-zip "$prior_zip" \
  --output "$baseline" --execute
python3.12 -B "$private_runner" check-candidate --candidate "$candidate" --candidate-source "$frozen_source" --helpers "$helpers"
```

在原仓库为此次工程验收单独准备一个保持 draft、prerelease 的 Release，target_commitish 为 121 候选完整提交，tag 为 `nearpane-engineering-r4-sparkle-0.1.0-121-<候选前12位SHA>`。起始只放这次公证的原 `Nearpane-0.1.0-121-arm64.zip`，其服务器 ID、大小与摘要将再次核对。`stage` 必须将已准备工程前版与候选内的正式前版 pin 对齐；若正式前版已更新，重新使用新前版原件，不能沿用旧会话。

```sh
session="$private_root/r4-sparkle-121-run1"
python3.12 -B "$private_runner" stage --helpers "$helpers" --baseline "$baseline" \
  --candidate "$candidate" --candidate-source "$frozen_source" --output "$session" \
  --tools "$sparkle_tools" --tools-archive "$sparkle_tools_archive" \
  --release-id "$new_draft_id" --asset-id "$exact_zip_id" --identity "$developer_id" --notary-profile "$notary_profile"
python3.12 -B "$private_runner" run --phase feed --helpers "$helpers" --plan "$session/plan.json" \
  --candidate "$candidate" --candidate-source "$frozen_source" --identity "$developer_id" --notary-profile "$notary_profile"
python3.12 -B "$private_runner" run --phase seal --helpers "$helpers" --plan "$session/plan.json" \
  --candidate "$candidate" --candidate-source "$frozen_source" --identity "$developer_id" --notary-profile "$notary_profile"
```

`feed` 核对单个 ZIP 资产，按现有 Sparkle 账户为专属 XML 与原 ZIP 签名，仅将 XML 加入同一私有 Draft，匿名读回两个文件。签名临时 URL 仅保存在私有会话。若生成 XML 后尚未封装工程 Host，可用 `--phase refresh-feed` 复核原内容、刷新同一 XML 的临时地址。若 ZIP 链接过期，须另开新会话和专属 Draft。一次 `seal` 从已准备的工程前版复制，绑定并匿名复核 RSS、保持双向签名身份连续性，再签名和公证；不重编译。工程包路径与其签名后 Host 摘要位于 `engineering-baseline.json`。确认该工程包位于受控测试账户/卷上的标准路径，正常退出后开始以下独立测量。

```sh
python3 "$runner" begin --kind sparkle-engineering --candidate "$candidate" --candidate-source "$frozen_source" \
  --engineering-host-sha256 "$reviewed_engineering_host_sha" --engineering-plan "$session/plan.json" \
  --evidence "$sparkle_evidence"
# 正常打开该低 build 的工程 Host，等更新准备就绪，在其设置页查看更新状态。
python3 "$runner" sparkle-ready --candidate "$candidate" --candidate-source "$frozen_source" --evidence "$sparkle_evidence" --window "$update_window"
python3 "$runner" installed --candidate "$candidate" --candidate-source "$frozen_source" --evidence "$sparkle_evidence"
```

观察器以签封的 URL 回读该 RSS，独立核对 Sparkle 对 feed 原始前缀和最终 ZIP 的 Ed25519 签名、ZIP 中的最终 App、原 Host 的准确“已准备好”状态和安装控件。在原 PID/birth 正常退出后等待 Sparkle 完成替换，再核对同包及重开。此分支没有复制或替换应用的操作。完整 GO 后的公网发布和回读仍沿 `docs/APPLICATION-UPDATES.md` 执行。届时可用 `begin --kind sparkle-public --prior-dmg "$prior_dmg"` 从正式前版再走同样的 `sparkle-ready` 与 `installed`。

### 发行门禁原件

在 `r4_module_install_delete_and_101_upgrade` 的已哈希 evidence 清单中，`signed101Baseline`、`sameProfile`、`moduleOrderAndEnablement` 和 `deletedStaysDeleted` 的 raw 指向原 101 的同份 `installed.json`。`realDownloadAndDelete` 使用该账户的 `module-cycle.json`。`appAndWorkerHashes` 使用同一正式成品的原 worker schema 2 终态。当前正式前版的单独升级必须由场景 JSON 用 `publishedPredecessorUpgrade` 指向列在同一哈希清单内的对应 `installed.json`。自动更新保留独立 `application_automatic_update` 项；可继承的 108 原始安装证据与 124 必须新验的范围见 [发行说明](ENGINEERING.md)，不再在模块迁移项中重复要求 Sparkle 安装。干净安装收据可作为首发继承门禁 `clean_install` 的独立原件。

此文档提供后续验收入口。正式资格取决于各条真实路径实际产生的完整收据。
