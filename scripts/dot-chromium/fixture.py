"""Only compiled into the distinct offline QA bundle. Local test data only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import argparse
import os
import plistlib
import subprocess
import tempfile
import threading
import time
import uuid

def prepare(code):
    policy = code/'policy.cjs'
    policy.write_text(policy.read_text() + """
const port = Number(process.argv.at(-1))
const voice = exports.voiceAllowed
const acceptURL = exports.trusted
exports.voiceAllowed = (url, type, details, origin) => {
  const mock = 'https://chatgpt.com'
  const translate = s => {
    try { return new URL(s).origin === exports.base ? s.replace(exports.base, mock) : s }
    catch { return s }
  }
  if (!url.startsWith(exports.base + '/')) return false
  const original = exports.trusted
  try {
    exports.trusted = acceptURL
    return voice(translate(url), type, { ...details, requestingUrl: translate(details.requestingUrl),
      embeddingOrigin: translate(details.embeddingOrigin), securityOrigin: translate(details.securityOrigin) }, translate(origin))
  } finally { exports.trusted = original }
}
const loginInfo = exports.loginInfo
const download = exports.canDownload
exports.canDownload = (page, origin, gesture, chain) => {
  if (origin !== exports.base || new URL(page).origin !== exports.base ||
      !chain.every(u => new URL(u).origin === exports.base)) return false
  const mock = 'https://chatgpt.com'
  return download(mock + '/dots', mock, gesture, chain.map(u => u.replace(exports.base, mock)))
}
exports.loginInfo = u => {
  if (u.origin === exports.base && u.pathname === '/auth/choice')
    return loginInfo(new URL('https://appleid.apple.com/auth/authorize'))
  // Map only the classification of our synthetic pages. The actual renderer
  // and navigation policy remain restricted to this fixture's loopback port.
  if (u.origin === exports.base && u.pathname === '/auth/login_with')
    return loginInfo(new URL(u.pathname, 'https://chatgpt.com'))
  if (u.origin === exports.base && u.pathname === '/oauth/authorize')
    return loginInfo(new URL(u.pathname, 'https://auth.openai.com'))
  return loginInfo(u)
}
exports.base = 'http://localhost:' + port
exports.trusted = url => { try { return new URL(url).origin === exports.base } catch { return false } }
""")
    file = code/'main.cjs'
    text = file.read_text().replace("'https://chatgpt.com/dots'", "require('./policy.cjs').base + '/dots'")
    assert 'https://chatgpt.com' not in text
    # Only this distinct, loopback-only executable simulates consent.
    start = text.index('async function approveVoice()')
    end = text.index('async function grantAudio(', start)
    text = text[:start] + """
let consent = false, count = 0
async function approveVoice() { count++; return consent }
async function requestSystemAudio() { return true }
""" + text[end:]
    # Compare the actual Electron capability switch in a separate process.
    # A positive availability check is NOT permission to sign in to any RP.
    marker = "  app.dock?.hide()"
    assert text.count(marker) == 1
    text = text.replace(marker, marker + """
  if (process.env.DOT_FIXTURE === 'lifecycle') {
    // Synthetic hung native call. The main loop cannot process quit or EOF.
    const block = process.env.DOT_STALL === '1'
    require('node:fs').writeSync(1, 'ready ' + process.versions.electron + String.fromCharCode(10))
    if (block) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 30000)
    return
  }
  if (process.env.DOT_FIXTURE === 'platform') {
    const probe = async () => {
      const isolated = session.fromPartition('platform-check')
      if (isolated.isPersistent()) throw Error('expected volatile session')
      const win = new (require('electron').BrowserWindow)({show: false, webPreferences: {...preferences, session: isolated}})
      const wc = win.webContents
      const url = require('./policy.cjs').base + '/capability'
      wc.setWindowOpenHandler(() => ({action: 'deny'}))
      wc.on('will-navigate', e => e.preventDefault())
      wc.on('will-redirect', e => e.preventDefault())
      await wc.loadURL(url)
      if (wc.getURL() !== url) throw Error('expected local page')
      const available = () => wc.executeJavaScript('PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()')
      const before = await available()
      const touchID = require('electron').systemPreferences.canPromptTouchID()
      console.log('platform baseline', JSON.stringify({version:process.versions.electron,touchID,before}))
      if (before) throw Error('expected default platform authenticator to be disabled')
      let associationError = false
      wc.on('console-message', e => {
        if (e.message?.includes('ASAuthorizationError 1004')) associationError = true
      })
      app.configureWebAuthn({platformPasskeys:true})
      try {
        const advertised = await available()
        // Only allow a fresh random ID scoped to this loopback server. No
        // real account, enrollment, credential enumeration or external URL.
        const result = await wc.executeJavaScript(`(async () => {
          if (location.hostname !== 'localhost' || !document.featurePolicy.allowsFeature('publickey-credentials-get'))
            throw Error('expected unrestricted loopback test')
          const random = () => crypto.getRandomValues(new Uint8Array(32))
          const start = performance.now()
          try {
            await navigator.credentials.get({publicKey:{rpId:'localhost', challenge:random(), userVerification:'required',
              allowCredentials:[{type:'public-key', id:random(), transports:['internal']}]}, signal:AbortSignal.timeout(3000)})
            throw Error('unexpected assertion')
          } catch (e) {
            return {status:e.name,focusError:/focus/i.test(e.message),ms:Math.round(performance.now()-start)}
          }
        })()`)
        console.log('platform loopback', JSON.stringify({advertised,associationError,...result}))
        if (!advertised || !associationError || result.status !== 'NotAllowedError' || result.focusError) {
          throw Error('inconclusive platform check')
        }
      } finally {
        app.configureWebAuthn({platformPasskeys:false})
      }
      if (await available()) throw Error('unexpected platform configuration')
      console.log('PASS capability alone does not authorize localhost')
      app.exit(0)
    }
    probe().catch(e => {console.error(e.message);app.exit(2)})
    return
  }
""")
    # Diagnose only the isolated status renderer, not any website data.
    status_load = "  wc.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(shell)).catch(lostControls)"
    assert text.count(status_load) == 1
    text = text.replace(status_load, """
  const qaControlID = wc.id, qaStarted = Date.now()
  console.log('local status created', qaControlID)
  wc.once('dom-ready', () => console.log('local status DOM ready', qaControlID, 'ms', Date.now()-qaStarted))
  wc.once('unresponsive', () => console.log('local status unresponsive', qaControlID, 'ms', Date.now()-qaStarted))
  wc.on('did-finish-load', () => console.log('local status loaded', qaControlID, 'ms', Date.now()-qaStarted))
  wc.on('did-fail-load', (_, code, description, url, main) => console.log('local status load failure', qaControlID, code, main))
  wc.on('render-process-gone', (_, details) => console.log('local status renderer gone', qaControlID, details.reason))
  wc.on('destroyed', () => console.log('local status destroyed', qaControlID))
  wc.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(shell)).catch(() => {
    console.log('local status load rejected', qaControlID)
    lostControls()
  })
