# Nearpane 0.0.2（107）最小发行执行清单

**准备记录，当前不是发行许可或 PASS。** 本文只读核对了现有脚本、105 收据与授权 Mac；没有执行新签名、公证提交、安装、启动或发布。实际执行由发行负责人在相应条件满足后完成。产品验收范围见 [INCREMENTAL-ACCEPTANCE.md](INCREMENTAL-ACCEPTANCE.md)，不重复全部历史场景。

## 1. 已核实输入与仍需绑定的值

2026-12-01 只读观察：授权 Mac 为 Apple silicon，macOS 27.0（26A428），Command Line Tools 位于 `/Library/Developer/CommandLineTools`；Python、git、gh、node、xcrun、ditto 可用。

| 输入 | 已核实的值或范围 |
| --- | --- |
| Developer ID | `92B7E50A1D43D247EA7EA19A31DCA3E407435A42`，团队 `ZB9D4T66QB`，证书列表显示有效。 |
| 公证 profile | `Riftlet-Notary`；只读 `notarytool history` 成功，未提交 107。 |
| Sparkle 发布工具 | `/private/tmp/nearpane-auto-update-20261129/sparkle-tools-2.10.1/bin`。 |
| 发布工具归档 | `/private/tmp/nearpane-auto-update-20261129/Sparkle-2.10.1.tar.xz`，16,346,336 字节，SHA-256 `1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27`，与发布脚本 pin 相同。 |
| 更新签名账户 | `com.holdsnow.nearpane.updates`；`generate_keys --account … -p` 只读取得的公钥与 `Dependencies/nearpane-update-channel.json` 一致，不更换密钥。 |
| 现有正式安装 | `/Applications/Nearpane.app`，0.0.1（105），源码 `530027fb992a1f756993a199c39c6441d1095805`。观察时 PID 68771 仍运行；先前正常退出有两条待恢复记录，不能由隐藏窗口推断进程已退出。 |
| 107 标签 | 读取 `nearpane-v0.0.2` 与 `nearpane-modules-0.0.2-107` 的 Release API 均返回 404；执行时再读，不能据此跳过冲突检查。 |
| 旧私有基线 | `…/acceptance/build100-update-baseline-upgrade-001/prepared/Nearpane.app` 仍存在，版本 0.0.0（100），工程标记为真；只确认存在，未代替工具的完整 pin 检查。 |

在 Mac 的一个 shell 中绑定以下值。`<…>` 都是**未确定、必须替换的输入**，不是已有路径、ID 或已通过状态。源码仍在修复，不能把某次开发 HEAD 当最终候选。

```sh
NP_SOURCE='<Mac 上最终冻结 checkout 的绝对路径>'
NP_SOURCE_SHA='<最终 clean source 的完整 40 位 SHA>'
NP_REF='feature/0.0.2-experience-v24'
NP_REPO='haohongfei2001-png/nearpane'
NP_IDENTITY='92B7E50A1D43D247EA7EA19A31DCA3E407435A42'
NP_NOTARY='Riftlet-Notary'
NP_LEGACY='/private/tmp/nearpane-auto-update-20261129/acceptance'
NP_TOOLS='/private/tmp/nearpane-auto-update-20261129/sparkle-tools-2.10.1/bin'
NP_TOOLS_ARCHIVE='/private/tmp/nearpane-auto-update-20261129/Sparkle-2.10.1.tar.xz'
NP_CANDIDATE="/private/tmp/nearpane-public-0.0.2-107-${NP_SOURCE_SHA:0:12}"
NP_UPGRADE="$NP_LEGACY/upgrade107-tools-${NP_SOURCE_SHA:0:12}"
NP_ACCEPTANCE='<本次已完成验收 receipt 的绝对路径>/acceptance.json'
NP_FEED="/private/tmp/nearpane-feed-0.0.2-107-${NP_SOURCE_SHA:0:12}"
NP_RELEASE_NOTES='<按实际合格范围完成的本次发行说明文件>'
cd "$NP_SOURCE"
test "$(git rev-parse HEAD)" = "$NP_SOURCE_SHA"
test -z "$(git status --porcelain --untracked-files=all -- Package.swift Sources Products/LyricTile Engine Resources Dependencies scripts docs/release)"
test ! -e "$NP_CANDIDATE"
```

