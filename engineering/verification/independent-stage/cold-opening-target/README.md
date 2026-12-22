# Cold selection preparation — target Mac component validation

The isolated target checkout started at
`0c42d9ad2d2795b6e2992d136957c8ef0921e781`.
[receipt.json](receipt.json) records the exact seven source/test hashes, original
command, start time, elapsed time and exit code. [swift.xml](swift.xml) is the
original Swift Testing output. Local and target hashes matched after the run.

**230 test functions across 31 Swift suites passed, with zero failures, errors
or skips**, in 74.861 seconds. This covers Host/feed scheduling, retained physical
batching, Dock completion, Mission Control scheduling, the window engine and
group coordinator. These are component tests with controlled native readers and
transports, not formal R4 qualification.

## The specific cold-entry gap

The original 69293cd FAST receipt stops before a Witness or product worker exists.
`prepareGroupSelection` returns its first incomplete directory through the
already-bound fast path, and management correctly rejects that same revision.
The existing Witness initial-opening continuation cannot run before its Witness
has been created; an idle-owner continuation also cannot cover an empty Host.

The first cold foreground preparation now obtains a real read-only continuity
permit from the Host, controller and coordinator. All must be empty of window
authority, sessions, outstanding transactions and recovery/return work. Original
selection, Feed epoch, group directory, appearance and group lifetimes must stay
current. Private cold-only nonces invalidate the permit on configure, activate
and Host freeze, including state changes that later return to an empty state.
They do not alter the existing operation epoch or owner/recovery semantics.

Only an incomplete first directory with fully described, unprotected, unknown
only-second additions can be staged. Every issue needs its exact identity and
finite geometry facts, and the accepted census increase must equal the number
of additions. The code does not classify an unknown role or make an incomplete
directory complete. Staging happens before every lifetime, sidebar, group and
management consumer.

Only the exact staging token and revision can request one replacement. It must
be a strictly newer complete directory, with later wall/native sampling times,
the same original context and unchanged protected identities, membership and
frames. Any surviving newcomer must retain its exact identity and geometry.
The replacement is not staged. Original home/binding checks, two physical
rebinding passes when required, management, attestation, consent, actual Witness,
physical confirmations, closing checks and WAL validation still apply.

The new continuity guards use already-loaded journal bytes rather than reading
disk on each guard. This permits only an additional read. The original activation
and WAL checks still reject externally changed disk bytes before window writes.
Normal complete first directories add no read. A/B, workers, window-write
protocols, deadlines and the acceptance harness are unchanged.

## Added regression coverage

Core adds eight functions with 15 scenarios, including actual cold state,
configure/activate ABA, ownership and recovery rejection, and external journal
tampering followed by the original zero-write refusal.

UI adds six functions with 36 scenarios. The positive test uses the real Feed,
Host, controller, group store and `prepareGroupSelection`; it verifies that normal
replacement processing preserves the original directory and appearances. Other
cases cover missing or untyped facts, concurrent removal, second bad/nil results,
old sampling times, identity changes, a new ordinary group, regrouping, lost
intent, Host freeze, Feed epoch changes, absent controllers and unchanged physical
rebinding requirements. An incomplete closing read receives no additional retry.

The original cold Host freeze early return received a focused correction: its
cold permit nonce now rotates before any early return, while its owner revision
and recovery behavior remain unchanged. The two relevant tests capture a real
empty-Host permit, freeze that Host, and verify that the old permit is revoked.

The target validation did not alter the user's working checkout, daily app,
desktop settings or TCC. Native coverage of this cold continuation is still
required. The separate 0c42 FAST active-observer scheduling failure and FULL
final-verification owner-lookup failure are not resolved by this component pass.
