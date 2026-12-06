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
      await assertRelease(page, manifest);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      const heroSpaces = await page.evaluate(() => [...document.querySelectorAll('.space-row')].map(row => ({
        src: row.querySelector('.space-visual img')?.getAttribute('src'),
        loaded: Boolean(row.querySelector('.space-visual img')?.complete && row.querySelector('.space-visual img')?.naturalWidth > 0),
        selected: row.classList.contains('is-selected'),
        pressed: row.getAttribute('aria-pressed'),
        objectFit: getComputedStyle(row.querySelector('.space-visual img')).objectFit,
        imageWidth: row.querySelector('.space-visual img').getBoundingClientRect().width,
        imageHeight: row.querySelector('.space-visual img').getBoundingClientRect().height,
        rowWidth: row.getBoundingClientRect().width,
        rowHeight: row.getBoundingClientRect().height,
        naturalWidth: row.querySelector('.space-visual img').naturalWidth,
        naturalHeight: row.querySelector('.space-visual img').naturalHeight
      })));
      assert.equal(heroSpaces.length, 4, 'The approved R2 hero must retain all four real workspace preview assets');
      assert.deepEqual(heroSpaces.map(row => row.src), [
        'assets/spaces/space-study.webp',
        'assets/spaces/space-writing.webp',
        'assets/spaces/space-design.webp',
        'assets/spaces/space-build.webp'
      ]);
      assert(heroSpaces.every(row => row.loaded), 'Every R2 workspace preview asset must load successfully');
      assert(heroSpaces.every(row => row.objectFit === 'contain' &&
        Math.abs(row.imageWidth - row.rowWidth) < 1 &&
        Math.abs(row.imageHeight - row.rowHeight) < 1 &&
        (viewport.width <= 690 || Math.abs((row.rowWidth / row.rowHeight) - (row.naturalWidth / row.naturalHeight)) < 0.4)),
        'Each original R2 preview crop must remain uncropped and keep its natural aspect ratio');
      assert.equal(heroSpaces.filter(row => row.selected).length, 1, 'Exactly one original R2 workspace must be selected');
      if (viewport.width > 980) {
        const layout = await page.evaluate(() => {
          const rect = selector => document.querySelector(selector).getBoundingClientRect();
          const columns = getComputedStyle(document.querySelector('.hero')).gridTemplateColumns.split(' ').map(value => parseFloat(value));
          return {
            heroColumnRatio: columns[0] / columns[1],
            machineWidth: rect('.hero-machine').width,
            sidecarWidth: rect('.sidecar').width,
            voiceHeight: rect('.voice-mini').height,
            thumbHeight: rect('.thumb').height,
            workspaceTopGap: parseFloat(getComputedStyle(document.querySelector('.space-stack')).marginTop)
          };
        });
        assert(layout.heroColumnRatio >= 1.25 && layout.heroColumnRatio <= 1.38,
          'R2 hero must retain the wider editorial copy column and narrower product panel');
        assert(layout.sidecarWidth / layout.machineWidth >= 0.27 && layout.sidecarWidth / layout.machineWidth <= 0.33,
          'The right-side workspace rail must retain the original narrow proportion');
        assert(layout.voiceHeight >= 80 && layout.voiceHeight <= 105,
          'The voice preview must remain compact rather than consuming the workspace area');
        assert(layout.thumbHeight >= 36 && layout.thumbHeight <= 42,
          'The capture tray must use compact two-row thumbnails');
        assert(layout.workspaceTopGap >= 28 && layout.workspaceTopGap <= 36,
          'Keep the deliberate separation between the capture tray and workspace previews');
      }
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
      assert.equal(await page.$eval('.hero-machine .mac-surface', el => getComputedStyle(el).display !== 'none'), true,
        'The original live HTML/CSS hero composition must be rendered; no screenshot overlay substitution');
      assert.equal(await page.$('.hero-panel-image'), null, 'Do not replace the original R2 hero with a flattened screenshot');
      assert(await page.evaluate(() => Boolean(document.querySelector('#capture').compareDocumentPosition(document.querySelector('#notebook')) & Node.DOCUMENT_POSITION_FOLLOWING)), 'Notebook section must follow the capture section in document order');
      assert.equal(await page.$eval('.notebook-caption', el => getComputedStyle(el).position), 'static', 'Notebook caption must stay in normal document flow');
      await page.screenshot({ path: path.join(out, viewport.name + '-hero.png') });
      report.screenshots.push(viewport.name + '-hero.png');
      await page.click('#try-space');
      assert.equal(await page.$eval('.space-row[data-space="1"]', el => el.classList.contains('is-selected')), true,
        'The original R2 workspace switching interaction must remain functional');
      await page.click('.space-row[data-space="0"]');
      assert.equal(await page.$eval('.space-row[data-space="0"]', el => el.classList.contains('is-selected')), true);
      const localAnchors = await page.evaluate(() => [...document.querySelectorAll('a[href^="#"]')].map(link => link.getAttribute('href')).filter(href => href.length > 1));
      assert(await page.evaluate(anchors => anchors.every(id => document.getElementById(id.slice(1))), localAnchors), 'All in-page navigation targets must exist');
      const heroImageRequests = [];
      page.on('requestfailed', request => heroImageRequests.push(request.url()));
      assert.equal(await page.$eval('#music-scene', img => img.getAttribute('src')), 'assets/music/desktop-controls.webp');
      assert.equal(await page.$eval('#music-scene', img => img.complete && img.naturalWidth === 3840), true, 'Original 4K music capture must load at native dimensions');
      const heroCaption = await page.$eval('.hero-media-bottom span', node => node.textContent);
      assert.match(heroCaption, /设计制作的演示画面/);
      assert.match(heroCaption, /空间与语音尚未公开/);
      assert.doesNotMatch(heroCaption, /用手势感受切换/);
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
