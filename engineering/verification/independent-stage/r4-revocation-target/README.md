# Trace the exact R4 revocation and return refusal

Base: `78bf65d7a958cbcde63122bc2111c18464eb0262` plus the separately verified
async-hint parent `dbab5e7116f9a6a0e966fd0f86f3dc5420664f49` and these six
diagnostic source changes. The original FULL run reached fifteen double physical
confirmations, then lost its final Witness metadata scope and failed final
return. Its original logs cannot identify the first revocation callback or the
specific physical condition preventing window55's return confirmation.

## Diagnostic boundaries

- Host takeover/freeze/release records carry the actual Workspace notification
  name or call-site file/function/line through controller invalidation and
  Session freeze. Metadata wrapper cancellation and normal completion are
  separate anchors. No timer or new cancellation policy is introduced.
- The minimize observer records requested and actually registered exact keys,
  original AX notices, existing read results and the original order check's
  answer. Host records the existing pending queue, refusal, retirement and
  clearing paths. Busy/release facts are read only when that existing drain
  refuses a pending event; the general `canObserve` getter remains unchanged.
- System return records the original worker close result, then each window's
  original first/second independent confirmation. The retained-window reader
  reports its existing short-circuit rejection stage and already-read identity,
  membership, minimization and frame facts. Witness separately records the
  original home, departure and process-exit paths.

All original query order, short-circuit behavior, guards, returned values,
confirmation counts and deadlines remain. The original minimize event still
controls retirement; diagnostic fields do not grant authority. No extra AX/CG
or process query, retry, asynchronous hop, or permissive return condition is
added. The observer still uses its original 500 ms animation-read loop.

When tracing is disabled, diagnostic facts and JSON/I/O are skipped; small local
branches remain. Enabled tracing adds bounded formatting and synchronous log
output, so this evidence must not support a controlled speed-improvement claim.
The bindings used in return diagnostics are captured as pure values at entry,
before the existing asynchronous process-exit check.

## Target validation

The same original CI filter in `scripts/acceptance/independent-stage/run.py`
passes on the isolated target Mac: **386 XML cases, 385 passed, one skipped,
zero failures/errors**. Command elapsed time is **247.546 seconds including
the rebuild**, not a selection latency. All eleven combined E+F source/test
hashes match both before and after testing. The original response tests and
their two-second guard remain unchanged.

`command.sh` preserves the exact invocation. `verified-source.json` identifies
the eleven files and six diagnostic paths. The original target source manifest,
receipt and XML are retained; the complete original compiler/test log is stored
losslessly as gzip. `manifest.json` binds original bytes and compressed bytes
independently by SHA-256. The final XML SHA-256 is
`d022a668a4b57be7f0657fd21fec2bff53e3a7cde7e9dc846b4f6de26ab2b460`.

The [original cloud evidence](../cloud-78bf65d-scheduling/README.md) keeps its
source FAIL and FULL `cleanup=false`/retained WAL. This component pass does not
prove a native minimize handoff, successful final return or release readiness.
The next exact-head native run must supply those observations.
