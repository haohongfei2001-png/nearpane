# a12afb6: native Dock admission observed; R4 still fails roster checks

Tested revision: `a12afb6d02a388ebc379d8ff13017a0e9e9d850c`.
[Run 46238672933](https://github.com/haohongfei2001-png/nearpane/actions/runs/46238672933)
completed on 2026-11-29. Source and complete candidate packaging pass; FAST and
FULL fail formal R4. **Qualification remains false.** Later diagnostic changes
are outside this exact receipt; no retry or guard change is validated here.

## Original results

| Gate | Exact result |
| --- | --- |
| Source | Rust 188 passed; Swift 318 total functions in 52 suites, 317 passed and one existing skip; native checks and worker protocol pass |
| Departure selftest | 28 assertions pass, with zero window writes and system enumeration in this isolated native selftest |
| Complete candidate | Full build and strict bundle signature PASS; candidate receipt retains `qualificationGranted=false` |
| FAST R4 | One actual AXPress, zero double physical confirmations; exact focus changes before the first closing-roster refusal |
| FULL R4 | Two actual AXPress inputs, one double physical confirmation; the second selected window remains hidden with the first window focused |
| Recovery | Both original product receipts record `cleanup=true` and `released=true`; external double original-home/frame confirmation passes; all three original workers close owned-zero |

FULL's sole original `switchLatencyMS` sample is **1737.418083333 ms**, measured
from the first press to two matching physical readbacks. The first production
activation also exits normally. FAST has no successful-switch latency sample.
Neither lane reaches join, leaveCombinedGroup, exact-member, split or the later
lifecycle/system-interaction gates. These results do not establish a latency
trend or release acceptance.

## Dock enqueue and delivery: exact coverage of this run

All **64 periodic polls** record `nativeQueueSubmittedBeforeDeliveryTask=true`,
complete and are consumed under their current generation. No Dock observation
expires in either lane. `fast-dock-pairs.json` and `full-dock-pairs.json` match
request, physical-read and consumption records by exact request ID.

| Measured interval | FAST: 27 polls | FULL: 37 polls |
| --- | ---: | ---: |
| Request to native begin, median / maximum | 0.326 / 7.186 ms | 0.284 / 2.544 ms |
| Native read, median / maximum | 1.030 / 29.278 ms | 0.902 / 8.646 ms |
| Native end to delivery callback, maximum | 315.009 ms | 52.933 ms |
| Native end to consumption, maximum | 315.218 ms | 53.091 ms |
| Native begin to consumption, maximum | 325.799 ms | 53.789 ms |

This shows the new admission path actually running: native work is already
submitted before its MainActor delivery task. It does not exercise the previous
run's approximately one-second delivery delay, prove behavior under every long
MainActor callback, or relax the unchanged 750 ms freshness rule. Different
hosted runners and loads prevent a controlled performance comparison.

## FAST first failure: an extra candidate has no exact AX match

The first input targets window 52. The original Host trace records:

| Event | Uptime (seconds) | Original Host line |
| --- | ---: | ---: |
| Complete witness sequence 3 reports no focus | 955.911552 | 305 |
| Complete witness sequence 4 reports exact focus 52 | 956.389180 | 325 |
| Complete witness sequence 5 again reports exact focus 52 | 956.582833 | 343 |
| Closing directory revision 24 native read | 956.728548–956.760074 | 360 |
| Extra candidate 79 has zero AX matches | 956.796882 | 365 |
| Closing-roster witness rejected | 956.797199 | 366 |
| Next recovery opening directory rejected as incomplete | 956.848437 | 374 |

Window 79 belongs to PID **25185**, the original FixtureA process. Its original
fixture targets are 52 and 54; FixtureB owns target 55. The production worker's
own launch panel is 87, so the rejected 79 is not that panel. The exact AX list
lookup for 79 returns `candidateCount=0` after 21.967 ms; no ordinary or
nonordinary role is established. Its complete closing directory has six
candidates, while all three retained targets' physical states and exact focus
remain consistent before the closing check.

The subsequent revision 25 records a WindowServer census changing from 20 to 19
accepted windows. That is a later failure. No original raw revision-24 roster,
window-79 geometry/role, or census identity difference is preserved; it cannot
prove that 79 is the departing entry. Unknown must not be silently classified
as a non-work window or omitted from the witness.

All 11 Host worker requests pass: one LAUNCH, six READBACK, three HEALTH and one
RELEASE. No NP_HIDE/SHOW request is emitted, but **this is not a zero-window-write
run**: the trace already observes focus changing to 52. The final cleared
visibility ledger and owned-zero cleanup do not preserve historical WAL phases
and cannot establish which focus prefix was sealed at the rejection.

The new departure reader runs 21 times, with median 0.230 ms and maximum
2.371 ms. No passive health fault is recorded. Its success does not replace the
missing complete R4 confirmation.

## FULL first failed input: closing rebinding construction or equality

The second input requests window 55 at **956.228098**. Its preparation reads
complete directories 42 and 43 and obtains the first physical observations of
targets 53, 55 and 56. It then rejects at **956.630198** with step
`closing-rebinding-roster`, followed by `navigation-job-failed` at 956.630482.
The selected 55 retains the same exact PID/birth, frame, display and home in both
recorded directories.

The source sets this step before constructing `rebindingRoster(second)`, then
checks `after == before` before starting `second-physical`. No second physical
step or await is recorded. The evidence therefore localizes the refusal to
**closing roster construction or roster equality**, without distinguishing
those two cases. It does not implicate a failed second physical read or the
later freshness check. Existing output does not preserve every roster member's
identity, frame, appearance/lifetime and display comparison needed to resolve
the exact false predicate.

At 956.840363 a later automatic navigation is submitted; its dequeue records
`userActivity=false`. It creates a second original worker and eventually
completes an activation. That is not second-input success. The independent final
read at **964.190218–964.192212** still observes:

- Expected exact focus 55, actual focused window **53**.
- Window **53** visible at original home 12.
- Window **55** hidden in Space 37, contrary to the requested visibility.
- Window **56** hidden in Space 38.

Thus the second input fails its real visibility/focus contract. A later
automatic session and an empty navigation-error field cannot substitute for
that missing confirmation. All 34 Host worker request receipts pass, and both
original workers subsequently close owned-zero during clean recovery.

FULL's two native launch panel allocations take **12.921 / 51.361 ms**, and their
whole open calls take **26.429 / 57.117 ms**. Both succeed. The prior 488.663 ms
panel allocation outlier is not reproduced in this run; no startup or deadline
change is proven by its absence.

## Evidence and integrity

`manifest.json` identifies original artifacts, jobs, archive hashes and the exact
source path and SHA-256 for every preserved file. Both downloaded archives match
their GitHub artifact digests. Runtime summaries, product receipts, complete Host
stderr and every original worker trace are preserved without rewriting their
contents. Source summary, Swift XML, native departure selftest, candidate receipt
and final visibility ledgers preserve their distinct scopes.

`analysis.json` is the compact run summary. The two `*-first-failure.json` files
retain selected original events with line numbers and explicit limits of
attribution. The two `*-dock-pairs.json` files retain each observed poll's native
and delivery intervals. Final visibility ledgers are end states, not WAL history.

- [FAST job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46238672933/job/141270308788)
- [FULL job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46238672933/job/141270309099)

This remains the existing PR #16 and hidden-Space implementation. R4 completion,
interaction refinement, sustained stability and release still require their own
passing evidence.
