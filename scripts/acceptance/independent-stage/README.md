# Independent Stage acceptance

This entry builds and tests the independent hidden-Space replacement. It never
selects Corner, paints a wallpaper cover, blocks pointer events, or enables Apple's
Stage Manager. The daily installation and its profile are not opened or replaced.

## One entry

From a clean checkout on a macOS console:

```sh
python3 -B scripts/acceptance/independent-stage/run.py /private/tmp/nearpane-independent-01 --scope all --iterations 3
```

`OUTPUT` must not already exist. `--iterations` accepts 1–50. The default is three
complete A→B→C→A engine cycles; increase it only after one complete cycle and
cleanup are confirmed. The `all` scope runs source checks, builds the complete
release application, packages a signed interactive workspace candidate under
`OUTPUT/candidate`, and tests its separate PID-scoped acceptance copy. Supplying
`--product-host /path/to/built/Nearpane.app` reuses an existing complete application.
A failed source check prevents a candidate PASS but still permits the independent
engine experiment and cleanup to produce useful evidence. `--scope source` has no
window operations. `--scope runtime`
reuses the source revision and builds a fresh production Rust archive unless
`--archive PATH` supplies one; it runs the product only when `--product-host` is
explicitly supplied. Existing accessibility and screen-recording access
are observed; this entry does not alter TCC or submit permission dialogs.

`NP_ENGINE_FIXTURE_SIGN_IDENTITY` optionally selects an existing signing identity.
Without it the three test apps and copied product candidate use ad-hoc development
signatures. The product copy has identifier
`com.holdsnow.nearpane.independent-stage-candidate`; the originals remain intact.
The acceptance copy's `NEARPANE_SPACES_CANDIDATE_PIDS` value contains only this invocation's two
fresh fixture PIDs, and its Swift runner additionally verifies their process birth,
executable path, signing digest and window identities.

The full interactive candidate is packaged separately and retains the complete R4
workbench and embedded tools:

```sh
python3 -B scripts/acceptance/independent-stage/package.py /path/to/built/Nearpane.app /path/to/new/NearpaneIndependentStage.app --revision COMMIT_SHA --mode workspace
```

This creates and verifies the signed bundle without opening or installing it.
The input must be a complete application built from the exact clean revision in
`--revision`; an older binary is rejected instead of being relabeled as new code.
When the donor is the raw `build-app.sh` output, packaging adds the existing
profile/window tools and pinned private Python runtime with
`build-helper-runtime.py`. A donor's existing runtime is reused only after all
five sealed files pass their recorded SHA-256 checks. The candidate preserves the
Host's existing audio-input and Apple-event entitlements; these do not grant
system privacy access.

## Interactive workspace candidate

Double-click the produced `NearpaneIndependentStage.app` in Finder, or open that
exact bundle:

```sh
open /path/to/new/NearpaneIndependentStage.app
```

For `--scope all`, this bundle is under
`OUTPUT/candidate/NearpaneIndependentStage.app`. No special command-line argument
or fixture PID environment variable is required. The `workspace` marker starts
the normal `HostAppDelegate`, R4 surface, window catalogue and independent engine;
choosing a group in R4 starts scheduling the real windows. Native Stage Manager
must be off. The candidate uses its own bundle/signing identity and can launch
from this output directory; it does not require the daily application's canonical
installation path. Accessibility and screen-recording access must apply to this
candidate identity. The package does not change TCC or inherit a different app's
permission by claiming its identity.

Click a thumbnail to select its group and restore the selected real window's
focus. A held card's context menu can add that group to the current group; the
member menu can detach an individual window. Editing first returns owned windows
to their original ordinary desktop, applies the existing group model operation,
then activates the result. The group's member picker selects an exact window,
including multiple windows from the same application.

The workspace uses a separate profile at:

```text
~/Library/Application Support/Nearpane Independent Stage/Nearpane Independent Stage Profiles/generations/<UUID>/
```

Its Host, groups and notebook use the generation's `Nearpane/` directory, voice
uses `Nearpane/Voice/`, and the screenshot/file library uses `Riftlet/`. It retains
the existing `EmbeddedModules` for voice, screenshot/file tools, notes and tasks,
including their bundled resources. The candidate does not start the legacy
automatic-tiling supervisor, automatic updater or the daily translation Service.
Bundle verification establishes that these modules and their resources are
present; the independent-stage acceptance does not claim to have exercised every
recording, transcription, attachment or profile-import workflow.

The acceptance runner always requests `mode="acceptance"`, keeps its exact
fixture-PID restriction and output-local profile, and cannot be mistaken for the
unrestricted interactive workspace. CI archives the workspace candidate and runs
the separate acceptance copy only against its newly created fixture apps. Both
copies carry the independent candidate identifier; finish the automated run and
let its app exit before opening the interactive copy.

## What actually runs

1. Rust tests, the production Rust archive, the native Spaces worker's C build and
   `--protocol-selftest`, relevant Swift Core/Host/UI tests and evidence
   classification tests. Source checks reuse the resulting archive for Swift.
2. Fixture A creates two real ordinary windows. Fixture B creates one. Their PIDs
   differ from the controller. They service commands only for their own windows.
3. The controller calls `np_engine_create_spaces_candidate`, then `NP_LAUNCH`.
   The launch canary is recorded separately as **controller-owned evidence**.
   Before any retirement, each initial foreign window receives two existing
   `NP_READBACK` calls that retain its standard AX identity and confirm visible,
   AX/CG-valid, exclusive original membership and geometry. These reads do not
   increment the Space-write request count. `initialVisibleBindings` and the
   first `initialYellowButton` round trip are independent required engine checks.
