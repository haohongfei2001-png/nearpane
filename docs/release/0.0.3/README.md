# Nearpane 0.0.3 (109) — two-module maturity

## Status

**Engineering candidate; not a formal release.** Development is based on main
`76035ab174ba7c12e66f5e1c1e876d3901b35653`, including the product corrections in
PR #41. The public release remains **0.0.2 (107)** at
`3abb28f259099eefddf652243bab1ba4a6e30c74` until this candidate completes its own
applicable verification and publication steps.

Build **109** avoids the **108** engineering build observed on PR #16. No R4
engine paths or unfinished R4 requirements are part of this release.

Work is tracked in [PR #42](https://github.com/haohongfei2001-png/nearpane/pull/42).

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

## Verification record

- `git diff --check`: passed for committed implementation batches.
- `scripts/test-public-release.py`: 15 checks passed on the development host.
- `scripts/test-update-appcast.py`: 9 checks passed on the development host.
- Mac pinned dependencies, domain resource verification and window-engine build:
  completed in an isolated worktree, separate from the daily installation and R4.
- Targeted Mac regression and native macOS CI: in progress; results will be added
  before source integration. Two initial compile failures in new code/test macro
  usage were corrected; those attempts are not counted as passing runs.
- Live user-session verification: not yet performed for 109. The authorized Mac
  was locked at inspection; a black screenshot is not visual evidence.
- Signing/notarization: the Developer ID identity is present. The documented
  `Riftlet-Notary` profile was not found while the login keychain reported unlocked;
  no new Apple notarization result exists yet.

## Installation identity found during baseline check

The daily `/Applications/Nearpane.app` reports 0.0.2 (107) but embeds source
`0c08f47d9fd14f75bede888e144f628a1568809e`, an earlier engineering candidate. It is
not the final published 107. The exact published 107 DMG was downloaded and its
size and SHA-256 verified, but was not installed or launched during background
development. Final daily-installation reconciliation remains required.

No claim of physical mouse/trackpad feel, real-player recovery, live browser
attachment, long-running 109 resource use or a completed formal update follows
from compilation or model tests alone.
