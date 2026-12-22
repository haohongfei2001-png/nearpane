# Creator publication and original-command health recovery

Base: `03ee92999d78d6f5c5d0235be74055ba71801c5c`. The isolated Mac contains exactly
the four product/test source changes named in `manifest.json`. The independent
minimization work is excluded from this candidate. All **33 source pins** match
before and after: **28 targeted passes; 452 related cases, 451 pass and one skip**.
The exact Rust feature set `corner,spaces,isolated-fixtures` passes **198 tests**,
including seven new explicit-health tests. Original logs/XML/receipts are kept
with raw and stored SHA-256 values. These do not grant native product acceptance.

## Foreground display publication

The producer still commits management evidence and revokes invalid evidence in
its original completion block. Only the original creator may publish the display
after resuming, with fresh epoch/revision/producer/job/metadata/cancellation and
freshness checks. Joining callers cannot acquire that right. Superseding reads
and nil invalidation cannot be overwritten by a late creator. The new diagnostic
separates producer completion, creator resumption and the publication interval.
No native query, proof or timeout is removed. A real Release ABBA is required
before claiming any end-to-end benefit.

The initial test wrongly counted `invalidate()`'s required synchronous nil
callback as a late creator callback. Its corrected barrier checks the exact
new-epoch callback before the old creator resumes, then requires zero additional
callbacks and no revived old state. The product implementation did not change
to satisfy that test.

## Explicit native health command

An original HEALTH command now handles the same absent AX transport result as
the existing passive health tick. Only `AXCannotComplete` may retry. It re-runs
the entire original lease and hidden-Space inventory proof, requiring two new
matching complete results. It retains the original AX receivers, process birth,
membership, slot ownership, geometry, caller authority and cancellation. Healthy
commands retain one complete pass. No retry moves or deminiaturizes a window.

The recovery interval starts at the original command entry, including connection
and preparation time, and never restarts on another failure. The one-second cap
controls recovery admission and successful proof acceptance; an already-started
native call cannot be preempted. The overrun test explicitly rejects a result at
1008 ms. Original caller deadline/cancellation still wins. Positive minimization,
identity/geometry/membership changes, foreign occupants and persistent errors
retain the original sticky restore-only state and original leases. A later
healthy query cannot revive it; actual authorized restoration is still required.

## Remaining product work

The latest original native evidence is [03ee9299](../cloud-03ee9299/README.md):
FAST9/9 and FULL15/15 plus group edits pass, and the catalogue retry succeeds in
FULL, but yellow/final return still fail at two precisely recorded boundaries.
Those repairs are separate pending source. Formal qualification remains FAIL;
main integration, Guardian and release readiness are not claimed here.
