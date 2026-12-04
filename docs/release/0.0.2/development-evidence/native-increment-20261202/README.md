# 0.0.2 native findings and bounded fixes — 2026-12-02

The observed signed product was source `76d7b7762cebef44b841ef96a53842bc955cf926`, installed as `/Applications/Nearpane.app`, build 107. This change fixes two issues found while using that product. A newly signed candidate must qualify the changed paths before publication.

## Browser authorization recovery

The visible Settings action “Enable Nearpane draft attachment” → Google Chrome returned unavailable before requesting macOS permission. A normal Chrome and a separate headless Chrome both registered under the same bundle identifier and both reported a regular activation policy. Neither the other automation environment nor its process was stopped.

Explicit Settings inspection and authorization now exclude only same-user, process-identity-verified instances whose kernel argv confirms the `--headless` launch switch. Unknown argv remains ambiguous. Multiple ordinary instances still require the original foreground/unique selection; the actual click-bound draft target, permission persistence, attachment transport and sending behavior are unchanged. The probe stores only PID, a headless Boolean/null and identity validity, not command lines, profiles or environment values.

## Fullscreen transition settling

Actual Music fullscreen showed the 44-point rail, allowed native mouse expansion and collapse on the shared surface, and displayed the active capture cancel control. A timed observation first saw the rail at 6.637 seconds; the prior sample at 6.359 seconds still had no visible Host window. The existing Space notification already invalidated the observation, but an early transient read then fell back to the normal five-second interval.

Space changes now retain the immediate read and permit at most three serial follow-ups, 250 ms apart, inside a four-second budget. Routine reads retain the five-second interval. Related screen invalidations preserve the bounded settling budget. Stop, pause, hiding or removing the last observing module clear it. Canceled reads cannot consume the successor's budget; the existing generation and serial shutdown checks remain. Window presentation and screenshot restoration were not changed.

## Verification and evidence boundaries

The first targeted build stopped at a missing `RiftletCore` import; its original failed log and manifest are preserved. The corrected, identical filtered run passed 19 tests across four suites after a 156.66-second build; tests took 2.994 seconds. The new browser-selection regression and the bounded/serialized fullscreen lifecycle regressions actually ran. Source hashes were unchanged during the successful run.

The earlier five owned captures, actual desktop cancellation and retention after expiry remain recorded in `../signed-76d7-five-capture/`. Later native pixel/phase/momentum scrolling completed three bounded gestures with a two-row tray; this is not a physical-trackpad claim. Browser recovery and continuous attachments on the corrected product remain unqualified until re-run. The fullscreen rail cancel helper refused before input, and a later AX attempt also issued no action after concurrent input changed the session. The interrupted return-to-desktop sequence is not a PASS. Additional later captures are not attributed to this acceptance run.

Full native originals and tool refusals are retained in private engineering evidence assets on draft release `nearpane-engineering-0.0.2-107-76d7b7762ceb`; this document does not expose browser contents or user screenshots. Website and the public appcast have not been switched.

The raw compiler/test logs are stored as byte-preserving `.log.gz` files. Their original uncompressed hashes remain in the manifests.