4. `NP_HIDE` and `NP_RESTORE` operate on the foreign windows. Every transition is
   independently checked twice: window→Space membership, Space→window membership,
   process birth/path, CG on-screen presence, geometry, same-app sibling and the
   other-app bystander. No effect is inferred from a successful API return.
5. Same-app independent scheduling, cross-app visible combinations and repeated
   A→B→C→A cycles use the candidate engine. The real yellow button is followed by
   `NP_HIDE_MINIMIZED`, an off-screen membership check, a non-minimized owner
   witness while hidden, and exact restoration. This runs both before any prior
   hide/show of A0 and after the repeated switches, so a return cache cannot hide
   a missing initial binding.
6. If a product bundle was supplied, its isolated copy opens the actual R4
   `EdgePanel`, `DesktopSurface`, `CurrentDesktopWindows` and
   `StageWindowEngineHost`. The runner locates the production accessibility
   buttons, presses them, and verifies physical foreign-window membership,
   geometry and exact AX focus. It never substitutes a direct engine call for a
   reported R4 click. Real R4 renders are saved as `r4-N.png`, with an initial
   `r4-baseline.png` and one in-process accessibility-tree diagnostic. When the
   Controller is supplied, it directly queries SwiftUI's exported accessibility
   tree; it does not first wait on the empty local hosting-view child list. The
   existing Controller acts as an external accessibility client and presses the
   exact button in its direct parent acceptance Host's verified R4 window. Its
   `ISSUED` receipt is followed by the same independent physical window reads;
   this client never invokes an engine or product handler directly.
7. The product runner merges the other app's held group into the current group
   through the production context-menu handler, then presses actual R4 buttons to
   retire/restore both members and precisely focus the second app's member. It
   detaches that member through the same production handler used by the menu and
   verifies that all three independent groups and their original frames survive.
   Handler invocation is recorded explicitly; it does not claim a physical drag
   or an accessibility press of the context menu itself.
8. The product runner exercises the yellow-button observer and held-card restore,
   Mission Control, native full-screen entry/return, an existing adjacent ordinary
   desktop through the system Control-arrow action, and App Exposé. Missing system
   prerequisites are reported independently. A synthetic system desktop action is
   **not** reported as a physical three-finger gesture. The separate Split View
   adapter described below uses the real system menu and authenticated picker;
   the product result records its physical membership/layout checks separately.
9. `NP_RELEASE_SPACES` and the production shutdown path return owned windows before
   destroying empty Spaces. The runner closes only the two direct fixture children.
   Original foreground restoration is attempted only while a test app still owns
   the foreground. The product candidate profile stays in the output folder.
10. The full run seeds the fixture's real Host configuration in `product/profile`.
    Before starting the crash Host, the runner checks its predecessor's exit,
    the released ledger, each matching worker's terminal record and exit, the
    original Space inventory, and two independent returns of all three windows.
    The `hostCrash` phase opens that original profile. The only process killed
    is the still-live direct Host child after the independent held-window checkpoint.
    The original Spaces worker must return all three windows and exit. Its recorded
    nonce, worker and parent process generations, drained commands and zero
    ownership are checked before a restart.
11. The same executable reopens the original directory, configuration and
    unchanged crash ledger. This single restarted Host presses A1's real R4 card
    and continues into the arrival, close and exit checks. A creates one real
    AppKit document while A0 is active. Before the next R4 press, two physical
    observations must show the new window focused at home with all three originals
    held. The group's verified active identity and selected member must match
    that document. Its first cold hidden thumbnail, later visible thumbnail and
    real R4 selection have separate receipts. A closes just the added window.
    Two complete live-owner AX window enumerations, independent CG absence and
    retirement of the old group, lifetime and thumbnail establish the closure.
12. B exits by its own fixture command. The parent reaps its direct fixture
    children while the Host observes positive loss of B's original process
    generation and window number. After A0 and A1 are selected and returned,
    the independent Controller rechecks their frame and membership, B's verified
    disappearance, the original Space inventory and the restarted Host's worker
    exits. The runner reads the released ledger and correlated terminal logs in
    the original profile. Crash and restart receipts, PNGs and raw readbacks live
    under `product-crash`. The aggregate is `product-with-lifecycle.json`.

### Native desktop reveal and Split View

Clicking blank wallpaper pauses independent scheduling while retaining the real
hidden Spaces. The runner uses a synthetic click only after the production
wallpaper monitor's AX/CG hit test confirms a blank desktop location. The external
`SplitViewHelper` independently checks the original fixture and the point, then
moves the pointer, and verifies twice that the same physical window is still blank
under the pointer. A changed hit or physical input cancels the click. The helper
records the AX role and WindowServer owner category before and after the input and,
when delivered, its own independent copy of the marked event. The Host records its normal global monitor's handling
of that event only. Both entry and return require the original helper PID,
marker and delivery interval. The resulting observations separately identify
whether the OS revealed the desktop at the original window center, whether the
Host paused, whether the other groups retained their exact private Spaces, and
whether the original visible set returned. The helper request and receipt are
in `split-wallpaper{Enter,Return}-{request,receipt}.json` beside the product
result. A missing delivery receipt leaves the operation unconfirmed. On return
the Host also waits for fresh native ordinary-state and physical window reads. If the system's
wallpaper preference does not reveal the desktop, that native behavior is
`BLOCKED`; invoking the shared production handler alone cannot establish it.
Mission Control, App Exposé and switching ordinary desktops retain their separate
return-all-windows and resume behavior.

