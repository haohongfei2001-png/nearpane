'use strict'
const { app, BrowserWindow, Menu, screen, session, WebContentsView, ipcMain } = require('electron')
const path = require('node:path')
const readline = require('node:readline')
const { trusted, loginInfo, loginBounds, limitPasskeys, fitFrame, canDownload } = require('./policy.cjs')

const home = 'https://chatgpt.com/dots'
const partition = 'persist:dot'
const preferences = {
  sandbox: true, contextIsolation: true, webSecurity: true, nodeIntegration: false,
  nodeIntegrationInWorker: false, webviewTag: false, devTools: false,
  navigateOnDragDrop: false, allowRunningInsecureContent: false
}

app.enableSandbox()
app.setName('Nearpane Dot')
// Locally sealed engineering builds must never open the signed app's profile.
if (require('./package.json').name === 'nearpane-dot-local') {
  app.setName('Nearpane Dot Local')
  const local = path.join(app.getPath('appData'), app.getName())
  require('node:fs').mkdirSync(local, { recursive: true, mode: 0o700 })
  app.setPath('userData', local)
  app.setPath('sessionData', local)
}
// DotChromiumPanel understands this specific exit as a busy helper.
if (!app.requestSingleInstanceLock()) app.exit(73)
let panel, root, popup, store, quitting = false, ready = false, message = ''
let sized = false, beforeLogin
function onScreen(frame) {
  return fitFrame(frame, screen.getDisplayMatching(frame).workArea)
}
function refit() {
  if (quitting || panel.isDestroyed()) return
  const b = panel.getBounds()
  const area = screen.getDisplayMatching(b).workArea
  if (beforeLogin) beforeLogin = fitFrame(beforeLogin, area)
  const next = beforeLogin && !sized ? loginBounds(beforeLogin, area) : fitFrame(b, area)
  if (Object.keys(next).some(k => next[k] !== b[k])) panel.setBounds(next)
}
function fitLogin() {
  if (sized) return
  const login = active().login && !active().paintingError
  if (login && !beforeLogin) {
    beforeLogin = panel.getBounds()
    panel.setBounds(loginBounds(beforeLogin, screen.getDisplayMatching(beforeLogin).workArea))
  } else if (!login && beforeLogin && !popup) {
    const previous = beforeLogin
    beforeLogin = undefined
    panel.setBounds(onScreen(previous))
  }
}
const active = () => popup || root

