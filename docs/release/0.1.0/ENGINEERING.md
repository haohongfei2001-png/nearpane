# Spaces 后续发行预设

工程预设为 0.1.0（102）。尚待原 PR 的实体资格、最终宿主接入和同一签名成品升级验收。历史 0.0.0（101）保持其独立工具默认值。

在同一 shell 设置 `export NEARPANE_PUBLIC_PRESET=spaces-r4` 后使用现行 `scripts/build-public-release.sh`、`scripts/public-release.py` 和 `scripts/prepare-update-appcast.py`。所有步骤都须使用此预设和同一候选目录。准备、Developer ID 封签、公证、staple、Gatekeeper 和最终门禁沿用首发入口。启动生产资格测试前应先核实实际运行的是最终签名宿主及已安装的已签名 Spaces 模块。

- 新安装预装音乐。Riftlet 和 Spaces 在模块页下载。102 的三个模块来自新的 `nearpane-modules-0.1.0-102` 标签，模块安装目录与删除标记沿用原 ID。101 旧版安装状态、顺序、授权与资料需在同一用户真实升级后核验。
- Spaces 模块归档含已签名的实际 worker。签名后的摘要写入 Host 和模块清单。Host 保留本身的 SpaceAction 和 Guardian 助手。模块未安装或签名、ABI、原始字节不匹配时须拒绝启动。卸载前须先停用并归还窗口。
- 在隔离目录保留三个模块 ZIP、Host ZIP 和 DMG。正式 Host 标签为 `nearpane-v0.1.0`，仅接收 Host ZIP 和 DMG。模块资源单独发行，不从历史工程 Draft 批量复制资产。
- 公证后将最终 `package-verification.json` 的 `app.bundleTreeSHA256` 与 `app.spacesWorkerSHA256` 绑定至真实验收记录。首发 18 项继续适用。新增 6 组 R4 项及每个分项名称列在 `scripts/public-release.py` 的 `R4_QUALIFICATION`。验收记录顶层 `r4Environment` 记录实际物理设备、内核、SIP 和现场会话。每组的 `observation` 指向同组按 SHA-256 索引的 JSON，包含 schema 1、scenario、精确 sourceRevision、executableSHA256、spacesWorkerSHA256、physicalConsole、cleanup；每条 observations 对应实际观测的 status 及同组 raw 路径。连续选择项还记录七种 measurements 样本。原始证据需要能复核各结论及实测条件。
- 先完成当前候选适用的实体、模块和按 101 自动更新的安装升级资格。预发布检查允许官网实物下载一项待回读。发布后完成回读及完整 GO，才准备新条目的签名 appcast。正式通道保持 `https://nearpane.com/updates/nearpane/appcast.xml`。
