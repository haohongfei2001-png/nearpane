# Signed 0.0.15 (136) business qualification

This driver runs only in this repository's disposable GitHub-hosted macOS 26/27 ARM64 GUI runner. The exact final Host ZIP, executable digest and clean source stamp are explicit inputs. It reuses the installation observer's Developer ID, notarization, Gatekeeper, process identity and normal-exit checks. It does not build or alter the candidate.

Check out the product/driver branch normally, and separately check out `86279b36806c84053492d826c0e4d54605da767b` to `qa` (its `audit/file_ax.m` and `capture_probe.m` are checked against exact Git blob hashes at runtime). Use the repository token only for the fixed draft artifact download. Child GUI tools never inherit it.

```sh
python3 -B scripts/acceptance/signed-stable-136.py \
  --release-id "$ENGINEERING_RELEASE_ID" \
  --zip-asset-id "$HOST_ZIP_ASSET_ID" \
  --zip-sha256 "$HOST_ZIP_SHA256" \
  --executable-sha256 "$HOST_EXE_SHA256" \
  --expected-source "$FROZEN_SOURCE" \
  --qa-dir "$PWD/qa/audit" \
  --mode capture-transfer \
  --output "$PWD/build/signed-136-capture-transfer"
```

The output must be new. `capture-transfer` requires the exact screenshot-module URL in the signed catalog to be publicly downloadable; it never substitutes a fixture module feed. It downloads and verifies that module, uses the current unified camera entry for window and region captures, checks acknowledged queue records and full PNG bytes against two independently colored native windows, cancels another selection without changing those originals, and drags both retained originals into a real headed Chrome page containing existing authored text and an authored attachment. The browser's actual trusted `DataTransfer` Files are hashed and decoded independently. It then disables, uninstalls and downloads the same production module again, checking retained original bytes.

The Chrome page is served only on loopback in a fresh owned profile. This is native browser drag/data integrity evidence. It is explicitly **not** production ChatGPT or any other live service integration, and it sends no message. Historical production-service evidence and exact code equivalence belong in the release evidence mapping separately.

`music` runs `signed-online-music-136.py` instead. Its audio and cover are self-authored fixtures with documented catalog metadata and duration, played through real Apple Music and the unmodified Host. It checks actual automatic provider cache/provenance and actual displayed text without exporting the online lyric body. The tiny `lyric-projection-observe-136.swift` comparator reads text through a private pipe and emits only hashes/counts/assertions. Artwork evidence is cropped to an observed small artwork button and contains only the authored cover. `all` combines the two scoped sessions.

The music mode also requires `signed-music-permission-136.py` from the independent permission QA change. Its `exercise(host_pid, music_pid, app, output, qa, script)` must return `status: PASS` after the actual normal System Settings same-service revoke/regrant sequence. A granted preflight is never counted as that recovery. Physical trackpad/mixed-display behavior is not inferred from injected mouse events. The final source is supplied through `FROZEN_SOURCE` (currently `d80275188a53067c27cdc23252908cd3d6a4cab9`), independently of the QA driver commit.

The script records `PASS_SIGNED_136_SCOPED_BUSINESS` only for the selected mode; overall release disposition remains `HOLD_PENDING_OTHER_RELEASE_GATES`. Upload only the output directory, never the runner's application-support directory or the private lyric cache.

Local non-Mac regression:

```sh
python3 -B scripts/acceptance/test-signed-business-136.py
```

This rejects altered/resized originals, lost/reordered existing attachments, synthetic/rejected drops, changed prose, form submission, and AX hits whose native mouse window belongs to another process. It does not claim the pending native workflow ran.
