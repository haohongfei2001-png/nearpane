'use strict'
const { app, dialog, systemPreferences, BaseWindow, Menu, powerMonitor, screen, session, WebContentsView, ipcMain } = require('electron')
const path = require('node:path')
const readline = require('node:readline')
const { trusted, loginInfo, loginBounds, limitPasskeys, fitFrame, boardStyle, boardStyleSync, canDownload, voiceAllowed, conversationReturnURL, onboardingObservation } = require('./policy.cjs')

const inBoard = process.argv.includes('--nearpane-board')
// Match the native host's smallest complete rail stop, minus the surface insets.
const minimumBoardHeight = 58
const home = 'https://chatgpt.com/dots'
let partition = 'persist:dot'
const preferences = {
  sandbox: true, contextIsolation: true, webSecurity: true, nodeIntegration: false,
  nodeIntegrationInWorker: false, webviewTag: false, devTools: false,
  navigateOnDragDrop: false, allowRunningInsecureContent: false
}

// Ask Chromium to reclaim unused renderer memory once after the board
// backgrounds. A brief switch can return before that timer fires. Keep the
// live document, its file inputs and the persistent partition untouched.
if (inBoard) {
  const delay = '5s'
  const purge = 'MemoryPurgeInBackground:memory_purge_background_min_delay/' +
    delay + '/memory_purge_background_max_delay/' + delay
  const enabled = app.commandLine.getSwitchValue('enable-features')
  app.commandLine.appendSwitch('enable-features', [enabled, purge].filter(Boolean).join(','))
}
app.enableSandbox()
app.setName('Nearpane Dot')
// Only the distribution package owns the original name, default paths and
// persistent partition. A locally signed preview is still a preview.
const kind = require('./package.json').name
// Choose storage *before* the process lock. Never let a signed rehearsal
// request the daily singleton, including when both bundles use the same ID.
const rehearsal = kind === 'nearpane-dot' && process.argv.includes('--nearpane-isolated')
if (rehearsal || kind === 'nearpane-dot-preview' || kind === 'nearpane-dot-local') {
  const preview = kind === 'nearpane-dot-preview'
  app.setName(rehearsal ? 'Nearpane Dot Acceptance' : preview ? 'Nearpane Dot Preview' : 'Nearpane Dot Development')
  if (!preview) partition = 'development-memory'
  const local = path.join(app.getPath('appData'), app.getName())
  require('node:fs').mkdirSync(local, { recursive: true, mode: 0o700 })
  app.setPath('userData', local)
  app.setPath('sessionData', local)
} else if (kind !== 'nearpane-dot') {
  throw Error('Unknown dot package')
}
// DotChromiumPanel understands this specific exit as a busy helper.
if (!app.requestSingleInstanceLock()) app.exit(73)
let panel, root, popup, store, quitting = false, message = ''
let sized = false, beforeLogin
function onScreen(frame) {
  return fitFrame(frame, screen.getDisplayMatching(frame).workArea)
}
function providerBounds(frame, area) {
  const wide = loginBounds(frame, area)
  return fitFrame({ ...wide, height: Math.max(wide.height, 650) }, area)
}
function refit() {
  if (quitting || !panel || panel.isDestroyed()) return
  const b = panel.getBounds()
  const area = screen.getDisplayMatching(b).workArea
  if (beforeLogin) beforeLogin = fitFrame(beforeLogin, area)
  const next = beforeLogin && !sized ? providerBounds(beforeLogin, area) : fitFrame(b, area)
  if (Object.keys(next).some(k => next[k] !== b[k])) panel.setBounds(next)
}
function fitLogin() {
  if (sized) return
  const login = (active().login || active().onboarding) && !active().paintingError
  if (login && !beforeLogin) {
    beforeLogin = panel.getBounds()
    panel.setBounds(providerBounds(beforeLogin, screen.getDisplayMatching(beforeLogin).workArea))
  } else if (!login && beforeLogin && !popup) {
    const previous = beforeLogin
    beforeLogin = undefined
    panel.setBounds(onScreen(previous))
  }
}
const active = () => popup || root

