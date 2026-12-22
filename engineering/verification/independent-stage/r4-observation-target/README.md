# R4 observation scheduling — target Mac component validation

**243 test functions across 33 Swift suites passed, with zero failures, errors
or skips**, in 82.085 seconds. The first target run compiled and passed without
a subsequent test-fix rerun. [receipt.json](receipt.json) preserves the original
command, elapsed time and all twelve changed C+D source/test hashes;
[swift.xml](swift.xml) is the original output. All target and local hashes
matched after the run.

The isolated checkout started at `0c42d9ad2d2795b6e2992d136957c8ef0921e781`.
It already contained the separately verified cold preparation patch, recorded
as parent commit `7980d4b6e86004382631f553416559b7f6478a90`. D changes seven
files, two of which also belong to C. The union of twelve tested files is
recorded rather than implying that the target checkout was a clean D commit.
These are component tests with controlled native readers and transports.
They do not establish formal R4 qualification or a measured speed improvement.

## The observed scheduling gap

The original [0c42 native records](../cloud-0c42d9a-observer/README.md) retain
FAST's seventh-input failure. In its decompressed product stderr:

| Line / uptime | Original event |
| --- | --- |
| 2269 / 760.455167333 | Initial foreground observation completes and admission opens while the R4 job continues |
| 2285 / 760.541503875 | The next foreground Witness metadata scope ends |
| 2287 / 760.542873333 | A new observer creates revision 231 |
| 2292 / 760.560385042 | The next foreground metadata scope must drain that producer and publisher |
| 2293–2294 | Observer 231 returns an incomplete directory and publishes it while dispatching |
| 2295–2297 | The scope ends undrained, the selection is interrupted and release starts |

That native read itself took 20.077 ms. The demonstrated scheduling problem is
the admission of a new background read between foreground stages, rather than
evidence that this particular native query exceeded its time limit.

## Scheduling and display behavior

Formal R4 selections now explicitly retain their observer admission protection
until the actual job's existing completion defer. Current-card, held-group and
owned-member selection, plus automatic ordinary-context resume, opt in. The
default remains off, and the queue additionally requires `stage` and an initial
observation. Ordinary navigation and editing keep their previous behavior.

Completing the first observation still records that milestone. It does not
admit a new observer while a protected R4 job is still validating or recovering.
An already admitted observer keeps its original read and publication, and
foreground metadata still drains it normally. System ownership revocation
opens admission immediately and changes the epoch. A waiter rechecks the gate
after waking, including between consecutive queued jobs.

A whole-job gate alone could leave the sidebar's observer-owned sample older
than its unchanged 12-second freshness limit. The actual foreground producer
therefore captures a display stamp when it is created. At its original
management commit, the same actor turn may publish its real result to display
under the original producer, revision, Feed epoch and metadata-scope guards.
Only a non-observer creator can capture this stamp; a joiner cannot grant an
older producer new rights.

The stamp identifies the actual active job and ownership epoch. A newer queued
selection can supersede that job's intent while its final read or recovery
still produces useful observations. Those observations may update display;
they do not mean the old selection succeeded or permit another window write.
Once the actual job ends, another job starts or system ownership changes, the
old stamp no longer authorizes a direct display update.

Display publication only assigns the real snapshot and clears retained pictures
for an already-established non-capped result. Staged results stay withheld.
Bad/nil results keep the original management failure semantics and do not
silently leave a good result as the current observation. No environment,
held-window, split-view, automatic-tiling or success callback is moved into the
producer. Freshness limits, window writes, physical proofs and WAL checks are
unchanged. There is no additional foreground validation pass.

## Delayed results and the ordinary refresh exit

Observer publication now carries the exact identity of the producer it created
or joined, including a nil result. A's continuation updates the receipt to its
actual second producer. A shared order check rejects an old good, bad or nil
result before either its UI assignment or its original environment callbacks.
It cannot overwrite a newer foreground result or revoke a later owner through
an obsolete callback.

The two existing session-unavailable paths that fail before creating a producer
also record a nil ordering identity at the unchanged revision. This prevents
an older good result at that same revision from reviving the failed observation.
These markers do not invent a native request, increment its revision or create
a new direct UI publication path. A valid observer's own nil result still
clears its display normally.

Finishing a foreground producer queues the existing ordinary observation event
when no observer is already waiting. This notification is independent of the
old job's display right and remains valid after a metadata cancellation has
cleared management's pending ID. It still checks the actual current producer,
Feed epoch and observation lifetime. The admission gate prevents that event
from starting a new native read inside the protected job; afterward it restores
ordinary observation without depending on a potentially delayed fingerprint
detector. This is a refresh notification, not a read retry or window authority.

## Regression coverage and remaining qualification

D adds thirteen functions with 28 scenarios: six queue/Feed scheduling functions
and seven foreground publication functions. They exercise real admission and
metadata barriers, already admitted complete/incomplete publishers, queued
supersession, system epoch ABA, opt-outs, normal/failing exits, staging,
good/bad/nil/capped results, shared producers, late publishers, invalidated
metadata and ended jobs. The aging case starts with a valid ten-second-old
sample and actually waits across its original twelve-second boundary while
new R4 samples keep display fresh. A held fingerprint detector verifies the
post-job notification independently of the timer.

One existing management test is deliberately updated: its management result
still stays fresh, but its old expected UI rollback to an incomplete sample is
now rejected. The original bad read and all management assertions remain.
The C, A/B, physical batching, Dock, Mission Control, engine and coordinator
regressions also pass in the same target run.

The original FULL rev252 failure remains separate: a metadata-owner final
verification read receives seven nil `NSRunningApplication` lookups. A newer
selection arrives during that read; the thrown incomplete result skips the
post-await intent check, and the already-consumed bad management result closes
the ordinary recovery-read entry. D does not change that read or its recovery
permissions. A simple error relabeling would not establish safe recovery.

Actual same-worker window hides, restores, focus, completed transactions and
latency still require the next exact-head native acceptance run. The target
component run did not replace the daily app or alter the user's working
checkout, desktop settings or TCC.
