# Notebook search focus and standard undo routing

This record covers source diagnosis and focused native checks based on `e1180795f388bce091b349bdb7a1e8d8b6417110`. It does not yet qualify the search change in a signed Release application. The search release check must use actual mouse/key input from the cursor, partial-selection and whole-document-selection starting states, and read the unchanged body after normal quit and restart.

## Source defects and changes

`NotebookLibraryView` previously made the search field visible by setting only `showsSearch`. It never requested keyboard focus. The existing native document and its selected range therefore remained the input target. The change binds the search field to its own `FocusState`, requests focus when that field mounts, and releases that focus when search closes. It does not alter document text, search matching, IME completion, or persistence.

`NotebookTextEditor.TextView` retains each surface's native `UndoManager` in `Session.history`. Standard Edit menu commands have nil targets and follow the responder chain. `NSTextView` supplies neither `undo:` nor `redo:` itself; the old command reached the window's history, which is not the surface history. This explained why a command could return accepted without undoing the typed text. The change implements those two responder actions on the actual text client and validates menu availability against that same history. Existing AppKit undo notifications continue to publish the completed text and date structure through the original coordinator path.

The production change is confined to `NotebookLibraryView.swift` and `NotebookTextEditor.swift`. The existing late-IME callback retention and cross-surface rebase implementation is unchanged.

## Negative and positive native controls

The retained original logs and JSON metadata are under `raw/`. Source bytes for the diagnostic tests are retained as `diagnostic-tests-3bd304d.swift`; their SHA-256 is exactly `3bd304d31c139386d653c2cafb89cdbec04a8727bcad006a1bc755b1592c7aa4`, matching both the old and first fixed runs.

| Run | Observed result | Scope |
| --- | --- | --- |
| `old-e118-sessions` | Both real product surfaces accepted the responder undo command but kept the just-entered text; neither surface history gained a redo step. | Real `NotebookLibraryView`, `QuickNotesCard` and separate retained Sessions, in an owned offscreen panel. |
| `fixed-focus-undo` | The same undo/redo case passed for both surfaces. All 17 existing IME, composition rebase and editor tests also passed. | AppKit responder actions and actual text histories, shared model and reloaded temporary storage. The overall run remains **failed** because its search-focus checks were not satisfied. |
| `fixed-key-panel` | The panel's `isKeyWindow` precondition passed, but the CLI-hosted search field did not become the input client. | Preserved diagnostic failure; a key flag alone does not establish a normal application focus lifecycle. |
| `fixed-focus-ready` | Waiting for the actual field editor, within the same existing three-second bound, did not change that CLI result. | Preserved failure; no timeout increase or retrying input was used to turn it green. |
| `notebook-focus-lifecycle` | In an actual running accessory `NSApplication`, the same `TextField.focused`/`onAppear` pattern transferred focus from the native text view to the search field in both observations. The application was running, active and had the actual key window. | A minimal lifecycle probe, **not** the Nearpane Release qualification. Its immediate FocusState getter was sampled inside `onAppear`; native focus was read separately after the update. |

The first diagnostic also reproduced body append/partial replacement/whole replacement and persistence from the three selection states. Those CLI observations agree with the issue's existing real application failures, but they are not substituted for the actual mouse/keyboard acceptance.

The source test retained for normal CI is `NotebookUndoRoutingTests`. It exercises the production surface Sessions and standard responder actions, not a direct `UndoManager.undo()` call. The unsuccessful CLI search-focus experiment is kept here as diagnostic evidence instead of being represented as a passing product regression test.

## Environment and limits

The native checks ran on the authorized Apple Silicon Mac used by the preceding e118 IME verification, macOS 27.0 / build 26A428, Swift 6.4. The source worktree was independent, with synthetic temporary notebook storage. A shared coexistence check, exclusive `ui-lease.lock` and owned `pause-worker` marker serialized native activity. The normal daily application was not modified or terminated. The lifecycle probe closed normally and requested restoration of the prior foreground application; it did not send system keyboard input.

This work does not claim the full source suite passed, does not close the P0 search issue before signed-app verification, and does not change the prior e118 CI Mission Control exit BLOCKED receipt. Earlier failed observations remain in their original scope.
