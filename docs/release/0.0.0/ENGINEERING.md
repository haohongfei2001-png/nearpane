# Nearpane 0.0.0 — public packaging and evidence

This entry records the public build, not a new permanent development branch. The
final public decision is HOLD until the real-product receipt and the final signed
installer have passed. An engineering ZIP/DMG is never a substitute for a formal
Release.

## Identity and compatibility

- User-visible application: **Nearpane 0.0.0**, build **101**, `Nearpane.app`.
- Stable existing installation/TCC identity: `com.holdsnow.nearpane.alpha`,
  Developer ID team `ZB9D4T66QB`. The historical `alpha` suffix is retained to avoid
  silently replacing the system's permission identity. It is not the visible name.
- Build 101 follows engineering build 100 and historical 5.22 builds 90/91. Marketing versions 0.2.0
  and 5.22 described engineering history; they are not the first public release
  series. Existing preferences, module choices and personal data must be preserved.
- First package architecture: arm64. Deployment target is macOS 26.0; the public
  compatibility claim requires an actual matching native-system receipt. A newer
  Mac passing is not evidence for macOS 26 or Intel support.
- Tag: `nearpane-v0.0.0`. Independent `lyrictile-*` releases and their previous
  update feeds remain intact. The Host never uses repository-wide `latest`.
- Official module assets use the separate tag `nearpane-modules-0.0.0-101`.
  This resource-only prerelease is never marked latest and never contains the App
  or DMG. Its stable URLs permit real module-download acceptance before the Host
  is released to ordinary users.
- Updates in 0.0.0 are manual through `https://nearpane.com/#download`. The signed
  public Info.plist has `NearpaneUpdateMode=manual` and no Sparkle feed or public key.
  A later qualified updater can use the independent fixed Nearpane feed. Replacing
  the application from a later DMG retains the data; it does not require deleting
  Application Support.

## Actual downloadable module boundary

The Host retains shared UI/domain code. Downloaded resources are required at
runtime, verified before use, and actually removed when a module is deleted.

| Module | Stable registry ID | Signed module bundle | Essential payload | Installed on first use |
| --- | --- | --- | --- | --- |
| Music board | `com.holdsnow.nearpane.lyrictile` | `LyricTile.nearmodule`, signature ID `com.holdsnow.nearpane.module.lyrics` | MediaRemote native framework, real adapter script, notices and player metadata | Supplied in the application; installed without a network download |
| Screenshots and files | `com.holdsnow.nearpane.riftlet` | `Riftlet.nearmodule`, signature ID `com.holdsnow.nearpane.module.riftlet` | Riftlet browser adapter scripts/resources and pinned source notices | Download on request |

Both module bundles use `Contents/Resources` as their runtime resource root. The
Host's signed `Contents/Resources/OfficialModules.json` pins exact immutable URL,
archive name, SHA-256, byte count, module ID, signing bundle ID, Developer ID team
and accepted Host build interval. `Contents/Resources/BundledModules` contains only
the music module ZIP. No media helper or browser resource bundle remains at the
old Host resource path. A module's deleted personal data is not part of its module
package directory.

`NearpaneAutomation` is the existing private CPython helper for Host-owned profile
migration and basic window boundaries. It stays in the Host; it is not presented
as a fictitious Riftlet download. The public Host omits Saytile model resources,
microphone/speech usage strings, experimental translation Services, Spaces engine
helpers and acceptance-fixture applications. Pinned notices remain for shared
statically linked source even when its module cannot run.

## Build and sign

From a committed, unchanged source checkout on an Apple silicon Mac:

```bash
NEARPANE_PUBLIC_SIGNING_IDENTITY=installed-product \
  bash scripts/build-public-release.sh build/public-0.0.0-101
```

`Resources/Info.plist` supplies the engineering version/build identity to the
packager, shell default output and CI artifact naming. Build 101 pins Riftlet
1.0.12 and therefore has new source-provenance bytes. Its first candidate signed
both module bundles at the new resource tag; a build-100 archive is rejected as an input.
The already public build-100 Riftlet bytes and tag remain unchanged.