""")
    # The fixture is a separate signed bundle and can only reach loopback.
    # Confirm the packaged feedback strip actually paints, then test its exit.
    test = """
    process.on('uncaughtException', err => { console.error(err.stack);app.exit(3) })
    const time = Date.now()
    // Only synthetic state, never a URL, message, field, selection or file.
    // Capture the ordering around native visibility events to distinguish a
    // stale host/WindowServer notification from a blocked provider renderer.
    const transitions = []
    const snapshot = label => {
      const liveRoot = root?.webContents && !root.webContents.isDestroyed()
      transitions.push({label, at:Date.now()-time, visible:panel.isVisible(),
        root:liveRoot ? root.webContents.id : null, painted:!!root?.painted,
        login:!!active()?.login, visibilityConcealed, controlsParked, controlsReady:!!controls?.ready,
        controlID:controls?.webContents.id ?? null,
        controlLoading:controls ? controls.webContents.isLoading() : false,
        micAllowed, asking, voiceEpoch, interrupted:interruptions.size, pendingShow:!!pendingShow})
      if (transitions.length > 40) transitions.shift()
    }
    for (const event of ['hide','show']) {
      panel.prependListener(event, () => snapshot('before native ' + event))
      panel.on(event, () => snapshot('after native ' + event))
    }
    const qa = async () => {
      const check = async (fn, why, ms = 2200) => {
        const deadline = Date.now() + ms
        while (!(await fn())) {
          if (Date.now() > deadline) throw Error(why)
          await new Promise(r => setTimeout(r, 30))
        }
      }
      // Board interactions must use precisely the native host command
      // entry point. A bare showInactive() can omit the explicit panelShown
      // reconciliation, and bare hide() omits synchronous grant revocation.
      const hideBoard = async label => {
        snapshot('before hide ' + label)
        command('hide')
        await check(() => !panel.isVisible() && controlsParked, 'host did not conceal board: ' + label)
        snapshot('after hide ' + label)
      }
      const showBoard = async (frame, label) => {
        snapshot('before show ' + label)
        command('board ' + [frame.x,frame.y,frame.width,frame.height].map(Math.round).join(' '))
        await check(() => panel.isVisible() && !controlsParked, 'host did not show board: ' + label)
        snapshot('after show ' + label)
      }
      // Keep UI interactions outside the original 38 s combined login,
      // recovery and media budget. This process has its own required receipt.
      if (process.env.DOT_FIXTURE === 'question') {
        panel.setAlwaysOnTop(false)
        const pos = screen.getPrimaryDisplay().workArea
        await showBoard({x:pos.x+24,y:pos.y+24,width:236,height:134}, 'question board')
        const base = require('./policy.cjs').base
        await check(() => root?.painted && root.webContents.getURL() === base+'/dots',
          'question board did not load', 7000)
        const wc = root.webContents
        await mountEmbedded(wc)
        panel.setIgnoreMouseEvents(true)
        focusPage()
        await check(() => wc.isFocused() && wc.executeJavaScript('document.hasFocus()'),
          'no keyboard focus for question board')
        // TEST_QUESTION_ROW
        // Actual renderer navigation and HTTP 302, including a provider
        // interstitial. Exercise the visible shell action, not recoverPage().
        const status = script => controls?.ready ? controls.webContents.executeJavaScript(script) : ''
        const originalDot = home + '?id=12345678-1234-1234-1234-123456789abc&message_id=Sentinel_abcdef0123456789abcdef0123456789'
        for (const route of ['direct','verify','retry']) {
          if (route === 'retry') await wc.loadURL(originalDot)
          await wc.loadURL(base + '/auth/login_with?' + route)
          if (route === 'retry') {
            await check(() => root.painted && wc.getURL() === base + '/auth/choice',
              'fresh attempt failed to reach the provider')
            await check(async () => await status("document.querySelector('#return:not([hidden])')?.textContent === '返回 dot'"),
              'missing explicit return at Apple')
            await status("document.getElementById('return').click()")
            await check(() => root.painted && !root.login && wc.getURL() === originalDot,
              'sign-in cancellation lost the original Dot')
            break
          }
          await check(async () => root.paintingError && !root.painted &&
            await status("document.querySelector('#return:not([hidden])')?.textContent === '重新打开'"),
            'missing sign-in recovery after ' + route)
          const note = await status("document.getElementById('note').textContent")
          if (!note.includes('127.0.0.1') || /private|secret/.test(note)) throw Error('unsafe recovery notice')
          await status("document.getElementById('return').click()")
          await check(() => root.painted && wc.getURL() === home && !root.login && !root.paintingError,
            'failed to return to a clean start after ' + route)
        }
        console.log('PASS blocked direct and verified redirects, clean restart and fresh provider')
        const result = await fetch(base + '/qa-question/' + process.versions.electron)
        if (!result.ok || await result.text() !== 'ok') throw Error('missing question receipt')
        finish()
        return
      }
      const ui = script => controls?.ready ? controls.webContents.executeJavaScript(script) : Promise.resolve('')
      if (process.env.DOT_FIXTURE === 'return') {
        // Start a real host pipe cold and collapsed. A process existing is
        // not consent to load the website; wait for the host hide command.
        const deadline = Date.now() + 3000
        while (!visibilityConcealed || !controlsParked) {
          if (Date.now() > deadline) throw Error('cold host hide was not applied')
          await new Promise(r => setTimeout(r, 20))
        }
        if (panel.isVisible() || root || controls ||
            require('electron').webContents.getAllWebContents().length)
          throw Error('cold collapsed board created a renderer')
        const response = await fetch(require('./policy.cjs').base + '/qa-startup-cold/' + process.versions.electron)
        if (!response.ok || await response.text() !== 'ok') throw Error('cold site visit detected')
        console.log('PASS cold host hide has no webContents or site visit')
        const opening = Date.now() + 3000
        while (!root || !controls || !panel.isVisible()) {
          if (Date.now() > opening) throw Error('valid host board did not create the cold document')
          await new Promise(r => setTimeout(r, 20))
        }
        console.log('PASS real host pipe opens the previously cold document')
      } else {
        // The persistence probes run in a hidden window. A fast page may
        // retire an idle loading strip before it ever paints. Request a real
        // notice after the popup closes, within the same host deadline.
        await check(() => root?.painted && !root.navigating && !popup, 'persistence page not ready', 10000)
        if (process.env.DOT_FIXTURE === 'draft') {
          // After the cold restart probe, enter Dot without another DOM-ready.
          const wc = root.webContents, base = require('./policy.cjs').base
          await check(() => wc.executeJavaScript('window.qaStored === true'), 'missing restart marker')
          await wc.loadURL(base + '/capability')
          if (panel.isVisible() || wc.getURL() !== base + '/capability') throw Error('not isolated')
          await wc.executeJavaScript(`(() => {
            history.pushState(null, '', '/dots/thread-1?transient=1')
            document.body.innerHTML = '<textarea>未发送</textarea><input type=file>'
            document.querySelector('textarea').setSelectionRange(1, 3)
            const data = new DataTransfer()
            data.items.add(new File(['附件内容'], 'draft.txt'))
            document.querySelector('input').files = data.files
          })()`)
          await check(() => root.resumeURL === base + '/dots/thread-1', 'same-document entry not seen')
          wc.emit('did-fail-load', {}, -105, '', base + '/dots/failure', true)
          if (!root.painted || !root.stalled || !await wc.executeJavaScript(`(async () => {
            const box = document.querySelector('textarea')
            return box?.value === '未发送' && box.selectionStart === 1 && box.selectionEnd === 3 &&
              await document.querySelector('input').files[0].text() === '附件内容'
          })()`)) throw Error('same-document failure hid the editor or dropped unsent data')
          wc.emit('responsive')
          console.log('PASS same-document entry, synthetic failure, unsent text, selection and attachment')
        }
        notify('附件已保存')
        await check(() => ui(`document.getElementById('note').textContent === '附件已保存' &&
          !document.querySelector('aside').hidden && !document.getElementById('return').hidden &&
          document.getElementById('return').textContent === '知道了'`), 'missing persistence notice', 10000)
        console.log('PASS persistence notice and dismiss action (ms)', Date.now() - time)
        await fetch(require('./policy.cjs').base + '/qa-controls-ready')
        return
      }
      if (!controls.ready) await require('node:events').once(controls.webContents, 'did-finish-load')
      if (!await ui("document.getElementById('note').textContent.length > 0")) throw Error('no controls')
      console.log('controls ready (ms)', Date.now() - time)
      const exerciseLoginEditing = async contents => {
        if (!contents.getURL().startsWith('http://localhost:') || !active().login ||
            active().webContents !== contents) throw Error('not a local login document')
        await contents.executeJavaScript(`(() => {
          const field = document.createElement('input')
          field.id = 'qa-login-edit'; field.value = 'local'
          field.style.cssText = 'position:fixed;top:0;left:0;width:180px;height:90px;z-index:999'
          document.body.append(field); field.focus()
          return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true))))
        })()`)
        const originalPopup = Menu.prototype.popup
        let invoked = false
        try {
          Menu.prototype.popup = function () {
            const all = this.getMenuItemById('selectAll')
            if (all?.enabled) { invoked = true; setImmediate(() => all.click()) }
          }
          for (const type of ['mouseDown','mouseUp'])
            contents.sendInputEvent({type, button:'right', x:26, y:26, clickCount:1})
          await check(() => invoked, 'missing login context menu')
          await check(async () => await contents.executeJavaScript(
            "document.activeElement.id === 'qa-login-edit' && document.activeElement.selectionEnd - document.activeElement.selectionStart === 5"), 'login editing failed')
        } finally {
          Menu.prototype.popup = originalPopup
          await contents.executeJavaScript("document.getElementById('qa-login-edit')?.remove()")
        }
      }
      const onset = Date.now()
      await check(() => {
        if (popup?.painted && popup.webContents.getURL() === 'about:blank') throw Error('blank popup presented')
        return popup?.painted && popup.login
      }, 'no login page')
      console.log('PASS blank handoff to login (ms)', Date.now() - onset)
      if (!root.webContents.getBackgroundThrottling()) throw Error('opener remained unthrottled')
      if (BaseWindow.getAllWindows().length !== 1 || popup.webContents.session !== store) throw Error('child')
      if (popup.getBounds().y !== 40) throw Error('overlay')
      const verifyBackdrop = (opaque, where) => {
        const color = require('electron').nativeTheme.shouldUseDarkColors ? '#242424' : '#ffffff'
        if (panel.dotBackdrop !== (opaque ? color : '#00000000'))
          throw Error('bad native backdrop at ' + where)
        console.log('PASS board backdrop', where, panel.dotBackdrop)
      }
      verifyBackdrop(true, 'provider popup')
      if (!popup.login || beforeLogin?.width !== 420 || panel.getSize()[0] < 420) throw Error('provider did not preserve return size')
      // Exercise the request itself. Hiding the constructor alone leaves
      // navigator.credentials.get pending, even with no usable authenticator.
      for (const v of [root, popup]) {
        const result = await v.webContents.executeJavaScript(`(async () => {
          if (location.hostname !== 'localhost' || typeof PublicKeyCredential !== 'undefined' ||
              document.featurePolicy.allowsFeature('publickey-credentials-get') ||
              document.featurePolicy.allowsFeature('publickey-credentials-create') ||
              document.featurePolicy.allowsFeature('camera')) throw Error('wrong document policy')
          const start = performance.now()
          try {
            await navigator.credentials.get({publicKey:{challenge:crypto.getRandomValues(new Uint8Array(32))},
              signal:AbortSignal.timeout(1200)})
            throw Error('unexpected completion')
          } catch (e) {
            return [e.name, Math.round(performance.now()-start)]
          }
        })()`)
        if (result[0] !== 'NotAllowedError' || result[1] > 500) throw Error('passkey wait: '+result)
        console.log('PASS localhost unsupported request', ...result)
      }
      const area = screen.getDisplayMatching(panel.getBounds()).workArea
      // Keep the provider readable and remember the latest return frame.
      const stale = require('./policy.cjs').fitFrame({x:area.x-10000, y:area.y, width:240, height:510},area)
      if (stale.x !== area.x) throw Error('stale screen')
      command('board '+area.x+' '+area.y+' 240 144')
      screen.emit('display-removed')
      screen.emit('display-metrics-changed')
      if (beforeLogin?.width !== 240 || beforeLogin.height !== 144 || panel.getSize()[0] !== Math.min(800, area.width) ||
          Math.abs(popup.webContents.getZoomFactor()-1) > 0.01) throw Error('compact login')
      console.log('PASS login follows display and keeps return size')
      await exerciseLoginEditing(popup.webContents)
      console.log('PASS local popup provider native right-click editing')
      panel.setSize(350, 500)
      layout()
      if (popup.getBounds().width !== panel.getContentSize()[0]) throw Error('resize')
      if (!await ui("!document.getElementById('return').hidden")) throw Error('not shown')
      const done = require('node:events').once(popup.webContents, 'destroyed')
      await ui("document.getElementById('return').click()")
      await done
      if (popup || root.getBounds().y !== 0 || panel.getBounds().width !== 240 || panel.getBounds().height !== 144) throw Error('parent not restored')
      console.log('PASS single-window child, narrow width, return and opener')
      const base = require('./policy.cjs').base
      const wc = root.webContents
      const localAction = () => ui("document.getElementById('return').textContent")
      panel.emit('will-move')
      let revealedAtDOM
      wc.once('dom-ready', () => { revealedAtDOM = root.painted })
      await wc.loadURL(base + '/auth/choice')
      const earlyWidth = await wc.executeJavaScript("window.firstWidth")
      if (earlyWidth === 0 && revealedAtDOM) throw Error('incomplete artwork shown at DOM ready')
      await check(() => root.painted, 'not presented')
      verifyBackdrop(true, 'provider route')
      // Only rasterize the fixture's synthetic green square, never a live site.
      if (wc.getURL() !== base + '/auth/choice') throw Error('not the local artwork test')
      const box = {x: 12, y: 12, width: 8, height: 8}
      panel.setAlwaysOnTop(false)
      panel.setIgnoreMouseEvents(true)
      await check(() => panel.isVisible(), 'artwork board was not visible')
      await wc.executeJavaScript('new Promise(ok => requestAnimationFrame(() => requestAnimationFrame(() => ok(true))))')
      const bitmap = (await wc.capturePage(box)).toBitmap()
      await hideBoard('login artwork')
      if (!bitmap.length || bitmap[1] < 170 || bitmap[0] > 100 || bitmap[2] > 100) throw Error('icon not painted')
      console.log('PASS local icon rendered, width at DOM ready', earlyWidth)
      if (beforeLogin?.width !== 240 || panel.getSize()[0] < 350) throw Error('login changed the board width')
      if (!await wc.executeJavaScript("document.images[0].naturalWidth === 32 && document.images[1].complete && !document.images[1].naturalWidth")) throw Error('image loading')
      if (!await wc.executeJavaScript("document.querySelectorAll('button').length === 1 && !window.waiting")) throw Error('unexpected confirmation')
      // A collapsed board intentionally releases its status renderer.
      // Verify the hidden case and exercise the visible controls after return.
      await check(() => !controls, 'login status did not retire on collapse', 3500)
      if (wc.isDestroyed() || wc !== root.webContents) throw Error('login lost on collapse')
      await showBoard(beforeLogin, 'login return')
      await check(async () => await localAction() === '返回 dot', 'login controls lost on return')
      if (root.webContents !== wc || wc.isDestroyed()) throw Error('login document replaced on return')
      await exerciseLoginEditing(wc)
      console.log('PASS local root provider native right-click editing')
      await wc.executeJavaScript("document.querySelector('button').click()")
      await check(async () => await localAction() === '返回 dot', 'missing exit for pending action')
      wc.emit('unresponsive')
      await check(() => ui("document.getElementById('note').textContent.includes('没有响应')"), 'stalled')
      wc.emit('responsive')
      const back = require('node:events').once(wc, 'did-finish-load')
      await ui("document.getElementById('return').click()")
      await back
      if (wc.getURL() !== home || root.getBounds().y !== 0) throw Error('failed to recover')
      console.log('PASS image success and 404, one choice, pending action and host return')
      // Local event injection before the first media request. The document has
      // a simulated grant but no live device. Do not crash a system process.
      if (wc.getURL() !== home || !home.startsWith('http://localhost:')) throw Error('not loopback')
      micAllowed = true
      notify('附件已保存')
      wc.emit('render-process-gone', {}, {reason:'crashed'})
      await check(async () => !micAllowed && !message && !root.painted &&
        await localAction() === '重新打开', 'dead chat kept its old grant or notice')
      await new Promise(r => setTimeout(r, 80))
      if (root.painted || !root.paintingError) throw Error('unexpected retry')
      const again = require('node:events').once(wc, 'did-finish-load')
      await ui("document.getElementById('return').click()")
      await again
      await check(() => root.painted && !root.paintingError && !micAllowed, 'explicit recovery failed')
      // The synthetic home alternates between a saved marker and an opener.
      // A third visit presents the opener again. Dismiss it through the UI.
      await check(async () => popup?.painted && await localAction() === '返回', 'missing opener on recovery')
      await ui("document.getElementById('return').click()")
      await check(() => !popup && root.webContents === wc && !micAllowed, 'recovery opener stuck')
      console.log('PASS simulated renderer loss retires page grant until explicit reopen')
      const delayedImage = wc.loadURL(base + '/auth/delayed')
      await require('node:events').once(wc, 'dom-ready')
      await check(() => root.painted && wc.isLoading(), 'slow image blocked form', 650)
      if (root.getBounds().y !== 40 || !await ui("document.getElementById('note').textContent.includes('localhost')"))
        throw Error('missing sign-in origin')
      await delayedImage
      console.log('PASS usable before slow image completes')
      const slow = wc.loadURL(base + '/dots/slow')
      await check(() => ui("document.getElementById('note').textContent.includes('较慢')"), 'no slow feedback', 5500)
      await slow
      await check(async () => root.getBounds().y === 0 && !await localAction(), 'stale status after load')
      console.log('PASS slow page warning and automatic recovery')
      const conversation = root.webContents
      await check(() => !controls, 'idle renderer still attached', 3500)
      if (conversation !== wc || wc.isDestroyed()) throw Error('idle disposed conversation')
      console.log('PASS status renderer retired without replacing conversation')
      // Check an actual download event without saving a file or opening a sheet.
      await showBoard(panel.getBounds(), 'attachment')
      const policy = require('./policy.cjs')
      let result
      store.once('will-download', (event, item, owner) => {
        try {
          result = { owner: owner === wc, gesture: item.hasUserGesture(),
            origin: item.getInitiatorOrigin(), chain: item.getURLChain(),
            sheet: item.getSaveDialogOptions()?.title, automatic: item.getSavePath() }
        } finally { event.preventDefault() }
      })
      await wc.executeJavaScript(`(() => {
        const a = document.createElement('a')
        a.download = 'fixture.txt'
        a.href = URL.createObjectURL(new Blob(['local fixture']))
        a.click()
      })()`, true)
      await check(() => result, 'no attachment event')
      if (!result.owner || !result.gesture || result.origin !== policy.base || result.automatic ||
          result.sheet !== '保存 dot 附件' || !result.chain[0]?.startsWith('blob:' + policy.base + '/'))
        throw Error('attachment: ' + JSON.stringify(result))
      console.log('PASS interactive blob selected Save As without setting a path')
      // Only the loopback fixture supplies a path, after checking the native sheet.
      const tempFile = path.join(scratch, 'fixture-save.txt')
      const nextDownload = () => new Promise((resolve,reject) => {
        store.once('will-download', (event, item, owner) => {
          if (owner !== wc || wc.getURL() !== base+'/dots/slow' || item.getSavePath() ||
              item.getSaveDialogOptions()?.title !== '保存 dot 附件') {
            event.preventDefault()
            return reject(Error('bad download owner'))
          }
          item.setSavePath(tempFile)
          item.once('done', (_, state) => resolve(state))
        })
      })
      const attemptDownload = async () => {
        const result = nextDownload()
        await wc.executeJavaScript(`(() => {
          const a = document.createElement('a')
          a.download = 'fixture-save.txt'
          a.href = '/attachment'
          a.click()
        })()`, true)
        return Promise.race([result, new Promise(r => setTimeout(() => r('timeout'), 9000))])
      }
      const broken = await attemptDownload()
      if (!['interrupted','cancelled'].includes(broken) || require('node:fs').existsSync(tempFile))
        throw Error('incomplete transfer: '+broken)
      await check(async () => message.includes('下载中断') && await localAction() === '知道了',
        'missing interruption feedback')
      await ui("document.getElementById('return').click()")
      await check(() => !message && wc.getURL() === base+'/dots/slow', 'interruption lost document')
      console.log('PASS truncated download rejected, retry in same document')
      await wc.executeJavaScript("fetch('/restore').then(r => r.ok)")
      if (await attemptDownload() !== 'completed' || require('node:fs').readFileSync(tempFile,'utf8') !== 'Nearpane 你好')
        throw Error('download did not persist')
      await check(async () => await localAction() === '知道了', 'download status')
      await ui("document.getElementById('return').click()")
      await check(() => !message && wc.getURL() === base+'/dots/slow', 'dismiss reloaded the page')
      console.log('PASS local attachment bytes, dismiss without navigation')
      // Keep a real loopback transfer in flight while the user opens the
      // login provider. Its result must not interrupt that form or disappear.
      const popupFile = path.join(scratch, 'fixture-popup.txt')
      let started, finished
      const popupStarted = new Promise(resolve => { started = resolve })
      const popupFinished = new Promise(resolve => { finished = resolve })
      store.once('will-download', (event, item, owner) => {
        if (owner !== wc || item.getSavePath() ||
            item.getSaveDialogOptions()?.title !== '保存 dot 附件') {
          const previouslyPrevented = !!event.defaultPrevented
          event.preventDefault()
          started({accepted:false, owner: owner === wc, manual:!item.getSavePath(),
            sheet:item.getSaveDialogOptions()?.title === '保存 dot 附件',
            gesture:item.hasUserGesture(), previouslyPrevented})
          return
        }
        item.setSavePath(popupFile)
        item.once('done', (_, state) => finished(state))
        started({accepted:true, gesture:item.hasUserGesture()})
      })
      await wc.executeJavaScript(`(() => {
        const a = document.createElement('a')
        a.id='qa-popup-attachment'
        a.textContent='Local attachment'
        a.download = 'fixture-popup.txt'
        a.href='/attachment-with-popup'
        a.style.cssText='position:fixed;top:8px;left:8px;width:140px;height:50px;z-index:1000;background:white;color:black;'
        document.body.append(a)
        a.focus()
        return new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r(true))))
      })()`)
      focusPage()
      for (const type of ['mouseDown','mouseUp'])
        wc.sendInputEvent({type,button:'left',x:26,y:26,clickCount:1})
      const admission = await Promise.race([popupStarted,new Promise(r=>setTimeout(()=>r(null),3000))])
      console.log('local popup attachment admission', JSON.stringify(admission))
      if (!admission?.accepted || !admission.gesture)
        throw Error(admission ? 'popup attachment event rejected' : 'missing popup will-download event')
      await wc.executeJavaScript("void window.open('/auth/choice')", true)
      await check(() => popup?.painted && popup.login, 'missing attachment login popup')
      await popup.webContents.executeJavaScript("fetch('/finish-popup-attachment').then(r=>r.ok)")
      if (await Promise.race([popupFinished,new Promise(r=>setTimeout(()=>r('timeout'),9000))]) !== 'completed' ||
          require('node:fs').readFileSync(popupFile,'utf8') !== 'Nearpane popup test '.repeat(4096) + '你好')
        throw Error('popup transfer did not persist')
      if (message || await localAction() !== '返回') throw Error('attachment feedback covered login form')
      await ui("document.getElementById('return').click()")
      await check(async () => !popup && root.webContents === wc &&
        message === '附件已保存' && await localAction() === '知道了', 'attachment result lost on provider return')
      await ui("document.getElementById('return').click()")
      await check(() => !message && root.webContents === wc, 'attachment return reset conversation')
      await wc.executeJavaScript("document.getElementById('qa-popup-attachment')?.remove()")
      console.log('PASS actual local attachment completion waits for provider return')
      await hideBoard('attachment collapse')
      if (!wc.isAudioMuted()) throw Error('hidden web audio still playing')
      if (!inBoard || panel.isMovable() || panel.isResizable()) throw Error('not a board')
      const pos = screen.getPrimaryDisplay().workArea
      await showBoard({x:pos.x+24,y:pos.y+24,width:240,height:144}, 'attachment return')
      if (wc.isAudioMuted()) throw Error('audio not restored')
      // An immediate getBounds() misses the subsequent Stage Manager move.
      for (const x of [pos.x + 2, pos.x + pos.width - 238]) {
        command('board ' + x + ' ' + (pos.y + 78) + ' 236 134')
        await new Promise(resolve => setTimeout(resolve, 320))
        const anchored = panel.getBounds()
        if (anchored.x !== x || anchored.y !== pos.y + 78 || anchored.width !== 236 || anchored.height !== 134)
          throw Error('board drifted after show ' + JSON.stringify(anchored))
      }
      console.log('PASS settled left and right board anchors')
      command('board ' + (pos.x+24) + ' ' + (pos.y+24) + ' 240 144')
      const b = panel.getBounds()
      if (b.width !== 240 || b.height !== 144 || b.x !== pos.x+24 || b.y !== pos.y+24 ||
          Math.abs(wc.getZoomFactor()-1)>0.01) throw Error('incorrect board frame ' + JSON.stringify(b))
      if (!await wc.executeJavaScript("!!document.createElement('canvas').getContext('webgl2')"))
        throw Error('missing WebGL2')
      console.log('PASS 240 x 144 returned board, native scale, WebGL2')
      if (wc.getURL() !== base+'/dots/slow' || !base.startsWith('http://localhost:')) throw Error('not fixture')
      await wc.executeJavaScript(`(() => {
        const style = document.createElement('style')
        style.id = 'fixture-consent-style'
        style.textContent = '.fixture-consent-hidden { display:none !important }'
        document.head.append(style)
        const wrap = document.createElement('div')
        wrap.id = 'fixture-consent'
        const consent = document.createElement('section')
        consent.setAttribute('data-testid','cookie-banner')
        consent.innerHTML = '<button>Choose</button>'
        wrap.append(consent); document.body.append(wrap)
      })()`)
      const loginExpanded = () => beforeLogin && panel.getSize()[0] === Math.min(800, area.width)
        && panel.getSize()[1] === Math.min(650, area.height)
      const compactReturned = () => !beforeLogin && panel.getSize()[0] === 240 && panel.getSize()[1] === 144
      await check(loginExpanded, 'consent is clipped')
      verifyBackdrop(true, 'consent')
      await wc.executeJavaScript("document.getElementById('fixture-consent').classList.add('fixture-consent-hidden')")
      await check(compactReturned, 'board not restored after CSS hides consent')
      await wc.executeJavaScript("document.getElementById('fixture-consent').classList.remove('fixture-consent-hidden')")
      await check(loginExpanded, 'consent not expanded when CSS shows it again')
      await wc.executeJavaScript("document.querySelector('[data-testid=cookie-banner]').removeAttribute('data-testid')")
      await check(compactReturned, 'board not restored after provider marker removed')
      await wc.executeJavaScript("document.getElementById('fixture-consent').remove(); document.getElementById('fixture-consent-style').remove()")
      console.log('PASS delayed and CSS-hidden consent, restored original native board')
      await wc.executeJavaScript("document.body.insertAdjacentHTML('afterbegin','<header><button>登录</button></header>')")
      await check(() => beforeLogin && panel.getSize()[1] > 144, 'mobile guest header clipped')
      await wc.executeJavaScript("document.querySelector('header button').firstChild.nodeValue = 'Account'")
      await check(compactReturned, 'guest layout leaked after text-only login return')
      verifyBackdrop(false, 'return to conversation')
      await wc.executeJavaScript("document.querySelector('header').remove()")
      console.log('PASS login without a provider redirect and return')
      await wc.executeJavaScript("document.body.insertAdjacentHTML('afterbegin','<main id=fixture-style-probe style=background-color:red></main>')")
      const backgroundIs = color => wc.executeJavaScript("getComputedStyle(document.getElementById('fixture-style-probe')).backgroundColor").then(value => value === color)
      await check(() => backgroundIs('rgba(0, 0, 0, 0)'), 'compact style not installed')
      await wc.executeJavaScript("history.replaceState(null,'','/settings')")
      await check(() => backgroundIs('rgb(255, 0, 0)'), 'compact style leaked into another route')
      await wc.executeJavaScript("history.replaceState(null,'','/dots/slow')")
      await check(() => backgroundIs('rgba(0, 0, 0, 0)'), 'compact style not restored')
      await wc.executeJavaScript("document.getElementById('fixture-style-probe').remove()")
      console.log('PASS compact style removed and restored during real Chromium same-document navigation')
      const usable = await wc.executeJavaScript(`(() => {
        const main = document.createElement('main')
        main.style.cssText = 'position:fixed;inset:0;background:white;z-index:999'
        main.innerHTML = '<div role="log">' + 'Message<br>'.repeat(80) + '</div>' +
          '<form><div>sample.txt</div><textarea rows="2" style="width:500px">Draft</textarea>' +
          '<div role="toolbar" style="display:flex"><button>Attach</button><button>Send</button></div></form>'
        document.body.append(main)
        try {
          const log = main.firstChild
          log.scrollTop = 40
          return log.clientHeight > 0 && log.scrollTop > 0 && main.scrollHeight <= main.clientHeight &&
            main.scrollWidth <= main.clientWidth && [...main.querySelectorAll('button,textarea')].every(el => {
              const r = el.getBoundingClientRect()
              return r.left >= 0 && r.right <= innerWidth && r.bottom <= innerHeight &&
                document.elementFromPoint(r.x+r.width/2, r.y+r.height/2) === el
            })
        } finally { main.remove() }
      })()`)
      if (!usable) throw Error('narrow composer obscured')
      console.log('PASS narrow history scroll and composer hit targets')
      async function mountEmbedded(wc) {
        // The signed-in document stacks three independently positioned layers.
        // A linear log/form fixture cannot catch the profile covering the editor.
        await wc.executeJavaScript(`(() => {
          const shell = document.createElement('div')
          shell.id = 'embedded-test'
          shell.className = 'shell-debug-panel-margins'
          shell.style.cssText = 'position:relative;height:100dvh;background:white'
          shell.innerHTML = \\`
            <style>
              body { margin:0 }
              #embedded-test * {box-sizing:border-box}
              #embedded-test button {width:36px;height:36px;padding:0}
              .shell-header-controls {display:flex;position:fixed;inset:0 0 auto;height:52px;z-index:3}
              .origin-top {position:absolute;inset:0 0 auto;z-index:4;pointer-events:none}
              .origin-top > div {display:flex;justify-content:center;padding-top:6px}
              .origin-top button {position:absolute;inset:0;width:100% !important;height:100% !important;pointer-events:auto}
              .reply-chain-room-avatar {width:56px;height:56px;background:orange;border-radius:50%}
              .thread-pane {position:relative;height:100%}
              .messages-scroll {position:absolute;inset:0;overflow:auto;padding-top:112px}
              .conversation-footer {position:absolute;inset:auto 0 0}
              .h-0 {height:0;position:relative}
              .h-0 button {position:absolute;right:0;top:-4px}
              .composer-wrap {padding-bottom:10px}
              .mx-auto {padding-inline:16px}
              #grid {display:grid;grid-template-columns:36px 1fr auto;gap:0 8px;align-items:center;padding:0 8px 8px}
              #entry {grid-column:1/-1;margin:0 -8px}
              #entry > div {padding:15px 14px 16px 15px}
              .message-body, .message-bubble, .markdown-prose-text, .ProseMirror, .ProseMirror > p {
                font-size:16px;line-height:26px;margin:0
              }
              .ProseMirror {min-height:26px;overflow-wrap:anywhere}
              .justify-self-end {grid-area:2/3;display:flex}
            </style>
            <header class="shell-header-controls"><button>☰</button><button>↗</button>
              <button>✎</button><button>☷</button><button>＋</button></header>
            <div class="origin-top"><div><div style="position:relative"><button aria-label="个人菜单"></button>
              <div class="reply-chain-room-avatar"></div><div style="height:26px">Dot</div>
            </div></div></div>
            <main class="thread-pane">
              <div class="messaging-root messaging-embedded"><div class="messages-scroll">
                <div class="message-list"><div class="message-body"><div class="message-bubble">
                  <p class="markdown-prose-text">在侧栏里阅读回复，也能直接接着写。</p>
                </div></div>\\${'对话内容<br>'.repeat(60)}<span id="last-reply">最后一行</span></div><div id="measured-space"></div>
              </div></div>
              <div class="conversation-footer"><div class="h-0"><button>↓</button></div>
                <div class="reply-chain-host"><div class="composer-wrap">
                <div class="mx-auto"><div id="grid">
                  <div id="entry"><div><div class="text-size-chat">
                    <div class="ProseMirror" contenteditable="true"><p>草稿</p></div>
                  </div></div></div>
                  <div class="justify-self-start"><button>＋</button></div>
                  <div class="justify-self-end"><button>◉</button><button>↑</button></div>
                </div></div>
              </div></div></div>
            </main>\\`
          document.body.prepend(shell)
        })()`)
      }
      // Explicitly exercise the baseline when enhancement is unavailable.
      await wc.executeJavaScriptInIsolatedWorld(1001, [{code:'globalThis.stopQuestionRow?.()'}])
      await mountEmbedded(wc)
      try {
        for (const [width,height] of [[236,153],[236,134],[184,172],[236,230],[236,440],[510,400],[236,114],[236,96],[236,58]]) {
          await showBoard({x:pos.x+24,y:pos.y+24,width,height}, 'embedded thread')
          // A resize changes the viewport before the next ResizeObserver
          // delivery. Verify the inset from this frame, not the prior draft.
          await check(() => wc.executeJavaScript(`(() => {
            const pane = document.querySelector('#embedded-test main')
            const footer = pane.querySelector('.conversation-footer')
            return innerWidth === ${width} && innerHeight === ${height} &&
              pane.style.getPropertyValue('--np-footer') === footer.offsetHeight + 'px'
          })()`), 'viewport or measured footer did not settle ' + width + 'x' + height)
          const result = await wc.executeJavaScript(`(() => {
            const shell = document.getElementById('embedded-test')
            const log = shell.querySelector('.messages-scroll')
            const field = shell.querySelector('.ProseMirror')
            const footer = shell.querySelector('.conversation-footer')
            const short = innerHeight < 96
            const hit = el => {
              const r = el.getBoundingClientRect()
              return r.width > 0 && r.height > 0 && r.left >= 0 && r.top >= 0 &&
                r.right <= innerWidth && r.bottom <= innerHeight &&
                el.contains(document.elementFromPoint(r.left+r.width/2, r.top+r.height/2))
            }
            // Check BEFORE scrollIntoView: a hidden initial editor used to pass.
            if (![field,...footer.querySelectorAll('#grid button')].every(hit)) return 'initial editor or action'
            const portrait = shell.querySelector('.reply-chain-room-avatar')
            const menu = shell.querySelector('.origin-top button')
            const trigger = menu.getBoundingClientRect()
            if (portrait.offsetWidth > 1 || portrait.offsetHeight > 1 ||
                getComputedStyle(portrait).pointerEvents !== 'none' ||
                getComputedStyle(menu.parentElement, '::after').content === 'none' ||
                trigger.height < 26 || trigger.width < 26 || trigger.bottom > log.getBoundingClientRect().top)
              return 'profile overlay or missing action'
            const readable = footer.getBoundingClientRect().top - Math.max(0, log.getBoundingClientRect().top)
            if (footer.offsetHeight > 36 || (innerHeight === 134 && readable < 70) ||
                (short && readable < 20)) return 'single-line budget'
            const prose = log.querySelector('.markdown-prose-text')
            for (const el of [...log.querySelectorAll('.message-body,.message-bubble,.markdown-prose-text'),
                              field, field.firstElementChild]) {
              const css = getComputedStyle(el)
              if (css.fontSize !== '14px' || css.lineHeight !== (log.contains(el) ? '20px' : '22px'))
                return 'chat typography'
            }
            if (prose.scrollWidth > prose.clientWidth || (innerWidth <= 236 && prose.clientHeight < 40))
              return 'wrapped message'
            const key = shell.querySelector('.justify-self-start button')
            if (key.offsetWidth !== (innerWidth <= 229 || innerHeight <= 123 ? 26 : 30))
              return 'composer button size'
            log.scrollTop = 60
            if (log.scrollTop < 1 || footer.getBoundingClientRect().top - log.getBoundingClientRect().top < 36)
              return 'no readable transcript'
            // Model the web app's own measured bottom spacer. A second
            // subtraction loses the last reply or leaves an empty strip.
            const spacer = shell.querySelector('#measured-space')
            spacer.style.height = footer.offsetHeight + 'px'
            for (const measured of [true, false]) {
              if (!measured) spacer.remove()
              log.scrollTop = log.scrollHeight
              const last = shell.querySelector('#last-reply').getBoundingClientRect()
              const gap = footer.getBoundingClientRect().top - last.bottom
              if (gap < -1 || gap > 8) return 'last reply gap ' + gap + ', measured spacer ' + measured
            }
            log.append(spacer)
            const targets = [...shell.querySelectorAll('button'), field]
            for (const target of targets) {
              if (short) target.scrollIntoView({block:'nearest'})
              if (!hit(target)) return 'target ' + targets.indexOf(target)
            }
            if (field.textContent !== '草稿' || shell.scrollWidth > innerWidth) return 'draft or width'
            if (short) shell.scrollTop = 0
            const preview = document.createElement('div')
            preview.style.height = '98px'
            preview.innerHTML = '<button style="width:26px;height:26px">×</button>'
            shell.querySelector('.composer-wrap').prepend(preview)
            if (!hit(field) || !hit(key)) return 'attachment displaced editor'
            preview.firstChild.scrollIntoView({block:'nearest'})
            if (!hit(preview.firstChild)) return 'attachment removal unreachable'
            preview.remove()
            if (short) shell.scrollTop = 0
            if (!short) {
              const entry = document.getElementById('entry')
              field.firstElementChild.textContent = '多行草稿'.repeat(32)
              entry.scrollTop = 48
              if (!entry.scrollTop || footer.getBoundingClientRect().top < Math.min(68, innerHeight - 30)) return 'long draft'
              field.firstElementChild.textContent = '草稿'
            }
            return 'ok'
          })()`)
          if (result !== 'ok') throw Error('embedded ' + width + 'x' + height + ': ' + result)
          if (width !== 236 || height !== 134) continue
          // Resize the actual editable area via Chromium and verify the clip
          // follows its new bounds. A static inset lets replies shine through.
          const point = await wc.executeJavaScript(`(() => {
            const r = document.querySelector('#entry .ProseMirror').getBoundingClientRect()
            return {x: Math.round(r.x+8), y: Math.round(r.y+r.height/2)}
          })()`)
          for (const type of ['mouseDown', 'mouseUp'])
            wc.sendInputEvent({type, ...point, button:'left', clickCount:1})
          await check(() => wc.executeJavaScript("document.activeElement.matches('#entry .ProseMirror')"), 'editor first click')
          await wc.insertText('窄板中文输入测试，连续输入到第二行')
          await check(() => wc.executeJavaScript(`(() => {
            const shell = document.getElementById('embedded-test')
            const field = shell.querySelector('.ProseMirror')
            const footer = shell.querySelector('.conversation-footer')
            const clip = getComputedStyle(shell.querySelector('.messages-scroll')).clipPath
            return document.activeElement === field && field.textContent.includes('窄板中文输入测试') &&
              footer.offsetHeight > 36 && footer.offsetHeight <= 60 &&
              clip === 'inset(0px 0px ' + footer.offsetHeight + 'px)'
          })()`), 'Chinese draft or dynamic footer clip')
          await wc.executeJavaScript(`(() => {
            const field = document.querySelector('#entry .ProseMirror')
            field.blur()
            field.firstElementChild.textContent = '草稿'
          })()`)
        }
        // Last size above is one rail key. A non-compact status used to
        // leave just 2 pt of the conversation visible on this board.
        notify('下载已中断，请重新选择附件。')
        await check(async () => await ui(`(() => {
          const button = document.getElementById('return')
          const r = button.getBoundingClientRect()
          return button.textContent === '知道了' && r.height >= 26 && r.top >= 0 &&
            r.bottom <= innerHeight && button.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))
        })()`), 'one-key action clipped')
        await check(async () => await wc.executeJavaScript(`(() => {
          const field = document.querySelector('#embedded-test .ProseMirror')
          const r = field.getBoundingClientRect()
          return innerHeight >= 32 && r.top >= 0 && r.bottom <= innerHeight &&
            field.textContent === '草稿' && field.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))
        })()`), 'one-key notice hid the editor')
        await ui("document.getElementById('return').click()")
        await check(async () => !message && await wc.executeJavaScript('innerHeight === 58'), 'one-key status dismissal')
        await showBoard({x:pos.x+24,y:pos.y+24,width:236,height:134}, 'empty thread')
        await wc.executeJavaScript(`(() => {
          const shell = document.getElementById('embedded-test')
          shell.querySelector('.messaging-embedded').remove()
          const button = shell.querySelector('.origin-top button')
          button.append(shell.querySelector('.reply-chain-room-avatar'))
          const footer = shell.querySelector('.conversation-footer')
          footer.replaceWith(footer.cloneNode(true))
        })()`)
        await check(() => wc.executeJavaScript(`(() => {
          const shell = document.getElementById('embedded-test')
          const menu = shell.querySelector('.origin-top button')
          const field = shell.querySelector('.ProseMirror')
          const hit = el => {
            const r = el.getBoundingClientRect()
            return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2))
          }
          return innerHeight === 134 && hit(menu) && hit(field) &&
            getComputedStyle(menu, '::after').content !== 'none' &&
            menu.firstElementChild.offsetWidth <= 1 &&
            shell.querySelector('main').style.getPropertyValue('--np-footer') === '34px'
        })()`), 'empty conversation or replaced composer')
      } finally {
        await wc.executeJavaScript("document.getElementById('embedded-test').remove()")
        await showBoard({x:pos.x+24,y:pos.y+24,width:240,height:144}, 'embedded return')
      }
      console.log('PASS embedded Dot transcript, compact composer, profile and input targets through nine viewport sizes')
      const options = { frameURL:wc.getURL(), x:26, y:26, isEditable:true, editFlags:{canPaste:true,canSelectAll:true} }
      const menu = editMenu(wc, options)
      if (!menu?.getMenuItemById('paste').enabled || menu.getMenuItemById('copy').enabled ||
          editMenu(wc,{...options,frameURL:'about:blank'}) || editMenu(wc,{...options,isEditable:false}))
        throw Error('edit availability')
      // Right-click an actual editable element, intercept only the QA menu
      // presentation and invoke Select All without touching the clipboard.
      await wc.executeJavaScript(`(() => {
        const box = document.createElement('textarea')
        box.style.cssText='position:fixed;inset:0;width:180px;height:90px;z-index:99'
        box.value = 'board'
        document.body.append(box)
        box.focus()
        return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true))))
      })()`)
      let clicked = false
      const originalPopup = Menu.prototype.popup
      try {
        Menu.prototype.popup = function () {
          const all = this.getMenuItemById('selectAll')
          // A real user picks the item after Chromium finishes the mouse event.
          if (all?.enabled) { clicked = true; setImmediate(() => all.click()) }
        }
        for (const type of ['mouseDown', 'mouseUp'])
          wc.sendInputEvent({ type, button:'right', x:26, y:26, clickCount:1 })
        await check(() => clicked, 'missing context menu')
        await check(async () => await wc.executeJavaScript(
          "document.activeElement.selectionEnd - document.activeElement.selectionStart === 5"), 'right-click edit')
      } finally { Menu.prototype.popup = originalPopup }
      console.log('PASS native right-click selection, frame and edit flags')
      if (process.env.GITHUB_ACTIONS === 'true' && process.env.NEARPANE_DOT_TEST_PASTE === 'github-hosted') {
        require('electron').clipboard.writeText('isolated-paste')
        await wc.executeJavaScript(`(() => {
          const b = document.createElement('input')
          b.id = 'qa-other'
          b.style.cssText='position:fixed;right:0;top:0;width:24px;z-index:99'
          document.body.append(b)
        })()`)
        const menuActive = () => wc.executeJavaScriptInIsolatedWorld(1001, [{code:'!!globalThis.dotMenu'}])
        const open = async () => {
          await wc.executeJavaScript("document.querySelector('textarea').focus()")
          const item = editMenu(wc, options).getMenuItemById('paste')
          await check(menuActive, 'missing menu target')
          return item
        }
        const pick = async item => {
          item.click()
          await check(async () => !await menuActive(), 'menu did not retire')
        }
        const focusOther = () => wc.executeJavaScript("document.getElementById('qa-other').focus()")
        const value = () => wc.executeJavaScript("document.getElementById('qa-other').value")
        const pending = await open()
        await focusOther()
        await pick(pending)
        if (await value()) throw Error('right-click followed focus into another editor')
        // Move focus only after authorization, immediately before the actual
        // browser command. The event in B must be blocked, not just detected.
        const late = await open()
        const execute = wc.executeJavaScriptInIsolatedWorld
        let switched = false
        try {
          wc.executeJavaScriptInIsolatedWorld = async function (world, scripts) {
            const ok = await execute.call(wc, world, scripts)
            if (ok === true && scripts[0].code.includes(".consume('paste')")) {
              await focusOther()
              switched = true
            }
            return ok
          }
          await pick(late)
        } finally { wc.executeJavaScriptInIsolatedWorld = execute }
        if (!switched || await value()) throw Error('late focus change reached another editor')
        const native = wc.paste
        let commands = 0
        try {
          wc.paste = () => { commands++ } // Native command produced no event.
          await pick(await open())
          if (commands !== 1) throw Error('original field did not receive one command')
        } finally { wc.paste = native }
        await focusOther()
        wc.paste()
        await check(async () => await value() === 'isolated-paste', 'independent native paste swallowed')
        await wc.executeJavaScript("document.getElementById('qa-other').remove();document.querySelector('textarea').focus()")
        console.log('PASS same-frame menu retarget rejected and next native paste independent')
        // Keep one real element and one selection. A different thread must
        // retire the gesture, even if the user comes back before choosing it.
        const route = suffix => wc.executeJavaScript("history.replaceState(null,''," + JSON.stringify('/dots/slow'+suffix) + ");true")
        const boardText = () => wc.executeJavaScript("document.querySelector('textarea').value")
        await wc.executeJavaScript("document.querySelector('textarea').select()")
        const old = await open()
        await route('?id=other')
        await route('')
        await old.click()
        if (await boardText() !== 'board') throw Error('old menu followed a switched conversation')
        const same = await open()
        await route('?message_id=anchor#reply')
        await same.click()
        await check(async () => await boardText() === 'isolated-paste', 'message anchor cancelled same-editor menu paste')
        await route('')
        await wc.executeJavaScript("document.querySelector('textarea').value='board'")
        console.log('PASS same-editor message anchor and cross-thread round trip')
      }
      if (!app.commandLine.hasSwitch('use-fake-device-for-media-stream') || wc.getURL() !== base+'/dots/slow')
        throw Error('not isolated')
      // Keep unsent state only in the isolated document. Do not serialize a
      // draft to host storage or touch the user's clipboard or real files.
      await wc.executeJavaScript(`(() => {
        const box = document.querySelector('textarea')
        box.value = '未发送的文字 · board'
        box.setSelectionRange(2, 6)
        const file = document.createElement('input')
        file.type = 'file'
        const list = new DataTransfer()
        list.items.add(new File(['附件内容'], 'draft.txt', {type:'text/plain'}))
        file.files = list.files
        document.body.append(file)
        return true
      })()`)
      const sameDraft = () => wc.executeJavaScript(`(async () => {
        const box = document.querySelector('textarea')
        const files = document.querySelector('input[type=file]')?.files
        return box?.value === '未发送的文字 · board' && box.selectionStart === 2 &&
          box.selectionEnd === 6 && files?.length === 1 && files[0].name === 'draft.txt' &&
          await files[0].text() === '附件内容'
      })()`)
      // Cancel real provisional requests before and after the slow warning.
      // The old document, draft, attachment and its renderer must survive.
      // Exercise the four-second warning once in the conversation run.
      // Keep the independent device runs within their existing exit budget.
      const device = process.env.DOT_DEVICE_TEST === '1'
      for (const late of device ? [false] : [false,true]) {
        const request = (query = '') => wc.loadURL(base + '/dots/abort' + query).then(() => 0, e => e.errno)
        const stopped = request()
        await check(() => root.navigating && wc.isLoadingMainFrame(), 'missing provisional load')
        if (late) await check(() => !!root.slow && root.getBounds().y > 0, 'missing pending slow notice', 6000)
        // stop() may reject loadURL with ERR_FAILED and only emit
        // did-stop-loading. Superseding a pending request may emit ERR_ABORTED.
        const replacement = late ? request('?next') : null
        if (replacement) {
          if (await stopped !== -3) throw Error('expected a superseded navigation')
          await check(() => root.navigating && !!root.timer && !root.slow &&
            wc.isLoadingMainFrame(), 'superseded load cleared the next timer')
        }
        wc.stop()
        const code = await (replacement || stopped)
        if (![-2,-3].includes(code)) throw Error('unexpected stop result ' + code)
        await check(() => !root.navigating && !root.timer && !root.slow && !root.stalled && root.getBounds().y === 0,
          'cancelled navigation left a reload action')
        if (wc.getURL() !== base+'/dots/slow' || !root.draftAtRisk || !await sameDraft())
          throw Error('cancel dropped the original draft')
      }
      console.log('PASS main-frame cancellation retains draft and removes reload action', device ? 'early' : 'early and slow')
      // Aggregate only the isolated helper's actual Electron child processes.
      // Working-set size is KiB; this is not a system-wide or unique RSS sum.
      // Chromium/WindowServer reclaim timings vary, so record the numbers
      // without treating an arbitrary byte threshold as a passing result.
      const metrics = label => {
        const processes = app.getAppMetrics()
        const rootPID = wc.getOSProcessId()
        const controlPID = controls?.webContents.getOSProcessId()
        const valid = processes.filter(p => Number.isFinite(p.memory?.workingSetSize))
        if (!valid.length || !valid.some(p => p.pid === rootPID)) throw Error('missing Electron process metrics')
        const byType = {}
        for (const p of valid) {
          const type = byType[p.type] ||= {count:0, workingSetKiB:0}
          type.count++
          type.workingSetKiB += p.memory.workingSetSize
        }
        console.log('RESOURCE isolated Electron', JSON.stringify({label, rootPID, controlPID,
          count:valid.length, workingSetKiB:valid.reduce((n,p)=>n+p.memory.workingSetSize,0), byType}))
      }
      notify('附件已保存')
      await check(async () => await localAction() === '知道了', 'missing lock status')
      const lockedControl = controls.webContents
      metrics('visible-status-before-lock')
      powerMonitor.emit('lock-screen')
      powerMonitor.emit('suspend')
      await check(() => !controls && lockedControl.isDestroyed(), 'locked local status renderer did not retire', 3500)
      metrics('locked-no-status')
      powerMonitor.emit('resume')
      if (!wc.isAudioMuted() || isActiveChat(wc) || controls) throw Error('reactivated before unlock')
      powerMonitor.emit('unlock-screen')
      if (wc.isAudioMuted() || !await sameDraft()) throw Error('draft or playback not restored')
      await check(async () => await localAction() === '知道了', 'status not restored after unlock')
      metrics('unlocked-status')
      await ui("document.getElementById('return').click()")
      await check(() => !controls, 'idle controls retained after dismiss', 3500)
      const renderer = wc.getOSProcessId()

      // Inject only the provisional-failure event, not a forced new navigation.
      // This proves the live DOM is retained when Chromium reports a failure.
      wc.emit('did-fail-load', {}, -105, '', base+'/dots/failure', true)
      if (!root.painted || !root.draftAtRisk || !root.stalled || !await sameDraft())
        throw Error('provisional network failure hid the old draft')
      wc.emit('responsive')
      console.log('PASS provisional failure preserves old document, input and attached file')
      metrics('visible-draft')
      await hideBoard('draft collapse')
      await check(() => wc.executeJavaScript('document.hidden'), 'page not backgrounded')
      await new Promise(resolve => setTimeout(resolve, 7200))
      if (controls || wc.isDestroyed() || renderer !== wc.getOSProcessId()) throw Error('hidden draft resource state')
      metrics('hidden-draft-7s')
      const reopened = Date.now()
      await showBoard({x:pos.x+24,y:pos.y+24,width:185,height:420}, 'draft return')
      if (wc !== root.webContents || renderer !== wc.getOSProcessId() || !await sameDraft())
        throw Error('renderer or draft lost while switching boards')
      await wc.executeJavaScript('new Promise(ok => requestAnimationFrame(() => requestAnimationFrame(() => ok(true))))')
      console.log('PASS same renderer, selection and attachment bytes; two frames (ms)',Date.now()-reopened)
      metrics('reopened-same-draft')
      const compactStarted = Date.now()
      const compactReady = () => panel.isVisible() && !controlsParked && root.getBounds().y === 36 &&
        ui(`(() => {
          const button = document.getElementById('return'), b = button.getBoundingClientRect()
          return document.getElementById('note').textContent === '附件已保存' &&
            button.textContent === '知道了' &&
            button.contains(document.elementFromPoint(b.x+b.width/2,b.y+b.height/2))
        })()`)
      notify('附件已保存')
      // A renderer can hang inside executeJavaScript too. Keep a strict
      // 2.2 s pass deadline even in that case. Observe later readiness
      // with the same probe for diagnosis only, never as a second attempt.
      const compactProbe = check(compactReady, 'missing compact notice', 4700).then(() => true)
      const observeCompact = async ms => {
        let timeout
        try {
          return await Promise.race([compactProbe,
            new Promise(resolve => { timeout = setTimeout(resolve, ms, false) })])
        } finally { clearTimeout(timeout) }
      }
      if (!await observeCompact(2200) || Date.now()-compactStarted > 2200) {
        snapshot('compact notice missed deadline')
        const late = await observeCompact(2500).catch(() => false)
        console.error('compact notice', late ? 'late' : 'still unavailable', 'ms', Date.now()-compactStarted)
        throw Error('missing compact notice')
      }
      console.log('PASS compact notice hit target (ms)', Date.now()-compactStarted)
      await check(async () => await ui("document.documentElement.scrollWidth <= innerWidth && document.querySelector('aside').scrollHeight <= innerHeight"), 'compact notice overflow')
      await ui("document.getElementById('return').click()")
      await check(() => !message && root.getBounds().y === 0, 'compact notice not dismissed')
      notify('请在系统设置的“隐私与安全性 → 麦克风”允许访问后重开 dot。')
      for (const width of [184,185,186]) for (const height of [87,172]) {
        await showBoard({x:pos.x+24,y:pos.y+24,width,height}, 'narrow permission notice')
        await check(() => ui(`(() => {
          const note = document.getElementById('note'), button = document.getElementById('return')
          if (innerWidth !== ${width} || innerHeight !== ${height === 87 ? 55 : 56} ||
              !note.textContent.endsWith('重开 dot。')) return false
          for (const size of ['', '17px']) {
            note.style.fontSize = size
            const b = button.getBoundingClientRect()
            const r = document.createRange()
            r.selectNodeContents(note)
            note.scrollTop = note.scrollHeight
            if (r.getBoundingClientRect().bottom > innerHeight+1 || (!size && note.scrollTop) ||
                note.scrollWidth > note.clientWidth || b.top < 0 || b.bottom > innerHeight ||
                !button.contains(document.elementFromPoint(b.x+b.width/2,b.y+b.height/2))) return false
          }
          note.style.fontSize = ''
          note.scrollTop = 0
          return true
        })()`), 'clipped notice at ' + width + 'x' + height).catch(async error => {
          const bounds = await ui(`(() => {
            const note = document.getElementById('note'), button = document.getElementById('return')
            const r = document.createRange()
            r.selectNodeContents(note)
            const b = button.getBoundingClientRect()
            return [innerWidth,innerHeight,note.style.fontSize,note.clientWidth,note.scrollWidth,
              note.clientHeight,note.scrollHeight,note.scrollTop,r.getBoundingClientRect().bottom,
              b.top,b.bottom,button.contains(document.elementFromPoint(b.x+b.width/2,b.y+b.height/2))]
          })()`)
          throw Error(error.message+' '+JSON.stringify(bounds))
        })
      }
      await ui("document.getElementById('return').click()")
      await check(() => !message, 'permission notice not dismissed')
      console.log('PASS permission notice final line and action at 184–186 px, 55/56 px and enlarged text')
      if (!await sameDraft()) throw Error('notification reset the draft')
      command('board ' + (pos.x+24) + ' ' + (pos.y+24) + ' 240 144')
      console.log('PASS unsent draft survives simulated sleep, collapse and 185pt notice')
      const audioRequest = {isMainFrame:true, requestingUrl:wc.getURL(),mediaTypes:['audio']}
      if (await grantAudio(wc,'media',{...audioRequest,mediaTypes:['video']}) || count) throw Error('camera')
      if (device) {
        const denied = await wc.executeJavaScript(`navigator.mediaDevices.getUserMedia({audio:true})
          .then(() => 'unexpected access', e => e.name)`, true)
        if (denied !== 'NotAllowedError' || count !== 1 || micAllowed) throw Error('decline: '+denied)
        console.log('PASS getUserMedia denied before consent')
      } else if (await grantAudio(wc,'media',audioRequest) || count !== 1) throw Error('decline')
      await hideBoard('declined microphone')
      if (root?.webContents !== wc || wc.isDestroyed() || micAllowed) throw Error('declined document lost on hide')
      consent = true
      if (await grantAudio(wc,'media',audioRequest) || count !== 1) throw Error('hidden')
      await showBoard({x:pos.x+24,y:pos.y+24,width:240,height:144}, 'microphone return')
      if (root?.webContents !== wc || wc.isDestroyed() || micAllowed || !isActiveChat(wc))
        throw Error('declined document not active before new microphone request')
      snapshot('visible before microphone request')
      // Hold a real dismiss action across grant. Once authorized, notices
      // no longer turn the revoke control back into a dismiss control.
      notify('附件已保存')
      await check(async () => await localAction() === '知道了', 'pre-grant dismiss missing')
      const dismissOwner = controls.webContents
      await ui("document.getElementById('return').dispatchEvent(new PointerEvent('pointerdown', {button:0}))")
      if (device) {
        const result = await wc.executeJavaScript(`(async () => {
          window.qaStream = await navigator.mediaDevices.getUserMedia({audio:true})
          return qaStream.getAudioTracks()[0]?.readyState
        })()`, true)
        snapshot('after synthetic device request')
        if (result !== 'live') throw Error('no audio device')
        console.log('PASS synthetic device through getUserMedia')
      } else {
        if (!await grantAudio(wc,'media',audioRequest)) throw Error('local audio authorization')
        await wc.executeJavaScript(`(async () => {
          const ctx = new AudioContext({sinkId:{type:'none'}})
          await ctx.resume()
          const tone = ctx.createOscillator(), dest = ctx.createMediaStreamDestination()
          tone.connect(dest)
          tone.start()
          window.qaStream = dest.stream
          return true
        })()`,true)
        console.log('PASS synthetic Web Audio source (no device)')
      }
      await check(async () => micAllowed && await localAction() === '撤销并重载','no revoke control')
      if (controls.webContents !== dismissOwner) throw Error('held dismissal lost its control surface')
      await ui("document.getElementById('return').click()")
      await new Promise(r => setTimeout(r, 140))
      if (!micAllowed || root?.webContents !== wc ||
          !await wc.executeJavaScript("qaStream.getAudioTracks()[0].readyState === 'live'"))
        throw Error('expired dismiss hit the replacement revoke button')
      console.log('PASS an expired notice cannot revoke voice or reload the conversation')
      // Hosted Electron previously delivered the preceding hide after the
      // board reopened and a new mic grant was live. Reproduce that precise
      // stale callback too; the actual consent, media stream and native host
      // show/hide calls remain in this fixture.
      if (!panel.isVisible()) throw Error('not a visible board before stale native event')
      const previousEpoch = voiceEpoch, heldControls = controls.webContents
      panel.emit('hide')
      if (!panel.isVisible() || root?.webContents !== wc || wc.isDestroyed() || !micAllowed ||
          controlsParked || controls?.webContents !== heldControls || voiceEpoch !== previousEpoch)
        throw Error('late native hide affected a visible conversation or new grant')
      if (!await sameDraft()) throw Error('draft changed across native hide')
      if (!await wc.executeJavaScript("qaStream.getAudioTracks()[0].readyState === 'live'"))
        throw Error('synthetic audio track ended across native hide')
      console.log('PASS late native hide leaves visible granted document and unsent draft intact')
      const fitted = () => ui(`(() => {
        const bar = document.querySelector('aside'), note = document.getElementById('note')
        return bar.offsetHeight === 36 && note.scrollWidth <= note.clientWidth &&
          note.scrollHeight <= note.clientHeight && bar.scrollWidth <= bar.clientWidth
      })()`)
      await check(async () => root.getBounds().y === 36 && await fitted(), 'compact grant clipped')
      notify('附件已保存')
      const shownNotice = () => ui("document.getElementById('note').textContent")
      await check(async () => await localAction() === '撤销并重载' &&
        await shownNotice() === '附件已保存' && await fitted(), 'success notice hid revoke or clipped')
      notify(downloadInterrupted)
      await check(async () => await localAction() === '撤销并重载' &&
        await shownNotice() === downloadInterrupted, 'interruption hid revoke')
      if (!micAllowed || root?.webContents !== wc || !await sameDraft() ||
          !await wc.executeJavaScript("qaStream.getAudioTracks()[0].readyState === 'live'"))
        throw Error('notice destroyed call or draft')
      message = ''
      render()
      await check(async () => await localAction() === '撤销并重载' &&
        await shownNotice() === '本页可用麦克风', 'notice did not expire')
      console.log('PASS download notice preserves live audio and draft document at 240 pt')
      // Only the isolated fixture's local, script-free status strip is lost.
      const former = controls.webContents
      former.emit('render-process-gone', {}, {reason: 'crashed'})
      await check(async () => controls?.webContents !== former && await localAction() === '撤销并重载',
        'lost status strip left no way to stop voice')
      if (!former.isDestroyed() || root?.webContents !== wc || !micAllowed ||
          !await sameDraft() || !await wc.executeJavaScript("qaStream.getAudioTracks()[0].readyState === 'live'"))
        throw Error('recovery replaced the chat or lost the voice control')
      console.log('PASS recovered local controls without closing the chat or touching the draft')
      // A nonempty Opus container can encode silence. Check the decoded
      // waveform on a second loopback peer, with no signaling service, no
      // external ICE servers, no physical microphone and no speaker output.
      const audioResult = await wc.executeJavaScript(`(async () => {
        const ctx = new AudioContext({sinkId:{type:'none'}})
        const tx = new RTCPeerConnection({iceServers:[]})
        const rx = new RTCPeerConnection({iceServers:[]})
        try {
          await ctx.resume()
          const received = new Promise(resolve => { rx.ontrack = e => resolve(e.streams[0]) })
          const exchange = async (from, to, desc) => {
            const ready = new Promise(resolve => {
              from.onicecandidate = e => { if (!e.candidate) resolve() }
            })
            await from.setLocalDescription(desc)
            await ready
            await to.setRemoteDescription(from.localDescription)
          }
          tx.addTrack(qaStream.getAudioTracks()[0], qaStream)
          await exchange(tx, rx, await tx.createOffer())
          await exchange(rx, tx, await rx.createAnswer())
          const stream = await received
          const sink = new Audio()
          sink.muted = true
          sink.srcObject = stream
          await sink.play()
          const source = ctx.createMediaStreamSource(stream)
          const meter = ctx.createAnalyser()
          source.connect(meter).connect(ctx.destination)
          const buf = new Float32Array(meter.fftSize)
          const recorder = new MediaRecorder(qaStream)
          const recorded = new Promise(resolve => {recorder.ondataavailable = e => resolve(e.data.size)})
          recorder.start()
          const started = performance.now()
          let peak = 0
          while (performance.now()-started < 6000) {
            await new Promise(r => setTimeout(r, 25))
            meter.getFloatTimeDomainData(buf)
            for (const x of buf) peak = Math.max(peak, Math.abs(x))
            if (peak > 0.001 && performance.now()-started > 700) break
          }
          recorder.stop()
          const inbound = [...(await rx.getStats()).values()].find(s => s.type === 'inbound-rtp' && s.kind === 'audio')
          sink.pause()
          sink.srcObject = null
          return {peak, size:await recorded, packets:inbound?.packetsReceived, energy:inbound?.totalAudioEnergy}
        } finally {
          tx.close()
          rx.close()
          await ctx.close()
        }
      })()`, true)
      if (!(audioResult.size > 0 && audioResult.peak > 0.001 && audioResult.packets > 0)) throw Error('silent loopback: '+JSON.stringify(audioResult))
      console.log('PASS WebRTC decoded peak', audioResult.peak, 'packets', audioResult.packets)
      // Dot uses a stable resource ID in its public deep link, not only a
      // path. Exercise same-document navigation then a real WebContents close
      // and load of the loopback route. Never inspect an official account.
      const deepLink = base + '/dots?id=12345678-1234-1234-1234-123456789abc&message_id=Sentinel_abcdef0123456789abcdef0123456789'
      await wc.executeJavaScript('history.replaceState(null,"",' + JSON.stringify(deepLink + '&state=temporary#discard') + '); true')
      await check(() => root.resumeURL === deepLink, 'deep link was not remembered without transient query')
      const returnedConversation = () => check(() => root?.webContents !== wc && root?.painted &&
        root.webContents.getURL() === deepLink && !micAllowed, 'same conversation did not return without a grant')
      // A normal process exit alone does not prove these UI checks ran.
      // Send the terminal receipt only after the final assertion succeeds.
      const completeReturn = async mode => {
        const runtime = process.versions.electron
        if (!runtime || !base.startsWith('http://localhost:')) throw Error('not isolated Electron runtime')
        const response = await fetch(base + '/qa-return-complete/' + mode + '/' + runtime)
        if (!response.ok || await response.text() !== 'ok') throw Error('missing terminal Electron receipt')
        console.log('PASS Electron terminal scenario', mode, runtime)
        finish()
      }
      const closed = require('node:events').once(wc,'destroyed')
      if (process.env.DOT_TEST_LOCK === '1') {
        powerMonitor.emit('lock-screen')
        await closed
        if (micAllowed || root || controls) throw Error('capture retained on lock')
        powerMonitor.emit('suspend')
        powerMonitor.emit('resume')
        if (root) throw Error('recreated microphone page before unlock')
        powerMonitor.emit('unlock-screen')
        if (!root || root.webContents === wc || micAllowed) throw Error('grant reused on unlock')
        await returnedConversation()
        console.log('PASS simulated lock drops microphone grant; unlock recreates the same deep-linked document')
        return completeReturn('lock')
      }
      if (device) {
        notify(downloadInterrupted)
        await check(async () => await localAction() === '撤销并重载' &&
          await shownNotice() === downloadInterrupted, 'missing revoke during download notice')
        await ui("document.getElementById('return').click()")
      } else await hideBoard('authorized capture collapse')
      await closed
      if (micAllowed || (device ? !root || !panel.isVisible() : root || panel.isVisible()))
        throw Error('incorrect stop or collapse')
      console.log('PASS capture terminated by', device ? 'stop and reload' : 'board collapse')
      if (!device) await showBoard({x:pos.x+24,y:pos.y+24,width:240,height:144}, 'deep link return')
      await returnedConversation()
      console.log('PASS same synthetic Dot deep link restored without transient query or capture grant')
      console.log('PASS fake audio, media recorder bytes',audioResult.size,'camera rejected, consent and capture shutdown')
      await completeReturn(device ? 'revoke' : 'collapse')
    }
    qa().catch(e => {
      console.error(e.stack || e.message)
      try { snapshot('failure') } catch {}
      console.error('isolated board transitions', JSON.stringify(transitions))
      app.exit(2)
    })
    """
    marker = '  initializeContent()'
    assert marker in text
    marker_row = '// TEST_QUESTION_ROW'
    assert test.count(marker_row) == 1
    test = test.replace(marker_row, Path(__file__).with_name('fixture-row.cjs').read_text())
    text = text.replace(marker, marker+test)
    # Keep the QA name and paths independent of either shipping profile.
    start = text.index("app.setName('Nearpane Dot')")
    end = text.index("// DotChromiumPanel understands", start)
    text = text[:start] + """