`SplitViewHelper`, built beside `FixtureA.app`, accepts one JSON object on stdin:

```json
{"operation":"tile","fixturePID":123,"fixtureBirth":456,"fixtureExecutable":"/path/to/FixtureA.app/Contents/MacOS/FixtureA","nonce":"00000000-0000-4000-8000-000000000001","numbers":[101,102],"home":3}
```

`tile` presses the uniquely identified native Full Screen → Left menu for the
already-focused first fixture window. `pair` reuses the existing signed system
picker reader and exact nonce marker to choose the second window. Each call
rechecks process birth, executable/signature, original AX window identity,
forward/reverse Space membership, foreground ownership and absence of competing
user input. The helper never activates itself or writes Space membership. It
returns `ISSUED` with the AX result or synthetic picker input, `OBSERVED` with
`alreadyTogether` when both fixture members already share the native full-screen
Space, or `BLOCKED` with a specific reason. An issued action is not a PASS; the
product runner must independently establish actual native Split View geometry,
Nearpane handoff and restoration. Unsupported menus, ambiguous selectors and
unconfirmed pointer hits do not trigger coordinate guessing.

Dispatch `native_lane=native-split-host` to run the native Split View scenario on the complete Release engineering Host. The Controller first reads the original three windows and Space inventory twice without creating an engine. One external accessibility press selects the source through the real R4 sidebar. Before the system menu opens, the Host must prove the other two singleton windows belong to its original held groups, lie in their hidden Spaces, and retain their original frames. It then runs the same native menu, picker, divider and return observations as the full product scenario. The single-arm result requires the original Host worker and profile receipts, an independent window and Space inventory readback, both fixture exits and cleanup of the borrowed desktop. A successful run reports `NATIVE_SPLIT_HOST_OBSERVED`. The full product and crash/restart qualifications have their own gates.

The existing `native-split-control` job also accepts `native_lane=native-split-series`.
Its direct hosted invocation is `run.py OUTPUT --scope runtime --product-scenario nativeSplitSeries --iterations 1`.
The three cohorts share one compiled engine archive and one tool kit. Each cohort borrows and returns
its own CI desktop, starts two fresh fixture processes and retains the three original AX windows.
Cohorts one and two each pair once. Cohort three pairs twice using its original windows.
Each pairing has its own `cohort-N/pair-M/native-split-*.{request,result}.json` files. Its
`cohort-N/split-series.json` records the initial and closing two reads of the three windows, frames,
AX identities, home membership in both directions and full Space inventory. The controller writes the
opening receipt before issuing input. The next pairing requires the preceding complete original return.
Each subsequent cohort also requires normal fixture termination and the original managed desktop
catalogue after cleanup. The series summary preserves unfinished pairs and cohorts. The control creates
no product worker and grants no Host, physical gesture or signed product qualification.

## Evidence and interpretation

`summary.json` preserves source, candidate-engine and product results separately.
`runtime/engine.log` contains each engine receipt and independent system readback;
`runtime/engine-result.json` is the final engine result. `runtime/product/product-result.json`
contains actual R4 input counts, system observations, cleanup and remaining tests.
Both original failures and final cleanup survive in the journal.

The product's repeated R4 selections use the same `--iterations` value: three
cycles produce ten baseline thumbnail presses before the group-edit and system
interaction checks. Each successful press records `pressToDoubleReadMS`, from
the actual R4 press to two matching physical readbacks; the result includes
sample count, p50, p95 and maximum. `windowPreviewMetrics` is captured before
shutdown to retain thumbnail request/cache/stream counters. These observations
are reported as measurements, not as a performance acceptance threshold.

`selectionTimingSchema=1` additionally preserves the already performed physical
polls and correlates each real input with its navigation generation. After the
Host exits, `selection-timing.json` and the runtime summary separate these six
metrics; no extra native read, wait, retry or acceptance deadline is introduced:

| Field | What is actually observed |
| --- | --- |
| `feedbackPresented` | `null`: this harness has no compositor/presented-frame feedback observation. `acceptedModel` separately times acceptance of the selection generation; it is only a lower bound. |
| `firstWindowChangeObserved` | First existing poll showing different native membership or on-screen state from a preceding verified baseline for the same PID/window. It records the baseline and read interval; a focus-only change has no sample. |
| `targetGroupUsableObserved` | First existing complete physical poll that matches original identities, membership, visibility, geometry and exact foreground focus. Its read end bounds this observation; it does not measure first presented pixels. |
| `completePhysicalConfirmation` | The unchanged `pressToDoubleReadMS` after two nonoverlapping matching physical reads. |
| `transactionWorkFinished` | End of this navigation job and every retained completion hold, whichever is later; the successful/failed outcome is retained. This is separate from physical usability and is not a global WAL/Guardian recovery proof. |
| `inputQueueWait` | This actual input's selection admission to dequeue, including scheduling; successive samples measure how preceding work delays the next input. |

Physical sampling begins after the external AX action acknowledgement and can
miss the exact instant of a change. The receipt records observation bounds,
including read-start, read-end and receipt time. Missing evidence remains `null`,
never zero; without diagnostic navigation traces, queue and transaction-tail
metrics are unavailable. The first baseline is the existing fixture identity,
visibility and membership read. Subsequent baselines use earlier verified polls.
Their timestamps remain in the report so elapsed time between observations is
not silently presented as an exact mutation timestamp.

