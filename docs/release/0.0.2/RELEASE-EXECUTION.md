# Nearpane 0.0.2（107）最小发行执行清单

**当前发行结果见 [README](README.md) 与 [准确成品裁决](release-verification.json)。下文保留为历史执行模板，不是重新签封或重复验收的待办。** 正式107冻结于 `3abb28f259099eefddf652243bab1ba4a6e30c74`；本轮复用已经公开的107模块原字节，来源为 `67dbc199de948c3a7a1b02cb0b0223470856b3ef` 的原签名候选。下文当时的标签404、未提交公证、首次生成模块及旧现场路径均只描述其注明的历史阶段，不可用于覆盖现有资源。未变化路径按明确范围继承；本轮没有为重复生产105→107路线而降级或替换共享Mac。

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
| 现有正式安装 | `/Applications/Nearpane.app`，0.0.1（105），源码 `530027fb992a1f756993a199c39c6441d1095805`。发行负责人随后已确认 PID 68771 正常退出；Chrome 原 1470×923 几何经实际 AX 与 CG 读回。保留原避让启用意图，107 接续时恢复并验证；当前不为排练重开日常 105。 |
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
# Draft tags can return 404 through the published-release-by-tag API. The
# release-aware CLI resolves the authenticated draft; never create it twice.
NP_DRAFT_ID="$(gh release view "$NP_ENGINEERING_TAG" --repo "$NP_REPO" --json databaseId --jq '.databaseId')"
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

### 5.1 保留真实更新链，使用全新资料

**私有 feed 和私有 App 路径本身不隔离资料。不要让工程 100 打开已经由 105 使用的日常资料，也不把日常资料复制给 100 作为这次排练的默认输入。** 本轮使用全新、当前用户所有且权限为 0700 的独立 home，通过 Launch Services 的单次 `CFFIXED_USER_HOME` 环境打开精确私有 App。普通 `HOME` 不改；105 的正式安装原件、日常 profile、恢复 journal 和偏好清单独立保留。

已核对 100 母源 `51e81b81f07c683ff26b2f68cb7abdf07932e38e`、正式 105 源 `530027fb992a1f756993a199c39c6441d1095805` 与本次工作源 `e089ffb3df1af6316f292458a0f6d9882742a09e`。以下 Git blob 在三者中逐项相同：

| 文件 | 相同的 Git blob |
| --- | --- |
| `Sources/NearpaneHost/ApplicationUpdater.swift` | `8a6951ed2fb2b2675f6a5e14f5d75e03a5e1eded` |
| `Sources/NearpaneHost/EmbeddedUpdateUserDriver.swift` | `bd6541d3b174cac8a1b20e536654ec864b3cd174` |
| `Sources/NearpaneCore/ApplicationUpdatePolicy.swift` | `428d7f5e506412252ef7d52efa157a48c671d8c0` |
| `Dependencies/update-runtime.json` | `a2b7ec4580ae409caf9785dd8724fb7fb6ee373f` |
| `Dependencies/nearpane-update-channel.json` | `777d1a0ee615fd5eef41067eaa5d503cc69f8979` |

工程 100 另有原先已经封印的私有 feed 选择补丁，不是公开 100 的原始二进制。上述同源证据支持复用现有基线验证 **真实 Sparkle 下载、原公钥验签、退出安装及准确 107 成品**，无需为相同更新引擎重编一个 105 私有基线；它不证明 105 资料迁移，也不等于生产 105→107。原签公开 105 的 feed URL 编译固定，且 delegate 强制使用该值；不能靠改 `SUFeedURL` 默认值或改已签 App 的 Info 切到私有 feed。

正常 Host 从 Foundation `Application Support` 打开 `CandidateProfile`，因此独立 home 不需要改 App、重签 App 或启动 DEBUG 夹具。`NativeAcceptanceSession` 会禁用网络更新且绑定原可执行文件，不用于真实更新排练。现有 `scripts/acceptance/native-spaces/installed_profile.py` 提供了同类 Launch Services／writer.lock 入口，但它硬编码 `/Applications/Nearpane.app` 并要求语音库存在；**不要原样运行这个旧 R4 wrapper**。公开版允许语音和截图数据库延迟初始化，资料归属以实际 root、writer.lock、index、generation、marker 及 Host 身份核对，不能从 `Voice/Saytile.sqlite` 是否存在推断。

