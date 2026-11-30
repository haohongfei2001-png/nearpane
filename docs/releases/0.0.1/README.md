# Nearpane 0.0.1（104）发行准备

**当前为 HOLD。** 分支为 `feature/0.0.1-experience-v23`，PR #35；正式基线仍为 0.0.0（101）。103 的签名包和已公开模块资源保持冻结；实际使用发现紧凑截图操作格被旧附加反馈覆盖，修复后以 104 的新源码、新包继续验收。本页不把 103 的收据改标为 104 正式资格。原生进展集中在[本轮验收记录](../../verification/0.0.1/STATUS.md)，拟发布文案见 [RELEASE_NOTES.md](RELEASE_NOTES.md)。

## 已核对的发行关系

| 项目 | 104 的目标 | 历史保护 |
| --- | --- | --- |
| Host 身份 | `com.holdsnow.nearpane.alpha`，0.0.1（104） | 沿用正式应用及更新身份 |
| Host Release | `nearpane-v0.0.1` | 不改 `nearpane-v0.0.0` 及其 DMG / ZIP |
| 模块 Release | `nearpane-modules-0.0.1-104` | 不改已公开 100 / 101 / 103 tag、目录或资源字节 |
| 新模块 | `Nearpane-0.0.1-104-lyrics.zip`、`Nearpane-0.0.1-104-riftlet.zip`、`OfficialModules.json` | 音乐预装；截图按需真实下载 |
| 官网 | `website/release.json` 指向新版本的精确 DMG | 准备阶段继续提供已正式发行的 101 |
| 自动更新 | `https://nearpane.com/updates/nearpane/appcast.xml` | 沿用原公钥与 Keychain 账户；正式推送前保留 101 feed |

[`public-release.py`](../../../scripts/public-release.py) 从 `Resources/Info.plist` 读取版本，104 会生成新包及新目录。`--reuse-modules-from`、`--reuse-riftlet-from` 是特定历史 tag 的冻结资源恢复入口，**104 不传这两个参数**。已有 101 / 103 截图资源的离线升级兼容由 `OfficialModules.swift` 处理，只接受两份固定历史摘要、版本、manifest 及原 Developer ID 签名；新下载仍须通过 104 目录校验。103 模块 Release `463814598` 保持原字节，音乐模块从 104 随包资源正常更新。原有模块删除标记、选择、排序和用户资料必须在升级中保留。

本轮修复了旧干净安装驱动硬编码 0.0.0 的缺口。`public-000-install-smoke.py` 和原生 `public-000-session.swift` 现在共同绑定当前版本、构建号、冻结源码、Host 摘要及完整签名；文件名保留以兼容现有 workflow 入口。工作流仍只产出工程候选，不能签发正式包。

## 依赖与本轮检查状态

- 构建与签名：Apple 芯片、macOS 26、原生 Swift / Xcode 工具链；已有 Developer ID Application 私钥，团队 `ZB9D4T66QB`。`installed-product` 选择该团队的唯一有效签名身份；有多个身份时使用已授权证书的完整 SHA-1。
- 公证：既有且可用的 `notarytool --keychain-profile`。本次源码审查没有读取凭据或验证 Mac 上的可用状态；使用原有配置，不重新生成密钥。
- 更新签名：[`nearpane-update-channel.json`](../../../Dependencies/nearpane-update-channel.json) 的 `com.holdsnow.nearpane.updates` Keychain 账户及固定公钥；Sparkle 2.10.1 发布工具原始归档，16,346,336 字节，SHA-256 `1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27`。工具目录必须与该归档内容一致。
- 发布：该仓库的 Release 写入权限及 `main` 的 GitHub Pages 部署权限。官网现有工作流是 `publish-nearpane-website.yml`，不需要引入其他部署平台。
- 2026-11-30 离线检查：`test-public-release.py` 12 项、`test-update-appcast.py` 9 项、`test-update-runtime.py` 7 项、`test-public-install-smoke.py` 4 项全部通过。这 32 项只验证拒绝门禁与身份绑定；没有执行 Mac 签名、公证、实际安装或真实自动更新。
- 103 已有单独绑定源码和原始文件的签名、公证及原生证据；104 的构建、安装及受本次变更影响的业务验收待执行。未改动行为可按增量规则引用原证据及其范围，不能把旧收据改标为新候选 PASS。

## 现有命令入口

以下命令是发行负责人在相应门禁通过后执行的入口；本页的准备工作没有执行发布。所有产物目录必须为空且独立，冻结后不重新签名或覆盖。`source_sha` 必须是实际受测并构建候选的完整提交。

### 1. 冻结源码，构建签名包

本分支每次迭代先运行 `experience-v23.yml` 的增量原生验收。它通过后，对冻结提交显式运行完整候选流程；只有该流程通过并生成精确原生成品，才进入以下签名步骤：

