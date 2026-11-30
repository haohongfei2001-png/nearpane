# Nearpane 0.0.1 — V2.3 implementation record

Baseline: `87df21ba329053f6e819c4812c54608dc76f2984` (main).
Branch: `feature/0.0.1-experience-v23`, PR #35. Public baseline remains 0.0.0 (101).
Current candidate identity: 0.0.1 (104). The signed 103 candidate and its published module release remain immutable; build 102 is already used by the separate R4 engineering work.
Latest main `1dbcc235e4539782aa053e9506eb8104e6dd9ed8` is merged without PR #16.

## Scope
Only the already released music and screenshot/file modules. PR #16 is not merged.
The installed 101 application remains intact. Real-product checks have used the ordinary profile under explicit ownership; its user data and unknown changes are retained.

## Successor candidate 104
- Real use of signed 103 exposed stale attachment feedback covering the compact capture action cell. Its correction requires a new product build; no 103 binary, signed package, public module asset or receipt is relabeled or overwritten.
- Host Info.plist and the runtime preset now agree on 104. Packaging, module tags, CI artifacts and appcast preparation read that identity. Both modules download only from the new 104 catalog; already installed Riftlet resources from the two exact reviewed 101 / 103 archives retain their original receipt and must still pass manifest and Developer ID verification. Deleted modules stay deleted.
- 104 compilation, signed packaging and affected native/upgrade checks are pending. The 103 results below retain their original scope; unchanged sub-results may be cited explicitly as incremental evidence, never rewritten as a new whole-candidate PASS.

## Signed 103 ordinary-profile observations (retained scope)

- Engineering draft `463793565` now preserves asset `814212954`, `Nearpane-0.0.1-103-public-session-observations.zip` (1,316,787 bytes; SHA-256 `6525eb1937110f569b7c3ac23d50f70f663ebd10c1ba7b55f0114bad49134e3e`). Its manifest SHA-256 is `3285a4502901332086e98747607c9c58beadc449c1603fef8af52ba6268c9049`. The archive contains 119 explicitly allowlisted original files, excluding user databases/media, complete desktop images and lyric PNGs.
- Actual 103 checks covered physical play/pause/next input, a 12-second pause and real cover updates; Riftlet deletion followed by network reinstallation of 103; and Lyrics deletion surviving a normal restart before explicit reinstallation. The original 11 assets, 20 image files and logical hashes of every queue table were unchanged; module-enabled settings were restored. The profile-after receipt SHA-256 is `47ad5c9a93011e637b66f75782090fd2a0c3ab04861e9d157e7f8044af449118`.
- The release owner reviewed 22 / 30 / 15 original ScreenCaptureKit frames of window → region → full-screen mode changes and cancel input, and verified that the real selection windows disappeared. Those same observations exposed the stale feedback obstruction requiring 104. These are preserved 103 results, not release GO or a substitute for the affected 104 native checks.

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
- Window identity uses CGWindowID plus owner PID, not mutable window-frame equality. Pointer-up follows the same window's current bounds; replacement/front-window changes remain rejected. All Nearpane host windows and selection/control panels are excluded. Output uses native `screencapture -l`. Final-candidate native image comparison is pending.
- Proposed geometry: 6pt outer edge, 4pt below the menu-bar safe area, existing 8pt module separation. Empty tray 52pt; mode covers remain 32×28pt maximum and screenshot cells do not shrink under viewport pressure. Native desktop comparison pending.
- Files have their own configurable ten-minute presentation default; expiry does not remove stored copies. Folder entry supports the system file picker; the retained file folder remains directly accessible.
- Menu-bar mark is the existing website n + companion rail, rendered as an 18pt monochrome system template. Website/main-window redesign is not involved.
- Lyric documents retain independent provider recording metadata. Fetch rejects identity changes; automatic cache revalidates current metadata and retires unproven legacy entries. Explicit bindings/local files are retained. Real-player/content qualification remains pending.

