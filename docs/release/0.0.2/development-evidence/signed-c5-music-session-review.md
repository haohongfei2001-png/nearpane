# Signed c5 / 107 music session: bounded review

Reviewed on 2026-12-01. This is an evidence review, **not a release PASS**. The
original observations remain `OBSERVED_NOT_QUALIFIED`, input receipts remain
`INPUT_POSTED_NOT_QUALIFIED`, and failed attempts remain unchanged.

## Candidate and original evidence

- Source: `c5beef23271085d1608b7901da2d30a40e24465e`, version `0.0.2`, build `107`.
- Original signed Host executable SHA-256:
  `f68a56f241eb4651ee6321365e11f999b288afbb6e7fd5ae25f2a26d45d8f727`.
- Live Host: PID `18253`, kernel birth `1796144460.164171`, CDHash
  `468ffd4466cb6fb7aeacf24f9d088b4e587bed37`; observed music panel WindowServer ID
  `133176`. The profile generation is `1d4e6104-f5cd-4152-ba4b-9f5fa76fda24`.
- Private original session:
  `/private/tmp/nearpane-v002-business107-ldmdkkvk/music-session`.
- Parent-directory `music-session-source-index.json` indexes the 23 phase
  directories without qualifying them. Its original SHA-256 is
  `5ce7c13c84a1c58b6486c2173ba0a21abe4606d7e5440b041f0c3ae18115c8aa`.
- The observer binds the profile's open writer lock, active generation,
  Host-sealed module catalog, installed module receipt/signature and exact
  MediaRemote resources. Module archive SHA-256:
  `a24d03d18451d6a74f85017b2264f732bc5da6992da3362613dc10b6383f16e2`.
  An in-memory song-selection generation is **not exposed** by this signed app.

No personal lyric text, artwork or screenshots are copied into this review.
The named originals and hashes are the review inputs, not synthesized images.

## Music observations through phase 08

| Original phase | What the completed evidence supports | Boundary |
| --- | --- | --- |
| `00-initial-paused-board` | Native quiet board retains lyrics; Music is paused at 52.907001 s. No permanent artwork in the quiet state. | Global MediaRemote still identifies paused Chrome; this does not establish Music as the global source. |
| `01-music-playing` | Quiet board and the indexed LRCLIB cue agree at the observed 55.652 s pause. | Outer AppleScript changes from playing 53.723 s to paused 55.652 s while the two global MR samples still say playing. Inner provenance samples are both paused. This phase is not continuous-playback qualification; no single cause is assigned. |
| `03-paused-hover-visible` | Hover displays the matching cover, song information, current lyric and controls; Music remains paused at 79.988998 s. Both AX samples match the cue starting at 74.870 s. | Discrete source/clock/AX/pixel samples; no claim of frame-accurate continuous synchronization. |
| `04-host-resume` / `05-playing-after-host-click` | A real click on `lyric-playback-toggle` posts down/up to the pinned Host. Independent Music advances 82.214996→85.681999 s over 3.5017 s; inner samples are playing 83.864998→84.931999 s. The cue starting at 80.230 s appears in both AX samples. The original PNG shows the pause icon and correct cover/current line. | This sample stays within one lyric cue. It does not prove every cue boundary or long-session drift. |
| `06-host-pause` / `07-paused-after-host-click` | A real Host click is followed by paused 89.179001 s at both external endpoints, 5.6169 s apart. Both inner samples and the original PNG match the paused cue starting at 87.830 s; the play icon and 1:29 clock are visible. | Preserves the same song, current playlist and cover in this observed interval. |
| `08-after-real-slider-drag` | The original helper posts down, 12 drag events and up. Its preview reads 70076 ms. The independent later observation instead finds Music playing 45.474→50.174 s. The quiet board renders normally. | **Seek with paused-state preservation is not qualified.** The helper exits 2 with `REFUSED / SliderChanged`; its post-release check did not succeed. The first phase-08 observation is about 372 s after the helper receipt, so it cannot establish the immediate seek result or exact onset of resumed playback. |

