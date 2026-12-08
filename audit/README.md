# Reuse the native 0.0.8 patrol on an explicit engineering candidate

These are the existing native drivers from
[`704ba45f9cd750c8b2d6a864ba460344a2cb228d`](https://github.com/haohongfei2001-png/nearpane/tree/704ba45f9cd750c8b2d6a864ba460344a2cb228d/audit),
including the subsequent real LRC chooser and TextEdit controls. `ime-core.m`
is the unchanged Objective-C heredoc extracted from that revision's `ui.sh`.
The previous Music run
[`47948601622`](https://github.com/haohongfei2001-png/nearpane/actions/runs/47948601622)
confirmed host pause/resume/next/previous, but its nested `fullLyrics` was
`BLOCKED` despite a top-level `COMPLETED`. This version does not equate those
outcomes or claim new native results before the job actually runs.

## Start without rebuilding or modifying the candidate

Use only the independent `audit/stable-009-media-transfer` ref. The workflow
retains the existing `audit-008-system.yml` path; the frozen 0.0.8 audit branch,
main, release assets and Stable development workflow are unchanged.

Set `audit/candidate.json` to the existing artifact ID, full source SHA,
product version and build. The checked-in artifact ID `0` is deliberately
unconfigured. For the pending development run `47957486872`, choose the
`Nearpane-stable-development-ARM64-f31b1ba48a368f79fa4d9bcc8acda77a26d55f95`
artifact once it exists, containing `Nearpane-Stable-development-only.zip`.
Read the actual artifact metadata; do not infer an artifact ID from the run ID.

Updating that JSON on the new ref triggers the existing push mechanism. With
Git Data APIs, create the new ref at the candidate source first, then move it
forward to the commit containing these files and the populated candidate JSON.
That produces a source update with the matching path. No force push is needed.

Where GitHub permits dispatch of the registered workflow on this ref:

```sh
gh workflow run audit-008-system.yml \
  --repo haohongfei2001-png/nearpane --ref audit/stable-009-media-transfer \
  -f candidate_artifact_id=ACTUAL_ARTIFACT_ID \
  -f source_sha=f31b1ba48a368f79fa4d9bcc8acda77a26d55f95 \
  -f version=0.0.9 -f build=129
```

`workflow_dispatch` availability depends on GitHub's default-branch workflow
registration; the path-filtered push does not require modifying main. Each
matrix scenario receives a fresh Apple Silicon macOS 26 desktop and the same
original app. The downloader checks the artifact source, recorded digest when
available, embedded version/build/source/preset and bundle signature. It never
re-signs or patches the app. All outcomes and screenshots upload even on failure.

## What the three scenarios establish

- **Music:** two quiet, original 80-second WAVs in the disposable machine's real
  Music library. Nearpane's own music card must display both tracks. Nearpane's
  pause/resume and previous/next controls must be confirmed independently by
  Music. A real native file chooser imports an original 80-line LRC. At paused
  position 50.6 s, rendered OCR must find line 50 on entry, after Return to
  Current Line and after scrolling and returning. Navigation must preserve the
  paused position. Right-clicking another visible lyric must expose the real
  native seek menu, and clicking it must change Music to that line's timestamp.
- **Browser:** real Finder import, the same warehouse record dragged twice from
  both its label and icon, from foreground and background states. The local
  Chrome receiver must report a trusted drop, the original filename/size/SHA-256
  and unchanged synthetic draft for every required transfer. A same-receiver
  positive control remains separate. One successful transfer cannot mask seven
  failures. Source/target hit testing and WindowServer identity are recorded.
- **Apple Pinyin:** physical `n i h a o`, actual marked/candidate evidence and
  verified input source before qualifying a trial. Space must yield `你好`,
  Escape must add nothing, and page-switch/same-window blur results must equal
  the real TextEdit blur controls. The script verifies ordinary exit/reopen and
  restores the CI machine's original input source. An absent candidate or an
  unperformed navigation is `BLOCKED`, never `PASS`.

The local browser receiver proves native file delivery and original bytes. It
does **not** establish single-click attachment into ChatGPT or another production
web application, server upload completion, account-specific UI compatibility or
message sending. No message is sent. The engineering candidate is not a formal
signed/notarized-release qualification. These scripts refuse an ordinary local
Mac and must not be enabled on the user's daily Music library or input settings.

## Current signed Stable 0.0.9 audit candidate (2026-12-08)

The active native media audit is pinned by candidate.json to the unpublished draft release asset:

- Draft release ID: 473868093
- Draft tag: nearpane-engineering-0.0.9-129-f31b1ba
- Asset ID: 850850628
- Asset: Nearpane-0.0.9-129-arm64-signed.zip
- Source: f31b1ba48a368f79fa4d9bcc8acda77a26d55f95
- SHA-256: cf3ef764c4b517776f632905884ec49f1fa951e7ffc9b112823373bf68839588

This is a Developer ID signed, **unnotarized, unpublished QA asset**. It is not a formal release and is not connected to the production update feed. The prior Actions development-only package is not a valid substitute for module qualification: its host signature does not match the signed bundled module, so the host correctly refuses to install that module. The audit now downloads the pinned draft asset by release and asset IDs, verifies its digest, embedded source revision and code signature, then tests the original bundle without re-signing it.
