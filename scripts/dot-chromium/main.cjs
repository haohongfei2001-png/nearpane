'use strict'
const { app, BrowserWindow, Menu, screen, session } = require('electron')
const readline = require('node:readline')
const { trusted } = require('./policy.cjs')

// Only this fixed entry is packaged. A separate offline test build replaces
// the entry point, never the URLs of a running production panel.
const home = 'https://chatgpt.com/dots'
const partition = 'persist:dot'
const preferences = {
  partition, sandbox: true, contextIsolation: true, webSecurity: true,
  nodeIntegration: false, nodeIntegrationInWorker: false,
  webviewTag: false, devTools: false, navigateOnDragDrop: false,
  allowRunningInsecureContent: false
}

app.enableSandbox()
app.setName('Nearpane Dot')
if (!app.requestSingleInstanceLock()) app.exit(1)
let panel, popup, store, quitting = false
const active = () => popup || panel
function finish() {
  if (quitting) return
  quitting = true
  store?.flushStorageData()
  // Flush the Chromium store without reading, exporting or extending any cookies.
  Promise.resolve(store?.cookies.flushStore()).catch(() => {}).finally(() => {
    if (popup && !popup.isDestroyed()) popup.destroy()
    if (panel && !panel.isDestroyed()) panel.destroy()
    app.quit()
  })
}
function show(frame) {
  if (!panel || quitting) return
  if (frame) panel.setBounds(frame)
  panel.show()
  popup?.show()
  active().focus()
}
function hide() {
  popup?.hide()
  panel?.hide()
}
function command(line) {
  if (line === 'quit') return finish()
  if (line === 'hide') return hide()
  if (line === 'show') return show()
  if (!/^show( -?\d{1,6}){4}$/.test(line)) return
  const [x, y, width, height] = line.slice(5).split(' ').map(Number)
  if (width >= 320 && width <= 1800 && height >= 260 && height <= 3000) show({ x, y, width, height })
}
function loadHome() {
  if (popup) popup.destroy()
  panel.loadURL(home).catch(() => {})
}
function configure(win, child) {
  const wc = win.webContents
  const title = url => win.setTitle(trusted(url) ? 'dot · ' + new URL(url).hostname : 'Nearpane · dot')
  win.on('page-title-updated', e => e.preventDefault())
  wc.on('did-navigate', (_, url) => title(url))
  wc.on('did-fail-load', (_, code, __, ___, main) => {
    if (main && code !== -3 && !win.isDestroyed()) win.setTitle('dot · 载入失败，请在菜单中返回 dot')
  })
  wc.on('will-attach-webview', e => e.preventDefault())
  wc.on('will-frame-navigate', details => {
    const url = details.url
    if (details.isMainFrame ? !(trusted(url) || (child && url === 'about:blank'))
      : !/^(https:|about:|blob:|data:)/i.test(url)) details.preventDefault()
  })
  wc.on('will-redirect', event => {
    if (event.isMainFrame ? !trusted(event.url) : !event.url.startsWith('https:')) event.preventDefault()
  })
  wc.setWindowOpenHandler(({ url, referrer }) => {
    if (child || popup || !trusted(wc.getURL()) || (referrer.url && !trusted(referrer.url)) ||
        !(url === 'about:blank' || trusted(url))) return { action: 'deny' }
    // Let Chromium create the child. Replaying the request would lose the
    // opener and POST body required by identity providers.
    return { action: 'allow', overrideBrowserWindowOptions: {
      ...panel.getBounds(), parent: panel, show: false, frame: true,
      resizable: true, title: 'Nearpane · dot', webPreferences: preferences
    } }
  })
  wc.on('did-create-window', w => {
    if (child || popup || w.webContents.session !== store) return w.destroy()
    popup = w
    configure(w, true)
    w.once('closed', () => {
      popup = undefined
      if (!quitting && panel && !panel.isDestroyed() && panel.isVisible()) panel.focus()
    })
    if (panel.isVisible()) w.show()
  })
}
app.on('window-all-closed', finish)
app.on('before-quit', event => {
  if (!quitting) { event.preventDefault(); finish() }
})
app.whenReady().then(() => {
  app.dock?.hide()
  store = session.fromPartition(partition)
  store.setPermissionCheckHandler(() => false)
  store.setPermissionRequestHandler((_, __, respond) => respond(false))
  store.on('will-download', event => event.preventDefault())
  panel = new BrowserWindow({
    show: false, title: 'Nearpane · dot', width: 420, height: 700,
    minWidth: 350, minHeight: 320, alwaysOnTop: true, fullscreenable: false,
    webPreferences: preferences
  })
  configure(panel, false)
  panel.on('close', e => { if (!quitting) { e.preventDefault(); finish() } })
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: 'Nearpane Dot', submenu: [{ label: '关闭 dot', click: finish }] },
    { role: 'editMenu' },
    { label: 'dot', submenu: [
      { label: '返回 dot', click: loadHome },
      { label: '后退', click() { const h = active().webContents.navigationHistory; if (h.canGoBack()) h.goBack() } },
      { label: '切换宽度', click() {
        const w = active(), b = w.getBounds(), s = screen.getDisplayMatching(b).workArea
        const width = Math.min(s.width, b.width < 720 ? 960 : 420)
        const x = Math.max(s.x, Math.min(b.x + b.width - width, s.x + s.width - width))
        w.setBounds({ ...b, x, width })
      } }
    ] }
  ]))
  // The owning Nearpane process is the only control channel. No local web
  // server, remote debugging, preload script or page-to-host bridge.
  const input = readline.createInterface({ input: process.stdin, terminal: false })
  input.on('line', command)
  input.on('close', finish)
  loadHome()
})
