# 0c42d9a — retained-worker physical chains and two later read boundaries

Exact head `0c42d9ad2d2795b6e2992d136957c8ef0921e781`, tree
`1071dc71713af1d163aacd26eb56cb9848a3068b`, on the existing PR #16 branch.
[Actions run 46251874840](https://github.com/haohongfei2001-png/nearpane/actions/runs/46251874840).
**Qualification remains false.** Neither lane records an actual A idle-observer
staging/confirmation or B coordinated-opening staging/retry hit. Positive
physical chains in this run must not be attributed to those unexercised paths.

| Original layer / lane | Result |
| --- | --- |
| FULL source | PASS: Rust 188; Swift 358 passed, 1 skipped; original native/source checks PASS |
| Complete candidate | Source checks, full build and bundle signature PASS |
| All three independent engine controllers | `FOREIGN_ENGINE_PASS` / verified; cleanup=true; 26 engine hide/restore request attempts each |
| FAST product | **FAIL / R4SwitchReadbackFailed; 7 issued inputs, 6 external double physical confirmations** |
| FULL product | **FAIL / R4SwitchReadbackFailed; 8 issued inputs, 7 external double physical confirmations** |
| Diagnostics formal R4 | `NOT_RUN` |

All 15 external press receipts have issued=true and axError=0. They are actual
AXPress actions on production controls, without a physical pointer gesture
claim. The complete original product results, including the failed last inputs,
are retained. No rerun replaces these outcomes.

## Physical confirmation and transaction completion

FAST uses only worker `e6f9b709-99a1-4d67-9698-5eb3172d54b6`; FULL uses only
`5fcc57ed-d4f1-4865-b781-e6fe33d32baf`. The successful physical prefixes show
outgoing HIDE, incoming SHOW restoration after the first selection, matching
focus witnesses and external double window readbacks in those retained workers.
Every recorded native movement confirmation has two positive full views.

| Lane / input | Target window | Original press-to-double-read latency (ms) |
| --- | ---: | ---: |
| FAST 1 | 53 | 4036.694542 |
| FAST 2 | 55 | 1585.601292 |
| FAST 3 | 56 | 1070.248000 |
| FAST 4 | 53 | 1057.854958 |
| FAST 5 | 55 | 2196.614125 |
| FAST 6 | 56 | 2244.594458 |
| FAST 7 | 53 | No confirmation |
| FULL 1 | 54 | 3114.897292 |
| FULL 2 | 56 | 1914.077000 |
| FULL 3 | 57 | 2593.951875 |
| FULL 4 | 54 | 2179.808083 |
| FULL 5 | 56 | 1915.777583 |
| FULL 6 | 57 | 1749.303458 |
| FULL 7 | 54 | 1926.522917 |
| FULL 8 | 56 | No confirmation |

The original percentile labels are FAST p50=1585.601292, p95=max=4036.694542,
samples=6; FULL p50=1926.522917, p95=max=3114.897292, samples=7. They are retained
as receipt labels, not recomputed statistical medians or a controlled speed
comparison against other runners.

Physical confirmation is not final transaction completion. FAST records five
`navigation-job-superseded` events. FULL records seven; the last carries the
incomplete-state reason after the failing verification read below. That UI event
label is not proof of a clean typed superseded recovery. The run must not be
summarized as six or seven finally settled transactions. Later RELEASE returns
are not successful HIDE/SHOW operations for the last requested selection.

## FAST: an observer result arrives during foreground metadata drain

Line numbers refer to decompressed `fast-product.stderr.log.gz`.

The existing held-opening helper is exercised during the second input:
line 545 stages incomplete revision 42, line 548 logs the retry with current
sequence 14, and line 551 returns complete revision 43. Revision 44 supplies the
closing directory; line 560 completes Witness sequence **15**, after the normal
successful sequence increment. This is an existing held-opening path, distinct
from A and B.

The seventh press targets 53 at 760.034555500. The prior selection yields, and
the new selection completes Witness sequences 96 and 97. Its HEALTH request
also returns PASS. The later interruption has this directly recorded order:

| Line / uptime | Original fact |
| --- | --- |
| 2292, 760.560385042 | Witness metadata scope reserved with pendingProducer=true and pendingPublisher=true |
| 2293, 760.565385583 | Observer revision 231 returns catalogComplete=false; native read 20.077333 ms |
| 2294, 760.581082417 | Revision 231 is published while dispatching=true |
| 2295 | Metadata scope ends with drained=false |
| 2296, 760.586452875 | New selection reports interrupted |
| 2297–2307 | RELEASE_SPACES returns PASS, owned=0 |

Revision 231 has only `windowRosterChanged`, with accepted window count 20→19.
No exact disappearing window or AX role facts are retained. It cannot be
classified as a known nonordinary extra window. Revision 232 is another bad
sample during release, not the earlier interruption's first evidence.

The observed boundary is an active owner's pending observer and foreground
metadata drain. It is not cold preparation C. The raw trace does not separately
name the exact throwing guard; the ordered publication, undrained scope and
interruption are preserved without inventing a historical WAL snapshot. No
successful target-53 focus witness is recorded for the seventh input. Its later
native return to home belongs to RELEASE, not a successful seventh selection.

## FULL: final verification gets seven unavailable AppKit owner lookups

The seventh input already has its external double confirmation at
1836.607517750. Its final internal verification remains active. In decompressed
`full-product.stderr.log.gz`:

| Line / uptime | Original fact |
| --- | --- |
| 2549, then 2564 | Complete Witness sequences 111 and 112, focus still target 54 |
| 2566–2567 | Witness scope `0557A7F9-04F2-4FD5-9AB2-E5790703E0A5` reserved and drained; no pending producer/publisher |
| 2568–2569 | Revision 252 created by `metadata-owner`, then starts |
| Native interval | **1836.903310500–1836.924324542**, duration 21.014042 ms |
| Eighth press | Target 56 at **1836.916520958**, after this native read has begun |
| 2570, 1836.917034542 | Eighth navigation selection is submitted while the previous job runs |
| 2572 | Revision 252 returns incomplete: first accepted=19, second accepted=0; second ownersChecked=7, ownersUnavailable=7, ownersAccepted=0 |
| 2574, 1836.931669333 | Witness rejects `opening-roster`, `home-catalog/catalog-complete`; sequence remains 112 |
| 2576–2582 | Previous job ends with the incomplete-state reason; eighth job dequeues, receives ordinary Dock confirmation, then reports interrupted |
| 2621–2629 | Original worker RELEASE_SPACES passes, owned=0 |

The specific native failure point is **seven nil results from
`NSRunningApplication(processIdentifier:)` in the second census**. At this exact
head, `NearpaneDesktopReader/Reader.swift` line 131 creates that optional object,
and line 141 increments ownersUnavailable only for `app == nil`. This is not an
AX role error count. The existing receipt does not record each PID's lower-level
cause, and does not establish that seven processes exited.

### Source interpretation and limits

`StageGroupCoordinator.verifySelection` performs three ordinary confirmation
reads (lines 726–763), reached after the switch effects at line 1000. Post-HIDE
Witness sequences 109/110 complete; final verification sequences 111/112 then
complete; the third confirmation's opening fails before sequence 113. This
identification uses source and trace ordering, not a separately logged caller
label. It is neither a closing-directory rejection nor a coordinated HIDE/SHOW
preflight, cold preparation or idle observer read.

The source requires current intent immediately before each verification read
(line 727, definition 520–523). The next press and navigation submission arrive
after the native read starts. This supports the seventh job being current at
read admission; it does not make the later owner-lookup failure a consequence
of the eighth click. No per-census subcall timestamps or stack samples resolve
the cause of those nil lookups.

Reader and OverviewReaderService run on the separately spawned reader process's
MainActor. Dock native queries use the Host's dedicated dock-observation queue;
the external press helper is another process. Adjacent Dock reads are ordinary:
1836.652940792–1836.653861500 before the bad read, and
1836.933639375–1836.934991333 afterward. The AXPress interval overlaps the native
read, but no shared actor or causal interference is established by that overlap.
The FAST observer-drain scheduling proposal does not cover this FULL read.

## Cleanup, coverage and retained evidence

Original cleanup=true is retained in all three lanes. Both product shutdowns
report released=true, with two external observations of the original windows
at home and their frames preserved. Each product worker terminates with
engineDestroyed=true, pendingDrained=true and owned=0. No native request terminal
failure appears in either product trace; the later read boundaries above still
make both formal products FAIL.

FAST has 65 paired Dock polls; FULL has 75. All are ordinary, with zero expiry
and zero UNKNOWN in this sample. A idle staged/confirmed and B coordinated
staged/retry counts are all zero. The new Dock failure-detail branches are not
exercised. All eight Host main-thread sample receipts remain
`NOT_RUN / diagnosticsDisabled`; no main-thread responsiveness claim follows.

The manifest retains original source summary/XML/native regression logs,
candidate, all runtime/engine/product results, complete product stderr, both
worker traces, all 15 actual external press requests/results, final ledgers and
disabled-sampling receipts. Each original byte stream and gzip has a SHA-256
hash and an original artifact path; each archive digest matches the exact-head
GitHub artifact. Derived files retain line anchors and label source inference.
Native movement lists include canary and cleanup operations, which must not be
relabelled as user-selection successes. No test result is rewritten, no CI rerun
is substituted, and no overall speed, stability or release qualification is
claimed.