The Music provenance is LRCLIB record `35566707`, line-timed source content
SHA-256 `698ec70244e13b55fbbd32199642f18ccd7145d906185c042e676ab9febf1c8f`.
The indexed title, artist, album and 166000 ms duration match the independently
read Music metadata. No rejection entry is present. The independently exported
Music cover remains SHA-256
`352133d57eb2e8b6ab4bfb216dc040ea1df976baf9b924861f2955da4e4f6f3e`.
The cover in the reviewed hover images visually matches this original.
Repeated lyric wording exists in the source, so text hashes alone cannot prove
which repeated cue is selected; clock comparison and visible context bound the
conclusion. Reviewed samples do not display an inferred interlude.

### Phase-08 failure and source finding

The parent-directory original `music-slider-70-perform.json` is unchanged,
SHA-256 `1a293fb643950fef2bdbf42cd7d82e12d7efcdecb735572126c6743cb7cf4c86`.
Its final modification time is `2026-12-01T17:41:49.458282Z`; phase 08 begins
external sampling at approximately `17:48:01.503Z`.

The helper's post-release `SliderChanged` checks the retained AX control's role,
description, orientation, enabled state, frame and range. It does **not** require
the old 89179 ms value after release. A changed or disabled AX control can fail
that check; the receipt does not record which field failed. In particular,
`LyricAppModel.canSeek` includes `!isPerformingCommand`, so a normal command still
awaiting Apple Events readback also temporarily disables the slider. The helper's
350 ms post-release enabled check is therefore not a valid business-success
gate. Any later helper revision must retain the original and treat the posted
gesture and independent business observation separately. No second drag was
performed and the failure has not been rewritten.

The release operator subsequently prepared a separate, compiled private
`music-slider-observed-template.swift` (SHA-256
`6d3e6f00b39da58dec5e58ff676bd57e73ddc1e44973ee1a7fd810f5c0b556b8`;
binary `44c3cea2fabef231422b9601af37902513e9b079be9f080a3e587de998a68c07`).
It records event wall/monotonic times and post-release AX values without making
temporary disabled state a failed gesture. It still has the old c5 identity
pins, is **prepared, not executed**, and is not additional seek evidence. A later
candidate needs a separate helper bound to its freshly observed identity.

The existing controller has a definite experience gap: if a seek from paused
reads back as playing, it reports failure and disables seeking for that song but
does not restore pause. Its disabled state is another possible explanation, but
no immediate transport trace proves that this particular native attempt took
the branch. A narrow read-only log query around the attempt found no
transport records; those records require opt-in diagnostics.

Phase 08's MR `elapsedTimeMicros=0`, `playbackRate=1` and older timestamp do not
alone prove stale playback. Projecting that anchor to Music's external sample
time gives about 45.580 s, close to Music's 45.474 s. Its inner lyric read crosses
the 47.840 s cue boundary, so the original comparator correctly reports
`NOT_EVALUATED` rather than a stable-cue match. The earlier signed-105 evidence
contains a successful paused 147.228→78.195 s seek; this review does not assert
that all Music seeks resume playback.

Phase `09-post-seek-pause` did not dispatch its intended control because the
fresh hover control was unavailable. It remains an incomplete attempt, not
successful pause recovery. Subsequent independent observation found Music
already paused at 115.262001 s; it is not attributed to an unissued root command.

## QQ source takeover, controls and return

Phases `10`–`20` use the original signed QQ Music 11.11.1 build `73285`, PID
`23914`, kernel birth `1796147548.305252`, CDHash
`b950b0c7ce3dc19f39d846723426bcd5c55fb813`. Only the session's two owned 90-second
audio files are involved. Music remains paused at 115.262001 s with unchanged
track and current-playlist identities throughout the sampled endpoints.

- `10-qq-open-source-observation` / `12-qq-playing`: actual global source is QQ.
- `13-qq-next` / `14-qq-track-changed`: a real Host next-button click is followed
  by the distinct B-track metadata hash. The native board shows the new owned
  file, a neutral missing-artwork placeholder and no old Music lyric or cover.
