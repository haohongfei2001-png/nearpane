# Whole-read retry for unavailable application-owner queries

Base: `fc5aa3a7c0a78acf77aecca764f25e459802d8d0`. The isolated Mac source test
applied exactly the five `baseFiles` in the original receipt; the other 26 source
pins remained unchanged. Target: **22 pass**. R4-related regression: **449 cases,
448 pass, one skip**. Before/after hashes match for all 31 pins. These are source
tests, not a native product PASS or a latency result.

The reader retries at most one complete overview only when one census cannot
resolve any application owner and the other census resolves ordinary owners,
with otherwise agreeing complete native inventories. Both observed directions
are covered. Census counts only select a fresh read; they never identify a
window. The second result stands alone: no first-read rows, roles or evidence
are merged into it. Request/session/parent/topology, monotonic time and original
role/IPC deadlines remain constrained. Partial owner loss, other catalogue
issues, permission changes, cancellation and a second incomplete result remain
failures. Healthy reads add no query. Tests exercise the production retry seam.

The fifth file adds a failure-only record of the already returned raw AX error
when the ordinary physical front-focus read fails. It adds no read or recovery
decision. This distinguishes the ABBA baseline's unrelated physical front-focus
failure from application-owner catalogue failures.

The receipt and XML/logs are original exports. `manifest.json` preserves raw and
stored digests. New partial minimization work in the shared checkout is excluded
from these tested source pins and from this commit.
