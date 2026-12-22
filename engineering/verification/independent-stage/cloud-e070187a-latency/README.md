# e070187a: exact R4 failures and the next bounded repairs

Tested revision: `e070187ad42d310f10ced1509897e21035ec8554`.
[Native run 46143897444](https://github.com/haohongfei2001-png/nearpane/actions/runs/46143897444)
completed on 2026-11-28 with failure. Its previous PR description still said
running; that is not the terminal result. This record concerns that exact source,
not the later repairs. Qualification remains false.

## Results

| Gate | Exact result |
| --- | --- |
| Swift source | 311 test functions / 51 suites, one issue in the `cancelled` parameter of `aHideCanReorderOnlyTheIncomingStackAndLateRepairStillRequiresTheOriginalIntent`; final release throws `recoveryRequired` |
| Other source / packaging | Rust 188 PASS; existing native C checks PASS; complete candidate and strict signature build PASS; source gate remains FAIL |
| FAST R4 | Nine real AXPress inputs, eight double physical confirmations, then a passive worker health timeout; join, member and later lifecycle gates not reached |
| FULL R4 | One successfully issued AXPress, no double physical confirmation before the original input + 8 s deadline; product result UNKNOWN, original cleanup false |
| Return evidence | FAST cleanup true. FULL later has external double original-home/frame confirmation and original-worker owned-zero close; these facts do not replace its failed product shutdown receipt |

FAST's original `switchLatencyMS` receipt reports eight samples, p50
**1324.058125 ms**, p95/max **1666.713083 ms**. The separately computed arithmetic
median is 1331.137479 ms; it is not mislabeled as the original receipt's p50.
These are foundation-debug physical confirmations, not release benchmarks or
proof of every transaction's final settlement.

## Failure attribution

FAST's ninth selection follows a passive `spacesHealthPreparation` taking 622 ms
for one slot member. The subsequent `health-owned-readback` exhausts the original
650 ms budget at 665 ms; the next NP_HEALTH receives the sticky RestoreFirst
result (detail 218). This differs from the prior revision's join failure. All
131 witnesses total 9360.643 ms and 95 worker requests total 2774.985 ms, including
failed work and cleanup; those sums are not normal-switch latency.

FULL's first AXPress returns successfully in 75.4475 ms. Its first complete
witness takes 4808.638 ms, including 3070.001 ms in the opening directory and
268.112 ms in physical window observations. A final physical sample before the
deadline matches visibility, original frames and exact focus, but the required
second sample is absent. Shutdown cancels the still-active HIDE post-witness.
The original product records `released=false`, `cleanup=false` and UNKNOWN.

## Source repairs motivated by these observations

1. Preserve an explicitly verified focus when actual cancellation interrupts a
   fully sealed HIDE/SHOW/FOCUS prefix. The original owner's release must still
   restore windows, obtain two fresh complete unchanged samples, and close the
   original worker. Unknown writes, layout changes and changed identities/focus
   do not gain release permission.
2. Answer the worker's departure question with one exact CG window description
   and paired kernel process births. It does not need an additional whole-screen
   visible-window inventory or window geometry. Missing/malformed observations
   remain unknown; subsequent full physical health checks and the 650 ms budget
   are unchanged. The old 622 ms preparation lacks inner timing, so the eliminated
   scan is not yet proven to explain that entire outlier.
3. Overlap up to four independent retained-window read-only receivers inside each
   witness. Every AX/CG/identity/membership check remains, followed by the same
   closing directory and global-focus comparison. Structured children must drain
   before success, failure or cancellation returns; window writes remain serial.

These repairs require their own source/native receipts. No performance gain,
complete R4 acceptance, main integration or release is inferred from this run.

## Original evidence

`manifest.json` identifies original artifact paths and exact SHA-256 values.
The compressed runtime summaries, original product receipts and Host stderr
preserve both lanes, including worker phase records. `full-swift.xml`, source
summary and candidate receipt preserve the separate source/build conclusions.
`analysis.json` is derived, with original percentile labels kept distinct.

Current main product rules were checked at
`825af38cbe7f7dab2155d7f3aaae5518fc1e85c6`. This remains the existing PR #16 engine
specialist branch; the newer unified host, V2 visual implementation and Notes
interaction changes on main are not replaced by this older branch's app sources.