The packager's frozen-resource table now records historical build 100 and the
actual build-101 archive, **not yet publicly released**. Its original source is
`b0f2deb54e66e85d14d3871fcbb7d8aef3fbc5eb`, Host executable SHA-256
`a678459cdc7b5d00c7d0c6dc57afa3c4da360358d710e61c2e0c6270c85c71b6`,
Riftlet ZIP SHA-256
`d790aceab3ec4d5f716f9129c9cf52867413c4e81b01cd14a6c80c06bc237161`
and size 284,540 bytes; see the [actual freeze identity](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/docs/verification/public-release-0.0.0/native/2026-11-29/resource-freeze-identity-b0f2deb.json).
Commit this frozen entry and its evidence before publishing resource tag
`nearpane-modules-0.0.0-101`. Registered values are evidence about real signed
archives, never predicted hashes or instructions to overwrite URLs. The build
command above now requires `--reuse-riftlet-from` followed by the original
`public-0.0.0-101-b0f2deb` directory; choose a fresh output directory, and keep
the original `Nearpane.app` and resource ZIP together. Direct `prepare` calls
require the same argument. Reuse verifies the exact original candidate identity,
payload and seal; it must not re-sign that Riftlet resource.

The packager supports resource-only Riftlet reuse; it does not yet support reuse
of an already published native music bundle. Once the music ZIP is public, do
not run `prepare` again at that build. Resume notarization/DMG verification in
the original frozen output, or increment the build and resource tag. Re-signing
the music framework creates different bytes even if its source has not changed.

`installed-product` resolves the already-authorized valid Developer ID certificate
for the existing team. An exact SHA-1 fingerprint can be supplied instead. It does
not import a certificate or copy a private key. New nested binaries and unpublished
module bundles are signed before sealing resource pins and the Host, with secure
timestamps and hardened runtime for distribution. Historical published archives
keep their original signatures. The public Host entitlements include only
Apple Events; microphone/audio-input entitlement is removed.

### Historical build 100: reuse the published Riftlet resource

The resource prerelease `nearpane-modules-0.0.0-100` contains the frozen
Riftlet ZIP from source `5df2029d0c7882cf87e8d8734d2b174609906e34`, SHA-256
`0be451f6f9b6e835493377f31909252d2b9a32c8d677e6c9c9878d1ebacff792`.
Developer ID builds at this build/tag require `--reuse-riftlet-from`; the directory
must contain that original signed `Nearpane.app` and the original Riftlet ZIP.
The original App and ZIP remain untouched, including when that App is running.

The packager verifies the original Host's Developer ID seal, fixed source and
executable hash, and its sealed catalog entry. It checks the exact published ZIP
hash/size, safe archive paths, resource-only payload and original module seal.
Before reuse, it constructs the current unsigned Riftlet module from the new
native stage and compares every Info, resource and Upstream file byte, excluding
only `_CodeSignature` envelopes. Current upstream-lock verification is also
required. A mismatch stops packaging; it requires an explicit new build/tag and
acceptance. The packager then copies the original ZIP, signature and catalog item
unchanged and records `module-reuse.json` in the package report. It never signs
that Riftlet bundle again. The unpublished music package is built and signed
normally, with its new hash sealed into the new Host catalog.

The ad-hoc CI path remains an engineering check and cannot distribute a new
payload at this already published URL. Direct `public-release.py prepare` calls
on an authorized signing Mac at build 100 take the same `--reuse-riftlet-from`
option. The current build 101 must not use that option with the old archive.

Without the variable, the build produces an ad-hoc **engineering-only** candidate
and DMG. The macOS Actions workflow uses that mode and preserves full logs,
artifact hashes, `package-verification.json` and a NOT_RUN acceptance template.
An ad-hoc module is not expected to pass the production Developer ID installer.
CI compilation and source tests are distinct from signed-package business tests.
The workflow additionally uploads the complete native build input before module
splitting, with the exact PR head revision, archive hash and SDK receipt. An
authorized signing Mac may unpack that input and run `public-release.py prepare`
from the same unchanged source revision. It must verify the downloaded hash and
source receipt first; the input is not an installable public release.

### Fresh macOS 26 installation smoke