## Native regression harness
`python3 -B scripts/acceptance/experience-v23.py build/debug/Nearpane.app` runs the real packaged host on a disposable profile. It preserves the source app and installed 101. It covers native mouse clicks, per-window image comparison against system capture, natural layout, actual cancellation, WindowServer animation keyframes, light/dark board, paused lyric fixture, continuous native scrolling and expiry without data deletion. The receipt distinguishes authored playback fixtures from real-player qualification and has no screenshot fallback. Screen-capture permission failure remains FAIL, never a synthetic PASS.

4a81711d packaged successfully; its test build failed on an async expression inside a synchronous `&&` test macro. The awaited store result is now read before the assertion. A positive upload swallow also blocks re-click during its short presentation-only exit.

## Continued implementation, 2026-11-30

- Window selection now includes application dialog levels, refreshes stationary-pointer highlights while windows move, and excludes all host windows. Native system capture publishes only a confirmed request; cancellation cleans its reserved output even when `screencapture` atomically replaces the inode.
- Capture cover moves between the three slots on a mode change without moving the full-slot hit target; Reduce Motion leaves a stable equivalent. There is no idle oscillation. Screenshot rows retain their normal size across empty/history transitions; file overflow remains directly accessible.
- Known wrong LRCLIB content is rejected by exact source/body fingerprint. Corrected provider content remains eligible. Users can reject a wrong lyric for that track in the existing song menu; music controls and local source files are preserved.
- Upgrade admits the exact already-published, signature-revalidated 101 Riftlet resource on host 103. New downloads remain version 103. A persisted deletion marker takes precedence over a leftover module directory after an interrupted removal.
- The native runner now uses independent-process windows on every attached screen, including overlapping windows and an application dialog, with desktop-routed mouse events and observed delivery. It cannot qualify window identity with its own host windows or bypass hit testing by posting directly to a window.
- The previous 5d9c009 CI failed to compile the animation receipt (`Any` was not Sendable). Receipts now have a typed Sendable boundary. The runner also resolves the executable from the actual bundle metadata.

These are implementation changes awaiting the next macOS build and native run, not release PASS claims.
The production entry has no countdown option (delay is zero); countdown cancellation remains a controller regression, not a claim about a user-facing setting.

## Native review and second checkpoint

- The authorized Mac's installed 101 panel has a 16pt right inset and 16pt gap below the menu bar at a 1920×1080pt / 2× display. The actual readback is in `baseline-101-geometry.json`; its private desktop screenshot is not published.
- Earlier `98dc677` raw WindowServer pictures exposed an extra opaque pad behind screenshot images and a history assertion that passed while the camera remained in view. The pad is removed; the new native test must scroll beyond the actual camera cell and verify its viewport intersection, not merely a positive scroll offset.
- An idle cancel-cover oscillation was removed after rechecking §6.1: the required motion is the mode-to-mode transition. Actual transition keyframes remain subject to visual review; changes in whole-panel image hashes alone are not a PASS criterion.
- `6877fd1` CI failed before runtime because three system SwiftUI environment values are read-only. Their hosting roots now read them from AppKit instead of trying to overwrite them. This is a compilation correction, not a passed native gate.
- The 103 clean-install driver now binds the current version and build instead of rejecting everything except 0.0.0. Existing source, signature, binary and application-copy checks remain required.
- Both `f05bcf2` and `6a445b7` passed optimized application compilation. Debug validation exposed bounded fixture-only Swift concurrency issues (directory enumeration and a menu Timer callback); those are corrected without changing product assertions.
- For this release branch, the focused V2.3 native job now runs first. Unreleased Notes does not consume its runners, and the full release build remains a required explicit dispatch on the final passing revision before signing. This changes execution order, not release qualification.

## Native checkpoint `7ba57bd`