function finish() {
  if (quitting) return
  quitting = true
  store?.flushStorageData()
  Promise.resolve(store?.cookies.flushStore()).catch(() => {}).finally(() => {
    for (const page of [popup, root]) {
      if (page?.webContents && !page.webContents.isDestroyed()) page.webContents.close()
    }
    if (panel && !panel.isDestroyed()) panel.destroy()
    app.quit()
  })
}
function focusPage() {
  if (!quitting && panel.isVisible() && !active().webContents.isDestroyed()) active().webContents.focus()
}
function show(frame) {
  if (quitting) return
  if (frame) {
    if (sized) {
      const area = screen.getDisplayMatching(frame).workArea
      const [width, height] = panel.getSize()
      frame.x = Math.max(area.x, Math.min(frame.x + frame.width - width, area.x + area.width - width))
      frame.y = Math.max(area.y, Math.min(frame.y, area.y + area.height - height))
      frame.width = Math.min(width, area.width)
      frame.height = Math.min(height, area.height)
    }
    if (beforeLogin && !sized) {
      beforeLogin = frame
      frame = loginBounds(frame, screen.getDisplayMatching(frame).workArea)
    }
    panel.setBounds(onScreen(frame))
  } else refit()
  if (panel.isMinimized()) panel.restore()
  panel.show()
  panel.focus()
  focusPage()
}
function command(line) {
  if (line === 'quit') return finish()
  if (line === 'hide') return panel.hide()
  if (line === 'show') return show()
  if (!/^show( -?\d{1,6}){4}$/.test(line)) return
  const [x, y, width, height] = line.slice(5).split(' ').map(Number)
  if (width >= 320 && width <= 1800 && height >= 260 && height <= 3000) show({ x, y, width, height })
}
function layout() {
  if (quitting || !root) return
  const page = active()
  const [width, height] = panel.getContentSize()
  const top = page.hint || message || page.slow || page.stalled || popup ? 40 : 0
  page.setBounds({ x: 0, y: top, width, height: Math.max(1, height - top) })
}
function render() {
  if (quitting || !root) return
  const page = active()
  fitLogin()
  const notice = message || page.stalled || page.slow || page.hint
  const label = popup ? '返回上一步' : page.paintingError ? '重新打开' : page.hint || page.stalled ? '重新开始' : notice ? '返回 dot' : ''
  panel.setTitle(page.host ? 'dot · ' + page.host : 'Nearpane · dot')
  if (ready) panel.webContents.send('dot-status', notice || (popup ? '登录' : '正在打开 dot…'), label, !page.painted && !page.paintingError)
  page.setVisible(page.painted)
  layout()
}
// A blank popup often depends on an opener timer to install its target.
// Do not let Chromium push that timer into the background while opening.
function resumeOpener(pending) {
  const throttle = !pending
  if (root && !root.webContents.isDestroyed() && root.webContents.getBackgroundThrottling() !== throttle) {
    root.webContents.setBackgroundThrottling(throttle)
  }
}
function dismissChild(child) {
  if (quitting || !child || child !== popup) return
  popup = undefined
  child.clearDelay()
  resumeOpener(false)
  if (!panel || panel.isDestroyed()) return
  panel.contentView.removeChildView(child)
  if (child.webContents && !child.webContents.isDestroyed()) child.webContents.close()
  message = ''
  render()
  focusPage()
}
function loadHome() {
  dismissChild(popup)
  message = ''
  root.stalled = ''
  root.webContents.loadURL(home).catch(() => {})
}
function notify(text) {
  message = text
  render()
}
function createPage(options = {}, child = false) {
  // Preserve Chromium's supplied opener and request; a child occupies the
  // existing content area and never creates a second system window.
  // This embedded client has no credentials association with the remote sites.
  // Do not advertise a passkey authenticator that it cannot present.
  const webPreferences = { ...options.webPreferences, ...preferences, partition, disableBlinkFeatures: 'WebAuth' }
  delete webPreferences.preload
  const page = new WebContentsView(child ? { webPreferences, webContents: options.webContents } : { webPreferences })
  const wc = page.webContents
  if (wc.session !== store) throw new Error('Unexpected dot website partition')
  page.painted = false
  page.login = null
  page.hint = page.slow = page.host = page.stalled = ''
  page.setVisible(false)
  if (child) {
    popup = page
    resumeOpener(true)
    root.setVisible(false)
    wc.once('destroyed', () => dismissChild(page))
  } else root = page
  panel.contentView.addChildView(page)
  render()
  function clearDelay() {
    clearTimeout(page.timer)
    clearTimeout(page.reveal)
    page.reveal = undefined
    page.slow = ''
  }
  page.clearDelay = clearDelay
  function started() {
    clearDelay()
    if (page === active()) message = ''
    if (page.paintingError) {
      page.paintingError = false
      page.hint = ''
      if (page === active()) render()
    }
    page.timer = setTimeout(() => {
      if (page === popup) resumeOpener(false)
      page.slow = '页面加载较慢，可稍候或返回。'
      if (page === active()) render()
    }, 4000)
  }
  function committed(url, sameDocument = false) {
    if (child && url === 'about:blank') {
      page.painted = false
      page.login = null
      page.hint = page.host = ''
      if (page === active()) render()
      return
    }
    if (trusted(url)) {
      if (page === active()) message = ''
      const u = new URL(url)
      page.stalled = ''
      page.host = u.hostname
      page.login = loginInfo(u)
      page.hint = page.login?.hint || ''
      if (!sameDocument && page.login) page.painted = false
      if (page === popup) resumeOpener(false)
      page.paintingError = false
    }
    if (page === active()) render()
  }
  function failed() {
    clearDelay()
    if (page === popup) resumeOpener(false)
    page.painted = false
    page.stalled = ''
    page.login = null
    page.paintingError = true
    page.hint = '页面未能载入，请检查网络后重试。'
    if (page === active()) render()
  }
  wc.on('did-start-navigation', e => { if (e.isMainFrame && !e.isSameDocument) started() })
  wc.on('did-navigate', (_, url) => committed(url))
  wc.on('did-navigate-in-page', (_, url, main) => { if (main) committed(url, true) })
  function reveal() {
    clearDelay()
    if (page.paintingError || quitting || wc.isDestroyed()) return
    page.painted = true
    if (page === active()) { render(); focusPage() }
  }
  wc.on('dom-ready', () => {
    if (page.paintingError || (child && !trusted(wc.getURL()))) return
    clearDelay()
    // Let eagerly loaded artwork finish before showing an auth document.
    // Never hold an interactive form indefinitely for a slow asset.
    if (page.login && wc.isLoading()) page.reveal = setTimeout(reveal, 150)
    else reveal()
  })
  wc.on('did-finish-load', () => { if (page.reveal) reveal() })
  wc.on('did-fail-load', (_, code, __, ___, main) => { if (main && code !== -3) failed() })
  // This lives in the local shell, separate from the provider renderer.
  // Recovery is explicit. Never retry a credential submission or auto-click.
  wc.on('unresponsive', () => {
    if (page.paintingError) return
    page.stalled = '页面暂时没有响应，可以等待或重新开始。'
    if (page === active()) render()
  })
  wc.on('responsive', () => {
    page.stalled = ''
    if (page === active()) render()
  })
  wc.on('render-process-gone', failed)
  wc.on('destroyed', clearDelay)
  wc.on('will-attach-webview', event => event.preventDefault())
  wc.on('will-frame-navigate', event => {
    if (event.isMainFrame ? !(trusted(event.url) || (child && event.url === 'about:blank'))
      : !/^(https:|about:|blob:|data:)/i.test(event.url)) {
      event.preventDefault()
      if (event.isMainFrame && page === active()) notify('此链接不在 dot 登录范围内。')
    }
  })
  wc.on('will-redirect', event => {
    if (event.isMainFrame ? !trusted(event.url) : !event.url.startsWith('https:')) {
      event.preventDefault()
      if (event.isMainFrame && page === active()) notify('已停止前往登录范围外的页面。')
    }
  })
  wc.setWindowOpenHandler(({ url, referrer }) => {
    if (child || popup || !trusted(wc.getURL()) || (referrer?.url && !trusted(referrer.url)) ||
        !(url === 'about:blank' || trusted(url))) {
      if (page === active()) notify('此窗口无法打开该链接。')
      return { action: 'deny' }
    }
    return { action: 'allow', createWindow: opts => createPage(opts, true).webContents }
  })
  if (child) started()
  return page
}
app.on('window-all-closed', finish)
app.on('before-quit', e => { if (!quitting) { e.preventDefault(); finish() } })
app.whenReady().then(() => {
  app.dock?.hide()
  store = session.fromPartition(partition)
  // Restrict top-level documents in this dedicated partition only. Child
  // frames inherit the restriction. Do not modify redirects or resources.
  store.webRequest.onHeadersReceived({ urls: ['<all_urls>'], types: ['mainFrame'] }, (details, respond) => {
    if (details.resourceType !== 'mainFrame' || !trusted(details.url) || !details.responseHeaders ||
        details.statusCode < 200 || details.statusCode >= 300) return respond({})
    respond({ responseHeaders: limitPasskeys(details.responseHeaders) })
  })
  store.setPermissionCheckHandler(() => false)
  store.setPermissionRequestHandler((_, __, respond) => respond(false))
  store.on('will-download', (event, item, wc) => {
    if (quitting || !root || active() !== root || wc !== root.webContents || wc.isDestroyed() ||
        !panel.isVisible() || !root.painted || root.login ||
        !canDownload(wc.getURL(), item.getInitiatorOrigin(), item.hasUserGesture(), item.getURLChain())) {
      event.preventDefault()
      return
    }
    // Keep Chromium's native Save As sheet. No path is set on the user's behalf.
    item.setSaveDialogOptions({ title: '保存 dot 附件', showsTagField: false })
    item.once('done', (_, state) => {
      if (state === 'interrupted' && !quitting && active() === root && panel.isVisible())
        notify('附件下载中断，请重新下载。')
    })
  })
  panel = new BrowserWindow({
    show: false, title: 'Nearpane · dot', width: 420, height: 700,
    minWidth: 350, minHeight: 320, alwaysOnTop: true, fullscreenable: false,
    acceptFirstMouse: true, minimizable: false,
    webPreferences: { ...preferences, partition: 'dot-controls', preload: path.join(__dirname, 'controls.cjs') }
  })
  // Only signed local controls use a preload. Remote views cannot navigate
  // the controls or ask the host to load an arbitrary URL.
  panel.webContents.on('will-navigate', e => e.preventDefault())
  panel.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
  panel.webContents.on('did-finish-load', () => { ready = true; render() })
  ipcMain.on('dot-return', e => {
    if (e.sender !== panel.webContents || e.senderFrame !== panel.webContents.mainFrame) return
    if (popup) dismissChild(popup)
    else loadHome()
  })
  const controls = require('node:fs').readFileSync(path.join(__dirname, 'controls.html'), 'utf8')
  panel.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(controls))
  screen.on('display-removed', refit)
  screen.on('display-metrics-changed', refit)
  panel.on('resize', layout)
  panel.on('will-resize', () => { sized = true; beforeLogin = undefined })
  // Moving the panel is not a resize. Keep the user's new screen and
  // anchor, but still expand the provider and restore the compact width.
  panel.on('moved', () => {
    if (!beforeLogin || sized) return
    const b = panel.getBounds()
    const area = screen.getDisplayMatching(b).workArea
    const right = b.x + b.width / 2 >= area.x + area.width / 2
    beforeLogin.x = right ? b.x + b.width - beforeLogin.width : b.x
    beforeLogin.y = b.y
  })
  panel.on('close', e => { if (!quitting) { e.preventDefault(); finish() } })
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: 'Nearpane Dot', submenu: [{ label: '关闭 dot', click: finish }] },
    { role: 'editMenu' },
    { label: 'dot', submenu: [
      { label: '返回 dot', click: loadHome },
      { label: '后退', click() {
        const h = active().webContents.navigationHistory
        if (h.canGoBack()) h.goBack()
        else if (popup) dismissChild(popup)
      } },
      { label: '切换宽度', click() {
        const b = panel.getBounds(), s = screen.getDisplayMatching(b).workArea
        const width = Math.min(s.width, b.width < 720 ? 960 : 420)
        const x = Math.max(s.x, Math.min(b.x + b.width - width, s.x + s.width - width))
        sized = true
        beforeLogin = undefined
        panel.setBounds({ ...b, x, width })
      } }
    ] }
  ]))
  const input = readline.createInterface({ input: process.stdin, terminal: false })
  input.on('line', command)
  input.on('close', finish)
  createPage()
  loadHome()
})
