# Complete on-screen number reads — target validation

Base: `bfbef9102d5edd5fe235aa8aff0b8afa49200240`. Six changed source/test/helper
files match `ci.receipt.json` before and after the isolated target run.

- Swift `SpaceInventory|DesktopOverviewReader`: **25 cases pass**, zero
  failures/errors/skips; includes ordered/fresh/empty and malformed list cases.
- The unchanged macOS desktop was read 30 times with old description-ID lists
  before and after the new raw-ID list: **30 stable samples, zero unavailable,
  zero order mismatches**. No focus, window or Space writes. The exact small
  native probe and its original JSON are retained.
- The new C helper and Mission Control stable-transition tool compile with the
  existing build recipe; both exits are zero. The preparation tool was not run
  on the user's desktop.
- Eight comparison parser/cleanup tests run in Linux. Actual original 814 FULL
  input produces ten samples, ordinary median1524.088020833ms, original
  nearest-rank p50=1490.056458333ms, and passes the comparison cleanup gate.

Original target logs are losslessly compressed; receipts/XML remain unchanged.
The new C query has the same on-screen scope, including desktop elements, and
preserves returned order. Only number consumers change; all full metadata and
physical checks remain. This source/native-read validation is not a switch
benchmark or product pass. Controlled Release ABBA must provide actual E2E
measurements; cleanup failure stops the next run without overwriting failure.