- CI run [46449521085](https://github.com/haohongfei2001-png/nearpane/actions/runs/46449521085) passed 177 scoped tests and packaged the candidate. The first independently owned window now produces the same 458×316 PNG pixels as native system capture (`pixelDifferenceFraction = 0`), while the raw WindowServer list still contains the display-sized Dock host. Its actual hover border matches the target window.
- The single-image expiry, native history scroll and return to the latest end passed. The run then stopped during restoration of the display lifetime / next capture session. Its 223pt clip width exposed a real scrollbar-induced single-column layout; correction and fresh-frame input validation are in progress. The run is not PASS.
- The authorized Mac built the same clean revision using its existing 26.5 SDK. Its 27 SDK lacks the SwiftUI StateMacro plugin; no product change or global SDK change was needed. Native acceptance must execute from a canonical Users checkout because Foundation normalizes private temporary paths differently. The isolation guards remain unchanged.
- Signing identity, the existing `Riftlet-Notary` profile and the pinned Sparkle 2.10.1 archive are available. No 103 release or production feed has been published.

## Native checkpoint `cdd6b8a`

- The actual Mac compiler input list exposed a stale SwiftPM manifest: the lock and generated sources were current, but the app build still compiled an older capture domain. The [failure receipt](failures/9f644375-build-cache.json) records that contradiction. Both build entry points now reevaluate the external-lock manifest, and packaging checks the actual compiler source list and adapted-file hashes. The new Mac build used aggregate `37cd3fb7b7949140498d967b5d3f12339e2d008ba01ffd5ff4932c242526a841` and recompiled the controller; provenance labels alone are not treated as proof.
- On the actual 2× display, five consecutive captures matched native system window images with zero pixel difference: two overlapping same-process windows, a dialog at level 8, a popup at level 101, and a window moved beneath a stationary pointer. WindowServer read back selection level 102 and cancel board level 103. Closing a target between mouse down/up produced no replacement capture. The single-shot expiry/history/return sequence retained the real 240pt, two-column compact latest end.
- Raw cancel-cover keyframes show its real movement between the first and second slots; the intermediate frame was inspected, not inferred from image-hash changes. The run then refused region capture because an existing Apple Screenshot full-display window remained in the WindowServer list. Its readable single-window image was subsequently measured as entirely alpha-zero, with an opaque fixture positive control. This environmental refusal is still a failed run; scoped visibility verification and a full rerun are pending. No final release qualification is claimed.
- The same-source [CI run](https://github.com/haohongfei2001-png/nearpane/actions/runs/46463193054) passed 179 scoped tests and the actual compiler-input gate. Its native region drag produced a 117×96 image with zero system-reference pixel difference, and cancellation left no late image. Full-screen capture was refused at an unidentified 28pt surface in the public cursor-window layer. The next run must record its live signed owner and visible menu-strip intersection before admitting it. An exact executable-identity string in the privacy verifier also exposed an overbroad private-API source scan; the corrected scan still rejects actual private imports and dynamic loading.

## Native checkpoint `9a8c25d`

- Mac region capture now passes at 2× as well: 252×192 pixels, zero difference from the native system reference. The scoped guard verified the exact readable Apple Screenshot overlay as all-zero-alpha before and after capture, without closing that unknown session. No permission, user profile or persistent OS preference was changed.
- The full-screen gesture exposed a real product defect: highlighting the complete display left its entire interior transparent, so WindowServer routed the physical mouse-down through the selection panel. [AppKit documents this transparent-pixel hit rule](https://developer.apple.com/documentation/appkit/nswindow/windownumber(at:belowwindowwithwindownumber:)). The correction retains a 0.01 neutral-alpha input surface; the actual click and host-free image comparison remain required. The new 8-bit component assertion rejects both a transparent hole and an opaque substitute.
- Normal-user permission review also found the inherited `Riftlet` name in Nearpane's denial message and stale capture feedback after recovery. The exact permission error now identifies Nearpane; capture feedback is separate from attachment feedback, with newer actions taking precedence. A real-controller/PNG-import regression covers explicit denial, retry and recovery without changing TCC. This is not a claim that real OS denial/recovery has passed on 103.

## Native checkpoint `9ac3ba1`

- Both the authorized 2× Mac and [1× CI run 46473344055](https://github.com/haohongfei2001-png/nearpane/actions/runs/46473344055) passed all 61 core native assertions, including real full-screen input, continuous capture, native window/region comparison and history anchor retention across arrival and expiry. CI also passed 181 scoped tests. The Mac full-screen output was 3840×2160, matching native dimensions with a 0.00020984 component-difference fraction; the capture dependency's actual input aggregate was `0446ea90029d1709be8ab68f4ce50afb969dc40c6e7e0216c6f1696df2b85d6a`.
- Human review still rejected the horizontal latest end: [the unmodified native image](failures/9ac3ba1-horizontal-expiry.png) shows expired screenshots beneath the compact entries because the top/bottom tray was stretched to the music board's 192pt height. The correction gives that card its own 52/144pt viewport, aligned to the selected outer edge, while preserving music, panel thickness, reservation and continuous history. The visual gate must now verify actual visible collection cells as well as module geometry.
- The Mac visual run completed 12 geometry cases and 24 raw pictures, then refused its menu-icon capture. A separate owned-item probe established that macOS 27 reports `NSStatusBarWindow.windowNumber = 4294967296`, with no corresponding process-owned CGWindowID, although the button is visible in the signed WindowServer menu strip. Menu evidence therefore needs the stable actual button rectangle and authenticated strip, not an invalid window-ID conversion. The CI visual run instead exposed the legitimate Reduce Transparency path: there are no blur views to enumerate. Both outcomes remain failed visual runs until their real rendering paths pass; neither is a product PASS inferred from AX metadata.
- The final full suite also retains older one-row 76pt and edge 16pt expectations. Only assertions contradicted by the now-observed V2.3 52pt / 6pt / 4pt geometry are updated; populated pressure rows, unrelated full-screen insets and independent reservations retain their original checks. The focused suite now includes these affected layout and boundary suites.

## Frozen product candidate `6a071f0`

- The [full macOS 26 candidate run](https://github.com/haohongfei2001-png/nearpane/actions/runs/46484453613) succeeded: 1190 tests / 187 suites, optimized compilation, native packaging and exact source input. The authorized Mac independently passed the same complete suite. [CI input verification](6a071f0/ci-native-input.json) and [Mac suite receipt](6a071f0/mac-full-tests.json) retain their scope and original log digests. The final stale 16pt window-admission expectation now uses the actual V2.3 6pt reserve.
- The exact 2x Mac native run passed 61 core and 23 visual assertions. Original reviewed pixels show the [three-mode cancel cover](6a071f0/03-default-window-cancel.png), [natural fourth slot](6a071f0/04-shot-3-natural-layout.png), [compact top](6a071f0/visual-0-both-top-dark-panel.png), [compact bottom](6a071f0/visual-0-both-bottom-light-panel.png) and [real menu icon](6a071f0/visual-menu-icon.png). These five files are byte-identical to the original Mac PNGs. Complete desktop pictures remain private.
- The 1x [focused CI](https://github.com/haohongfei2001-png/nearpane/actions/runs/46483452161) passed 275 tests / 37 suites and all 61 native core checks. Its first visual state failed before taking a picture because the Reduce Transparency collector could not find the SwiftUI lyric-panel node. The follow-up DEBUG-only observer shares the existing bounded native AX hit-test/parent/visible-children enumeration, retains the pixel/geometry/viewport assertions, and now preserves guarded diagnostic pictures on observation failure. This correction is not yet a new visual PASS.
- Cancel-cover rendering, geometry and state-notification blocks are unchanged since the cdd intermediate frames were reviewed. That narrow animation sub-result is carried forward alongside the new real mode/cancel interactions; the old whole run remains failed. Serial screenshot completion timestamps are not exposure times. The new independent `record-public-animation.swift` has compiled with Swift 6 / SDK26.5; it records the unchanged signed App through a bounded 60Hz SCStream, saves original complete pixels and timing, and never claims animation PASS from hashes. Its first real capture is pending.
- [The frozen signed candidate](6a071f0/signed-candidate.json) has accepted Apple submissions for the native music module, App and final DMG, with stapled tickets and Gatekeeper PASS. It is preserved in private engineering draft 463793565; clean installation run 46489130566 and final real-product checks remain separate. Subsequent validation-tool and evidence commits do not rebuild or relabel this exact 6a product.
- The browser host security gate refused authority to open chatgpt.com. No alternate browser surface or application automation is used to bypass it; real attachment / multiple-image / drag acceptance remains blocked. No public Host release, website replacement or production appcast has been published.
