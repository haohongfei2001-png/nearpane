# Nearpane 0.0.2 - development and release record

## Current state

IN DEVELOPMENT / NATIVE VALIDATION. No 0.0.2 production release or update feed has been published.

- Branch: `feature/0.0.2-experience-v24`; base: `5f0ad2d5c5363f1e3dffe1e86cc1e50ff1190861`.
- Independent draft PR: https://github.com/haohongfei2001-png/nearpane/pull/40.
- Confirmed production baseline: 0.0.1 (105), source `530027fb992a1f756993a199c39c6441d1095805`, merged PR #35; formal release `nearpane-v0.0.1`.
- Public `https://nearpane.com/release.json` read back on 2026-12-01: GO, build 105; DMG SHA-256 `a31d5d1728726a6ad397088627bb0685cdd4c9ba35a43109ea58200e6ca920c8`. The installed App remains 105; its process has now exited normally after the recovery investigation below.
- V2.4 implementation and design files are committed. Product qualification is recorded by individual native checks; this does not label the complete design or a public 107 package as already verified.
- Candidate build reserved: 107. Build 106 is used by a separate unpublished R4 0.1.0 engineering candidate. PR #16 and its branch remain separate.
- Distribution preset stays Music Board preinstalled/enabled for new users; Screenshot and Files optional; no experimental Spaces, Saytile or Notes in the public catalog.

## Implemented changes under validation

| Finding | Product consequence | Owner |
| --- | --- | --- |
| Public Host used an unavailable desktop provider | Connected the existing sealed read-only reader, with a silent AX readiness check and the existing permission page | implemented |
| Old strip plus independently placed panel | Replaced with one 44pt rail / same-panel original boards, four edges, safe area and native animation | implemented |
| View replacement could reset history or lower active cancellation below capture selection | Retained module-owned viewport anchor and shared window-level leases | implemented |
| Empty tray retained the removed folder action | Removed fake file control; whole-board neutral drag feedback and complete batch acceptance | implemented |
| Warehouse lacked explicit screenshot disposal | Added owned-media Trash action and interruption recovery, including disabled-module warehouse reopening | implemented |
| Compact music always painted a cover | Artwork follows actual controls visibility | implemented |
| Same-track asynchronous publication could overwrite a newer pause/seek | Guarded publication generations and late MediaRemote identity resolution | implemented |
| Build107 did not inherit the build105 installed-resource exceptions | Extended exact immutable 101/103/105 resource pins after byte-for-byte comparison; preserved original signed manifests | source regression passed; actual installed-upgrade run pending |

## Design deliverables

The complete [V2.4 authority](../../../design/NEARPANE-VISUAL-AUTHORITY.md), [interaction specification](../../../design/INTERACTION-SPEC.md), [12-page atlas / editable SVG and generation source](../../../design/v24/README.md), and [tokens](../../../design/v24/tokens.json) are committed. All twelve exported pages were visually reviewed. They are explicitly design specifications, not application screenshots.

Geometry is unified at 44pt thickness, 32pt controls, 6pt spacing/insets, 14pt radius, 44pt expanded header and 180ms motion. Fresh profiles enable fullscreen tools; legacy missing preferences and explicit capture opt-outs stay closed until a deliberate new choice. Existing scope exclusions and the owner-confirmed mature boards remain authoritative.

## Actual verification checkpoint — 2026-12-01

### Latest observed results

- `b4db9603b7c814e7ee4ff8f78d234cbd1a5b5ed0`: the primary fullscreen interactions again completed; the optional empty-desktop return remained **FAIL** because the actual reader supplied no positive empty-display proof. The [unchanged original receipts](development-evidence/native-b4db9603/review.md) record zero work windows, `observation=unknown`, and no ordinary panel. The corrected cleanup did observe all nine temporarily hidden applications visible again across RunLoop turns. The separate menu-only run also remains **FAIL / UNQUALIFIED** before pixel capture because an intersecting surface was not authenticated. New bounded diagnostics retain the exact raw surface blocker without changing admission rules.
- CI `46670395141` stopped at the source gate before native work: the menu-only verifier had duplicated an Apple WindowServer identity path. The verifier now reuses the existing Apple owner check; no source-gate exception was added, and all 20 dependency-gate tests pass. New native results remain pending.
- `f0b73f5e91d78a7d93731096408f0540bb281b2f`: actual fullscreen rail/expansion, capture-mode/cancel continuity, real hover on the mounted music board, all four edges, explicit opt-out/re-enable and return to an ordinary desktop completed. The optional empty-desktop stage exposed a fixture error: `NSRunningApplication.hide()` returned false before the real hidden state arrived, and the old cleanup incorrectly used that return value. Overall receipt remains **FAIL (104 checks)**. The release owner subsequently restored all nine original-visible applications using original PID plus kernel-birth bounds and observed every surviving application visible. This is separate cleanup evidence, not a retroactive empty-desktop PASS. The new fixture uses actual state across RunLoop turns and awaited cleanup; its new native run is pending.
- `7271653f1122cc95910841e19a4826789fa835c6`: the real V2.3 desktop runner completed **73/73 product checks** and its automatic visual receipt completed **23/23**. Manual inspection then found that the menu-icon crop did not identify the Nearpane mark. That individual visual item remains **unqualified**, despite the automatic receipt. The owned sidebars, capture/cancel and module-combination images retain their independently reviewed scope; this is not an all-menu-visual PASS.
- `6282f87054cf9ef6b2b5200ce33ea0fb31239611`: real native fullscreen entry, the 44pt rail, same-panel expansion, all three capture-mode selections, active-capture collapse and the reachable rail cancel completed. Domain/model identity and no late screenshots were checked. The run then failed to discover the mounted music board's native container before the hover stage; the **overall V2.4 result remains FAIL**. `b76ed7c3` repeated that same discovery failure. Both failures are retained on the authorized Mac.
- Local source `e089ffb3` completed **60 changed-path tests in 22 suites**; `9c344245` completed **32 focused recovery/dispatch/AX tests in 5 suites**. The [log-bound receipts](development-evidence/source-tests-followup.json) retain exact log sizes/hashes and scope. The latter includes the new Mission Control/App Exposé recovery protection. Model tests do not qualify actual recovery of a signed 107 process.
- macOS 26 CI `46656692061` on `e089ffb3` confirmed the read-only AX window-number compatibility fix using an actual independent ordinary/fullscreen target. It reached actual rail interaction and expansion, then failed the missing expanded AX group. A later native Mac run above verified that specific group fix; other CI and product scopes remain separate.
- The legacy 105 recovery investigation is [recorded precisely](development-evidence/legacy-105-recovery-observation.md): its journal retired while Chrome retained the adjusted width, one explicit identity-bound manual AX resize restored the original geometry, then 105 exited normally. This is **not automatic recovery PASS**. The daily profile's original effective avoidance preference must be restored through normal UI when the successor takes over.
- [Release execution](RELEASE-EXECUTION.md) now binds the existing signing/notary inputs and an isolated home for private update rehearsal. **No formal 107 App/DMG has yet been signed, notarized, installed through Sparkle or publicly released.**