The comparator retains the original double-confirmation metric and adds
`selectionStages`. A stage receives a comparison delta only when all expected
matching samples are present for both donors. Actual feedback stays incomplete
until native visual measurement is supplied. Both code donors must include this
same measurement schema and exact-member acceptance fix: the acceptance-source
blob guard intentionally requires a new controlled baseline after these hooks
change. Historical comparisons retain their original metric and qualification.

`FOREIGN_ENGINE_PASS` proves only the stated candidate-engine foreign-window
sequence on the recorded host. `PRODUCT_R4_PASS` additionally requires actual
production R4 presses and physical readback. Exact-target results require
macOS build **26A428** and **SIP Enabled**. Another runner build or SIP Disabled may
provide useful mechanism evidence but does not satisfy that target. None of these
receipts automatically inserts a release qualification or changes the shipped
qualification table.

On the disposable GitHub runner only, an initial Mission Control preparation
block first triggers verified restoration. Fresh fixture processes are then
created and the normal production controller reads the actual desktop again.
If the ordinary native UUID has become available, this can proceed through the
same engine and R4 paths. An earlier preparation block does not override newer
physical evidence.

If the normal controller still reports `BLOCKED`, zero foreign writes, and
confirmed cleanup, a separate `--platform-only` invocation may exercise the
shipping `np_stage_*` bridge atoms against those same fresh fixtures. It records
the boot, display and raw numeric desktop identity; it never supplies an invented
ordinary UUID to the product. It creates one real hidden Space and independently
hides/returns A0 and B0 while checking the sibling and other app as bystanders.
`runtime/platform-result.json` and `platformForeignMechanism` preserve this
limited `PLATFORM_FOREIGN_PASS` separately. It does not prove the production
state machine, R4 interaction, native UUID qualification, or target SIP behavior,
and cannot promote `engine`, `R4ProductPath`, or `overall`. Unconfirmed cleanup
prevents later product/system-input experiments. This diagnostic is not an
interactive product backend or an automatic product fallback.

The historical `9509bd0` self-panel success is retained at
`engineering/verification/window-engine/single-version-26A428/11-formal-panel-cycle.json`.
The same series explicitly reports **zero foreign operations** where single-instance,
startup-only or overview admission prevented the foreign test. Those records are
`NOT_RUN`, not a WindowServer mechanism failure. This entry uses independent fixture
and controller identities to remove that unrelated admission dependency.

## CI

`.github/workflows/independent-stage.yml` runs on the independent development branch.
It compiles the candidate engine, source checks, full application with embedded
tools, cross-process fixture and native-decoupling diagnostic, then uploads the
candidate archive and original receipts. A source failure or an attempted behavior
failure fails the job. A missing runtime prerequisite is retained as `BLOCKED`,
so a green compile cannot be read as foreign-window or product acceptance.

Ordinary full and fast CI runs disable external Host stack sampling; the existing
native phase traces remain enabled. The manual `sample_fast_host` workflow input
can explicitly enable bounded stack sampling in the fast lane. Profiling runs
record that extra observation mode and may perturb queue/callback timing; their
short-sample latencies are not interchangeable with unsampled release results.

After the independent-window work, CI always collects the read-only native
Stage Manager inventory. Only positively confirmed cleanup permits the two
sequential native edge experiments (`AutoHide` and zero strip rows). Each has
its own fresh directory, fixture lifetime checks and preference/pointer/focus
restoration. `INCONCLUSIVE`, `NOT_RUN` and `REJECTED_RENDERER_SEPARATION` remain
native diagnostic outcomes; no result grants a route-A qualification.

Each push starts two lanes of the same workflow on separate runners. The `full`
lane performs the complete source/build/package/R4 chain. The shorter
`diagnostics` lane builds the actual Rust archive and all runtime tools, then
runs the controlled window and native diagnostics without waiting for a complete
product build. It supplies no product Host and leaves source, candidate and R4
statuses `NOT_RUN`. After the original-desktop platform mechanism and real
CIWorkspace cleanup were independently verified, this lane now uses the normal
workspace preparation path to give earlier feedback on the engine itself.
Explicit hosted-only `NEARPANE_HOSTED_PLATFORM_ONLY=1` remains available for
original-desktop mechanism diagnostics; it records that no preparation or
native desktop inputs ran and leaves the workspace unchanged. In either mode,
the normal controller runs first, and only a real blocked, zero-write, cleaned
receipt admits the separately labelled platform probe. Native edge experiments
still require independent engine/platform and fixture cleanup, plus verified
workspace cleanup or an explicit record that no preparation ran. They run only
in this lane. Run IDs and
artifact names include the lane; the two processes never share a desktop
session. A manual dispatch with `diagnostics_only: true` selects just the shorter
lane when that interface is available.

### Presented pending selection

Set `NEARPANE_R4_FEEDBACK_FRAMES=1` for a controlled single-display Release
switching run with navigation timing events enabled. The optional observer has
its own nonprompt screen-capture preflight. It starts beside the acceptance
Host, consumes complete ScreenCaptureKit display samples at up to 30 Hz and
writes only clock, geometry, input counters and detected border rows in
`product/feedback-frames.jsonl`. Capture reads the composited display at one
pixel per point in a 60-point-wide strip confined to the enrolled panel.
When every opening strip is covered, up to three subsequent group requests on the same panel can open short capture opportunities within 45 seconds. The receipt records the rejected layer and a coarse owner class. No pixels are retained.
Sampling stops if another window covers the strip or the panel no longer
contains it. The Host never waits for a frame before choosing or confirming a
group.

