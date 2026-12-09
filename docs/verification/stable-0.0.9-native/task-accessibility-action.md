# Task completion: native accessibility action comparison

## Diagnostic result

The clean, Developer ID signed Release diagnostic at `42fdd2f7` preserves the original default Button operation. On the same seven-task synthetic profile, one AXPress was issued in each of three conditions: no editor focus, another task editor focused, and the target editor focused. **All three returned -25200; each completed exactly one action and one persistent completion flip.** The earlier acf4177 no-focus success remains in its original receipt; focus is therefore not a required trigger.

The action logs show one begin/end pair, one text revision increment, and the expected live-model completion change. Marked text was false. The first responder remained the same throughout each action, no row disappeared, and the later row completion/revision publications followed the completed operation. These observations do not identify an internal SwiftUI/AppKit error source.

The signed candidate and source identities, complete per-action raw receipt, and diagnostic events are in [task-accessibility-action.json](task-accessibility-action.json). The candidate exited normally. The ordinary daily application was not changed.

## Explicit SwiftUI default action — failed comparison

[eaad727881b49d3b6f35669556050968d1be4fe0](https://github.com/haohongfei2001-png/nearpane/commit/eaad727881b49d3b6f35669556050968d1be4fe0), based on the current e1180795 IME implementation, changes only TaskBoardCard. Button and explicit default accessibilityAction invoke the same completion method. It keeps the existing marked-text completion and live-record lookup, with no delay, focus reset, diagnostic code, or driver error suppression.

The clean signed comparison is now complete. **The explicit SwiftUI default action did not fix the defect:** eaad727 returned -25200 in all three matched conditions. Each operation still flipped only the target completion state, preserved the other six task records, and remained stable at a 400 ms readback. A separate physical click also flipped once. This change is rejected for integration; it will not be extended to search controls.

The unmodified e118 Release baseline also returned -25200 in all three conditions. Each source started from an independent complete clone of the same seven-task fixture, including its journal (primary file SHA256 `955e26aeb4cf9927b0dbe83a1e30a0ad0889591ba9f37b0eeb1b57f738dce17e`). The e118 executable SHA256 is `f9c8541362421f05f34351b1b34ddce97472840f11762e42065dd7053a83b11b`; it exited normally at 2026-12-09T07:07:51Z. The unsuccessful eaad executable SHA256 is `4e0ac2ebc375f67ea0bc9005376e13fb4c0b6de3b920ba859512db86d10a5814`; it exited normally at 07:10:17Z.

The next bounded comparison is [cdc013971bf3830ed25387a6d0be4230ed73381b](https://github.com/haohongfei2001-png/nearpane/commit/cdc013971bf3830ed25387a6d0be4230ed73381b), also directly based on e118. Only this completion control uses a standard AppKit NSButton through NSViewRepresentable, with the original 24×28 point hit area, 15 point symbol, accessibility identifier/label, and business operation. It does not override accessibilityPerformPress, reset focus, delay the action, or mask client errors. **This standard native button also failed:** all three AX conditions returned -25200 while each changed only the target state, and the physical click passed. The signed executable SHA256 was `0003b6bff642bef709008022d9cf2eea6d623e6e9aa4190c4c93b8f7cecf292a`; normal exit was 2026-12-09T07:17:42Z. This replacement is rejected for integration. A diagnostic child dfe192f now records the unmodified public superclass returns and actual native/AX element identities before choosing another production change.

## Public native return boundary

The signed diagnostic child `dfe192f` completed the same three conditions and a physical click. Each AX request reached `accessibilityPerformPress`, then one `sendAction` and one target action. The target changed the model once; **super.sendAction returned true, while super.accessibilityPerformPress subsequently returned false**. The client received -25200.

Across each operation the native button, cell, window, superview, accessibility parent, and first responder retained the same identities. No dismantle occurred. The original external AX reference remained readable immediately after return and 150 ms later; a fresh lookup compared equal, including parent and window. The app was active and the control remained enabled and visible. These data reject target replacement/invalidation as the explanation for this observed path. They do not identify AppKit's private implementation branch.

[task-ax-native-dfe192f.jsonl](task-ax-native-dfe192f.jsonl) retains all 253 native events, including creation and normal quit, without notebook text. The combined JSON contains the full external reference observations and each action's relevant native trace. Shutdown detachment events occur after the completed cases and are not action-time invalidations.

The next bounded production candidate is [103dfb7494e8651d952c653c101d7b3f792a2be3](https://github.com/haohongfei2001-png/nearpane/commit/103dfb7494e8651d952c653c101d7b3f792a2be3). Its public accessibility method executes the common semantic operation once and returns its actual model-acceptance Bool. Disabled or unconfigured controls reject without dispatch; rejected model operations return false. Normal NSButton mouse/keyboard dispatch invokes the same operation, with no superclass press call, unconditional success, retry, focus reset, or delay. Only Task completion uses it at this stage. The uninstrumented, clean Developer ID signed Release **passed all three external AX conditions and one real HID click**. Every AX call returned 0; every operation flipped exactly the target once, left the other six records and task body unchanged, and remained stable after 400 ms. Focus was unchanged before and after all four operations. The native frame remained 24×28 points, and the accessibility label alternated correctly between 完成待办 and 取消完成. Host executable SHA256: `809ba9f30ef79540988ffebeae6a8c58e7dc9692fd3a921e22e1094a4bf62da7`; normal exit: 2026-12-09T07:36:46Z. Three native semantic-action tests also passed, covering rejected operations, disabled/unconfigured controls, and one dispatch per native or accessibility action.

## SwiftUI disabled environment

Review follow-up [50962c14d82f7089a1e8db687aa6b58b0ed60b63](https://github.com/haohongfei2001-png/nearpane/commit/50962c14d82f7089a1e8db687aa6b58b0ed60b63) adds the explicit `button.isEnabled = context.environment.isEnabled` assignment. The new regression uses a real NSHostingView inside an offscreen NSPanel and changes the parent `.disabled` environment from disabled to enabled and back. Disabled accessibility and native clicks produce zero operations; the enabled accessibility call is accepted once.

**Both the old 103 source with the new test harness and the new 50962 source passed all four tests.** The current SwiftUI/AppKit environment already propagated the disabled value automatically; this is not an old-FAIL/new-PASS claim. The explicit assignment makes the wrapper contract visible, and the hosting test prevents relying only on a manually assigned NSButton property. The two source identities, full test result tails, original log hashes and timestamps are retained in the combined JSON. The signed three-condition/HID evidence belongs to 103; 50962 changes only environment propagation and its test, with the same semantic dispatch.

Only the Task completion scope is verified. The two reproduced notebook search AX controls still require their corresponding semantic update and actual range/count readback. The new long-list Add focus defect is separately tracked as `NP-TASK-ADD-FOCUS-001` and is not covered by the seven-task fixture.

## Boundaries

- The separate acf4177 [task focus receipt](tasks-toggle-focus-acf4177.json) and [search navigation receipt](notebook-search-navigation-acf4177.json) are retained. Search navigation actually selected all expected matches; its erroneous AX return is a separate action-interface defect.
- Diagnostic synchronous JSON output may perturb timing. Its duration is not evidence about normal product performance.
- Python client monotonic time and Swift DispatchTime have different epochs in these receipts. Only compare durations inside one clock domain; do not infer cross-process ordering from their raw numeric values.