冻结前应已提交本版 [INSTALL.md](INSTALL.md)、[PRIVACY.md](PRIVACY.md)：`public-release.py prepare` 必须复制这两份文件。候选目录及现场收据放在源码之外；不要一边构建，一边修改冻结 checkout。正式标签应指向包内真实源码；合入 main 后也不能把 merge SHA 写成旧候选的构建 SHA。

## 2. 一次正式构建、签名与公证

当前 Mac 的 File Provider 目录会影响封包元数据，因此采用现有的本地私有输出入口。以下与 `build-public-release.sh` 的构建、prepare 路径一致，额外明确把 native staging 放在 `/private/tmp`。不使用 `--reuse-modules-from` 或 `--reuse-riftlet-from`：那些入口绑定既有旧 tag，107 新目录应生成自己的准确资源身份。

```sh
NP_BASE="$(mktemp -d /private/tmp/nearpane-candidate-base.XXXXXX)"
NEARPANE_FROZEN_SOURCE=1 bash scripts/build-app.sh release --prepare-candidate-base "$NP_BASE"
python3 scripts/public-release.py prepare "$NP_BASE/Nearpane.app" "$NP_CANDIDATE" --identity "$NP_IDENTITY"
python3 scripts/public-release.py notarize "$NP_CANDIDATE" --keychain-profile "$NP_NOTARY" --identity "$NP_IDENTITY"
python3 scripts/public-release.py verify "$NP_CANDIDATE/Nearpane.app" --distribution
```

执行环境不能启用 foundation-only、P0 diagnostic 或其他实验构建选项。若改用完整原生 CI 输入，可从同一 SHA 的 `Nearpane-0.0.2-107-native-build-input` artifact 取得 native App，再执行相同 `prepare`；必须先核对该 artifact 的原始 `native-input.json`、ZIP 大小/SHA 与包内 source，不能用另一 run 的 App。

`notarize` 负责原生歌词模块及 Host 的 Apple 提交、App staple、生成包含该 App 的最终 DMG、DMG 公证和 staple、Gatekeeper。Riftlet 是签名资源包，没有另一个可执行 staple 目标。成功条件是 `package-verification.json` 的 `DEVELOPER_ID`、`clean`、`ACCEPTED_APP_MODULE_AND_DMG`、`PASS`，并保留 `notary/` 原件。只上传完成 staple 后记录的正式 ZIP/DMG，保留 `.pre-staple` 和失败尝试作内部证据。

还须核对 107 实际 Riftlet ZIP 的资源与 [兼容比较](module-resource-compatibility.json) 的 14 文件映射一致；旧包的签名、manifest 原 min/max 不改写。确认公开包只保留 DesktopReader、OrdinaryWindowController、Automation 等正式 helper，既有 `verify` 必须通过；普通签名进程仍需实际观察原生全屏。

## 3. 固定工程草稿与干净安装

先建立独立工程 draft，供既有 CI 安装入口及私有 feed 使用。`nearpane-engineering-0.0.2-…` 前缀、draft/prerelease 状态和 target SHA 是安装脚本的硬校验。以下命令**仅在第 2 节成功后执行**，不要把工程 draft 当正式 Host Release。

