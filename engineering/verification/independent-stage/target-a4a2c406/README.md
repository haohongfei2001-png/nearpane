# Target Mac source pass; runtime desktop-scope block

Revision: `a4a2c4060f98ccb6bc7152e6a51a20ae5781e34c` (PR #16).
The isolated checkout and candidate were tested on macOS 27.0, kernel build
`26A428`, arm64, with SIP enabled. The existing installed Nearpane and the user's
working checkout were not replaced. No desktop configuration or TCC setting was
changed for this run.

## Completed checks

- Full independent-stage source gate: PASS. Swift: 316 passed, one existing skip
  (317 test functions across 52 suites); Rust: 188 passed.
- Native departure identity self-test: 28 assertions passed; its counters report
  zero window writes and zero global enumerations. Other source checks remain in
  the original `source-summary.json`.
- Foundation debug candidate build and signing completed successfully.

## Runtime result

The runtime runner used three requested iterations, the exact revision's built
candidate, and disabled diagnostic host sampling. This desktop had two connected
displays. The engine returned `BLOCKED / ordinaryCurrentDesktopCountNotOne`
before enrollment, with zero engine window-write attempts. The product returned
`BLOCKED / fixtureGroupsNotReady`, with zero actual R4 inputs and
`dispatchAttempted=false`. Its last readiness receipt reported AX trusted and an
ordinary signed-Dock observation, but no available desktop snapshot or fixture
groups. This is not a permission failure and does not verify the R4 write path.

Both original receipts report `cleanup=true`. The product recorded two external
physical observations confirming fixture windows on their original desktops with
preserved frames; its shutdown release returned true. Both fixture processes then
quit through their own fixture command.

No single-display assumption was bypassed to obtain a pass. This target run does
not grant exact-target window-server qualification, latency acceptance, or release
qualification. The separate cloud runs must be read on their own evidence.

## Original evidence

`source-summary.json`, `source-swift.xml`, `runtime-engine-result.json`, and
`runtime-product-result.json` are byte-for-byte copies of the original receipts.
`files.json` records their byte counts and SHA-256 hashes. No desktop screenshot
or personal window content is included.
