# 26de1d48 — macOS CI native regression

## Identity and result

- Source: `26de1d48713d110eb5b4c1ceffdf440b2bd979f2`.
- Run: https://github.com/haohongfei2001-png/nearpane/actions/runs/46702973779
- Job: 142841296003, GitHub-hosted macOS 26 arm64.
- Artifact: `15518891731`, `Nearpane-v24-26de1d48713d110eb5b4c1ceffdf440b2bd979f2`.
- Archive size: 40,997,385 bytes.
- Archive SHA-256: `7e488c1ce233ea7f64e575b09f1d2ceacbe2ff0bfb81c2a5d8fb2ae01435b761`.
- Archive download matched the Actions digest. Every retained file matches the
  original archive bytes, verified against `manifest.json`.

| Scope | Actual result |
| --- | --- |
| Changed product contracts | 340 tests / 58 suites PASS; test execution 37.959 s |
| Candidate build and package verification | PASS |
| V2.4 real native board / fullscreen regression | 107 / 107 PASS |
| Real second fullscreen exit to an empty desktop | PASS |
| Temporary application visibility restoration | Confirmed |
| Inherited V2.3 desktop business contracts | 73 / 73 PASS |
| V2.3 native visual matrix | 35 / 35 PASS |
| Target identity failure diagnostics | No targetIdentityFailure in this receipt |

All receipt and runner source IDs match the source above. Both native runners
exited 0. Their signing identity is **ad-hoc**, with isolated executable-bound
profiles. This is CI candidate qualification, not Developer ID signing,
notarization, installation, upgrade, or public-release qualification.

## Empty-desktop fix exercised

The independent target kept PID 28200 / WID 36 across actual native fullscreen
and ordinary-hidden states. Its real native metadata first confirmed fullscreen.
After exit, the production provider reported an ordinary empty workspace,
`ordinaryPanelVisible=true`, zero work windows, and the exact display in
`emptyDesktopDisplayIDs`. No fixture fullscreen classification was injected.

The returned snapshot was fresh, AX-available, untruncated, topologically
consistent, and based on two identical complete eight-row public CG inventories.
The existing Host observer reported positive ordinary Dock state. The new
production owner proof identified the same live Apple Dock (PID 360, kernel
birth 1796145841978957), and marked WID 6 / layer 20 / alpha 1 / sharing 1 /
1024×768 as `verifiedOrdinaryAppleDockCanvas`. The blocking-surface count was
zero. Sample duration was 99.011 ms for this observation; this single value is
not a performance benchmark.

The earlier c896 failure and its diagnostic remain separately preserved.
This run supplies the missing actual positive result without changing the
unknown-window, system-overview, or Space admission rules.

## Retained native pixels and their limits

The actual WindowServer image
`native/18-ordinary-empty-desktop-return.png` was visually reviewed: the
camera entry and original lyric board are present and legible after the empty
desktop return. The native capture diagnostic records identity and geometry
around the ScreenCaptureKit capture; no NSView render fallback qualified it.

The expanded board and selected collapse frames are retained as original images.
The full artifact contains 21 V2.4 state images and twelve transition frames.
**Reduce Motion was true on this CI runner.** These frames qualify that
presentation mode and must not be described as evidence of the normal 180 ms
animation. The separately recorded physical-Mac animation evidence retains its
own source and setting scope.

The 35 visual-matrix assertions are the fixture's actual result, not a claim
that every image in that matrix received a new manual visual review. This
increment reviewed the empty return, expanded board and collapsed end state;
it did not repeat unrelated historical visual inspection.

## Contents

- `native/`: complete V2.4 receipt and runner record, visibility restoration,
  empty-return capture diagnostic, and selected raw native images.
- `desktop-native/`: complete inherited business/visual receipts and runner
  record.
- `tests.log`, `package.log`: original CI logs.
- `system-surfaces-postmortem.json`: bounded, read-only owner metadata;
  not acceptance by itself.
- `manifest.json`: exact original byte counts and SHA-256 hashes.

The application source and installed public release were not modified by the
native runners. Public downloads and the update feed remain outside this CI
qualification.
