# Screenshot experience: reported failures and current acceptance scope

The owner confirmed four failures: continuous capture flicker, draft-attachment permission recovery, screenshot/camera ordering, and history scroll/layout instability. These reported behaviors are sufficient to guide the repair; the earlier four screenshot originals are not a development or acceptance prerequisite (owner instruction, 2026-12-02).

The three attached Design Atlas pages are design references, not runtime evidence. No synthetic screenshot is treated as product acceptance.

## Verified checkpoint — 2026-12-02

At the start of this continuation, both local and PR #40 HEAD were `d00cd44d0f21c76f5ebae9e8191e76d421df3d5b`. The previous edits were uncommitted and the last focused test had a compile error (`anchorSlot` not in scope). Earlier claims that these edits had been committed/pushed and tests had passed were incorrect.

This continuation fixes the existing branch only. New signed-candidate screen recordings, visible controls, actual native input and resulting saved/attached content will establish the acceptance evidence. Source tests, signature/notarization, installed-product behavior and public distribution remain distinct results, each bound to the exact source and artifact.

Physical trackpad feel requires actual physical input; generated scroll events can validate native scrolling behavior but cannot be labeled a physical-touchpad pass. The current public version remains 105 until the candidate meets the release gates.

## Source repair verification

The final affected regression run passed **55 tests in 4 suites**, including native collection-view anchor/viewport checks, continuous capture/cancel state and the existing attachment permission lifecycle cases. See `source-regression-20261202.log`. An earlier run failed because a prior edit asserted the brand name in the attachment guidance; the final test instead checks the actual attachment/settings recovery instruction and retains the independent-feedback assertions.

The retained screenshot identity is now preserved across arrivals, expiry and no-op redraws. No-op updates do not reset the scroll position or remove the capture clamp. Latest-content inserts use native collection animation; history updates restore their anchor synchronously. Empty latest content remains one row and entering history expands it as needed. Feedback stays in its independent row and cannot cover the cancel control.

Capture completion restores the existing selection panels without repeatedly ordering/keying them; initial presentation remains intact. The existing full-screen exposure refresh path is preserved. Browser authorization can always be checked or requested explicitly, without treating a saved Nearpane preference or an uncompleted target Task as proof of system/JavaScript permission.

These are source-level results only; final signed-product evidence follows separately.