`product/selection-timing.json` joins the original AXPress receipt, group and
navigation job to the first observed pair of same-polarity 3-on/3-off edges
after admission. The preceding frame must have clean edges, the same Host
generation and panel geometry, and unchanged physical input counters. The
latency uses the upper end of the calibrated displayTime interval. The sampling
rate, stream startup and missed frames can make this upper bound later than
the first refresh showing the dashed outline. The observation covers a
whole-card group button spanning a vertical panel. Member buttons, overlapping
jobs, changed bounds, missing permissions or missing valid frames keep the
metric unavailable. Use matching observer settings for timing comparisons.

For a single hosted mixed-selection inventory investigation, set the optional
workflow input `capture_space_reads`. The observer records read-only catalog
numbers and monotonic intervals at admission, the shared-content lookup, stream
construction, starts and stops, and its return. Each stream group has its own
capture ID. `feedback-observer-exit.json` records the actual process wait and
exit before the independent Controller starts. Compare these records with the
original worker create/destroy IDs and the Controller's final two catalog reads.
An unreadable catalog remains null. The original exact inventory check and
presentation requirements still apply. These boundary reads only locate the
interval in which an ID appeared. They do not establish its owner.


### Mixed singleton and two-window Release measurements

The hosted `rapid-takeover` workflow runs the Release Host with
`--product-scenario rapidTakeover` on a disposable ordinary desktop. It presses
three original singleton groups through separate AX buttons. Both predecessors
must already be running when the next request arrives, finish unsuccessfully,
and preserve the successor's pending UUID. The final two physical reads must
match C's original window, foreground focus, frame and membership after all jobs
have ended.

With A and B held by the same original worker, the singleton fixture puts only
its confirmed C window into native fullscreen. The receipt joins the actual
fullscreen Space, hidden sidebar, original owner's takeover and two observations
of A and B back at home. It then exits fullscreen through C, closes the Host and
checks the original worker, released WAL, independent three-window readback,
fixture exits and restored desktop inventory. An incomplete arm keeps its raw
observations. `RAPID_TAKEOVER_OBSERVED` is a hosted engineering result.

The `mixed-selection-timing` dispatch runs the same three-cycle measurement with the external feedback observer disabled. Each feedback-presented clock remains unavailable; the timing and cleanup gates apply to the other observations. Both modes accept the same complete Release donor through `mixed_donor`.

The `mixed-selection` workflow builds one Release Host and runs
`--product-scenario mixedSelection --iterations 3 --no-host-sampling` with
the display observer enabled. The controller first records the original
ordinary Space inventory and the identities and frames of all three fixture windows.
The Host joins one window from each fixture process with the existing group
editor. Each cycle selects the held singleton, the held pair, and each exact
member of the visible pair through separate external AX actions. The Host
then splits the pair and returns all three windows. Setup and split actions
remain in the raw history and are excluded from the distributions.

`runtime/mixed-selection-timing.json` reports per-input visible members, focus
and timings, plus observed counts and missing reasons by selection. An exact
member change may have no visibility or membership change. Presented feedback
requires an actual correlated display frame. Completion requires the original
three windows and Space inventory to be independently read back after Host exit,
both fixture processes to exit on their quit commands, and hosted desktop cleanup.
The three available windows support a two-window group and an independent
singleton. The native yellow, lifecycle and larger-group cases retain their
own evidence requirements.


### Original-window visibility after native yellow

The disposable hosted `yellow-owner-visibility` arm runs the original guarded
ticket. After its refusal, the original window must still be minimized on its
home desktop, the same process must remain frontmost with a confirmed AX
no-value, and its own AppKit key and main windows must be nil. Both independent
observations precede a single call to the original window’s public
`NSWindow(NSScripting).setIsVisible(false)` in the owner fixture. If both new
reads prove the same state, the controller may clear AXMinimized once on the
retained, freshly rechecked original AX element. The engineering deadline is
three seconds and starts after the guarded ticket expires.

The arm records exact Dock tile counts when the Dock exposes the nonce-bearing
document title, alongside AX return codes, sender and receiver identity, current
desktop, bidirectional window membership, CG surface, original frame and
fixture key/main state. The fixture returns the retained original window and
the controller independently verifies all three original windows and the Space
inventory. No keys are posted. This measures the owner’s Standard Suite
setter on its own ordinary desktop. An application must separately implement
window scripting and grant automation access to expose this setter remotely.


The independent `yellow-home-hide` arm instead clears AXMinimized on the
original retained AX window while it belongs to the original home. It waits for
the same window to become CG-onscreen and the actual key window before a single
ordinary `NP_HIDE` into the original group slot. A previously parked sibling
keeps that exact slot occupied. The AX clear, ordinary HIDE and native
readback share one deadline. The arm records the intermediate onscreen
appearance as a product failure, the physical read bounds, and raw foreground,
focus and membership through the last in-budget observation. If the hidden
document retains AX focus, the independent marked F18 probe runs only after
the deadline and a fresh check of the enrolled receiver. All three original
windows must return and all created Spaces must be removed. Such a run grants
no retirement or product qualification.

### Staging the sealed R4 candidate for its first qualification

Run this from the clean source revision of the signed, stapled R4
candidate. Use a new profile name under an existing owner-only directory outside
the candidate and checkout.

