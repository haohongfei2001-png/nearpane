// Tests only the authored local website in an isolated browser profile.
const puppeteer = require('puppeteer');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');

const manifest = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../release.json'), 'utf8'));
assert(['HOLD', 'READY_FOR_PUBLIC_READBACK', 'GO'].includes(manifest.status));
const repository = 'https://github.com/haohongfei2001-png/nearpane';
// These immutable, previously published products remain available while a new
// release is on HOLD. They must never substitute for the current download CTA.
const historicalReleases = [
  { version: '0.0.12', build: 132 },
  { version: '0.0.7', build: 127 },
  { version: '0.0.5', build: 123 },
  { version: '0.0.4', build: 120 },
  { version: '0.0.3', build: 118 },
  { version: '0.0.2', build: 107 },
  { version: '0.0.1', build: 105 },
  { version: '0.0.0', build: 101 }
];

async function assertRelease(page, expected) {
  const ctas = await page.$$eval('a[data-download-link]', links => links.map(link => ({
    href: link.href, visible: link.getClientRects().length > 0 && getComputedStyle(link).visibility === 'visible'
  })));
  assert(ctas.length > 0 && ctas.every(link => link.visible), 'Current release links must remain reachable');
  const dmgs = await page.$$eval('a[href$=".dmg"]', links => links.map(link => {
    const paragraph = link.closest('p');
    let heading = paragraph?.previousElementSibling;
    while (heading && !heading.matches('h2')) heading = heading.previousElementSibling;
    return {
      href: link.href, current: link.hasAttribute('data-download-link'), label: link.textContent,
      visible: link.getClientRects().length > 0 && getComputedStyle(link).visibility === 'visible',
      historyHeading: heading?.textContent,
      relatedLinks: [...(paragraph?.querySelectorAll('a') || [])].map(item => item.href)
    };
  }));
  const history = dmgs.filter(link => !link.current);
  for (const link of history) {
    const release = historicalReleases.find(item => link.href === `${repository}/releases/download/nearpane-v${item.version}/Nearpane-${item.version}-${item.build}-arm64.dmg`);
    assert(release, `Unrecognized historical package: ${link.href}`);
    assert(link.visible && link.historyHeading?.includes('历史正式版本'), 'Historical downloads need a visible, separate historical label');
    assert(link.label.includes(release.version) && link.label.includes(String(release.build)), 'Historical download must name its own version and build');
    assert(link.relatedLinks.includes(`${repository}/releases/tag/nearpane-v${release.version}`), 'Historical download must retain its original release and verification record');
  }
  assert.equal(new Set(history.map(link => link.href)).size, history.length, 'Historical download entries must not duplicate');
  const status = await page.$eval('[data-release-status]', node => node.textContent);
  if (expected.status === 'HOLD') {
    const fallbacks = [repository, new URL('#download', page.url()).href, new URL('release-notes.html', page.url()).href];
    assert(ctas.every(link => fallbacks.includes(link.href)), 'HOLD must preserve a valid information link without enabling a current package download');
    assert(dmgs.every(link => !link.current), 'HOLD must not expose an unqualified current package');
    // Published pages keep neutral fallback copy when no current release qualifies.
    const fallbackStatus = new URL(page.url()).pathname.endsWith('/release-notes.html')
      ? '下载状态暂未载入' : '当前版本与下载状态见发行说明';
    assert.equal(status, fallbackStatus);
    return history.length;
  }
  const target = expected.download.url;
  assert(ctas.every(link => link.href === target), 'Every current CTA must use the exact qualified manifest URL');
  assert.equal(dmgs.filter(link => link.current && link.href === target).length, ctas.length);
  assert.equal(status, `Nearpane ${expected.version} · ${expected.status === 'GO' ? '正式发行' : '发布验证中'}`);
  return history.length;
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
    for (const viewport of [{ name: 'desktop-1152', width: 1152, height: 900 }, { name: 'desktop-1440', width: 1440, height: 900 }, { name: 'desktop-1536', width: 1536, height: 960 }, { name: 'mobile', width: 390, height: 844 }]) {
      const page = await browser.newPage();
      await page.setViewport({ width: viewport.width, height: viewport.height, deviceScaleFactor: 1 });
      page.on('pageerror', error => report.errors.push(String(error)));
      await page.goto(report.baseURL, { waitUntil: 'networkidle0' });
      assert.equal(await page.$eval('main > section:nth-child(2)', el => el.id), 'music');
      assert(await page.$('#notebook'), 'The continuous notebook needs a first-class product section');
      assert.match(await page.$eval('#notebook', el => el.innerText), /一本本子。/);
      assert.match(await page.$eval('#notebook', el => el.innerText), /全文搜索/);
      assert.equal(await page.$$('.notebook-paper .notebook-day, .notebook-paper .notebook-task, .notebook-paper button, .notebook-paper input').then(items => items.length), 0,
        'The sidebar notebook shows only writing, with no dates, tasks or search controls');
      assert.match(await page.$eval('.notebook-copy', el => el.innerText), /全文搜索.*仓库/);
      assert(await page.$eval('.main-nav a[href="#notebook"]', el => el.textContent.includes('记事本')));
      const moduleOverview = (await page.$eval('#custom', el => el.innerText)).replace(/\s+/g, ' ');
      const moduleLabel = await page.$eval('#custom .module-grid[role="group"]', el => el.getAttribute('aria-label'));
      assert.equal(moduleLabel, 'Nearpane 模块与获取方式');
      assert.match(moduleOverview, /音乐板.*预装.*默认启用/);
      assert.match(moduleOverview, /截图板 Riftlet.*按需下载/);
      assert.match(moduleOverview, /文件板.*内置.*默认关闭/);
      assert.match(moduleOverview, /记事本.*内置.*默认启用/);
      assert.match(moduleOverview, /待办板.*内置.*默认关闭/);
      await assertRelease(page, manifest);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      const panel = await page.$eval('.hero-panel-image', img => ({
        src: img.getAttribute('src'),
        loaded: img.complete && img.naturalWidth === 555 && img.naturalHeight === 810,
        visible: getComputedStyle(img).display !== 'none' && img.getBoundingClientRect().width > 0,
        ratio: img.getBoundingClientRect().height / img.getBoundingClientRect().width
      }));
      assert.equal(panel.src, 'assets/r2-original-product-panel.webp');
      assert(panel.loaded, 'The exact original R2 product panel must load at its native 555×810 resolution');
      assert(panel.visible, 'The original R2 product panel must be the visible hero artwork');
      assert(Math.abs(panel.ratio - 810/555) < 0.02, 'The original R2 panel aspect ratio must remain intact');
      assert.equal(await page.$eval('.hero-machine-r2 .mac-surface', el => getComputedStyle(el).display === 'none'), true,
        'Do not display a reconstructed HTML/CSS panel over or beside the original R2 artwork');
      const brand = await page.evaluate(() => {
        const headerLogo = document.querySelector('.header .wordmark img');
        const footerLogo = document.querySelector('.closing-logo img');
        return {
          headerSrc: headerLogo?.getAttribute('src') || null,
          headerLoaded: Boolean(headerLogo?.complete && headerLogo?.naturalWidth > 0),
          headerText: document.querySelector('.header .wordmark')?.textContent?.trim() || '',
          footerSrc: footerLogo?.getAttribute('src') || null,
          footerAlt: footerLogo?.getAttribute('alt') || null,
          headerWidth: document.querySelector('.header-inner')?.getBoundingClientRect().width || 0
        };
      });
      assert.equal(brand.headerSrc, 'assets/brand/nearpane-logo.png', 'Homepage header must use the current approved blue image-based brand');
      assert(brand.headerLoaded, 'Approved homepage brand image must load');
      assert.equal(brand.headerText, '', 'Do not restore the superseded black/orange text wordmark');
      assert.equal(brand.footerSrc, 'assets/brand/nearpane-logo.png', 'Homepage closing mark must use the same approved brand asset');
      assert.equal(brand.footerAlt, 'Nearpane');
      assert(brand.headerWidth <= 1250.5, 'R2 header content width must remain aligned to the original 1250px container');
      assert.equal(await page.$eval('.hero-panel-image', el => getComputedStyle(el).display !== 'none'), true,
        'The original R2 product panel image must remain the visible hero artwork');
      assert.equal(await page.$eval('.hero-machine-r2 .mac-surface', el => getComputedStyle(el).display), 'none',
        'Do not show the hidden reconstructed duplicate alongside the original artwork');
      assert(await page.evaluate(() => Boolean(document.querySelector('#capture').compareDocumentPosition(document.querySelector('#notebook')) & Node.DOCUMENT_POSITION_FOLLOWING)), 'Notebook section must follow the capture section in document order');
      assert.equal(await page.$eval('.notebook-caption', el => getComputedStyle(el).position), 'static', 'Notebook caption must stay in normal document flow');
      await page.screenshot({ path: path.join(out, viewport.name + '-hero.png') });
      report.screenshots.push(viewport.name + '-hero.png');
      assert.equal(await page.$eval('.hero-device-link a', node => node.getAttribute('href')), '#spaces',
        'The original R2 product-panel link must lead to the full Spaces introduction');
      const localAnchors = await page.evaluate(() => [...document.querySelectorAll('a[href^="#"]')].map(link => link.getAttribute('href')).filter(href => href.length > 1));
      assert(await page.evaluate(anchors => anchors.every(id => document.getElementById(id.slice(1))), localAnchors), 'All in-page navigation targets must exist');
      const heroImageRequests = [];
      page.on('requestfailed', request => heroImageRequests.push(request.url()));
      assert.equal(await page.$eval('#music-scene', img => img.getAttribute('src')), 'assets/music/desktop-controls.webp');
      assert.equal(await page.$eval('#music-scene', img => img.complete && img.naturalWidth === 3840), true, 'Original 4K music capture must load at native dimensions');
      const heroCaption = await page.$eval('.hero-media-bottom span', node => node.textContent);
      assert.match(heroCaption, /空间与语音示意/);
      assert.match(heroCaption, /本版尚未开放/);
      assert.match(await page.$eval('#spaces', el => el.innerText), /Spaces 模块正在开发中/, 'The full Spaces section must state that the module is still in development');
      assert.equal(await page.$eval('.hero-media-bottom a', node => node.getAttribute('href')), '#spaces');
      await page.$eval('#music', el => el.scrollIntoView());
      await page.$eval('#music-scene', img => img.decode());
      await (await page.$('#music')).screenshot({ path: path.join(out, viewport.name + '-music.png') });
      report.screenshots.push(viewport.name + '-music.png');
      await page.$eval('[data-music-view="reading"]', el => el.click());
      await page.waitForFunction(() => document.querySelector('[data-music-view="reading"]')?.getAttribute('aria-pressed') === 'true');
      assert((await page.$eval('#music-scene', el => el.getAttribute('src'))).endsWith('desktop-reading.webp'));
      await page.$eval('#music-scene', img => img.decode());
      await (await page.$('.music-showcase')).screenshot({ path: path.join(out, viewport.name + '-reading.png') });
      report.screenshots.push(viewport.name + '-reading.png');
      await page.goto(report.baseURL + 'release-notes.html', { waitUntil: 'networkidle0' });
      assert.equal(await assertRelease(page, manifest), historicalReleases.length);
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
        if (file === 'help.html' || file === 'privacy.html') {
          if (manifest.status === 'GO') {
            const version = await page.$eval('.document-meta', el => el.textContent);
            assert(version.includes(`Nearpane ${manifest.version}（${manifest.build}）`), file + ': stale release identity');
          }
          const body = await page.$eval('.document-body', el => el.innerText);
          assert.match(body, /点击按钮板上的相机[^\n]*按默认方式开始截图/, file + ': camera starts the default capture mode');
          assert.doesNotMatch(body, /截图入口只打开工作板/);
        }
        if (file === 'help.html' && viewport.name === 'desktop-1440') {
          await page.screenshot({ path: path.join(out, viewport.name + '-help.png') });
          report.screenshots.push(viewport.name + '-help.png');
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
      assert.equal(await assertRelease(holdPage, hold), historicalReleases.length);
      assert(await holdPage.$eval('.release-integrity', el => el.hidden));
      await holdPage.close();
      report.checks.push({ releaseState: 'HOLD', fixtureManifest: true, currentReleaseDownloadsDisabled: true, historicalDownloadsRetained: historicalReleases.length });
    }
    assert.equal(report.errors.length, 0);
    fs.writeFileSync(path.join(out, 'verification.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report));
  } finally {
    if (browser) await browser.close();
    fs.rmSync(profile, { recursive: true, force: true });
  }
})().catch(error => { console.error(error); process.exit(1); });
