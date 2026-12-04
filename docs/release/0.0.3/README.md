# Nearpane 0.0.3 — two-module maturity (115 candidate)

## Current 115 development

PR #43 is integrated on main. Follow-up [PR #44](https://github.com/haohongfei2001-png/nearpane/pull/44)
addresses an observed 113 browser handoff defect: an original 3584×1904 screenshot
was present in an empty ChatGPT draft as a WebP-named, PNG-encoded 2048×1088 preview,
but the original-dimension comparison did not recognize it. The new Host recognizes
that bounded resized preview while retaining the exact operation/card/draft binding.
Only rendered handoff is recognized; upload completion is not inferred and unknown
input is never automatically replayed. Read-only reconciliation can still use the
original browser channel for operations created before this update.

115 also preserves the exact already-installed 113 Riftlet resources offline.
The public desktop reader now follows native ownership links through nested AXGroup
containers before matching the actual toolbar rectangle. Its experimental Spaces
inventory path and R4 engine are unchanged. The layout, modules and screenshot
ordering design remain unchanged: downward scrolling reaches older screenshots;
upward scrolling returns to the newest end and camera.

Targeted native regression: 39 tests in 5 suites for compiled preview adaptation,
observation compatibility and module upgrade; 41 tests in 8 desktop-reader suites.
These checks are not signed-product browser or fullscreen acceptance. 115 still
requires candidate packaging and the affected live checks. Formal Host, website and
production update feed remain 0.0.2 (107) until actual qualification and publication.

114 was signed as an intermediate candidate but was not installed or published.
115 additionally corrects the tray feedback for a positively observed handoff:
“已交给草稿” does not claim remote upload completion. Unknown operations without
a positive handoff retain the existing recovery guidance and are never replayed.

## Preserved 113 qualification scope

