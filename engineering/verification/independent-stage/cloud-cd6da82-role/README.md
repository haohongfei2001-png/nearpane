# cd6da82 — positive nonordinary coverage, two distinct remaining failures

Exact source: `cd6da821c9adb91b38a131f7ec3e7d5f23d8f74f`, PR #16, branch
`pro/independent-stage-engine-20261126`.
[Actions run 46242450018](https://github.com/haohongfei2001-png/nearpane/actions/runs/46242450018).
**Qualification remains false.** This run does not qualify release, overall R4
interaction, or performance. The preserved receipts keep their original verdicts.

## Observed outcome

| Layer / lane | Original outcome | Scope of the evidence |
| --- | --- | --- |
| FULL source | PASS | Rust 188 passed; Swift 322 passed, 1 skipped; binding, departure, file identity, worker protocol and native read-only checks pass |
| FULL complete candidate | PASS | Original candidate receipt records source checks, full build and bundle signature PASS |
| FAST independent controller | PASS | Foreign-window engine diagnostic; separate from the R4 product input |
| FULL independent controller | PASS | Foreign-window engine diagnostic; separate from the R4 product input |
| FAST R4 | FAIL, `R4SwitchReadbackFailed` | One real AXPress, zero double physical confirmations; rejected before the production Witness/worker |
| FULL R4 | FAIL, `R4SwitchReadbackFailed` | Three real AXPress inputs, two double physical confirmations; third input reaches native SHOW, then times out |
| Diagnostics lane | FAIL, `initialYellowButtonFailed` | Independent controller's first minimized-window binding fails; `R4ProductPath=NOT_RUN` |

An external AXPress is a real action on the formal R4 accessibility button. These
receipts explicitly do not claim a physical pointer gesture or a direct engine
invocation. FAST's one issued product input is therefore distinct from the
diagnostics lane's R4 `NOT_RUN`.

## FAST: direct selection read and published management read diverge

Line numbers refer to the decompressed `fast-product.stderr.log.gz`.

| Line / uptime | Direct trace |
| --- | --- |
| Input, 327.428677250 | AXPress targets FixtureA window 54; action returns AX error 0 |
| 109 | Observer read revision 4 has an incomplete catalog: `windowRosterChanged` and `windowIdentityOrBounds:pid=7012,window=80` |
| 111, 328.279460500 publication | Revision 4 is published with `catalogComplete=false` |
| 120 | Direct revision 5 read completes; native interval 328.511402750–328.861551958 |
| 121–122 | The selection receives revision 5; preparation completes, including a 1285.032 ms first-directory await |
| 154, 328.945715750 | Selection rejects at `current-intent`, with `environmentRejection.reason=management/native-catalog` |
| 164, 330.295307792 publication | Next observer publication is revision 6, complete; no revision 5 publication occurs before the rejection |

The revision 4 extra window has a 66 × 20 CG frame, but its role is
`source=notRequested`. Size does not prove that it is a known nonordinary surface.
The current predicate is not exercised in this lane: no production roster metric
and no production worker trace are present.

**Source interpretation, kept separate from recorded fields:** the rejection's
outer `snapshotRevision=5` is the selection snapshot captured by
`StageWindowEngineHost`'s rejection wrapper. It is not a trace of the snapshot
actually checked by `CandidateWorkRect`. At this commit, the management callback
reads `currentDesktop.snapshot`; direct `readAfterAction` returns a sample without
publishing that property, and the observer publishes it separately. The latest
published sample before the rejection is revision 4. The raw publication sequence
and callback implementation support the management check still reading published
revision 4. This receipt does not contain an independently logged actual
management revision. The `native-catalog` guard is after the freshness and Stage
Manager guards, so it must not be relabeled a freshness expiry.

Relevant exact source is `CandidateWorkRect.swift`'s `permitsStageEngine`, the
`independentStageSnapshot` callback in `EmbeddedModules.swift` /
`IndependentStageAcceptance.swift`, and `CurrentDesktopWindows.swift`'s observer
publication and `readAfterAction`. The proposed foreground observation handoff is
a separate change from the native SHOW failure below.

At FAST's last switch readback all three original windows remain visible on home
12. The per-app focused window is 54, but global foreground PID 372 differs from
expected FixtureA PID 7012. This is not a successful complete switch. There is no
claim of zero writes across the entire lane: its independent controller had
already performed its separate engine checks.

## FULL: the nonordinary exclusion runs, and the third input reaches SHOW

The complete host trace contains 88 opening/closing roster metric records. Sixty
have a positive `explicitNonordinaryCount`; their counts sum to 108, with at most
three exclusions in one roster call. These are **counts across repeated calls,
not 108 unique windows**. Nine role reads still occur. The trace contains no
role-read rejection. This demonstrates the new branch executing in this run;
it does not establish that all possible unknown extras are handled or that an
older failure from another run is retrospectively classified.

| Input | Actual physical chain | Result |
| --- | --- | --- |
| `singletonCycle/0`, window 54, 1107.305178042 | Complete focus witness becomes FixtureA PID 37979 / window 54 at 1108.357654875. HIDE requests for windows 56 and 57 return PASS; physical observations place them in Spaces 33 and 34, with 54 visible on home 12. | Double confirmation at 1108.815805333; original latency **1510.625583 ms**. Group choice later exits `completed=true` at 1109.123998042. |
| `singletonCycle/1`, window 56, 1112.020427292 | A new worker session activates the second selection after the earlier worker is released. Complete focus witness becomes PID 37979 / window 56 at 1113.274475250. HIDE requests for 54 and 57 return PASS; external reads show Spaces 37 and 38, with 56 visible on home 12. | Double confirmation at 1114.116715083; original latency **2096.286417 ms**. Third input supersedes the remaining selection verification, so this is not a claim that the second transaction reached its final settled state. |
| `singletonCycle/2`, window 57, 1114.461526500 | Current-card appearance/lifetime are absent, but the existing owned-member fallback queues and enters. SHOW attempts to restore 57 from Space 38 to home 12. | Native movement is sent and both complete views are positive, but the second returns past the original confirmation deadline. SHOW returns TIMEOUT; no third double confirmation. |

These focus observations establish changes in the complete physical witness;
they do not supply the exact unlogged AX focus setter timestamp. The third
selection fails before its later focus-write stage. Its final external readback
still has window 57 hidden in Space 41, window 56 visible on home 12, and
foreground PID 37979 rather than expected FixtureB PID 37982. The per-app AX
focused element being 57 does not establish global foreground focus.

The original percentile receipt labels `p50=1510.625583`,
`p95=max=2096.286417`, `samples=2`. Those labels are retained as written, not
replaced with an arithmetic median. The runners, loads and native conditions
are not controlled against earlier runs; no overall speedup is claimed.

### Third input: normal handoff, then a native full-view deadline failure

Line numbers refer to decompressed `full-product.stderr.log.gz`:

- 923: owned member 57 queues at 1114.462523042.
- 974–977: previous selection 56 rejects its superseded current intent, records
  `navigation-job-superseded`, and the new job dequeues at 1114.717046125.
- 981: owned-member selection enters at 1114.775749583.
- 1099 / 1108: SHOW (`operation=4`) starts at 1115.359116333 and returns a terminal
  receipt at 1116.111006792, duration 751.777583 ms, `cancelled=false`,
  `status=4`, `detail=214`, `flags=128`, `owned=2`. Its maximum host poll queue
  delay is 0.056333 ms.
- 1110–1111: owned selection exits false; navigation reports incomplete group
  verification.
- 1113–1119: release returns PASS with `owned=0`.

The original worker is
`spaces-worker-7e0351f3-3111-443f-8b02-3461eb7b0f6c.jsonl`, preserved as
`full-worker-2.jsonl.gz`. Its lines 472–482 give the narrower failure:

| Native observation | Measured wall duration |
| --- | ---: |
| Movement acknowledgement | 27.738 ms, within its 120 ms budget |
| First complete positive view | 4.588 ms |
| Second complete positive view | 626.722 ms |
| Second view's first `see` | 624.239 ms |
| That `see`'s `cg-window` stage | 612.859 ms |
| That `see`'s AX binding stage | 11.376 ms |
| Whole movement confirmation | 727.428 ms, beyond the 650 ms budget |

`spacesMoveConfirmation` records `fullViewAttempts=2`, `positiveFullViews=2`,
`completed=false`, `finalStage=full-confirmation`. `spaces/mod.rs` starts this
clock after `move_window` returns and checks the same deadline again after the
second complete view. Consequently, the late positive second view is not a
timely successful SHOW. This is native read wall time, not a 751 ms host poll
queue delay. The trace does not distinguish time executing a native function
from scheduling delay within its measured interval.

The `cg-window` stage contains an exact-one-window CG description, paired kernel
process-birth checks, and an on-screen window-ID list. The retained trace does
not separate those subcalls, so it cannot prove which one consumed 612.859 ms.
The implementation already avoids requesting other windows' descriptions.
No deadline or read guard is relaxed by this evidence package.

ABI/source interpretation: status 4 is `TIMEOUT`, detail 214 is `Why::Uncertain`,
and flag 128 is `OWNED`. It is not a verified-visible flag. A failed SHOW still
retains its lease for recovery. Entering the acknowledgement/full-confirmation
path proves that the native move was sent; the result does not prove timely
verified completion. The later automatic activation of another session does not
substitute for success of the third user input.

## Diagnostics lane: independent minimized-window binding failure

This lane never runs R4. The original engine log's line 34 reports
`initial-yellow-button-retire`, operation 14 (`NP_HIDE_MINIMIZED`),
status 2 / detail 209, flags 0, owned 0, native Space 0; request duration
193.417500 ms. The first concrete failure is in native stderr lines 257–259:
window 54 / PID 11765, AX `window-count` error -25204, binding duration
159.891 ms (window-list portion 159.881 ms), followed by
`minimized-original-binding` fault.

The controller's `yellowCycle` has already commanded and confirmed fixture
minimization before it submits this operation. The native failure is before
`get_slot` and `move_window`, so this retire request creates no parking slot and
sends no move. It is not correct to call the entire test write-free. The
`windowWrites=1` receipt is an attempted engine request count, explicitly
including rejected or unverified requests. This controller does not execute the
production Witness roster predicate and does not diagnose that predicate.

## Dock, cleanup and remaining boundaries

FAST has 33 created/completed/consumed Dock polls; FULL has 47. Neither lane
records an expiry. Request-to-native-read maximums are 25.413667 ms and
12.974292 ms respectively; native-read-end-to-consumption maximums are
417.835250 ms and 192.785500 ms. These are observed-run coverage, not a general
guarantee against future long main-thread callbacks or expiry.

All three original lane cleanup receipts are true. Product shutdown reports
`released=true` in both FAST and FULL, followed by two external observations
confirming all three windows visible at their original home and frame. FULL's
three workers each close with `engineDestroyed=true`, `pendingDrained=true`,
`owned=0`. Diagnostics records successful release/destroy and two final matching
home/inventory observations. The final ledgers are preserved, but an empty final
ledger is not used to reconstruct a historical sealed or frozen state.

No launch-panel timeout occurs in FULL's three production worker launches;
panel-init durations are 12.500, 56.331 and 18.289 ms. This run does not prove an
earlier cold allocation tail has been fixed. The broader group merge/split,
member lifecycle, system gesture and release qualifications remain unearned.

## Provenance

`manifest.json` verifies every retained original byte stream against its source
artifact path and SHA-256, including deterministic gzip wrappers. Each downloaded
ZIP was also checked against GitHub's artifact digest. Original source summary,
Swift XML, candidate receipt, runtime/product receipts, full host stderr,
original worker traces, input receipts and final ledgers are retained. The
diagnostics raw logs and receipt are included separately. Derived first-failure,
input-chain and Dock-pair files identify their original line anchors; the input
analyzer's worker counts describe a job interval and are not independent causal
attribution. No production source or earlier evidence directory is changed here.
