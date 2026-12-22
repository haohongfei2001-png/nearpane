# Retire an already verified selection when a newer choice arrives

The follow-up `measurement.ci.receipt.json` tests the same six performance
files against the published common baseline
`3d615ea06db5f9a52bc9b28bbf4f19886d10e99f`. All **28 source pins match before
and after**; the full linked filter has **438 cases, 437 pass, one existing
skip**, no failures/errors. `measurement.xml` is the complete original receipt.
This includes the common focus diagnostics, measurement configuration and
separately validated Python drivers. The two versions used by the next native
ABBA therefore share the same measurement source and complete validation path.

Tested base: `cdf4379c312a00f5598481100b859e7a33b3486d`, with the six
source/test files from this increment and the pending session-query batching
increment. The isolated Mac receipt verifies **21 source pins before and after**
execution. The linked native archive is the previously tested c944 worker.

## Actual verification

The targeted Core/session/physical-read run passes **94 testcases**. The full R4
filter passes **437 testcases: 436 pass, one existing skip, zero failures or
errors**. The three new parameterized Core tests execute twelve argument cases;
the XML counts those as three testcases, not twelve additional XML entries.
The original complete XML and command/source-pin receipt are retained here.
Log excerpts preserve original hashes, byte counts and one-based source ranges.

These source checks operate no real desktop windows. They do not establish an
end-to-end performance improvement or formal R4 qualification.

## Measured redundant path and narrow change

In the original f3 FAST first-ten trace, four selections finish all three final
physical comparisons and the final worker health query before yielding to a
newer choice. The old fallback then performs two additional Witnesses and one
additional health query. Those are jobs 1, 4, 5 and 6. Job 7 receives the new
choice during its third read, before final validation; it must retain fallback.

The new path is limited to a fully verified prefix whose exact original
metadata reservation is still held by its owner and feed. After the health
await it synchronously rechecks current permission, owner, epoch, member
bindings, cancellation/minimization state, unchanged in-memory and persisted
WAL, and unchanged directory. It records inactive activity and clears only
the sealed pending transaction using the existing retirement implementation.
It issues no window write, commits no superseded activity and releases no
owned lease. The next selection still obtains fresh complete samples and
matches the retained restoration proof before writing.

The metadata-scope query defaults to false and the product implementation
checks its owner map and the feed's same ready reservation. Lexical scope
alone is insufficient. Missing attestation, supersession during the third
read, lost authority or changed evidence retains the original fallback or
recovery path. A newer-choice flag is not treated as proof that other external
input did not occur.

The new tests use actual continuations at the health and read boundaries,
not sleeps. They cover the three-versus-five-read contrast, exact scope loss,
owner and permission withdrawal, member authority, WAL tampering, directory
changes, cancellation, pending minimization and a changed bystander during
the third read. Final return and fresh successor proof remain required.

`selection-yielded-after-final-verification` reports the original independent
sample sequences and metadata token when the product actually uses this path.
The pending-only session batch trace separately counts native queries avoided.
Neither fixture counts nor overlapping query durations are wall-clock savings;
the controlled native comparison must establish those separately.
