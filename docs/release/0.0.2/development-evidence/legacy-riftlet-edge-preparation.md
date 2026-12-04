# Legacy Riftlet and browser integration preparation

**Scope: read-only preparation, not compatibility execution or product acceptance.**
Observed on the authorized Mac at `2026-12-01T18:25:08.631532Z`.
No application was launched or activated, no browser content was read, and no
module, preference or personal data was copied by this inspection.

## Actual installed resource identity

The daily application is original signed **Nearpane 0.0.1 (105)**, source
`530027fb992a1f756993a199c39c6441d1095805`. Its actually installed Screenshot and
Files resource package is the original **Riftlet 0.0.0 (101)** retained through
the earlier upgrade. The daily Host's sealed catalog offers the 105 download;
that catalog does not change the identity of the already installed 101 package.

| Observed item | Exact value |
| --- | --- |
| Module ID | `com.holdsnow.nearpane.riftlet` |
| Signed bundle ID | `com.holdsnow.nearpane.module.riftlet` |
| Package name | `Riftlet.nearmodule` |
| Manifest version / build | `0.0.0` / `101` |
| Original minimum / maximum Host build | `101` / `101` |
| Receipt format / version | `1` / `0.0.0` |
| Receipt original archive SHA-256 | `03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81` |
| Original receipt bytes SHA-256 | `1624ceb0847c85da05a7fa7400e2f437d671fed03adc97dccfd4f3a8d300ecc7` |
| Original `Contents/Info.plist` SHA-256 | `3872f5dc447f90ac441c2cd1dd834d08368d803aaf307d7ca5e17424c56bdcbf` |
| Original module CDHash | `788e715fefaae01535d420063dc886f042e08e8d` |
| Developer ID team | `ZB9D4T66QB` |

`codesign --verify --deep --strict` returned **0** for this module with the
requirement for Apple generic anchor, the exact bundle identifier, this team,
and Developer ID Application certificate extension
`1.2.840.113635.100.6.1.13`. The daily 105 Host independently returned 0 with
its own exact identifier. Neither was signed or modified by this inspection.

All **14** regular files under the installed module's `Contents/Resources`
match the complete historical 101/103/105 resource map in
[`module-resource-compatibility.json`](../module-resource-compatibility.json).
The actual map SHA-256 is
`93e549fb70638cdf2110c87972e9e505d73202cad98896632adc91b981188231`
(sorted, compact UTF-8 JSON path-to-SHA-256 object, without a terminal newline).
All eight adapter payload pins also match the current dependency lock, and
`Upstream/riftlet/source.json` equals the current packaging source receipt as
decoded JSON. The comparison file SHA-256 is
`17d56793390ef82618e71305ff10c611a9916b5d3224f7d0b7e9fa505be6d642`;
the checked `Dependencies/domains.lock.json` SHA-256 is
`9f0e072c3baf60e553b4dd474321328e9b7cca2721243866db3771701f0a6776`.
The profile pointer, original receipt and original manifest remained byte-identical
at the final readback.

### Minimum controlled compatibility input

Use only these two siblings from the installed official module container:

- `Nearpane/Modules/Installed/com.holdsnow.nearpane.riftlet/Riftlet.nearmodule`
- `Nearpane/Modules/Installed/com.holdsnow.nearpane.riftlet/install-receipt.json`

The private proof below records their exact absolute source paths, complete
14-file map and original installation fields. Copy the signed package and
receipt unchanged into the corresponding location of a newly created,
task-owned empty profile; do not copy the daily profile's configuration,
database, assets, caches, module preferences or removal records. Preserve all
original receipt bytes, including `installedAt`; do not rewrite the 101
manifest bounds to 107 or substitute the 105 catalog entry.

This supplies a controlled **legacy installed-resource state** accepted by the
107 compatibility path in `OfficialModules.swift`. Whether the final signed
107 Host validates and runs it still requires the subsequent actual test.
This preparation is neither a new-download test nor a complete daily
105-to-107 application/profile upgrade.

## Fullscreen preference boundary

The following distinction is the current code behavior and the confirmed
professional design decision; no global migration field is introduced:

| Saved state | Effective behavior |
| --- | --- |
| No per-display record, including an existing configuration with `displays: {}` or a newly encountered display | The current new-display default enables fullscreen tools. |
| Existing per-display record without `fullscreenTools`, or existing tool settings without `enabled` | Decoder preserves the older closed default. |
| Explicit saved `enabled: false` | Remains closed. |
| Explicit legacy `capture: false` | Remains closed until an explicit choice of the current unified switch. |

`HostConfiguration` retains the empty display dictionary; `HostSession.start`
only applies visual-policy migration to its existing values.
`panelPresentationSettings(on:)` falls back to `DisplaySettings()` for a
missing display record. `DisplaySettings` and `FullscreenToolSettings` apply
the separate initializer/decoder defaults above. The existing decoder test
in `FullscreenToolSettingsTests` covers a present per-display object; it does
not establish that every pre-existing configuration has a global closed
default.

The actual daily 105 preference contains one display record with explicit
`fullscreenTools.enabled = false`; that saved choice is preserved. The
isolated business profile 04 has `displays: {}`, so its effective enabled
default is consistent with the first row. Only these preference fields were
read; no configuration original is included here. Their source byte hashes
and restricted field readbacks are indexed in the private proof. This is a
code/configuration comparison, not a live upgrade claim.

## Edge metadata

The installed application is `/Applications/Microsoft Edge.app`, bundle ID
`com.microsoft.edgemac`, version/build **158.0.4370.45**. A running process was
independently bound to that bundle and executable by the existing native
identity helper; `liveSignatureValid` was true and the live CDHash was
`424e2bd9c7e4bda559db71963a965072c55d7444`.
`Contents/Info.plist` SHA-256:
`5b70a26ec63dd318a36a49ac350e7d9d800ef1162c8a2f4058c994ad476158f0`.
Helper SHA-256:
`f9d2ca1c7069eb525227a97c6575a9638dc24c9ce37cc996249d0a7fe8bc6c5a`.

This confirms an available real Mac browser for later integration testing.
It proves no draft, attachment, drag-and-drop or browser-adapter result.
No tabs, history, profile/session contents or user documents were inspected.

## Private proof index

- Original proof: `/private/tmp/nearpane-v002-legacy-riftlet-readonly-gy0a8zos/proof.json`
- Original SHA-256: `2eed7d3918630b5df3140de9f4c77228053b83d7761f249a5cd89121c037ac11`
- Scope recorded inside: `READ_ONLY_OFFICIAL_RESOURCE_AND_APPLICATION_METADATA_NOT_PRODUCT_ACCEPTANCE`.
- The private original contains exact local source paths and limited preference
  readbacks. It is retained on the authorized Mac and is not copied into Git.

No result in this preparation changes the release's outstanding acceptance
requirements or turns an earlier failed/partial receipt into a pass.
