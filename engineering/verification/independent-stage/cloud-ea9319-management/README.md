# ea9319 — foreground management handoff and continuing native boundaries

Exact source `ea9319e8e684196d360a3ce590517f1313adc80f`, tree
`3a05930df25b2a77ac5c15cba42cbde22aaaa808`, on the existing PR #16 branch.
[Actions run 46245543905](https://github.com/haohongfei2001-png/nearpane/actions/runs/46245543905).
**Qualification remains false.** Native instrumentation in this head changes no
query, deadline, guard, or window operation.

## Outcome and first-failure order

FULL demonstrates three successive real R4 inputs through **the same worker**,
including two real SHOW restores, matching focus changes, outgoing HIDE moves
and three external double physical confirmations. It then loses authority when
a fresh Dock read returns **UNKNOWN**. That result is consumed before a parallel
identity-only description read finishes its 687.719 ms stall. A fourth input
starts a new worker and independently fails cold panel initialization at
323.438 ms. These are distinct events; the health timeout is not the sole or
first observed cause of Host invalidation.

| Layer / lane | Original result | Meaning |
| --- | --- | --- |
| FULL source | PASS | Rust 188 passed; Swift 330 passed, 1 skipped; native binding/departure/file identity and worker protocol checks PASS |
| Complete candidate | PASS | Original source, full-build and bundle-signature receipt PASS |
| FAST / FULL independent engine controllers | PASS | Foreign-window engine tests, separate from formal R4 input |
| FAST product | FAIL | Two real AXPress inputs, one double confirmation; second input stops on a genuinely incomplete foreground catalog |
| FULL product | FAIL | Four real AXPress inputs, three double confirmations; native and system-ownership boundaries below remain |
| Diagnostics lane | `FOREIGN_ENGINE_PASS` | Cleanup true, 26 attempted engine write requests; R4 `NOT_RUN` |

The AXPress receipts are actions on the production R4 accessibility controls,
not direct engine invocations. They do not claim physical pointer gestures.
Source/build success does not establish product or release qualification.

## FULL: three inputs through the retained worker

The original worker is
`spaces-worker-a29f35b0-cd32-4aee-a336-a699c62ca61a.jsonl`.
`manifest.json` maps every original worker name to its retained compressed file.

| Input | Real state transition in that worker | Original physical confirmation |
| --- | --- | --- |
| Window 55, press 1373.053911125 | Focus witness becomes FixtureA PID 45764 / window 55. HIDE 57 → Space 33 and 58 → Space 34 both complete with two positive views. | 1374.658079625; **1604.144583 ms** |
| Window 57, press 1375.002797375 | Existing current-card → owned-member fallback queues, previous selection is superseded, SHOW 57 → home 12 completes, focus becomes 57, and HIDE 55 → Space 35 completes. | 1376.297490542; **1294.691458 ms** |
| Window 58, press 1376.630170417 | The actual AX identifier is `native-held-group:91F3FA74-4002-42AC-B51E-E9417F367C25`. SHOW 58 → home 12 completes, focus becomes FixtureB PID 45971 / window 58, and HIDE 57 → Space 36 completes. | 1377.694926667; **1064.753583 ms** |

The two native SHOW confirmations take 51.442 and 40.488 ms respectively and
return within the original confirmation bound. Complete focus witness changes
are recorded at host lines 245, 656 and 951; those are observation timestamps,
not separate logged timestamps of each AX setter.

Physical confirmation and final transaction completion remain distinct. The
first transaction is superseded by the second input before its final exit. The
second owned-member selection explicitly exits `completed=true` at host line
779, uptime 1376.576835125. The third is interrupted after the Dock result below.
Thus the first three physical confirmations do not establish durable continuity
after the third selection, and do not qualify the remaining group/lifecycle tests.

The original percentile labels are `p50=1294.691458`,
`p95=max=1604.144583`, `samples=3`. These values describe this run only. There is
no controlled comparison against earlier runners, machines or loads.

### The first observed ownership revocation is Dock UNKNOWN

Line numbers refer to decompressed `full-product.stderr.log.gz`.

| Line / uptime | Original fact |
| --- | --- |
| 1041, 1378.083393708 request | Poll `86EA1469-D8C9-4913-8D84-831B62BB1147` is created |
| 1042 | Native interval 1378.083621083–1378.327268083; result `unknown`, evidence `missingOrUnboundedDockChildren` |
| 1043, 1378.327608458 | The current matching poll is consumed |
| 1044, 1378.327752542 | Dispatch eligibility changes true → false; disposition `system`, Mission Control `unknown` |
| 1045 | Active witness metadata scope ends |
| 1046–1047 | Overview reader is reaped; original failure is `CancellationError`, no response frame received |
| 1049–1052 | Revision 103 exits at `reader-epoch-check`, no fresh result; witness rejects `fresh-directory`; navigation records superseded |
| 1054–1056 | A later Dock read becomes ordinary again |
| 1059–1066 | RELEASE_SPACES returns PASS with owned=0 |

This poll waits only 0.227375 ms before native execution, runs for 243.647 ms and
is consumed 0.340375 ms after the native end. It is **not** a queue-delay or
750 ms expiry failure. The current evidence label combines AX count failure,
count outside 1...16, copy failure, unexpected type and count mismatch. It does
not record which subcondition failed or its AX return code.

Source interpretation: `DisplayPanels.publishOwnership` maps unknown to system
disposition, calls `StageWindowEngineHost.systemTakesOver` (freeze and begin
release), and revokes navigation availability. This agrees with the recorded
eligibility change, scope end and reader cancellation. A transient unknown is
not reclassified as ordinary in this evidence or treated as a successful poll.
The `reader-epoch-check` step tests both task cancellation and epoch validity;
the subsequent after-action record has `epochMatches=true`. The recorded
cancellation/reaping therefore does not establish that the request epoch changed.

### Parallel identity-only health read, followed by a separate cold launch

While that Dock request is running, the first worker's lines 945–948 record:

- Identity-only departure read for window 57 starts at 1377.957756958 and ends
  at 1378.645491333. Its exact-window description costs **687.719 ms**; total
  departure read is 687.734 ms. It still positively identifies the original
  window (`state=0`, `phase=original`).
- Health preparation reaches 687 ms against its 650 ms budget, then reports
  status 4 / detail 217 and zero complete observations; elapsed time is 688 ms.

The Dock unknown was already consumed at 1378.327608458, **before** this
description returned. The native health stall is a real parallel bottleneck,
not evidence that it alone triggered the earlier Host ownership revocation.

Fourth input window 55 starts at 1379.900467917. Its new worker
`spaces-worker-3db25628-7a29-4347-9015-4711491c790f.jsonl` records the separate
launch failure in lines 6–12:

- Main-queue admission is **0.058 ms**.
- `panel-init` is **323.438 ms** and the entire panel call is 329.867 ms.
- The original event label is `main-queue-timeout`, followed by launch `open`
  status 2 / detail 217. The measured delay is in the panel call, not admission.
- Host line 1206 returns the LAUNCH request after 403.560917 ms, flags 0/owned 0.

The fourth selection reaches no successful user-selection HIDE/SHOW. Later
automatic activation of another worker does not replace that input. At the last
external read, requested window 55 remains hidden in Space 39, window 58 is
visible on home 12, and foreground PID 45971 differs from expected 45764.

## FAST: management sees the new foreground result, including a real failure

The first input targets window 54 at 617.472346000. Its complete focus witness
becomes PID 14837 / 54, both outgoing HIDE requests succeed, and the external
double confirmation takes **1589.224917 ms**. Group choice then completes true
at 619.323451875.

The original worker does not survive to the second input. Observer revision 37
is published incomplete at host line 463, then RELEASE_SPACES runs at lines
464–474. Its first issue is a one-sided appearance of extra window 84:
`windowRosterChanged` plus `windowIdentityOrBounds`. Its AX role was
`notRequested`; a 66 × 20 frame does not prove that it was nonordinary.
Revision 38 is read during release and includes real window 57 returning home;
it must not be retrospectively presented as the first release cause.

Second input window 56 starts at 621.041913833 and launches another worker.
Focus becomes 56 at 624.531330667. HIDE 54 → Space 37 succeeds. Before HIDE 57,
the opening catalog fails:

| Original line | Direct evidence |
| --- | --- |
| 720 | Last UI observer publication before failure: revision 52, complete |
| 844 | Foreground revision 65 completes; native interval 625.799460625–625.899270792; catalog incomplete |
| 846 | Witness rejects `opening-roster`, `home-catalog/catalog-complete`, before candidate enumeration |
| 849 | Actual management fields say revision 65 / catalogComplete=false; outer selection snapshot is revision 42 |

This is direct evidence that the management handoff reads the latest foreground
result, distinct from the old UI publication and original selection snapshot.
It correctly does not keep an older good sample after a new incomplete result.

Revision 65 has one issue: `membershipChanged:pid=14841,window=93`. Both CG
samples retain the same PID/birth and 66 × 20 frame; membership changes from
known `[12]` to unknown `[]`. Unlike window 84, this window has a current,
successfully read AX role: `ordinary=false`, minimized=false, fullscreen=false,
all roles read and every number known. The global catalog completeness check
rejects before the candidate exclusion loop. The two windows' evidence must not
be combined or the unknown window classified by its dimensions.

The second input has no double confirmation. Its final global focus is correct
for 56, but 54 and 57 are both visible after recovery. This is not a write-free
attempt: focus and one HIDE happened before rejection. The later automatic
worker merely records ready → closed; it is not another successful selection.

## Native subphase measurements and cleanup

`spacesWindowReadTiming` is nested inside the caller's `cg-window` / `see` /
`view` durations. Never add it again to those parents.

| Lane | Paired-window timing records | Largest measured window read |
| --- | ---: | --- |
| FAST | 169 | 60.250 ms, on the worker-owned canary: description 30.777 ms, on-screen IDs 29.434 ms |
| FULL | 312 | 25.840 ms: description 9.656 ms, on-screen IDs 16.164 ms |
| Diagnostics controller | 504 | 42.114 ms: on-screen IDs 41.413 ms |

The separate 687.719 ms identity-only departure description does not belong to
this new event family. It does not retrospectively identify which subcall caused
cd6's previously unseparated 612.859 ms `cg-window` duration. These are measured
wall intervals, not CPU-time attribution or controlled performance results.

FAST has 38 created/completed/consumed Dock polls and no expiry. FULL has 47
created, 46 completed/consumed, with one unmatched creation at the end of the
retained trace; no expiry is recorded, but the consumed UNKNOWN above is a real
failure. Absence of expiry is not absence of native-read failures.

Original cleanup is true in all three lanes. FAST/FULL product shutdowns report
released=true and two external physical observations of all original windows
at home with their frames preserved. All three worker traces in each product
lane end destroyed/drained with owned=0. Final ledgers are retained, without
using their terminal state to invent a historical WAL snapshot. Diagnostics
passes despite recorded transient AX -25204/minimized-read and health-read
unavailability; it is not evidence that every intermediate read succeeded.

## Retained evidence

`manifest.json` records artifact IDs, job URLs, exact ZIP SHA-256 digests, original
artifact paths, and SHA-256 hashes of every retained raw byte stream and gzip.
The package includes source summary/XML, full candidate receipt, both product
receipts, all three runtime summaries, full host stderr, all original worker traces, all six
actual AXPress receipts, final ledgers and original diagnostics logs/results.
Derived input-chain, first-failure, Dock-pair and native-subphase files keep
original line anchors. Worker operation counts in an input interval are not
independent proof of attribution; original movement records and receipt ordering
provide that context. No production source is modified by this archive.
