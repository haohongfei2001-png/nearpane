# Idle observer — target Mac component validation

The isolated target worktree started at
`69293cd39f8c6713def4cfaca04d9b12256a0d54`. [receipt.json](receipt.json) preserves
the exact five changed file hashes, command, start time, elapsed time and exit
code. [swift.xml](swift.xml) is the original Swift Testing output.

**216 test functions across 29 Swift suites passed, with no failures, errors or
skips.** The matching local and target source hashes were checked after the run.
The run covers Host/feed scheduling, retained physical batching, Dock completion,
Mission Control scheduling, the window engine and group coordinator. It performs
component tests with controlled readers/transports, not formal R4 acceptance.

This patch addresses the repeated settled-owner failure seen in the 67bc, cd6
and ea9319 native records: an unclassified surface appears only in the second CG
census, an incomplete idle observer result releases the existing worker, and the
next click has to start another worker. It does not classify the surface by size
or treat UNKNOWN as a complete catalog.

After observer admission and before its first native read await, the Host and
Witness capture positive idle, the exact existing owner, a settled coordinator
sample, bindings, leases and navigation generation. Only an observer that creates
its own producer can stage the specific incomplete directory before any lifetime,
group, sidebar or management consumer. Every added surface needs an only-second
diagnostic, and the census increase must equal the number of additions. A removal,
other issue, truncation or missing evidence cannot use this path.

The same admitted observer performs at most one new complete read. It does not
re-enter the foreground metadata barrier. Original epoch, fixed producer IDs and
revisions prevent an old observer from clearing a newer producer's result even
after that producer has drained. The second read has no staging privilege, and
its new revision and wall/native sampling boundaries must be strictly later.
Original visible rows retain their exact identity, membership and frame checks;
directory absence of a hidden original supplies no physical confirmation.

Bad/nil second results retain their original management failure semantics. Their
publication also checks the exact original Host/session/owner/Witness identity,
so a late old failure does not revoke a replacement owner. This identity-only
check is separate from complete management permission, which naturally becomes
false on a bad result. Complete-but-invalid continuations revoke only the still
matching original owner. No read result synthesizes a role, membership, binding
or permission to write a window.

The added tests comprise three predicate functions with 21 scenarios and ten
real Feed race functions with 20 scenarios. They cover pre-consumer staging,
creator versus joiner, one continuation through a waiting metadata reservation,
foreground work that only later becomes idle, strict sampling boundaries,
second bad/nil and context failures, navigation changes, old epochs, cancelled
shared waiters, active and already-completed newer producers, and replaced-owner
bad/nil publication. The injected Host context cannot bypass Feed admission,
producer ownership or the one-read limit.

Core, worker, write protocol, physical confirmation and deadlines are unchanged.
This evidence does not resolve the separate pre-worker cold-preparation failure
in 69293cd FAST, the unissued external AXPress in its FULL lane, or establish
native R4/stability/release qualification for this patch. The target run left
the user's working checkout, installed app, desktop settings and TCC untouched.