```sh
NP_ENGINEERING_TAG="nearpane-engineering-0.0.2-107-${NP_SOURCE_SHA:0:12}"
printf '%s\n' '固定公证候选，产品增量验收尚未完成；不提供生产更新。' > "$NP_CANDIDATE/engineering-notes.md"
gh release create "$NP_ENGINEERING_TAG" \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-arm64.dmg" \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-arm64.zip" \
  --repo "$NP_REPO" --target "$NP_SOURCE_SHA" --draft --prerelease --latest=false \
  --title 'Nearpane 0.0.2 (107) engineering candidate' --notes-file "$NP_CANDIDATE/engineering-notes.md"
NP_DRAFT_ID="$(gh api "repos/$NP_REPO/releases/tags/$NP_ENGINEERING_TAG" --jq '.id')"
NP_DMG_ASSET_ID="$(gh api "repos/$NP_REPO/releases/$NP_DRAFT_ID" --jq '.assets[] | select(.name=="Nearpane-0.0.2-107-arm64.dmg") | .id')"
NP_ZIP_ASSET_ID="$(gh api "repos/$NP_REPO/releases/$NP_DRAFT_ID" --jq '.assets[] | select(.name=="Nearpane-0.0.2-107-arm64.zip") | .id')"
NP_DMG_SHA="$(shasum -a 256 "$NP_CANDIDATE/Nearpane-0.0.2-107-arm64.dmg" | cut -d ' ' -f 1)"
gh workflow run public-release-000.yml --repo "$NP_REPO" --ref "$NP_REF" \
  -f validation_mode=installation-smoke -f engineering_release_id="$NP_DRAFT_ID" \
  -f dmg_asset_id="$NP_DMG_ASSET_ID" -f dmg_sha256="$NP_DMG_SHA" -f expected_source="$NP_SOURCE_SHA"
```

从实际返回的 Actions run 核对 head SHA、结论及 `installation-smoke.json`；保留真实 run ID。该 job 在新 macOS runner 上安装精确 DMG、普通启动、退出及重开；不代替实播、截图附加或本机 105→107。需要完整 frozen-source release CI 时，同一 workflow 用 `-f validation_mode=candidate` 显式 dispatch 一次，避免为中间迭代重复完整构建。

## 4. 不可变模块资源与真实模块下载

新 Host 的 `OfficialModules.json` 固定指向 `nearpane-modules-0.0.2-107`。因此顺序是：**模块自身签名、原生模块公证和资源健康检查通过 → 发布准确模块资源 → 验证 Host 的真实下载/安装 → Host 全部门禁**。模块发布不表示 Host 已取得发行资格。

```sh
NP_MODULE_TAG='nearpane-modules-0.0.2-107'
printf '%s\n' 'Nearpane 0.0.2 (107) 固定官方模块资源；Host 的公开资格另由其发行门禁确认。' > "$NP_CANDIDATE/module-notes.md"
gh release create "$NP_MODULE_TAG" \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-lyrics.zip" \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-riftlet.zip" "$NP_CANDIDATE/OfficialModules.json" \
  --repo "$NP_REPO" --target "$NP_SOURCE_SHA" --draft --latest=false \
  --title 'Nearpane 0.0.2 modules (107)' --notes-file "$NP_CANDIDATE/module-notes.md"
gh release edit "$NP_MODULE_TAG" --repo "$NP_REPO" --draft=false --prerelease=false --latest=false
```

公开后匿名完整下载两份 ZIP，分别对照 `OfficialModules.json` 的 URL、字节数、SHA，以及原始模块签名/manifest；实际安装才计 Host 的下载门槛。**不使用 `--clobber`，不覆盖 101/103/105/107 固定 URL。** 若资源公开后发现必须重新封包的改动，保留原件并采用更高构建号重新冻结。

## 5. 私有 100→107 排练与正式进程增量

以下三个旧 helper 的 SHA 已在 Mac 逐字节核实，符合 `stage-private-upgrade-103.py` 内的 pins；直接使用 `$NP_LEGACY`，不要选 R4 的改写副本。原基线只 seal 已登记的 build100，不重新编译。

```sh
python3 scripts/acceptance/stage-private-upgrade-103.py \
  --legacy-acceptance "$NP_LEGACY" --candidate "$NP_CANDIDATE" \
  --target-version 0.0.2 --target-build 107 \
  --release-id "$NP_DRAFT_ID" --target-asset-id "$NP_ZIP_ASSET_ID" \
  --output "$NP_UPGRADE" --stage
```

