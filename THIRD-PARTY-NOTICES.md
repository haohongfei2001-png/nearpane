# Nearpane third-party notices

The StageGroup window engine includes mechanisms from [Stage Manager 1.9.1](https://github.com/eugene-tea/stage-manager/tree/69a73665488243bf78982c6d523ac4e0850c1ddb), copyright © 2026 Eugene Tiutiunnyk, under the MIT License. The [complete upstream license](Engine/nearpane-window-engine/LICENSE.upstream) is included in the application. The [source manifests](Engine/nearpane-window-engine/origins) identify the original Git blob for each extraction and describe Nearpane adaptations.

The screenshot and voice components retain their respective notices alongside their packaged resources. Their source locks and notice inventories are listed in [Dependencies](Dependencies/README.md).

## Public packaging

The public package retains license notices for shared code even when its related
experimental module is not enabled or downloadable. License inclusion does not
claim that an unreleased module is available.

| Component | Verified source and license location in the package |
| --- | --- |
| Riftlet shared domain and browser resources | `Contents/Resources/Upstream/riftlet/` in the Host and official Riftlet module; version and individual file hashes in `Dependencies/domains.lock.json`. |
| mediaremote-adapter 0.9.0, revision `2ef957c736256cee7905c9f3f1c7e279087bf195` | BSD 3-Clause; music module `Contents/Resources/MediaRemote/LICENSE` and `SOURCE.json`. |
| Yams, revision `a27b21e0c81c5bf42049b897a62aaf387e80f279` | MIT; music module `Contents/Resources/MediaRemote/Yams-LICENSE`. The build checks the actual SwiftPM checkout revision before copying the original notice. |
| libyaml | MIT; music module `Contents/Resources/MediaRemote/libyaml-LICENSE`. |
| CPython private host helper | PSF license and component notices under Host `Contents/Resources/Automation/`; exact source and hash are pinned in `Dependencies/automation-runtime.json`. |
| Sparkle 2.10.1 | MIT and bundled acknowledgements; Host `Contents/Resources/Updates/SPARKLE-LICENSE.txt`, `source.json` and the original embedded framework resources. The production update channel verifies signed update archives. |
| Shared window engine and inactive development domains | Existing pinned original notices remain in `Contents/Resources/Upstream/`; the public runtime does not expose the unreleased modules. |

The music module uses LRCLIB (https://lrclib.net) and NetEase Cloud Music
(https://music.163.com) public endpoints to find optional online lyrics. Song
metadata, artwork and lyrics remain subject to their respective rights; this
software license does not grant rights to redistribute a song, recording, artwork
or lyric. Public marketing material must have its own permitted source.

## Electron and Chromium (Nearpane Dot)

The embedded dot panel uses [Electron 45.8.2](https://github.com/electron/electron/releases/tag/v45.8.2). The Electron MIT license and Chromium third-party notices are bundled in `Contents/Helpers/Nearpane Dot.app/Contents/Resources/` as `LICENSE` and `LICENSES.chromium.html`.
