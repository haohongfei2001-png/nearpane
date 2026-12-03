# Paused-seek recovery: source validation

Source `a8809d239151a5c3748fd63b2e9f48a4af216b87` was built and tested on the
authorized Mac in the separate detached worktree
`/private/tmp/nearpane-paused-seek-recovery-_psazejv/checkout`.
The main checkout, signed c5 application, installed modules, player processes
and GUI were not changed by this validation.

The repository's normal command was used:

```sh
bash scripts/test.sh --no-parallel --filter 'PausedSeekRecoveryTests|NativeBridgeCacheTests'
```

The first attempt stopped at the existing Rust-toolchain gate because Cargo was
not on this terminal's PATH. `focused-result.json` preserves that original
exit-1 result. The subsequent run used the existing portable Rust 1.88 toolchain
without installing another toolchain or weakening the gate. Dependency caches
were copied into the separate worktree; all build outputs remained there.

**Result:** complete SwiftPM source build/link succeeded in 696.49 seconds;
the selected **6 tests in 2 suites passed in 2.987 seconds**, exit 0. The native
Testing library reports version 2084 and target `arm64e-apple-macos14.0`.
The build includes existing warnings; this record does not claim a warning-free
repository or that unselected test suites ran.

`PausedSeekRecoveryTests` runs the production controller with synthetic external
player I/O and no real playback. It covers a successful compensating pause that
still reports the original seek failure; ordinary paused/playing seeks without
extra pause; one failed pause without command retries; native track-guard
rejection; and ten source/track/process/stop/cancel cases suspended either at the
fresh read or just before native dispatch. The last group uses the same
revocable permit as production.

`NativeBridgeCacheTests` compiles and executes the actual Objective-C bridge in
a child process with controlled provider substitutions. Its fourteen checks
include exact track rejection, kernel-birth change, one explicit pause without
play/toggle, and revocation during the final track read. This is actual native
source execution with fixture providers, not a real Music or QQ command.

## Original files and scope

| Archived file | SHA-256 | Nature |
| --- | --- | --- |
| `focused-result-r3.json` | `e5e263b69a7c3250c7daa32a10914350733b30b8a3dda96d0c2f0d585304d0f2` | Original successful result JSON, unchanged bytes |
| `focused-result.json` | `571ee1ee7dba3140ec8af34d5134da0455765e35a533c36e429721f51d578641` | Original initial environment-gate failure JSON, unchanged bytes |
| `focused-test-summary.txt` | `7ccf78d0525daedc57a2a7422ab5538be39624d01de22dba2f1fc4cb235ee5d7` | Verbatim tail beginning at the test run; an excerpt, not the complete build log |

The complete original log remains at
`/private/tmp/nearpane-paused-seek-recovery-_psazejv/focused-tests-r3.log`,
SHA-256 `222cdb4cc1449f5e0a00762c96a3aea90acf2759518a9b85f7e9f00759387cfc`.

This qualifies the scoped source regression only. A newly signed candidate must
still undergo the actual paused seek/independent player readback. It does not
rewrite the original c5/107 seek failure, qualify a new package, or establish a
release decision. The current-session scripts retain their original bytes.