- `15-qq-pause` / `16-qq-paused`, `17-qq-resume` / `18-qq-resumed`, and
  `19-qq-pause-again` / `20-qq-paused-again`: physical Host toggle clicks and
  independent QQ state transitions agree. The same Host window remains in use;
  the no-lyrics board is 240×104 pt. This does not expose or independently prove
  an internal model-instance identifier.
- `21-after-qq-normal-exit`: both observations contain no running QQ process;
  global MR returns to paused Music. The original PNG restores Music's matching
  cover, current lyric, play control and 1:55 position.
- `22-final-restoration`: the original receipt is
  `RESTORATION_OBSERVED_NOT_QUALIFIED`, with `musicContextPreserved=true` and
  `qqExited=true`. A separate read of `music-after.json` matches the saved session
  state, process identity, track, current playlist, volume, shuffle, repeat and
  original paused position **52.907001495361 s** exactly. Up Next was not
  enumerated; no full queue-equivalence claim is made.

QQ's pause samples report `playing=false` while retaining a prior rate-one
anchor (`elapsed=0` in phase 16; `elapsed=9 s` in phase 20). For the specifically
observed build 73285, the existing `MediaRemotePayload.observation` compatibility
rule sets the position to unknown while awaiting a refreshed pause anchor. The
visible `--:--`, disabled seek and retained paused controls represent that actual
capability limit. This is not a Music Apple Events explanation and is **not**
QQ accurate-clock, lyric synchronization or seek qualification. The current
design requires truthful player capabilities and retained paused content; it
does not justify inventing an exact position from that inconsistent anchor.

## Traceability and visual-review limit

Original native images individually reviewed here: phases `00`, `01`, `03`,
`05`, `07`, `08`, `14`, `16`, `21`. Phase 20's image has the same SHA-256 as phase
16; it was compared by bytes, not claimed as another independent visual review.
No native full-screen Music transition is qualified by this document.

Key original receipt SHA-256 values, relative to the private session root:

| File | SHA-256 |
| --- | --- |
| `01-music-playing/receipt.json` | `d3d597ceceeffc47826f8eb59c0464b0663d76ead663861126c82273a7bb2270` |
| `03-paused-hover-visible/receipt.json` | `f5146f891cb4e781878957fbf097e43ec86690385af4db63a223ff0e128802cf` |
| `05-playing-after-host-click/receipt.json` | `8f8e6a8cd11453d9fd009f54d510be4c1f0c0e4cd960888e0076fcd493e9f895` |
| `07-paused-after-host-click/receipt.json` | `6bbe89b87bb6e33eede19546cfd8b4e9939fe3a52d2c1ba6139cf0406515915e` |
| `08-after-real-slider-drag/receipt.json` | `9160fe3bd204a12bbdc03bfd700fd2fd5a66cb05a7d4dd5c887ca1ab1c992e68` |
| `08-after-real-slider-drag/music-provenance/snapshot.json` | `11299ac341c0ad673088b696212c4d08a2cb80a48691de6f6b805509c43ed96b` |
| `14-qq-track-changed/receipt.json` | `fa63f515bb8a937b52c3b887d2e509a55173b5dbbfc1d81a0a5cae4395fd9c8f` |
| `16-qq-paused/receipt.json` | `960e859e265edac21012a0b6d2481d80298c95929fd2ad8f1461b4f61de50863` |
| `21-after-qq-normal-exit/receipt.json` | `1c54cfc4d1f6da6d9a76e2590371933718640d3f02f2d47e0ae54db0bf90aaa2` |
| `22-final-restoration/receipt.json` | `3f8ef6f6d662eed8659d3f3e7063714aa74cdaca83b247599c7577174dcf5dc7` |
| `22-final-restoration/music-after.json` | `a7421b2d5cf8dba35379e0fc67b7f20dfd755f97f252311e35997a41c7568f20` |

The source fix for unintended seek resume is separate from these immutable c5
observations. Compilation, deterministic command tests and a later native
candidate recheck must be recorded under their own source and binary identities.
