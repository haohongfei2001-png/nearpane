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
| Build107 did not inherit the build105 installed-resource exceptions | Extended exact immutable 101/103/105 resource pins after byte-for-byte comparison; preserved original signed manifests | implemented; native rerun pending |

## Design deliverables

The complete [V2.4 authority](../../../design/NEARPANE-VISUAL-AUTHORITY.md), [interaction specification](../../../design/INTERACTION-SPEC.md), [12-page atlas / editable SVG and generation source](../../../design/v24/README.md), and [tokens](../../../design/v24/tokens.json) are committed. All twelve exported pages were visually reviewed. They are explicitly design specifications, not application screenshots.

Geometry is unified at 44pt thickness, 32pt controls, 6pt spacing/insets, 14pt radius, 44pt expanded header and 180ms motion. Fresh profiles enable fullscreen tools; legacy missing preferences and explicit capture opt-outs stay closed until a deliberate new choice. Existing scope exclusions and the owner-confirmed mature boards remain authoritative.

## Actual verification checkpoint — 2026-12-01

- Authorized Mac: macOS 27.0 / Swift 6.4; independent checkout `nearpane-v002-experience`. Existing `/Applications/Nearpane.app` is still 105.
- Source `0ad7defd325907f52ba817d49a5eac35ce065a5e` compiled successfully, including the new V2.4 native acceptance host and independent fullscreen target.
- The first completed changed-path run executed **299 tests in 51 suites**, with **13 reported issues**. Eight were the installed-module upgrade bug above; four were two horizontal-layout assumptions in the new fullscreen test; one was the music component fixture showing controls without holding a real interaction state. This checkpoint is **not PASS**. The follow-up fixes require a new run; no count is substituted for product acceptance.
- Dependency pin tests: 20 passed. Public packaging rejection tests: 12 passed. Appcast tests: 9 passed. Installation-smoke gate tests: 4 passed. Native fullscreen checker script tests: 8 passed. These are source/tool tests, not notarization, installation or live-product evidence.
- The existing `Riftlet-Notary` credential profile responded successfully to a read-only history check. Existing pinned Sparkle publishing tools are present. No new certificate, key or account was created.
- A debug app build and the dedicated GitHub macOS V2.4 workflow are in progress. Native WindowServer state images, physical clicks, business-result receipts and the final exact signed candidate remain to be recorded.

[Historical module resource comparison](module-resource-compatibility.json) contains the actual immutable ZIP readback and exact resource scope. It does not claim macOS signature checks or build107 execution.

## Evidence policy

Native screenshots, physical actions, domain results and transition preservation are recorded separately. Design vectors are specifications, never runtime proof. Only changed or directly affected paths are rerun; inherited 0.0.1 receipts retain their precise source and scope. No release status is inferred from compilation or test counts.

Production download and signed update feed remain on 105 until the final candidate qualifies. Subsequent checkpoints must append or supersede these precisely scoped results; historical failures remain attributable to their actual source.
