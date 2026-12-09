# Task completion: native accessibility action comparison

## Diagnostic result

The clean, Developer ID signed Release diagnostic at `42fdd2f7` preserves the original default Button operation. On the same seven-task synthetic profile, one AXPress was issued in each of three conditions: no editor focus, another task editor focused, and the target editor focused. **All three returned -25200; each completed exactly one action and one persistent completion flip.** The earlier acf4177 no-focus success remains in its original receipt; focus is therefore not a required trigger.

The action logs show one begin/end pair, one text revision increment, and the expected live-model completion change. Marked text was false. The first responder remained the same throughout each action, no row disappeared, and the later row completion/revision publications followed the completed operation. These observations do not identify an internal SwiftUI/AppKit error source.

The signed candidate and source identities, complete per-action raw receipt, and diagnostic events are in [task-accessibility-action.json](task-accessibility-action.json). The candidate exited normally. The ordinary daily application was not changed.

## Explicit SwiftUI default action — failed comparison

[eaad727881b49d3b6f35669556050968d1be4fe0](https://github.com/haohongfei2001-png/nearpane/commit/eaad727881b49d3b6f35669556050968d1be4fe0), based on the current e1180795 IME implementation, changes only TaskBoardCard. Button and explicit default accessibilityAction invoke the same completion method. It keeps the existing marked-text completion and live-record lookup, with no delay, focus reset, diagnostic code, or driver error suppression.

The clean signed comparison is now complete. **The explicit SwiftUI default action did not fix the defect:** eaad727 returned -25200 in all three matched conditions. Each operation still flipped only the target completion state, preserved the other six task records, and remained stable at a 400 ms readback. A separate physical click also flipped once. This change is rejected for integration; it will not be extended to search controls.

The unmodified e118 Release baseline also returned -25200 in all three conditions. Each source started from an independent complete clone of the same seven-task fixture, including its journal (primary file SHA256 `955e26aeb4cf9927b0dbe83a1e30a0ad0889591ba9f37b0eeb1b57f738dce17e`). The e118 executable SHA256 is `f9c8541362421f05f34351b1b34ddce97472840f11762e42065dd7053a83b11b`; it exited normally at 2026-12-09T07:07:51Z. The unsuccessful eaad executable SHA256 is `4e0ac2ebc375f67ea0bc9005376e13fb4c0b6de3b920ba859512db86d10a5814`; it exited normally at 07:10:17Z.

The next bounded comparison is [cdc013971bf3830ed25387a6d0be4230ed73381b](https://github.com/haohongfei2001-png/nearpane/commit/cdc013971bf3830ed25387a6d0be4230ed73381b), also directly based on e118. Only this completion control uses a standard AppKit NSButton through NSViewRepresentable, with the original 24×28 point hit area, 15 point symbol, accessibility identifier/label, and business operation. It does not override accessibilityPerformPress, reset focus, delay the action, or mask client errors. **Native validation remains pending.**

## Boundaries

- The separate acf4177 [task focus receipt](tasks-toggle-focus-acf4177.json) and [search navigation receipt](notebook-search-navigation-acf4177.json) are retained. Search navigation actually selected all expected matches; its erroneous AX return is a separate action-interface defect.
- Diagnostic synchronous JSON output may perturb timing. Its duration is not evidence about normal product performance.
- Python client monotonic time and Swift DispatchTime have different epochs in these receipts. Only compare durations inside one clock domain; do not infer cross-process ordering from their raw numeric values.
