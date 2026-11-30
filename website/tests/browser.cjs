// Tests only the authored local website in an isolated browser profile.
const puppeteer = require('puppeteer');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');

const manifest = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../release.json'), 'utf8'));
assert(['HOLD', 'READY_FOR_PUBLIC_READBACK', 'GO'].includes(manifest.status));

async function assertRelease(page, expected) {
  const dmgs = await page.$$eval('a[href$=".dmg"]', links => links.map(link => link.href));
  const status = await page.$eval('[data-release-status]', node => node.textContent);
  if (expected.status === 'HOLD') {
    assert.deepEqual(dmgs, []);
    assert.match(status, /正在准备/);
    return;
  }
  const target = expected.download.url;
  const ctas = await page.$$eval('a[data-download-link]', links => links.map(link => link.href));
  assert(ctas.length > 0 && ctas.every(url => url === target));
  assert(dmgs.length > 0 && dmgs.every(url => url === target));
  assert.equal(status, `Nearpane ${expected.version} · ${expected.status === 'GO' ? '正式发行' : '发布验证中'}`);
}

(async () => {
  const out = process.env.WEBSITE_EVIDENCE_DIR || path.resolve(__dirname, '../../../website-verification');
  fs.mkdirSync(out, { recursive: true });
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'nearpane-website-test-profile-'));
  let browser;
  try {
    browser = await puppeteer.launch({
      ...(process.env.CHROMIUM_BIN ? { executablePath: process.env.CHROMIUM_BIN } : {}),
      headless: true,
      userDataDir: profile,
      args: ['--no-sandbox', '--disable-setuid-sandbox', '--disable-dev-shm-usage', '--no-first-run', '--disable-extensions']
    });
    const report = { kind: 'isolated-static-site-browser-test', sourceCommit: process.env.NEARPANE_WEBSITE_SOURCE_COMMIT || null, browser: await browser.version(), baseURL: process.env.NEARPANE_WEBSITE_URL || 'http://127.0.0.1:4173/', date: new Date().toISOString(), checks: [], screenshots: [], errors: [] };
    for (const viewport of [{ name: 'desktop-1440', width: 1440, height: 900 }, { name: 'desktop-1536', width: 1536, height: 960 }, { name: 'mobile', width: 390, height: 844 }]) {
      const page = await browser.newPage();
      await page.setViewport({ width: viewport.width, height: viewport.height, deviceScaleFactor: 1 });
      page.on('pageerror', error => report.errors.push(String(error)));
      await page.goto(report.baseURL, { waitUntil: 'networkidle0' });
      assert.equal(await page.$eval('main > section:nth-child(2)', el => el.id), 'music');
      await assertRelease(page, manifest);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      const heroSpaces = await page.evaluate(() => document.querySelectorAll('.space-row').length);
      assert.equal(heroSpaces, 4, 'Hero must restore the four original R2 workspace previews');
      const previewImages = await page.evaluate(() => [...document.querySelectorAll('.space-row img')].map(img => ({src: img.getAttribute('src'), loaded: img.complete && img.naturalWidth > 0})));
      assert.equal(previewImages.length, 4);
      assert(await page.$eval('.hero-machine', el => el.getBoundingClientRect().width <= 521 || innerWidth < 981), 'Desktop hero product panel must retain the compact R2 width');
      assert(await page.$eval('.space-row img', img => img.naturalWidth >= 175 && img.naturalHeight >= 97), 'Workspace preview must not be upscaled from a tiny placeholder');
      assert(previewImages.every(image => image.loaded && image.src.startsWith('assets/spaces/space-')), 'All original R2 workspace preview images must load');
      const localAnchors = await page.evaluate(() => [...document.querySelectorAll('a[href^="#"]')].map(link => link.getAttribute('href')).filter(href => href.length > 1));
      assert(await page.evaluate(anchors => anchors.every(id => document.getElementById(id.slice(1))), localAnchors), 'All in-page navigation targets must exist');
      const heroImageRequests = [];
      page.on('requestfailed', request => heroImageRequests.push(request.url()));
      assert.equal(await page.$eval('#music-scene', img => img.getAttribute('src')), 'assets/music/desktop-controls.webp');
      assert.equal(await page.$eval('#music-scene', img => img.complete && img.naturalWidth === 3840), true, 'Original 4K music capture must load at native dimensions');
      assert.equal(await page.$eval('.hero-media-bottom span', node => node.textContent.includes('用手势感受切换')), true);
      await page.screenshot({ path: path.join(out, viewport.name + '-hero.png') });
      report.screenshots.push(viewport.name + '-hero.png');
      await page.$eval('#music', el => el.scrollIntoView());
      await page.$eval('#music-scene', img => img.decode());
      await (await page.$('#music')).screenshot({ path: path.join(out, viewport.name + '-music.png') });
      report.screenshots.push(viewport.name + '-music.png');
      await page.click('[data-music-view="reading"]');
      assert.equal(await page.$eval('[data-music-view="reading"]', el => el.getAttribute('aria-pressed')), 'true');
      assert((await page.$eval('#music-scene', el => el.getAttribute('src'))).endsWith('desktop-reading.webp'));
      await page.$eval('#music-scene', img => img.decode());
      await (await page.$('.music-showcase')).screenshot({ path: path.join(out, viewport.name + '-reading.png') });
      report.screenshots.push(viewport.name + '-reading.png');
      await page.goto(report.baseURL + 'release-notes.html', { waitUntil: 'networkidle0' });
      await assertRelease(page, manifest);
      assert.equal(await page.$eval('.release-integrity', el => el.hidden), manifest.status === 'HOLD');
      if (manifest.status !== 'HOLD') {
        assert.equal(await page.$eval('[data-release-sha256]', el => el.textContent), manifest.download.sha256);
      }
      await page.screenshot({ path: path.join(out, viewport.name + '-release.png') });
      report.screenshots.push(viewport.name + '-release.png');
      for (const file of ['help.html', 'privacy.html', 'credits.html']) {
        const response = await page.goto(report.baseURL + file, { waitUntil: 'networkidle0' });
        // A second viewport may revalidate an already loaded HTML page.
        assert(response && (response.ok() || response.status() === 304), file + ': HTTP ' + response?.status());
        assert(await page.$('h1'));
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
        if (file === 'help.html' && viewport.name === 'desktop') {
          await page.screenshot({ path: path.join(out, 'desktop-help.png') });
          report.screenshots.push('desktop-help.png');
        }
      }
      report.checks.push({ viewport: viewport.name, size: [viewport.width, viewport.height], musicImmediatelyAfterHero: true, heroWindowPreviewCount: 4, heroSpaceCount: 4, realImagesLoaded: true, modeSwitchPassed: true, releaseState: manifest.status, downloadLinksMatchManifest: true, allHelpPagesLoadWithoutOverflow: true });
      await page.close();
    }
    // Preserve a browser-level HOLD case when the deployed manifest advances.
    if (manifest.status !== 'HOLD') {
      const holdPage = await browser.newPage();
      const hold = { ...manifest, status: 'HOLD', download: null };
      const manifestURL = new URL('release.json', report.baseURL).href;
      await holdPage.setRequestInterception(true);
      holdPage.on('request', request => {
        if (request.url() === manifestURL) {
          return request.respond({ status: 200, contentType: 'application/json', body: JSON.stringify(hold) });
        }
        return request.continue();
      });
      await holdPage.goto(report.baseURL + 'release-notes.html', { waitUntil: 'networkidle0' });
      await assertRelease(holdPage, hold);
      assert(await holdPage.$eval('.release-integrity', el => el.hidden));
      await holdPage.close();
      report.checks.push({ releaseState: 'HOLD', fixtureManifest: true, exposesNoDownload: true });
    }
    assert.equal(report.errors.length, 0);
    fs.writeFileSync(path.join(out, 'verification.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report));
  } finally {
    if (browser) await browser.close();
    fs.rmSync(profile, { recursive: true, force: true });
  }
})().catch(error => { console.error(error); process.exit(1); });
