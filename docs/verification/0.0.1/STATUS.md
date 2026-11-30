# Nearpane 0.0.1 — V2.3 implementation record

Baseline: `87df21ba329053f6e819c4812c54608dc76f2984` (main).
Branch: `feature/0.0.1-experience-v23`, PR #35. Public baseline remains 0.0.0 (101).
Candidate identity: 0.0.1 (103); build 102 is already used by the separate R4 engineering work.
Latest main `1dbcc235e4539782aa053e9506eb8104e6dd9ed8` is merged without PR #16.

## Scope
Only the already released music and screenshot/file modules. PR #16 is not merged.
The existing installed 101 application and user profile have not been replaced.

## In progress
- Three window/region/full-screen slots; entry starts the saved default immediately.
- A real mouse-operable neutral cancel cover, animated between the physical slots.
- Saved default capture setting; temporary mode changes remain temporary.
- Replaced tray history modes/paging with native NSScrollView + reusable NSCollectionView cells.
- Per-import visibility (default two minutes), persisted settings, explicit off, legacy duration read-through and wake refresh. Expiry never changes files or database visibility.
- Stable item + point-offset scroll anchors; one camera at the latest end, all stored screenshots accessible beyond twenty.
- Host-only pinned QueueStore adaptation expands warehouse history admission without bypassing reservations, revisions, retired media or receipt rules.
- Updating obsolete four-button/paging tests; new lifecycle/order/anchor regressions. Native verification pending.

## Required before release
Continuous warehouse scrolling and import-time visibility, accurate window selection/output,
edge geometry, lyric matching, menu-bar icon, native pixel/input/result evidence,
qualified signed build and automatic-update verification. No release qualification is claimed.

The private before-desktop image contains personal content and is intentionally not in this repository.
Public regression evidence must use only controlled fixture content.

## Subsequent implementation
- Warehouse CI at 24748c65 compiled and ran 115 tests; one existing admitted-upload swallow animation assertion failed. The animation is restored rather than deleting that valid expectation.
- Window identity uses CGWindowID plus owner PID, not mutable window-frame equality. Pointer-up follows the same window's current bounds; replacement/front-window changes remain rejected. The ordinary Nearpane main window is selectable; selection/control panels remain excluded. Output still uses native `screencapture -l`. Native image comparison is pending.
- Proposed geometry: 6pt outer edge, 4pt below the menu-bar safe area, existing 8pt module separation. Empty tray 52pt; mode covers remain 32×28pt maximum and screenshot cells do not shrink under viewport pressure. Native desktop comparison pending.
- Files have their own configurable ten-minute presentation default; expiry does not remove stored copies. Folder entry supports the system file picker; the retained file folder remains directly accessible.
- Menu-bar mark is the existing website n + companion rail, rendered as an 18pt monochrome system template. Website/main-window redesign is not involved.
- Lyric documents retain independent provider recording metadata. Fetch rejects identity changes; automatic cache revalidates current metadata and retires unproven legacy entries. Explicit bindings/local files are retained. Real-player/content qualification remains pending.

## Native regression harness
`python3 -B scripts/acceptance/experience-v23.py build/debug/Nearpane.app` runs the real packaged host on a disposable profile. It preserves the source app and installed 101. It covers native mouse clicks, per-window image comparison against system capture, natural layout, actual cancellation, WindowServer animation keyframes, light/dark board, paused lyric fixture, continuous native scrolling and expiry without data deletion. The receipt distinguishes authored playback fixtures from real-player qualification and has no screenshot fallback. Screen-capture permission failure remains FAIL, never a synthetic PASS.

4a81711d packaged successfully; its test build failed on an async expression inside a synchronous `&&` test macro. The awaited store result is now read before the assertion. A positive upload swallow also blocks re-click during its short presentation-only exit.

## Continued implementation, 2026-11-30

- Window selection now includes application dialog levels, refreshes stationary-pointer highlights while windows move, and excludes all host windows. Native system capture publishes only a confirmed request; cancellation cleans its reserved output even when `screencapture` atomically replaces the inode.
- Capture cover continuously glides inside its active slot without moving the full-slot hit target; Reduce Motion leaves a stable equivalent. Screenshot rows retain their normal size across empty/history transitions; file overflow remains directly accessible.
- Known wrong LRCLIB content is rejected by exact source/body fingerprint. Corrected provider content remains eligible. Users can reject a wrong lyric for that track in the existing song menu; music controls and local source files are preserved.
- Upgrade admits the exact already-published, signature-revalidated 101 Riftlet resource on host 103. New downloads remain version 103. A persisted deletion marker takes precedence over a leftover module directory after an interrupted removal.
- The native runner now uses independent-process windows on every attached screen, including overlapping windows and an application dialog, with desktop-routed mouse events and observed delivery. It cannot qualify window identity with its own host windows or bypass hit testing by posting directly to a window.
- The previous 5d9c009 CI failed to compile the animation receipt (`Any` was not Sendable). Receipts now have a typed Sendable boundary. The runner also resolves the executable from the actual bundle metadata.

These are implementation changes awaiting the next macOS build and native run, not release PASS claims.
The production entry has no countdown option (delay is zero); countdown cancellation remains a controller regression, not a claim about a user-facing setting.
