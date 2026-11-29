# 69293cd — formal inputs stop before coordinated opening

Exact head `69293cd39f8c6713def4cfaca04d9b12256a0d54`, tree
`8d10be6faad78a003615c71f894a9aa45f3f0c35`, on the existing PR #16 branch.
[Actions run 46249142024](https://github.com/haohongfei2001-png/nearpane/actions/runs/46249142024).
**Qualification remains false. Neither product lane exercises the new
coordinated-opening staging/retry path (B).** The original failures are retained;
this archive is not a replacement run or a changed test result.

| Layer / lane | Original result | Actual coverage |
| --- | --- | --- |
| FULL source | PASS | Rust 188; Swift 345 passed, 1 skipped; original native/source checks PASS |
| Complete candidate | PASS | Source checks, full build and bundle signature PASS |
| Independent engine controllers, all three lanes | `FOREIGN_ENGINE_PASS` / `verified` | Each records 26 engine hide/restore request attempts and cleanup=true; these are separate from R4 input |
| FAST product | FAIL / `R4SwitchReadbackFailed` | One issued AXPress, zero double physical confirmations; cold management rejection before Witness or worker |
| FULL product | BLOCKED / `realExternalR4ButtonNotAccepted` | Zero issued inputs; external driver cannot confirm the retained AX panel identity |
| Diagnostics R4 | `NOT_RUN` | Engine success does not claim production-sidebar input |

## FAST: a cold preparation read rejects before Witness and B

The original AXPress targets `current-desktop-window:12571:49` at
536.176259083. In decompressed `fast-product.stderr.log.gz`:

| Line / uptime | Direct fact |
| --- | --- |
| 53–60 | Current card routes to group choice; navigation and a direct Dock confirmation are current/ordinary |
| 67, 536.487304708 | Direct directory revision 4 returns after a 290.457167 ms native interval, with catalogComplete=false |
| 69, 536.488998333 | `group-selection-preparation-exit` completes on `existing-group-binding` |
| 100, 536.566005708 | `group-choice-exit` completes=false at `current-intent`; actual management revision 4 is incomplete, reason `management/native-catalog` |
| 101 | The generic busy message follows that concrete rejection |

The revision 4 issues are `windowRosterChanged` and
`windowIdentityOrBounds:pid=12571,window=76`. The accepted CG window count changes
from 19 to 20. Window 76 appears only in the second census, with a 66 × 20 frame;
its role evidence is `notRequested`, and both membership facts are unavailable.
Its dimensions do not establish nonordinary status.

Source interpretation at this exact commit: `prepareGroupSelection` performs
its first ordinary `readAfterAction`, then the existing binding fast path returns
that result. `StageWindowEngineHost.groupChoice` checks management before creating
the Witness/session. Thus this is a separate cold preparation boundary. The
Witness initial-opening replacement read and the later coordinated-opening B
path are not reached. The generic busy text is not evidence of a separate
concurrent-operation root cause.

The entire product trace contains zero Witness outcomes and zero worker request
events; the original product profile contains no worker trace. No full native
HIDE/SHOW/focus chain is established by this input. This statement concerns the
product input: the separate independent engine controller did perform its own
native requests.

## FULL: the external driver found a button but issued no press

The retained request targets `current-desktop-window:53770:52` on Host PID 54683,
expected panel window 78. The original result is retained as
`full-external-press-1-result.json.gz` with its matching request.

The AX tree reports complete=true, matchingButtons=1. The selected control is
enabled, supports AXPress, belongs to the expected owner/window, and is inside
the CG-visible panel. The final pre-press identity guard nevertheless fails:

- At 1607.702847750, panel owner matches, but `canonicalNumberRead=-25204`,
  `canonicalNumber=null`, expectedNumber=78.
- `retainedAXPanelIdentity=false`, with
  `prePressContextFailure=retainedAXPanelIdentityUnconfirmed`.
- After one recorded rediscovery, `windowListRead=-25204`.
- At 1612.274927042, the result is BLOCKED,
  `reason=panelIdentityOrVisibilityUnconfirmed`, `issued=false`.

The outer `axError=-25200` is the blocked action receipt, not the return code of
an issued AXPress. `actualR4Inputs=0` is therefore preserved. No cold group
preparation, Witness, coordinated opening or product worker follows this attempt.

All four original Host main-thread sampling receipts say
`NOT_RUN / diagnosticsDisabled`, and are retained. AX -25204 alone does not
distinguish a driver defect, Host main-thread delay or another cause of unavailable
AX readback. This archive does not call the failure a pure harness defect or
claim the production main thread was responsive. For example, directory revision
4 separately records native=1188.359500 ms and native-end-to-return=988.282917 ms;
those elapsed intervals do not by themselves establish the cause of the AX
identity refusal.

## Coverage, Dock observations and cleanup

Both product traces record zero `witness-coordinated-directory-retry` and zero
coordinated staging events. A path not reached supplies no positive or negative
runtime test of B. There is no same-worker selection chain in this run to assess.

FAST records 23 created/completed/consumed Dock polls; FULL records 15 created
and 14 completed/consumed, with one unmatched creation at the trace boundary.
No expiry or UNKNOWN is observed in these samples, so the newly split Dock
failure reasons are not exercised. The final eligibility=false events have
ordinary Dock evidence and `stopped=true` during teardown; they are not an
earlier system takeover.

Original cleanup=true is retained in all three lanes. Both product shutdowns
report released=true and two external observations confirming the original
windows on their home desktop with preserved frames. No product worker trace
was generated in either lane. The independent engine controller success and its
26 request attempts per lane remain separate from these product outcomes.

No overall speed improvement, stability acceptance or release qualification is
claimed. No original test outcome is edited, and no CI rerun was used to replace
these failures.

## Retained bytes and interpretation

`manifest.json` gives the exact run, job/artifact IDs, archive digests, original
artifact paths and SHA-256 hashes of every retained original byte stream and
compressed file. It includes source summary/XML and native regression logs,
the complete candidate receipt, all three runtime/engine results and engine
logs, both product results and full stderr, both external press requests/results,
and all eight original disabled-sampling receipts. The empty worker maps record
the actual absence of product worker files, rather than an omitted selection.

Derived first-failure, input-chain, Dock-pair and coordinated-opening files keep
original line references. Direct trace facts are separated from the small source
interpretation above. The source proposal and future diagnostic decisions are
outside this evidence package.