### 5.2 已预检的 home 与最小启动命令

发行负责人已准备 `/private/tmp/nearpane-v002-upgrade-home.yRPNrW`，路径另存于当前 Mac checkout 的 `build/experience-v24/private-upgrade-home.txt`。仅用 Foundation 实测：`NSHomeDirectory` 与 `Application Support` 指向该独立 home，普通 `HOME` 仍是 `/Users/hhf`；profile root 尚不存在。`ProfileLease.checkPath` 使用的 `standardizedFileURL.path == resolvingSymlinksInPath().path` 对 root、support、Library、home 及祖先逐级通过。Foundation 返回 `/tmp/...` 是正常系统别名；外部观察统一规范化路径或比较实际文件身份，不把 `/tmp` 与 `/private/tmp` 的文本差异误判为越界，也不为任意符号链接放宽宿主检查。

以下命令在同一发行 shell 中使用第 1 节变量。若重新排练，应新建另一份 0700 home、重新执行同样的 Foundation 路径预检并更新路径文件；不能让 100 再次打开已升为 107 的排练资料。

```sh
umask 077
NP_UPGRADE_HOME="$(cat "$NP_SOURCE/build/experience-v24/private-upgrade-home.txt")"
NP_UPGRADE_APP="$(python3 - "$NP_LEGACY/build100-update-baseline-upgrade-001/engineering-baseline.json" "$NP_UPGRADE/feed/feed-url.txt" "$NP_UPGRADE_HOME" <<'PY'
import hashlib, json, os, pathlib, plistlib, stat, sys
receipt = pathlib.Path(sys.argv[1]).resolve(strict=True)
record = json.loads(receipt.read_bytes())
app = pathlib.Path(record['app']).resolve(strict=True)
assert app.parent.parent == receipt.parent and app.parent.name.startswith('seal-')
assert record['build'] == 100 and record['version'] == '0.0.0'
assert record['notarization'] == 'Accepted' and record['staple'] == 'VALID'
assert record['gatekeeper'] == 'ACCEPTED_NOTARIZED_DEVELOPER_ID'
feed = pathlib.Path(sys.argv[2]).read_text().strip()
assert hashlib.sha256(feed.encode()).hexdigest() == record['feedSHA256']
info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
assert info['CFBundleVersion'] == '100' and info['NearpaneEngineeringFixture'] is True
assert info['SUFeedURL'] == feed
assert hashlib.sha256((app/'Contents/MacOS/NearpaneHost').read_bytes()).hexdigest() == record['signedHostSHA256']
home = pathlib.Path(sys.argv[3]).resolve(strict=True)
assert home.parent == pathlib.Path('/private/tmp') and home.name.startswith('nearpane-v002-upgrade-home.')
assert home.is_dir() and home.stat().st_uid == os.getuid() and stat.S_IMODE(home.stat().st_mode) == 0o700
assert not (home/'Library/Application Support/Nearpane Alpha Profiles').exists()
print(app)
PY
)" || exit 1
test -z "$(pgrep -x NearpaneHost || true)" || exit 1
/usr/bin/codesign --verify --deep --strict "$NP_UPGRADE_APP" || exit 1
```

下面的 shell 函数只核对实际进程和资料归属，并保存私有现场收据；不创建另一套 profile 或更新协议。启动后立即调用，只有真实 lock 和精确 App 匹配才继续操作 UI。

