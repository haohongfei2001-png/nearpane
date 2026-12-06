# Nearpane official website

The static website lives under `website/` and is independent of the native macOS app.

**Design baseline:** The user selected the earlier R2 website hero, "整个桌面。一侧掌握。", as the approved visual reference. This is a **reconstruction from the approved R2 screenshots**, not the exact original Sites source archive. Keep this distinction when editing.

**Hosting:** GitHub Pages, published by `.github/workflows/publish-nearpane-website.yml` from `main`. No Vercel, backend, framework, database, or paid build service is necessary.

**Custom domain:** `nearpane.com`, configured in the GitHub Pages repository settings. DNS remains with DNSPod. The repository's GitHub Actions Pages configuration is the publishing source; a `CNAME` file alone is not the domain binding.

**Local preview:** `cd website && python3 -m http.server 4173`, then open `http://localhost:4173`.

Only the website's demonstration state is changed in the browser. It does not control real macOS Spaces, record live microphone audio, or send actual screenshots.

Updates to the macOS project in `Sources/` and `Tests/` should not trigger a website deployment.

## Current public-release content

The approved hero and overall layout remain in place. The music-board section follows the hero; the continuous-notebook section is a single paper-like writing surface, not a collection of cards. The sidebar paper shows only continuous prose; dates and search belong to the repository, while tasks use a separate board. The existing Spaces, voice and future-module demonstrations remain explicitly marked as unreleased. `help.html`, `release-notes.html`, `privacy.html` and `credits.html` cover the public-release path.

`release.json` is the public download gate. The current manifest reports Nearpane 0.0.5 (build 123) with status `GO`. For a future release, keep `status: "HOLD"` until the exact Nearpane package has passed every required release check. `assets/release.js` only enables a direct DMG download when the manifest is internally complete, all six required verification flags are true, the exact product tag is `nearpane-v<version>`, the filename is a Nearpane arm64 DMG, and the source, compatibility, size and SHA-256 are provided. This metadata validation does not perform the underlying tests; release receipts must exist separately. It rejects `/latest` and standalone LyricTile assets. Malformed metadata and fetch errors preserve the release-notes HOLD fallback; the homepage uses neutral version-status copy.

The native music images are real Apple Music development captures of Josh Woodward's *Good To Go*, with original artwork and locally imported timed lyrics. The production lyric view was hosted by a capture-only shell, with an artwork descriptor repair. They are marketing demonstration captures, not package acceptance evidence. The visible caption and release page state this boundary. Original pixels are preserved by lossless WebP encoding; only the page viewport is cropped in CSS. `assets/music/provenance.json` records the exact original hashes, source commit and applicable attribution. Replace these with qualified final-host captures when available, preserving provenance.

Verification:

```sh
node website/tests/release.test.mjs
python3 -m http.server 4173 --directory website
# In a second process with Puppeteer and Chrome/Chromium installed:
node website/tests/browser.cjs
```

The browser test serves only this authored local site. It checks the desktop/mobile layout, the continuous-notebook section and body-only paper presentation with warehouse-only date/search access, actual image loads and mode switch, release gating against GO, READY and HOLD states, separately labeled immutable historical downloads, document pages and horizontal overflow. It writes screenshots and a machine-readable receipt to `../website-verification` outside the published website. `WEBSITE_EVIDENCE_DIR`, `NEARPANE_WEBSITE_URL` and `CHROMIUM_BIN` may select another evidence directory, test server or installed Chrome/Chromium. The test uses a unique temporary browser profile and removes only that profile after closing the browser; it never accesses the user’s existing browser profile. It never attempts to download or execute a package.


### Original R2 homepage design

The approved visual reference is the 2026-11-10 06:33:08 R2 homepage screenshot. The live hero is authored HTML/CSS, not a flattened full-panel screenshot. Its four individual workspace previews live in `assets/spaces/` and preserve the original four-window compositions. Each crop contains its original row frame and must remain fully visible at its native aspect ratio with `object-fit: contain`; do not crop it with `cover`, place it inside a second padded card, replace it with gray CSS line placeholders, or flatten the entire hero. The homepage header and closing wordmark use the current blue image-based brand asset `assets/brand/nearpane-logo.png`, not the superseded black/orange text wordmark. The original 4K Music Board screenshots and `assets/music/provenance.json` remain unchanged.


## Website restoration baseline

The homepage follows the approved R2 composition: a two-column editorial hero, authored desktop/editor artwork, a sidecar, and four separate workspace preview rows. The hero remains authored HTML/CSS; the four screenshot-derived workspace crops are individual assets that fill their row directly. Do not use a flattened full-panel screenshot, a second padded card around each crop, `object-fit: cover` or other cropping, or generic gray CSS line placeholders. Keep the original preview crops uncropped with `object-fit: contain`.

The homepage header and closing wordmark use the current blue image-based brand asset `assets/brand/nearpane-logo.png`. Retain the current Music Board section, continuous-notebook section, 0.0.5 signed download routing (`release.json` + `assets/release.js`), and existing help/release-notes/privacy/credits pages. Visual restoration must not change the release manifest, updater signature data, DMG, or Music Board provenance.
