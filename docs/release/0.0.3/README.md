# Nearpane 0.0.3 — two-module maturity (110 development)

## Status

**RELEASE HOLD — engineering candidate installed for real-use verification;
not a formal release.** Development is based on main
`76035ab174ba7c12e66f5e1c1e876d3901b35653`, including the product corrections in
PR #41. The frozen product source for the 109 candidate is
`a6f19bde38ef0bbf8550c7adad14d318a1726886`. The candidate has a Developer ID
signature, clean source metadata, accepted Apple notarization, stapling and
Gatekeeper qualification. Its exact final DMG also passed an independent clean
installation/restart CI run. That A6/109 candidate is now running on the
authorized daily Mac with the existing profile and 127 pre-existing media/data
files preserved.

Unlocked physical use then reported unresolved screenshot ordering and
camera/history interaction problems. **109 is held rather than published.**
The owner subsequently clarified that unused current images may temporarily
move closer to the camera; use or expiry returns them to their original time
position. This temporary display order is not itself a defect. The alternative
proposal to retain used images until expiry was not selected and is not included.

Follow-up fixes correct the Host's replacement of capture-time order with import
completion order, and a scroll anchor that could select an already invisible row
when the viewport begins in a row gap. Main-window restoration and Stage Manager
floating presentation are also corrected. These changes require a new **110**
candidate; the A6 notarization, installation CI and earlier product tests do not
qualify those later bytes. The official website, public Host and production
update feed remain **0.0.2 (107)** at
`3abb28f259099eefddf652243bab1ba4a6e30c74`.

Build **110** preserves the **109** engineering bytes and avoids the **108**
engineering build observed on PR #16. No R4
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
| Screenshot and file order | A6 removes a second reversal of an already newest-first collection. Later physical-use feedback still reports incorrect ordering and camera/history behavior; this item is not closed by the source correction or gallery checks. |
| Capture chronology | Follow-up `9e62b18b` preserves QueueStore's `capturedAt ?? firstSeenAt` time order and stable sequence tie, instead of replacing it with database insertion order. The capture callback fixes its first-seen time before scheduling asynchronous import; the original TTL remains separate. |
| History anchoring | At a row gap, the prior algorithm could anchor an image already above the viewport. Follow-up `9e62b18b` anchors the first actually visible row and retains its negative inset, including the compact camera row. It retains the existing native scrolling state machine. |
| Main-window restoration | `d8ffbc48` gives the existing autosave name to the owning controller, disables cascading and checks visible-screen bounds after display, while respecting active pointer use and fullscreen. |
| Cross-application boards | `d0da4921` retains the floating board's Stage Manager cross-application behavior both at construction and when switching presentation flags; the main window and existing native-fullscreen handoff are unchanged. |
| Completed screenshots | Disabling the module immediately after its completion callback could discard a screenshot already accepted from the capture engine. Register persistence work in the callback and drain it on stop. |
| Dragging | Drag intent while an original file was still resolving could become an attachment click. Cancel click intent immediately at the drag threshold, preserve the ongoing drag, and retire stale coordinates when a thumbnail is reused. |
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

The 109 host can retain an already installed official 107 Riftlet resource bundle.
The compatibility entry matches the precise published receipt and old manifest
and retains the existing signature, team, bundle and file-integrity checks.
Current resource inventory and hashes were compared with the exact published 107
archive. Explicit removal markers, module selection and personal data paths remain
unchanged. Newly published 109 module archives must have their own versioned
manifests and URLs; no previously issued archive may be overwritten.

The actual current browser attachment implementation covers Chrome/Edge with the
ChatGPT page adapter. Protocol/source review does not constitute a fresh live
browser test. Safari and other AI products are not asserted to work without their
own adapters. Attachment never sends a message.
This implementation and verification scope does not define a permanent product
boundary; subsequently accepted upstream compatibility still needs to be carried
forward under the constitution.

## Verification record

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

### Qualified A6/109 artifacts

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
Physical scrolling now has an actual unresolved defect report. Sustained 109
resource use and a completed formal update are not claimed. The official website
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

## Unlocked daily installation and open product issues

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
| Actual ordering and camera/history interaction | The owner's physical-input feedback remains unresolved at this checkpoint. Entering history was observed to expand the tray from 52 to 144 points while the camera remained at the latest edge, followed by a return to 52. Ordering and camera placement require correction and a fresh physical-use check. Passing model/gallery checks do not close these issues. |
| Main window on the first 109 launch | The window was observed partly beyond the right screen edge; reopening the running app fit it correctly. Follow-up source `d8ffbc48` gives the controller the existing autosave name, disables document-window cascading and fits after show/activation with one bounded layout check. Mouse, live-resize and fullscreen protection remains; there is no persistent focus/move observer. |
| Main-window verification boundary | A separate native AppKit probe compiled the actual fitting method with Swift 6 and exited normally. It confirmed the fitting geometry and controller autosave ownership, and identified an AppKit `standardizeFrame:onScreen:` movement during first order. It did not exactly reproduce the original off-screen first launch or prove that the two movements share a root cause. Verify normal cold launch/reopen in the new candidate. |
| Three new captures | Actual images showed blue/red followed by yellow/blue/red, with the operation cell naturally moving to the fourth slot. This confirms that path only; it does not close the owner's physical-input report. |
| Music controls and return | Real Apple Music stayed paused after a native progress click from 52.907 to 83 seconds; play advanced and pause worked. The owned QQ Music audio became the selected source without a settings change, cleared the prior lyrics/cover, and normal QQ exit returned to the original paused Music context. The original track, playlist, position, volume, shuffle and repeat state were preserved. QQ seek and broad lyric accuracy were not inferred from this check. |
| Module lifecycle and data | Riftlet was disabled and re-enabled through real UI clicks while music remained available. All 127 original media/data files still matched their pre-upgrade SHA-256 values after these live checks. |

Follow-up source `b989cbb0` passed **68 tests in 9 affected suites** on the
authorized Mac and completed the full native release build with clean source
metadata for 0.0.3 (110). This baseline does not include the subsequent screenshot
fix `9e62b18b`, which requires its own targeted verification and incremental build.
No 110 distribution signing, notarization or installation pass is claimed here.

The daily Mac's 25 existing records currently have identical capture-time and
insertion orders. The late-import correction therefore fixes a demonstrated code
path, but has not been established as the cause of the earlier physical session.
The row-gap counterexample likewise needs final-candidate visual verification.

## Remaining release work

1. Finish the actual ordering/camera/history corrections and verify the affected
   continuous scrolling, arrival/expiry and cancellation paths with real input.
   Preserve the prior synthetic failures and physical observations. Do not use
   the native test-control behavior to dismiss the owner-confirmed defects.
2. Freeze a new candidate source containing the follow-up fixes, choose its build
   identity after checking current reservations, and perform the corresponding
   build, signing/notarization, exact-installation and changed-path checks. Verify
   the main window's normal cold launch/reopen. A6/109 receipts cover only their
   named bytes; unchanged valid evidence may be inherited only with its scope
   stated. No unrelated full-suite or R4 acceptance is required by this checkpoint.
3. Complete the remaining applicable business and download/update verification,
   then publish new versioned module archives, Host, website manifest and the
   original-key signed appcast through the existing release pipeline. Read back
   complete public bytes and leave one formal daily installation with its data.
   The formal 107 assets and preserved A6/109 evidence remain immutable; no public
   channel should advance while the current real-use issues remain unresolved.

The compact [verification checkpoint](verification.json) records exact sources,
CI runs, candidate hashes and the unresolved boundaries for continuation.