```sh
np_upgrade_profile_pid() {
  python3 - "$NP_UPGRADE_APP" "$NP_UPGRADE_HOME" "$1" <<'PY'
import json, pathlib, subprocess, sys, time, uuid
app, home = (pathlib.Path(p).resolve(strict=True) for p in sys.argv[1:3])
root = home/'Library/Application Support/Nearpane Alpha Profiles'
lock = root/'writer.lock'
deadline = time.monotonic() + 20
while time.monotonic() < deadline:
    rows = subprocess.check_output(['/bin/ps','-axo','pid=,comm='], text=True).splitlines()
    pids = [int(parts[0]) for row in rows if len(parts := row.strip().split(None,1)) == 2
            and pathlib.Path(parts[1]).name == 'NearpaneHost'
            and pathlib.Path(parts[1]).resolve() == app/'Contents/MacOS/NearpaneHost']
    if len(pids) > 1:
        raise SystemExit('More than one Host at the exact private App path')
    if pids and lock.is_file():
        pid = pids[0]
        held = subprocess.run(['/usr/sbin/lsof','-a','-p',str(pid),'-t',str(lock)], capture_output=True, text=True)
        if held.returncode == 0 and held.stdout.strip() == str(pid):
            fds = subprocess.check_output(['/usr/sbin/lsof','-a','-p',str(pid),'-Fn'], text=True).splitlines()
            writers = {pathlib.Path(s[1:]).resolve() for s in fds if s.startswith('n/') and s.endswith('/writer.lock')}
            assert writers == {lock.resolve()}, 'Host also owns another profile writer.lock'
            index = json.loads((root/'profile-index.json').read_bytes())
            active = index['active']; assert index['format'] == 1 and str(uuid.UUID(active)) == active
            generation = root/'generations'/active
            assert generation.resolve().parent == (root/'generations').resolve()
            assert (generation/'profile.version').read_bytes() == b'Nearpane P5.3\n'
            json.loads((generation/'Nearpane/host-configuration.json').read_bytes())
            result = dict(pid=pid, app=str(app), profileRoot=str(root), generation=active,
                          exactPrivateWriterLock=True, otherProfileWriterLocks=False)
            (home/('profile-lock-'+sys.argv[3]+'.json')).write_text(json.dumps(result,indent=2)+'\n')
            print(pid); break
    time.sleep(0.1)
else:
    raise SystemExit('No exact private Host/profile binding; do not continue update actions')
PY
}
/usr/bin/open -g -n --env "CFFIXED_USER_HOME=$NP_UPGRADE_HOME" "$NP_UPGRADE_APP" --args --background || exit 1
NP_UPGRADE_PID="$(np_upgrade_profile_pid 100)" || exit 1
/private/tmp/nearpane-v001-private/final-observers-l8xwzgh3/public-000-session \
  inspect "$NP_UPGRADE_PID" > "$NP_UPGRADE_HOME/private100-live.json"
```

最后一条使用此前已核对的进程观察 helper；执行前确认文件仍在且 SHA-256 为 `f9d2ca1c7069eb525227a97c6575a9638dc24c9ce37cc996249d0a7fe8bc6c5a`。检查回执中的真实 PID 出生时间、规范化 bundle 路径和 live CDHash 与本次原签工程基线一致。归属核对失败时先记录实际状态并正常退出该绑定进程，不能继续点击更新、换资料或强杀。不要执行硬编码旧来源、资产和 CDHash 的 `seal-and-launch-upgrade.py`／`prepare-personal-upgrade.py`。

### 5.3 退出时安装，显式以同一 home 重开

继续沿正常 UI **检查更新 → 下载 → 退出时安装 → 正常退出**。保留实际画面、下载与验签结果；让真实 Sparkle 替换这个私有 App 路径，不以手工复制候选代替安装。排练资料只使用本次自有内容；前后核对 private root/index/generation、这些内容及偏好，日常 105 的资料另行核对保持。