```sh
NEARPANE_PUBLIC_PRESET=spaces-r4 python3 scripts/public-release.py qualification-stage \
  /path/to/sealed-output --profile /path/to/private-work/first-qualification
```

The tool reads the public P-256 pin and the catalog from the exact signed Host.
It stages the local Spaces archive through the official receipt, manifest,
signature and hash checks. It runs the original Host ABI refusal probe and the
installed worker's protocol self-test. The new profile contains
`qualification-stage.json`, the Host and worker arm64 CDHashes, the archive and
worker hashes, and a sibling installation receipt for the sealed module.

The stage receipt records `hostWorkerSession=NOT_RUN` and
`qualificationGranted=false`. The production worker requires the original
Developer ID Host at its canonical application path and authenticates its
direct parent and the profile-bound private pipe session. Use a controlled
system installation for that phase, preserving the daily installation. The old
`run-installed-stage.py` interactive entry binds build 90 and its reviewed
fixture identities. Its measurements exercise the Host-linked engine. An
observed R4 Host/module session and the required physical checks must precede
signing the measurement with the authority pinned in the candidate.

The hosted `yellow-original-raise` arm starts after a verified guarded refusal and the original ticket deadline. On the same minimized fixture window with no focused document it copies the advertised AX actions, performs `AXRaise` once only if present, and records the return code. Two later independent reads preserve both directions of home membership, the original AX object and frame, CG onscreen status, foreground PID/birth, AppKit key/main, exact Dock tile count and bystander readbacks. It sends no input. The run records an engineering observation only after the fixture and original desktop have been restored.

### Physical trackpad handoff on Mac17,3

`physical_gestures.py` observes the normal interactive Host. Use a dedicated console, one display, an existing adjacent ordinary desktop for desktop swipes, and an already-open R4 Host with scheduling available. The original desktop must have room for the three signed test documents and no other ordinary windows. Use a second-device terminal in the same login account for the instructions. The observer stays off the desktop. Bring System Settings up before enrollment to read the actual trackpad’s settings, then close it. Leave the three-/four-finger options and Dock preferences at their existing values.

#### Operator-owned adjacent desktops on the target Mac

`operator_desktops.py` uses the same signed read-only observer as the physical runner. It never creates, selects or removes a desktop, changes a preference, opens the installed daily Host, or accepts a synthetic gesture as input. Use a second-device terminal in the same login session. The paths below designate a fresh owner-only receipt directory, the already-verified observer and the exact isolated workspace generation. Run each phase on the target Mac.

1. Build the observer with `physical_gestures.py build-observer "$observer"`. Before the operator prepares desktops, run `operator_desktops.py begin "$loan" --observer "$observer"`. This records the original ordinary IDs, UUIDs, order, current desktop, display, native Stage Manager preference, boot and observer digest twice.
2. The operator uses Mission Control to add two adjacent ordinary desktops. Leave both empty and select either one. Keep existing desktops and trackpad settings. If native Stage Manager is active, the operator can temporarily turn it off for Nearpane scheduling and restore its original state after the measurement. Run `operator_desktops.py pair "$loan" --observer "$observer"`. It independently reconciles every original and both new identities, checks adjacency across all user-navigable Spaces and takes two scoped system occupancy censuses. A user window or unresolved member blocks enrollment.
3. Launch the exact signed independent workspace Host normally with `--background`. Run the physical command below with the original `--generation`, signed three-document `--fixture-kit`, pinned binary digest, verified `--observer` and the additional `--operator-desktops "$loan"`. Each horizontal case announces its one permitted neighbor and rechecks its emptiness. The operator selects a confirmed fixture card, follows the physical prompts on the actual pad and returns to the selected fixture desktop. Landing on a third desktop stops the case. The observer stays passive while the operator returns to the enrolled desktop for original-window and worker cleanup.
4. After both nonce-bound fixture apps have exited normally and the isolated Host has ended, run `operator_desktops.py release "$loan" --observer "$observer" --measurement "$result/result.json"`. It binds the measurement to the original Host, fixture nonce, same boot and desktop pair, checks every attachment's return, and rechecks both desktops are empty twice. Only after that receipt, the operator returns to the original desktop, removes the two personally created desktops through Mission Control and restores the original Stage Manager setting. Run `operator_desktops.py finish "$loan" --observer "$observer"` to compare the final inventory, current desktop, order and preference twice. An incomplete gesture remains incomplete even if both return phases pass. A missing return receipt leaves the desktops reserved for recovery.

Start the isolated workspace Host with its normal `--background` open intent so its management window does not cover the desktop. Keep the existing generation, desktop and system settings. The instrument first verifies this exact live Host's own Accessibility and Screen Recording log nonce. It resolves concrete enabled and hit-testable normal Spaces buttons against at least two current fixture groups by display, ordinary Space, PID, birth and window number. It also identifies a blank desktop region using the product's wallpaper hit test. The operator's selection prompt appears only once those observations coexist. A managed or additional ordinary window, missing card, stale group hint or missing permission leaves the gate incomplete. The observer sends no input events.

If a run stops before a worker starts, cleanup compares two independent original-window, frame, visibility and bidirectional membership reads against the original desktop. It also checks the identical visible roster, unchanged idle WAL and historical terminal workers, absence of new worker/Guardian processes and artifacts, same generation and preferences. Only then can the runner ask its own nonce-bound fixture children to exit. This return has a separate evidence mode and contributes no physical gesture result.

