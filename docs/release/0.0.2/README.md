# Nearpane 0.0.2 - development and release record

## Current state

IN DEVELOPMENT / NATIVE VALIDATION. No 0.0.2 production release or update feed has been published.

- Branch: `feature/0.0.2-experience-v24`; base: `5f0ad2d5c5363f1e3dffe1e86cc1e50ff1190861`.
- Independent draft PR: https://github.com/haohongfei2001-png/nearpane/pull/40.
- Confirmed production baseline: 0.0.1 (105), source `530027fb992a1f756993a199c39c6441d1095805`, merged PR #35; formal release `nearpane-v0.0.1`.
- Public `https://nearpane.com/release.json` read back on 2026-12-01: GO, build 105; DMG SHA-256 `a31d5d1728726a6ad397088627bb0685cdd4c9ba35a43109ea58200e6ca920c8`. Authorized Mac currently runs 105.
- Current source already contains the owner's December 1 V2.4 decisions, but not all implementations. This increment completes V2.4; it does not label the new design as already native-verified.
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
- An attempted normal quit of installed 105 exposed a window recovery problem: failed quit resumed avoidance and could readjust previously restored windows. The 107 implementation now keeps the saved preference but remains in restoration-only mode until an explicit setting choice; it also reports actual recovery reasons. The installed 105 process and its pending recovery journal remain intact. New focused tests and actual recovery validation are still required.
- Native full-screen physical clicks, transitions and empty-desktop return, the completed desktop capture suite and the final exact signed candidate remain pending. No 107 signature/notarization, install/upgrade or release qualification is inferred from the source tests.

[Historical module resource comparison](module-resource-compatibility.json) contains the actual immutable ZIP readback and exact resource scope. It does not claim macOS signature checks or build107 execution.

## Evidence policy

Native screenshots, physical actions, domain results and transition preservation are recorded separately. Design vectors are specifications, never runtime proof. Only changed or directly affected paths are rerun; inherited 0.0.1 receipts retain their precise source and scope. No release status is inferred from compilation or test counts.

Production download and signed update feed remain on 105 until the final candidate qualifies. Subsequent checkpoints must append or supersede these precisely scoped results; historical failures remain attributable to their actual source.
