# Cloud 814dfc: ten physical selections, then group-edit stack rejection

Exact head: `814dfc81ca9a92badca321d41152ad21aae995e7`  
Tree: `f22652c7fafa5374be22840505a260f2a992bda8`  
Parent: `8ce0cf24cffe4ad0d962b497f1aaf2849450eebb`  
Original push run: [46265394743](https://github.com/haohongfei2001-png/nearpane/actions/runs/46265394743).

**Qualification remains false.** This package preserves the original FAST block and FULL failure. The workflow was not rerun and no result was rewritten. Source tests, a signed candidate, diagnostic mechanisms, physical readback, Core settlement and final return are recorded separately.

## Original outcomes

| Boundary | Exact-run evidence |
|---|---|
| Source | Swift XML: 393 cases, 392 PASS, 0 failure, 0 error, 1 skip. Rust: 188 PASS. Other recorded source/native checks PASS. |
| Complete candidate | `sourceChecks=PASS`, `fullBuild=PASS`, `bundleSignature=PASS`, `qualificationGranted=false`. |
| FAST workspace preparation | `BLOCKED / systemObservationTimedOut`, `currentHasSystemUUID=false`; current numeric home1 has an empty UUID. The wrapper process exits0/PASS, which is not business status READY. |
| FAST independent controller | `BLOCKED / ordinaryCurrentDesktopCountNotOne`, 0 engine hide/restore request attempts. |
| FAST weaker platform diagnostic | `PLATFORM_FOREIGN_PASS / verifiedPlatformOnly` using numeric home1; `ordinaryUUIDRequiredByProduct=true`, engine state machine and R4 NOT_RUN. It records 4 diagnostic window-write requests, so the entire lane is not a no-window-write run. |
| FAST formal R4 | `BLOCKED / fixtureGroupsNotReady`; 0 issued inputs, 0 physical doubles, 0 explicit settled checkpoints. |
| FULL independent controller | `FOREIGN_ENGINE_PASS / verified`, cleanup true; 26 hide/restore request attempts, including rejected/unverified requests. |
| FULL formal R4 | `FAIL / incomplete`; 10 issued inputs, 10 physical double confirmations, 1 explicit settled checkpoint. `groupMergeSplit=FAIL`; yellow routing NOT_RUN. |
| Diagnostics lane | Controller `FOREIGN_ENGINE_PASS / verified`, cleanup true, 26 request attempts; formal R4 NOT_RUN. |
| Formal product return | FAST and FULL report cleanup true, shutdown released true, and two matching external return observations each. |

The original source result does not rewrite any earlier failed run. Controller request counts are not formal R4 inputs and do not guarantee that every attempted movement succeeded. Original data are in the lane runtime/product/controller receipts and `full-source-summary.json`, `full-swift.xml.gz`, and `full-candidate.json`.

## FAST: unavailable system identity before any formal input

`fast-ci-workspace-prepare-receipt.json` records numeric current1 with UUID `""`, `currentHasSystemUUID=false`, status BLOCKED and reason `systemObservationTimedOut`. It also retains the separate process exit0/PASS result. `fast-ci-workspace-state.json` preserves the original and latest native inventories and the bounded preparation's three system inputs; there are no direct window operations in that preparation.

The first formal native catalogue, Host line12, runs at uptime **435.065774875–435.099885583** and reports `nativeInventoryUnavailable`. Main fixture identities are already among the affected records. The product never obtains fixture groups, and its original final reason is `fixtureGroupsNotReady`. There is no formal Witness, product worker or new asynchronous physical-session execution. The earlier numeric-home platform-only pass cannot supply the missing product UUID authority.

The first numbered `NSLocalWindowSharingWindow` sample is later, at **437.903135292**. This does not explain the earlier catalogue failure. The records establish the unavailable identity boundary, without identifying a unique underlying runner or system cause. Exact anchors are in `fast-first-failure.json`.

## FULL: first rejection occurs after real operations

All ten singleton-cycle external AXPress inputs receive two matching physical observations. The `/9` selection reaches an explicit settled checkpoint at **827.325542708**. The following group edit is a separate operation, with no additional external R4 press counted as an eleventh input.

| Original Host anchor | Direct observation |
|---|---|
| 3579, 827.325685458 | Group-edit navigation is submitted after the settled checkpoint. |
| 3585 → 3643 | `prepareForGroupEdit` releases generation `D6A8FE77…`; system return completes at827.508053875. |
| 3658 / 3690 | Group choice enters and the second worker starts at827.629981208, PID31863, generation `48AD3086…`. |
| 3793 → 3796 | Normal HIDE operation3 returns status0/owned1. Worker2 line345 independently confirms fixture window55 moved to hidden space46, with two positive full views. |
| 3815/3827 → 3866/3881 → 3922/3937 | Successful Witness samples observe focus53 → 56 → 53. These observations do not identify the exact AX focusing branch or prove an AXRaise invocation. |
| **3954, 829.047780917** | **First `stageSelectionVerificationRejected`, reason `stack`: expected `[53,56]`, actual `[56,53]`. Actual and preferred focus are53. Foreign-focus and window-state checks were evaluated before stack; confirmation1, observed sequence12 after lastSequence11.** |
| 4202 → 4205 | Later SHOW operation5 returns status0/owned0. Worker2 line482 confirms window55 returned to home12, with two positive full views. |
| 4272 → 4274 | The failure surfaces as activation `incomplete`, then navigation failure at830.235876375. |

`full-first-failure.json` preserves the complete original rejection and selected ordered Host/native records. The confirmed normal HIDE before verification rules out an observation-only activation early return. The later complete reads and restoreShow/SHOW sequence are consistent with the existing Core compensation path; that source interpretation is labeled separately from the raw records.

The first ten input selections use worker PID31459 (`25caf073…`). The edit releases that generation and starts PID31863 (`f2369253…`); the package does not claim one worker across the edit. Both original workers terminate with `owned=0`, `engineDestroyed=true` and `pendingDrained=true`. The final visibility journal contains `owned:[]`, while the final group directory retains the edited grouping. The terminal journal is not a historical snapshot of intermediate WAL entries.

Final shutdown reports released true. Two external observations of windows53/55/56 confirm home12, expected visibility and preserved frames. These positive return facts do not convert the failed group edit into a successful settled selection. Yellow routing and the later minimize/owned-return scenario from78bf were not reached.

## Ten measured switch latencies

The original measurement is **external AXPress to two matching physical readbacks**, not time to Core settlement. Values below are milliseconds from this single runner and run. The last column gives exact lines in `full-product.stderr.log.gz`; `full-input-latencies.json` also preserves original product-event JSON pointers, records, external press receipt mapping and unrounded times.

| Step | Window | Press → activity | Activity → dequeue | Dequeue → double log | Original receipt total | Activity / dequeue lines |
|---:|---:|---:|---:|---:|---:|---|
| 0 | 53 | 21.392 | 0.387 | 1431.888 | 1453.665 | 56 / 57 |
| 1 | 55 | 84.234 | 3.757 | 1341.108 | 1429.097 | 492 / 496 |
| 2 | 56 | 0.431 | 230.140 | 1810.128 | 2040.696 | 789 / 846 |
| 3 | 53 | 0.451 | 218.623 | 1344.254 | 1563.327 | 1126 / 1183 |
| 4 | 55 | 0.404 | 247.017 | 1160.360 | 1407.778 | 1476 / 1533 |
| 5 | 56 | 0.720 | 263.733 | 1303.953 | 1568.405 | 1816 / 1865 |
| 6 | 53 | 0.417 | 227.759 | 1334.633 | 1562.808 | 2156 / 2213 |
| 7 | 55 | 0.381 | 243.993 | 1164.527 | 1408.899 | 2509 / 2566 |
| 8 | 56 | 0.408 | 216.805 | 1272.846 | 1490.056 | 2858 / 2912 |
| 9 | 53 | 0.410 | 231.171 | 1326.541 | 1558.120 | 3206 / 3260 |

The original receipt labels its p50 as **1490.056458 ms**, p95/max as **2040.696083 ms**, samples10. These are the receipt's labels; no alternate percentile convention is substituted. Logger endpoints differ slightly from the receipt's measurement endpoints, so displayed segment sums can differ by microseconds. Only `/9` has an explicit settled checkpoint, at **1975.329208 ms** after its press. Eight `navigation-job-superseded` records are retained; physical confirmation is not counted as settlement of those jobs.

The slowest switch is `/2`. Its HIDE request is Host1057–1066, duration **643.243708 ms**. Worker1 line946 records the window55 native read at526.200ms, including `description`525.791ms and on-screen IDs0.390ms. The enclosing full view534.749ms (line952) and move confirmation623.862ms (line953) are nested, not additive. External double confirmation814.301765792 precedes that HIDE request's return814.308261458. No cancellation, completion, or latency claim substitutes one of these boundaries for another.

The 192 successful Witness reads include the asynchronous ordinary-session phase with queue/actor-resume time. Phase names and complete timing records remain in the original stderr. This package does not interpret wall times as CPU time, claim a unique scheduler cause, or make a controlled speed comparison against another runner/run. Main-thread sampling receipts remain disabled.

## Auxiliary-window evidence and limits

The new fixture-owned AppKit diagnostic positively identifies six numbered auxiliary identities in FAST and seven in FULL as `NSLocalWindowSharingWindow`: visible true, key false, miniaturized false, level0, styleMask32768, size66×20 in **AppKit-screen coordinates**.

| Lane / fixture | PID / birth | Positive window numbers |
|---|---|---|
| FAST A | 10690 / 1795957692740777 | 62,63,70,72 |
| FAST B | 10706 / 1795957694124290 | 64,74 |
| FULL A | 30029 / 1795957902424403 | 83,89,94,99,107,111 |
| FULL B | 30031 / 1795957903056780 | 113 |

`fixture-auxiliary-observations.json` carries exact original first/last positive record anchors, and all three lanes' complete fixture stderr streams are preserved. Diagnostics only reports unnumbered hidden auxiliary objects; it provides no numbered sharing-window sample. Later AppKit omission is not evidence of CG departure.

No exact same-run independent CG identity row for these numbered windows is present in the inspected successful host/controller traces. This package therefore does not assign these classes to the earlier8ce candidate85/79/83 or establish an old-to-new window mapping. Geometry alone does not classify a surface.

FULL's `explicitNonordinaryCount` totals134 across opening/closing calls; `roleReadCount` totals6 across those calls. These are repeated-read metrics, not134 unique windows and not a cross-proof of the AppKit IDs above. There is no new role-list/roster rejection record in this run.

## Original files and verification

`manifest.json` maps every preserved original byte stream to its exact member path and artifact ID in one of the four verified ZIPs. It records raw SHA-256/length and, for lossless gzip, compressed SHA-256/length. Gzip timestamps are deterministic. `official-workflow-metadata.json` preserves official head/run/digest metadata; `artifact-verification.json` records all four archive digest, size and CRC checks.

The package includes original source XML/logs/results, the signed-candidate receipt, workspace preparation and final state, controller/platform/product results, complete Host and worker traces, original external press requests/results, available terminal WAL/group/lifecycle journals, auxiliary fixture logs, and early FULL context. Absent original journals are explicitly listed rather than fabricated. Large application payloads and redundant ZIP copies are not duplicated here.

Independent validation checks every original stream against the verified ZIP, validates JSON/XML, and resolves the derived line/JSON-pointer anchors back to the preserved raw files. The manifest intentionally does not hash itself; its final SHA-256 is reported separately at freeze. Qualification remains false.