```bash
gh workflow run public-release-000.yml --repo haohongfei2001-png/nearpane \
  --ref feature/0.0.1-experience-v23 -f validation_mode=candidate
```

```bash
source_sha="$(git rev-parse HEAD)"
candidate="$PWD/build/public-0.0.1-104"
NEARPANE_PUBLIC_SIGNING_IDENTITY=installed-product \
  bash scripts/build-public-release.sh "$candidate"
```

该入口要求受版本控制的输入干净，并核对原生输入封存的源码身份。也可使用同一提交的 CI `Nearpane-0.0.1-104-native-build-input`：先校验下载的归档 SHA、`native-input.json` 和源码，再执行以下替代入口，不能同时重复打包：

```bash
python3 scripts/public-release.py prepare PATH_TO_NATIVE_INPUT/Nearpane.app \
  "$candidate" --identity installed-product
```

### 2. 公证、票据与 Gatekeeper

```bash
python3 scripts/public-release.py notarize "$candidate" \
  --keychain-profile EXISTING_APPROVED_PROFILE --identity installed-product
python3 scripts/public-release.py verify "$candidate/Nearpane.app" --distribution
xcrun swiftc -parse-as-library scripts/acceptance/public-000-session.swift \
  -o "$candidate/install-session-check"
```

将 `EXISTING_APPROVED_PROFILE` 替换为既有 Keychain profile 名称。公证入口提交音乐原生模块、Host 和最终 DMG，保存 Apple 收据，贴票后重新计算最终 ZIP / DMG 校验值，并只读挂载验证 DMG 中的 App。Riftlet 是签名资源包，不假称可单独贴票的原生应用。编译安装助手不代表安装验收。

### 3. 精确候选的干净安装与增量业务验收

把最终 DMG 放入**新建的** `nearpane-engineering-0.0.1-104-…` 私有草稿（draft + prerelease），记录 Release ID、DMG asset ID、最终 SHA 和源码。保留旧工程草稿及其资料，不把旧草稿直接转公开。然后执行现有 smoke 入口：

```bash
gh workflow run public-release-000.yml \
  --repo haohongfei2001-png/nearpane --ref feature/0.0.1-experience-v23 \
  -f validation_mode=installation-smoke \
  -f engineering_release_id=EXACT_DRAFT_ID \
  -f dmg_asset_id=EXACT_DMG_ASSET_ID \
  -f dmg_sha256=EXACT_FINAL_DMG_SHA256 \
  -f expected_source="$source_sha"
```

烟测验证签名、公证、正常首启、正常退出及重启保留，不覆盖音乐、截图和浏览器附加。其余真实验收按实际变更增量执行；关键视觉留存 WindowServer 原生画面和动画关键帧。最终 `acceptance.json` 顶层绑定本次源码及签名 Host 可执行文件 SHA；每个证据记录真实范围和文件 SHA。

新 104 模块应从冻结候选以新资源 tag 发布并匿名回读相同字节，之后才可验真实下载／删除／重新下载。资源 Release 资产白名单只有上述两个 ZIP 和 `OfficialModules.json`；它不表示 Host 已可正式发行。既有 101 / 103 资源在 104 继续使用的路径也须核验。只读音乐观察器 `observe-public-music.py` 对本候选须显式传 `--build 104`；默认 103 保留旧收据的复查入口。

### 4. 发行门禁与公开新 Host

```bash
python3 scripts/public-release.py gate "$candidate" \
  --acceptance PATH_TO_REAL_ACCEPTANCE/acceptance.json --prepublish
```

现行门禁共 18 项；只有 `website_download_readback` 允许在这里为 `NOT_RUN`，结果为 `READY_FOR_PUBLIC_READBACK`，不是 GO。`application_automatic_update` 必须已有绑定本次最终包的真实升级证据：下载／验证、正常退出安装、重开、原有资料与模块选择保留。历史 101 的工程前驱升级记录不证明 101→104。生产 feed 准备器不是私有预发布升级测试工具；不能为了补验收先把未通过的 104 推给已有用户。

受测产品代码合入 main 后，新 Host Release 的 target 及 tag 必须精确指向冻结 `source_sha`。不要因文档或证据提交改变而重建候选。仅上传最终 DMG / ZIP；不使用 `--clobber`，不公开 `.pre-staple`、未公证包、私有升级夹具或个人资料。`RELEASE_NOTES.md` 的草稿提示须在最终资格确认后移除。

```bash
gh release create nearpane-v0.0.1 \
  "$candidate/Nearpane-0.0.1-104-arm64.dmg" \
  "$candidate/Nearpane-0.0.1-104-arm64.zip" \
  --repo haohongfei2001-png/nearpane --target "$source_sha" \
  --title "Nearpane 0.0.1（104）" --latest=false \
  --notes-file docs/releases/0.0.1/RELEASE_NOTES.md
```

