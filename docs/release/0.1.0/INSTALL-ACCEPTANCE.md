# 正式成品的安装与资料升级验收

每条路径使用受控测试账户或系统卷、真实 `/Applications/Nearpane.app`、该账户原来的 Application Support 和 CFPreferences。命令从最终候选的干净提交运行。`candidate` 指向同一批经过公证装订的包，`prior_dmg` 是从公开 Release 下载的前版 DMG。程序以原公开 GO 清单和签封目录核对输入。每个 `evidence` 目录使用新的外部规范路径。原始目录权限为 0700，收据为 0600。资料内容、歌词、窗口标题和屏幕画面不写入收据。

### DMG 干净安装和覆盖安装

在没有 Nearpane 应用、进程及资料的新账户/系统卷上使用 `--kind clean`。覆盖安装使用确实运行过旧版的验收账户，准备自己可用于测试的截图文件或已绑定歌词，保留一个真实安装的模块和另一个已删除模块。两个原模块的顺序与启用选择按旧账户实况记录。正常退出旧版。观察器在停止时独占原资料锁进行只读指纹采集，启动时检查实际 Host 进程身份和锁的唯一持有者。

```sh
export NEARPANE_PUBLIC_PRESET=spaces-r4
runner=scripts/acceptance/r4_install_upgrade.py
python3 "$runner" begin --kind upgrade --candidate "$candidate" --prior-dmg "$prior_dmg" --evidence "$evidence"
python3 "$runner" install-dmg --candidate "$candidate" --evidence "$evidence"
python3 "$runner" installed --candidate "$candidate" --evidence "$evidence"
```

干净安装的第一条改用 `begin --kind clean` 并省去 `--prior-dmg`。安装步骤从只读挂载的最终 DMG 复制到目的卷，在目录 ID、签名、进程、资料锁与成品指纹复核后原子交换或排他创建。覆盖时隐藏的 staging 目录保留原版，路径记录在 `install-intent.json`。遇中断，先核对该收据内两个 inode 与实际签名，再处理两份安装；程序不会自动重放一次未确认的交换。之后的 `installed` 打开、正常退出、再打开并正常退出原位置的 Host。若遇 macOS 标准首次打开确认，由现场操作者处理系统提示。各次进程出生时间、代码哈希、内核退出状态、资料索引与 generation、模块顺序、所装模块与删除标记、两个偏好作用域均进入收据。SQLite 按含原 WAL 的临时副本核对逻辑行，媒体和受保护歌词只留会话内摘要。

对固定的 0.0.0（101）执行覆盖验收。若 0.0.1 届时也已公开，在另一份该公开版本的原资料上按同样步骤验证。它的发布版本、源码、模块目录和候选中的前版迁移 pin 都须匹配。

### 模块下载与删除

完成原 101 覆盖的 `installed` 后，正常打开该 R4，在同一账户的模块管理页展开未安装的 Spaces。将真实可见管理窗口的 WindowServer 编号交给观察器。

```sh
python3 "$runner" modules --candidate "$candidate" --evidence "$evidence" --window "$module_window"
```

观察器对该进程/窗口唯一的 Spaces 下载按钮执行一次标准 AX 操作，观测 Host 成功 HTTP 下载后产生的临时 ZIP、正式模块收据、嵌套签名及 worker 摘要，再通过该窗口的删除按钮卸载，实读原模块、文件与删除标记并正常退出。临时 ZIP 未采到、签发 sidecar 未发布或返回错误均保留 HOLD。已安装 worker 的实际资格、归还和终态原件来自同成品的原生资格流程。

### 独立的 Sparkle 真升级

公开 101 的直接覆盖可在新 appcast 发布前验收。同期实测 Sparkle 可使用独立受控账户、经审核并公证的低 build 工程 Host 和它自己签封的匿名 HTTPS 测试 feed。基线须携带原 Nearpane 更新公钥并强制签名检查，使用它的独立可部署更新夹具。该路径不读取首发私有 Draft，也不改动公开 101 的二进制与更新通道。记录基线的身份和来源类别，目标始终是最终正式 ZIP。首次和后续启动在同一安装位置、同一真实资料目录完成。

```sh
python3 "$runner" begin --kind sparkle-engineering --candidate "$candidate" \
  --engineering-host-sha256 "$reviewed_engineering_host_sha" --evidence "$sparkle_evidence"
# 正常打开已签的低 build 工程 Host，等更新准备就绪，在其设置页查看更新状态。
python3 "$runner" sparkle-ready --candidate "$candidate" --evidence "$sparkle_evidence" --window "$update_window"
python3 "$runner" installed --candidate "$candidate" --evidence "$sparkle_evidence"
```

观察器以签封的 URL 回读该 RSS，独立核对 Sparkle 对 feed 原始前缀和最终 ZIP 的 Ed25519 签名、ZIP 中的最终 App、原 Host 的准确“已准备好”状态和安装控件。在原 PID/birth 正常退出后等待 Sparkle 完成替换，再核对同包及重开。此分支没有复制或替换应用的操作。完整 GO 后的公网发布和回读仍沿 `docs/APPLICATION-UPDATES.md` 执行。届时可用 `begin --kind sparkle-public --prior-dmg "$prior_dmg"` 从正式前版再走同样的 `sparkle-ready` 与 `installed`。

### 发行门禁原件

在 `r4_module_install_delete_and_101_upgrade` 的已哈希 evidence 清单中，`signed101Baseline`、`sameProfile`、`moduleOrderAndEnablement` 和 `deletedStaysDeleted` 的 raw 指向原 101 的同份 `installed.json`。`realDownloadAndDelete` 使用该账户的 `module-cycle.json`。`appAndWorkerHashes` 使用同一正式成品的原 worker schema 2 终态。 `signedSparkleUpgrade` 使用独立升级路径的 `installed.json`。如有已公开 0.0.1，场景 JSON 还须用 `publishedPredecessorUpgrade` 指向列在同一哈希清单内的对应 `installed.json`。干净安装收据可作为首发继承门禁 `clean_install` 的独立原件。

此文档提供后续验收入口。正式资格取决于各条真实路径实际产生的完整收据。
