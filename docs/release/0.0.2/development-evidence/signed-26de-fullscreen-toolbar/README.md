# Signed 26de: native Music fullscreen toolbar blocks the rail

**Observed result: FAIL on source `26de1d48713d110eb5b4c1ceffdf440b2bd979f2`.**
The source fix accompanying this evidence has not yet been built or exercised in a new native candidate. The successful earlier isolated V24 fixture does not qualify this real application path.

## Actual run

On 2026-12-01, the unchanged Developer ID signed 0.0.2 (107) candidate was opened normally through LaunchServices, with no arguments and only the previously authorized `CFFIXED_USER_HOME` isolation. Its source, live process identity, binary hash and exact isolated profile writer were checked. The profile had only LyricTile enabled, ordinary window avoidance explicitly disabled through its existing settings UI, and the default fullscreen tools setting enabled. No configuration or permission was changed in this run.

The existing Apple Music process was paused at **52.907001495361 seconds**, with no open AX window. A normal Music open request reopened its existing main window. The native `AXFullScreen` operation entered fullscreen; no player transport, position or window geometry command was issued.

The actual signed Host showed no rail during three stable samples, nor after moving the pointer away from the top area and allowing another Host observation cycle. Host CG observations contain only the original ordinary panel and main window, both off-screen. No rail interaction or fullscreen screenshot is claimed as successful.

## Precise failure

The packaged signed reader was invoked with its **real CLI caller PID**. These samples diagnose the reader/classifier input; they are **not observations of the Host's private in-memory snapshot or proof of its TCC responsibility chain**.

Every captured native sample was fresh, structurally consistent, untruncated, with AX available and Stage Manager enabled. It contained two visible layer-zero Music surfaces:

| Surface | CG window | Frame in points | Identity |
| --- | --- | --- | --- |
| Main fullscreen window | 131928 | 0, 33, 1470, 923 | Exact standard AX window number, same kernel birth, AX/CG agreement, fullscreen true, minimized false, corroborated metadata |
| Separate toolbar renderer | 133247 | 0, 33, 1470, 52 | Same process, earlier CG depth, no separate AX window match |

The latter row makes the existing `visible.allSatisfy(frontToBack >= fullscreenOwner)` condition fail. The condition does not distinguish an independent working window from the native fullscreen window's own toolbar renderer.

`music-toolbar-relation.json` records affirmative native ownership:

- The main AX window contains an `AXGroup`, then an `AXToolbar`, with exactly the renderer's frame.
- The toolbar's `AXWindow` and `AXTopLevelUIElement` both return the **same actual AX object** as the qualified main fullscreen window.
- The parent chain is toolbar → group → that main window, with the same PID throughout.
- A read-only AX hit within the renderer returns that same group's main-window relationship.
- Moving the pointer from 1344, 100 to the window center does not remove this surface or produce a Host rail.

No window title, lyric, recording ID, playlist ID or personal screen image is included here. The full private continuity observations remain in the source directory recorded by `manifest.json`.

## Narrow source change

The new optional `fullscreenToolbarOwner` receipt is populated only by the ordinary reader after its existing complete, stable CG/AX read. It requires the same toolbar AX element and geometry on both AX reads, explicit `AXToolbar` semantics and exact parent/window/top-level relationships, a unique matching CG surface, and the same process birth and display as an already identified native fullscreen window.

Only that surface may precede its own fullscreen owner during presentation classification. Missing proof, changed identities, ordinary standard windows, foreign owners, other displays and ambiguous mappings retain their previous refusal. No application allowlist or height threshold identifies a toolbar. Space membership, management identity, and the Host's existing overview suppression remain unchanged.

The new Core and reader tests cover the positive relationship, absent legacy proof, foreign/reused owners, wrong main-window identity, standard-window conflicts, duplicate AX/CG mappings and changing second reads. Native compilation, timing and actual signed rail expand/collapse still require the subsequent candidate. The current source fix must not be described as a native PASS from these tests alone.

## Restoration

`restoration.json` and `final-native-state.json` confirm:

- Music exited native fullscreen and the reopened window closed through its actual native close button; AXWindows read succeeded with count zero.
- Original Music PID/birth, recording, playlist, paused state, exact position, volume, shuffle and repeat values were preserved. No restoration seek or player command was needed.
- The Host received one normal terminate request, then its PID was gone and the profile writer lock released; recovery journal remained empty.
- Profile configuration bytes were unchanged, ordinary avoidance remained disabled, and Stage Manager remained ON.
- Original front application and pointer position were restored.

All 23 copied source files are byte-for-byte originals; their sizes and SHA-256 values are verified in `manifest.json`. Remaining original failed-run files are retained in the private source directory, without modifying earlier c5 evidence.
