# Nearpane official website

The static website lives under `website/` and is independent of the native macOS app.

**Design baseline:** The user selected the earlier R2 website hero, "整个桌面。一侧掌握。", as the approved visual reference. This is a **reconstruction from the approved R2 screenshots**, not the exact original Sites source archive. Keep this distinction when editing.

**Hosting:** GitHub Pages, published by `.github/workflows/publish-nearpane-website.yml` from `main`. No Vercel, backend, framework, database, or paid build service is necessary.

**Custom domain:** `nearpane.com`, configured in the GitHub Pages repository settings. DNS remains with DNSPod. The repository's GitHub Actions Pages configuration is the publishing source; a `CNAME` file alone is not the domain binding.

**Local preview:** `cd website && python3 -m http.server 4173`, then open `http://localhost:4173`.

Only the website's demonstration state is changed in the browser. It does not control real macOS Spaces, record live microphone audio, or send actual screenshots.

Updates to the macOS project in `Sources/` and `Tests/` should not trigger a website deployment.

## 0.0.0 public-release addition

The approved hero and overall layout remain in place. The music-board section follows the hero; the continuous-notebook section is a single paper-like writing surface, not a collection of cards. The sidebar paper shows only continuous prose; dates and search belong to the repository, while tasks use a separate board. The existing Spaces, voice and future-module demonstrations remain explicitly marked as unreleased. `help.html`, `release-notes.html`, `privacy.html` and `credits.html` cover the public-release path.

`release.json` is the public download gate. Keep `status: "HOLD"` until the final **Nearpane** package has passed every required release check. `assets/release.js` only enables a direct DMG download when the manifest is internally complete, the six required verification flags are true, the exact product tag is `nearpane-v<version>`, the filename is a Nearpane arm64 DMG, and the source, compatibility, size and SHA-256 are provided. This metadata validation does not perform the underlying tests; the release owner must supply actual receipts. It rejects `/latest` and standalone LyricTile assets. Malformed metadata and fetch errors preserve the static HOLD state.

The native music images are real Apple Music development captures of Josh Woodward's *Good To Go*, with original artwork and locally imported timed lyrics. The production lyric view was hosted by a capture-only shell, with an artwork descriptor repair. They **are not final 0.0.0 package acceptance evidence**. The visible caption and release page state this boundary. Original pixels are preserved by lossless WebP encoding; only the page viewport is cropped in CSS. `assets/music/provenance.json` records the exact original hashes, source commit and applicable attribution. Replace these with qualified final-host captures when available, preserving provenance.

Verification:

```sh
node website/tests/release.test.mjs
python3 -m http.server 4173 --directory website
# In a second process with Puppeteer and Chrome/Chromium installed:
node website/tests/browser.cjs
```

The browser test serves only this authored local site. It checks the desktop/mobile layout, the continuous-notebook section and body-only paper presentation with warehouse-only date/search access, actual image loads and mode switch, current-download gating under HOLD, separately labeled immutable historical downloads, document pages and horizontal overflow. It writes screenshots and a machine-readable receipt to `../website-verification` outside the published website. `WEBSITE_EVIDENCE_DIR`, `NEARPANE_WEBSITE_URL` and `CHROMIUM_BIN` may select another evidence directory, test server or installed Chrome/Chromium. The test uses a unique temporary browser profile and removes only that profile after closing the browser; it never accesses the user’s existing browser profile. It never attempts to download or execute a package.


### Original R2 homepage panel

The homepage hero uses `assets/r2-original-product-panel.webp`, a 555×810 crop from the approved 2026-11-10 06:33:08 R2 homepage screenshot. It restores the complete original panel as one visual composition; it is a website design reference image, not a live native macOS capture. The original 4K Music Board screenshots and `assets/music/provenance.json` remain unchanged.


## Website restoration baseline

The homepage visual foundation is restored from the approved R2 design restoration (commit `1dbcc235e4539782aa053e9506eb8104e6dd9ed8`), which includes the original HTML/CSS composition and the four workspace preview assets. The flattened screenshot-overlay hero has been removed. The current Music Board section, current 0.0.5 signed download routing (`release.json` + `assets/release.js`), continuous-notebook section, and existing help/release-notes/privacy/credits pages are retained. The release manifest, updater signature data, DMG and Music Board provenance are not changed.


Final approved R2 rollback: 2026-12-06, PR #55, merge commit `498b0b3671f1cb20483b3d7fcc2ab09970769442`. This restores the four original workspace preview assets and authored hero composition while retaining the current Music Board, notebook, release downloads and document pages.