The same `public-release-000.yml` workflow has an optional
`validation_mode=installation-smoke` dispatch path. Supply the engineering draft
Release ID, the exact final DMG asset ID and SHA-256, and the 40-character source
revision sealed into that App. Only this installation job requests `contents: write`
for draft visibility; the candidate build job retains the workflow's `contents: read`
permission. This job-scoped token is used only for GET requests to read the fixed
engineering draft and its asset, with no remote write operation. It is passed only
to `gh`, and removed from the environment of the observers, `open` and all other
child commands. The job restores no cache and uses no signing keys. If GitHub
access fails, the receipt records only HTTP status codes parsed from `gh` stderr;
response bodies, authenticated URLs and credentials are not logged. An absent
status remains unknown, and another failure must be diagnosed before changing
permissions further.

It first records actual absence of old Nearpane/LyricTile/Riftlet applications,
data and processes, and an unlocked macOS 26 arm64 session. It verifies the DMG,
Developer ID, stapled tickets, Gatekeeper and source identity, mounts read-only,
copies into its task-owned Applications directory and uses normal `open` without
a home override or application fixture flags. If the same `open` remains pending,
the original timeout, native state and fresh-runner screenshot are retained. With
Accessibility already granted, the only allowed confirmation is one AXPress on
the unique standard Apple **Open** button for Nearpane, with the Internet-download
and Apple-checked text and the test download agent explicitly matched. The helper
requires a visible, unique dialog belonging to the signed system
CoreServicesUIAgent; it does not require that agent to own the menu bar. It rejects
Open Anyway, permission prompts, ambiguous windows or missing permissions, and
never requests a new authorization or repeats a launch/input. Screenshots and
native identities are retained before and after the request; accepting it alone
does not pass startup. AppTranslocation is admitted only under the current user's
temporary AppTranslocation UUID directory after the original and runtime copies
both match the fixed source/version, Host SHA-256, live CDHash and complete
Developer ID resource seals. The bundle identifier alone never admits a copy.
A PID/birth/path/live-signature
guard binds each observation and the sole normal quit request. The kernel must
report the exact process's exit status as zero; a disappeared PID alone cannot
pass normal termination. WindowServer proves a usable owned native window, not
the correctness of its contents. Profile generation,
installed music archive and module choices must survive normal exit and restart.

The downloaded DMG receives an explicitly recorded test quarantine attribute;
this is not browser-download evidence. No quarantine is removed, TCC is never
modified and no process is force-quit. A missing usable session, unhandled system
prompt or blocked normal exit is reported as BLOCKED. Always-uploaded receipts
retain the precise outcome. Even a PASS covers only clean installation, launch,
normal exit and persistence, not music playback, screenshots, browser attachment,
permission recovery or the public website. The application release remains HOLD.

The build wrapper reuses `build-app.sh`, `build-helper-runtime.py`, the existing
signing certificate selection/verification helpers, pinned resource inventories,
Sparkle packaging, app icon verification and the actual LyricTile media-helper
builder. Existing Alpha/Spaces scripts and installed applications are untouched.

## Notarize, staple and inspect

Use the existing approved notary keychain profile; never put credentials in this
repository:

```bash
python3 scripts/public-release.py notarize build/public-0.0.0-101 \
  --keychain-profile EXISTING_PROFILE --identity installed-product
```

The operation submits the music module's native framework archive and the exact
Host ZIP, retains Apple's returned request IDs/status, staples and validates the
App, and creates a DMG containing that stapled App. It then signs, notarizes,
staples and assesses the DMG, mounts it read-only, compares the enclosed App byte
inventory to the candidate, and refreshes final SHA-256 checksums. Known notary
request IDs are polled on resume rather than blindly resubmitted. The Riftlet
resource-only module has a Developer ID bundle seal and a pinned archive digest;
it is not advertised as a separately stapled native application.

When the authorized notary profile is temporarily unavailable, a signed candidate
container can still be built with `public-release.py dmg OUTPUT --identity
installed-product`. Its name ends in `-unnotarized.dmg`, its receipt remains HOLD,
and it cannot enter the final release gate. The notarization operation preserves
that engineering container separately and builds the final DMG from the stapled
App; it never silently reuses a pre-notarization installer.