**本轮不要选择“现在安装并重新打开”。** 已核对固定 Sparkle 2.10.1 源码 `ab7d71291238df6e0492143b120c9b696a35f603`：[installer agent](https://github.com/sparkle-project/Sparkle/blob/ab7d71291238df6e0492143b120c9b696a35f603/InstallerLauncher/SUInstallerLauncher.m) 由 user launchd 启动，没有传递 home 环境；[relaunchApplication](https://github.com/sparkle-project/Sparkle/blob/ab7d71291238df6e0492143b120c9b696a35f603/Sparkle/InstallerProgress/InstallerProgressAppController.m) 只调用 `NSWorkspace.openURL`。宿主也没有接管该环境。因此初次隔离启动不保证 Sparkle 自动重开仍用同一 home；不修改全局 launchd 环境，不打补丁到已签 App 来绕过。

实际退出并完成替换后，先确认没有 Host 仍运行、磁盘上的版本确为 0.0.2（107）且 source 为 `$NP_SOURCE_SHA`，再对照候选原始报告核对完整 bundle/executable 摘要、原签、公证及 Gatekeeper。随后显式以同一 home 普通重开：

```sh
test -z "$(pgrep -x NearpaneHost || true)" || exit 1
python3 scripts/public-release.py verify "$NP_UPGRADE_APP" --distribution \
  > "$NP_UPGRADE_HOME/private107-package.json" || exit 1
python3 - "$NP_UPGRADE_APP" "$NP_CANDIDATE/package-verification.json" "$NP_UPGRADE_HOME/private107-package.json" "$NP_SOURCE_SHA" <<'PY'
import json, pathlib, plistlib, sys
candidate, installed = (json.loads(pathlib.Path(p).read_bytes()) for p in sys.argv[2:4])
assert candidate['sourceRevision'] == sys.argv[4]
assert all(installed[k] == candidate['app'][k] for k in
           ('bundleIdentifier','version','build','executableSHA256','bundleTreeSHA256'))
info = plistlib.loads((pathlib.Path(sys.argv[1])/'Contents/Info.plist').read_bytes())
assert info['NearpaneSourceRevision'] == sys.argv[4] and info['NearpaneSourceState'] == 'clean'
PY
test "$?" -eq 0 || exit 1
/usr/bin/open -g -n --env "CFFIXED_USER_HOME=$NP_UPGRADE_HOME" "$NP_UPGRADE_APP" --args --background || exit 1
NP_UPGRADE_PID="$(np_upgrade_profile_pid 107)" || exit 1
/private/tmp/nearpane-v001-private/final-observers-l8xwzgh3/public-000-session \
  inspect "$NP_UPGRADE_PID" > "$NP_UPGRADE_HOME/private107-live.json"
```

比较两份 `profile-lock-*.json`，要求同一 private root 和 generation、真实新进程、精确 107 签名；若只核对空资料，结论也仅限空资料和所创建的本次内容。记录名称为 **私有工程 100→107／真实退出安装／同 home 受控普通重开**，不声称自动 relaunch、105 用户资料迁移或生产 feed 已通过。第 7 节的真实生产 105→107 仍必做。

105 的正常退出已由负责人确认；这不代替 107 对原避让启用意图和真实恢复体验的验证。若新公证候选只能通过 DEBUG 夹具，真实音乐、实际截图提交、拖入与删除、浏览器附加、全屏切换及恢复仍按增量清单取证。`observe-public-music.py` 已支持显式 `--version 0.0.2 --build 107`，其结果 `OBSERVED_NOT_QUALIFIED` 由人工结合真实画面和操作评审。

## 6. 原有 17 项预门禁与正式 Host Release

在 `$NP_ACCEPTANCE` 填入真实本轮证据及限定继承原件：格式、source SHA、Host executable SHA 必须匹配；证据是 receipt 目录树内的非链接文件，保存真实 SHA。仅 `website_download_readback` 可以为 `NOT_RUN`；除下述唯一限定范围外，其余检查包括实际私有更新循环均须 `PASS`。禁止复制 105 全 PASS 后只改版本号。

**检查结果与发行裁决分开记录。** 仅 `system_screenshot_collection` 尚缺本人实物触控板主观手感确认时，可在保留 `status=PARTIAL` 和原始证据的条目中，记录 `acceptedLimitation`：`scope` 必须为 `physical_trackpad_subjective_feel`，`rationale` 具体说明已有证据、未覆盖范围与接受理由，`decidedBy` 具名记录作出质量裁决的人员或负责角色。本人跳过操作不等于通过或批准发布。任何已确认的功能失败仍为 `FAIL` 并阻断，尚在复现的行为问题不能直接归为主观确认缺口；其他检查、签名、公证、源码身份、证据和成品哈希要求不变。此机制本身不批准当前候选。

此阶段的更新证据明确限定为已实际执行的私有工程 100→107；普通 107 的重开、资料保留和受控旧模块安装状态离线沿用也须已有真实结果。生产 105→107 依赖尚未发布的新 feed，因此在第 7 节最后单列，不能提前宣称已通过或用它形成循环前置条件。

```sh
python3 scripts/public-release.py gate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE" --prepublish
```

核验成功后产生 `release-readiness.json` / `READY_FOR_PUBLIC_READBACK`。若使用上述限定裁决，检查仍为 **16 PASS / 1 PARTIAL / 1 NOT_RUN**，报告的 `realProductAcceptance` 为 `ACCEPTED_WITH_LIMITATION`，并列出 `acceptedLimitations`，不改写为全部通过。将同一源成果合入 main，保留原 source commit 和全部候选原字节。随后创建并发布正式 Host；notes 使用已经完成的限定结论，发布前重读 draft 元数据与各资产 digest。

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
2. 匿名完整下载官网指向的 DMG、正式 ZIP/模块，并比对哈希；读取实际 canonical HTML、JS、manifest，核对版本/固定下载绑定。保存新 `website_download_readback` 通过证据，更新 acceptance 后执行下方不带 `--prepublish` 的 gate，依据 18 项真实结果形成 `GO` 发行裁决。全部检查通过时为 **18 PASS**；若保留第 6 节的限定裁决，则为 **17 PASS / 1 PARTIAL**，报告仍为 `ACCEPTED_WITH_LIMITATION` 并保留具体接受项，不能宣称全部验收通过。这份首次网站证据只覆盖 READY 页面及已公开成品；新 feed 尚未发布，其原字节回读留至第 4 步，不能提前计为完成。
3. 在已公开准确 Host ZIP 的前提下生成唯一新 feed（命令如下）。它会重新跑 prepublish gate、匿名读取正式 Host ZIP、验证原始 Sparkle 工具、沿用 Keychain 原账户签名并验证 feed/archive。输出只是准备结果，尚未部署。
4. 将 manifest 改为 `GO`，复制生成的 **原始** `appcast.xml` 到 `website/updates/nearpane/appcast.xml`，保存 `appcast-verification.json` 与绑定最终 GO 的发布记录；发行说明如实保留已接受的限制，不把 `GO` 等同于全部检查通过，再提交 main。不能手工改写签名 XML。等待对应 Pages 部署完成，再匿名回读 manifest、页面、feed 与公开完整资产，和待发布原字节逐一相等。
5. 正常退出本轮私有 107，确认其写入和更新任务结束；此时生产 feed 已放行，再普通启动正式安装位置的 105，核对它实际持有原日常资料锁，不携带私有 home。走真实生产检查→下载→正常退出安装→普通重新打开。保存新的 105→107 收据、原生画面、bundle/executable/live identity 与前后资料清单；原全屏开关、模块停用/删除选择和更新偏好保留。没有实际等到 24 小时定时触发，就不声称验证过定时触发。

```sh
python3 scripts/public-release.py gate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE"
python3 scripts/prepare-update-appcast.py \
  --tools-dir "$NP_TOOLS" --tools-archive "$NP_TOOLS_ARCHIVE" \
  --output "$NP_FEED" --candidate "$NP_CANDIDATE" --acceptance "$NP_ACCEPTANCE"
node website/tests/release.test.mjs
```

静态网站测试必须在包含 `website/assets` 的完整 checkout 执行；当前 Linux 开发 checkout 对该目录启用了 sparse 排除，直接测试会因文件缺失失败，这不是线上资源丢失。网站改动不改产品源码身份，发行索引应分别记录源 SHA、网站提交、Pages run、Release/asset ID、feed SHA 和生产升级结果。[105 FINAL](../0.0.1/FINAL.json)、[两阶段官网读回](../0.0.1/website-readback-ready.json)、[原 feed 发布绑定](../0.0.1/rollout-authorization.json) 是现成结构参考，不是 107 证据。

## 8. 本轮尚未解除的发行条件

最终 source 仍须按最新已通过的真实结果冻结；V2.4 全屏、V2.3 桌面及新 CI 的具体状态以对应原始收据为准。GitHub Sparkle 618 过期重定向已加同一 pin 的一次重试，11 项工具测试通过。105 正常退出和 Chrome 原几何已由负责人完成回读；107 仍须恢复并验证原避让启用意图。增量清单中的实播、真实导入/删除/附加、新公证成品、隔离私有更新及后续生产 105→107 均不能由脚本准备工作代替。

107 的旧 Riftlet 101/103/105 兼容已经补齐精确资源白名单；当前没有要求公开 R4 或实验模块的前置门槛。遇到实际未通过项先修复该项并保留证据，不重跑无关历史矩阵，不修改现有门禁把缺失工作改成 PASS。
