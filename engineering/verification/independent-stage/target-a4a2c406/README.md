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
displays. The direct acceptance Controller returned
`BLOCKED / ordinaryCurrentDesktopCountNotOne` before creating the engine or
enrolling windows, with zero engine window-write attempts. Its scope selector
counts current ordinary Spaces across all displays and requires a global count
of one. The receipt's `ordinaryHome` is the last scanned entry, not an established
engine binding. Production topology and Host catalogs already distinguish
display identities; this Controller result alone does not establish a production
multi-display limitation. The product returned
`BLOCKED / fixtureGroupsNotReady`, with zero actual R4 inputs and
`dispatchAttempted=false`. Its last readiness receipt reported AX trusted and an
ordinary signed-Dock observation, but no available desktop snapshot or fixture
groups. Its original trace records `systemManagesWindows=true`; R4 was never
opened and no desktop-reader observation started. `StageManagerPreference`
requires a positively disabled native Stage Manager before granting dispatch.
A later read-only `defaults read com.apple.WindowManager GloballyEnabled`
returned `1`, consistent with that ownership refusal. An ordinary Dock observation
does not prove that native Stage Manager is disabled. This is not an AX permission
failure and does not verify the R4 write path.

The product acceptance entry also uses the first screen/first sampled display
instead of positively locating the fixtures' home display. That separate latent
multi-display assumption did not cause this run's absent snapshot, because the
native Stage Manager ownership gate stopped R4 earlier. Neither assumption was
changed in the Dock enqueue repair, and native Stage Manager was not disabled to
make this run pass.

Both original receipts report `cleanup=true`. The product recorded two external
physical observations confirming fixture windows on their original desktops with
preserved frames; its shutdown release returned true. Both fixture processes then
quit through their own fixture command.

No Controller scope or system-ownership condition was bypassed to obtain a pass. This target run does
not grant exact-target window-server qualification, latency acceptance, or release
qualification. The separate cloud runs must be read on their own evidence.

## Original evidence

`source-summary.json`, `source-swift.xml`, `runtime-engine-result.json`, and
`runtime-product-result.json` are byte-for-byte copies of the original receipts.
`files.json` records their byte counts and SHA-256 hashes. No desktop screenshot
or personal window content is included.
