# Capture ownership and screen order: target source verification

Base: `e2faba34f41b2968602ae622706f3ea4f570121c`. These are isolated Mac source
checks, not real-window acceptance or a release qualification.

## Exact final source

`ci.receipt.json` records the repository test wrapper, original R4 CI filter
expanded to include all SpaceInventory and OverviewWindowOrder tests, elapsed
time, and SHA-256 for all **20 changed source/test/script files before and after**.
All hashes were also checked against the files being committed.

The final original `ci.xml` contains **417 test cases: 416 pass, one existing
skip, zero failures/errors**. Runtime was 25.065 seconds including incremental
compilation. New coverage exercises the production stream Lifetime, real
capture drain ownership, failure/cancellation/nested release, multiple gallery
owners, observer/foreground admission, isolated preview reads, actual screen
rank, and the stale idle observer race. The session scheduling fixture requires
an actual MainActor handshake and fails immediately if the native query runs
on that actor; it no longer confuses a synthetic two-second deadline with
product latency. Product native budgets are unchanged.

## Negative regression

Only `CurrentDesktopWindows.swift` was temporarily replaced with the original
production file from `e2faba34`; the same new test then exercised both fresh-
read outcomes. Both cases failed the actual `race.revocations == 0` assertions,
not a compiler error or timeout. `idle-baseline.xml` and the original receipt
preserve that result. A `finally` restored the exact patched bytes, verified by
the receipt. The final full filter above passes with the restored/new source.

## Original failed attempts retained

- The first direct `swift test` invocation did not use the repository wrapper
  and failed to link the configured Rust archive. No test ran. The correct
  wrapper prepares that archive and uses the required CLT native test runner.
- The first wrapper compile caught two new fixture errors: a mutable capture
  in a Sendable lock closure and a complex `#require(submit { ... })` macro.
  The fixes make the captured value immutable and unwrap a separately computed
  token. Neither change alters a production behavior or assertion.

Original receipts and bounded, explicitly labelled source-line excerpts retain
those failures. Each excerpt records the full original log SHA-256 and exact
one-based line intervals. `files.sha256` checks the saved raw receipt bytes;
these excerpts are not represented as full logs.

## Native limits and next check

The tests did not launch a product candidate, change Mission Control, move a
user window, alter TCC/Stage Manager, or touch the installed application. Source
validation does not establish disappearance of native sharing helper windows,
actual merged-group ordering, yellow-button routing or physical shutdown
return. The next exact-commit CI must measure those paths, capture stop/resume
frequency and preview delivery. No performance gain or merge/release
qualification is granted here.
