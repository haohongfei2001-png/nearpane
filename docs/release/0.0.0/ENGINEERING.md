# Nearpane 0.0.0 — public packaging and evidence

This entry records the public build, not a new permanent development branch. The
final public decision is HOLD until the real-product receipt and the final signed
installer have passed. An engineering ZIP/DMG is never a substitute for a formal
Release.

## Identity and compatibility

- User-visible application: **Nearpane 0.0.0**, build **100**, `Nearpane.app`.
- Stable existing installation/TCC identity: `com.holdsnow.nearpane.alpha`,
  Developer ID team `ZB9D4T66QB`. The historical `alpha` suffix is retained to avoid
  silently replacing the system's permission identity. It is not the visible name.
- Build 100 is greater than historical 5.22 builds 90/91. Marketing versions 0.2.0
  and 5.22 described engineering history; they are not the first public release
  series. Existing preferences, module choices and personal data must be preserved.
- First package architecture: arm64. Deployment target is macOS 26.0; the public
  compatibility claim requires an actual matching native-system receipt. A newer
  Mac passing is not evidence for macOS 26 or Intel support.
- Tag: `nearpane-v0.0.0`. Independent `lyrictile-*` releases and their previous
  update feeds remain intact. The Host never uses repository-wide `latest`.
- Official module assets use the separate tag `nearpane-modules-0.0.0-100`.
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
  bash scripts/build-public-release.sh build/public-0.0.0-100
```

`installed-product` resolves the already-authorized valid Developer ID certificate
for the existing team. An exact SHA-1 fingerprint can be supplied instead. It does
not import a certificate or copy a private key. Nested binaries, module bundles,
resource pins and then the Host are signed in that order, with secure timestamps
and hardened runtime for distribution. The public Host entitlements include only
Apple Events; microphone/audio-input entitlement is removed.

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

The build wrapper reuses `build-app.sh`, `build-helper-runtime.py`, the existing
signing certificate selection/verification helpers, pinned resource inventories,
Sparkle packaging, app icon verification and the actual LyricTile media-helper
builder. Existing Alpha/Spaces scripts and installed applications are untouched.

## Notarize, staple and inspect

Use the existing approved notary keychain profile; never put credentials in this
repository:

```bash
python3 scripts/public-release.py notarize build/public-0.0.0-100 \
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
python3 scripts/public-release.py gate build/public-0.0.0-100 \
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
   SHA-256 and byte count. Obtain the music framework archive's Apple acceptance
   before distributing its native code. Preserve those receipts.
2. Create the resource-only GitHub prerelease `nearpane-modules-0.0.0-100`, with
   `prerelease=true` and `make_latest=false`. Attach only the two verified module
   ZIPs, catalog, checksums and module verification receipts. Do not attach the
   App or DMG, or label this as the public Nearpane application release.
3. Read both immutable asset URLs through HTTPS and compare their exact bytes to
   the signed Host catalog. Then use the final candidate's normal module manager
   to perform the real download, install, disable, delete, retry and redownload
   acceptance. Fixture/local-file installation cannot satisfy these gates.
4. Complete the signed App/DMG and every remaining real-product gate. Only then
   may `gate --prepublish` authorize the Host release `nearpane-v0.0.0` and the
   website download transition. Complete public readback and run the final gate.

Published module bytes must never be replaced in place. A changed module archive
requires a new monotonically increasing build and module tag, followed by a new
Host catalog and acceptance. No resource prerelease is published while its
signature/native-code acceptance is incomplete. This avoids the circular demand
that the public Host must exist before its own real module download can be tested.

Publication itself uses the existing GitHub release capability, with tag
`nearpane-v0.0.0` on the integrated/verified main commit, these artifacts, the exact
source and evidence links, and the website's release state. The tooling does not
publish as a side effect. If final public readback fails, mark HOLD and disable
the download rather than substituting a historical internal package.
