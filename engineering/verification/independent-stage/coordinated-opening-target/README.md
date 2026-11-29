# Coordinated opening — target Mac component validation

The isolated target worktree started at
`ea9319e8e684196d360a3ce590517f1313adc80f`. [receipt.json](receipt.json) records
the eight exact source/test hashes, command, start time, exit code and elapsed
time. [swift.xml](swift.xml) retains the original Swift Testing result.

**203 test functions passed, with zero failures, errors or skips.** These cover
the Host scheduling/feed suites, retained physical-read batching, Dock poll
completion, Mission Control scheduling, StageWindowEngine and the group
coordinator. They are component tests using controlled readers/transports;
they do not establish this patch's formal R4 or release qualification.

The added checks exercise a normal HIDE/SHOW opening between already sealed
effects and the next WAL entry, dynamic cancellation/epoch/owner/freeze/recovery
revocation, callback expiry, complete baseline comparison and on-disk journal
tampering before the next window write. UI cases require the exact positive
unowned nonordinary membership failure, one later complete directory, unchanged
identities and scope, and the original physical checks for retained originals.
Feed tests cover staging before lifetime/group/management consumers and failure
of the unstaged second read. The ordinary/default, held, focus, closing and
recovery paths gain no replacement-read capability.

Two test-only corrections preceded this passing run. A conditional optional
closure needed an explicit `@MainActor` annotation for Swift's type checker.
The new UI fixture initially reused front-to-back rank zero for multiple
windows, which the existing snapshot validation correctly rejected before the
new predicate. The fixture now uses unique ranks, and every mutation test first
requires a valid eligible positive control. No production guard was relaxed to
make these tests pass.

The additional Dock change splits the existing
`missingOrUnboundedDockChildren` evidence into the failing count-read, count
bound, children-read, type or count-match branch. AX result codes are recorded
on failed reads. Query count/order, short-circuit behavior, deadlines and every
UNKNOWN decision are unchanged.

This worktree is separate from the user's checkout and installed application.
This run did not change desktop settings, TCC or the active Stage Manager mode,
and performed no formal R4 window-action acceptance run on that desktop.