确认新 `commands.json` 的 target SHA、ZIP 大小/SHA 和两个真实 asset ID。准备操作本身不签名、不启动，也不产生升级 PASS。随后由负责人执行文件内 `feedCommand`，紧接着 `sealOnlyCommand`；这是该工具给出的准确命令数组，避免复制短期签名 URL 到日志：

```sh
python3 - "$NP_UPGRADE/commands.json" <<'PY'
import json, subprocess, sys
plan = json.load(open(sys.argv[1]))
assert plan['targetVersion'] == '0.0.2' and plan['targetBuild'] == 107 and plan['baselineBuild'] == 100
for key in ('feedCommand', 'sealOnlyCommand'):
    subprocess.run(plan[key], check=True)
PY
```

`sealOnlyCommand` 使用 `--seal-only --run upgrade-001 --feed-url-file … --keychain-profile Riftlet-Notary --execute`。读取新的 `build100-update-baseline-upgrade-001/engineering-baseline.json` 取得新 `app` 路径及 seal/notary 收据；旧脚本的历史 `scope` 文本不改名冒充本轮 107 结果。超时则保留失败记录、另开新 feed/seal 尝试，不伪造 URL 有效期。

**私有 feed 和私有 App 路径并不隔离用户资料。** 该旧 Host 仍使用同一 bundle ID 和普通资料根。必须先让现有 105 正常退出、确认没有活动 Host/写入任务，并保存可核对的资料和偏好清单，再普通启动新 seal 的 build100。不能直接执行旧 `seal-and-launch-upgrade.py` 或 `prepare-personal-upgrade.py`：它们硬编码旧来源、资产、CDHash 和目录。新流程沿用已审查的正常 UI 检查→下载→退出时安装→正常退出→普通重新打开，真实结果必须为精确 107，独立核对资料/偏好、进程身份和签名。只换 Info 或复制 App 不能替代这个循环。

仍运行的 105 有两条待恢复记录，是当前明确阻塞项。不能强杀、清空 journal、替换运行中的 `/Applications/Nearpane.app`，也不能把私有 100 的成功记作生产 105→107。若新公证候选只能通过 DEBUG 夹具，真实音乐、实际截图提交、拖入与删除、浏览器附加、全屏切换及恢复仍按增量清单取证。`observe-public-music.py` 已支持显式 `--version 0.0.2 --build 107`，其结果 `OBSERVED_NOT_QUALIFIED` 由人工结合真实画面和操作评审。

## 6. 原有 17 项预门禁与正式 Host Release

在 `$NP_ACCEPTANCE` 填入真实本轮证据及限定继承原件：格式、source SHA、Host executable SHA 必须匹配；证据是 receipt 目录树内的非链接文件，保存真实 SHA。仅 `website_download_readback` 可以为 `NOT_RUN`；其余 17 项包括新的实际私有更新循环均须完成。禁止复制 105 全 PASS 后只改版本号。

```sh
python3 scripts/public-release.py gate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE" --prepublish
```

应产生 `release-readiness.json` / `READY_FOR_PUBLIC_READBACK`。将同一源成果合入 main，保留原 source commit 和全部候选原字节。随后创建并发布正式 Host；notes 使用已经完成的限定结论，发布前重读 draft 元数据与各资产 digest。

```sh
gh release create nearpane-v0.0.2 \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-arm64.dmg" \
  "$NP_CANDIDATE/Nearpane-0.0.2-107-arm64.zip" "$NP_CANDIDATE/SHA256SUMS" \
  --repo "$NP_REPO" --target "$NP_SOURCE_SHA" --draft --latest=false \
  --title 'Nearpane 0.0.2' --notes-file "$NP_RELEASE_NOTES"
gh release edit nearpane-v0.0.2 --repo "$NP_REPO" --draft=false --prerelease=false --latest=false
```

