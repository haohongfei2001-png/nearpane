# Fresh console-session reads for requests still waiting in the queue

Tested base: `c94419df3f8e770ff4def17d8251bd6fc64dcc0b`.
This increment is source-verified. A valid native comparison is still required
before claiming an end-to-end improvement. The common switching measurement
uses identical input and physical-return requirements on both sides; omitted
lifecycle exercises do not acquire qualification from that result.

## Change and freshness boundary

`StageHostSessionReader` previously executed a separate blocking native query
for every request, even when several read-only window receivers were already
waiting on its serial queue. It now atomically takes the waiting receivers
before starting the next native query. Each receiver therefore observes a
query whose execution starts after that receiver's admission. Once a batch is
taken, another caller must join a later batch; a running or completed result
cannot be reused. There is no debounce delay or stored permission result.

The `permits` implementation is unchanged. Every receiver retains its original
context, cancellation, AX/availability, owner and post-wait validation. A failed
ordinary attempt cannot lend its result to the subsequent recovery attempt.
Likewise, each receiver's before-read, after-read and the final collected-read
permit retain their causal order. Cancellation still drains the native work
and resumes each admitted continuation exactly once. The public synchronous
write permit is unaffected.

The new opt-in native trace is emitted only for batches with multiple requests.
Summing `requestCount - 1` counts native queries avoided by those batches; it
does not count eliminated permission checks. Existing per-permit timing and
attempt counts remain. Singleton queries do not gain a new JSON log write.

## Actual source validation

The isolated Mac runs **16 targeted tests, all passing**, followed by the R4
filter with **434 cases: 433 pass, one existing skip, zero failures/errors**.
The receipt pins all nineteen preceding minimization files and these two
additional source/test files before and after both runs. The native archive
used by Swift is the already validated c944 implementation.

Five new tests control actual request admission and native execution using
queue/native barriers, without sleeps or artificial debounce. They establish
that waiting requests can share a subsequent query, running/completed work
cannot admit a later request, each receiver independently rejects changed
permission or cancellation, before/after/collected queries form distinct later
batches, and ordinary failure starts a new recovery batch. Existing cancellation
coverage still requires all four callers to end, all native queries to finish
and zero window reads after cancellation; only its former one-query-per-caller
assumption changes.

`target.xml` and `full.xml` are original complete test receipts. Log excerpts
retain full-source hashes and explicit one-based inclusive line intervals.
The source tests do not operate the installed app or real desktop windows.

## Native measurement still required

The prior f3 FAST first-ten series has 139 three-window Witnesses and 973
asynchronous physical session attempts, alongside separate synchronous permit
queries. The recorded session durations include overlapping queue/actor wait;
their sum cannot be called wall-clock savings. The new native trace must show
that real requests actually batch, followed by a complete same-boot Release
comparison with identical external input, physical confirmation and cleanup
requirements. Source counts alone do not establish responsiveness or release
qualification.