let voiceEpoch = 0, micAllowed = false, asking = false
const interruptions = new Set()
let pendingShow, returnConversation, voiceRestartNotice = false
// The native show/hide notifications are asynchronous observations, not
// ordered host commands. Keep one applied concealment per visible interval.
let visibilityConcealed = false, visibilityCheckPending = false
// Bind each native edit menu to the current visible document. Hiding or
// changing conversations invalidates it even if the same URL and renderer return.
let editRevision = 0
// A destroyed microphone document must never be reused. Recreate only the
// conversation location, not its session cookies, form data or media grant.
function restoreConversation() {
  const destination = returnConversation || home
  returnConversation = undefined
  createPage()
  loadHome(destination)
}
function isActivePage(wc) {
  const page = active()
  return !quitting && !interruptions.size && page && page.painted && !page.paintingError &&
    page.webContents === wc && !wc.isDestroyed() && panel.isVisible()
}
function isActiveChat(wc) {
  return root && active() === root && !root.login && !root.onboarding && !root.navigating && isActivePage(wc)
}
async function approveVoice() {
  const answer = await dialog.showMessageBox(panel, {
    type: 'question', buttons: ['允许本次使用', '取消'], defaultId: 1, cancelId: 1,
    message: '允许 dot 使用麦克风？',
    detail: '音频会发送给 ChatGPT。允许后，收起、切板、锁屏或睡眠会关闭本页，即使通话已结束，未发送的内容也可能丢失。可先取消，复制文字并保留附件原件。'
  })
  return answer.response === 0
}
async function requestSystemAudio() {
  const state = systemPreferences.getMediaAccessStatus('microphone')
  return state === 'granted' || (state === 'not-determined' &&
    await systemPreferences.askForMediaAccess('microphone'))
}
async function grantAudio(wc, permission, details) {
  const epoch = voiceEpoch
  const eligible = () => epoch === voiceEpoch && isActiveChat(wc) &&
    voiceAllowed(wc.getURL(), permission, details)
  if (!eligible() || asking) return false
  if (micAllowed) {
    if (systemPreferences.getMediaAccessStatus('microphone') === 'granted') return true
    notify('麦克风访问已关闭。请在系统设置中重新允许。')
    return false
  }
  asking = true
  try {
    if (!await approveVoice() || !eligible()) return false
    const authorized = await requestSystemAudio()
    if (!eligible()) return false
    if (!authorized) {
      notify('请在系统设置的“隐私与安全性 → 麦克风”允许访问后重开 dot。')
      return false
    }
    micAllowed = true
    message = ''
    render()
    return true
  } finally { asking = false }
}
function revokeVoice() {
  voiceEpoch++
  const wasAllowed = micAllowed
  micAllowed = false
  return wasAllowed
}
function setPlaybackMuted(mute) {
  for (const page of [root, popup]) {
    if (page && !page.webContents.isDestroyed() && page.webContents.isAudioMuted() !== mute) {
      page.webContents.setAudioMuted(mute)
    }
  }
}
// Persist only what the website marks as durable in its existing partition.
// Never export, extend or recreate session cookies.
async function checkpoint() {
  if (!store) return
  try {
    if (!store.isPersistent()) return
    store.flushStorageData()
  } catch { /* A retiring partition may already be closed. */ }
  try { await store.cookies.flushStore() } catch { /* Best effort before normal Electron shutdown. */ }
}
function concealed(hiding = false) {
  actionIdentity = undefined
  editRevision++
  setPlaybackMuted(true)
  // Only the local status strip can be discarded on collapse. Keep the
  // existing grace period for quick switches, including during sign-in.
  if (hiding) {
    pendingShow = undefined
    rebuiltControls = false
  }
  if (hiding && inBoard && !controlsParked) {
    controlsParked = true
    scheduleControlsRelease()
  }
  // Muting playback does not end recording. Tear down an authorized
  // document, keeping the persistent website partition and the host intact.
  if (!revokeVoice() || quitting || !root) return
  dismissChild(popup, false)
  releaseControls()
  const previous = root
  returnConversation = previous.resumeURL || home
  voiceRestartNotice = mayHaveDraft(previous)
  root = undefined
  previous.clearDelay()
  panel.contentView.removeChildView(previous)
  if (!previous.webContents.isDestroyed()) previous.webContents.close({ waitForBeforeUnload: false })
}
// Explicit user concealment stops recording before the native hide call.
// A real native hide uses the same boundary; duplicate events do not repeat
// the checkpoint or invalidate a newly started permission request.
function concealBoard() {
  pendingShow = undefined
  if (visibilityConcealed && controlsParked && !micAllowed) return
  visibilityConcealed = true
  concealed(true)
  void checkpoint()
}
function nativeHidden() {
  // WindowServer can deliver a prior hide after the board has already shown
  // again. The explicit hide already revoked its old grant. Never destroy
  // the *current* visible conversation because of that outdated notification.
  if (quitting) return
  if (!panel.isVisible()) { concealBoard(); return }
  // A real native hide can also notify just before its visible flag settles.
  // Recheck once on the next event-loop turn, never poll or touch a window
  // that is still visible. Repeated notifications share the same check.
  if (visibilityCheckPending) return
  visibilityCheckPending = true
  setImmediate(() => {
    visibilityCheckPending = false
    if (!quitting && !panel.isDestroyed() && !panel.isVisible()) concealBoard()
  })
}
function observePower() {
  // Waking does not imply the screen is unlocked. Only resume once
  // every independent interruption has ended, in either order.
  const pause = reason => {
    if (quitting || interruptions.has(reason)) return
    interruptions.add(reason)
    if (interruptions.size !== 1) return
    // Nothing in the local status strip is useful while the screen is
    // locked or asleep. Pause only that view; preserve the live provider
    // document (including sign-in and drafts) and any pending host show.
    if (inBoard && !controlsParked) {
      controlsParked = true
      rebuiltControls = false
      scheduleControlsRelease()
    }
    concealed()
    checkpoint()
  }
  const resume = reason => {
    if (quitting || !interruptions.delete(reason) || interruptions.size) return
    const request = pendingShow
    pendingShow = undefined
    if (request) show(request.frame)
    if (!panel.isVisible()) return
    if (!root) restoreConversation()
    panelShown()
  }
  powerMonitor.on('suspend', () => pause('sleep'))
  powerMonitor.on('lock-screen', () => pause('lock'))
  powerMonitor.on('resume', () => resume('sleep'))
  powerMonitor.on('unlock-screen', () => resume('lock'))
}
function finish() {
  if (quitting) return
  quitting = true
  releaseControls()
  // Device release cannot depend on disk I/O. A muted document can still
  // record, so end an authorized capture before waiting for the partition.
  if (revokeVoice() && root && !root.webContents.isDestroyed()) {
    root.webContents.close({ waitForBeforeUnload: false })
  }
  if (panel && !panel.isDestroyed()) panel.hide()
  // Only bound our supplemental checkpoint. Never force-exit Chromium or
  // replace the persistent partition if its cookie service stops responding.
  let timer
  const deadline = new Promise(resolve => { timer = setTimeout(resolve, 2500) })
  Promise.race([checkpoint(), deadline]).finally(() => {
    clearTimeout(timer)
    for (const page of [popup, root]) {
      if (page?.webContents && !page.webContents.isDestroyed()) page.webContents.close()
    }
    if (panel && !panel.isDestroyed()) panel.destroy()
    app.quit()
  })
}
function focusPage() {
  if (!quitting && !interruptions.size && root && panel.isVisible() && !active().webContents.isDestroyed()) active().webContents.focus()
}
function show(frame) {
  if (quitting) return
  if (interruptions.size) { pendingShow = { frame }; return }
  const opening = !panel.isVisible()
  if (!root) restoreConversation()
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
      frame = providerBounds(frame, screen.getDisplayMatching(frame).workArea)
    }
    panel.setBounds(onScreen(frame))
  } else refit()
  if (panel.isMinimized()) panel.restore()
  layout()
  if (opening || !inBoard) {
    panel.show()
    panel.focus()
    focusPage()
  }
  // A rapid hide/show or an already visible panel may omit the show event.
  // Only restore playback and controls once native visibility is confirmed.
  panelShown()
}
function command(line) {
  if (line === 'quit') return finish()
  if (line === 'hide') {
    concealBoard()
    return panel.hide()
  }
  if (inBoard) {
    if (!/^board( -?\d{1,6}){4}$/.test(line)) return
    const [x, y, width, height] = line.slice(6).split(' ').map(Number)
    if (width >= 128 && width <= 8192 && height >= minimumBoardHeight && height <= 8192) show({ x, y, width, height })
    return
  }
  if (line === 'show') return show()
  if (!/^show( -?\d{1,6}){4}$/.test(line)) return
  const [x, y, width, height] = line.slice(5).split(' ').map(Number)
  if (width >= 320 && width <= 1800 && height >= 260 && height <= 3000) show({ x, y, width, height })
}
// The board usually has only one renderer. A short grace period avoids
// process churn across login redirects and successive status changes.
let controls, retire, controlsParked = false, rebuiltControls = false
let actionIdentity, actionRevision = 0
const shell = require('node:fs').readFileSync(path.join(__dirname, 'controls.html'), 'utf8')
function scheduleControlsRelease() {
  if (!controls || retire) return
  const view = controls
  // A fast conversation can paint before the independent local document.
  // Don't cancel its first load mid-handoff. Allow one more grace period
  // only while visible. Never keep a stalled or collapsed view indefinitely.
  retire = setTimeout(() => {
    if (controls !== view) return
    if (!view.ready && !controlsParked && panel.isVisible()) {
      retire = setTimeout(releaseControls, 1200)
      return
    }
    releaseControls()
  }, 1200)
}
function releaseControls() {
  actionIdentity = undefined
  clearTimeout(retire)
  retire = undefined
  if (!controls) return
  const view = controls
  controls = undefined
  if (!panel.isDestroyed()) panel.contentView.removeChildView(view)
  const wc = view.webContents
  if (wc && !wc.isDestroyed()) wc.close({ waitForBeforeUnload: false })
}
function ensureControls() {
  if (controls) return
  const view = new WebContentsView({ webPreferences: {
    // Load behind the conversation in the visible panel. The empty shell
    // has no visible content or actions until its first status update.
    ...preferences, partition: 'dot-controls', preload: path.join(__dirname, 'controls.cjs'),
    backgroundThrottling: false
  } })
  controls = view
  if (inBoard) view.setBackgroundColor('#00000000')
  const wc = view.webContents
  panel.contentView.addChildView(view, 0)
  function lostControls() {
    if (quitting || controls !== view) return
    releaseControls()
    // Only the local status strip may restart. Keep the conversation and
    // its drafts in place, and do not loop if even the replacement fails.
    if (!root || panel.isDestroyed() || active().webContents.isDestroyed()) return
    if (!panel.isVisible() || interruptions.size || controlsParked) {
      controlsParked = true
      return
    }
    if (rebuiltControls) {
      controlsParked = true
      layout()
      return
    }
    rebuiltControls = true
    render()
  }
  // A slow launch alone is not failure. Only recover a hung initial
  // navigation while the strip is needed. Never replace an active button.
  wc.once('unresponsive', () => {
    if (!view.ready && controls === view && !retire && !controlsParked &&
        !interruptions.size && !panel.isDestroyed() && panel.isVisible()) lostControls()
  })
  wc.once('render-process-gone', lostControls)
  wc.once('destroyed', lostControls)
  wc.on('will-navigate', e => e.preventDefault())
  wc.setWindowOpenHandler(() => ({ action: 'deny' }))
  wc.once('did-finish-load', () => {
    if (controls !== view) return
    wc.setBackgroundThrottling(true)
    view.ready = true
    render()
  })
  // Electron can reject a local load without destroying its WebContents.
  // Treat that as a lost strip too; the same bounded recovery applies.
  wc.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(shell)).catch(lostControls)
}
function compactBar(page) {
  return !popup && !page.login && !page.hint && !page.stalled && !page.slow &&
    (message === '附件已保存' || (!message && micAllowed))
}
function setViewFrame(view, frame) {
  const current = view.getBounds?.()
  if (!current || Object.keys(frame).some(key => current[key] !== frame[key])) view.setBounds(frame)
}
function layout() {
  if (quitting || !root) return
  const page = active()
  const [width, height] = panel.getContentSize()
  const hasBar = (inBoard && page.login) || page.hint || message || page.slow || page.stalled || popup || micAllowed
  const compact = compactBar(page)
  const preferred = !hasBar ? 0 : compact ? 36 : width < 300 ? 56 : 40
  // In a 58 pt board a normal two-line status leaves just 2 pt for the
  // conversation. Retain a full 32 pt row and a 26 pt local action.
  const top = inBoard && page.painted ? Math.min(preferred, Math.max(26, height - 32)) : preferred
  if (controls) {
    const needed = !controlsParked && (!page.painted || top > 0)
    controls.setVisible(needed)
    if (needed && controls.ready) startNoticeTimer()
    if (needed) {
      clearTimeout(retire)
      retire = undefined
      setViewFrame(controls, { x: 0, y: 0, width, height: page.painted ? top : height })
    } else scheduleControlsRelease()
  }
  // Never shrink an interactive thread for a strip that isn't on screen.
  // did-finish-load triggers the next layout when its action is usable.
  const inset = inBoard && page.painted && (controlsParked || !controls?.ready) ? 0 : top
  setViewFrame(page, { x: 0, y: inset, width, height: Math.max(1, height - inset) })
  if (inBoard && !page.webContents.isDestroyed()) {
    // A previously persisted per-origin zoom must not shrink the new board.
    if (page.webContents.getZoomFactor() !== 1) page.webContents.setZoomFactor(1)
  }
}
// Only the compact conversation sits on the host's material. An expanded
// sign-in surface can extend far beyond it. Back the complete native view
// (including the controls and rounded child corners), never style provider DOM.
function syncBackdrop(page) {
  if (!inBoard || !page || panel.isDestroyed()) return
  const opaque = !!(page.login || page.onboarding || popup)
  const color = opaque ? (require('electron').nativeTheme.shouldUseDarkColors ? '#242424' : '#ffffff') : '#00000000'
  if (panel.dotBackdrop !== color) {
    panel.contentView.setBackgroundColor(color)
    panel.setHasShadow(opaque)
    panel.dotBackdrop = color
  }
}
function render() {
  if (quitting || !root || panel.isDestroyed() || active().webContents.isDestroyed()) return
  const page = active()
  // Establish the backing before expansion and remove it only after
  // shrinking, so a return cannot expose a provider over the desktop.
  const opening = page.login || page.onboarding || popup
  if (opening) syncBackdrop(page)
  fitLogin()
  if (!opening) syncBackdrop(page)
  const provider = page.login?.handoff && !page.painted ? '正在打开登录页…' :
    inBoard && page.login ? [page.host, page.hint].filter(Boolean).join(' · ') : page.hint
  // A microphone grant outlives a call. It is not a recording indicator.
  const notice = message || page.stalled || page.slow || provider || (micAllowed ? '本页可用麦克风' : '')
  const label = micAllowed ? '撤销并重载' : message ? '知道了' : popup ? '返回' : page.paintingError ? '重新打开' :
    page.login && notice ? '返回 dot' :
    (page.stalled || page.slow) && page.resumeURL ? '重新载入' : page.hint || page.stalled ? '重新开始' : notice ? '返回 dot' : ''
  panel.setTitle(page.host ? 'dot · ' + page.host : 'Nearpane · dot')
  const action = micAllowed ? 'revoke' : message ? 'dismiss' : 'back'
  const loading = !page.painted && !page.paintingError
  if (!controlsParked && (loading || label)) ensureControls()
  // A queued action only belongs to the document and notice that offered it.
  const identity = label ? JSON.stringify([page.webContents.id, micAllowed ? voiceEpoch : notice, label, action, editRevision]) : undefined
  if (identity !== actionIdentity) {
    actionIdentity = identity
    actionRevision++
  }
  if (controls?.ready) controls.webContents.send('dot-status',
    notice || (popup ? '登录' : '正在打开 dot…'), label, loading, action, compactBar(page), !page.painted, actionRevision)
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
function dismissChild(child, returning = true) {
  if (quitting || !child || child !== popup) return
  popup = undefined
  editRevision++
  child.clearDelay()
  resumeOpener(false)
  if (!panel || panel.isDestroyed()) return
  panel.contentView.removeChildView(child)
  if (child.webContents && !child.webContents.isDestroyed()) child.webContents.close()
  message = ''
  render()
  focusPage()
  if (returning) showDownloadResult()
}
function loadHome(destination = home) {
  if (!root) return
  dismissChild(popup, false)
  message = ''
  root.stalled = ''
  // Preserve an explicitly requested conversation even if Chromium fails
  // before its first commit. Never retain an authentication URL.
  root.resumeURL = conversationReturnURL(destination, home)
  root.webContents.loadURL(destination).catch(() => {})
}
// A safe URL determines where retry can go, not whether the current
// document can contain edits. Keep the same rule for failure and recovery.
function mayHaveDraft(page) {
  return !!page.draftAtRisk || (page.painted && !page.login && !page.paintingError)
}
let recovering = false
async function recoverPage(returnHome = false, back = false) {
  if (!root || popup || recovering || quitting || interruptions.size || !panel.isVisible()) return
  const page = root
  const route = page.resumeURL
  const destination = returnHome ? home : route || home
  if (back && !page.webContents.navigationHistory?.canGoBack()) return
  if (mayHaveDraft(page)) {
    const revision = actionRevision, document = editRevision
    const permission = voiceEpoch, allowed = micAllowed
    recovering = true
    let answer
    try {
      answer = await dialog.showMessageBox(panel, {
        type: 'warning', buttons: [back ? '返回' : '重新载入', '取消'], defaultId: 1, cancelId: 1,
        message: back ? '返回上一页？' : returnHome || !route ? '返回 dot 首页？' : '重新载入此对话？',
        detail: '未发送的文字和附件可能丢失。可以先取消，等待页面恢复后复制文字并保留附件原件。'
      })
    } catch { return } finally { recovering = false }
    if (answer.response !== 0 || page !== root || popup || quitting || interruptions.size ||
        !panel.isVisible() || document !== editRevision || route !== page.resumeURL ||
        permission !== voiceEpoch || allowed !== micAllowed) return
    // Only status-bar actions belong to the notice that offered them.
    // A download banner expiring does not invalidate a separate menu click.
    if (!returnHome && !back && ((!page.login && !page.stalled && !page.slow && !page.paintingError) ||
        revision !== actionRevision)) return
  }
  if (back) {
    if (page.webContents.navigationHistory?.canGoBack()) page.webContents.navigationHistory.goBack()
  } else loadHome(destination)
}
const downloadInterrupted = '附件下载中断，请重新下载。'
// A conversation may change inside one document. Message anchors do not
// change ownership, but leaving and returning must retire the old transfer.
function conversationContext(route) {
  if (!route) return undefined
  const url = new URL(route)
  url.hash = ''
  url.searchParams.delete('message_id')
  return url.href
}
// Compare the original URLs, not just the sanitized return link. An
// unrecognized or repeated id must not turn two destinations into one.
function sameConversation(a, b) {
  return !!a && !!conversationReturnURL(a, home) && trusted(b) &&
    conversationContext(a) === conversationContext(b)
}
function watchDownload(item, wc) {
  // Only a result flag belongs to the current document. Never retain a name,
  // path or DownloadItem in the panel, or open a hidden controls renderer.
  const document = root.downloads
  const priorFailure = document.lastFailure
  // After Chromium exhausts its retries a resumable transfer can stay
  // interrupted forever. There is no downloads shelf in the board.
  let interrupted = false, finished = false
  item.on('updated', (_, state) => {
    if (state !== 'interrupted') return
    // Cancelling synchronously re-enters Chromium's download observers.
    setImmediate(() => {
      if (finished || interrupted || item.getState() !== 'interrupted') return
      interrupted = true
      item.cancel()
    })
  })
  item.once('done', (_, state) => {
    finished = true
    if (quitting || !root || root.webContents !== wc ||
        wc.isDestroyed() || root.login || root.downloads !== document) return
    if (interrupted || state === 'interrupted') {
      document.lastFailure = Symbol()
      document.pending = 'interrupted'
    } else if (state === 'completed') {
      // Preserve a simultaneous error until dismissed. A new transfer
      // started after that error (including a retry) can report success.
      if (message === downloadInterrupted && priorFailure !== document.lastFailure) return
      document.pending ||= 'completed'
    } else return
    showDownloadResult()
  })
}
function showDownloadResult() {
  if (quitting || interruptions.size || !panel.isVisible() || !root || active() !== root ||
      root.login || !root.painted || root.webContents.isDestroyed()) return
  const result = root.downloads.pending
  if (!result) return
  delete root.downloads.pending
  notify(result === 'completed' ? '附件已保存' : downloadInterrupted)
}
function panelShown() {
  if (!panel.isVisible() || quitting || interruptions.size) return
  visibilityConcealed = false
  if (controlsParked || (controls && !actionIdentity)) {
    controlsParked = false
    render()
  }
  setPlaybackMuted(false)
  if (controls?.ready && !controlsParked) startNoticeTimer()
  showDownloadResult()
}
function notify(text) {
  if (!micAllowed) actionIdentity = undefined
  clearTimeout(notify.timer)
  notify.timer = undefined
  message = text
  render()
}
// Chromium may still be creating the isolated status renderer. Count from
// its first visible layout. Redraws and repeated show events cannot extend it.
function startNoticeTimer() {
  if (!message || notify.timer || interruptions.size || !panel.isVisible()) return
  const target = active(), text = message
  const timer = notify.timer = setTimeout(() => {
    if (notify.timer !== timer) return
    notify.timer = undefined
    if (!quitting && target === active() && message === text) {
      message = ''
      render()
    }
  }, 6000)
}
// The page can change focus within the same frame while a native menu is
// open. Bind its editable items to the original field, including on sign-in.
let menuID = 0
async function isolated(wc, code) {
  try { return await wc.executeJavaScriptInIsolatedWorld(1001, [{code}]) }
  catch { return false } // The original document is no longer available.
}
async function nativeEdit(wc, action, current, consume, cancel) {
  if (!current()) return
  const frame = wc.mainFrame
  try {
    if (await isolated(wc, consume) === true && current()) wc[action]()
  } finally {
    // Retire the one-shot guard in the renderer after the native command,
    // even if Chromium had nothing to paste. Never claim the next gesture.
    if (!wc.isDestroyed() && wc.mainFrame === frame) await isolated(wc, cancel)
  }
}
function editMenu(wc, { isEditable, editFlags = {}, frameURL, x, y }) {
  if (!isActivePage(wc)) return
  const page = active(), revision = editRevision, frame = wc.mainFrame
  const current = () => isActivePage(wc) && active() === page && editRevision === revision &&
    wc.focusedFrame === frame && wc.mainFrame === frame &&
    trusted(frameURL) && (wc.getURL() === frameURL || (isActiveChat(wc) && sameConversation(frameURL, wc.getURL())))
  if (!frame || !current()) return
  const items = []
  const token = ++menuID
  let bound
  for (const [id, label] of [['undo','撤销'], ['redo','重做'], ['cut','剪切'],
    ['copy','复制'], ['paste','粘贴'], ['selectAll','全选']]) {
    if (!isEditable && id !== 'copy') continue
    const enabled = !!editFlags['can' + id[0].toUpperCase() + id.slice(1)]
    if (!isEditable && !enabled) continue
    if (isEditable && (id === 'cut' || id === 'selectAll')) items.push({ type: 'separator' })
    items.push({ id, label, enabled, async click() {
      if (!enabled || !current()) return
      if (!isEditable) return wc.copy()
      if (await bound !== true) return
      const same = `globalThis.dotMenu?.id === ${token} && globalThis.dotMenu`
      return nativeEdit(wc, id, current, `${same}.consume('${id}')`, `${same}.cancel()`)
    } })
  }
  if (!items.some(item => item.enabled)) return
  if (isEditable) {
    const { bindMenu, pasteGuard } = require('./question-row.cjs')
    bound = isolated(wc, `(${bindMenu})(${token},${Number(x)},${Number(y)},${pasteGuard})`)
  }
  return Menu.buildFromTemplate(items)
}

// Only an explicit click inside the isolated controls can resolve the
// one-shot request. Never expose clipboard-read or a generic IPC bridge.
function pasteIntoQuestion(wc) {
  if (!isActiveChat(wc)) return
  const frame = wc.mainFrame, revision = editRevision, url = wc.getURL()
  const valid = () => isActiveChat(wc) && wc.isFocused() && frame && wc.focusedFrame === frame &&
    wc.mainFrame === frame && editRevision === revision && sameConversation(url, wc.getURL())
  return nativeEdit(wc, 'paste', valid, 'globalThis.consumeDotPaste?.()', 'globalThis.cancelDotPaste?.()')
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
  if (inBoard) {
    page.setBorderRadius(24)
    page.setBackgroundColor('#00000000')
  }
  if (inBoard) wc.on('context-menu', (_, params) => editMenu(wc, params)?.popup({ window: panel }))
  if (inBoard && !child) {
    // Visual zoom pans inside the same board without changing the layout
    // viewport or persisting a larger origin-wide text zoom.
    wc.on('did-finish-load', () => {
      if (!wc.isDestroyed()) wc.setVisualZoomLevelLimits(1, 3).catch(() => {})
    })
  }
  wc.setAudioMuted(!!interruptions.size || !panel.isVisible())
  if (wc.session !== store) throw new Error('Unexpected dot website partition')
  page.painted = false
  page.navigating = true
  page.draftAtRisk = false
  page.downloads = {}
  page.login = null
  page.hint = page.slow = page.host = page.stalled = ''
  page.setVisible(false)
  if (child) {
    popup = page
    editRevision++
    resumeOpener(true)
    root.setVisible(false)
    wc.once('destroyed', () => dismissChild(page))
  } else root = page
  panel.contentView.addChildView(page)
  render()
  function clearDelay() {
    clearTimeout(page.timer)
    page.timer = undefined
    clearTimeout(page.reveal)
    page.reveal = undefined
    page.slow = ''
  }
  page.clearDelay = clearDelay
  const syncStyle = boardStyleSync(wc, url => boardStyle(url, new URL(home)), pasteIntoQuestion)
  function updateStyle(newDocument = false) {
    if (!inBoard || child || wc.isDestroyed()) return
    void syncStyle(wc.getURL(), { newDocument, suspended: !!(page.login || page.onboarding) })
  }
  // An editable conversation can appear through pushState or dismissal
  // of consent, without another dom-ready. Preserve its risk until a new
  // document commits, even if an intervening route has no safe return URL.
  function presentDocument() {
    const chat = !child && page.painted && !page.login && !page.onboarding && !!page.resumeURL
    if (chat) page.draftAtRisk = true
    if (page !== active()) return
    if (chat && voiceRestartNotice) {
      voiceRestartNotice = false
      notify('已停止收音。原页未发送的内容可能未保留。')
    } else render()
  }
  // Consent can appear asynchronously on the regular board URL. Only a
  // layout bit crosses this isolated world. Never read messages or choose consent.
  let documentID = 0
  async function observeOnboarding(id) {
    if (!inBoard || child || wc.isDestroyed() || !trusted(wc.getURL()) ||
        new URL(wc.getURL()).origin !== new URL(home).origin) return
    while (!quitting && !wc.isDestroyed() && id === documentID) {
      const previous = !!page.onboarding
      let next
      try {
        next = await wc.executeJavaScriptInIsolatedWorld(1001, [{ code: onboardingObservation(previous) }])
      } catch { return }
      if (id !== documentID || wc.isDestroyed() || typeof next !== 'boolean' || next === previous) return
      page.onboarding = next
      updateStyle()
      presentDocument()
    }
  }
  let authorizing = false
  function started() {
    // Keep observing the old document until it is actually replaced.
    // A provisional request can fail or be cancelled without a new DOM.
    editRevision++
    page.navigating = true
    if (page === root) voiceEpoch++
    clearDelay()
    if (page.paintingError) {
      page.paintingError = false
      page.hint = ''
    }
    if (page === active()) {
      message = ''
      actionIdentity = undefined
      render()
    }
    page.timer = setTimeout(() => {
      if (page === popup) resumeOpener(false)
      page.slow = '加载较慢，请稍候'
      if (page === active()) render()
    }, 4000)
  }
  function committed(url, sameDocument = false) {
    if (sameDocument) {
      if (child || page.login || !sameConversation(page.resumeURL, url)) editRevision++
    } else {
      authorizing = false
      clearTimeout(page.reveal)
      page.reveal = undefined
      ++documentID
      if (page === root) revokeVoice()
    }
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
      const previousRoute = page.resumeURL
      const wasLogin = page.login
      page.login = loginInfo(u)
      // Keep only the already sanitized Dot destination during sign-in.
      // A callback, sign-out or unknown route must retire the old target.
      if (!page.login?.handoff && !page.login?.authorization && !page.login?.appleAuthorization)
        page.resumeURL = conversationReturnURL(url, home)
      if (!sameDocument) page.draftAtRisk = false
      else updateStyle()
      if (!sameDocument || page.login || !page.resumeURL ||
          conversationContext(previousRoute) !== conversationContext(page.resumeURL)) page.downloads = {}
      if (!page.login && u.origin === new URL(home).origin &&
          (wasLogin || (!sameDocument && page === root))) checkpoint()
      page.hint = page.login?.hint || ''
      if (!sameDocument && page.login) page.painted = false
      if (page === popup) resumeOpener(false)
      page.paintingError = false
    }
    if (sameDocument) presentDocument()
    else if (page === active()) render()
  }
  function failed(lost = false, reason = '') {
    authorizing = false
    page.navigating = false
    clearDelay()
    // A failed provisional navigation may leave the previous interactive
    // document intact. Keep it visible and require confirmation before
    // another attempt. Only a destroyed renderer proves the old DOM is gone.
    if (!lost && !child && page.painted && mayHaveDraft(page)) {
      page.stalled = '未能载入，请等待或重试。'
      if (page === active()) render()
      return
    }
    ++documentID
    page.onboarding = false
    if (lost) page.draftAtRisk = false
    page.downloads = {}
    if (page === popup) resumeOpener(false)
    page.painted = false
    page.stalled = ''
    page.login = null
    page.paintingError = true
    page.hint = reason || (lost ? '页面已中断，未发送的内容可能丢失。' : '页面未能载入，请检查网络后重试。')
    if (page === active()) render()
  }
  wc.on('did-start-navigation', e => { if (e.isMainFrame && !e.isSameDocument) started() })
  wc.on('did-navigate', (_, url) => committed(url))
  wc.on('did-navigate-in-page', (_, url, main) => { if (main) committed(url, true) })
  function reveal() {
    clearDelay()
    if (page.paintingError || quitting || wc.isDestroyed()) return
    page.painted = true
    page.navigating = false
    presentDocument()
    if (page === active()) focusPage()
  }
  wc.on('dom-ready', () => {
    if (page.paintingError || (child && !trusted(wc.getURL()))) return
    clearDelay()
    if (!child) {
      if (!trusted(wc.getURL()) || new URL(wc.getURL()).origin !== new URL(home).origin) page.onboarding = false
      void observeOnboarding(++documentID)
    }
    updateStyle(true)
    // Let eagerly loaded artwork finish before showing an auth document.
    // Never hold an interactive form indefinitely for a slow asset.
    // /auth/login_with renders a fallback link as it starts the same
    // navigation itself. Keep the existing loading surface through that
    // handoff, but reveal the official link if automatic navigation stalls.
    if (page.login?.handoff) {
      if (!authorizing) page.reveal = setTimeout(reveal, 10000)
    } else if (page.login && wc.isLoading()) page.reveal = setTimeout(reveal, 150)
    else reveal()
  })
  wc.on('did-finish-load', () => {
    if (!page.reveal) return
    if (!page.login?.handoff) return reveal()
    // Let the provider's scripts finish starting the redirect. The DOM
    // can be ready several seconds before those scripts have loaded.
    clearTimeout(page.reveal)
    page.reveal = setTimeout(reveal, 4000)
  })
  wc.on('did-stop-loading', () => {
    if (authorizing && !wc.isDestroyed() && !wc.isLoadingMainFrame()) {
      authorizing = false
      // Chromium can stop the old navigation immediately before it starts
      // a replacement. Don't flash a clickable link between those events.
      clearDelay()
      page.reveal = setTimeout(reveal, 150)
      return
    }
    // ERR_ABORTED may precede the replacement navigation. Retire the slow
    // hint only once Chromium has actually stopped on the existing document.
    if (!page.painted || !page.navigating || page.reveal || wc.isDestroyed() || wc.isLoadingMainFrame()) return
    page.navigating = false
    const hadHint = !!page.slow
    clearDelay()
    if (hadHint && page === active()) render()
  })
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
  wc.on('render-process-gone', () => {
    if (quitting || (page !== root && page !== popup)) return
    // The old document can no longer use its grant. Keep network failures
    // separate: a failed navigation alone does not prove capture stopped.
    if (page === root) revokeVoice()
    if (page === active()) message = ''
    failed(true)
  })
  wc.on('destroyed', clearDelay)
  wc.on('will-attach-webview', event => event.preventDefault())
  function denyNavigation(event, notice) {
    event.preventDefault()
    if (!event.isMainFrame || page !== active()) return
    // OpenAI can commit a verification document before redirecting to Apple.
    // Keep it interactive, but offer the same recovery if its redirect fails.
    if (!page.login?.handoff && !page.login?.authorization) return notify(notice)
    // Don't leave the user on an expired Continue link. Only the origin's
    // hostname belongs in the local UI, never the path or OAuth parameters.
    let host
    try {
      const url = new URL(event.url)
      if (url.protocol === 'https:' && /^[a-z0-9.-]{1,80}$/.test(url.hostname)) host = url.hostname
    } catch {}
    // A denied redirect ends this attempt. The error action starts clean,
    // unlike a deliberate return from an active provider authorization.
    page.resumeURL = undefined
    failed(false, host ? `登录已中断，未允许跳转至 ${host}。` : '登录已中断，未允许打开此链接。')
  }
  wc.on('will-frame-navigate', event => {
    if (event.isMainFrame ? !(trusted(event.url) || (child && event.url === 'about:blank'))
      : !/^(https:|about:|blob:|data:)/i.test(event.url)) {
      return denyNavigation(event, '此链接不在 dot 登录范围内。')
    }
    if (!event.isMainFrame || !page.login?.handoff) return
    if (!loginInfo(new URL(event.url))?.authorization) return
    if (authorizing) return event.preventDefault()
    authorizing = true
    clearTimeout(page.reveal)
    page.reveal = undefined
    page.painted = false
    if (page === active()) render()
  })
  wc.on('will-redirect', event => {
    if (event.isMainFrame ? !trusted(event.url) : !event.url.startsWith('https:')) {
      denyNavigation(event, '已停止前往登录范围外的页面。')
    }
  })
  wc.setWindowOpenHandler(({ url, referrer }) => {
    if (child || popup || micAllowed || asking || !trusted(wc.getURL()) || (referrer?.url && !trusted(referrer.url)) ||
        !(url === 'about:blank' || trusted(url))) {
      if (page === active()) notify('此窗口无法打开该链接。')
      return { action: 'deny' }
    }
    return { action: 'allow', createWindow: opts => createPage(opts, true).webContents }
  })
  if (child) started()
  return page
}
// Listen before creating the persistent session. Keep at most the final
// geometry while starting up. No page or recording exists to hide yet.
let startupCommand
if (inBoard) {
  const { Worker } = require('node:worker_threads')
  const input = new Worker(path.join(__dirname, 'board-input.cjs'))
  input.on('message', line => {
    if (quitting) return
    if (line === 'quit') finish()
    else if (panel) command(line)
    else startupCommand = line
  })
  input.on('error', finish)
  input.on('exit', finish)
}
// A newly launched board may already have been collapsed by the time
// Electron is ready. No conversation or draft exists to preserve yet.
// Wait for the host's valid show geometry before creating a website or
// status renderer. An already admitted document still survives every hide.
function initializeContent() {
  if (inBoard) {
    const requested = startupCommand
    startupCommand = undefined
    if (requested) command(requested)
  } else {
    createPage()
    loadHome()
  }
}
app.on('window-all-closed', finish)
app.on('before-quit', e => { if (!quitting) { e.preventDefault(); finish() } })
app.whenReady().then(() => {
  if (quitting) return
  app.dock?.hide()
  store = session.fromPartition(partition)
  // Restrict top-level documents in this dedicated partition only. Child
  // frames inherit the restriction. Do not modify redirects or resources.
  store.webRequest.onHeadersReceived({ urls: ['<all_urls>'], types: ['mainFrame'] }, (details, respond) => {
    if (details.resourceType !== 'mainFrame' || !trusted(details.url) || !details.responseHeaders ||
        details.statusCode < 200 || details.statusCode >= 300) return respond({})
    respond({ responseHeaders: limitPasskeys(details.responseHeaders) })
  })
  store.setPermissionCheckHandler((wc, permission, origin, details) =>
    !!(micAllowed && isActiveChat(wc) && voiceAllowed(wc.getURL(), permission, details, origin)))
  store.setPermissionRequestHandler((wc, permission, respond, details) => {
    grantAudio(wc, permission, details).then(respond, () => respond(false))
  })
  store.on('will-download', (event, item, wc) => {
    if (quitting || interruptions.size || !root || active() !== root || wc !== root.webContents || wc.isDestroyed() ||
        !panel.isVisible() || !root.painted || root.login ||
        !canDownload(wc.getURL(), item.getInitiatorOrigin(), item.hasUserGesture(), item.getURLChain())) {
      event.preventDefault()
      return
    }
    // Keep Chromium's native Save As sheet. No path is set on the user's behalf.
    item.setSaveDialogOptions({ title: '保存 dot 附件', showsTagField: false })
    watchDownload(item, wc)
  })
  panel = new BaseWindow({
    show: false, title: 'Nearpane · dot', width: 420, height: 700,
    minWidth: inBoard ? 128 : 350, minHeight: inBoard ? minimumBoardHeight : 320,
    // Stage Manager can re-constrain a small floating window *after* it is
    // shown. The host owns this rectangle. onScreen() still clamps it to the
    // selected display, including when leaving a larger sign-in form.
    enableLargerThanScreen: inBoard,
    transparent: inBoard, backgroundColor: inBoard ? '#00000000' : '#ffffff',
    frame: !inBoard, movable: !inBoard, resizable: !inBoard, hasShadow: !inBoard,
    alwaysOnTop: true, fullscreenable: false,
    acceptFirstMouse: true, minimizable: false
  })
  if (inBoard) {
    panel.contentView.setBackgroundColor('#00000000')
    panel.contentView.setBorderRadius(24)
    panel.setAlwaysOnTop(true, 'floating', 1)
    panel.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true, skipTransformProcessType: true })
  }
  ipcMain.on('dot-return', (e, action, revision) => {
    if (!actionIdentity || actionRevision !== revision || quitting ||
        interruptions.size || controlsParked || !panel.isVisible()) return
    if (!controls || e.sender !== controls.webContents || e.senderFrame !== e.sender.mainFrame || !root) return
    // A delayed dismiss click must never revoke access or reload a draft.
    if (action === 'dismiss') {
      if (!message || micAllowed) return
      message = ''
      render()
      focusPage()
    } else if (action === 'revoke') {
      if (!micAllowed) return
      concealed()
      if (!root && !quitting) restoreConversation()
    } else if (message || micAllowed || action !== 'back') return
    else if (popup) dismissChild(popup)
    else if (root) void recoverPage()
  })
  observePower()
  if (inBoard) require('electron').nativeTheme.on('updated', () => syncBackdrop(active()))
  screen.on('display-removed', refit)
  screen.on('display-metrics-changed', refit)
  panel.on('focus', focusPage)
  panel.on('hide', nativeHidden)
  panel.on('show', panelShown)
  panel.on('resize', layout)
  panel.on('will-resize', () => { sized = true; beforeLogin = undefined })
  // Moving the panel is not a resize. Keep the user's new screen and
  // anchor, but still expand the provider and restore the compact width.
  panel.on('moved', () => {
    if (inBoard || !beforeLogin || sized) return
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
      { label: '返回 dot', click: () => popup ? dismissChild(popup) : void recoverPage(true) },
      { label: '后退', click() {
        if (!active()) return
        const h = active().webContents.navigationHistory
        if (popup) {
          if (h.canGoBack()) h.goBack()
          else dismissChild(popup)
        } else if (h.canGoBack()) void recoverPage(false, true)
      } },
      { label: '切换宽度', visible: !inBoard, click() {
        const b = panel.getBounds(), s = screen.getDisplayMatching(b).workArea
        const width = Math.min(s.width, b.width < 720 ? 960 : 420)
        const x = Math.max(s.x, Math.min(b.x + b.width - width, s.x + s.width - width))
        sized = true
        beforeLogin = undefined
        panel.setBounds({ ...b, x, width })
      } }
    ] }
  ]))
  if (!inBoard) {
    const input = readline.createInterface({ input: process.stdin, terminal: false })
    input.on('line', command)
    input.on('close', finish)
  }
  initializeContent()
})
