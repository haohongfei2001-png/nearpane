# 67bc965: observed nonordinary surfaces are queried again as work candidates

Tested revision: `67bc9654cdcca5e0c48ace7270d93f6aa755f004`.
[Run 46240693932](https://github.com/haohongfei2001-png/nearpane/actions/runs/46240693932)
completed on 2026-11-29. Its production changes add rejection facts only; they do
not change retries, guards or window operations. Source and complete candidate
checks pass, but both formal R4 lanes fail. **Qualification remains false.**

## Exact receipts

| Gate | Original result |
| --- | --- |
| Source | Rust 188 passed; Swift 318 total functions in 52 suites, 317 passed and one existing skip; native checks and worker protocol PASS |
| Complete candidate | Full build and strict bundle signature PASS; candidate retains `qualificationGranted=false` |
| FAST R4 | Two issued AXPress inputs, one double physical confirmation; the first activation is superseded before final settlement, and the second owned-member selection fails |
| FULL R4 | Three issued AXPress inputs, two double physical confirmations; the third input enters the existing owned-member route and fails its opening witness |
| Worker receipts | FAST 16 and FULL 54 Host worker requests all pass; the failures occur in Host witness/selection checks |
| Recovery | Both original products record `cleanup=true` and `released=true`; external double original-home/frame confirmation passes; all four original workers close owned-zero |

FAST's single original physical-confirmation sample is **4548.242750 ms**.
FULL's two samples are **1577.243958 / 3245.007500 ms**; the original receipt labels
p50 as 1577.243958 ms and p95/max as 3245.007500 ms. These receipt labels are not
replaced by an arithmetic median. Neither lane reaches join, leaveCombinedGroup,
exact-member, split or the later lifecycle and system-interaction gates.
Different hosted runners and loads do not establish a performance trend.

## Newly recorded first rejection facts

The original traces now preserve the exact returned row that was used by the
failing roster check. Both rows belong to the original FixtureA process and are
unretained and unauthorized as managed work windows.

| Same-read fact | FAST closing roster | FULL opening roster |
| --- | --- | --- |
| Snapshot revision / rejected window | 28 / 80 | 84 / 87 |
| Original owner PID / birth | 55577 / 1795939492297548 | 63508 / 1795940104704851 |
| Frame | x126, y392, 66×20 | x406, y392, 66×20 |
| `overviewOrdinaryRole` / `overviewIsPresented` | false / false | false / false |
| Read `minimized` / `fullScreen` | false / false | false / false |
| Catalog / exact identity rows | complete / one | complete / one |
| Membership / physical visibility | one record, home12 / onscreen | one record, home12 / onscreen |
| Repeated role attempt | AX candidate count zero | window-list read throws `WindowIdentityFailure` |
| Role-attempt wall time | 11.137 ms | 595.474 ms |
| Witness rejection uptime | 1894.394763 | 9230.178787 |

FAST's role trace and witness are original Host lines **403–404**. FULL's are
**1082–1083**. FULL's precise underlying AX error is not logged; the error type
must not be reinterpreted as proof that the owner process changed. Its 595.474 ms
is the measured role attempt's wall time, not proof of continuous MainActor
blocking or a measured future speed gain.

### Why these are observed nonordinary rows, not a size heuristic

`overviewOrdinaryRole=false` alone is insufficient: the current-desktop reader
can produce false when a complete AX list omits a CG surface. That omission has
no AX role row, so its minimized/fullscreen attributes are nil. Duplicate number
evidence likewise does not supply these read attributes. Here both snapshots
carry false ordinary-role classification **and populated AX attributes**.

This distinction already exists in the tested
[DesktopAutomaticTiling source](https://github.com/haohongfei2001-png/nearpane/blob/67bc9654cdcca5e0c48ace7270d93f6aa755f004/Sources/NearpaneUI/DesktopAutomaticTiling.swift):
`overviewOrdinaryRole == false && (minimized != nil || fullScreen != nil)` means
an observed other role. The
[role producer](https://github.com/haohongfei2001-png/nearpane/blob/67bc9654cdcca5e0c48ace7270d93f6aa755f004/Sources/NearpaneDesktopReader/OverviewWindowRoles.swift)
and [metadata mapping](https://github.com/haohongfei2001-png/nearpane/blob/67bc9654cdcca5e0c48ace7270d93f6aa755f004/Sources/NearpaneDesktopReader/CurrentSpaceWindows.swift)
establish that provenance. `identityConfidence=unknown` is assigned to all rows
constructed by this overview path; it does not erase the separately read role
attributes or grant window-operation authority.

The 66×20 shape is recorded evidence only. It neither identifies a particular
kind of UI control nor justifies excluding an unknown surface. These facts also
do not retroactively classify a12's window 79, whose corresponding row was not
preserved.

## FAST: the retained-member fallback is present

The first input targets 54 and physically confirms at **1893.933810**. Before
that activation settles, the second input presses the still-rendered
`current-desktop-window:55577:56` button at **1894.258950**. Its actual AX result
records a valid enabled button inside the retained panel, action error zero,
and a 1.149 ms acknowledgement.

The complete dispatch sequence is:

| Event | Uptime (seconds) | Original Host line |
| --- | ---: | ---: |
| Current appearance/group lifetime absent | 1894.259104 / 1894.259488 | 386–387 |
| Existing owned-member fallback queued | 1894.259761 | 388 |
| Prior closing witness rejects extra80 role lookup | 1894.394763 | 404 |
| Prior activation superseded | 1894.399724 | 408 |
| New selection dequeued | 1894.399858 | 409 |
| System ownership confirmed | 1894.407092 | 416 |
| Owned-member selection entered | 1894.407193 | 417 |
| Owned-member selection exits false | 1894.407741 | 418 |

The selected group is `F946CD04-5868-46BE-81ED-69B529987554`, member
`40F0DE55-5D92-47BB-B018-C5BF51B75A9E`, host revision 0. Missing current appearance
does not mean the click lacked a route: the retained-identity fallback explicitly
queues and enters. Absence of `group-job-start` is not proof of missing selection
dispatch.

**Source interpretation, separate from original WAL evidence:** the exact
production logic explains how the preceding extra-role failure becomes generic
`interrupted` during verification of a pending sealed prefix, requires recovery,
invalidates/freezes the session, and causes the later stamp/current gate to
refuse the queued owned-member selection. The trace establishes the event order;
the final emptied ledger does not directly record those historical WAL or freeze
transitions. This supports testing the existing superseded → held projection →
owned-member chain after the narrow role correction, rather than inventing a
missing-fallback repair.

At the final physical read, focus is still 54, and all three targets are visible
at home. The second input's requested visibility/focus contract has not completed.

## FULL: normal supersession reaches the held selection

The third input requests window 56, group
`C19D0F72-89D0-40CD-A692-5ABA790D9905`, member
`40B42ECA-888D-4847-92BD-3B8FEC14FFDD`, host revision 1. It also has no current
appearance, but the existing owned-member fallback queues at **9228.676149**.
The prior job reports normal supersession at **9228.981175**, with the reason
that a new group selection arrived. The new owned-member route enters at
**9229.028988** and completes its initial observation at **9229.213584**.

Its opening witness then queries extra87 despite that same complete snapshot's
observed nonordinary role. The window-list failure occurs at **9230.178247**;
the witness rejects at 9230.178787 and owned-member selection exits false at
9230.261279. This lane directly exercises the normal supersession and retained
selection handoff before encountering the repeated role query.

The final independent read still sees 55 visible at home and requested 56 hidden
in Space24. The foreground PID is FixtureA 63508 instead of requested FixtureB
63511. FixtureB's own AX focused-window value of 56 does not establish global
focus while its application is not foreground. Later automatic activity does
not replace the third input's missing confirmation.

Neither lane emits a failed `rebindingRejection` or `rebindingDifference` event.
The a12 FULL closing-rebinding construction/equality question is therefore
**not reproduced or explained by this run**.

## Dock and launch observations

All **88 periodic polls** retain the new native-enqueue-before-delivery flag and
are consumed in their current generation; no observation expires. FAST request
to native begin has median/max **0.248 / 9.969 ms**, and FULL **0.250 / 1.917 ms**.
Maximum native-end-to-consumption is **85.810 / 394.902 ms** respectively. This
covers only these observed intervals, not every long MainActor callback or the
previous approximately one-second delay. The 750 ms freshness rule is unchanged.

All own-panel launch calls succeed. FAST panel allocation is 66.010 ms; FULL's
three allocations are 14.473, 15.991 and 55.665 ms. The earlier allocation outlier
is not reproduced. No passive worker health fault occurs, although FULL records
one exact departure read of 320.117 ms, including 320.103 ms in the description
read; median departure duration is 0.2305 ms. The unchanged budget still governs
those calls.

## Evidence and next verification boundary

`manifest.json` records original artifact/job identities, original paths, archive
SHA-256 and raw/compressed hashes. Both archives match GitHub's artifact digests.
The package preserves source summary, Swift XML, candidate, original runtime and
product results, complete Host stderr, all workers, actual AXPress results, and
final visibility ledgers. `analysis.json`, `*-first-failure.json` and
`*-dock-pairs.json` are labeled derived; the first-failure records retain original
line numbers and the distinction between direct trace facts and source inference.

- [FAST job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46240693932/job/141276585138)
- [FULL job](https://github.com/haohongfei2001-png/nearpane/actions/runs/46240693932/job/141276585075)

The focused follow-up may reuse the existing positive nonordinary predicate for
unretained, unauthorized candidates, keeping unknown rows and all retained window
checks. Its model/native tests and actual R4 completion must provide separate
receipts. These traces do not themselves validate that later predicate change,
interaction polish, sustained stability, main integration or release.
