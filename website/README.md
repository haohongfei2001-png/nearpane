# Nearpane official website

The static website lives under `website/` and is independent of the native macOS app.

**Design baseline:** The homepage hero restores the approved 2026-11-10 R2 product-panel artwork from `assets/r2-original-product-panel.webp` (555×810), used as one intact visual asset rather than redrawn in HTML/CSS. This is a crop from the original website design screenshot, not a live native macOS capture. Preserve its aspect ratio and do not replace it with reconstructed windows or separate thumbnail cards.

**Hosting:** GitHub Pages, published by `.github/workflows/publish-nearpane-website.yml` from `main`. No Vercel, backend, framework, database, or paid build service is necessary.

**Custom domain:** `nearpane.com`, configured in the GitHub Pages repository settings. DNS remains with DNSPod. The repository's GitHub Actions Pages configuration is the publishing source; a `CNAME` file alone is not the domain binding.

**Local preview:** `cd website && python3 -m http.server 4173`, then open `http://localhost:4173`.

Only the website's demonstration state is changed in the browser. It does not control real macOS Spaces, record live microphone audio, or send actual screenshots.

Updates to the macOS project in `Sources/` and `Tests/` should not trigger a website deployment.

## Current public-release content

The homepage introduces the current Nearpane 0.0.9 product: Music Board (preinstalled and enabled), Screenshot Board / Riftlet (download on demand), File Board (built in and disabled by default), the continuous Notebook (built in and enabled), and To-do Board (built in and disabled by default). Spaces and Saytile voice input are not delivered in this release; future modules such as AI assistant, reading, calendar, clock and weather remain roadmap items. The notebook is one continuous paper surface; dates and search belong in its repository, while tasks remain a separate board. `help.html`, `release-notes.html`, `privacy.html` and `credits.html` cover the public-release path.

`release.json` is the public download gate. The current manifest reports Nearpane 0.0.9 (build 129), qualified by the original final [GO receipt](../docs/releases/0.0.9/release-verification.json) and [canonical public byte readbacks](../docs/releases/0.0.9/public-distribution-129.json). The frozen package source remains ef3ba873; later website and receipt commits do not rebuild or relabel its bytes. For a future release, keep `status: "HOLD"` until the exact Nearpane package has passed every required release check. `assets/release.js` only enables a direct DMG download when the manifest is internally complete, all six required verification flags are true, the exact product tag is `nearpane-v<version>`, the filename is a Nearpane arm64 DMG, and the source, compatibility, size and SHA-256 are provided. This metadata validation does not perform the underlying tests; release receipts must exist separately. It rejects `/latest` and standalone LyricTile assets. Malformed metadata and fetch errors preserve the release-notes HOLD fallback; the homepage uses neutral version-status copy.

The native music images are real Apple Music development captures of Josh Woodward's *Good To Go*, with original artwork and locally imported timed lyrics. The production lyric view was hosted by a capture-only shell, with an artwork descriptor repair. They are marketing demonstration captures, not package acceptance evidence. The visible caption and release page state this boundary. Original pixels are preserved by lossless WebP encoding; only the page viewport is cropped in CSS. `assets/music/provenance.json` records the exact original hashes, source commit and applicable attribution. Replace these with qualified final-host captures when available, preserving provenance.

Verification:

```sh
node website/tests/release.test.mjs
python3 -m http.server 4173 --directory website
# In a second process with Puppeteer and Chrome/Chromium installed:
node website/tests/browser.cjs
```

The browser test serves only this authored local site. It checks the desktop/mobile layout, the exact original R2 panel image and native aspect ratio, current module availability copy, the continuous-notebook section and body-only paper presentation with warehouse-only date/search access, original 4K music image loads and mode switch, release gating against GO, READY and HOLD states, separately labeled immutable historical downloads, document pages and horizontal overflow. It writes screenshots and a machine-readable receipt to `../website-verification` outside the published website. `WEBSITE_EVIDENCE_DIR`, `NEARPANE_WEBSITE_URL` and `CHROMIUM_BIN` may select another evidence directory, test server or installed Chrome/Chromium. The test uses a unique temporary browser profile and removes only that profile after closing the browser; it never accesses the user’s existing browser profile. It never attempts to download or execute a package.


### Original R2 homepage design

The product panel is restored directly from the approved 2026-11-10 06:33:08 R2 homepage screenshot as `assets/r2-original-product-panel.webp`, a 555×810 crop. Display this image as one intact visual composition with its native aspect ratio. Do not reconstruct the editor, sidecar, voice panel, capture tray or four workspace previews in CSS; do not replace the image with four individual thumbnail cards. The image is a website design reference, not a live native macOS capture. The homepage wordmark uses the currently approved blue brand asset `assets/brand/nearpane-logo.png`. The original 4K Music Board screenshots and `assets/music/provenance.json` remain unchanged.


## Website restoration baseline

The original R2 product-panel image is the hero visual source of truth. The surrounding page remains live HTML/CSS: headline, navigation, Music Board, Spaces status, screenshot/file module descriptions, continuous Notebook, To-do Board, module overview and download calls to action. The image itself must remain intact at its native 555:810 aspect ratio; no hand-recreated replacement or cropped thumbnail treatment.

Keep the current blue brand asset, current versioned signed download routing (`release.json` + `assets/release.js`), release notes, help, privacy and credits pages. Do not modify the release manifest, signed DMG, SHA-256, updater signature data, music screenshots or music provenance.
