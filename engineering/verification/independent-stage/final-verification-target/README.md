# Final verification inside the last primitive's owned read scope

Base: `b7247b3dca880e2f04c7a18747a611d9cf01993a`. The Mac test receipt pins both
changed files before and after the run. Original `ci.xml` reports **422 cases:
421 pass, one existing skip, zero failures/errors** using the R4 CI filter.
This is source validation; no native end-to-end speedup is established here.

## Change and authority boundary

A final Spaces HIDE/SHOW already takes two independent post-write Host
Witnesses after the worker's own readback. Previously, final selection then
took three more complete Witnesses. If every remaining SHOW/HIDE/PLACE/FOCUS
condition is already satisfied, the new path keeps the primitive's original
metadata scope and rechecks both genuine post observations against **all**
final identity, lifetime, roster, bystander, group, layout, focus, stacking and
parked-lease conditions. It then takes a third independent fresh Witness and
retains the final health check.

The three sequences must strictly increase. Rechecking earlier observations
never rewinds the current sequence. The original WAL verified-directory mark,
activity/layout commit, and pending clear happen synchronously in their
original order, before the scope is released. Activation then returns without
another window write. No new writer can cross an unsettled WAL or lease.

If another window write is needed, if the first post still has transient
stacking, or if no exact metadata scope is owned, the existing path remains.
The source comparison therefore measures **five versus three** post/final
Witnesses for the eligible final primitive, not a reduction in the required
three independently observed final states. Other primitives retain their
existing reads and guards.

## Meaningful regression checks

The real session/transport fixture records distinct sequence, scope and WAL
ordering in both scoped and ordinary cases. Additional cases inject stale
third-read sequence, lifetime, bystander/focus change, lost permission/owner,
atomic WAL replacement, and supersede/owner/WAL change during final health.
They cannot commit. A transient first-post stack uses the original fallback;
a still-required PLACE actually executes before completion. The existing
sealed-prefix cancellation case still cancels after the after-image is
persisted and before final commit, with no extra focus and strict return.

`ci.receipt.json` records exact commands, elapsed time and SHA-256 for both
source files. `ci.log-excerpt.json` contains explicitly labelled original log
line intervals and the complete log hash; `ci.xml` is the original full test
receipt. `files.sha256` verifies the saved originals. The isolated test did
not mutate the user's desktop or installed application.

## Required native comparison

The next `[native-compare]` commit uses `b7247b3d` as its explicit default A
baseline. Both sides include capture ownership and real on-screen ordering,
use the unchanged external acceptance source, Release toolchain, strict
cleanup and same-boot ABBA order. The older bfbef910/e2faba34 ABBA remains an
original INCOMPLETE result; it is not replaced or relabelled. Measurements
must report double physical confirmation separately from final transaction
settlement and retain all failures. Qualification remains false until real
product paths pass.
