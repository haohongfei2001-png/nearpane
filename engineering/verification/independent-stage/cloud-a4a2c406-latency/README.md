# a4a2c406: departure reads exercised; distinct Dock and launch failures

Tested revision: `a4a2c4060f98ccb6bc7152e6a51a20ae5781e34c`.
[Run 46236916731](https://github.com/haohongfei2001-png/nearpane/actions/runs/46236916731)
completed on 2026-11-29. Source checks and complete candidate packaging pass;
both native R4 lanes fail. **Qualification remains false.** These receipts cover
this exact revision, not the later Dock scheduling repair.

## Exact results

| Gate | Original result |
| --- | --- |
| Source | Rust 188 passed; Swift 317 total functions in 52 suites, 316 passed and one existing skip; native binding, file identity and worker protocol checks pass |
| New departure reader | Native dependency-injected selftest: 28 passed, zero failed, zero window writes and zero system enumeration |
| Complete candidate | Full build and strict bundle signature pass; candidate receipt retains `qualificationGranted=false` |
| FAST R4 | 11 real AXPress inputs, ten double physical confirmations; last singleton settles; production queued join handler completes; leaving the combined group fails |
| FULL R4 | One real AXPress input, zero double physical confirmations; launch panel creation fails before document HIDE/SHOW |
| Recovery | Both original product receipts record `cleanup=true` and `released=true`; independent double original-home/frame checks pass; original workers close with owned count zero |

FAST's original `switchLatencyMS` reports ten samples, p50 **1668.869416667 ms**,
p95/max **2539.538458333 ms**, measured from R4 press to two matching physical
readbacks. The last singleton separately reaches idle, exact-member settlement
in **2112.109166667 ms**. These debug confirmations do not qualify later member,
split, lifecycle, system-interaction or stability gates; those gates are not run.
FULL has no successful-switch latency sample.

## FAST: Dock read waits to start, then ownership expires

The first failure is the eleventh input, `leaveCombinedGroup`, pressed at
752.928378 seconds uptime. The accepted previous Dock sample reads ordinary
visibility at 759.187060–759.193800. The following events all match request
`A6DE0339-CA9C-44FA-A949-290F9870CBD0`:

| Event | Uptime (seconds) | Meaning |
| --- | ---: | --- |
| Poll requested | 759.647761 | Existing poll is created while navigation is active |
| MainActor poll task starts | 760.635362 | Request-to-task delay is 987.601 ms; this task submits the native read |
| Native Dock read begins | 760.636824 | The new physical observation has only just started |
| Previous observation expires | 760.640181 | Age from the previous native begin is 1452.831 ms; the fresh read is still running |
| Ownership becomes ineligible | 760.640452 | `sampleExpired` produces unknown Mission Control state |
| Directory exchange reports cancellation | 760.649390 | Cancellation follows ownership revocation |
| Native Dock read ends | 760.689972 | Ordinary result arrives after revocation |
| Dock completion delivered | 760.777833 | `sameGeneration=false`; the result cannot authorize the old job |

The hide metadata scope had already reserved in **4.838 ms** and drained in
**6.892 ms**, with no pending producer or publisher. Its NP_HEALTH request passes
in **19.926 ms**. The metadata-owned fresh directory task starts after **1.501 ms**
of queue time and then awaits its child. The scope's later **1739.294 ms** lifetime
includes that wait; admission/drain is not the first failure. Its directory
cancellation and rejected witness follow the expired Dock observation. Missing
unready-tick logs do not prove that the UI was continuously blocked.

The final independent physical sample confirms exact focus on window 57 but
still sees the outgoing windows 55 and 58 at home and visible. The requested
visibility transition has not completed. Its synchronous native reads already
run in `Task.detached`; their overlapping 1388.514 ms duration does not prove
direct MainActor blocking.

All **142** Host worker request receipts pass. There is no passive health fault
in this lane. The new exact departure reader runs **465** times: total
**296.231 ms**, arithmetic median **0.343 ms**, maximum **21.005 ms**. The full
paired physical health reader and original 650 ms health budget remain active.
These measurements do not retrospectively attribute all of e070's 622 ms
preparation outlier to the removed visibility scan.

The focused next change can enqueue the native Dock observation synchronously
when the poll is created, leaving the asynchronous task responsible for delivery.
It must retain exact request/generation matching, the 750 ms freshness rule and
unknown-state refusal. This run does not validate that later change.

## FULL: own launch-panel allocation exceeds its native call budget

The first complete witness takes **1806.742 ms**: opening directory 268.062 ms,
binding 912.441 ms, physical windows 168.561 ms and closing directory 457.825 ms.
The following NP_LAUNCH request returns status 2 / detail 217 after **924.771 ms**,
with owned count zero.

The exact native launch call spends **0.923 ms** waiting for the main queue,
**95.987 ms** in its precondition and **488.663 ms** allocating its own NSPanel.
Its total panel-call duration is **585.333 ms**. The existing **300 ms** native
call deadline fires at 1138.136456, before allocation returns at 1138.399872.
Observed enqueue-to-timeout is 322.241 ms; this is not a different configured
budget. The expired guard refuses `order-front` once allocation returns. Cleanup
subsequently closes the unshown panel, and the worker terminates owned-zero.

This is an allocation-time refusal, not delayed main-queue admission or a
departure-reader failure. FULL reaches neither departure nor passive health
reads, so it cannot validate those later phases. Startup preparation requires
separate investigation; no deadline or authorization relaxation is justified by
this receipt.

## Physical-read work and limits of comparison

`eight-switch-costs.json` retains the normalized first-input-to-eighth-confirmation
windows for e070 and a4a2. **These are different hosted runners and loads, not a
controlled performance comparison. No overall speed improvement or regression
is inferred.**

Within a4a2's window, the sum of per-owner observation durations divided by the
physical-loop duration has median **1.746**, establishing actual overlap of the
independent read-only receivers. Median witness cost is **85.744 ms**, including
29.239 ms opening directory, 24.103 ms physical loop and 27.726 ms closing
directory. Per-owner native reads have median 4.340 ms; actor-to-MainActor return
has median 3.056 ms and maximum 16.223 ms. These short return waits do not alone
explain the separate 987.601 ms Dock task-start delay. Complete observations,
closing comparisons and serialized window writes remain required.

## Original evidence and integrity

`manifest.json` records artifact/job identities, original artifact paths and
SHA-256 values. Both downloaded archive hashes match the GitHub artifact digests.
The compressed product receipts, runtime summaries, full Host stderr and every
original worker trace are byte-preserving. The original source summary, Swift
XML, 28-assertion departure result and candidate receipt preserve independent
source/build conclusions. `analysis.json` contains derived counts and selected
first-failure records with their original line numbers.

- [FAST job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46236916731/job/141264876403)
- [FULL job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46236916731/job/141264876232)

This remains PR #16 on its existing hidden-Space route. Current main's unified
host and visual work are not replaced. Exact-target product acceptance,
interaction polish, continuous stability and release remain separate gates.