Prepare the read-only observer in advance so its actual process can retain its Accessibility permission. The measure step also checks the normal Host's own signed-Dock dispatch replies. Use a kit built from the current `fixture.m`; the optional sixth argument selects a number-only fixture receipt. An older kit rejects that argument before opening windows. The existing live `--fixture-config` option is for an independently held, idle fixture session.

```sh
python3 -B scripts/acceptance/independent-stage/physical_gestures.py build-observer /absolute/test-tools/GestureObserver
python3 -B scripts/acceptance/independent-stage/physical_gestures.py /absolute/new-private-evidence \
  --bundle /absolute/tested/Nearpane.app --pid HOST_PID --expected-host-sha256 TESTED_EXECUTABLE_SHA256 \
  --observer /absolute/test-tools/GestureObserver --fixture-kit /absolute/verified/kit \
  --trackpad bluetooth --generation /absolute/active/test/profile/generations/GENERATION_UUID
```

Use `--trackpad builtin` for the built-in device. The official alpha and independent workspace profiles must match their actual `profile-index.json`. A separately signed ad-hoc workspace additionally requires `--acceptance-identity` and the exact tested binary digest. Use the normally running Workspace-mode candidate or the signed release on a dedicated account. The automated full/mixed runner owns its fixture lifetime and cannot act as this operator session.

The operator chooses an actual group once. On each round, move the pointer to a known sidebar control or the uncovered desktop and wait for the start prompt. Perform the configured gesture, keep the new desktop or overview open until the return prompt, then use the trackpad to return. Confirm the physical action, finger count and visually observed interface only after the original selection and focus return. App Exposé requires the current app's window view. Mission Control requires the all-app overview. Their common machine witness is the Host's fresh signed-Dock overview reading. A desktop-switch trial requires an adjacent OS desktop and the unchanged original inventory.

Each case correlates the starting AX/WindowServer hit, the three original PID/birth/window identities, physical membership in both directions, preserved AX/CG frames, focus, and the original worker/WAL. During overview the Host must suspend dispatch. On another ordinary desktop its original windows must all have returned home. Use the Host's normal disable/return control when prompted at the end and keep the Host alive. The final check requires the original windows at home twice, a released WAL and the matching workers' terminal records from that same profile. The fixture kit's children quit only after return is proved. If return cannot be proved, the receipt identifies any still-live test children for recovery.

The observer emits no coordinates, document content, raw key/touch events or images. The numerical action/contact count comes from the operator's explicit confirmation. Four-finger observations are labeled with that setting. Missing AX/CG/Host readings, unconfirmed inputs, or preference drift keep the run incomplete. The result applies only to the pinned artifact, hardware and observed cases.

The separate hosted `yellow-parked-owner` arm uses a fresh process, nonce and desktop run. It first seals the original ordinary-HIDE evidence and exact post-deadline F18 receipt in `parked-owner-sealed-input.json`. Only then may the disposable owner set its own original, still-key NSWindow invisible once. The arm posts no further key, records forward and reverse hidden membership, original frame, AX focus, key/main, and untouched fixture counters, then reorders only the owner's retained document and requires engine return and all-window cleanup. This Cocoa operation is implemented only inside the disposable owner.

The `yellow-native-actions` lane runs both arms on one hosted machine, reusing the exact Rust archive. It starts the second, fresh-nonce fixture only after the first arm exits with verified cleanup. Each arm keeps its own receipts.

### Natural yellow handoff to the same application's visible sibling

Select the `natural-sibling` hosted lane for a single Release Host case. The read-only three-window baseline precedes the actual R4 selection of A0 and the product’s join-current command for A1. The Host independently verifies that A0 and A1 are visible, unobscured by each other and on their original desktop, A0 has focus, and B is held. The original fixture clicks A0’s standard yellow button exactly once. A1 receives no selection, activation or AX focus write during the handoff.

The Host records the exact original AX objects, the application's key/main state, both membership directions, the frame and the nonce-specific minimized Dock item. The runner requires natural A1 focus while A0 is still natively minimized before operation 14 starts. The single original HIDE_MINIMIZED and READBACK must succeed for the same intent and epoch. Two independent completed observations after READBACK must fit the original timeout. A0 must subsequently be absent from the Dock and belong to the product's held singleton with its original member UUID. A1 must retain its member in the original group. Only after that committed handoff, one marked F18 checks that A1 actually receives input, then the genuine held-group R4 button restores A0. The final result also checks the original worker generation, ledger, three original windows, initial Space inventory, fixture exits and hosted workspace return.

The receipt distinguishes the native yellow observation, the production retirement, the subsequent counted key and the actual R4 restore. Missing or late readings keep the case incomplete. This case does not qualify the last-visible-window route or change any production focus policy.

The hosted `yellow-dock-identity` arm inspects only the original minimized document's candidate Dock item. The fixture title locates the item. Two independent reads of the same Dock process and AX object must each prove one exact public AX relationship to the retained document (PID, birth and window number), plus advertised `AXPress`, before a single action is possible. Missing links, app-icon minimization, timeouts and partial effects keep their individual receipts. The arm sends no key or mouse events and leaves the user's Dock preferences intact.

The `yellow-dock-and-owner` lane reuses one hosted machine and one engine archive for two separate runs. The second run starts with new fixtures, a new nonce, a new Controller process and engine lease, and a visible key document on its verified home. It issues one ordinary HIDE, with zero native minimize or clear-min requests. If that alone releases key status twice, the run records it without input. If the hidden document retains key and receives the tagged F18 after the deadline, the independent owner-only experiment starts after sealing the exact delivery. A failed first observation remains failed. Its verified full cleanup is required before the second setup can run.


