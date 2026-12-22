# Suspend synthetic detector hints without occupying executor threads

Base: `78bf65d7a958cbcde63122bc2111c18464eb0262`, original draft PR #16.
These are target-Mac source checks, not a WindowServer or release qualification.

The original cloud run `46256406288` reports one failure in
`aSlowWindowNumberHintDoesNotBlockTheInputActor`: the fingerprint finishes off
the main thread, but its MainActor signal does not arrive within the original
two seconds. No executor dump identifies a unique cause. The newly concurrent
R4 fixtures can each occupy a cooperative worker indefinitely with an
`NSCondition` wait. The older Navigation suite is already serialized; it is
not fifteen concurrently blocked cases.

The patch replaces those synthetic waits with a shared, continuation-based
`StageHostAsyncObservationHint`. Its short lock protects only continuation
registration/release, and continuations resume outside the lock. Fixture
cleanup still releases synchronously. Existing assertions, queue/publication
barriers, scenarios and suite concurrency stay unchanged.

The feed retains its original synchronous `fingerprint:` initializer, including
the synchronous native default. That convenience initializer passes the closure
to a separately labelled asynchronous injection entry point. Only the three
synthetic fixtures use `asynchronousFingerprint:`. The sole production execution
remains the existing utility-priority detached task; detector timing, native
queries and cancellation checks are unchanged. The original two blocking
response tests and their two-second guard are byte-for-byte unchanged.

## Original results, including failed attempts

| Check | Result | Interpretation |
| --- | --- | --- |
| Original cloud source, exact 78bf | 386 cases: 384 passed, one failed, one skipped | Original response failure is preserved in `../cloud-78bf65d-scheduling` |
| Clean target, wider unfiltered baseline | 979 cases: 975 passed, one failed, three skipped | `DesktopRosterPresentationTests.nativeRosterStartsAfterToolsAndTheFifthWindowContinuesDown()` fails; the response test passes |
| Clean target, original CI filter | 386 cases: 385 passed, one skipped; 8.271 s | The cloud response failure is not reproduced locally |
| First asynchronous-injection attempt | Compile failure; no tests executed | Changing the old closure's lexical context to async made its original semaphore waits unavailable |
| Corrected injection entry points | 386 cases: 385 passed, one skipped; 78.433 s including rebuild | Same CI filter and original assertions; no failure/error |

The first failed compile is preserved in `nearpane-pr16-fingerprint-ci-after.log`.
It led to preserving the original synchronous initializer, not changing or
weakening the blocking tests. The final pass removes a known fixture scheduling
risk; it does not establish that this risk was the sole cloud failure cause.
The elapsed values include different amounts of compilation and are not a
runtime speed comparison. No native candidate is rebuilt or qualified here.

## Provenance

`manifest.json` binds all thirteen transferred raw files by SHA-256; original
logs, XML and receipts are unmodified. The four command files preserve the
actual wrappers. `verified-source.json` binds all five final patch files and
the unchanged response test; the original before/failed-attempt manifests are
also retained. `verification-summary.json` independently recounts the XML.

The wider baseline's original receipt inherited an older transfer manifest's
`base` field. Its preserved command asserts the actual clean HEAD is 78bf before
running. The derived summary records that distinction without rewriting the
original receipt. Its unrelated layout failure remains evidence and is outside
the original CI filter; it has not been diagnosed or declared harmless.

These checks neither replace the original cloud FAIL nor resolve the separate
FULL native minimize/return failure. The latter still requires the actual
window transaction, independent physical return and WAL confirmation.