### Earlier checkpoints, retained with their original scope

- Authorized Mac: macOS 27.0 / Swift 6.4; independent checkout `nearpane-v002-experience`. Existing `/Applications/Nearpane.app` is still 105.
- Source `0ad7defd325907f52ba817d49a5eac35ce065a5e` compiled successfully, including the new V2.4 native acceptance host and independent fullscreen target.
- The first completed changed-path run executed **299 tests in 51 suites**, with **13 reported issues**. Eight were the installed-module upgrade bug above; four were two horizontal-layout assumptions in the new fullscreen test; one was the music component fixture showing controls without holding a real interaction state. This checkpoint is **not PASS**. The follow-up fixes require a new run; no count is substituted for product acceptance.
- Dependency pin tests: 20 passed. Public packaging rejection tests: 12 passed. Appcast tests: 9 passed. Installation-smoke gate tests: 4 passed. Native fullscreen checker script tests: 8 passed. These are source/tool tests, not notarization, installation or live-product evidence.
- The existing `Riftlet-Notary` credential profile responded successfully to a read-only history check. Existing pinned Sparkle publishing tools are present. No new certificate, key or account was created.
- Follow-up source `9539cf9ac8ccf39425590b2a2e2cc80302f45e55` completed **305 tests in 52 suites, all PASS** on the authorized Mac. The [bounded source receipt](development-evidence/source-tests-9539cf9a.json) binds the original log SHA, environment and exact scope.
- Source `bc0bd5b5beb6162af6100c5db36845ad75174de2` built successfully in an isolated `/private/tmp` candidate output. Finder metadata on File Provider storage had invalidated nested signing; the incremental build fix removes only copied FinderInfo/ResourceFork and permits private debug output. It leaves source caches, user files and helper identities intact.
- The first real V2.4 runner is [FAIL before fullscreen entry](development-evidence/native-bc0bd5b5-receipt.json): its raw executable target lacked a normal application bundle identity and was rejected by the production reader. The target is being packaged as a real independent app; production classification is not relaxed to manufacture PASS.
- The inherited desktop runner obtained a [real WindowServer empty-board image](development-evidence/desktop-bc0bd5b5-empty.png), then [failed an obsolete two-entry assertion](development-evidence/desktop-bc0bd5b5-receipt.json). V2.4 has one camera cell and whole-board file reception; historical native viewport assertions are being migrated. This partial image is not a completed screenshot/cancellation qualification.
- GitHub run `46639516664` stopped before Swift tests because a cached GitHub Sparkle download redirect returned HTTP 618 `jwt:expired`. A same-pinned-asset, single fresh-redirect retry retains exact archive/framework hashes; its 11 tool tests pass locally. The CI failure is retained as infrastructure evidence, not reported as a product PASS.
- An attempted normal quit of installed 105 exposed a window recovery problem: failed quit resumed avoidance and could readjust previously restored windows. The 107 implementation keeps the saved preference but remains in restoration-only mode until an explicit setting choice; it also reports actual recovery reasons. The historical failed-quit state is superseded by the precise later observation above; it is not deleted or rewritten as a successful automatic restoration.
- At this earlier checkpoint the native fullscreen and desktop capture suites were pending. Their later partial/full outcomes are listed above. The final exact signed candidate remains pending; no signature/notarization, install/upgrade or release qualification is inferred from source tests.

[Historical module resource comparison](module-resource-compatibility.json) contains the actual immutable ZIP readback and exact resource scope. It does not claim macOS signature checks or build107 execution.

## Evidence policy

Native screenshots, physical actions, domain results and transition preservation are recorded separately. Design vectors are specifications, never runtime proof. Only changed or directly affected paths are rerun; inherited 0.0.1 receipts retain their precise source and scope. No release status is inferred from compilation or test counts.

Production download and signed update feed remain on 105 until the final candidate qualifies. Subsequent checkpoints must append or supersede these precisely scoped results; historical failures remain attributable to their actual source.