正式 tag 必须最终解析为 `$NP_SOURCE_SHA`，Release `target_commitish` 也须为该完整 SHA。准备 feed 的现有脚本会强制再次检查，不接受通用 `/latest`。`--latest=false` 避免干扰共享仓库的独立 LyricTile 通道。

## 7. 官网两阶段读回、原公钥 feed 与生产 105→107

官网通过 `.github/workflows/publish-nearpane-website.yml` 从 main 的 `website/` 发布到 GitHub Pages；没有另一个 Vercel 部署步骤。

1. 将 `website/release.json` 的版本/build/source、真实 publishedAt、固定 DMG URL/大小/SHA、六项有证据的 verification 与实际兼容范围写成 **`READY_FOR_PUBLIC_READBACK`**；更新本版帮助与发行说明。先保留生产 feed 的 105 原字节。提交合入 main 后，等待该提交的 Pages run 成功。
2. 匿名完整下载官网指向的 DMG、正式 ZIP/模块，并比对哈希；读取实际 canonical HTML、JS、manifest，核对版本/固定下载绑定。保存新 `website_download_readback` 证据，补全 acceptance 后执行下方不带 `--prepublish` 的 gate，取得真实 18 项 `GO`。
3. 在已公开准确 Host ZIP 的前提下生成唯一新 feed（命令如下）。它会重新跑 prepublish gate、匿名读取正式 Host ZIP、验证原始 Sparkle 工具、沿用 Keychain 原账户签名并验证 feed/archive。输出只是准备结果，尚未部署。
4. 将 manifest 改为 `GO`，复制生成的 **原始** `appcast.xml` 到 `website/updates/nearpane/appcast.xml`，保存 `appcast-verification.json` 与绑定最终 GO 的发布记录，再提交 main。不能手工改写签名 XML。等待对应 Pages 部署完成，再匿名回读 manifest、页面、feed 与公开完整资产，和待发布原字节逐一相等。
5. 对仍在正式安装位置的 105 走真实生产检查→下载→正常退出安装→普通重新打开。保存新的 105→107 收据、原生画面、bundle/executable/live identity 与前后资料清单；原全屏开关、模块停用/删除选择和更新偏好保留。没有实际等到 24 小时定时触发，就不声称验证过定时触发。

```sh
python3 scripts/public-release.py gate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE"
python3 scripts/prepare-update-appcast.py \
  --tools-dir "$NP_TOOLS" --tools-archive "$NP_TOOLS_ARCHIVE" \
  --output "$NP_FEED" --candidate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE"
node website/tests/release.test.mjs
```

静态网站测试必须在包含 `website/assets` 的完整 checkout 执行；当前 Linux 开发 checkout 对该目录启用了 sparse 排除，直接测试会因文件缺失失败，这不是线上资源丢失。网站改动不改产品源码身份，发行索引应分别记录源 SHA、网站提交、Pages run、Release/asset ID、feed SHA 和生产升级结果。[105 FINAL](../0.0.1/FINAL.json)、[两阶段官网读回](../0.0.1/website-readback-ready.json)、[原 feed 发布绑定](../0.0.1/rollout-authorization.json) 是现成结构参考，不是 107 证据。

## 8. 本轮尚未解除的发行条件

准备清单时：最终 source 尚未冻结；真实 V2.4 全屏进入前仍有失败在修复，V2.3 的旧双入口断言正在迁移；GitHub Sparkle 618 过期重定向已加同一 pin 的一次重试，11 项工具测试通过，新的 CI 结果待回读；105 正常退出恢复仍受阻。上述条件及增量清单中的实播、真实导入/删除/附加、新公证成品、生产升级不能由脚本准备工作代替。

107 的旧 Riftlet 101/103/105 兼容已经补齐精确资源白名单；当前没有要求公开 R4 或实验模块的前置门槛。遇到实际未通过项先修复该项并保留证据，不重跑无关历史矩阵，不修改现有门禁把缺失工作改成 PASS。
