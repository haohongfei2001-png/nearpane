# Independent Stage — implementation and evidence

Branch: `pro/independent-stage-engine-20261126` · [Draft PR #16](https://github.com/haohongfei2001-png/nearpane/pull/16).
Implementation started from PR #15 at `6ac5eb63c97b7597e662770bac485be61f571bb8`.
PR #16 targets `main`. Product constitution and branch-governance rules were
copied exactly from `c74ea94520f55bc784f110176c59f5a38f1f1935`. The later main
`e16798e90343b859f485e623ee902b2b37814777` was also checked: its additional Notes
rules do not change this R4 engine work. The existing PR #16 branch remains the explicit engine-work exception;
no main-app source refactor is overwritten by this focused R4 change.
The [single product/technical decision](../../research/NEARPANE-INDEPENDENT-STAGE-DECISION.md) governs this work.

## Current continuation: real stack passes; yellow-button lifecycle remains open

Good foreground display results now coalesce within their original R4 job;
management/lifetimes and bad-result revocation remain immediate. The latest
creator may publish once only after successful current-job completion, exact
receipt/epoch/producer checks and fresh data. New scope/producer/cancel/failure
discards it; closed metadata never becomes write authority.
[Exact Mac receipts](coalesced-presentation-target/README.md):63 targets pass;
475 related cases(474 pass,one skip),36 unchanged source pins. The real Release
ABBA baseline is exactlyd9031822; end-to-end improvement is still unproven.

The [a1408 native run](cloud-a1408ca4/README.md) retains FAST9/9+merge PASS,
yellow/return FAIL, and FULL5/6 with genuine return/cleanup PASS. Its FAST
original-object probe has no observation, then a real AXMini arrives26ms after
the original scope ends. The new bounded notice join retains that same scope
and500ms budget; a real independently confirmed notice supplies only a cue for
the unchanged double whole-state proof. [Mac receipts](joined-minimize-notice-target/README.md):
111 targeted passes;472 cases(471 pass,one skip),35 unchanged source pins.
New native yellow/return qualification is pending.

The [same-code trace experiment](cloud-926f7a5b-instrumentation/README.md) is
COMPARABLE: four rounds each10/10 real switches and strict cleanup PASS. Warm
medians are971.260ms diagnostic and964.700ms production(18 samples each),
only6.561ms difference. This does not demonstrate source-code speedup or make
logging the principal bottleneck. Yellow/Guardian/release are outside that
measurement and formal R4 remains FAIL.

[d092dabf native evidence](cloud-d092dabf/README.md) keeps its original failures:
FAST9/9+merge but yellow/return fail; FULL13/14, yellow not reached, three-window
return and all cleanup pass. Ordinary Release ABBA is INCOMPLETE(10,10,3,10),
with no demonstrated speedup. A separate same-code trace-overhead experiment
uses identical sealed Release bytes and unchanged physical/cleanup gates.

The FULL census failure now admits one whole fresh read when every ordinary
owner is unavailable while a nonregular lookup succeeds; no accepted ordinary
row may survive in that failed half. All identity and independent full-read
requirements remain. [Exact Mac receipts](ordinary-owner-retry-target/README.md):
12 targeted passes;466 related cases(465 pass,one skip),35 unchanged pins.
This new native recovery and the late-AXNotice minimize race remain unqualified.

The original-window minimize transition now covers the last-HIDE second and
third reads and the idle original AX-notice boundary. Two fresh whole-state
proofs, original receiver/owner/WAL continuity and healthy leases remain
mandatory. The usable-area expansion retains actual absolute geometry through
durable equivalent layout before promotion; ordinary writes and final return
retain their strict contracts. [Exact Mac source receipts](minimization-transition-target/README.md):
**132 targeted passes;465 related cases,464 pass and one skip**,35 unchanged
source pins. A full-suite regression was fixed in production without weakening
its old test. New real yellow-button and return acceptance remains pending;
formal R4 qualification is still FAIL.

The next independent increment moves only foreground presentation to the original
read creator's return, retaining management publication and invalid-state revocation
at the original producer boundary. It also retries an explicit native HEALTH only
for absent AX transport, inside the original command/caller deadlines, with two
matching complete original-lease/Space proofs and no new write. Failed owners are
never revived. [Exact Mac receipts](creator-health-target/README.md): **28 targets;
452 cases, 451 pass and one skip; 198 Rust pass**, 33 unchanged source pins. The
Release ABBA uses `03ee9299` as its exact baseline; speedup remains unproven.

The [completed 03ee9299 run](cloud-03ee9299/README.md) obtains **FAST9/9 and
FULL15/15**, with merge/split PASS. FULL actually exercises the whole-read owner
retry: the first incomplete census is retained, a fresh second read independently
completes both censuses, and the Host continues. Yellow and external final return
still fail. FAST encounters AXMini after the prior selection has ended; FULL has
already sealed both last-HIDE post-Witnesses when its third final Witness returns
AX -25204. The later usable-area expansion is not the FULL failure's first cause.

The next bounded reliability change retries one **whole fresh catalogue** when
one native census cannot resolve any process owner while the other can, with
otherwise complete agreeing inventories. It never combines partial rows or
resets the original deadline. Both directions observed in the native failures
are covered. [Mac source receipts](owner-lookup-retry-target/README.md): **22
targeted passes; 449 related cases, 448 pass and one skip**, 31 before/after pins.
An unrelated raw AX front-focus failure now retains its existing error code.
The whole-read repair now has the real native recovery recorded above.

[The completed fc5aa3a7 run](cloud-fc5aa3a7/README.md) records FAST 9/9 actual
selections and merge/split PASS, then a hidden window's AX transport failure in
final native health, yellow FAIL and incomplete final return. FULL stops at
6/7 selections on the all-owner-unavailable catalogue case; cleanup passes.
Release ABBA is **INCOMPLETE**: 6/10, 10/10, 10/10, 10/10, all four cleanup gates
pass. Common successful warm steps have medians **1123.576 ms baseline** and
**1195.610 ms candidate**. There is no demonstrated speedup. Each candidate
avoids 41 native session queries; final-health yield is never exercised.

Two bounded performance changes are now source-verified on the common
`3d615ea0` baseline. Session-query receivers already waiting on the serial queue
share its next native read; every receiver retains its own permission and
context checks, and running/completed reads cannot admit later callers.
Separately, a newer selection can retire an old sealed prefix after its three
complete final comparisons and last health query, only while its exact scope,
owner, permissions, directory and WAL remain valid. It retains all leases and
requires fresh proof for the successor, avoiding the original duplicate two
Witnesses and second health in that narrow case.
[The source receipts](final-health-yield-target/README.md) include 94 targeted
passes and the exact common-base filter: **438 cases, 437 pass, one skip**.
[Session freshness tests](session-batch-target/README.md) separately establish
the admission boundary. The native Release ABBA compares against the exact
common baseline; its incomplete result above preserves the original failures.

The earlier [cdf4379c original native receipts](cloud-cdf4379c/README.md) stop
before group editing or yellow minimize. FAST obtains 6 of 7 physical selections;
the seventh fails the existing 0.9-second front-application verification before
AXRaise. FULL obtains 2 of 3 selections; an already admitted background read
returns an incomplete catalogue and revokes the owner before another window
write. Both CG censuses contain the same number of rows, but the first census
cannot obtain any of six application owners; the second classifies them again.
This is neither a successful stale read nor proof that those processes exited.
The strict rejection remains. Both lanes confirm all three windows returned,
empty WALs and their original workers' terminal cleanup. They grant no full
R4 qualification and contain no screen-change diagnostic event.

The common measurement baseline records the actual existing front-focus reads and setter
results in one bounded per-attempt summary. It adds no native query and keeps
all activation decisions, short-circuit order and wait thresholds. An explicit
`switching` measurement scenario also ends after the unchanged singleton cycle
and its original final settlement, then uses the same production shutdown and
double physical return. It can report only `MEASUREMENT_COMPLETE`; the default
`full` scenario and formal evaluator retain all original checks. Controlled
comparison additionally requires each exact worker's terminal cleanup, empty
WAL, common measurement source, identical fixture conditions, sealed complete
Release donors and one runner/boot. This separates latency evidence from the
still-open later lifecycle checks without granting their qualification.
Its [exact source and parser receipts](measurement-baseline-target/README.md)
pass 18 Mac targets, 430 linked cases (429 pass, one skip), and 35 Python tests.
The pending performance changes are absent from this baseline's source pins.

FAST now uses the existing `--iterations 1`: all three singleton routes and
the unchanged five subsequent merge/split selections still run before yellow.
FULL retains `--iterations 3`. FAST's shorter prelude cannot establish FULL's
complete repeated-series acceptance.

The original [b7247b3d native evidence](cloud-b7247b3d/README.md) and
[f3bc9aca native evidence](cloud-f3bc9aca/README.md) each record **15 inputs / 15
double physical confirmations in both FAST and FULL**. The actual group merge,
stack order and split checks pass. This closes the previously observed
`stageSelectionVerificationRejected(reason=stack)` failure for those exact
runs, without changing identity or physical stack equality requirements.

Yellow-button routing and the final external return check still fail; formal
R4 remains **FAIL**. In f3 FULL, Host `released=true` and an empty WAL cover its
two return requirements, windows55/56. The already shown, then user-minimized
window53 was outside that list and still fails the external check. Those two
results must not be collapsed into a successful final return. Guardian recovery
has not been reached by these runs.

The current repair registers **all original AX window receivers before the
first visibility write** and retains them across hidden/visible transitions.
An original AX miniaturization notice closes idle observation immediately;
independent current physical evidence is still required before retirement.
An interrupted selection may yield only if every sent primitive already has
its original after-image and two new complete observations prove the same
original window alone changed from visible to minimized. The same owner,
lifetimes, layouts, home, leases, remaining stack, input generation, health and
WAL must remain valid. The old selection is not committed as successful. The
minimized window enters its own retirement transaction. Unsealed writes,
bystander changes, stale events, lost authority or uncertain journal state
retain recovery obligations.

A minimized original can have no CG description. The physical read path now
requires positive minimization on the retained exact AX receiver, independently
successful complete CG absence samples, absence from complete on-screen ID
lists, unchanged original identity/frame and dual home membership. CG absence
alone proves nothing; ordinary-window binding and final return still require
their original strict evidence. A screen-parameters notification is compared
with the authoritative display topology; a real change or unreadable topology
retains the original takeover path.

The worker's dedicated minimized-witness read now carries the same proof
through the existing home-to-hidden retirement. Only the already adopted
original AX witness can use this paired observation; clearing minimization
must return to the ordinary strict CG path. The [target source evidence](minimize-handoff-target/README.md)
pins all nineteen changed source/test files and passes **429 Swift cases
(428 pass, one skip), 191 Rust tests, 56 C proof checks**, the Release archive,
the actual worker link and its protocol self-test.

The resulting [c94419df native run](cloud-c94419df/README.md) again obtains
**15/15 physical confirmations and group merge/split PASS in FAST and FULL**,
but yellow routing and external cleanup still fail. All original receivers
are registered. In FULL the real AXMini notice is already pending when the
screen comparison reports two readable but unequal topologies; takeover
clears the registration and event. The successful original-window minimized
read arrives approximately 34.7 ms after that takeover. Neither product lane
reaches operation14. Independent-controller yellow passes use the positive
CG-row route, so they do not establish native success for the new paired-CG0
worker path.

The original trace does not identify the different display field. The next
[small diagnostic increment](topology-diagnostic-target/README.md) serializes
the already-read before/after topology and existing AXMini rejection boundaries,
with all decisions retained. It passes the exact two-file Mac source check,
**429 cases: 428 pass, one skip**. A Dock-only explanation or a safe work-area
transition has not yet been established. FAST's final requirements include
all three windows but the visible return of minimized window51 fails. FULL's
Host return succeeds only for its two listed leases,55/56; minimized window53
still fails externally. Formal qualification remains false.

### Measured latency and comparison limits

| Exact native build | Singleton first-ten arithmetic median | All-fifteen arithmetic median / maximum | Final external cleanup |
| --- | ---: | ---: | --- |
| b7247b3d FAST | 1417.532 ms | 1397.793 / 1997.401 ms | FAIL |
| b7247b3d FULL | 1122.676 ms | 1138.666 / 1626.264 ms | FAIL |
| f3bc9aca FAST | 2281.656 ms | 2307.475 / 2954.647 ms | FAIL |
| f3bc9aca FULL | See original per-step receipt | 1568.876 / 2202.603 ms | FAIL |
| c94419df FAST | 1731.258 ms | 1628.912 / 2417.011 ms | FAIL |
| c94419df FULL | 1601.307 ms | 1608.661 / 2934.737 ms | FAIL |

These builds ran on different workers. They are actual latency results, **not
a controlled improvement claim**. The f3 FAST trace executes nine real final
batches, each with three distinct increasing physical sequences. At the same
first-ten-job boundaries, completed directory/Witness counts are 281/139,
versus b724's 329/163. Fewer queries do not establish faster end-to-end switching.
The f3 same-boot ABBA has 0/0/10/10 singleton confirmations, with the last A
cleanup unconfirmed; it is **INCOMPLETE** and has no common complete series.
The earlier e2 comparison is also incomplete. Product-worker JSONL is now
included in future comparison artifacts so a startup canary failure can be
diagnosed from that worker, instead of a different standalone canary.

Latest checked main remains `b17c1fd27de0cecf340ce79f0a51baa565dacffd`.
Main integration and subsequent-release qualification are not granted by
source tests or the stack pass. PR #27 and its independent release artifacts
remain outside this work.

## Previous increment: fewer repeated reads inside one owned final batch

The eligible final Spaces HIDE/SHOW now keeps its metadata scope through final
selection verification and commit. Its two actual independent post-write
Witnesses are fully rechecked as the first two final confirmations, followed
by one new fresh Witness and the original health check. The original three
distinct final states, identities, bystanders, layouts, focus, stack, owned
leases and WAL ordering remain required. No later writer starts before WAL
settlement. Missing scope, a still-needed window write, or a transient first-
post stack retains the ordinary path. This removes two repeated Witnesses
from an eligible final primitive; it is not yet a measured latency claim.

[Exact target source evidence](final-verification-target/README.md) reports
**422 cases: 421 pass, one skip** on the unchanged R4 filter with the earlier
reader suites included. The same-boot Release ABBA default baseline is now
`b7247b3d`, so both versions have capture teardown and actual screen-order
handling. The next native run must establish real sample counts, latency and
cleanup before any performance or qualification conclusion.

## Capture ownership and actual screen order

The exact `e2faba34` FAST run reaches ten double physical confirmations and
records successful real AXRaise calls. Its merged group still fails strict
stack verification, expected `[52,55]` versus observed `[55,52]`. The older R4
reader assigned depth from the all-window inventory. The current main already
uses the independent on-screen order for visible depth; that narrow
implementation is now incorporated here, without replacing the current main
Host or sidebar. Missing/invalid visible order remains unavailable. The
physical stack equality test is unchanged.

The capture fix owns every admitted asynchronous preparation, start, stop and
still-image callback before the first framework await. Stage navigation closes
new capture admission synchronously and waits for actual native completion
before taking its fresh directory. A cancelled stream consumer cannot abandon
its original native start; teardown joins that call and its stop acknowledgement.
Failed or timed-out drains reject the job. Nested ownership also spans real
asynchronous return work. Cached pixels retain their existing presentation
checks and confer no window-write authority.

The observer acquires this hold before publication admission; hidden-window
refresh and real group naming hold it through their own reads. Preview membership
queries have a separate fresh, complete, structurally checked read path. They
cannot join or publish management producers, mutate window lifetimes, or revive
failed management evidence. All native requests retain unique increasing IDs.
This prevents a capture consumer from waiting for a drain of its own stream.

The `bfbef910` FULL trace also revealed an older successful idle observer
revoking a newer foreground selection after losing its navigation turn. That
obsolete read now loses publication authority without revoking its successor.
Current-context failures, incomplete native samples, permission changes and
worker health failures retain their original fail-closed paths.

The [target source receipts](capture-order-target/README.md) preserve the new
idle regression failing both cases on the original production feed, the Mac
tests, and exact before/after source hashes. The original cloud source failure
is preserved separately: a synthetic two-second MainActor handshake limit was
replaced by an actual actor handshake with an enclosing test limit and an
immediate wrong-thread failure. No product health budget was extended.

These are source validations. The next exact-commit native run must establish
that helper-window interference and merged-group ordering are actually fixed,
then reach the outstanding yellow-button and final-return paths. Capture
stop/resume can itself affect fingerprint events and preview delivery; the
native phase records must expose that behavior before qualification.

The original native failures remain unqualified. `e2faba34` FAST's arithmetic
median is **2233.363 ms**, with a **6377.303 ms** maximum; its receipt's nearest-
rank p50 is **2169.076 ms**. Input-to-handler median is 1.516 ms, while the
handler-to-dequeue median is 280.090 ms and physical-confirmation-to-job-end
median is 702.043 ms. Handler timing does not measure rendered feedback. These
different-runner results are **not** a controlled speed comparison with
`814dfc81` or a qualification pass. The same-runner ABBA run completed four cleanups but is **INCOMPLETE**:
A1, B1 and A2 each obtained ten physical confirmations before the stack
refusal; B2 reached its real eight-second deadline during the first switch.
There is no common complete series across all four runs. Its original failures
and cleanup obligations are retained separately; no speedup is claimed.

## Previous increment: fresh number enumeration and exact Stage raise

The next performance increment replaces the catalogue's on-screen description
enumeration (only its IDs were consumed) with a fresh complete ordered number
enumeration using the same CoreGraphics scope. Full paired descriptions, AX
roles, process births, geometry, membership and physical verification remain.
Null, malformed, duplicate, zero or over-capacity results are unavailable;
only a successful complete empty list can establish absence. Native phase
timings now separate the existing catalogue operations.

[Target validation](onscreen-list-target/README.md) passes 25 selected tests;
30 stable native ordered-list comparisons agree exactly. The corrected
Mission Control preparation helper compiles without launching it. Its stable
open/close observation addresses the prior transient-root preparation path;
native CI must still prove the behavior. The optional same-runner ABBA job
builds baseline `bfbef910` and the candidate in Release, preserves exact source
pins, original failures and all cleanup obligations, and compares the same
external-click/double-physical-confirmation events. Eight parser/cleanup tests
pass, including stopping before a second run when cleanup is unconfirmed.
There is no measured speedup claim until that job returns valid data.

`bfbef910` FAST stopped in its initial Witness before any Stage focus/raise:
window86 had no exact AX role receiver. Fixture AppKit evidence now identifies
the very same PID/birth/window86 as `NSLocalWindowSharingWindow` inside the
CG sample interval. This is an actual preview-capture lifecycle obstruction,
not evidence that the still-unexecuted raise fix regressed. Its final return
passes. Actual capture quiescence/drain is being addressed separately; no
unknown-role or geometry exception is introduced here.

The original [814dfc native run](cloud-814dfc-scheduling/README.md) obtained ten
double physical confirmations but failed the normal merged-group transaction:
focus53 was correct while expected stack [53,56] was actually [56,53]. The
original failures, cleanup receipts and measured 1524.088 ms arithmetic-median /
2040.696 ms maximum are retained. The receipt's lower-middle p50 label is
1490.056 ms; these are different percentile conventions, not different runs.

Stage focus now explicitly requests an actual AXRaise even when keyboard focus
is already correct, including after application activation. The default ordinary
focus contract is unchanged. Its real AX return is traced without extra reads;
all original binding, scope, input, deadline, owner and primitive fences remain.
Core also checks group stacking before its observation-only reselect shortcut,
so a visible, focused but displaced group enters the existing repair transaction.
The strict physical stack verification is unchanged.

[Target Mac evidence](stack-raise-target/README.md): the new two-case Core
regression fails on the original production coordinator and passes on the patch;
the same CI filter reports **394 cases: 393 pass, one skip, zero failures/errors**.
All four source/test hashes match the tested files. This source result does not
prove real AXRaise repaired the original native failure. The next exact-commit
native run must verify that, then exercise in-flight yellow minimize and final
return. No performance improvement, main integration or release qualification is
granted by this patch alone.

The continuation checked main `b17c1fd27de0cecf340ce79f0a51baa565dacffd` and its
latest constitution/AGENTS: current use-state layout priority and one-card-per-
workgroup remain authoritative. This focused engine work does not overwrite
the unified Host, current sidebar, or PR #27's independent release candidate.
The two commits since `44c9abd6` update only release README/website wording;
those release documents are not changed by this work.

## 8ce0cf2: source passes; formal R4 still stops before its first window write

[Original run 46261008234](cloud-8ce0cf2-scheduling/README.md) preserves both
formal failures and the independent diagnostics lane. Swift reports **386 cases,
385 pass and one skip**, with no failures/errors; Rust188 and the complete
candidate's source/build/signature checks pass. All three independent controllers
pass. Formal FAST and FULL each issue **one input with zero double physical
confirmations and zero settled checkpoints**. Qualification remains false.

FAST obtains a complete cold replacement, then its first opening Witness cannot
find an AX role receiver for an additional CG surface, PID13972/window85. FULL's
cold catalogue grows 19→20, and its one replacement grows 20→21; it never starts
a product worker or Witness. The original 66×20 geometry and missing AX role do
not establish nonordinary status or departure. Both cleanup receipts pass, but
neither lane reaches the preceding 78bf late minimize/owned-return failure.

The current scheduling change moves only the physical batch's repeated session
queries onto a dedicated queue. The observed 78bf Witness sequence34 spent
635.480 ms in a single synchronous `ordinary/session` query on MainActor. Each
new async attempt still performs its own real query, drains on cancellation,
and rechecks read ownership/context and current availability after waiting.
This additional availability check can repeat AX trust evaluation; it is needed
to reject a newly bad, missing or expired management observation. Public
synchronous permits and the original write/recovery protocol remain unchanged.
The native wait still costs time; no end-to-end speedup is claimed before an
exact-head product measurement.

Two bounded diagnostics retain the original role-list number results and the
fixture's own auxiliary AppKit window facts. They do not classify an absent AX
receiver, extend a retry/deadline, or loosen a window-write guard. Fixture
inventory logging adds observation overhead and cannot prove a CG departure.

[Target Mac verification](session-read-target/README.md) passes the unchanged
CI filter with the new suite included: **393 cases, 392 pass, one skip, zero
failures/errors**. The fixture compiles with the original strict flags, without
launching it. All five changed source/test hashes match before and after. These
component results do not establish a formal R4 pass or measured speedup.

## 78bf65d: fifteen real selections, followed by a failed final return

[The exact original run](cloud-78bf65d-scheduling/README.md) preserves all three
lanes of [46256406288](https://github.com/haohongfei2001-png/nearpane/actions/runs/46256406288),
including the source failure and final FULL recovery WAL. Qualification remains
false. The original run was not retried.

| Lane | Actual inputs / double physical confirmations | Result and remaining boundary |
| --- | --- | --- |
| FAST | **1 / 0** | C cold continuation succeeds; the first FOCUS preflight's closing directory loses three global rows and rejects before a fixture write; cleanup true |
| FULL | **15 / 15**, **two explicit settled checkpoints** | Real hidden-Space HIDE/SHOW/focus and group merge/split pass; final closing scope is revoked, yellow routing fails, and cleanup is false |
| Diagnostics | Formal R4 NOT_RUN | Independent controller and cleanup pass; this is not product qualification |

D is exercised in all sixteen protected selection jobs, with zero new observer
producers inside those jobs. FULL records 457 complete foreground publications.
A also runs once, staged335 → confirmed336, and the next actual group choice
succeeds with the same owner. C runs in FAST, staged5 → complete6. B has no hit
in this run. These are actual coverage findings, not a controlled speed
comparison or fifteen complete transaction settlements.

FULL's first refusal occurs after its fifteenth physical confirmation: final
Witness closing revision540 loses its metadata scope while the producer is
still awaiting projection. The caller is not cancelled and its Feed epoch is
unchanged. Source order narrows the path to external Session revocation, but
the original trace does not identify the top-level Host callback. Scope
ownership has no automatic timeout. The later unissued button attempt is not
a sixteenth successful input.

The old worker does return its two hidden leases and closes with owned=0.
The product's independent return still fails for window55, and its WAL retains
owner/pending/owned state. The raw failure does not distinguish that window's
minimization, membership, frame or identity. That unresolved return remains a
release blocker; worker teardown is narrower evidence.

Original source checks report Rust188 PASS and Swift386: **384 pass, one fail,
one skip**. The only failure is the original two-second MainActor response test.
The [companion fixture repair](async-hint-target/README.md) removes synthetic
blocking waits while preserving the original synchronous native injection and
response assertions. On the isolated Mac, both the clean baseline and corrected
patch pass the same CI scope: **385 pass, one skip**. This removes a known test
scheduling risk but does not reproduce or uniquely explain the cloud failure.
The broader baseline's unrelated layout failure and the first compile failure
are retained alongside the final pass.

## Implemented diagnostics: identify the revocation and exact return refusal

The 8ce0 change records existing Host/Session revocation sources,
actual minimize registrations and notices, pending-event deferral, worker close
and each original return confirmation. It uses already-read facts and preserves
all queries, short-circuit guards, deadlines and return permissions. The common
`canObserve` getter has no new logging; pending-minimize refusal is the bounded
location for stored scheduling facts.

[Combined target verification](r4-revocation-target/README.md) passes the original
CI scope: **386 cases, 385 pass, one skip, zero failures/errors**, with all eleven
combined source/test hashes verified before and after. The original source FAIL
and native cleanup failure are retained. Its exact-head run stops earlier,
as recorded above, and does not identify the old owned-return refusal. That
condition remains unresolved; recovery semantics have not been relaxed.

## Implemented repair: protect the whole R4 job while publishing real foreground samples

The original 0c42 FAST seventh input completes its initial foreground read,
then admits a new background observer between subsequent Witness stages. That
observer returns an incomplete directory in 20.077 ms, publishes during the
next metadata drain, and the selection is interrupted. The source scheduling
boundary, exact original FAIL and complete trace are preserved below.

Formal current, held and owned R4 choices, plus automatic resume, now explicitly
keep new observer admission closed until the actual job finishes. Already
admitted observers still drain. System ownership changes open admission and
revoke the old epoch immediately; ordinary navigation defaults are unchanged.

To keep the sidebar fresh throughout continuous choices, only actual foreground
creators can publish their new real snapshots at the original management commit.
The display stamp follows the active job, including its superseded tail, while
all original selection and window-write checks remain independent. The producer
does not invoke environment, held, split or tiling callbacks. Staged failures
stay withheld; bad/nil results preserve their management failure behavior.

Exact read identities fence delayed observer UI and environment callbacks,
including nil results and same-revision failures before producer creation. A
normal observer refresh is queued after foreground work and remains subject to
the job gate. No foreground validation pass, write authority, retry budget or
freshness/deadline extension is added.

[Target Mac validation](r4-observation-target/README.md) preserves all twelve
C+D source/test hashes and original XML: **243 functions across 33 suites passed,
zero failures/errors/skips**. D adds thirteen functions with 28 scenarios. The
cold preparation change below is a separate parent commit. These component
results do not establish a formal R4 pass or speed improvement.

## 0c42d9a: same-worker physical prefixes, followed by two distinct failures

[Exact-head evidence](cloud-0c42d9a-observer/README.md) retains all three lanes of
[run 46251874840](https://github.com/haohongfei2001-png/nearpane/actions/runs/46251874840).
FULL source passes Rust 188 and Swift 358 with one skip; the complete candidate,
signature and independent engine controllers pass. Formal R4 remains FAIL.

| Lane | Actual inputs / double physical confirmations | First blocking boundary |
| --- | --- | --- |
| FAST | **7 / 6**, one product worker | A newly admitted observer publishes an incomplete directory during foreground metadata drain |
| FULL | **8 / 7**, one product worker | A final verification opening has seven nil AppKit owner lookups in its second census |
| Diagnostics | Formal R4 NOT_RUN | Independent controller only |

All three original cleanup receipts are true. Both product workers finish
released/destroyed/drained with owned=0 and two external home/frame observations.
FAST records five superseded jobs; FULL records seven, with the last carrying
the incomplete-state failure. Six or seven physical confirmations must not be
reported as that many finally settled transactions. The raw per-input latency
receipts are retained without claiming a controlled cross-runner speedup.

The A idle and B coordinated staging paths both record zero hits in this run.
The existing held-opening path does run once in FAST; it is recorded separately.
The new D gate addresses FAST's specific new-admission boundary. FULL's query
starts before the eighth click and is a foreground metadata-owner read, not an
observer: `ownersUnavailable=7` means seven nil `NSRunningApplication` results,
not seven AX role errors or proof of process exit. Its deeper cause and the
associated interrupted-selection recovery entry remain unresolved.

## Cold preparation: one verified new directory before a Witness exists

The earlier 69293cd FAST first click was rejected before a Witness or worker
could be created. `prepareGroupSelection` now obtains a real empty Host,
controller and coordinator read-only continuity permit before its first read.
Only fully described unknown only-second additions whose census delta exactly
matches may be staged before consumers. One strictly newer complete directory
must preserve the original context, protected windows and lifetimes before
returning to the original binding, management, actual Witness and write checks.

Cold-only nonces prevent configure/activate/freeze ABA without changing the
existing owner/recovery epochs. The existing Witness still uses its real
InitialReadState; no nonexistent Witness state is fabricated. Original physical
rebinding, closing and WAL checks remain. Normal complete reads add no work.

[The separate cold target evidence](cold-opening-target/README.md) records
**230 functions across 31 suites**, seven matching file hashes, and fourteen
new functions with 51 scenarios. Its independent commit is
`7980d4b6e86004382631f553416559b7f6478a90`. Native continuation coverage and overall
R4 qualification are distinct from these component passes.

## Prior repair: keep an idle observer's single continuation inside its admission

The 67bc, cd6 and ea9319 traces repeatedly show a settled worker being released
after an idle directory sees an unclassified surface only in its second census.
The next real click then has to create another worker. The new path captures
positive idle and the exact settled owner after observer admission, before the
first native read await. It stages only a complete set of only-second additions
whose count exactly explains the census increase, before every feed consumer.

Only that observer's own producer can use the path. The same admitted observer
then reads one strictly newer complete directory without re-entering a foreground
metadata barrier. Fixed producer IDs, revisions and epoch distinguish its first
and unique second read from every newer producer, including one already drained.
The second read receives no staging privilege. Original identities, membership,
geometry and owner/navigation context must still match; absent hidden rows never
confirm a hidden original physically.

A bad/nil second result keeps the original management failure behavior, and
publishes only to the same original Host/session/owner/Witness. A replaced owner
cannot be revoked by that old observation. Complete-but-invalid continuations
revoke only their matching original owner. No role, membership, identity or new
window-write permission is inferred, and Core, worker, confirmation and deadlines
are unchanged.

[Target component validation](idle-observer-target/README.md) retains the exact
five file hashes and original XML: **216 functions across 29 suites passed**,
including 13 new functions with 41 scenarios. The later 0c42 run above records
zero actual A staging hits, so its physical prefixes are not proof of this
continuation's native effectiveness. Cold preparation is addressed separately
above; the earlier unissued-AXPress evidence below is retained unchanged.

## 69293cd: cold preparation and unissued input stop before B

[Exact-head evidence](cloud-69293cd-opening/README.md) retains the original three
lanes of [run 46249142024](https://github.com/haohongfei2001-png/nearpane/actions/runs/46249142024)
at `69293cd39f8c6713def4cfaca04d9b12256a0d54`. FULL source passes Rust 188 and
Swift 345 functions with one skip; the complete candidate passes. All three
independent engine controllers report `FOREIGN_ENGINE_PASS`, cleanup=true, and
26 native request attempts each. Diagnostics has R4 `NOT_RUN`.

FAST records **one actual AXPress / zero double physical confirmations**.
The cold first directory has an unclassified one-sided window 76, producing
`windowRosterChanged` and `windowIdentityOrBounds`. Existing-group preparation
returns revision 4, then Host management correctly observes that incomplete
revision and rejects before Witness or worker creation. A 66 × 20 frame does
not classify the extra window. Neither the Witness initial-opening read nor B
is reached.

FULL records **zero actual inputs / zero confirmations**. The external driver
finds a unique enabled press-capable control but cannot confirm the retained
panel's canonical window identity (`-25204`); its final receipt has issued=false.
All four main-thread sampling receipts are `NOT_RUN / diagnosticsDisabled`.
This proves the input was not issued, without proving a pure harness defect or
excluding Host main-thread delay.

Both lanes record zero coordinated staging/retry events: this run does not
exercise B. No Dock UNKNOWN or expiry occurs in this sample, so the split Dock
failure reasons are also untested. Original cleanup is true in all three lanes;
both product shutdowns include two external home/frame confirmations. The
original FAIL/BLOCKED results are preserved. **Qualification remains false**;
source/controller success and these early boundaries do not establish the
requested same-worker HIDE/SHOW/focus chain or an overall speed improvement.

## Prior repair: one complete opening read before the next coordinated write

The ea9319 FAST second click has already sealed FOCUS and HIDE before the next
HIDE's opening directory fails on one positively nonordinary unowned surface's
home-to-unknown membership change. The next primitive is not yet appended to
the journal or dispatched. That precise read failure now permits one new whole
opening directory while the same coordinator, transaction, owner, epoch,
baseline, journal bytes and metadata scope remain current.

The feed stages that failed read before lifetime, group and management consumers.
The replacement must be complete, have a greater revision and begin after the
new wall/native-time boundary. It cannot retain stale authority or be staged
again. The original complete opening roster, all retained AX/CG/membership and
focus reads, closing roster, exact baseline comparison and WAL verification
still precede the next window operation. No previous HIDE is repeated. Normal
complete directories add no native read, and closing, post-confirmation, focus,
arrival and recovery paths receive no new retry. Idle observer recovery is
handled separately by A above; its native coverage remains unproven.

[Target validation](coordinated-opening-target/README.md) records 203 passing
test functions with the eight tested file hashes and original XML. The normal
WAL append still verifies disk bytes before a write; the new in-memory continuity
proof only permits the extra read. These component results require their own
exact-head native R4 run before any product qualification claim.

The original Dock children guard also now reports which AX/count/type boundary
returned UNKNOWN, without an additional query or changed decision. This addresses
the ambiguity of the ea9319 FULL first failure documented below.

## ea9319: foreground handoff observed; formal R4 remains incomplete

[Exact-head evidence](cloud-ea9319-management/README.md) retains all three lanes
of [run 46245543905](https://github.com/haohongfei2001-png/nearpane/actions/runs/46245543905)
at `ea9319e8e684196d360a3ce590517f1313adc80f`, including source summary/XML,
candidate, original runtime/product receipts, every product worker trace, all
six actual AXPress receipts and hash manifest. Source passes Rust 188 and Swift
330 functions with one skip; the complete candidate and independent engine
controllers pass. **Product qualification remains false.**

FULL records four inputs and three external double physical confirmations.
The first three use the same worker and exercise outgoing HIDE, two SHOW
restores and matching focus changes. Their receipt latencies are 1604.144583,
1294.691458 and 1064.753583 ms. The first transaction is superseded by the second;
the second explicitly completes; the third is interrupted afterward. A fresh
Dock result is consumed UNKNOWN at 1378.327608458, first revoking Host authority
and cancelling the active metadata read. The parallel identity-only window
description finishes later at 1378.645491333 after 687.719 ms, exceeding the
health preparation bound. The fourth input starts a new worker and separately
fails cold `panel-init` at 323.438 ms despite 0.058 ms main-queue admission.
Later automatic activation does not replace that input.

FAST records two inputs and one double confirmation. It directly demonstrates
the management handoff: rejection reads actual foreground revision 65 rather
than UI publication 52 or selection revision 42. That new catalog is incomplete
because an explicitly nonordinary window's membership becomes unknown, before
candidate filtering. Earlier, an unclassified window appearing only in the
second census already caused release of the first worker; its small size alone
does not classify it.

Original cleanup is true in all three lanes; both product lanes externally
confirm return and all their workers end drained with owned=0. Diagnostics is
`FOREIGN_ENGINE_PASS` with R4 `NOT_RUN`. The new paired-window timing event has
a FULL maximum of 25.840 ms; it is separate from the identity-only 687.719 ms
description. No Dock expiry occurs in this sample, but the consumed UNKNOWN is
a real failure. These results neither establish an overall speed improvement
across different runners nor qualify stability or release.

## Prior repair: hand completed foreground observations to management

The cd6 FAST trace exposes a split between selection and management: the actual
click receives a fresh complete revision 5, while the independently published UI
snapshot remains incomplete revision 4. The candidate management callback reads
that published property and rejects `native-catalog` before the first worker.
The rejection's outer revision 5 identifies the selection, not the management
sample; this cause is supported by the publication sequence and callback source.

`CurrentDesktopWindows` now keeps a separate `managementSnapshot` from the latest
normally completed producer. The UI publisher is unchanged. Both production and
acceptance management callbacks read this value dynamically, with the original
freshness, topology, complete catalog, ordinary Space and system ownership guards.
New incomplete/capped results replace old good results, and missing, rejected or
revoked producer outcomes clear the value. Epoch, request/revision and an active
producer ID prevent late replies or a delayed UI publisher from restoring stale
authority. Ending an already completed metadata scope keeps its result; cancelling
one waiter does not invalidate another waiter's shared producer. Existing staged
incomplete reads retain their original nonpublication semantics and cannot grant
a new write permission. No native query or window operation is added.

[Target component receipt](management-observation-target/receipt.json) records
**102 passing functions across 23 suites**, including eight new functions with
13 ordered scenarios using the real feed, fake reader, metadata drain and UI
publication barriers. Source hashes and original XML are retained. These tests
do not establish the new revision's formal R4 runtime result.

The cd6 FULL failure separately isolates 612.859 ms inside an existing native
CG read. Its three query categories were not individually timed. A trace-only
`spacesWindowReadTiming` event now measures the original exact-window description,
paired kernel births and on-screen ID list, plus the remaining local work.
The query order, count, guards, return values, ownership and deadlines are
unchanged; these nested elapsed times must not be added to the enclosing read.
[Native build receipt](management-observation-target/native-receipt.json) records
the production archive, strict worker build and protocol selftest passing with
the exact source hash. This compilation/selftest performs no native window action.

## cd6da82: nonordinary filtering runs; management and native read failures remain

[Exact cd6 source and native evidence](cloud-cd6da82-role/README.md) preserves
Rust 188 passed, Swift 322 passed and one existing skip, complete candidate and
strict signature PASS. FAST has one real R4 input and no double physical
confirmation; it stops at the management mismatch above before the new roster
predicate executes. FULL has three inputs and two double confirmations, taking
1510.626 and 2096.286 ms. The second starts a new worker after the prior owner is
released and is not a steady-state comparison. Sixty of 88 roster calls actually
exclude explicitly nonordinary extras, totalling 108 exclusions across repeated
calls, not 108 distinct windows. No role-read rejection occurs in that lane.

FULL's third click queues through the existing owned-member fallback, completes
the previous selection's superseded handoff, and sends real SHOW. Its two complete
physical views are positive, but the second costs 626.722 ms, including the
612.859 ms CG read. Total confirmation reaches 727.428 ms beyond the original
650 ms bound, so SHOW returns TIMEOUT/Uncertain with ownership retained; the later
focus write is not reached. This is not a successful third selection and does
not justify extending deadlines or reissuing an uncertain move. Original cleanup,
release and external double return checks pass in both product lanes.

The separate diagnostics lane fails an original minimized-window AX list read
before its retire move; it never runs R4. All raw verdicts remain separate, and
qualification remains false. Background incomplete-catalog recovery, continuous
R4 operation, target desktop acceptance and release are still unfinished.

## Prior repair: use explicit nonordinary evidence for unowned candidates

The 67bc native diagnostics identify the same conflict in both lanes: a complete
fresh directory has already read an extra surface's nonordinary AX role, with
minimized/fullscreen attributes present, but the Host then tries to rediscover
that surface as an ordinary AX window. FAST rejects a zero match; FULL spends
595.474 ms in the redundant role attempt and then rejects the window-list read.

The witness now excludes only an unretained, unauthorized extra candidate whose
same complete snapshot contains one exact PID/birth/window identity, this display
and exclusive home membership, and explicit other-role evidence. The distinction
already used by BoundSidebarPair is retained: `overviewOrdinaryRole == false`
requires at least one read minimized/fullscreen attribute. Missing-number and
duplicate-number fallbacks have neither attribute; bare false, unknown, ordinary,
retained and authorized candidates retain their original Host checks. No size,
position, title, absence assumption or cached old role authorizes this exclusion.
The new branch adds no native query or retry. All original physical bindings,
opening/closing equality, focus, claims, permissions and window operations remain.

[Target regression receipt](explicit-role-target/receipt.json) records 94 passing
functions across 22 suites and exact source hashes, including five new functions
covering positive evidence and conflicting identity/scope/ownership cases. These
component checks do not establish the repaired native R4 path; that requires its
own new revision's receipts.

[Exact 67bc evidence](cloud-67bc965-role/README.md) retains FAST two inputs/one
double confirmation and FULL three inputs/two confirmations, with both original
cleanup/release and external double return checks passing. FAST's second click
was captured by the existing retained-member queue; the prior transaction's
interrupted witness leads to recovery/frozen authority, which explains the later
stamp refusal by source and trace inference. FULL separately demonstrates a
normal superseded handoff into the held-member path before the same role conflict.
The fix does not add another click fallback or allow frozen stamps. a12 FULL's
different rebinding refusal did not recur and is not explained by these receipts.

## 67bc diagnostic implementation and target checks

The a12 native run below exercises the Dock repair but stops at two distinct
roster checks. The follow-up records only already returned candidate rows and
the exact existing predicates: an unbound role-read error now retains its source
row; current-click rebinding reports whether construction failed or which of
home/displays/windows/frames/appearances differed. Data is bounded and excludes
titles, paths and content. No native query, retry, deadline, classification,
permission, window operation or recovery rule is added or relaxed.
[Target compilation and regression receipt](roster-diagnostic-target/receipt.json)
records 89 passing functions across 21 suites, with the two changed Swift source
hashes verified. Its formal native validation remains separate from a12 evidence.

## a12afb6: Dock admission exercised; formal R4 still incomplete

[Exact a12 source/native evidence](cloud-a12afb6-latency/README.md) records
Rust 188 passed, Swift 318 total (317 passed and one existing skip), native checks,
and complete candidate/signature PASS. All 64 new periodic Dock polls complete
and are consumed without an observation expiry. Request-to-native-begin maxima
are 7.186 ms in FAST and 2.544 ms in FULL. This run establishes actual execution
of synchronous admission; it is not a controlled overall speed comparison or
proof of behavior under every long callback.

FAST has one real input and zero double physical confirmations. After five
successful full witnesses and an observed exact-focus change, an additional
FixtureA candidate has no matching AX window, so the next closing roster is
rejected before HIDE/SHOW. That does not make the transaction a zero-write run.
FULL has two real inputs and one double confirmation (1737.418 ms); its second
selection fails closing roster construction or equality before the second
physical read. Later automatic activation does not replace the failed input:
its requested window remains hidden and a different window has focus.
Both original cleanup/release receipts and external double return checks pass;
all three workers close owned-zero. R4, stability and release remain unqualified.

### Dock implementation and target component checks

The periodic ownership poll now submits its existing dedicated native queue in
the requesting call, before creating a MainActor completion task. The immutable
single-use result is stored before delivery, so the existing timer can consume
it even when the delivery task has not run. Original request/generation matching,
the 750 ms whole-observation freshness rule and UNKNOWN/EXPOSED refusal stay in
force. The poll caller's priority is captured before crossing the native queue;
idle delivery retains that priority and active delivery remains user-initiated.

[Target component test receipt](dock-enqueue-target/receipt.json) records 17
passing functions across five suites, with source hashes matching the four
changed Swift files. The new held-MainActor test checks the real native queue,
completion slot and consumers; it is a component regression, not an end-to-end
production-poll or WindowServer acceptance claim. A second regression crosses
a user-initiated GCD queue and preserves the original utility caller's delivery
priority. Formal native R4 results for this implementation are recorded above;
the component tests do not replace their failed window-path conclusions.

[The exact a4a2 target Mac run](target-a4a2c406/README.md) passed the complete
source gate and candidate build. Its direct acceptance Controller stopped at a
global current-Space count across two displays; its product R4 independently
yielded to native Stage Manager ownership before opening or starting the desktop
reader. These are separate gates, not proof that the production engine lacks
display-aware topology. It issued zero engine writes and zero R4 inputs;
original cleanup and double fixture return checks passed. That restriction was
not bypassed.

## Previous native result: a4a2c406 source passes; R4 remains incomplete

[Exact a4a2 source/native evidence](cloud-a4a2c406-latency/README.md) records
Rust 188 passed, Swift 317 total functions (316 passed, one existing skip),
all native checks and complete candidate/signature PASS. The new departure
identity selftest passes 28 assertions without window writes or system
enumeration. Qualification remains false.

FAST issues 11 real AXPress inputs and obtains ten double physical confirmations.
The last singleton settles and the production queued join handler completes;
leaving the combined group then fails when the next Dock observation waits
987.601 ms for its MainActor task to start. The prior observation expires before
the new native read finishes. Ownership revocation precedes the directory
cancellation; metadata-scope admission/drain itself is small. All 142 worker
request receipts pass, and the new departure reader is exercised 465 times
without a passive health fault. The next focused Dock enqueue repair requires
its own native evidence; the original freshness rule stays in force.

FULL independently issues one input and obtains no double physical confirmation.
Its own launch panel allocation takes 488.663 ms and exceeds the existing
300 ms native call deadline; the main-queue admission is only 0.923 ms. The
expired guard refuses order-front. FULL never reaches departure or passive
health reads. Both lanes' original product cleanup/release receipts and external
double original-home checks pass, with original workers closed owned-zero.

FAST's original debug physical p50 is 1668.869 ms and p95/max is 2539.538 ms.
Independent receiver reads overlap, but these hosted runs use different machines
and loads; they establish neither an overall speed improvement nor regression.
Member/split, later lifecycle, system interactions, stability and release remain
pending. The existing PR #16 and hidden-Space route remain the work boundary.

## Earlier source/runtime checkpoint: e070187a

[Exact e07018 native/source evidence](cloud-e070187a-latency/README.md) supersedes
its earlier running status. FAST has eight double physical confirmations from
nine issued inputs, followed by a 650 ms passive health timeout. FULL has one
issued input, no double confirmation and an incomplete product shutdown. Its
source gate also exposes cancellation after a sealed HIDE leaving release stuck.
The later source repairs that recovery boundary, removes unnecessary visibility
scanning from identity-only departure checks, and bounds concurrent independent
read-only receivers inside the original complete witness. New native results are
required before claiming improvement or qualification. The original hidden-Space
route and PR #16 remain unchanged; current main's unified host is preserved.

The target Mac was online on 2026-11-29 and reproduced the e070 cancellation
failure in the original StageWindowEngineTests suite. Isolated patch validation
is now possible there; this does not itself qualify the interactive product.

## Earlier source/runtime checkpoint: 90edd11f

Actual source checks pass **309 Swift functions (one existing skip), 188 Rust and
25 native C checks**. The ten new functions / 44 parameter cases run successfully;
complete candidate and strict signature pass. Formal R4 remains incomplete.

FAST executes **ten real thumbnail inputs and ten double physical confirmations**,
and the last singleton selection reaches final settlement. The next join updates
the group directory and performs successful HIDE/READBACK/post witnesses, then
fails its first final semantic comparison. Its specific false predicate is not
logged. Of the 8900.623 ms failed join, 3401.332 ms is compensation, not normal
join latency. The subsequent member button, split and lifecycle gates are not run.

FULL separately executes **seven issued AX actions and six double physical
confirmations**. The seventh action has `-25204`: the original Controller receipt
is BLOCKED after issue; Host records UNKNOWN. No seventh navigation submission is
observed. This is not a failed native move and does not establish non-delivery.
The preceding sixth job has already returned normally. Final-cycle settlement
and later gates are not reached.

FAST debug physical p50 is **2355.258 ms**, maximum **3360.517 ms**. Its first ten
jobs spend 20896.193 ms in 157 complete witnesses versus 4581.951 ms in worker
requests. Singleton permit maxima are only 5.351–28.798 ms; an isolated join check
reaches 544.928 ms and requires phase attribution. FULL's cold first switch is
6609.459 ms, with subsequent switches 1430.838–1785.687 ms. Neither set is a
release latency benchmark. Both lanes recover original windows and empty owned
state. The new held-preparation retry does **not** execute in either lane.

The next focused repair moves existing stack restoration after HIDE/PLACE,
preserving exact focus and original confirmations; a model regression addresses
that independently proven ordering gap. Trace-only changes identify the actual
first false final predicate and time the original permit phases without new live
queries. The external harness separately bounds the single action acknowledgement
at 1 s while retaining 250 ms attribute reads, the original discovery deadline,
and rejection of UNKNOWN. Its physical deadline is tightened to input + 8 s,
including acknowledgement time. These later changes are not qualified by the
90edd run and do not establish improved product latency. Scheduling work remains
within the existing hidden-Space route.

[Exact 90edd evidence, timing attribution, distinct lane failures and recovery](cloud-90edd11f-latency/README.md).
The target Mac is offline at the last check; exact-target GUI acceptance is
NOT_RUN. Interaction polish, stability acceptance and release remain pending.

## Earlier source/runtime checkpoint: 7c8cdc78

The one-file Reader writeback fix is now exercised by both native lanes: real
directory replies return from one helper, with no Swift exclusivity abort.
Source checks pass **299 Swift functions (one existing skip), 188 Rust and 25
native C checks**; complete candidate and strict signature pass. Formal R4 and
release qualification remain incomplete.

FAST records **six real inputs and five double physical confirmations**, taking
**1094.594–1683.448 ms**. The first four physical prefixes are safely superseded;
the fifth selection completes its final exact-focus witnesses and health check
and exits normally after **1407.382 ms**. All 65 worker requests and 14 native
two-positive-view moves pass. Across the five jobs, complete witnesses occupy
4883.944 ms versus 1713.632 ms for worker requests. The new physical-read
instrumentation shows no second-scale actor handoff. These are foundation debug
measurements, not release latency benchmarks.

The sixth held-card preparation fails on its own foreground opening directory:
a new second-only window makes revision 191 incomplete. The metadata scope has
already drained, so extending the observer gate would not address this failure.
The next repair permits at most one complete fresh resample in this specific
no-write preparation, bound to the original current selection and owner. It
preserves all retained-window, physical, closing-roster and Coordinator checks;
its additional read cost and native acceptance still need verification.

FULL independently records **one input and no witness or visibility write**.
Its complete first directory is returned, but the original selected appearance
and group lifetime no longer match. The exact failed directory's target fields
were not logged; earlier and later target observations cannot explain that
specific instant. The next bounded diagnostics record those same returned facts
and existing enumeration counts without another native query or a relaxed guard.

[Exact 7c8 source/runtime evidence, successful reader recovery and distinct lane failures](cloud-7c8cdc78-latency/README.md).
The target Mac remains offline; exact-target GUI acceptance is NOT_RUN. The
member-button repair, later interactions, continuous stability and release gates
are still pending.

## Earlier source/runtime checkpoint: dccee047

Source tests pass, but FAST's actual enumeration aborts **37 times** with Swift
exclusivity conflicts in `Reader.windowList`, valid child status 6 / SIGABRT and
header EOF before decoding. It issues no R4 input. The additional final
cleanup cancellation/status 9 is not counted as another crash. This is the
direct runtime evidence for the subsequent one-file fix above.

FULL receives 28 decoded results and executes one HIDE: native membership ACK
3.994 ms and two positive views 77.210 ms, with a successful Host receipt and
first post-witness. Its second complete confirmation fails at a closing roster
whose accepted count falls from 21 to 19. The missing identities are not logged;
the earlier physical states cannot replace that failed confirmation. The first
RELEASE fails when the complete AX list omits the original target; a later
RELEASE succeeds, and independent double home/frame checks pass.

[Exact dccee source/runtime evidence, crash stack and separate closing/recovery failures](cloud-dccee047-latency/README.md).
Neither a successful native HIDE receipt nor final cleanup establishes a
completed R4 transaction.

## Earlier source/runtime checkpoint: 9af43964

Exact source passes **299 Swift functions (one existing skip), 188 Rust and 25
native AX decoder checks**, including all 12 new geometry and census-wire cases.
The complete candidate and strict signature pass. Formal R4 remains unqualified.

FAST never obtains a decoded desktop snapshot: **37 failed reader requests,
zero R4 inputs**. Its helper is reaped after each failure, but that revision does
not record the transport stage or child status; a reap does not prove a crash.
The independent Controller also fails its initial yellow-button preparation,
which is kept separate from the formal Host's read failure.

Full independently records **one input and zero physical confirmations**: the
first witness rejects a target application's incomplete AX window list before
launch/HIDE/SHOW. Across the run it receives **nine decoded directory replies
from one helper**; the partial directory carrying the new census data arrives
after that refusal. Its new timing
split shows **141.106 ms in the physical read**, with only **0.030 ms** on each
actor handoff. This one failed observation is not a successful-switch benchmark.

The next source exposes the parent/helper failure phase and original process
status, plus the existing target AX-list count/array results, without changing
any refusal, query count, retry policy, identity or timeout. Both lanes recover;
the member-button repair and later interaction stages still need actual coverage.

[Exact 9af439 source/runtime evidence and distinct read failures](cloud-9af43964-latency/README.md).
The target Mac remains offline and exact-target GUI acceptance is NOT_RUN.

## Earlier source/runtime checkpoint: 3f531dae

Exact source passes **295 Swift functions (one existing skip), 188 Rust and 25
native AX decoder checks**. The new Dock handoff suite executes all 20 parameter
cases and the shared edit queue suite all 11 cases. Complete candidate and strict
signature also pass; release qualification remains false.

FAST reaches **12 real inputs / 12 external double physical confirmations**. The
last singleton explicitly settles; the cross-app join executes through the same
queued handler as the UI, then leaving and restoring that combined group both
physically confirm. The timer actually consumes completed Dock readings before
their MainActor callbacks, and no Dock expiry occurs. Following the first input,
the nine singleton switches have a **2017.906 ms median**; group leave and restore
physically confirm in **5216.669 / 6108.214 ms**, with later transaction completion.
Repeated complete witness work dominates those long segments, not worker poll queues.

The next exact-member input is **not issued**: its button extends beyond the R4
panel, and the original input guard rejects it. A separate incomplete background
directory is retained as distinct evidence. The next source fixes actual button
layout using the visible canvas intersection and a correctly cropped full-size
picture, while leaving the input guard intact. It also separates physical-read
execution from actor resumption and records existing enumeration/filter counts;
these changes still require their own native run.

Full independently records **four real inputs / three physical confirmations**.
Its next foreground directory has an incomplete roster, revoking the held session
before the fourth job can SHOW its member. All 39 worker requests and its launch
canary pass. Both lanes complete recovery and independent external home checks,
but neither passes formal R4. The target Mac is offline and exact-target GUI
acceptance remains NOT_RUN.

[Exact 3f531 source/runtime evidence, actual queued join, Dock handoff and distinct failures](cloud-3f531dae-latency/README.md).

## Earlier source/runtime checkpoint: ef5c91c4

Exact source passes **188 Rust, 281 Swift (one existing skip), and 25 native AX
decoder checks**. The eight new observer-preparation functions execute all
15 deterministic cases; the corrected stopped-detector fixture passes with its
original assertions. The complete candidate and strict signature also pass.

Fast records **ten actual inputs and ten external double physical confirmations**,
with a **2086.931 ms median / 2720.798 ms maximum**. Nine confirmed prefixes are
normally superseded; the last selection reaches true, idle, exact-member settlement
in **2741.434 ms**. All 116 worker requests, 158 witnesses and 118 metadata scopes
complete successfully. All ten preparation gates open explicitly. Forty-one real
observer publications remain complete/fresh; the largest previous-native-begin to
next-publication interval is **2095.954 ms**, preserving the unchanged 12-second rule.

After settlement and normal release, join preparation first fails because the timer
expires an old Dock reading while a new ordinary native result has already completed
but awaits MainActor delivery. The new result's later generation mismatch follows
that revocation. The acceptance helper also directly invokes editing outside the
navigation wrapper used by the real menu. The next source repairs the exact-poll
completion handoff and shares that production edit queue; it does not change the
750 ms freshness limit or other native budgets. These repairs remain unverified.

Full independently records **one actual input and no physical confirmation**.
Its first witness completes, then launch-canary Finder AX window-list errors
produce detail 229 / ProbeFocus before document HIDE/SHOW. The 650 ms home-discovery
budget is not exhausted. This separate native refusal remains explicit; fast's
continuous-selection evidence does not fill the full lane's unexecuted phases.

[Exact ef5 source/runtime evidence, real publication cadence and distinct lane failures](cloud-ef5c91c4-latency/README.md).
Both lanes finish cleanup and independent double home/frame/visibility checks.
Formal R4, the approximately two-second latency, later interactions and target GUI
acceptance remain unfinished. Release qualification remains false.

## Earlier source/runtime checkpoint: 786abfef

Exact source passes **188 Rust and 25 native AX decoder checks**. Swift records
**272 passes, one existing skip and one failure**: the stopped-detector fixture
automatically releases after two seconds, and the test fails after 2.940 seconds
when it requires the detector still to be blocked.
The complete app and strict signature build successfully, but the source gate
remains **FAIL**. The next source replaces that fixture's timed release with its
existing explicit release and cleanup; no assertion is removed.

The native confirmation change is exercised: all 28 full-lane moves complete
with timely membership acknowledgement and two complete positive views. Three
take **127.415–181.436 ms**, beyond the former combined 120 ms boundary. Error
retries still use 120 ms; this evidence does not authorize extra error retries.

Fast records **six actual inputs and five external physical confirmations**,
at **1108–1671 ms**. The fifth transaction completes its final observations and
health check. Before the sixth job's first foreground scope, an observer is
already admitted after submit; its incomplete directory later withdraws system
ownership. The trace establishes the admission gap, but does not uniquely identify
which caller created the shared producer. Final release and double home checks pass.

Full records **ten actual inputs and ten external physical confirmations**, with
six normal supersessions and one distinct system-observation interruption. The
last singleton selection reaches a verified, idle, exact-member settlement at
**7350.452 ms**. The following join correctly stops on an incomplete third fresh
read; join/split and later lifecycle phases do not pass. Slow physical switches
take **5015–5730 ms**; repeated complete foreground witness work occupies much
of those intervals, while worker poll queueing remains below 0.2 ms.

The next scheduling repair pauses new observer admission only during each opted-in
R4 job's preparation, from idle submit/dequeue through its first successful complete
foreground read. Already-admitted producers and publishers still drain normally.
Observer publication then resumes through the original metadata gate while the
job can continue. Pausing publication for the entire navigation lane was rejected:
this run contains a **22.895-second** continuous lane, longer than the unchanged
**12-second** snapshot freshness requirement. The narrowed repair still needs
exact-source native verification.

[Exact 786ab source/runtime evidence, acknowledgement proofs, admission ordering and full settlement](cloud-786abfef-latency/README.md).
Both lanes return owned windows and independently confirm home recovery. Continuous
R4 acceptance, later interaction/lifecycle gates and exact-target GUI acceptance
remain incomplete. Release qualification remains false.

## Earlier source/runtime checkpoint: ac252b5a

Exact source passes **180 Rust, 273 Swift (one existing skip), and 25 native
AX decoder checks**; the complete candidate and strict signature pass. The
three new original-member handoff test functions execute all 28 cases.

Fast records **three actual inputs and two external physical confirmations**.
The first transaction safely yields to the next input. The second queued exact
member completes SHOW, READBACK, both full post observations, exact focus, HIDE
and final commit in **1735.452 ms**; its external confirmation is **1470.543 ms**.
The third SHOW fails after one complete positive native view takes **167.657 ms**,
past the original combined 120 ms move-confirmation budget. Its membership was
read after the slow AX observation, so this run does not prove timely landing.
A separate **670.610 ms** interval before a metadata producer is created remains
unattributed; the next source adds precise timing around the existing checks.

Full records **ten actual inputs and ten external physical confirmations**,
with all 115 worker requests successful. The first nine selections safely hand
off confirmed prefixes; they are not nine committed transactions. The harness
checks the hidden group for its next scenario before the final transaction
finishes and stops with `crossAppSourceNotHeld`. Later witness cancellation
occurs after cleanup has started. The next source waits for the original
selection's real completion only at the two dependent join/split phase boundaries.

The native correction explicitly separates timely membership acknowledgement
from complete positive confirmation: **120 ms** for the former, **650 ms total**
for two complete positive views, both measured from the original single move's
return. Transient error retries retain the original 120 ms limit; every positive
result must pass authority and deadline checks. This is a confirmation-budget
change and still needs exact-source native verification.

[Exact ac252 source/runtime evidence, successful member handoff and distinct remaining failures](cloud-ac252b5a-latency/README.md).
Both original-owner releases and independent double home checks pass. Continuous
R4 acceptance, later interaction/lifecycle gates and exact-target GUI acceptance
remain incomplete. Release qualification remains false.

## Earlier source/runtime checkpoint: d86660db

Exact source passes **180 Rust, 270 Swift (one existing skip), and 25 native
AX decoder checks**; the complete candidate and strict signature pass. All
thirteen new metadata scheduling cases execute successfully. Both unsampled
R4 lanes complete the first real switch, with two HIDE primitives, exact focus,
READBACK and both complete Host confirmations.

Fast/full each record **two actual inputs, one external physical confirmation
and one completed internal transaction**. First external confirmation takes
**1337.591 / 1550.422 ms**; transaction completion takes **1670.221 / 1850.259 ms**.
The next press reaches an old current card during final verification, after its
ordinary appearance correctly expires but before the held-card handoff. It is
rejected before navigation submission. No product SHOW is issued.

All thirteen metadata scopes in each lane reserve, drain and end; real prior
producer/publisher drains are observed. There is no incomplete-directory or
worker failure in these runs. The next repair is the explicit original-member
selection handoff into the existing stage queue, with fresh held-group checks.
It must not preserve expired ordinary appearances or turn pictures into permits.

[Exact d866 source/runtime evidence, scope ordering and second-click handoff](cloud-d86660db-latency/README.md).
Both real-hide recoveries and independent two-read home checks pass. Continuous
R4, exact-target GUI acceptance and release qualification remain incomplete.

## Earlier source/runtime checkpoint: 7aea52c5

Exact source passes **180 Rust, 263 Swift (one existing skip), and 25 native
AX decoder checks**; the complete candidate and strict signature pass. All ten
new deterministic shared-publication cases execute successfully. Both unsampled
R4 lanes receive one actual input and confirm no complete switch; neither
exercises the new initial staging branch in this run.

Fast verifies the exact selected focus and two HIDE primitives, then loses the
transport epoch after a background read observes the second target's membership
transition. Full stops during initial binding after a different background read
adds two role-unknown small surfaces. The observed revocations and source path
identify a wider metadata scheduling problem; they do not justify ignoring
incomplete snapshots or widening retry rules.

[Exact 7aea source/runtime evidence, event ordering and recovery](cloud-7aea52c5-latency/README.md).
Both original-owner cleanups and independent two-read home checks pass. Continuous
R4, exact-target GUI acceptance and release qualification remain incomplete.

## Earlier source/runtime checkpoint: 987215dc

Exact source passes **180 Rust, 258 Swift (one existing skip), and 25 native
AX decoder checks**; the complete release build/signature pass. Unsampled full
receives two real inputs and records external physical confirmations at
**2183.082 / 4398.461 ms**. Three HIDE, one SHOW and focus confirmation pass,
but the second transaction subsequently fails in its final roster confirmation.
Two physical confirmations are not two committed transactions. Unsampled fast
exercises the existing initial retry, then loses its original intent before
the complete retry result can finish validation.

[Original 9872 evidence, initial publication race and late role-access failure](cloud-987215dc-latency/README.md).
[Previous 2d7d source/runtime evidence and distinct prewrite failures](cloud-2d7d1beb-latency/README.md).
The next product change stages only the qualifying first incomplete prebinding
result before shared mutations/publication; it preserves the existing fresh
retry, all subsequent failure rules and the original hidden-Space backend.
Both recoveries pass, but continuous R4 and exact-target GUI acceptance remain
incomplete. Release qualification remains false.

## Earlier source/runtime checkpoint: caa2e0aa

Exact source passes **180 Rust, 255 Swift (one existing skip), and 25 native
AX decoder checks**; the complete release build/signature pass. Unsampled full
confirms one real R4 switch in **1890.56 ms**. Its next SHOW succeeds, but the
first full confirmation after focus rejects an unbound directory item's
changing membership. Unsampled fast stops earlier at live-window binding, before
a worker exists. Both Host releases and independent two-read home checks pass.
Continuous R4 operation and release qualification remain incomplete.

[Original caa2 source/runtime evidence, precise post-focus failure and click cost partition](cloud-caa2e0aa-latency/README.md).
The initial-directory retry passes 43 parameter cases but is not exercised by
either runtime lane. The next diagnostic change adds first-failed binding
conditions and bounded existing facts about rejected catalog rows; it does not
ignore those failures or expand the retry to already-bound windows.

## Earlier initial-read checkpoint: 1e5d357a

Exact-source validation passes **180 Rust, 248 Swift (one existing skip), and
25 native AX decoder checks**; the complete application and strict signature
pass. Both R4 lanes receive one real input and confirm zero switches: full
rejects an inconsistent opening roster before binding, while sampled fast loses
dispatch after delayed Dock callbacks. Neither reaches managed-window HIDE/SHOW.
Both cleanups and independent two-home reads pass; release remains unqualified.

[Original 1e5d source/runtime evidence and the distinct initial-read failures](cloud-1e5d357a-latency/README.md).

## Earlier R4 latency checkpoint: 5e3a7ea4

The complete, unsampled release candidate confirms its first actual R4 selection in
**1906.94 ms**, versus **4798.33 ms** for the corresponding d614f58d step. Its second
SHOW lacks a complete acknowledgement; sampled fast confirms two of three inputs
before a separate passive-health timeout. Both current Hosts release successfully
and receive independent two-read home confirmation. The exact target source gate
passes 180 Rust and 248 Swift cases (one skip); cloud source has eight failed reader
fixture functions. The complete release build/signature pass, but source and R4
acceptance remain failed. These results do not grant release qualification.

[Exact source/runtime evidence, non-overlapping click timelines and remaining failures](cloud-5e3a7ea4-latency/README.md)
are preserved with original hashes. The subsequent AX attribute batch and native
test-fixture changes require their own native verification.

## Implemented product path

The complete Swift Host keeps the R4 surface and embedded voice/screenshot/file modules. R4 thumbnail
selection reaches the independent group coordinator and the Rust Spaces engine. The candidate neither
selects Corner nor mirrors Apple's strip. A separately signed, sealed worker retains the same Rust engine
and original AX leases across Host exit; losing the anonymous pipe enters release-only cleanup. The
worker still uses the existing static library and C ABI, not a second window-management implementation.

| Behavior | Main implementation |
| --- | --- |
| Real hidden retirement and return | `Engine/nearpane-window-engine/src/spaces`, `LinkedSpacesEngineTransport` |
| Group switching, member focus, last minimized group, z order | `StageGroupCoordinator`, `StageWindowEngine` |
| Physical identity, ordinary home and visibility readback | `StageWindowEngineWitness`, `StageHostWindow`, `StageWindowPhysicalReader` |
| Actual R4 card, merge/detach and yellow minimize | `DesktopSurface`, `StageGroupPictures`, `IndependentStageGroupEditing`, `IndependentStageMinimizeObserver` |
| Native system handback and focused-group resume | `StageWindowEngineHost`, `DisplayPanels` |
| Isolated full workbench and packaging | `NearpaneApp`, `CandidateProfile`, `IndependentStagePolicy`, `package.py` |
| Controlled foreign windows, real product presses and cleanup | `scripts/acceptance/independent-stage/run.py`, `controller.m`, `IndependentStageAcceptance.swift` |

These are code-completion claims. The evidence below determines which native effects have actually passed.

## Executed evidence

| Source/environment | Observation | Meaning |
| --- | --- | --- |
| Historical `9509bd0`, target 27.0 / 26A428, arm64, SIP enabled | Own panel entered hidden Space 5643, returned to ordinary home 4, empty Space destroyed | Own-window mechanism established; foreign writes were zero |
| `da51f75`, same target | Two independent fixture apps/three windows read twice with AX and identity; launch rejected with detail 217; cleanup passed | Foreign writes zero; own-panel preparation blocked |
| `9c1be70`, target diagnostic | Actual `NSApplication.run` succeeds where manual run-loop pumping did not; main-queue callback reentry then timed out | Harness defect, not failed foreign migration |
| Target focus contrast | Global AX focused-application call failed; direct front-app AX focused-window and CG ID succeeded | Production and canary now verify front process birth/owner and exact focused AX window directly |
| Corrected own-panel focus/run-loop diagnostic, target | Prepare/open/read/close succeeded and original focus matched | No Space creation or foreign migration performed in this diagnostic |
| `2a0cfbe9b16675905237ab1917fe48b9a61d8789`, hosted macOS 27.0.1 / 26A434, SIP disabled | Source step and full release/resource checks passed; later standalone-executable signature check used the wrong bundle context | Fixed at `283831ef` by sealing and verifying the complete bundle |
| `283831ef8fdd452a50dd8a637d8a501ba9efb0ae`, same hosted environment | Source, complete workspace build, bundled worker C/protocol, strict/deep bundle signature and ZIP passed | Actual downloadable development candidate; no release qualification |
| Same `283831ef` runtime | AX trusted; ordinary-desktop preflight blocked before enrollment/canary; foreign writes zero; both fixtures exited normally | `NOT_RUN` for foreign migration; product cleanup also exposed a read-adapter defect, not migration failure |
| `3493f968`, same hosted environment | 150 Rust, 151 Swift and 8 Python passed; 1 signed live-fixture case skipped; complete candidate and strict signature passed | Latest fully source-checked candidate checkpoint at that run; [original evidence](cloud-3493f968/README.md) |
| `a73454a1`, native renderer controls | AutoHide left-edge reveal and zero-row baseline both show actual native tilted thumbnails; 13 samples each; complete restoration | Both configurations rejected; [original AX/CG, pixels and restoration](cloud-a73454a1/README.md) |
| `a73454a1`, desktop initialization | System created ordinary Space 12 with a real UUID; selection became current after the helper's early deadline; cleanup restored original Space 1 | No foreign writes; helper timing failure is not a failed migration |
| `6558c2d5`, diagnostics | New raw platform diagnostic compiled; temporary native-desktop cleanup failed its first animation-time read, then completed | No fixture/platform move executed; [original preparation and cleanup](cloud-6558c2d5-diagnostics/README.md) |
| `bdedf131`, hosted platform experiment | Two external processes' windows completed four real hidden/return moves; same-app sibling unchanged; two full observations per stage; owned hidden Space emptied and destroyed | `PLATFORM_FOREIGN_PASS` on 26A434/SIP disabled; [original evidence](cloud-bdedf131-platform/README.md). Engine/R4 not run, target not qualified, separate ordinary-desktop cleanup unconfirmed |
| `6558c2d5`, full lane | 150 Rust, 153 Swift and 17 Python passed; one signed live fixture skipped; complete candidate and strict signature passed; platform foreign result repeated | R4 sees all three correct fixtures but `catalogComplete=false`; no R4 input yet. [Candidate and product receipt](cloud-6558c2d5-full/README.md) |
| `e630b6bc`, diagnostics | Two foreign hidden/return cycles on original home 1, four writes, hidden Space 12 emptied/destroyed; no ordinary desktop created | Independent platform replication with cleanup; engine/R4 remain separate. [Original result references](cloud-e630b6bc-diagnostics/README.md) |
| `e630b6bc`, full lane | Real ordinary Desktop 12 initialized and later removed; final original inventory restored exactly; full candidate passed | CI-only desktop cleanup fixed and independently verified; [original receipts](cloud-e630b6bc-full/README.md) |
| `5e458d1d`, full lane | 150 Rust and 154 Swift passed, one explicit skip; complete candidate/signature passed; three real R4 windows correctly identified | Activation request declined before canary; 15 unknown-membership CG surfaces blocked catalogue completeness, no R4 input. [Exact observations](cloud-5e458d1d-full/README.md) |
| `81669d13`, normal-engine diagnostics | Main/Frontmost writes and final true focus succeeded; an additional preparation requirement still stopped canary | Zero engine hide/restore requests; [original focus and cleanup evidence](cloud-81669d13-engine/README.md) |
| `5607d3b3`, full lane | 150 Rust, 156 Swift and 17 Python passed, one explicit skip; complete candidate/signature passed; normal engine canary, foreign round trip, same-app separation and cross-app combination passed | Repeated switching exposed aggregate ownership being misread as target ownership; nine hide/restore attempts include a rejected cleanup request. R4 not run. [Original engine and candidate evidence](cloud-5607d3b3-full/README.md) |
| `81669d13`, full R4 readiness | Complete catalogue, three distinct fixture groups, Spaces capability, ordinary system context, real previews and visible formal panel all confirmed | The strict button search found no input; zero presses. This proves the earlier reader fix worked, not a completed R4 switch. [Original product receipt](cloud-81669d13-r4/README.md) |
| `bbc08a09`, diagnostics and source | 151 Rust and 156 Swift passed, one explicit skip; normal engine canary and three A→B→C→A cycles passed, with 22 confirmed hide/show requests | The yellow request was rejected after an earlier health failure; final physical readback still found A1 in hidden Space 24. Cleanup genuinely failed. [Original engine, traces and source result](cloud-bbc08a09-diagnostics/README.md) |
| `bbc08a09`, separate full VM | Source checks, complete candidate and strict signature passed; own canary reached hidden Space but return did not confirm, leaving Space 13 | Zero foreign requests and R4 not run; this VM does not inherit the diagnostics VM's group-cycle success. [Original package and runtime evidence](cloud-bbc08a09-full/README.md) |
| `3bcb0640`, diagnostics | Own panel acquired home in 4/24 ms and passed hidden-view; finish-canary returned Identity; bounded release on the original engine then completed physical cleanup | Zero foreign requests, BLOCKED rather than a failed foreign move; yellow behavior was not re-exercised. [Original canary and cleanup records](cloud-3bcb0640-diagnostics/README.md) |
| `1d7402d4`, diagnostics | Launch, foreign/same-app/cross-app and three complete cycles passed; yellow adoption returned MinimizedOrAX; original hidden A1 briefly returned AX CannotComplete | A second release on the same engine restored all three windows and exact original inventory. Cleanup passed; yellow remains FAIL. [Original AX and cleanup evidence](cloud-1d7402d4-diagnostics/README.md) |
| `3bcb0640`, full product | Source and complete candidate/signature passed; real exported R4 AX button pressed once, AXPress=0, followed by R4SwitchReadbackFailed | Actual input is proven; successful product scheduling is not. No visibility WAL or worker log was created. Cleanup passed. [Original product, input and screenshots](cloud-3bcb0640-full/README.md) |
| `32f22cd4`, diagnostics | Launch and three group cycles passed; an actually inconsistent CG visibility pair was re-read successfully; hidden A1's original AX object then returned CannotComplete during yellow minimization | Earliest health latch is now directly identified. Same-engine retry restored all windows and inventory; original yellow FAIL remains. [Original earliest-fault trace](cloud-32f22cd4-diagnostics/README.md) |
| `33d65484`, diagnostics | The specific AX CannotComplete recovered with two complete health observations; launch and three cycles passed; yellow reached binding and failed on a nonstandard subrole | Observation retry is physically confirmed. Yellow remains FAIL and same-engine cleanup passed. [Original trace](cloud-33d65484-diagnostics/README.md) |
| `33d65484`, full candidate | 155 Rust and 162 Swift passed, one explicit skip; complete app and strict signature passed; normal engine cycles passed; yellow failed; actual external R4 reads timed out before input | Zero real button presses, no handler claim, cleanup passed, cold restart NOT_RUN. [Original candidate and AX receipt](cloud-33d65484-full/README.md) |
| `3e197761`, diagnostics | All six initial readbacks passed with zero hidden ownership; the first never-hidden window retained its original AX identity through real minimization and reported AXDialog | Initial registration is physically proven. The earlier AXUnknown-only transition check refused this actual state before any foreign mini move; cleanup passed. The narrow follow-up admits the observed state only on that original registered window. [Original receipts](cloud-3e197761-diagnostics/README.md) |
| `44bc3759`, diagnostics | Original minimized AXDialog accepted; engine reached hidden Space 15 membership, then the single AX demini request did not finish within the old Space deadline | Initial yellow remains FAIL; cleanup passed. The next source change separately bounds completion observations and rejects any observed escape. [Original boundary](cloud-44bc3759-diagnostics/README.md) |
| `44bc3759`, full R4 | Actual AXPress reached current-card handling, fresh complete/bound groups and a real configured worker; all three window previews rendered; activation rejected before NP_LAUNCH | Product switch FAIL with cleanup PASS. New read-only phases distinguish the initial witness and coordinator guards. Its source fixture had two failed cases, so this binary is not promoted. [Original product trace and image](cloud-44bc3759-full/README.md) |
| `a60c0a3b`, full | 157 Rust and 166 Swift passed, one explicit skip; complete app and strict signature passed; real R4 press reached the worker but activation remained incomplete | Source fixture correction verified; R4 FAIL and cleanup PASS. [Original candidate and product receipt](cloud-a60c0a3b-full/README.md) |
| `48c2ab44`, diagnostics | Initial visible registrations passed; original minimized window reached hidden 15, then forward membership became `[15,16]` with original home 12 empty | Initial yellow FAIL, cleanup PASS. The original rule stopped before proving extra Space type or later completion. [Original observation and bounded correction](cloud-48c2ab44-diagnostics/README.md) |
| `48c2ab44`, full | 159 Rust and 166 Swift passed, one explicit skip; complete app/signature passed; actual R4 input reached configuration but initial physical read rejected Finder's AXScrollArea with no ordinary window number | R4 FAIL before NP_LAUNCH, cleanup PASS. Positive desktop structure must be established by the next run; a zero number alone grants no authority. [Original phase and candidate](cloud-48c2ab44-full/README.md) |
| `b309067f`, compile | Two installed-fixture callers omitted the new internal readFocus argument; worker/archive build stopped before Swift language compilation or GUI work | Compile failure corrected in b43d; no native conclusion. [Original source receipt](cloud-b309067f-build/README.md) |
| `b43d5a93`, diagnostics | Extra Space 16 is excluded from complete managed roster; actual animation is temporarily onscreen. Fields settle by 621 ms and repeat at 653 ms | Initial yellow FAIL at old 650 ms boundary, cleanup PASS. Dedicated 1000 ms active-completion source follows with final checks unchanged. [Original actual timings](cloud-b43d5a93-diagnostics/README.md) |
| `b43d5a93`, source and R4-fast | 160 Rust and 169 Swift passed, one explicit skip; actual debug Host built and actual card press entered the queue, then dispatch/epoch were withdrawn during system confirmation | Product FAIL, cleanup PASS, no worker or new Finder structure sample. Fast debug is separate from full workspace release. [Original source and product receipts](cloud-b43d5a93-r4-fast/README.md) |
| `b43d5a93`, full release | Complete workspace build and strict signature passed; real input independently lost dispatch during a 1.400-second system confirmation, before the group-choice Host or worker | Product FAIL, cleanup PASS. Three real previews appeared later; their rendering does not prove dispatch or recover the rejected click. [Complete candidate and original release phases](cloud-b43d5a93-full/README.md) |
| `9cec081f`, diagnostics | Same VM actually passes initial registration, first yellow, foreign round trip, same-app separation, cross-app combination, all three cycles, later yellow and focus; 34 verified receipts include 26 hide/restore requests | FOREIGN_ENGINE_PASS and first-release cleanup PASS; full original inventory restored twice. Product R4 NOT_RUN and target-SIP-enabled qualification remain separate. [Original complete engine evidence](cloud-9cec081f-diagnostics/README.md) |
| `9cec081f`, R4-fast | This VM also passes the normal engine; final button role/identifier return AXCannotComplete (-25204), before any action is issued | R4 BLOCKED, input zero, cleanup PASS. The original green job is not a product result; product-supplied lanes now require a real R4 PASS to exit zero. [Original no-input receipt](cloud-9cec081f-r4-fast/README.md) |
| `9cec081f`, full release | 161 Rust and 169 Swift passed, one explicit skip; complete app/signature and this VM's normal engine passed; real R4 input passes native confirmation and reaches worker | Initial Swift witness rejects Finder's listed desktop AXScrollArea form; no NP_LAUNCH, product FAIL, cleanup PASS. Self equality/exact list count are required by the next candidate, not assumed proved. [Original structure and complete candidate](cloud-9cec081f-full/README.md) |
| `3d79921c`, diagnostics | Initial and later yellow, foreign round trip, same-app independence, cross-app combination, all three cycles and focus pass with 34 verified receipts; complete original inventory restored twice | Independent FOREIGN_ENGINE_PASS and first-release cleanup PASS; no R4/target qualification. [Original complete engine receipts](cloud-3d79921c-diagnostics/README.md) |
| `3d79921c`, R4-fast | Initial yellow and group cycles pass; passive health exhausts its 650 ms budget after original hidden sibling AXCannotComplete, before later yellow starts. Product button's six attributes and panel checks succeed, repeated action-name query times out | Engine later-yellow FAIL, product BLOCKED/input zero, cleanup PASS. Neither another VM's engine PASS nor this button discovery changes those results. [Original earliest fault and no-input receipts](cloud-3d79921c-r4-fast/README.md) |
| `3d79921c`, full release | 161 Rust and 170 Swift pass, one explicit skip; full app/signature and this VM's whole engine sequence pass. Actual button discovery confirms AXPress, but its redundant final action-name query returns AXCannotComplete | Source-checked complete candidate; R4 BLOCKED/input zero, cleanup PASS. The new Finder predicate and worker activation are not reached. [Original source, candidate and runtime evidence](cloud-3d79921c-full/README.md) |

| `2f3eddda`, diagnostics | All engine checks and first-release cleanup pass again; original hidden sibling has AXCannotComplete at 167/482 ms, then two complete reads by 645 ms | FOREIGN_ENGINE_PASS; this VM does not consume the new extra health interval. First active demini completion needs 874 ms. [Original timed result](cloud-2f3eddda-diagnostics/README.md) |
| `2f3eddda`, R4-fast | Real AXPress input1 reaches group job; actual ordinary Dock read is 1.27 ms, delivery age 483.7 ms, but pre-request clock causes sampleExpired and epoch withdrawal. Three real images render; all windows remain at home | Product FAIL, cleanup PASS; current previews are not held-window proof. This VM's entire normal engine passes independently. [Actual input, read interval and screenshot](cloud-2f3eddda-r4-fast/README.md) |
| `2f3eddda`, full release | 162 Rust / 170 Swift pass, one skip; complete workspace/signature and this VM's normal engine pass. Product compound pre-press context check declines before input | Latest source-checked complete candidate; product BLOCKED/input0, cleanup PASS. Exact failed context field is unobserved, not assigned the fast VM's cause. [Original candidate and product receipt](cloud-2f3eddda-full/README.md) |

| `dd665ed2`, diagnostics | Own-panel hidden and return pass, then first close-time CG description/on-screen disagreement returns Readback217; existing observation loop exits early | BLOCKED, zero foreign actions, first-release and double physical cleanup PASS. Follow-up keeps unknown reads inside the original120ms loop. [Exact canary fault](cloud-dd665ed2-diagnostics/README.md) |
| `dd665ed2`, R4-fast | 162 Rust /172 Swift pass, one skip; both new freshness regressions execute. Actual Dock delivery age1009.32ms after11.14ms read genuinely expires; helper AX tree remains incomplete before input | Normal engine passes independently, product BLOCKED/input0, cleanup PASS. Main-thread cause requires the newly added external sample. [Original actual timings](cloud-dd665ed2-r4-fast/README.md) |
| `dd665ed2`, full release | Complete app/signature and this VM's engine pass; real R4 input1, all four pre-press context fields true, no panel movement. Actual Dock read+delivery773.334ms correctly exceeds750ms before group job | Latest source-checked complete candidate; product FAIL/cleanup PASS, no Finder/worker-launch result. [Original full candidate and trace](cloud-dd665ed2-full/README.md) |

| `3437abd5`, normal engines | Diagnostics, fast and full each independently pass the complete foreign engine sequence and cleanup; diagnostics own-close succeeds without the new retry branch firing | FOREIGN_ENGINE_PASS on hosted26A434/SIPoff; no inferred target/R4 qualification. Diagnostics [artifact15080511104](https://github.com/haohongfei2001-png/nearpane/actions/runs/45738564830/artifacts/15080511104), SHA256 `a5cc39da39c8a1112b6eda4ae689c912e47dd3aa7a81b2a3ac216547738a9446`; full/fast originals below |
| `3437abd5`, R4-fast and profile | Source164 Rust/174 Swift pass, one skip. First-frame AX history creation occupies14/83 main-thread leaf samples; button's final canonical mapping is unconfirmed before input | Product BLOCKED/input0, cleanup PASS. The entire sample is retained, not only chosen stacks. [Actual original sample and receipts](cloud-3437abd5-r4-fast/README.md) |
| `3437abd5`, full release and profile | Full package/signature pass; actual input1, exact Finder self/listed-once structure, fresh3-window bindings and ready worker. Two synchronous physical rebinding passes occupy104/114 sampled main-thread paths; opening-roster then rejects stale system ownership | Product FAIL before NP_LAUNCH, cleanup PASS, worker owns zero. C Finder predicate remains unexecuted. [Complete candidate, entire sample, Finder/worker and physical receipts](cloud-3437abd5-full/README.md) |

| `8805a3db`, source/full package and normal engines |164 Rust/174 Swift pass, one skip; complete workspace/signatures pass. All three VMs independently pass the complete normal foreign engine and cleanup | Earlier source-checked full candidate; diagnostics34/34 receipts,10checks, first/later yellow595/613ms, firstrelease74.134ms/owned0. [Full original](cloud-8805-full/README.md); diagnostics [artifact15081238976](https://github.com/haohongfei2001-png/nearpane/actions/runs/45742189742/artifacts/15081238976), SHA256 `e9796baf049b34205d52089dcf0d572cf3d3f44a4359721469cba74280986664` |
| `8805a3db`, fast actual R4 | Same retained panel confirmed, input1/AXPress0, first witness completes3 windows/3 managed. Actual Dock sample age1133.81ms revokes ownership before NP_LAUNCH;10/86 sampled main-thread paths identify witness reads | Product FAIL/cleanup PASS. Initial binding existed; this run does not physically cover cold rebinding. [Full sample and receipts](cloud-8805-r4-fast/README.md) |
| `8805a3db`, full actual R4 | Discovery same-panel succeeds, final retainedAXPanelIdentity unconfirmed before button validation/input; its inner call's specific error was not recorded | BLOCKED/input0/cleanup PASS; neither wrong-window nor timeout inferred. [Full original](cloud-8805-full/README.md) |
| `8805a3db`, target26A428/SIPon | Own panel obtains matching complete home4 at3/208ms; second exceeds120ms discovery budget. No hidden Space created, foreign requests0; original inventory/windows and both fixture exits confirmed | Executed engineering blocker, not bridge failure. [Original target trace and hashes](target-8805-panel-home/README.md) |

| **350e848c, actual target26A428/SIP enabled** | **34/34 engine receipts,10/10 checks,26 hide/restore requests,68 two-observation foreign readbacks PASS**; same-app/cross-app/three cycles/first and later yellow/focus. Firstrelease537.5ms/owned0; original3 windows and16-entry inventory restored twice | **Target foreign engine established**, cleanupPASS, both fixture exits0. Actual own-close217 recovery exercised. R4NOT_RUN/overallINCOMPLETE remains explicit. [Raw target evidence and166 Rust PASS](target-350e-engine/README.md) |
|350e848c, separate hosted diagnostics/source |166 Rust/174 Swift pass, one skip. Diagnostics34/34receipts and10checks PASS, first/later yellow759/670ms, firstrelease151.5ms/owned0, fullcleanupPASS; own-close217 retry actually executes | Independent hosted result, not merged with target/product evidence. [artifact15148512070](https://github.com/haohongfei2001-png/nearpane/actions/runs/45883578306/artifacts/15148512070), SHA256 `0700985ae5399aeecccd19205fa6ba022ecf50b5c2bfed99a630ff10fe710cd0` |
|350e848c, full workspace and R4 |Complete candidate/resources/strict-deep signature PASS. Normal engine independently passes. Product AX discovery ends at windowListRead=-25204 before input or witness | Product BLOCKED/input0, cleanup PASS. Full main-thread sample retained. [Original and candidate metadata](cloud-350e-full/README.md) |
|350e848c, fast R4 |One actual AXPress/error0/same retained panel; real context total age901.886ms withdraws dispatch before group job/witness | Product FAIL, cleanup PASS, cold/lifecycle/crash NOT_RUN. Presentation-state reads identified in complete sample. [Original](cloud-350e-r4-fast/README.md) |

The specific AXCannotComplete health correction has now executed successfully, inside its original
650 ms budget and on the same retained witness. The next yellow correction registers every initially
visible standard AX window through the existing readback operation, retains that exact identity across
return, and requires it when adopting a later real minimization. Tests separately exercise the first
active window's yellow button before any previous hide/show and the later repeated-switch case.
Worker-to-owner correlation and read-only cold-start reconciliation passed source tests; the same-profile
restart scenario still needs to prove actual worker return, old-ledger retirement and resumed R4 operation.
The normal card path also now refreshes and atomically rebinds a complete live scope when an explicit
current click encounters new session lifetimes, without requiring an extra menu action or silently
substituting ordinary focus. These later source changes are not yet a product acceptance result.
The latest completed `350e848c` source run passed **166 Rust and174 Swift cases, with one explicit skip**;
the new binding, desktop-focus and original minimized-window tests actually executed. The latest
completed full candidate is separately recorded below. Source changes also retain the new-window resume intent after recording the new
singleton clears the old active marker, and add real creation/closure/application-exit acceptance.
Those lifecycle cases run only after the main R4 and same-profile crash/restart cleanup pass; missing
prerequisites remain NOT_RUN. A later card success cannot erase a failed automatic arrival.
The existing closed-window proof/return/retirement path now also handles a closure discovered by
health before the regular snapshot read. This reuses the same original-worker release and independent
AX/CG closure confirmation; it does not invent a replacement-window writer.
System-interaction receipts now preserve their already sampled entry states. The generic signed-Dock
overview alone cannot qualify App Exposé; that subtype stays UNKNOWN until the bounded raw Dock
metadata proves a distinction. Its controlled comparison continues in cloud. Split View receipts
separately name the fixture owner's explicit focus command and do not infer native automatic focus.
The existing foundation/debug configuration now supplies an earlier native R4 feedback lane with
the same Host, engine and sealed acceptance packaging. Its result is separate from the complete
workspace/release lane and never replaces that build or its native acceptance.
Repeated native AutoHide/zero-row controls are now an explicit
workflow input: their already committed negative renderer evidence is not rerun on every unrelated
engine fix, and the diagnostic tools and full cleanup conditions remain available.

Full original source receipts: [cloud-2a0cfbe9](cloud-2a0cfbe9/README.md): 147 Rust, 136 Swift and 8 Python cases passed; one signed live-fixture Swift case was explicitly skipped.

Source CI: [run 45675486685](https://github.com/haohongfei2001-png/nearpane/actions/runs/45675486685).
Subsequent committed corrections and final candidate receipts are added below after execution; a running
or failed build is never advertised as a complete candidate.

Original target receipts:

- [Initial candidate run and cleanup](target-da51f75/README.md)
- [Main-queue timeout and cleanup](target-9c1be70-mainqueue/README.md)
- [Run-loop A/B receipt](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/engineering/verification/independent-stage/target-own-panel-runloop-20261126.json)
- [Direct-focus own-panel diagnostic](https://github.com/haohongfei2001-png/nearpane/blob/537fa8021d05b43d54a07b55303deb6dc5f3d2fb/engineering/verification/independent-stage/target-direct-focus-20261126.json)
- [Read-only native-engine/strip inventory](../../../tools/native-stage-decoupling/evidence/macos-27.0-26A428-inventory.json)
- [Read-only front-focus contrast](../../../tools/native-stage-decoupling/evidence/macos-27.0-26A428-focus-readback.json)

The target connector previously stopped responding; those unstarted calls have no WindowServer result.
It returned online on2026-11-26 at19:13UTC. The clean isolated clone was fast-forwarded to8805 and
the blocked8805 trial and complete successful350e foreign-engine trial above executed. The daily application and its checkout were not replaced.
The initial missing-Cargo PATH attempt stopped before creating any fixture; the recorded trial reused
the existing portable compiler. Target cleanup is preserved separately from hosted results.

## Complete candidate checkpoints

[350e848c full receipts](cloud-350e-full/README.md) identify the latest source-checked complete
candidate in [artifact15148989122](https://github.com/haohongfei2001-png/nearpane/actions/runs/45883578306/artifacts/15148989122).
The independently rehashed inner ZIP is25,361,971 bytes, SHA256
`ef3ea48565d3ce551e1cb64432b00e83af9cd147e67808e3f13fcb57e58ea513`.
166 Rust/174 Swift pass, one skip; complete workspace/resources/strict-deep signature pass.
The VM's normal foreign engine and cleanup pass, while formal R4 discovery is incomplete
before input. This source separately passed the actual target-SIP foreign engine above;
neither result grants formal R4 product or Developer ID notarization qualification.

[8805a3db full receipts](cloud-8805-full/README.md) identify an earlier source-checked complete
candidate in [artifact15081848172](https://github.com/haohongfei2001-png/nearpane/actions/runs/45742189742/artifacts/15081848172).
The independently rehashed inner ZIP is25,366,035 bytes, SHA256
`9c5c7619b97917a30b6a4a0de846c3bd0890c6b2178e60e1c65a7fe0359ee1f5`.
164 Rust/174 Swift pass, one skip; full workspace/resources/strict deep signature pass.
This VM's ordinary foreign engine passes, but its formal R4 helper stops before input on an
unconfirmed retained-panel identity. Product cleanup passes. This is a development candidate,
not a completed R4 product, Developer ID notarization or target-SIP qualification.

[3437abd5 full receipts](cloud-3437abd5-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15080378771](https://github.com/haohongfei2001-png/nearpane/actions/runs/45738564830/artifacts/15080378771).
Its independently rehashed ZIP is 25,337,823 bytes, SHA-256
`dfedb4a4377fa250bca3a46358b4e763625878602947fcf7e628066b24f49d0c`.
164 Rust and 174 Swift cases passed, one skip; complete workspace and strict/deep signature passed.
The normal engine passes. Real R4 input reaches Finder confirmation, fresh bindings and ready worker,
but initial physical witness rejects stale system ownership before NP_LAUNCH. Cleanup passes with
zero worker ownership. This is a development candidate, not a product or target qualification.

[dd665ed2 full receipts](cloud-dd665ed2-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15079243584](https://github.com/haohongfei2001-png/nearpane/actions/runs/45736296714/artifacts/15079243584).
Its independently rehashed ZIP is 25,324,809 bytes, SHA-256
`2a492dd74ef3149aea970ba628c454b24980036b4788ea7bc44be7297955038f`.
162 Rust and 172 Swift cases passed, with one explicit skip; both freshness regressions actually ran.
Complete workspace and strict/deep bundle verification passed. This VM's entire engine sequence
passed, but real R4 input failed admission on a genuinely old Dock observation. Cleanup passed;
this remains a development candidate without product qualification.

[2f3eddda full receipts](cloud-2f3eddda-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15077963583](https://github.com/haohongfei2001-png/nearpane/actions/runs/45734124458/artifacts/15077963583).
Its independently rehashed ZIP is 25,323,844 bytes, SHA-256
`d0c00ccb9da79502c0c44e0037a969bd6b094e8886228b6d612a920cd838af9c`.
162 Rust and 170 Swift cases passed, with one explicit skip. Complete workspace and strict/deep
bundle verification passed. The full VM's entire engine sequence passed, but its R4 path stopped
before input at a compound context check. Cleanup passed; product qualification remains false.

[3d79921c full receipts](cloud-3d79921c-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15077029046](https://github.com/haohongfei2001-png/nearpane/actions/runs/45731326197/artifacts/15077029046).
Its independently rehashed ZIP is 25,321,984 bytes, SHA-256
`a9c668757b9f3be3c23763bea03893c4ae072778f62ee8cf135f39c1009af239`.
161 Rust and 170 Swift cases passed, with one explicit skip. Complete workspace and strict/deep
bundle verification passed. This VM's entire engine sequence also passed; its R4 path stopped
before input at the repeated AX action-name query. Cleanup passed; product qualification remains false.

[9cec081f full receipts](cloud-9cec081f-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15076681435](https://github.com/haohongfei2001-png/nearpane/actions/runs/45728613871/artifacts/15076681435).
Its independently rehashed ZIP is 25,317,102 bytes, SHA-256
`cf2f87d7c5bb112947917dedf00ee96098ad965e254720b4cc4679b30752fec8`.
161 Rust and 169 Swift cases passed, with one explicit skip. Complete workspace and strict/deep
bundle verification passed. This VM's normal engine also passed all checks; its real R4 input still
failed at the first Finder desktop witness, with confirmed cleanup. It is not product qualification.

[b43d5a93 full receipts](cloud-b43d5a93-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15075900553](https://github.com/haohongfei2001-png/nearpane/actions/runs/45726209534/artifacts/15075900553).
Its independently rehashed ZIP is 25,296,704 bytes, SHA-256
`0b2736ed4b8f6164a4b606025314cd6bb531d0127c7ac38ea8fd17bca17a388d`.
160 Rust and 169 Swift cases passed, with one explicit skip; complete workspace build and strict/deep
bundle verification passed. Yellow and real R4 both remain failed with confirmed cleanup. Its full
release and faster foundation/debug runs are separate observations, not combined qualification.

[48c2ab44 full receipts](cloud-48c2ab44-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15074000114](https://github.com/haohongfei2001-png/nearpane/actions/runs/45722428165/artifacts/15074000114).
Its independently rehashed ZIP is 25,205,980 bytes, SHA-256
`25f8f2fa06e2ecb3134a4518db93a5a1e2d391897c617a493b2bd7a117c03947`.
159 Rust and 166 Swift cases passed, with one explicit skip; complete build and strict/deep bundle
verification passed. Yellow and R4 both remain failed with confirmed cleanup. This is a development
candidate, not a target qualification or a complete product acceptance.

[33d65484 full receipts](cloud-33d65484-full/README.md) identify an earlier source-checked complete
candidate in [artifact 15070133110](https://github.com/haohongfei2001-png/nearpane/actions/runs/45715629275/artifacts/15070133110).
Its independently rehashed ZIP is 25,105,091 bytes, SHA-256
`5a5fbeda6d9356c12486987a72a0031d5946c342f2c5a0b9e10774d3f83dd64f`.
155 Rust and 162 Swift cases passed, with one explicit skip, and strict bundle verification passed.
Runtime is separately incomplete: yellow failed, and R4 discovery stopped before any input.
Both reported cleanup results passed. This is a development candidate, not a target qualification.

[3bcb0640 full receipts](cloud-3bcb0640-full/README.md) identify the source-checked complete candidate in
[artifact 15069160488](https://github.com/haohongfei2001-png/nearpane/actions/runs/45710634990/artifacts/15069160488).
Its independently recorded ZIP SHA-256 is
`413b25f592c1d7c3840fedc1a119e5c95a9c796670d66f5e379accd6f28b6140`.
151 Rust and 156 Swift checks passed, with one explicit skip. The real R4 button received one AXPress;
subsequent physical state did not confirm a group switch. That is a failed product operation, not a
successful integration inferred from the input's zero error code.

[bbc08a09 full receipts](cloud-bbc08a09-full/README.md) identify the source-checked complete candidate in
[artifact 15066931486](https://github.com/haohongfei2001-png/nearpane/actions/runs/45706743845/artifacts/15066931486).
Its independently checked ZIP SHA-256 is
`6998bfeeb7a702c3aa5cd3b9d5eca80457aed4f2245bc9bc08dcc703316eb091`.
151 Rust and 156 Swift checks passed, with one explicit live-fixture skip. The complete app passed
strict bundle verification. This full VM's canary cleanup remained unconfirmed, so its R4 path was
not run; the successful three-cycle diagnostic is a separate VM and a separate behavioral result.

[5607d3b3 full receipts](cloud-5607d3b3-full/README.md) identify the source-checked complete candidate in
[artifact 15063654234](https://github.com/haohongfei2001-png/nearpane/actions/runs/45702787052/artifacts/15063654234).
Its independently checked ZIP SHA-256 is
`55bee0acc03160712f7f1035d21a16f794891282a151f006f13b289de7ad9949`.
The normal-engine result is an actual partial behavioral success followed by a failed repeated switch,
not an overall product pass. The runtime receipt preserves the cleanup classification failure and
the independently observed final home/geometry of all three windows; later source fixes do not
rewrite that historical result.

[5e458d1d full receipts](cloud-5e458d1d-full/README.md) identify the source-checked candidate in
[artifact 15062876476](https://github.com/haohongfei2001-png/nearpane/actions/runs/45697978438/artifacts/15062876476),
with independently checked ZIP SHA-256
`0fabd6c1ede4640e3fbc59edf61fa23c07b4029008884cd094a61fb86f483fa2`.
Its runtime blockers are retained in the same evidence folder; a later implementation fix does not
change the status of this recorded run.

[6558c2d5 complete receipts](cloud-6558c2d5-full/README.md) identify the later source-checked full
workspace candidate in [artifact 15061066778](https://github.com/haohongfei2001-png/nearpane/actions/runs/45693715803/artifacts/15061066778).
The independently checked ZIP SHA-256 is
`96d4d3a71a662b629a4080f5835abc360404cc4d3ad59d94e87fb8d256d44856`.
Its whole runtime remains incomplete: R4 directory readiness blocked before a card press, and the
older CI-only ordinary-desktop cleanup did not confirm deletion. Neither changes the verified build.

[3493f968 complete receipts](cloud-3493f968/README.md) identify the source-checked full workspace
candidate in [artifact 15057695932](https://github.com/haohongfei2001-png/nearpane/actions/runs/45686497133/artifacts/15057695932).
Its downloaded ZIP was independently hashed and matches
`3fb1bd799ba2928c061c756b73238dbfce0dfd07b137d1d8d39490a1fdf33d9f`.
The later `a73454a1` complete package built and passed its signature, but three expectations in two
new parent-path tests failed. That package is not promoted to a passing source checkpoint. Canonical
path comparisons corrected the directory URL representation error in subsequent source.

[Full receipts for 283831ef](cloud-283831ef/README.md) include the original candidate/source/engine/product
JSON and the archive checksum. [Actions artifact 15053163726](https://github.com/haohongfei2001-png/nearpane/actions/runs/45678251498/artifacts/15053163726)
contains the complete workspace application, not just a diagnostic program. Inner candidate ZIP SHA-256:
`c0c60dbb014b0d0b135f52605c2bb694ec3d60b0b8a1996876c8224b7d234e5f`.
It is a development signature, not a notarization receipt. Later source fixes supersede this checkpoint;
the final PR records the final fixed source and matching artifact separately.

The runtime investigation found two concrete integration errors. The read-only C shim's exact
`26A428` gate withheld AX IDs/bounds/reverse membership on `26A434`; positive read-only symbol and
shape checks now cover the current arm64 Darwin 26 ABI family without granting write qualification.
The physical witness also used managed-only membership mask 7, which can omit a classic hidden Space.
It now uses `NPReadWindowSpacesIncludingHidden` (mask 15) for both hidden and returned-home proofs;
the ordinary display catalogue retains managed-desktop semantics and separately excludes only twice
confirmed, offscreen non-managed members. The Rust backend already used mask 15. These fixes do not
convert earlier zero-write runs into success. Raw topology/console diagnostics upload before the full
build completes. A separate hosted diagnostic lane reuses the production platform atoms on fresh
foreign fixtures without inventing a persistent ordinary UUID; its result cannot qualify the engine
state machine or the R4 product. The full product lane retains the genuine native desktop identity.

## Unified execution

```sh
python3 -B scripts/acceptance/independent-stage/run.py /private/tmp/nearpane-independent-01 --scope all --iterations 3
```

The output path must be new. This builds source and the complete application, packages the independent
workspace, creates controlled fixture apps, exercises the isolated product copy, retains raw evidence and
cleans up its own children. [Entry and interpretation](../../../scripts/acceptance/independent-stage/README.md).
A failed source or packaging phase keeps its failure even when independent later diagnostics can run.

Actual third-party migration, full R4 operation, yellow minimize, native handback/resume, desktop reveal,
Host-crash cleanup, full-screen/Split View and physical desktop gestures require their own completed
receipts. `NOT_RUN`, unavailable permissions and a different macOS/SIP environment cannot qualify the target.
