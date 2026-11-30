# Signed three-window product and lifecycle measurement

Use the exact clean candidate checkout, its stapled Developer ID package and an already installed byte-identical `/Applications/Nearpane.app`. The test starts a direct child of that installed binary with a separate, new, private fixture profile. The preceding public installation and upgrade have their own release receipt.

Build the ordinary fixture kit from this same revision using `build.py ARCHIVE KIT` and the development team's Developer ID Application identity in `NP_ENGINE_FIXTURE_SIGN_IDENTITY`. Approve the kit manifest SHA-256 independently. Use the original read-only observer and the existing `operator_desktops.py begin/pair` receipts from two adjacent empty operator desktops. Stop the daily Host through its normal UI. The operator remains idle during automated selection. The test neither creates nor deletes desktops.

```sh
NEARPANE_PUBLIC_PRESET=spaces-r4 python3 scripts/acceptance/independent-stage/signed_cohort.py \
  --candidate "$signed_output" --kit "$reviewed_kit" --kit-manifest-sha256 "$approved_kit_hash" \
  --operator "$operator_receipts" --observer "$enrolled_observer" --check-only
```

Run the same command without `--check-only` in the reserved physical session. It prints the private session path. At each of the three phases the installed Host writes its request. The independent physical authority verifies its exact bytes, the same installed Host and worker, the two original fixture processes, the original three visible windows and desktop, the private profile inode, the current challenge and the approved kit. The independent signing process can call `signed_cohort.independent_review(phase_directory, candidate, kit, kit_manifest_sha256, operator, observer)`; it must also pin its original observer digest. The returned pair contains the reviewed bytes and the installed application's public authority pin. All three phases need a new signature. Atomically hand back the ECDSA P-256/SHA-256 DER for those exact bytes as a single owner-only mode 0600 file named `r4-cohort-signature.pending` in that phase directory. The supervisor performs a fresh read before exclusively delivering the verified signature to the Host. Preserve physical idle input counts, including during signing. Use independent signing on another device or an already approved signing facility without a console interaction.

The phase order is normal product, crash of the confirmed direct disposable Host, then restart with the same profile, unchanged retained ledger and original fixture generations. The disposable A fixture identifies its single extra window from live AppKit objects on a peer-checked socket after creation. The normal product and original worker return gates precede crash and restart respectively.

`supervisor-result.json` records the actual outcome and fixture shutdown. Following successful physical return, `lifecycle-evidence-index.json` lists the raw qualification files the release verifier read. Preserve failed phase receipts. A missing request, signature, worker terminal or original desktop read leaves the measurement incomplete. Use a new session for another attempt. Keep the private profile, binaries, fixture directories and the full session out of public release assets.

## Measuring selection and rapid takeover

Build the same signed fixture kit with `build.py --signed-measurement ARCHIVE KIT` so the independently approved manifest includes the feedback-frame observer. Use this one kit and the same enrolled desktop pair for both measurements. Invoke the supervisor first with `--scenario mixedSelection` and then with `--scenario rapidTakeover`. Each arm has a new nonce, challenge, private profile and three original windows. Wait for confirmed worker, fixture and desktop return between arms. Mixed selection performs ten cycles of singleton, pair and member choices. Rapid takeover keeps its original three external AX presses and the actual OS fullscreen handoff. Both capture the direct Host's original trace. Only mixed selection opens the external panel-limited frame observer.

To assemble the two completed arms, run the public preset's `signed_selection.py --candidate "$signed_output" --mixed "$mixed_session" --rapid "$rapid_session" --output "$fresh_evidence_folder"`. Its index and seven timing series are written after the ordinary public-release verifier replays both measurements. Frame samples continue to represent the measured capture upper bound. A missing presented frame remains absent. Retain the private session if an arm fails.

## Last-visible yellow and natural sibling input

Use the same signed supervisor separately with `--scenario lastVisibleYellow` and `--scenario naturalSibling`. The first measures the original last visible document's yellow-button retirement, Dock state and original group/member restore with the other two enrolled documents held. Its fixture observes AppKit active/key/main state. It does not count or request keyboard input.

The second run starts again with two disposable, visible documents of the same owner. Only that run enables the nonce-marked F18 counter. Its existing Host probe checks the original signed A0/A1, original receivers, actual visible A1 focus and the retired window before it sends the key. The original ticket must already have completed. The verifier checks the post-ticket delivery, with the sibling count rising by one, hidden A0 and the bystander unchanged. Fixture state contains counts and original object/window information only.

After return of both independent arms, run `signed_selection.py --candidate "$signed_output" --last-visible "$last_session" --natural-sibling "$sibling_session" --output "$fresh_evidence_folder"` under `NEARPANE_PUBLIC_PRESET=spaces-r4`. The original yellow release verifier replays each distinct nonce and grant, the worker receipts, ticket, pre-/post-input observations and original window/desktop cleanup before the evidence index is emitted.