**RELEASE HOLD — signed, notarized 113 is installed as a private candidate,
not a formal release.** Source `98e237e73bee50805647feb6b9cc5f423156fd2b`
completed the native release build, Developer ID signing, accepted Apple
notarization, stapling and Gatekeeper checks. The normal 112-to-113 installation
verified the installed seal and preserved all 127 original file hashes, the
profile index and host configuration. Its full candidate CI passed 1,297 tests
in 204 suites; exact-DMG installation CI and 38 targeted tests in 5 suites passed.
Work tracked in [PR #43](https://github.com/haohongfei2001-png/nearpane/pull/43).
The 112 public-presentation repair retains positively window-ID-matched fullscreen
observations despite title differences. Actual fullscreen exit/hide automatically
restored the ordinary sidebar. On 112, outbound dragging preserved the original
image hash without triggering attachment. That image had already expired;
separate code review found that an unused, unexpired image would remain
temporarily promoted after an accepted external copy. Frozen 113 implements
retirement of that promotion only after accepted copy, retaining original time
order and creating no fictitious attachment operation; targeted tests passed.
Follow-up real 113 use completed a fresh region screenshot and accepted external
copy at 9.3 seconds after capture, before its 120-second visibility expiry. The
receiver received the exact original 8,630 bytes; the image left temporary promotion
without changing capture time, sequence, image bytes or existing records, and no
attachment operation was created. Downward history still displayed the image in
its original time position; upward scrolling restored the camera. Cancellation
and rejection retain their targeted regression scope. The actual fullscreen
exit/hide recovery evidence remains scoped to 112, whose artifacts are preserved.

Earlier unlocked use of A6/109 reported screenshot ordering and camera/history
interaction problems. **109 remains preserved, not published.**
The owner subsequently clarified that unused current images may temporarily
move closer to the camera; use or expiry returns them to their original time
position. This temporary display order is not itself a defect. The alternative
proposal to retain used images until expiry was not selected and is not included.

The 110 source corrects capture-time ordering and row-gap scroll anchoring, and
includes main-window restoration and cross-application presentation changes.
Current 110 checks observed one window capture, three region captures, cancellation
and downward history/upward camera navigation. These CG-event checks do not
qualify physical trackpad feel. The separate 112 fullscreen recovery result is
recorded above.
A separate 113 observation correctly identified a real Chrome fullscreen window,
but a native surface ahead of it remained unclassified and the compact rail was
absent. The window left fullscreen before that surface's native ownership could
be confirmed. This observation does not establish that it was an owned toolbar,
and the specific presentation case remains unresolved.
A real 113 native click delivered the large owned image into an empty browser
draft but exposed the preview-recognition failure described above. New signed
candidate browser verification remains pending because the connected browser
cannot supply the originating context for the prepared draft. This is a verification
connection limit, not a product permission or use restriction. The official website, public Host and production
update feed remain **0.0.2 (107)** at
`3abb28f259099eefddf652243bab1ba4a6e30c74`. The immutable 113 module resources
are published separately; this did not advance the Host, website or appcast.

Build **113** preserves the existing **109/110/111/112** engineering bytes and avoids the
**108** engineering identity. No R4
engine paths or unfinished R4 requirements are part of this release.

The original maturity batch was merged through
[PR #42](https://github.com/haohongfei2001-png/nearpane/pull/42), with integration
main `3aacecfce4f060e6b8aafe8cc722ab3017ddbc72`.
The signed candidate and its bounded evidence are preserved in unpublished
[engineering archive 468520346](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-0252f6734ffba5087ca0).
This archive remains a private draft; it is not the production update.

## Product corrections

| Area | Confirmed defect and implemented correction |
| --- | --- |
| Screenshot and file order | A6 removes a second reversal of an already newest-first collection. 110 adds capture-time order and row-gap fixes; current capture/cancel/history navigation was observed, while physical trackpad feel remains unqualified. |
| Capture chronology | Follow-up `9e62b18b` preserves QueueStore's `capturedAt ?? firstSeenAt` time order and stable sequence tie, instead of replacing it with database insertion order. The capture callback fixes its first-seen time before scheduling asynchronous import; the original TTL remains separate. |
| History anchoring | At a row gap, the prior algorithm could anchor an image already above the viewport. Follow-up `9e62b18b` anchors the first actually visible row and retains its negative inset, including the compact camera row. It retains the existing native scrolling state machine. |
| Main-window restoration | `d8ffbc48` gives the existing autosave name to the owning controller, disables cascading and checks visible-screen bounds after display, while respecting active pointer use and fullscreen. |
| Cross-application boards | `d0da4921` adds the cross-application flag. Build 112 fixes title mismatch rejecting an exact window-ID fullscreen observation; actual fullscreen exit/hide restored the ordinary sidebar automatically. |
| Completed screenshots | Disabling the module immediately after its completion callback could discard a screenshot already accepted from the capture engine. Register persistence work in the callback and drain it on stop. |
| Dragging | The 112 real drag of an already expired image preserved original bytes without an attachment click. Code review found the missing retirement of temporary promotion for a fresh image. Frozen 113 retires that display state only after accepted copy; targeted regression covers rejected/canceled drags, original chronology/media and no fabricated attachment operation. Fresh 113 drag verification remains pending. |
| Permission recovery | A superseded permission response could retire a target just prepared by the newer successful response. Ignore superseded results while retaining actual current denial handling. |
| Attachment feedback | A browser JavaScript restriction could surface only as an unverified-target message. After an actual failure, use the existing read-only, non-prompting probe for the original browser process and explain only confirmed permission causes. Successful attachment does not wait for this diagnosis. |
| Canceled input | A canceled attachment press could remain recorded as pending work and hold an update. Retire the canceled press without disturbing a subsequent live press. |
| Music controls | One unconfirmed readback permanently blocked the same control for the current song. Each new user action may revalidate and retry; failed commands are not automatically replayed. Observed pause/seek misbehavior retains its dedicated protection. |
| Lyrics recovery | A transient lookup failure could persist for the current song after networking recovered. Retry on the existing playback heartbeat with bounded backoff and server rate limits; cancel on song change, local import, disabling online lookup or stop. |
| Explicit lyrics lookup | The existing song menu now offers another lookup when lyrics are absent and online lookup is enabled. An explicit request bypasses only the prior not-found cache. |
| Player switching | A newly discovered player already playing on its first observation could fail to take over. Rank real new playback evidence, clear departed processes, and keep simultaneous discovery independent of polling order. |
| Module enablement | Enable-and-start performed the same expensive installed-module validation twice in one actor turn. Reuse that single fresh validation without caching across independent starts. |
| Module settings | Remove the public library-disconnect action that left the screenshot module enabled but unusable. Match installation/reinstallation copy to the actual operation. |

The owner-confirmed board structure, three capture modes, cancellation overlay,
natural card sizes, hover-only cover rule and single main management window are
retained. The constitution and V2.4 authority clarify the owner's latest explicit
newest-first instruction where their earlier wording conflicted with it.

## Upgrade and compatibility

Hosts 109–113 can retain an already installed official 107 Riftlet resource bundle.
The compatibility entry matches the precise published receipt and old manifest
and retains the existing signature, team, bundle and file-integrity checks.
Current resource inventory and hashes were compared with the exact published 107
archive. Explicit removal markers, module selection and personal data paths remain
unchanged. The fixed 113 lyrics/Riftlet archives and `OfficialModules.json` are
published in [module release 469220832](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-modules-0.0.3-113).
GitHub's latest release remains Host 107, release `468261741`; website and appcast
were not changed. The publication script pins these immutable resources, with
15 checks passed; that script-only change does not alter the App source or build.

On installed 113, actual main-window UI removal, download and re-enabling of
Riftlet passed. The downloaded archive receipt matches
`3924d1ede69820000a7eecdc2816c9fb1e176dcc2d78d04bb73a55954e8dc6a5`;
strict code-signature verification passed, the enabled checkbox is 1 and the
removal marker is cleared. All 127 original file hashes and the profile-index
and configuration byte hashes are unchanged. Private
`/private/tmp/nearpane-maturity-live-113/modules-after-reenable.json` and before/after
UI evidence retain this scope. The bundled 113 music module upgraded normally;
player behavior still inherits only the previously recorded live-check scope.

The actual current browser attachment implementation covers Chrome/Edge with the
ChatGPT page adapter. Protocol/source review does not constitute a fresh live
browser test. Safari and other AI products are not asserted to work without their
own adapters. Attachment never sends a message.
This implementation and verification scope does not define a permanent product
boundary; subsequently accepted upstream compatibility still needs to be carried
forward under the constitution.

## Verification record

- Exact 113 source `98e237e73bee50805647feb6b9cc5f423156fd2b`: full candidate
  [CI 47340835419](https://github.com/haohongfei2001-png/nearpane/actions/runs/47340835419)
  passed **1,297 tests in 204 suites**; the authorized-Mac targeted run passed
  **38 tests in 5 suites**. Exact-DMG
  [installation CI 47342902714](https://github.com/haohongfei2001-png/nearpane/actions/runs/47342902714)
  reports **PASS_CLEAN_INSTALL_START_RESTART**, artifact
  [15847260533](https://github.com/haohongfei2001-png/nearpane/actions/runs/47342902714/artifacts/15847260533),
  SHA-256 `a137551d1c759c1df6edcf1267fc33432ce8f8df204853501927d77cd9a59d0e`.
  These results qualify compilation, regression and installation; fresh 113
  dragging and real browser click/repeat attachment remain pending.
- Exact 112 source `062e2444dfffe9f8dcb9f6adf1e2a802b94ddfa3`: full candidate
  [CI 47336111392](https://github.com/haohongfei2001-png/nearpane/actions/runs/47336111392)
  and exact-DMG [installation CI 47338281145](https://github.com/haohongfei2001-png/nearpane/actions/runs/47338281145)
  both completed successfully. The authorized-Mac targeted run passed **53 tests**.
  These results and the real fullscreen recovery/drag checks qualify their named
  112 scope; they do not close the accepted-copy promotion omission or qualify 113.
- Exact 111 source `34f1eea02b387bb9c10949078e876596ef389e90`: native release build,
  Developer ID signing, App/module/DMG notarization, staple and Gatekeeper checks
  completed. Authorized-Mac targeted `OfficialModulesTests` and
  `PublicReleasePresetTests` passed **32 tests in 2 suites**. Manual exact-candidate
  installation and post-launch preservation receipts are recorded below; no
  independent 111 clean-install CI or full product acceptance is inferred.
- Exact 110 source `12e479dc97f4425a1c8b0d19a8296c953087bc0d`: full public macOS
  [CI run 47308004983](https://github.com/haohongfei2001-png/nearpane/actions/runs/47308004983)
  **SUCCESS**, 1,293 tests in 203 suites, optimized compilation and package checks.
  The notarized DMG passed [clean-install run 47310417463](https://github.com/haohongfei2001-png/nearpane/actions/runs/47310417463),
  **PASS_CLEAN_INSTALL_START_RESTART**, artifact
  [15828407055](https://github.com/haohongfei2001-png/nearpane/actions/runs/47310417463/artifacts/15828407055).
  Artifact SHA-256: `b4c1dd02a11fa3b61dd329efc7b5afb3a5754f3cede9d75349a43c8670e1dd1c`.
  These receipts qualify the named 110 bytes, not the new 111 build.
- Website tests at `18aa0266a37021f2b85df40a072eb74b90ee7d9d` passed
  [CI run 47333025148](https://github.com/haohongfei2001-png/nearpane/actions/runs/47333025148).
  This follow-up changes the website test only; it is not the source of the
  signed 111 product and does not establish new public-download readback.
- `git diff --check`: passed for committed implementation batches.
- `scripts/test-public-release.py`: 15 checks passed on the development host.
- `scripts/test-update-appcast.py`: 9 checks passed on the development host.
- Mac pinned dependencies, domain resource verification and window-engine build:
  completed in an isolated worktree, separate from the daily installation and R4.
- Full public macOS CI: [run 47229029768](https://github.com/haohongfei2001-png/nearpane/actions/runs/47229029768)
  **SUCCESS** on frozen source `a6f19bde38ef0bbf8550c7adad14d318a1726886`.
  **1,287 tests in 203 suites passed**; release compilation and engineering-package
  verification passed. Artifacts:
  [15786932421](https://github.com/haohongfei2001-png/nearpane/actions/runs/47229029768/artifacts/15786932421)
  and [15786592224](https://github.com/haohongfei2001-png/nearpane/actions/runs/47229029768/artifacts/15786592224).
- V2.4 macOS CI: [run 47228285872](https://github.com/haohongfei2001-png/nearpane/actions/runs/47228285872)
  **SUCCESS** on source `59b50848ef77f9e06f5ec2abe02def946e8bf5a3`.
  **378 tests in 64 suites passed**, along with the V2.4/V2.3 native WindowServer
  interaction checks and **36 gallery scenes**. Artifact:
  [15785128787](https://github.com/haohongfei2001-png/nearpane/actions/runs/47228285872/artifacts/15785128787).
  Between that source and the frozen `a6f19bd` source, the only changes were
  initializing the notification center inside the actor, without a behavior
  change, and release documentation. This is scoped evidence inheritance, not
  a claim that the earlier CI run built the later source.
- Visual inspection: eight selected images from the verification artifacts were
  inspected directly: natural cell positions with three screenshots, a single
  expired image in history, a reachable cancellation rail, paused music in quiet
  and hover states, the dark tray, full-screen cancellation, and compact controls.
  No clipping or compressed controls were observed in those images. These checks
  do not establish live-player behavior or physical mouse/trackpad feel.
- Authorized-Mac targeted regression: the **290-test** run retained **four failed
  assertions**, all in the two parameter cases of
  `TrayWarehouseTests.singleExpiredImageRemainsReachableAfterANativeWheelBurst`.
  A minimal native `scrollWheel` subclass that only calls `super`, with no Nearpane
  scrolling logic, reproduced the failure under the test conditions. The failure
  and original assertions remain recorded; neither a product pass nor normal
  physical-input behavior is inferred from the minimal reproduction. That run
  occurred while the Mac was locked. After unlocking, the owner's physical
  trackpad use confirmed an actual tray problem, recorded separately below;
  the native control result does not dismiss the reported product behavior.
- Earlier compilation attempts: two initial failures in new code/test macro
  usage were corrected. Those attempts remain failures and are not counted as
  passing runs.
- Signing: the 109 candidate is Developer ID signed, with frozen source
  `a6f19bde38ef0bbf8550c7adad14d318a1726886` and clean source metadata.
- Notarization and Gatekeeper qualification: **PASS for the frozen A6/109 bytes**.
  After the Mac was unlocked, the existing `Riftlet-Notary` keychain profile
  authenticated successfully. Apple accepted the lyrics module
  (`a0059224-b3d6-4bf3-a748-dac1576a5f35`), Host
  (`bdb4ba95-a0a8-4d12-b9de-255059ebae36`) and final DMG
  (`dd695781-1472-4fe8-a8bf-542f8edd92f8`). Stapling, Gatekeeper and read-only DMG
  readback completed successfully. The earlier exit-69 credential-profile
  failure remains historical evidence, not the current blocker. Its explicitly
  `-unnotarized` asset remains unchanged alongside the new final DMG.
- Independent clean installation: [run 47293114527](https://github.com/haohongfei2001-png/nearpane/actions/runs/47293114527)
  **SUCCESS**, artifact
  [15821280660](https://github.com/haohongfei2001-png/nearpane/actions/runs/47293114527/artifacts/15821280660).
  The driver used main `3aacecfce4f060e6b8aafe8cc722ab3017ddbc72`; the installed
  product was exactly source A6, version 0.0.3/build 109, DMG asset `831086930`.
  `installation-smoke.json` reports **PASS_CLEAN_INSTALL_START_RESTART**:
  authenticated fixed bytes; Developer ID, staple, Gatekeeper and installed
  source; normal first launch and bundled music installation; normal exit and
  writer release; and restart profile/module persistence all passed on a fresh
  macOS 26.7.2 arm64 runner. One exact standard Apple first-open confirmation was
  accepted. No TCC changes, quarantine removal, fixture/home override or forced
  termination were used. Its `decision: HOLD` is the receipt's intentionally
  limited installation scope, not an installation failure or release approval.

### Current and preserved signed candidates

The frozen 113 candidate is retained at
`/private/tmp/nearpane-public-0.0.3-113-98e237e7` and private draft
[469190035](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-engineering-0.0.3-113-98e237e7).
The clean-source package receipt records Developer ID signing,
`ACCEPTED_APP_MODULE_AND_DMG`, stapling, Gatekeeper `PASS` and decision `HOLD`.
Its exact DMG, asset `832253127`, is 28,779,106 bytes with SHA-256
`38d5c5b8b199ab710d1f5036a9637e0bb0b0178dffacaedd3b2fb6260615e130`.
The package receipt and checksums are assets `832253124` and `832253126`;
no user data or captures were uploaded.

The frozen 112 candidate is retained at
`/private/tmp/nearpane-public-0.0.3-112-062e2444` and private draft
[469157711](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-engineering-0.0.3-112-062e2444).
Its exact DMG, asset `832153739`, is 28,775,690 bytes with SHA-256
`e5cc6dcaf2e9fb8da8f99aeaea3e50aae65017edff794aac6f396465f8241727`.
Only the DMG, package receipt and checksums were uploaded; no user data or captures.

The 111 candidate is retained at
`/private/tmp/nearpane-public-0.0.3-111-34f1eea0`. Its package receipt records clean
source, `ACCEPTED_APP_MODULE_AND_DMG`, Gatekeeper `PASS` and release decision `HOLD`.
The final DMG is 28,773,460 bytes, SHA-256
`58d39f8a62a1400c717f457c86c7fa8dc51c5027741e931a70830a372a7a657c`;
the final Host ZIP is 24,901,564 bytes, SHA-256
`7fe5d625966f1a351fff045ba8500d7c824236dc0cf2096cb1ddddcf4928a54e`.

The 110 final notarized DMG is preserved in private draft
[468959862](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-engineering-0.0.3-110-12e479dc),
asset `831501581`: 28,774,927 bytes, SHA-256
`c1f2754a96fc7c997c3751460bb52e177e39b49853c812a76692e29e0da572eb`.
The complete signed candidate and notary receipts remain at
`/private/tmp/nearpane-public-0.0.3-110-12e479dc` on the authorized Mac.
The following A6/109 artifacts remain unchanged historical evidence:

| Artifact | Size | SHA-256 | Location |
| --- | ---: | --- | --- |
| Final notarized DMG | 30,233,824 bytes | `6210bb1cd5b967a2a648bb500ddcb4324d28bda33623f98520f6295d98b680bf` | Private draft `468520346`, asset `831086930` |
| Final stapled Host ZIP | 25,612,353 bytes | `f328ca766c30e16174b0f893dc5a73ca90b0596066b629f138f76ae7567f63b9` | Final candidate directory on the authorized Mac |
| Notarized package receipt | 4,910 bytes | `acd2b24a455fc50548908ce73a8a2cef846184910d9a9a9e15bbe74c52287818` | `package-verification-notarized.json`, asset `831095779` |
| Notarization evidence archive | 3,028 bytes | `28f4e5c603ae9fce7684cb1862a6f5ce12ff5cfcf427ea13ec7403592c80dcfa` | `Nearpane-0.0.3-109-notary-evidence.zip`, asset `831096609` |

The old private Host ZIP asset `829695649` is the pre-notarization artifact; it is
not the final stapled ZIP. Old assets were retained, not overwritten. The clean
installation artifact archive has SHA-256
`4bd35341cb8f5695c0043d960ac14e0313db53345485fd101e91a4ee021011cc`.

These results do not establish completion of all product maturity goals. In
particular, installation qualification does not cover real music, screenshots,
browser attachment, permission denial/reauthorization or website download.
The earlier physical-scroll report is not closed by CG-event checks alone.
Sustained resource use and a completed 107-to-110 production update are not claimed. The official website
continues to serve 107; neither the private draft nor the daily acceptance
installation is a public release.

## Installation identity found during baseline check

The baseline daily `/Applications/Nearpane.app` reported 0.0.2 (107) but embedded source
`0c08f47d9fd14f75bede888e144f628a1568809e`, an earlier engineering candidate. It is
not the final published 107. On 2026-12-04, this was corrected to the already
published formal 107 at `3abb28f259099eefddf652243bab1ba4a6e30c74`, using the exact
official ZIP (SHA-256 `c21060afdf4558ca4c3498ef71c85bfd7870363c6ea48f88a4920eecff2be73b`).
The complete archive hash, Developer ID signature and Gatekeeper assessment
passed before replacement. The device policy disallowed disk-image mounting;
the ZIP route required no disk-image mount or permission-policy change.

The old process exited normally without force termination. Its app was archived,
and the closed user profile was cloned before atomic replacement. The formal
app then finished launching from `/Applications/Nearpane.app` with the original
profile. The profile index and host configuration were semantically unchanged;
35 pre-existing media/text/lyrics files matched their backup SHA-256 values.
The retired app bundle was removed after successful launch, leaving one running
daily Nearpane application. The recovery archive and profile backup remain on
the authorized Mac. No user profile was reset, and no R4 installation was changed.

This earlier operation reconciled the daily installation with the then-current
website and formal feed. It did not install 109 or verify a 109 update. The screen
remained locked at that stage, so that process restart is not relabeled as an
on-screen first-use acceptance.

No claim of physical mouse/trackpad feel, real-player recovery, live browser
attachment, long-running 109 resource use or a completed formal update follows
from compilation or model tests alone.

## Daily installation and bounded real-use evidence

The current installation is 113, after a normal exit of 112. Private records
`/private/tmp/nearpane-maturity-live-113/candidate-install.json` and
`after-launch-preservation.json` bind source `98e237e7`, the matching installed
seal, all 127 original file hashes and unchanged profile index/configuration.
This is a private acceptance installation, not a formal release or production
automatic-update cycle.

Three retired installed-App copies and three empty staging directories were
removed only after matching the copies against their frozen signed candidates.
`retired-app-cleanup.json` records preservation of profiles, backups and frozen
candidates. The product warehouse UI moved four task-owned screenshots to Trash;
`owned-capture-cleanup.json` confirms all 25 original available assets, all other
records, both attachment-history entries and 127/127 original user-file hashes
are unchanged. Four private original evidence copies are retained. The existing
design retains immutable asset rows with `retired_media` markers. An external
verifier's initial row-deletion expectation was corrected without changing the
product or repeating the input.

After module reinstallation and cleanup, normal exit and reopening passed.
`final-restart-preservation.json` records the same 113/source `98e237e7` and
signature CDHash `a4daa11ad32692b12f3b6539b982ec4c494e7bbf`, new PID 97625,
both 0.0.3 module receipts matching the published 113 archive hashes and both
enabled checkboxes at 1. Profile-index/configuration hashes, all 127 original
user-file hashes, 25 original available assets, four task-owned retired assets
and both attachment-history entries are preserved. This verifies restart and
persistence; background Stage Manager thumbnail geometry is not evidence of
main-window visual placement.

The earlier 112 installation, after a normal exit of 111, is preserved in records
`/private/tmp/nearpane-maturity-live-112/candidate-install.json` and
`after-launch-preservation.json` bind source `062e2444`, the verified installed
seal, all 127 original file hashes and unchanged profile index/configuration.

The earlier 111 installation, after normal exit of 110, is preserved in records
`/private/tmp/nearpane-maturity-live-111/candidate-install.json` and
`after-launch-preservation.json` bind source `34f1eea`, the verified installed seal
and all 127 original file hashes. The post-launch profile index and configuration
are unchanged. This is an installed private candidate, not a public release or
a production automatic-update cycle.

The earlier 110 installation, after a normal exit of 109, is preserved in
private records
`/private/tmp/nearpane-maturity-live-110/candidate-install.json` and
`upgrade-preservation-and-cleanup.json` bind the installed source and seal: 127/127
original file hashes match; none of 273 profile files are missing, 266 are
unchanged, six installed-module files were updated and one lyrics-cache access
timestamp changed. Profile identity and host configuration were preserved.
The earlier 109 installation and music checks below remain valid within their
stated scope. Music implementation is unchanged from A6/109 through the current
113 build source; this does not turn untested network recovery, QQ seek or broad
lyric accuracy into a pass.

After unlocking, the formal 107 process exited normally and the authorized Mac
was updated to the notarized A6/109 candidate for actual use. The private
`candidate-install.json` records the transition from 107/source `3abb28f` to
109/source `a6f19bd`, normal exit and 127 backed-up pre-existing media/data files.
`profile-after-upgrade.json` records `profileIndexEqual: true`,
`configurationEqual: true`, `existingMediaMatched: 127` and
`existingMediaTotal: 127`. The count denotes individual files whose SHA-256 values
matched, not database rows. The recovery backup remains on the authorized Mac;
private profile contents, file inventories and raw desktop screenshots are not
included here. This is a manual candidate installation, not a production Sparkle
update acceptance.

| Observation | Current conclusion and next action |
| --- | --- |
| Ordering and camera/history interaction | The original 109 report is retained. On 110, one window and three region captures (sequence 26–29), cancellation, downward history and upward return to the camera were observed. This is bounded CG-event evidence; physical trackpad feel remains NOT_RUN. |
| Main window on the first 109 launch | The window was observed partly beyond the right screen edge; reopening the running app fit it correctly. Follow-up source `d8ffbc48` gives the controller the existing autosave name, disables document-window cascading and fits after show/activation with one bounded layout check. Mouse, live-resize and fullscreen protection remains; there is no persistent focus/move observer. |
| Main-window verification boundary | The earlier probe did not exactly reproduce the original off-screen launch. The 110 observation showed the main window within the screen; 111 metrics alone were diagnostic. The 112 real fullscreen exit/hide check then verified automatic ordinary-sidebar restoration. |
| Three new captures | Actual images showed blue/red followed by yellow/blue/red, with the operation cell naturally moving to the fourth slot. This confirms that path only; it does not close the owner's physical-input report. |
| Music controls and return | Real Apple Music stayed paused after a native progress click from 52.907 to 83 seconds; play advanced and pause worked. The owned QQ Music audio became the selected source without a settings change, cleared the prior lyrics/cover, and normal QQ exit returned to the original paused Music context. The original track, playlist, position, volume, shuffle and repeat state were preserved. QQ seek and broad lyric accuracy were not inferred from this check. |
| Module lifecycle and data | Riftlet was disabled and re-enabled through real UI clicks while music remained available. All 127 original media/data files still matched their pre-upgrade SHA-256 values after these live checks. |

Follow-up source `b989cbb0` passed **68 tests in 9 affected suites** before the
later screenshot fixes. The exact 110 source `12e479dc` subsequently completed
the full CI, signing, notarization and installation checks recorded above.
Build 111 at `34f1eea` has completed native compilation, Developer ID signing,
notarization, the 32-test targeted run and exact manual installation with data
preservation. Frozen 112 adds the verified public-presentation repair and exact-DMG
CI. Current 113 adds the accepted-copy promotion repair, targeted/full CI and
verified exact installation; its fresh drag check remains pending. These remain
private candidates, not formal releases.

At the earlier 109 checkpoint, the daily Mac's 25 existing records had identical capture-time and
insertion orders. The late-import correction therefore fixes a demonstrated code
path, but has not been established as the cause of the earlier physical session.
The row-gap counterexample likewise needs final-candidate visual verification.

## Remaining release work

1. Verify fresh 113 accepted external-copy retirement of temporary promotion
   before expiry in real use, preserving original time order and repeat-use
   intent. Targeted cancellation/rejection regression passed. Keep
   physical-trackpad feel separate from the observed paths.
2. Real browser click/repeat attachment remains NOT_RUN pending an accessible
   prepared draft; the separate Chrome native front-surface ownership observation
   remains unconfirmed. Inherit unchanged 109 music and 112 fullscreen evidence
   within their recorded scope; no unrelated full matrix or R4 acceptance is required.
3. Immutable 113 module resources are published and the real Riftlet
   remove/download/reenable cycle passed. After applicable real-use checks,
   publish Host, website manifest
   and the original-key signed appcast through the existing release pipeline. Read back
   complete public bytes and leave one formal daily installation with its data.
   The new website/download readback remains NOT_RUN until publication. The formal
   107 assets and preserved 109/110/111/112/113 evidence remain immutable; no public
   Host, website or appcast channel should advance while the current real-use
   issues remain unresolved.

The compact [verification checkpoint](verification.json) records exact sources,
CI runs, candidate hashes and the unresolved boundaries for continuation.
