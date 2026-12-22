# Whole-read recovery when only nonregular owners remain readable

The d092 FULL run loses every ordinary owner in one census, but one nonregular
application lookup still succeeds:5/6 unavailable, no accepted ordinary window.
The former all-process-unavailable condition misses this exact case.

The bounded retry now also admits zero accepted windows/ordinary owners when
unavailable owners are positive and, together with explicitly nonregular owners,
account for every checked owner. Missing bundle, excluded bundle, inconsistent
counts and any remaining accepted ordinary window still reject. All original
complete native inventories, topology, roles, issue classification and opposite
census constraints remain. Counts only choose a new whole read; they never
identify a window or authorize a write. Both new censuses must independently
establish the result under the original parent/session/revision/deadlines.
There is no row merge, timeout reset or third read.

Exactly two files on926f7a5b were tested on the isolated Mac. **12 targeted tests
pass;466 related cases have465 passes and one skip.** All35 source pins match
before and after. Both directions and the preserved partial-ordinary-owner,
missing/excluded bundle and inconsistent-accounting rejection boundaries are
covered. These are source results; the new native recovery is still pending.
The d092 ABBA's7/7 closing failure had additional unpublished admission context;
this change does not claim to fix that separate failure.
