# Common switching measurement and exact front-focus diagnostics

Tested base: `cdf4379c312a00f5598481100b859e7a33b3486d`.
The two pending performance changes were removed from the isolated Mac before
this check. Its receipt verifies **23 source pins before and after** compilation:
the preceding native/minimization implementation plus two focus diagnostic
files and two measurement/configuration files. This is the common baseline;
it does not include the pending session batching or final-health yield change.
The Mac manifest retains the parent's `run.py` driver, which `scripts/test.sh`
does not execute. The four updated Python runner/comparison files are pinned
and tested separately in `python-unittest.receipt.json`; that receipt covers
their published versions. The compiled Swift/native source pins match the
common baseline.

## Verification performed

- Mac focus/configuration target: **18 testcases, all passing**.
- Mac linked R4 filter: **430 testcases, 429 pass, one existing skip**, no
  failures or errors. The native archive is the previously validated worker.
- Existing Python comparison, runner and evaluator suites: **35 tests pass**.
  The original command, exit status, stdout/stderr and source pins are retained.
- The new terminal-cleanup parser also checks the original cdf FAST and FULL
  artifacts: their exact worker records and empty WALs pass. Their original
  product failures and six/two successful prefixes remain unchanged.

`ci.receipt.json`, `target.xml` and `full.xml` are original complete Mac
receipts. Bounded log excerpts preserve full-source hashes and one-based source
ranges. The Python parser-validation script and receipts record the original
artifact paths used; they do not generate or substitute a product result.

## Measurement scope and qualification

The optional `productScenario` defaults to `full`. Its explicit `switching`
value runs the original singleton cycle (ten external R4 inputs at three
iterations), with the same double physical confirmations, click cadence and
original final settlement. It then enters the same production shutdown and
double confirmation that all three original windows have returned with their
frames and home Spaces. Only successful cleanup yields `MEASUREMENT_COMPLETE`.
The full-product pass flag is not set and `qualificationGranted` stays false.

The measurement omits later merge/split, minimize, gestures and lifecycle
exercises and reports them as not run. The default full scenario, formal
evaluator and formal runner exit gate retain their existing requirements.
The separate comparison command returns success only for a complete comparable
measurement; it does not qualify the product or a release.

Both comparison donors must have the same Swift measurement source blob,
sealed complete Release bundles and exact clean source pins. The runner/boot,
fixture conditions and scenario must match. Every run still requires original
engine cleanup, production release, double physical return, fixture/workspace
cleanup and empty persisted WALs. The additional worker check verifies each
record's last complete terminal line, exact nonce, worker and Host PID/birth,
successful status, zero ownership, drained pending work and destroyed engine.
A failed or unknown cleanup prevents the next ABBA run.

## Front-focus observability

The cdf FAST refusal occurs in the existing 0.9-second application-front wait,
before the failing selection reaches AXRaise. Previously `try?` erased the
distinction between an old Workspace PID and failed AX/process continuity.

`stageCurrentWindowFocus` now emits one bounded summary per focus attempt:
actual setter/raise results and duration, wait attempts/duration, and the
already-read Workspace PID, AX error, owner PID, process birth and continuity
facts. The first, last and last-rejected reads are retained rather than logging
every poll. The default callback is nil. No native query, timeout extension,
activation retry, identity fallback or changed short-circuit is introduced.

These are source and parser validations. Native switching speed, the actual
screen-topology difference, yellow routing and full product qualification
remain to be established by subsequent native runs.
