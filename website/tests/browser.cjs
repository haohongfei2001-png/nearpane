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
  { version: '0.0.14', build: 134 },
  { version: '0.0.13', build: 133 },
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
      assert.match(moduleOverview, /截图板 Riftlet.*随应用预装/);
      const faq = await page.$eval('.questions', el => el.textContent);
      assert.match(faq, /全新安装会显示语音板，点击收音键才开始录音/);
      assert.doesNotMatch(faq, /语音板已内置，需在模块里开启/);
      assert.match(moduleOverview, /dot.*内置入口.*按需开启/);
      assert.doesNotMatch(moduleOverview, /文件板.*内置.*默认关闭/);
      assert.match(moduleOverview, /记事本.*内置.*默认启用/);
      assert.match(moduleOverview, /待办板.*内置.*默认启用/);
      await assertRelease(page, manifest);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      const hero = '.hero-product-frame';
      const active = () => page.$eval('.hero-product-frame .np-space-current .np-space-background',
        el => el.getAttribute('aria-label'));
      assert.equal(await page.$$eval('.hero-product-frame .np-space-preview', all => all.length), 4);
      // Network idle can precede ResizeObserver layout and the 160 ms fade.
      await page.waitForFunction(() => {
        const desktop = document.querySelector('.hero-product-frame .np-desktop');
        return desktop && getComputedStyle(desktop).opacity === '1' && desktop.getBoundingClientRect().width > 0;
      }, {timeout: 3000});
      assert(await page.$eval('.hero-product-frame .np-desktop', el =>
        getComputedStyle(el).opacity === '1' && el.getBoundingClientRect().width > 0));
      assert(await page.$eval('.hero-product-frame .np-rail', el => {
        const rail = el.getBoundingClientRect();
        const frame = el.closest('.hero-product-frame').getBoundingClientRect();
        return rail.width > 100 && rail.top >= frame.top && rail.bottom <= frame.bottom + 1 &&
          rail.left >= frame.left && rail.right <= frame.right + 1;
      }), 'The entire live R2 panel must fit its original frame');
      for (const selector of ['.brand-link .brand', '.footer-wordmark .brand']) {
        assert.equal(await page.$eval(selector, el => el.textContent), 'nearpane');
        assert.equal(await page.$eval(selector + ' .brand-edge', el => getComputedStyle(el).backgroundColor),
          'rgb(239, 96, 60)', 'The original edition uses the orange edge wordmark');
      }
      assert.equal(await page.$eval('.site-header .nav-inner', el => el.scrollWidth <= el.clientWidth), true);
      assert.match(await active(), /代码与资料/);
      assert(await page.evaluate(() => Boolean(document.querySelector('#capture').compareDocumentPosition(document.querySelector('#notebook')) & Node.DOCUMENT_POSITION_FOLLOWING)), 'Notebook section must follow the capture section in document order');
      assert.equal(await page.$eval('.notebook-caption', el => getComputedStyle(el).position), 'static', 'Notebook caption must stay in normal document flow');
      await page.screenshot({ path: path.join(out, viewport.name + '-hero.png') });
      report.screenshots.push(viewport.name + '-hero.png');
      // Verify the actual frame, miniature geometry and current scene change together.
      await page.click(hero + ' .np-space-demo');
      assert.match(await active(), /设计与评审/);
      assert(await page.$(hero + ' .np-active-scene .np-window-design.np-window-front'));
      await page.$eval('.hero-product-frame .np-window-hit[aria-label*="项目记录"]', b => b.click());
      assert.match(await active(), /想法与记录/);
      assert.match(await page.$eval('.hero-product-frame .np-active-scene .np-window-front', e => e.innerText), /项目记录/);
      await page.$eval('.hero-product-frame .np-window-hit[data-cue="window"]', b => b.click());
      assert.match(await active(), /代码与资料/);
      await page.$eval('#spaces .experience-mode-switch button:last-child', b => b.click());
      assert.match(await page.$eval('#spaces .np-space-current .np-space-background', b => b.ariaLabel), /工作区/);
      await page.$eval('#spaces .workspace-controls button:last-child', b => b.click());
      assert.match(await page.$eval('#spaces .np-space-current .np-space-background', b => b.ariaLabel), /想法与记录/);
      await page.$eval('#capture .np-shot', b => b.click());
      assert.equal(await page.$$eval('#capture .np-detail-attachment', all => all.length), 1);
      await page.$eval('#custom button[aria-label="打开待办"]', b => b.click());
      await page.$eval('#custom .np-module-tasks button', b => b.click());
      assert(await page.$('#custom .np-module-tasks button:first-child.np-task-done'));
      const moduleHelp = await page.$$eval('#available a', all => all.map(a => a.getAttribute('href')));
      assert.deepEqual(moduleHelp, ['music', 'riftlet', 'dot', 'voice', 'notebook', 'tasks'].map(id => 'help.html#' + id));
      const localAnchors = await page.evaluate(() => [...document.querySelectorAll('a[href^="#"]')].map(link => link.getAttribute('href')).filter(href => href.length > 1));
      assert(await page.evaluate(anchors => anchors.every(id => document.getElementById(id.slice(1))), localAnchors), 'All in-page navigation targets must exist');
      const heroImageRequests = [];
      page.on('requestfailed', request => heroImageRequests.push(request.url()));
      assert.equal(await page.$eval('#music-scene', img => img.getAttribute('src')), 'assets/music/desktop-controls.webp');
      assert.equal(await page.$eval('#music-scene', img => img.complete && img.naturalWidth === 3840), true, 'Original 4K music capture must load at native dimensions');
      const heroCaption = await page.$eval('.hero-visual .product-caption span', node => node.textContent);
      assert.match(heroCaption, /空间与语音示意/);
      assert.match(heroCaption, /空间调度尚未开放/);
      assert.match(moduleOverview, /语音板 Saytile.*内置.*默认启用/);
      assert.doesNotMatch(moduleOverview, /优先使用运行中的 ChatGPT 桌面端/);
      assert.match(await page.$eval('#spaces', el => el.innerText), /Spaces 模块正在开发中/, 'The full Spaces section must state that the module is still in development');
      assert.equal(await page.$eval('.hero-visual .product-caption a', node => node.getAttribute('href')), '#spaces');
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
      assert.deepEqual(heroImageRequests, [], 'All showcase images should load');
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
          if (file === 'help.html') {
            for (const href of moduleHelp) assert(await page.$(href.slice(href.indexOf('#'))), href);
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
      await holdPage.goto(report.baseURL, { waitUntil: 'networkidle0' });
      await assertRelease(holdPage, hold);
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
