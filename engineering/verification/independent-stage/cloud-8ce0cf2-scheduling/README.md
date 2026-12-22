# Cloud 8ce0cf2: cold preparation and initial Witness failures

Exact head: `8ce0cf24cffe4ad0d962b497f1aaf2849450eebb`

Tree: `fda06ebe25c47356c19cd627de559acb26ac3401`

Parent E commit: `dbab5e7116f9a6a0e966fd0f86f3dc5420664f49`

Original push run: [46261008234](https://github.com/haohongfei2001-png/nearpane/actions/runs/46261008234).

**Qualification remains false.** Both original formal R4 lanes failed. No workflow was rerun, no original failure was rewritten, and this evidence does not establish release readiness or a controlled speed improvement. The new lifecycle diagnostics distinguish the first rejection from later cleanup; they did not exercise the late minimize/owned-return failure observed in 78bf65d.

## Original outcomes

| Boundary | Original result |
|---|---|
| Source | Rust 188 PASS. Swift XML: 386 cases, 385 without failure/error/skip, 0 failure, 0 error, 1 skip. |
| Complete candidate | `sourceChecks=PASS`, `fullBuild=PASS`, `bundleSignature=PASS`, `qualificationGranted=false`. |
| Independent controller, all three lanes | `FOREIGN_ENGINE_PASS`, verified, cleanup true. Each reports 26 engine hide/restore request attempts, including rejected or unverified requests; these are not 26 guaranteed movements or formal R4 inputs. |
| Formal FAST | FAIL / `R4SwitchReadbackFailed`; 1 issued input, 0 physical double confirmations, 0 explicit settled checkpoints. |
| Formal FULL | FAIL / `R4SwitchReadbackFailed`; 1 issued input, 0 physical double confirmations, 0 explicit settled checkpoints. |
| Product cleanup, FAST and FULL | Both original receipts report cleanup true and shutdown released true. Each external return receipt contains two matching observations. |
| Diagnostics lane | Formal R4 NOT_RUN. Its controller pass does not establish product R4 success. |

The source PASS is the result of this exact cloud run. It does not rewrite the earlier 78bf65d source FAIL or establish the unique cause of that earlier responsiveness failure. All eight product main-thread sampling receipts remain NOT_RUN / `diagnosticsDisabled`.

## FAST: initial opening role read fails before backend preparation

The original external AXPress starts at uptime **587.020575958**, targeting fixture window 54. Cold preparation stages revision 4 and obtains one complete replacement revision 5. The original `group-selection-preparation-exit` at host line 85 reports completed true at **588.039645333**; the D gate remains active when initial observation completes.

The next directory, revision 6, is complete, but the initial Witness cannot classify an additional candidate:

| Original host anchor | Direct fact |
|---|---|
| Line 165 | Revision 6 directory completes in 3031.331 ms, including native read 1724.428 ms and group projection 1241.030 ms. |
| Line 173, 592.203571917 | `stageHostRoleReadRejected`, `candidate-count=0`, PID **13972**, window **85**. |
| Line 174, 592.204723625 | `witness-read-rejected`, `opening-roster`, sequence **0**, bindings **0**, claims **0**, duration 3611.227 ms. |
| Line 176 | `stageActivationBeforeBackendRejected`, step `initial-witness`. |
| Line 179, 592.230420292 | Navigation fails with the incomplete-window-group reason. |

The original row for window 85 has `identityConfidence=unknown`, `overviewOrdinaryRole=null`, and no AX standard window number. Its 66×20 geometry does not establish a nonordinary role or identify a tooltip. The earlier cold-staged row 79 and the later rejected row 85 are different observations; this package does not assert that they are the same surface.

The durations above are nested wall times: the directory is inside the Witness read, and native/group-projection phases are inside the directory. Do not add parents and children or interpret them as CPU time.

The product worker is created, but its raw trace contains only opened/closed lifecycle records. The only Host worker request is cleanup `RELEASE_SPACES` (operation 13). There is no product LAUNCH, canary, HIDE, SHOW or FOCUS request. Earlier independent-controller operations are a separate phase and are preserved separately.

The new lifecycle trace places the first Host takeover at **593.023651625**, source `StageWindowEngineHost.observeEnvironment(_:)`, line 251. This is later than the first role/Witness refusal and cannot be its antecedent. Timing alone does not prove that the role refusal caused the later environment withdrawal. Subsequent controller invalidation, Session freeze and handoff return are recorded with **requirements=0**; there is no `system-return-witness` invocation. The final original FAST visibility journal contains `owned: []`.

## FULL: the one cold replacement remains incomplete

FULL fails before any product Witness or worker is created. Both directories return a selected fixture identity, but neither supplies a complete catalogue:

| Original host anchor | Revision and catalogue | Unclassified extra row |
|---|---|---|
| Line 77 | Revision 4; accepted windows **19 → 20** | PID **38463**, window **79**; role `notRequested`. |
| Line 88 | Replacement revision 5; accepted windows **20 → 21** | PID **38463**, window **83**; role `notRequested`. |
| Line 91, 1073.378745167 | Preparation completed false, step `cold-opening-directory`; duration 2046.271 ms. | The original `rejectedBy` field is `none`; the incomplete returned directories are preserved. |
| Line 92 | Navigation fails with the incomplete-window-group reason. | No further cold retry is recorded. |

Both reads report `windowRosterChanged` plus the corresponding `windowIdentityOrBounds` issue. Their native intervals are 1042.172 ms and 722.969 ms, nested inside the original preparation. Both extra rows have 66×20 geometry, but their role remains unknown; size does not classify them.

The whole product trace contains **0 worker starts, 0 worker requests, 0 Witness completions and 0 Witness rejections**. There is no `navigation-initial-observation-complete` event. Cold staging was exercised, but the allowed replacement did not become complete. This is not successful preparation and does not cover the later first-Witness boundary seen in FAST.

The first FULL Host takeover is at **1079.557798542**, during termination, with `generation=null` and `terminationOwnsLane=true`. It does not explain the earlier preparation failure. The original artifact has **no `stage-visibility-v1.json`**. No empty WAL has been fabricated; the manifest records that absence. The original group-directory file is included.

## Bounded scheduling and recovery coverage

| Mechanism | FAST | FULL |
|---|---|---|
| C cold staging | One actual hit, revision 4 → complete 5. | One actual hit, revision 4 → still-incomplete 5. |
| D after initial completion | One `observerAdmissionBlocked=true` event; no new observer producer inside that protected job. | Not reached; no initial-completion event. |
| Foreground publication | Two, both complete. | One, incomplete. |
| A settled-owner idle retry | No hit. | No hit. |
| B coordinated visibility opening retry | No hit. | No hit. |
| Dock | 28 created, 27 completed/consumed ordinary, 0 expiry; one final unmatched creation. | 26 created/completed/consumed ordinary, 0 expiry. |
| Native product movement / explicit settlement | Neither observed. | Neither observed. |
| Minimize and owned system-return diagnostics | Not reached; cleanup requirements are zero. | Not reached; no worker or Witness. |

The counters describe this run only. Diagnostic prefixes at Host, controller and Session layers can describe the same operation, so they are not counted as additional inputs or writes. Accepted button issuance, native command acknowledgement, external physical double confirmation, an explicit settled checkpoint and final product return remain separate evidence levels.

Both cleanup receipts are positive, but this run does **not** reproduce or resolve the 78bf65d late failure after fifteen physical confirmations. In particular, it supplies no new `system-return-witness` rejection explaining that earlier window-55 return failure.

## Visual inspection boundary

The preserved [FAST failed-readback crop](fast-r4-readback-failed.png) and [FULL failed-readback crop](full-r4-readback-failed.png) show the R4 panel, its three fixture thumbnail cards, and the incomplete-window-group status text. They are panel crops, not full-desktop captures. They do not identify the CG surfaces 85, 79 or 83, prove those surfaces' roles, or establish actual window membership/visibility.

## Files and independent verification

`manifest.json` records the exact official artifact IDs, GitHub archive digests, head/run identity, source artifact paths, and raw/compressed SHA-256 and byte lengths. Original source summary/XML/logs, candidate, controller/runtime/product receipts, complete Host stderr, product worker trace, external press receipts, available journals and screenshots are preserved. Gzip is lossless with deterministic timestamps.

`fast-first-failure.json` and `full-first-failure.json` retain original line-numbered records and separate direct facts from source inference. The lifecycle files preserve diagnostic namespaces, and the scheduling/Dock files preserve their original anchors. The archive validator independently compares every original file with its member in the verified ZIP, parses JSON/XML, and checks derived anchors against the complete original traces. Synchronous diagnostic output may affect timing; no controlled performance comparison is claimed.
