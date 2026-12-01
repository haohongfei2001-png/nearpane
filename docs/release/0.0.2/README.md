# Nearpane 0.0.2 - development and release record

## Current state

IN DEVELOPMENT. No 0.0.2 production release or update feed has been published.

- Branch: `feature/0.0.2-experience-v24`; base: `5f0ad2d5c5363f1e3dffe1e86cc1e50ff1190861`.
- Confirmed production baseline: 0.0.1 (105), source `530027fb992a1f756993a199c39c6441d1095805`, merged PR #35; formal release `nearpane-v0.0.1`.
- Public `https://nearpane.com/release.json` read back on 2026-12-01: GO, build 105; DMG SHA-256 `a31d5d1728726a6ad397088627bb0685cdd4c9ba35a43109ea58200e6ca920c8`. Authorized Mac currently runs 105.
- Current source already contains the owner's December 1 V2.4 decisions, but not all implementations. This increment completes V2.4; it does not label the new design as already native-verified.
- Candidate build reserved: 107. Build 106 is used by a separate unpublished R4 0.1.0 engineering candidate. PR #16 and its branch remain separate.
- Distribution preset stays Music Board preinstalled/enabled for new users; Screenshot and Files optional; no experimental Spaces, Saytile or Notes in the public catalog.

## Confirmed changes in progress

| Finding | Product consequence | Owner |
| --- | --- | --- |
| Public Host uses an unavailable desktop provider | Fullscreen settings receive no actual native fullscreen observation | fullscreen implementation |
| Old 104 x 28 strip plus independently placed panel | Contradicts same-surface compact edge rail | fullscreen implementation |
| Empty tray retains the removed folder action | Unnecessary occupied content slot; no drag acceptance feedback | tray implementation |
| Warehouse has no explicit screenshot deletion | Permanent owned media cannot be removed from the product | tray implementation |
| Compact music always paints a cover | Contradicts hover-only cover rule | music implementation |
| Same-track asynchronous publication can overwrite a newer pause/seek | Brief stale playback state and lyric position | music implementation |

## Evidence policy

Native screenshots, physical actions, domain results and transition preservation are recorded separately. Design vectors are specifications, never runtime proof. Only changed or directly affected paths are rerun; inherited 0.0.1 receipts retain their precise source and scope. No release status is inferred from compilation or test counts.

The next status update will replace this development table with exact commits and measured results. Production download and signed update feed remain on 105 until the final candidate qualifies.
