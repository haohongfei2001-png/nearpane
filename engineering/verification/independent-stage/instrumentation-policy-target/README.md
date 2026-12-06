# Same-code diagnostic trace overhead measurement

The four Python files are pinned in verification.json. Original35 parser,
comparison and lifecycle tests pass before editing; all40 pass after editing.
The root rerun log is preserved. Product Swift/Rust sources are unchanged.

A separate explicit instrumentation comparison uses one clean revision and one
identical sealed complete Release donor (same canonical path, Host, worker and
Info hashes) in fixed diagnostic/production/production/diagnostic order. Only
NP_SPACES_LAUNCH_TRACE and NP_SPACES_TOPOLOGY_TRACE differ: production removes
both keys entirely, including inherited zero values. Host sampling is disabled.
The summary records the actual environment passed by the parent, not a separate
Host acknowledgment. Ordinary code comparison still requires different source
revisions under the same diagnostic policy.

All original real inputs, double physical confirmations, settlement, three
original-window returns, exact worker terminal cleanup, empty WAL and fixture
cleanup gates are unchanged. Failure and mismatched policy records prevent a
complete comparison. Unconditional worker terminal persistence remains enabled.
Results can measure diagnostic overhead only, never source-code speedup or
formal product qualification. The new explicit workflow request runs only this
measurement; the preceding product commit retains its own FAST/FULL run.