The `last-visible-yellow` lane uses the same Release Host yellow-button and
restoration path as full. It selects only A0, checks the original singleton
bindings and held A1/B windows, then asks the original fixture to press its yellow
button once. The independent sampler records the original owner's raw AX focus
and the actual foreground PID/birth. No input is sent to the new foreground.
The result binds the original AX notice, HIDE_MINIMIZED and READBACK, two physical
samples, the original held card press, the worker's terminal and all three original
home windows. A missing operation is preserved with the Host's rejection. The
application-icon Dock setting and an observed standalone tile have separate receipts.

For the engineering A→B→C takeover on the target Mac, use the same enrolled pair, observer, donor, sealed acceptance reference, revision and archive as the mixed run below. Pass `--scenario rapidTakeover` to both `operator_mixed.py check` and `operator_mixed.py measure`, using a fresh private output. The three ordinary R4 AX presses and the final fixture's native full-screen transition share the original five HID counters. The run records the original worker exit, two home reads and the empty desktop pair. The operator's final desktop restoration remains in `operator_desktops.py finish`. Each rapid and mixed attempt must return before another attachment can use the pair.

This command measures the pinned ad-hoc acceptance copy and sets `qualificationGranted=false`. The installed Developer ID candidate requires its own signed product cohort and installed module worker. `qualification-stage` alone stages that module. Delivery evidence must come from the actual authorized Host, including its original PID/birth, CDHash, module bytes and complete return.

For one physical console interval, `operator_mixed.py check` verifies the exact
Release donor, independently sealed acceptance copy, archive and observer before
launch. `measure` enrolls the operator's same empty pair. It checks the ordinary
desktop and HID counters after kit preparation and again before the isolated Host
starts. The normal mixed runner records three cycles and correlated display
feedback. Its harness signs an engineering copy, even when the donor has a
Developer ID signature. The receipts record both hashes and signatures. A formal
same-signed-Host upgrade or qualification has its own gates.

The same two operator desktops stay in place for the subsequent physical-gesture
session. A prior measurement attachment must have its original profile/worker
terminal, independent three-window and Space return, both fixture exits and a
second empty-pair reading before gesture enrollment or release. The daily
installed Host is not required. Neither stage creates the operator desktops.
The public R4 lifecycle gate replays the original full, crash and restarted lifecycle records. In the observation packet, bind `walLeasesGuardian` to `product-with-lifecycle.json`, `originalHostExited` to `product-crash/host-crash-result.json`, `originalWorkerReturned` to `product-crash/after-crash.json`, and `sameLedgerRestart` to `product-crash/restart-result.json`. Bind `arrivalBeforeNextClick`, `newWindowClosed`, and `fixtureExited` to `product-crash/restart-product-result.json`, and `createdSpaceCleanup` to the matching `product-crash/after-restart-<index>.json`. Also index the three original workers’ lifecycle JSON and terminal JSONL files, the original held `ledger-before-crash.json`, and the two separately captured `after-normal-released-wal.json` and `after-restart-released-wal.json`. Include the SHA-256 of each raw file in the acceptance manifest. The original profile inode, held ledger digest, Host and worker generations, two independent frame and membership reads, actual window closure and original fixture exit are checked together. The public gate requires the installed module worker and production Host CDHash. An engineering full run retains its own results.

The signed public sidebar pressure measurement uses four fresh product enrollments. Run
`signed_cohort.py` with the standard candidate, signed kit, operator desktop receipt,
observer and kit digest and choose one of `sidebarPressureLeft`, `sidebarPressureRight`,
`sidebarPressureTop` or `sidebarPressureBottom` per session. Keep the sealed candidate
directory's catalogued Riftlet archive alongside its Spaces archive.

The original three-window selection establishes the installed worker and the real
file-only tray. The supervisor reads the released worker and all three home windows
before either fixture changes its document population. It then drives 0, 3, 8 and 0
actual visible documents and restores the original three. The five disposable
documents appear only in the read-only group projection after window dispatch has
shut down. A real inner scrollbar and the next AX/CG observation establish overflow.
An unsupported scrollbar leaves the run incomplete.

After all four sessions return, run `signed_sidebar_pressure.py --candidate CANDIDATE
--session LEFT --session RIGHT --session TOP --session BOTTOM --output FRESH` with the
R4 preset. Its `public-pressure-edges.json` contains the installed public observations.
The full release gate also consumes the separately indexed signed full-product selection original (the same packet used for exact-focus qualification), module-management preset, visible/held geometry and physical gestures; unpublished voice and Notes remain covered by their engineering tests.


The separate `--product-scenario nativeSplitCancel` uses new disposable fixtures with their own nonce and the same `nativeSplitHost` executable and configuration entry. Its external helper declines the single pair request before posting any input. The Host then calls its existing original-picker cancellation route. Both fixtures reject ordinary fullscreen toggles in this arm. The evaluator requires an issued cancellation bound to the original tile, two source returns, the enrolled three windows and worker return, both fixture exits, the original desktop inventory, and zero Host exit requests for a fullscreen toggle. The Host’s original pair scenario reports the explicit `independentFixtureRequestedCancel` refusal and exits 1. The independent receipt can report `nativeSplitCancel=PASS` and `NATIVE_SPLIT_CANCEL_OBSERVED` only after the actual cancellation and cleanup. Pair qualification remains separate.
