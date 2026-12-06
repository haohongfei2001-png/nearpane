# Physical session queries: target Mac verification

Base commit: `8ce0cf24cffe4ad0d962b497f1aaf2849450eebb`, plus the exact five
source/test files in `source-manifest.json`. The isolated checkout was clean
before these files were copied. Every source hash was checked before and after
the commands. This is a component/build result, not formal R4 qualification.

## Why this change exists

The preceding 78bf FULL trace's Witness sequence34 records a 635.480 ms maximum
in `unchangedPermitTiming.phases["ordinary/session"]`. The source at that exact
commit invokes `WindowContentPreview.sessionAvailable()` synchronously on
MainActor. That physical phase totals 768.478 ms, while its three actual window
observation reads take 11.616, 5.199 and 13.122 ms. These timings are nested and
are not added together as CPU time or claimed savings. The original trace is
retained in [the 78bf evidence package](../cloud-78bf65d-scheduling/README.md).

The new dedicated serial queue performs each physical permit's real session
query without occupying MainActor. It is used before and after each retained
receiver and after the physical batch, usually `2 × receiverCount + 1` checks
per physical pass. Ordinary and restoring attempts query separately; no result
is cached or shared. Cancellation drains every already-enqueued query.

After each await, the Witness rechecks cancellation, metadata scope/owner,
bindings, claims, leases, home, engine owner, release input and the original
availability closure. This extra availability evaluation can add an AX trust
query; it prevents a new bad/missing/expired management observation from being
replaced by a pre-await true value. The binding is compared after the await.
Each attempt and receiver retains its own rejection facts.

Public synchronous permits and roster callbacks keep their original native
short-circuit order. New selection intent alone is not an owner revocation.
The Core superseded path still needs two complete reads, matching state/focus,
health and WAL validation. No write, recovery, retry or freshness condition has
been relaxed. Other synchronous session checks remain outside this patch.

## Original target results

| Check | Original result |
| --- | --- |
| Swift, same filter as original CI | **393 cases: 392 pass, 1 skip, 0 failures, 0 errors** |
| New session scheduling suite | **7 functions / 9 parameterized scenarios**, all pass |
| Fixture compilation | Original ARC, optimization and `-Wall -Wextra -Werror` flags pass; binary was not launched |
| Source integrity | All five source/test hashes match before and after verification |
| Total elapsed time | 221.428 seconds, including compilation; not a switching-latency measurement |
| Formal native product path | Not run on this target; requires the new exact-head cloud run |

The new tests exercise the production reader helper and real
`StagePhysicalReadBatch`: an actually blocking synchronous query leaves the
input actor responsive; a rejected prefix starts zero queries; restoring gets
its own query; context/availability withdrawal during the wait rejects the old
result; cancellation drains four queued children; concurrent receivers keep
independent rejection facts. Callback-level invalidation tests are not claimed
as separate real management, ownership or freshness end-to-end scenarios.
Existing Core/Host tests remain in the unchanged CI filter. The original
two-second responsiveness tests are unchanged, as recorded by their source SHA.

The target Mac's daily installation, user checkout, Stage Manager, desktop and
permission settings were not changed. Its packaged candidate was not replaced.

## Bounded supporting diagnostics

The original failed role lookup now records counts and at most sixteen numbers
from the exact existing AX list/filter results. It performs no additional
native query, changes no guard, and continues to reject zero candidates.

The test fixture logs its own auxiliary AppKit window class, geometry and
visibility when those facts change. It reads a window number only for an
already-visible auxiliary object. Its original 40 ms state timer, actions and
acceptance conditions remain. This adds AppKit model enumeration and occasional
synchronous stderr output, so it is not zero-cost instrumentation. Missing
rows, hidden rows or null numbers cannot prove CG departure or grant a role.

## Preserved evidence

`target-tests.log.gz` is a lossless copy of the full 532,685-byte original
compilation/test output. The original XML, receipt, empty successful fixture
compiler output and exact source manifest are preserved separately. The receipt
records actual argv, original command paths, elapsed time and post-test
source hashes. `commands.md` records the relevant environment and invocation;
`manifest.json` records original/stored byte hashes.

The [8ce0 original cloud failures](../cloud-8ce0cf2-scheduling/README.md) remain
unchanged. Both stopped before the first product window write; this target pass
does not resolve them or the preceding 78bf late minimize/return failure.
Qualification remains false pending the full native product chain.