官网仅替换本版必要的下载清单、发行说明与帮助文案，保留既有设计。`release.json` 先填写真实 `READY_FOR_PUBLIC_READBACK`、精确 source / DMG / 校验值及限定兼容范围；通过现有 Pages workflow 发布后，从官网真实下载并核对最终字节，再补 `website_download_readback`。

### 5. 最终 GO 与签名自动更新

```bash
python3 scripts/public-release.py gate "$candidate" \
  --acceptance PATH_TO_REAL_ACCEPTANCE/acceptance.json
python3 scripts/prepare-update-appcast.py \
  --tools-dir PATH_TO_PINNED_SPARKLE/bin \
  --tools-archive PATH_TO_PINNED_SPARKLE_ARCHIVE \
  --candidate "$candidate" --acceptance PATH_TO_REAL_ACCEPTANCE/acceptance.json \
  --output "$candidate/production-appcast"
```

[套件准备器和工作流](../../../.github/workflows/public-release-000.yml) 的 `000` 文件名仍可沿用；包名、模块 tag、artifact 名称及 feed build 均读取当前 Info.plist。`prepare-update-appcast.py` 重新执行门禁、校验 App / ZIP 完全一致、检查正式 Release 与 tag 指向，并匿名下载核对已公开的 ZIP，才会使用既有 Keychain 签新 feed。它不上传文件。成功后只将生成的 `appcast.xml` 原字节替换到 `website/updates/nearpane/appcast.xml`，把已取得 GO 的官网清单一并交给现有 Pages 发布；回读线上 feed 的 SHA / 签名及 104 enclosure。不能手工修改签名 XML、撤换公钥或清空 101 feed 来提前发布。

最后保留 101→104 的实际用户更新结果、启动后身份、资料及设置对照；如果预发布升级证据只覆盖工程前驱，须明确记录其范围，不能据此冒称正式 101 的生产通道已验证。

## 复用既有私有升级夹具

已只读核对原 Mac 脚本：旧 build 100 的编译成果可以复用，但其已签名 `seal-*` App 内绑定的是会到期的 GitHub Draft 重定向 URL。旧 URL 失效后，原流程要求 `--seal-only` 为新的 URL 重签、公证并贴票；不重新编译。不能修改已签名 App 的 Info.plist 后沿用旧公证结论。正式 101 的生产 feed 始终不改。

[`stage-private-upgrade-103.py`](../../../scripts/acceptance/stage-private-upgrade-103.py) 保留原文件名和 103 默认值，本候选显式传 `--target-build 104`。默认只读检查冻结 ZIP 和原脚本固定摘要；加 `--stage` 仅生成两个目标改为 104 的私有 feed 工具副本及 `commands.json`，不会执行其命令、签名、上传、启动或访问个人 profile：

```bash
python3 -B scripts/acceptance/stage-private-upgrade-103.py \
  --legacy-acceptance "$HOME/Library/Caches/NearpanePublicAcceptance/automatic101-51e81b8/acceptance" \
  --candidate "$candidate" --target-build 104 --release-id EXACT_104_PRIVATE_DRAFT_ID \
  --target-asset-id EXACT_104_ZIP_ASSET_ID \
  --output /private/tmp/nearpane-auto-update-20261129/acceptance/upgrade104-tools-UNIQUE
```

`--stage` 后仍由发行负责人逐条执行计划：准备新私有 feed，再复用原 `build100-update-baseline.py --seal-only --run upgrade-001`。该脚本继续验证原 51e 源码、原 101 冻结输出及 `prepared` 摘要，依赖原临时目录仍存在；每次生成新的 `seal-*`，同时更新原 run 的 current 指针。旧 `seal-*` 与其原始收据保留。原 notary profile 为 `Riftlet-Notary`，工具目录为 `/private/tmp/nearpane-auto-update-20261129/sparkle-tools-2.10.1/bin`。这些是已读脚本的配置，不代表本轮已执行成功。

原 `prepare-personal-upgrade.py` 硬编码旧 7f 的运行身份，原 `seal-and-launch-upgrade.py` 硬编码 101 资产并会启动 App；不得直接重跑。发行负责人需先核验当前 Host 的 PID／世代／路径／签名并正常退出，确认无 Host 且可独占原 writer 锁后，在首次 104 启动前备份并核对清单，另存偏好快照。只在新工程运行副本中安装 104，保留 `/Applications/Nearpane.app` 原 101。备份用于审计和故障恢复，不在业务验收后整体回滚 profile；仅对明确由测试修改的模块容器及配对收据、删除标记和已登记设置逐项按 B/A/C 比较恢复。队列、文件、歌词等个人资料、active/profile.version、原 writer.lock inode 和未知变化保留。偏好键默认无恢复授权，不能仅因当前值等于测试后值就改回。正式 101→104 留待生产发布后补验。
