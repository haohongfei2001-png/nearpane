# Nearpane 0.0.3 (109) — two-module maturity

## Status

**Engineering candidate; not a formal release.** Development is based on main
`76035ab174ba7c12e66f5e1c1e876d3901b35653`, including the product corrections in
PR #41. The frozen product source for the 109 candidate is
`a6f19bde38ef0bbf8550c7adad14d318a1726886`. The candidate has a Developer ID
signature and records a clean source state; notarization and Gatekeeper
qualification remain incomplete. Its DMG is explicitly marked `-unnotarized`.
The official website and public release remain **0.0.2 (107)** at
`3abb28f259099eefddf652243bab1ba4a6e30c74` until this candidate completes its own
applicable verification and publication steps.

Build **109** avoids the **108** engineering build observed on PR #16. No R4
engine paths or unfinished R4 requirements are part of this release.

Work is tracked in [PR #42](https://github.com/haohongfei2001-png/nearpane/pull/42).
The signed candidate and its bounded evidence are preserved in unpublished
[engineering archive 468520346](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-0252f6734ffba5087ca0).
This archive remains a private draft; it is not the production update.

## Product corrections

| Area | Confirmed defect and implemented correction |
| --- | --- |
| Screenshot and file order | An already newest-first collection was reversed again at the latest edge. Preserve newest-first order across the tray and history; retain the natural position of the camera cell. |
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
  physical-input behavior is inferred from the minimal reproduction. The Mac
  was locked, and unlocked real-input verification remains pending.
- Earlier compilation attempts: two initial failures in new code/test macro
  usage were corrected. Those attempts remain failures and are not counted as
  passing runs.
- Signing: the 109 candidate is Developer ID signed, with frozen source
  `a6f19bde38ef0bbf8550c7adad14d318a1726886` and clean source metadata.
- Notarization and Gatekeeper qualification: **NOT_RUN**. The actual notarization
  invocation for the lyrics ZIP exited **69** because the configured
  `Riftlet-Notary` keychain profile was missing. No new Apple notarization result
  exists. The `-unnotarized` DMG is an engineering candidate, not a formal installer.

These results do not establish completion of all product maturity goals. Fresh
live-browser attachment, real-player recovery, physical scrolling, sustained
109 resource use and a completed formal update are not claimed. The official
website continues to serve 107; daily-installation reconciliation is not recorded
as a 109 installation or update test.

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

This reconciles the daily installation with the current website and formal feed.
It does not install 109 or verify a 109 update. The screen remained locked, so
this normal process restart is not relabeled as an on-screen first-use acceptance.

No claim of physical mouse/trackpad feel, real-player recovery, live browser
attachment, long-running 109 resource use or a completed formal update follows
from compilation or model tests alone.

## Remaining release work

1. Restore the previously used `Riftlet-Notary` profile, or identify a valid
   replacement profile, on the authorized Mac. Do not put credentials in source
   control or chat. Complete Apple notarization, stapling and Gatekeeper checks on
   the exact 109 artifacts; retain the current unpublished artifacts unchanged.
2. Once the Mac is unlocked, finish the affected real-use paths: capture/scroll/
   cancel and draft attachment recovery; paused seek, player handoff and lyric
   network recovery. Resolve the direct synthetic-wheel discrepancy with real
   input, preserving the original failed evidence. No unrelated full-suite or R4
   acceptance is required by this checkpoint.
3. Verify the exact final installer and applicable module download/update paths,
   then publish the new versioned module archives, Host, website manifest and
   original-key signed appcast through the existing release pipeline. Read back
   their complete public bytes, and update the single daily installation to 109
   with its existing data. The current formal 107 assets are immutable.

The compact [verification checkpoint](verification.json) records exact sources,
CI runs, candidate hashes and the unresolved boundaries for continuation.
