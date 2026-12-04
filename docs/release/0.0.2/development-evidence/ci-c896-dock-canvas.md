# macOS 26 CI: ordinary Dock canvas blocks empty-desktop return

## Source and qualification

- Workflow run: https://github.com/haohongfei2001-png/nearpane/actions/runs/46695963703
- Job: 142815926212; source `c8969055c99bb985426e6f764a71ba21f9d6190f`.
- System: macOS 26.7.2, build 25G332, arm64 GitHub runner.
- Artifact: `15513809352`, `Nearpane-v24-c8969055c99bb985426e6f764a71ba21f9d6190f`; 38,674,845 bytes.
- Downloaded archive SHA-256 was independently matched to the Actions digest:
  `1359ca9ec9fdca609dc6a97cc28269756aea326c0a6bc32de987a2ff3955f4e8`.
- Product tests and isolated app build succeeded. V24 acceptance failed; V23 did not run after that failure.
- The postmortem Swift script executed successfully on this runner. It is read-only diagnostic evidence, not an acceptance PASS.
- The separately signed/notarized c5 candidate is not a build of the fix described below.

The archived files here preserve the complete postmortem metadata and a selected
native receipt excerpt. The full receipt remains in the Actions artifact. No
window titles, application content, pixels, UI actions, or permission changes
were collected by the postmortem script.

## Observed cause

Before target cleanup, the independent target was ordinary-hidden, with native
fullscreen false. Its production snapshot was fresh, structurally valid,
AX-available and untruncated, with zero work windows. Both raw public CG inventories
were complete and identical (five surfaces); the existing Host Dock observer
reported ordinary with `signedDockAXListWithoutMC`.

Exactly one surface blocked the empty-desktop proof: PID 350, WID 6, layer 20,
alpha 1, sharing 1, frame (0, 0, 1024, 768), covering the single physical display.
The later postmortem identified that same surface and owner:

- Executable: `/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock`.
- Kernel PID/start time matched before and after owner reads:
  350 / 1796143764731169 microseconds.
- Live signing identifier was `com.apple.dock`; both live validity and the Apple
  requirement returned success (0).
- AX root was `AXApplication`; `AXWindows` explicitly returned unsupported
  (-25205), not an empty-window result.
- AX children read succeeded and contained exactly one same-PID `AXList`.
  Its identifier and subrole explicitly returned noValue (-25212).
- The CG surface and full inventories still matched after owner reads.
- The entire bounded postmortem took 0.077269083 seconds. This is diagnostic
  duration, not a measurement of the new production probe.

This establishes that the blocker is the ordinary signed Dock's display-sized
canvas, not an unknown application fullscreen window. Control Center menu
surfaces and a WindowServer top strip were also observed but did not cover the
work area; this fix adds no exception for them.

The receipt contains 104 checks, 103 true. Its top-level error is
`Target must be an independent regular application with this session and source identity`,
not a timeout. The retained failure context shows the same target PID/WID and
expected target bundle identities, but the complete identity-guard predicates
were not recorded. This separate harness observation remains unresolved; the
Dock evidence explains the product's unknown/hidden presentation, not every
reason the acceptance run terminated.

## Narrow implementation

Only empty-desktop presentation may exclude this exact Dock plane. The new
owner proof requires an exact executable path, unique running Dock instance,
kernel birth/UID identity, live Apple signature with exact identifier,
AXApplication root, exactly one same-owner AXList with an explicitly absent
identifier, and the observed unsupported AXWindows status. Unsupported is
never treated as zero windows for another application.

This proof is collected on both sides of the two raw CG inventories. Each read
also checks stable AX children and kernel process identity. The surface must be
at the system's `dockWindow` level, alpha 1, sharing 1, and match exactly one full
physical screen. Any layer-zero window, unknown owner, extra AX child
(including `mc` / `appexpose`), uncertain AX result, changed inventory, or changed
process identity retains the original veto.

The existing fresh positive Host Dock ordinary gate, topology checks,
full-screen Space veto, and window-management admission remain unchanged.
The code requests no screen-recording access.

Regression additions cover rejected owners, overview identifiers, incomplete AX
observations, recycled processes, real application windows, different layer /
alpha / sharing / geometry, changed raw inventories, and overlapping displays.
Only local source/diff and JSON validation were available when this fix was
prepared. Native compilation, affected tests, and actual empty-desktop return
must be rerun on the integrated revision.

## Previous queued run

Run 46691212949 never obtained a hosted runner: job 142798827280 has runner ID 0,
no steps and no artifacts. Its check annotations explicitly report no available
macOS arm64 runner capacity. The preserved API excerpt
`ci-46691212949-runner-capacity.json` records this infrastructure failure; it is
not a product result or a concurrency cancellation caused by a later push.
