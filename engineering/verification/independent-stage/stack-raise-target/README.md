# Stage raise / reselect stack — target source verification

Base: `814dfc81ca9a92badca321d41152ad21aae995e7`. The preserved unfinished patch
was recovered without changing its four source/test files. On continuation,
all four target files still matched the hashes in `ci.receipt.json`; the local
publication source has the same hashes. The isolated checkout was used only
for compilation and source tests, not a user desktop scheduling experiment.

| Run | Exact scope | Original result |
| --- | --- | --- |
| `baseline` | Original production coordinator plus the new visible/focused reselect test | exit1; displaced stack case throws `.incomplete`; intact stack case passes |
| `ci` | Original CI filter with the new test, exact four-file patch | exit0; 394 cases, 393 pass, one skip, zero failure/error |

The regression first commits the group layouts through activation before
displacing its compositor order. It checks correct target focus/raise order,
unchanged visibility and frames, intact leases/WAL, release restoration, and
zero writes/identical journal bytes for the already-correct stack case.

The original command, elapsed build/test time and all source/log/XML hashes are
in each receipt. Elapsed test time is not switch latency. Logs are losslessly
gzip-compressed; XML and receipts retain original bytes. The continuation
verified raw file hashes against receipts before publication. This is Core
regression plus native module compilation, not real WindowServer qualification.
The pending CI must still establish the real AX raise and merged-group result.