app.setName('Nearpane Dot Offline QA')
const scratch = process.env.DOT_TEST_SCRATCH
const real = require('node:fs').realpathSync
if (!scratch || !path.isAbsolute(scratch) ||
    path.dirname(real(scratch)) !== real(require('node:os').tmpdir()) ||
    !path.basename(real(scratch)).startsWith('nearpane-dot-qa-')) {
  throw Error('Missing isolated QA folder')
}
app.setPath('userData', scratch)
app.setPath('sessionData', scratch)
""" + text[end:]
    file.write_text(text)

def check_lifecycle(exe):
    import select
    import signal
    runtime = plistlib.loads((exe.parents[1] / 'Info.plist').read_bytes())['CFBundleVersion']
    ready = ('ready ' + runtime).encode()
    for action in ('quit', 'eof', 'stall'):
        env = dict(os.environ, DOT_FIXTURE='lifecycle', DOT_STALL='1' if action == 'stall' else '0')
        with subprocess.Popen([exe, '--nearpane-board', '1'], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, env=env) as child:
            try:
                if not select.select([child.stdout], [], [], 8)[0] or child.stdout.readline().strip() != ready:
                    raise RuntimeError('Board did not reach lifecycle test in the packaged Electron runtime')
                start = time.monotonic()
                if action == 'quit':
                    child.stdin.write(b'quit\n')
                    child.stdin.flush()
                else:
                    child.stdin.close()
                elapsed_limit = 16 if action == 'stall' else 5
                status = child.wait(timeout=elapsed_limit)
                elapsed = time.monotonic() - start
                if action == 'stall':
                    if status != -signal.SIGKILL or elapsed < 11:
                        raise RuntimeError(('cleanup grace', status, elapsed))
                elif status != 0:
                    raise RuntimeError(('unclean board exit', status))
                print('PASS board', action, round(elapsed, 2), 's', 'Electron', runtime, flush=True)
            finally:
                if child.poll() is None: child.kill()


def verify_return_receipt(receipts, mode, runtime):
    # An early, graceful Electron exit is not a completed scenario. Bind
    # the one terminal report sent after its UI assertions to the fixture
    # binary version and the requested terminal route.
    if receipts != [(mode, runtime)]:
        raise RuntimeError(('missing or mismatched terminal Electron receipt', receipts, mode, runtime))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--lifecycle', action='store_true', help='Only check pipe closure, quit and a blocked main thread')
    parser.add_argument('--device', action='store_true', help='Also require a Chromium fake-device capture event')
    parser.add_argument('--platform', action='store_true', help='Check macOS WebAuthn capability and expected localhost denial only')
    args = parser.parse_args()
    tag = 'fixture' + uuid.uuid4().hex
    outcome = threading.Event()
    status_ready = threading.Event()
    restored = threading.Event()
    popup_attachment = threading.Event()
    results = []
    question_active = False
    login_attempts = []
    question_receipts = []
    submissions = []
    return_receipts = []
    cold_receipts = []
    cold_ready = threading.Event()
    class Page(BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_POST(self):
            if not question_active or self.path != '/qa-word':
                return self.send_error(404)
            submissions.append(True)
            word = b'trade-off'
            if self.headers.get('Content-Length') != str(len(word)) or self.rfile.read(len(word)) != word:
                return self.send_error(400)
            self.send_response(200)
            self.send_header('Content-Type', 'text/plain; charset=utf-8')
            self.end_headers()
            self.wfile.write('取舍。想得到一种好处，往往得放弃另一种好处。比如字越大，一屏能放的字越少。'.encode())

        def do_GET(self):
            if self.path == '/capability':
                body = '<title>Local availability check</title>'
            elif question_active and self.path.startswith('/auth/login_with?'):
                route = self.path.split('?')[1]
                if route not in ('direct', 'verify', 'retry'):
                    return self.send_error(404)
                body = f"""<a href="/oauth/authorize?{route}">Continue</a>
                    <script>onload=()=>setTimeout(()=>document.querySelector('a').click(),80)</script>"""
            elif question_active and self.path == '/oauth/authorize?verify':
                login_attempts.append('verify')
                body = "<p>Verification</p><script>onload=()=>setTimeout(()=>location.href='/verified',80)</script>"
            elif question_active and self.path in ('/oauth/authorize?direct', '/verified', '/oauth/authorize?retry'):
                login_attempts.append(self.path)
                blocked = f'https://127.0.0.1:{self.server.server_port}/secret?state=private'
                self.send_response(302)
                self.send_header('Location', '/auth/choice' if self.path.endswith('?retry') else blocked)
                self.send_header('Cache-Control', 'no-store')
                self.end_headers()
                return
            elif question_active and self.path == '/dots':
                body = '<p>Ready</p>'
            elif question_active and self.path.startswith('/qa-question/'):
                question_receipts.append(self.path.split('/')[-1])
                body = 'ok'
            elif self.path == '/dots':
                # Returning to home inside one running helper retains the
                # temporary test marker. A process restart must drop it.
                temporary = tag+'session=temp' in self.headers.get('Cookie','').split('; ')
                assert temporary == (return_test and bool(results))
                results.append(tag+'=test' in self.headers.get('Cookie','').split('; '))
                body = """<script>
                if (!localStorage.getItem('MARKER')) {
                    localStorage.setItem('MARKER','test')
                    window.onmessage = e => {
                        if (e.origin === location.origin && e.data === 'ok') fetch('/opener')
                    }
                    LAUNCH
                } else {
                    localStorage.removeItem('MARKER')
                    fetch('/stored').then(() => { window.qaStored = true })
                }
                </script>""".replace('MARKER',tag).replace('LAUNCH',
                    "const w=window.open('about:blank');setTimeout(()=>w.location.replace('/jump'), 140)" if return_test else "window.open('/jump')")
            elif self.path == '/dots?id=12345678-1234-1234-1234-123456789abc&message_id=Sentinel_abcdef0123456789abcdef0123456789':
                # Known public deep-link shape with wholly synthetic identifiers.
                body = '<title>Local conversation returned</title><main>Fixture conversation</main>'
            elif self.path == '/auth/choice':
                body = """<script>document.addEventListener('DOMContentLoaded',()=>window.firstWidth=document.images[0].naturalWidth)</script>
                    <img src="/icon.svg"><img src="/absent.svg">
                    <button onclick="window.waiting=true;this.disabled=true">Continue</button>"""
            elif self.path == '/auth/delayed':
                body = '<button>Choice</button><img src="/late.svg">'
            elif self.path in ('/icon.svg', '/late.svg'):
                time.sleep(0.085 if self.path == '/icon.svg' else 1.1)
                body = '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="#12dd28"/></svg>'
            elif self.path == '/restore':
                restored.set()
                body = 'ok'
            elif self.path == '/finish-popup-attachment':
                print('loopback popup attachment released by provider', flush=True)
                popup_attachment.set()
                body = 'ok'
            elif self.path == '/attachment-with-popup':
                data = ('Nearpane popup test ' * 4096 + '你好').encode()
                print('loopback popup attachment requested', flush=True)
                self.send_response(200)
                self.send_header('Cache-Control', 'no-store')
                self.send_header('Content-Type', 'application/octet-stream')
                self.send_header('Content-Disposition', 'attachment; filename="fixture-popup.txt"')
                self.send_header('X-Content-Type-Options', 'nosniff')
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                # Let Chromium classify and admit an actual download before
                # waiting for the independent provider to release its tail.
                prefix = 65536
                self.wfile.write(data[:prefix])
                self.wfile.flush()
                print('loopback popup attachment prefix sent', flush=True)
                if popup_attachment.wait(timeout=12):
                    self.wfile.write(data[prefix:])
                    print('loopback popup attachment tail sent', flush=True)
                self.close_connection = True
                return
            elif self.path == '/attachment':
                complete = restored.is_set()
                data = 'Nearpane 你好'.encode() if complete else b'partial'
                self.send_response(200)
                self.send_header('Cache-Control', 'no-store')
                self.send_header('Content-Type', 'application/octet-stream')
                self.send_header('Content-Disposition', 'attachment; filename="fixture-save.txt"')
                self.send_header('Content-Length', str(len(data)) if complete else '4096')
                self.end_headers()
                self.wfile.write(data)
                self.close_connection = True
                return
            elif self.path in ('/dots/abort', '/dots/abort?next'):
                # Keep the active document until the test calls stop().
                time.sleep(8)
                self.close_connection = True
                return
            elif self.path == '/dots/slow':
                time.sleep(5)
                body = '<p>Ready</p>'
            elif self.path == '/jump':
                self.send_response(302)
                self.send_header('Location', '/auth/popup')
                self.end_headers()
                return
            elif self.path == '/auth/popup' and return_test:
                body = '<title>Offline sign-in</title><p>Waiting for cancel</p>'
            elif self.path == '/auth/popup':
                body = """<script>if (window.opener) {
                    window.opener.postMessage('ok',location.origin); window.close()
                }</script>"""
            elif self.path == '/qa-controls-ready':
                status_ready.set()
                body = 'ok'
            elif self.path.startswith('/qa-startup-cold/'):
                fields = self.path.split('/')
                if not return_test or results or len(fields) != 3 or cold_receipts:
                    self.send_error(400)
                    return
                cold_receipts.append(fields[2])
                cold_ready.set()
                body = 'ok'
            elif self.path.startswith('/qa-return-complete/'):
                fields = self.path.split('/')
                if not return_test or len(fields) != 4 or fields[2] not in ('collapse', 'revoke', 'lock'):
                    self.send_error(400)
                    return
                return_receipts.append((fields[2], fields[3]))
                body = 'ok'
            elif self.path in ['/opener','/stored']:
                results.append(self.path)
                outcome.set()
                body = 'ok'
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header('Content-Type','image/svg+xml' if self.path.endswith('.svg') else 'text/html')
            self.send_header('Cache-Control','no-store')
            self.send_header('Permissions-Policy','camera=(), publickey-credentials-get=(self)')
            if self.path == '/dots' and not question_active:
                self.send_header('Set-Cookie', f'{tag}session=temp; Path=/; HttpOnly; SameSite=Lax')
                age = 0 if results[-1] else 180
                self.send_header('Set-Cookie', f'{tag}=test; Max-Age={age}; Path=/; HttpOnly; SameSite=Lax')
            self.end_headers()
            self.wfile.write(body.encode())
    server = ThreadingHTTPServer(('127.0.0.1',0),Page)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    exe = Path(__file__).resolve().parents[2] / '.build/dot/qa/Nearpane Dot QA.app/Contents/MacOS/Electron'
    scratch = tempfile.TemporaryDirectory(prefix='nearpane-dot-qa-')
    os.environ['DOT_TEST_SCRATCH'] = scratch.name
    return_test = False
    if args.lifecycle:
        try:
            check_lifecycle(exe)
        finally:
            server.shutdown()
        raise SystemExit(0)
    if args.platform:
        try:
            proc = subprocess.run([exe, str(server.server_port)], check=True, timeout=12,
                                  stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True,
                                  env=dict(os.environ, DOT_FIXTURE='platform'))
            print(proc.stdout, end='')
            if 'PASS capability alone does not authorize localhost' not in proc.stdout.splitlines():
                raise SystemExit('Missing platform result. Rebuild with --fixture.')
        finally:
            server.shutdown()
        raise SystemExit(0)
    # A separate temporary profile ensures the additional document cannot
    # seed the existing cookie, cold launch or persistent storage checks.
    runtime = plistlib.loads((exe.parents[1] / 'Info.plist').read_bytes())['CFBundleVersion']
    question_active = True
    with tempfile.TemporaryDirectory(prefix='nearpane-dot-qa-') as data:
        env = dict(os.environ, DOT_FIXTURE='question', DOT_TEST_SCRATCH=data)
        with subprocess.Popen([exe, '--nearpane-board', '--disable-audio-output', str(server.server_port)],
                              stdin=subprocess.PIPE, env=env) as child:
            try:
                if child.wait(timeout=20):
                    raise RuntimeError('isolated question board failed')
            finally:
                if child.poll() is None: child.kill()
    question_active = False
    if login_attempts != ['/oauth/authorize?direct', 'verify', '/verified', '/oauth/authorize?retry']:
        raise RuntimeError(('unexpected login navigation or replay', login_attempts))
    if len(submissions) != 1:
        raise RuntimeError(('expected exactly one word submission', len(submissions)))
    if question_receipts != [runtime]:
        raise RuntimeError(('missing or mismatched question receipt', question_receipts, runtime))
    print('PASS isolated question board', runtime, flush=True)
    for attempt in range(2):
        outcome.clear()
        status_ready.clear()
        env = dict(os.environ, DOT_FIXTURE='draft' if attempt else 'persistence')
        with subprocess.Popen([exe, str(server.server_port)], stdin=subprocess.PIPE, env=env) as child:
            try:
                # A warm website may finish before the independent strip.
                # Do not send quit until both report in the same 10 s budget.
                deadline = time.monotonic() + 10
                if not outcome.wait(10) or not status_ready.wait(max(0, deadline - time.monotonic())):
                    raise RuntimeError((child.poll(), results, status_ready.is_set()))
                if not attempt:
                    # A second host must not open the same profile while the
                    # first instance owns it. Swift can retry only this exit.
                    denied = subprocess.run([exe, str(server.server_port)], stdin=subprocess.DEVNULL, timeout=5)
                    assert denied.returncode == 73, denied.returncode
                    print('PASS busy helper signals the native host')
                child.stdin.write(b'quit\n')
                child.stdin.flush()
                assert child.wait(timeout=8) == 0
            finally:
                if child.poll() is None: child.kill()
    assert results == [False,'/opener',True,'/stored'], results
    tag = "fixture"+uuid.uuid4().hex
    results.clear()
    return_test = True
    try:
        with subprocess.Popen([exe, '--nearpane-board', '--use-fake-device-for-media-stream',
                               '--disable-audio-output', str(server.server_port)], stdin=subprocess.PIPE,
                              env=dict(os.environ, DOT_FIXTURE='return', DOT_DEVICE_TEST='1' if args.device else '0')) as proc:
            try:
                proc.stdin.write(b'hide\n')
                proc.stdin.flush()
                if not cold_ready.wait(10) or results:
                    raise RuntimeError(('cold collapsed host reached website', proc.poll(), results))
                proc.stdin.write(b'board 0 0 420 700\n')
                proc.stdin.flush()
                assert proc.wait(timeout=38) == 0
            finally:
                if proc.poll() is None: proc.kill()
        mode = 'lock' if os.environ.get('DOT_TEST_LOCK') == '1' else 'revoke' if args.device else 'collapse'
        if cold_receipts != [runtime]:
            raise RuntimeError(('missing or mismatched cold host receipt', cold_receipts, runtime))
        verify_return_receipt(return_receipts, mode, runtime)
        print('PASS verified terminal Electron receipt', mode, runtime)
    finally:
        server.shutdown()
    print('PASS offline opener, persistent HttpOnly marker and localStorage across launches')
