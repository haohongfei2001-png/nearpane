// Tests only the authored local website in an isolated browser profile.
const puppeteer = require('puppeteer');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');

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
      args: ['--no-first-run', '--disable-extensions']
    });
    const report = { kind: 'isolated-static-site-browser-test', sourceCommit: process.env.NEARPANE_WEBSITE_SOURCE_COMMIT || null, browser: await browser.version(), baseURL: process.env.NEARPANE_WEBSITE_URL || 'http://127.0.0.1:4173/', date: new Date().toISOString(), checks: [], screenshots: [], errors: [] };
    for (const viewport of [{ name: 'desktop', width: 1440, height: 1000 }, { name: 'mobile', width: 390, height: 844 }]) {
      const page = await browser.newPage();
      await page.setViewport({ width: viewport.width, height: viewport.height, deviceScaleFactor: 1 });
      page.on('pageerror', error => report.errors.push(String(error)));
      await page.goto(report.baseURL, { waitUntil: 'networkidle0' });
      assert.equal(await page.$eval('main > section:nth-child(2)', el => el.id), 'music');
      assert.equal((await page.$$('a[href$=".dmg"]')).length, 0);
      assert((await page.$eval('[data-release-status]', el => el.textContent)).includes('正在准备'));
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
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
      assert.equal((await page.$$('a[href$=".dmg"]')).length, 0);
      assert(await page.$eval('.release-integrity', el => el.hidden));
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
      report.checks.push({ viewport: viewport.name, size: [viewport.width, viewport.height], musicImmediatelyAfterHero: true, realImagesLoaded: true, modeSwitchPassed: true, HOLDExposesNoDownload: true, allHelpPagesLoadWithoutOverflow: true });
      await page.close();
    }
    assert.equal(report.errors.length, 0);
    fs.writeFileSync(path.join(out, 'verification.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report));
  } finally {
    if (browser) await browser.close();
    fs.rmSync(profile, { recursive: true, force: true });
  }
})().catch(error => { console.error(error); process.exit(1); });
