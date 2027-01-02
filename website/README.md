# Nearpane official website

The static website lives under `website/` and is independent of the native macOS app.

**Design baseline.** The first public Nearpane design was R2, titled “整个桌面。一侧掌握。”. This edition uses the original 2026-11-09 design project's source at `75b42ad01afccfffc5a83788e463450029865c91`. It supersedes the earlier GitHub screenshot reconstruction. The R2 stylesheet and interactive demo are preserved in `src/globals.css` and `src/components/product-demo.{tsx,css}`. The R2 wordmark is local to the homepage. The Mac app, site icons, social image and support pages retain the production artwork.

**Editing the homepage.** Edit `src/page.tsx`, `src/boards.tsx`, `src/information.tsx` and their scoped additions. Run `npm ci && npm run check && npm run build` in `website/src` with Node 22. Commit the updated static entry point and its two production assets (`index.html`, `assets/home.css`, `assets/home.js`) with the sources. Pages serves them directly. No client CDN dependencies are required. The original Tailwind reset precedes R2's rules. The existing `assets/styles.css` remains in use by the support pages.

The header and closing action retain neutral fallbacks. The existing release module runs after React hydration so it can update both links from the same verified manifest. The older preview WebP and its reconstructed script are not used by the interactive homepage.

**Hosting:** GitHub Pages, published by `.github/workflows/publish-nearpane-website.yml` from `main`. No Vercel, backend, framework, database, or paid build service is necessary.

**Custom domain:** `nearpane.com`, configured in the GitHub Pages repository settings. DNS remains with DNSPod. The repository's GitHub Actions Pages configuration is the publishing source; a `CNAME` file alone is not the domain binding.

**Local preview:** `cd website && python3 -m http.server 4173`, then open `http://localhost:4173`.

Only the website's demonstration state is changed in the browser. It does not control real macOS Spaces, record live microphone audio, or send actual screenshots.

Updates to the macOS project in `Sources/` and `Tests/` should not trigger a website deployment.

## Current public-release content

On a fresh installation the button board shows Notebook, To-do, Saytile and Screenshot in order. Music appears during playback when the board is idle. Voice recording requires an explicit click. Existing preferences survive an upgrade. The dot entry and Space Management are optional. The separate R4 desktop switcher remains in development. The continuous notebook opens to a blank writing area after a day change and 30 minutes of inactivity. Scroll down to reach earlier text. Dates and search live in the main window. Clicking the camera starts the default capture mode and opens the tray. The button board holds the three modes and the cancel control. `help.html`, `release-notes.html`, `privacy.html` and `credits.html` cover the public-release path.

[release.json](release.json) identifies the current public build, source commit, exact download URL, size, SHA-256 and scope of verification. [The Sparkle feed](updates/nearpane/appcast.xml) points to the signed update ZIP for the same release. Website edits leave already published packages and tags unchanged.

[release.js](assets/release.js) accepts qualified manifests in `READY_FOR_PUBLIC_READBACK` and `GO`. Only `GO` displays the final release notice. The script checks six verification flags, product identity, versioned tag and arm64 DMG name, compatibility and package metadata. The installation and update scopes are pinned to builds 132, 141, 143, 145, 147, 149 and 151. Builds 143, 145, 147, 149 and 151 require both installation and restart, recovery and outgoing update evidence. Builds 145, 147, 149 and 151 also pin verified music playback and exclude unverified screenshot attachment. Full product acceptance remains incomplete. The script rejects `/latest` and standalone LyricTile assets. A missing or invalid manifest preserves the static fallback. Check the release receipts separately to confirm which installation, upgrade and product tests actually ran.

The [0.0.13 release](https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.13) and [validation runs](https://github.com/haohongfei2001-png/nearpane/pull/75) cover build 133. For the historical 0.0.9 build, see the [GO receipt](../docs/releases/0.0.9/release-verification.json) and [public byte readbacks](../docs/releases/0.0.9/public-distribution-129.json).

The native music images are real Apple Music development captures of Josh Woodward's *Good To Go*, with original artwork and locally imported timed lyrics. The production lyric view was hosted by a capture-only shell, with an artwork descriptor repair. They are marketing demonstration captures, not package acceptance evidence. The visible caption and release page state this boundary. Original pixels are preserved by lossless WebP encoding; only the page viewport is cropped in CSS. `assets/music/provenance.json` records the exact original hashes, source commit and applicable attribution. Replace these with qualified final-host captures when available, preserving provenance.

Verification:

```sh
node website/tests/release.test.mjs
python3 -m http.server 4173 --directory website
# In a second process with Puppeteer and Chrome/Chromium installed:
node website/tests/browser.cjs
```

The browser test serves only this authored local site. It checks the desktop/mobile layout, the original R2 panel bounds, switching spaces, activating individual windows, drafting with screenshots and checking tasks, current module availability copy, the continuous-notebook section and body-only paper presentation with warehouse-only date/search access, original 4K music image loads and mode switch, release gating against GO, READY and HOLD states, separately labeled immutable historical downloads, document pages and horizontal overflow. It writes screenshots and a machine-readable receipt to `../website-verification` outside the published website. `WEBSITE_EVIDENCE_DIR`, `NEARPANE_WEBSITE_URL` and `CHROMIUM_BIN` may select another evidence directory, test server or installed Chrome/Chromium. The test uses a unique temporary browser profile and removes only that profile after closing the browser; it never accesses the user’s existing browser profile. It never attempts to download or execute a package.
