# Cloud 78bf65d: C/D scheduling evidence and unresolved terminal failures

Exact head: `78bf65d7a958cbcde63122bc2111c18464eb0262`

Tree: `da3abb7fbc31ed8eaf4abf631e5cb82a0187f5fa`

Parent C commit: `7980d4b6e86004382631f553416559b7f6478a90`

Original push run: [46256406288](https://github.com/haohongfei2001-png/nearpane/actions/runs/46256406288).

**Qualification remains false.** This package preserves the original source failure, FAST failure, FULL unknown cleanup outcome and retained FULL WAL. The run was not retried. The observations do not establish a controlled speed improvement over earlier runners or release readiness.

## Original outcomes

| Boundary | Original result |
|---|---|
| Source | Rust 188 PASS. Swift XML: 386 cases, 384 without failure/error/skip, 1 failure, 1 skip. Original Swift log reports 61 suites. |
| Complete candidate | `sourceChecks=FAIL`, `fullBuild=PASS`, `bundleSignature=PASS`. |
| Independent controller, all three lanes | `FOREIGN_ENGINE_PASS`, verified, cleanup true. Each reports 26 hide/restore request attempts; these are not 26 guaranteed movements or formal R4 inputs. |
| Formal FAST | FAIL / `R4SwitchReadbackFailed`; 1 issued input, 0 double confirmations. Original cleanup true, shutdown released true, two external return confirmations. |
| Formal FULL | 15 issued inputs, 15 physical double confirmations, `groupMergeSplit=PASS`. Two explicitly requested `R4SelectionSettled` checkpoints. Subsequently `yellowButtonRouting=FAIL`, an unissued external button attempt, and cleanup false. Original final status UNKNOWN / `productionRestoreIncomplete`. |
| Diagnostics lane | Formal R4 NOT_RUN; the independent controller pass does not establish product R4 success. |

The only source-test failure is `StageHostObservationSchedulingTests.aSlowWindowNumberHintDoesNotBlockTheInputActor`, at line 28 of that test. The original log records `finished && !mainThread == true` but `responsive == false`: the background fingerprint test did not receive its MainActor signal within the existing two-second wait. This is not evidence that the fingerprint ran on the main thread, and this artifact contains no thread dump establishing a unique cause. The new cold-opening and D scheduling/publication suites passed in the same original run. Neither observation changes the overall source FAIL. Full original Swift log, stderr and XML are included.

## Scheduling changes actually exercised

| Mechanism | FAST | FULL |
|---|---|---|
| C: cold preparation | One staged revision 5, followed by a complete revision 6 and successful existing-group binding. | No cold staging hit. |
| D: initial completion still blocks new observers | One original `observerAdmissionBlocked=true` event. | Fifteen such events. |
| D: foreground display publication | Seven publications: six complete, one incomplete. | 457 publications, all complete. |
| New observer producer inside protected selection jobs | Zero in the one observed R4 job. | Zero in the fifteen observed R4 jobs. |
| A: settled-owner idle observation | No hit. | One original staged 335 → confirmed 336 pair; the next `leaveCombinedGroup` input completes both physical reads with the same worker. |
| B: coordinated HIDE/SHOW opening | No staging/retry hit. | No staging/retry hit. |

These counts describe this run only. Two group-edit jobs are not D-opted-in selection jobs and legitimately contain observer producers. At the final FULL failure, three observer producers start while the user-activity completion hold remains outstanding; each starts **after** `navigation-job-failed` and explicitly reports `dispatching=false`. The activity hold covers release, so using its delayed end as the navigation lifetime would falsely report a D leak. The derived scheduling records preserve both boundaries.

The FULL A pair is directly anchored at host lines 3760/3768. The first read is incomplete with an additional, unclassified window 111; the second whole read is complete. Its `role=notRequested` and 66×20 geometry do not identify that window as nonordinary. A preserves the existing owner before the next actual input; this is not a cold-opening or coordinated-write retry.

## FAST first failure: initial FOCUS preflight, after successful C recovery

The original press starts at uptime 710.482694667. C stages revision 5, performs one new complete read 6, and completes preparation at 712.083756417. Initial observation completes at 712.1052995 with the D gate still blocking new observers. The staged native read itself takes 957.002 ms; preparation takes 1444.431 ms. Those are nested timings and must not be added.

The first new refusal is host line 270 at 715.133721125: Witness `closing-roster`, last completed sequence 2. Actual management revision 12 has `catalogComplete=false`; both ordinary and restore permission checks reject that exact revision. The metadata-owner closing read takes 77.062 ms and records accepted-window counts 22 → 19, `ownersUnavailable=0`, and only `windowRosterChanged`. It does not identify which rows disappeared.

Exact-source order plus the original trace locates this as the **first FOCUS preflight's third Witness read**, not the initial or post-launch read and not final `verifySelection`:

1. Core initial read completes sequence 1; owner/active scope are recorded before the successful launch canary.
2. The post-launch read completes sequence 2. Three visible fixture windows each receive two read-only `NP_READBACK` receipts.
3. Core creates the transaction, then begins the first FOCUS preflight because the last focus is nil. Its HEALTH succeeds; opening revision 11 completes; closing 12 fails.
4. The failure precedes appending the first focus action and dispatching it. Source order implies the pending transaction has no action entries at that point; it does not imply there is no authority, because owner/active scope already exist. This is explicitly a source inference, not a historical WAL snapshot.

No fixture HIDE/SHOW request is recorded in this prefix. The launch canary does perform native window actions, so the result must not be described as zero window writes. The original single worker closes with owned 0. Final FAST cleanup and its two external return reads pass.

## FULL real selections and worker continuity

The first ten singleton inputs share worker PID 52872 (`0add0cbb…`). The join job releases/reconfigures the owner; worker PID 54091 (`9c785f8f…`) then handles `leaveCombinedGroup`, `restoreCombinedGroup`, the exact member choice and `holdCombinedForSplit`. The split job releases/reconfigures again; worker PID 54822 (`425ea426…`) handles `returnAfterSplit`. These edit boundaries are distinct from replacing an executor during an ordinary rapid choice.

The native traces contain real HIDE/SHOW confirmations and focus-matching Host samples. The exact-member choice can change focus within the already visible group without another HIDE/SHOW. Ten original navigation records report the newer-choice reason. The original receipt's fifteen press-to-double-read samples have p50 2687.237 ms and p95/max 5208.531 ms; these remain the receipt's labels and do not establish cross-run improvement.

| Evidence level | What this run records |
|---|---|
| External button issuance | Fifteen accepted external AXPress receipts; one later unissued attempt. |
| Native command result | No product worker request with nonzero terminal status. Native move records include canaries and cleanup; they are not all user selections. |
| Physical confirmation | Fifteen original `R4SwitchConfirmed` events, each with two matching external reads. |
| Explicit settled checkpoint | Two original `R4SelectionSettled` events: `singletonCycle/9` and `holdCombinedForSplit`. This does not count every other transaction as either settled or unsettled. |
| Final product return | Failed: Host `released=false`, external `confirmed=false` with zero successful observation pairs, and a retained recovery WAL. |

## FULL first refusal and the unresolved return

The fifteenth selection reaches physical double confirmation at 1625.677177042. Its HIDE finishes the Host's two post-read confirmations at sequences 25/26, uptimes 1625.78075825 and 1625.866531333. The next read is the **first final-verification Witness**. Opening revision 539 completes. Closing revision 540 starts at 1625.925945333; the native reader returns after 405.474 ms, followed by 247.602 ms in group projection.

At 1626.536179042 the metadata scope ends before that producer completes. The producer then exits at `group-projection-validation`, `completed=false`; its caller records `fresh-read-unavailable`, `epochMatches=true`, `cancelled=false`. Witness rejects `closing-roster` at 1626.58115075, still sequence 26. The adjacent Dock observations are ordinary. This trace does not name the callback that ended the scope, and the caller's cancellation flag is not a proof about the producer task's cancellation state.

An exact-head source review narrows this to an external Session revocation path: ending this scope cancels its pending producer, and `currentDirectory` then rejects at its cancellation guard. The approximately 655 ms producer interval does not reach the existing 3-second/12-second freshness and availability age guards. Metadata scopes have no automatic timeout or expiry timer. Normal caller cleanup, the earlier drained observer, group projection and application activation do not explain this ordering; worker closure has not started. This is a source-based elimination, not a recorded reason for the top-level Host callback. The source anchors and the remaining uncertainty are recorded separately in `full-first-failure.json`.

Acceptance source line 640 requests `returnAfterSplit` without `requireSettlement`; line 645 then issues the fixture's real minimize command. Original `yellowButtonRouting=FAIL`, together with the source branch order, supports command acknowledgement followed by a failed retirement check. There is no exact minimize timestamp or retained command history in this artifact. The later unissued attempt is the `beforeDesktopReveal` selection by source order: its complete external AX tree has zero matching buttons and contains current-window buttons 57/58, but none for target 55. This is not a sixteenth successful input. The temporal overlap alone does not establish the unique cause of scope termination.

The raw final FULL WAL directly retains owner/active scope, owned windows 57/58, and pending intent `AFF918C1…` with SHOW 55, FOCUS 55 and HIDE 58 after-images; `verifiedDirectoryCommit=false`. Later `RELEASE_SPACES` returns status 0/owned 0, and all three worker processes close. Those narrower native receipts do not override the original failed Host return or close its persistent recovery journal.

The original `lastShutdownReturnReadback` records an actual failed return read at 1641.746290583: window 55 / PID 51751 has `physicalWindowUnavailableOrChanged` and `verified=false`. The empty successful-observation array does not mean that no return reads were attempted. This receipt does not identify the window's minimize state or distinguish an unavailable physical read from changed identity.

## Files and verification

`manifest.json` records exact GitHub artifact IDs/digests, original artifact paths, raw SHA-256 and byte lengths, and compressed SHA-256/lengths. Original source/candidate/runtime/product/press/worker/WAL bytes are preserved; gzip members use deterministic timestamps. Structured first-failure files separate original trace anchors from source inference. The full host stderr and worker traces remain available for independent reconstruction.

All eight product main-thread sampling receipts are NOT_RUN / `diagnosticsDisabled`. The paired Dock records show FAST 28 and FULL 214 consumed ordinary polls with no recorded expiry; each lane has one final created poll without a matching completion in its trace. This is bounded coverage of the current run, not a permanent responsiveness claim. Independent controller cleanup, worker teardown, CI workspace cleanup and product return are kept separate.