No step installs into `/Applications`, resets TCC, disables Gatekeeper or opens
an untrusted package by removing quarantine. Downloaded package/first-launch
acceptance still needs a clean environment with normal macOS assessment.

## Final evidence and publication

`acceptance-template.json` enumerates 17 real-product gates. Each final entry needs
PASS, a concrete evidence path and its exact SHA-256. The receipt binds to the
source revision and signed Host executable hash. A static screenshot, authored
fixture or upstream app result cannot serve as proof of a real Nearpane playback
or screenshot transfer. Independent GUI, fixture, real-business and final-package
receipts keep their own scope labels.

```bash
python3 scripts/public-release.py gate build/public-0.0.0-101 \
  --acceptance PATH_TO_REAL_ACCEPTANCE.json
```

The command rejects mismatched code, absent evidence, unknown/missing gates,
changed archives, incomplete signatures, failed notarization or Gatekeeper. Only
then can it write `release-verification.json` with GO. The final ordinary-user
website-download gate is read back from the published immutable URL and matched
to the signed final DMG; release preparation remains HOLD before that check.

For the publication transition only, `gate --prepublish` permits the final
website-download readback to remain NOT_RUN and returns
**READY_FOR_PUBLIC_READBACK**, never GO. All other gates still need PASS. After the
immutable artifacts are available, run the ordinary-user download check and then
the unmodified final gate. This is event ordering, not a waived acceptance test.

The executable publication order is:

1. Freeze the source and the two signed module archives. Check the actual ZIP
   extraction, resource inventory, signature identifier, Developer ID team,
   SHA-256 and byte count. The music framework archive requires Apple's
   acceptance before its native code is distributed. Riftlet may proceed
   independently when an actual extraction also proves zero Mach-O files, no
   declared bundle executable, and no executable component directories. Preserve
   the signatures, scanned-file count and resource-only verification receipt.
2. Create the resource-only GitHub prerelease `nearpane-modules-0.0.0-101`, with
   `prerelease=true` and `make_latest=false`. It may initially contain only the
   verified Riftlet resource ZIP, its checksum and its resource-only receipt.
   Explicitly identify the application and native music archive as unreleased.
   Add the exact frozen music ZIP only after its Apple acceptance. Inspect the
   repository's release-immutability setting before publishing: if publication
   locks the complete asset set, do not publish an incomplete set at this tag.
   Resolve and seal the asset destinations first. Do not attach an App or DMG,
   or label the resource prerelease as the public Nearpane application release.
3. Read each published immutable asset URL through HTTPS and compare its exact
   bytes to the signed Host catalog. Then use the candidate's normal module manager
   to perform the real download, install, disable, delete, retry and redownload
   acceptance. Riftlet's download acceptance can proceed while the music archive
   is pending; music redownload remains NOT_RUN until its approved asset is
   available. Both modules must complete their required acceptance before the
   final application GO. Fixture/local-file installation cannot satisfy these
   gates.
4. Complete the signed App/DMG and every remaining real-product gate. Only then
   may `gate --prepublish` authorize the Host release `nearpane-v0.0.0` and the
   website download transition. Complete public readback and run the final gate.

Published module bytes must never be replaced in place. A changed module archive
requires a new monotonically increasing build and module tag, followed by a new
Host catalog and acceptance. Rebuilding the Host against an already published
module requires reusing that exact frozen archive and catalog hash; signing the
same resources again changes the bytes and does not qualify as reuse. Each
published asset must have its own signature and applicable native-code acceptance
complete. This avoids the circular demand
that the public Host must exist before its own real module download can be tested.

This resource-only ordering follows Apple's distinction between Mach-O code and
script resources, including its direction to sign independently distributed
[codeless bundles](https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle)
and its allowance to exclude non-executable data from
[notarization submissions](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/).
The Riftlet receipt records resource integrity and absence of a native payload;
it does not claim Apple notarization. The Host, music framework and final DMG
retain their full notarization, Gatekeeper and real-product gates.

Publication itself uses the existing GitHub release capability, with tag
`nearpane-v0.0.0` on the integrated/verified main commit, these artifacts, the exact
source and evidence links, and the website's release state. The tooling does not
publish as a side effect. If final public readback fails, mark HOLD and disable
the download rather than substituting a historical internal package.
