# 105 / c5190db — feedback observation failure

**HOLD. Original FAIL retained; this is not release qualification.**

Source: `c5190db78b9a28c0df351dbe742332e803e84868`.

The actual Mac Core run stopped at `02-empty-feedback-separated-layout`. The original WindowServer PNG is 480 × 584 pixels: the panel grew from 252 to 292 pt, its screenshot viewport remained 52 pt, and the feedback occupies a separate visible row beneath complete camera/file controls. The required semantic feedback frame was not observed; the original assertion remains FAIL.

The single separate owned-window probe compiled and exited successfully, ran once for 2.55 seconds, and issued no input or profile writes. The copied in-process collector returned 12 AppKit nodes before and after feedback appeared, with no `tray-action-feedback` or SwiftUI semantic text node. This establishes an observation gap; it does not prove identifier overriding, a coordinate-system defect, or successful product input.

All five receipt/image files are original bytes. The probe is a diagnostic fixture, not the production Host or a replacement for the failed native run. No failure was rewritten as PASS.

The successor native check derives its separate feedback area from the actual AppKit clip and measured window growth, checks the original interior pixels away from material edges, and retains physical entry/cancel plus history-anchor assertions. The exact message and appearance require review of the unmodified PNG. This avoids treating an unavailable SwiftUI AX node as a product layout failure; no production test marker is added. These new assertions still require a fresh native run.
