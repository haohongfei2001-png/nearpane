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
