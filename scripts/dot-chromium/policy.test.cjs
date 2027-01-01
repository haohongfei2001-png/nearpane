'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { trusted } = require('./policy.cjs')

test('official dot and Apple navigation remain inside the panel', () => {
  for (const host of ['chatgpt.com','auth.openai.com','appleid.apple.com','account.apple.com']) {
    assert.equal(trusted('https://' + host + '/'), true)
  }
})
test('reject external programs, plain HTTP, userinfo and unrelated hosts', () => {
  for (const url of ['file:///tmp', 'javascript:void(0)', 'mailto:example@example.org',
    'custom://chatgpt.com', 'http://chatgpt.com', 'https://chatgpt.com:8888',
    'https://chatgpt.com.example.org','https://appleid.apple.com@other.example',
    'https://example.org@chatgpt.com', 'about:blank', '']) assert.equal(trusted(url), false)
})

const { loginInfo, loginBounds, conversationReturnURL } = require('./policy.cjs')
test('conversation return keeps only official dot routes and stable public deep-link IDs', () => {
  const home = 'https://chatgpt.com/dots'
  assert.equal(conversationReturnURL(home, home), home)
  assert.equal(conversationReturnURL(home + '/thread-123?state=temporary#other', home), home + '/thread-123')
  assert.equal(conversationReturnURL('http://localhost:80/auth/choice', 'http://localhost:80/'), undefined)
  const id = '12345678-1234-1234-1234-123456789abc~1234567890abcdef1234567890abcdef'
  const message = 'Sentinel_abcdef0123456789abcdef0123456789'
  const linked = new URL(home)
  linked.searchParams.set('id', id); linked.searchParams.set('message_id', message)
  const target = linked.href
  linked.searchParams.set('state', 'temporary')
  linked.searchParams.set('token', 'not-stored')
  linked.hash = '#temporary'
  assert.equal(conversationReturnURL(linked.href, home), target)
  assert.equal(conversationReturnURL(home + '?message_id=' + message, home), home)
  assert.equal(conversationReturnURL(home + '?id=not-a-stable-id', home), home)
  assert.equal(conversationReturnURL(home + '?id=' + id + '&id=' + id, home), home)
  const dotOnly = new URL(home); dotOnly.searchParams.set('id', id)
  assert.equal(conversationReturnURL(dotOnly.href + '&message_id=invalid', home), dotOnly.href)
  assert.equal(conversationReturnURL(dotOnly.href + '&message_id=' + message + '&message_id=' + message, home), dotOnly.href)
  for (const value of ['https://chatgpt.com/auth/login', 'https://auth.openai.com/dots',
    'https://chatgpt.com/dots-other', 'https://chatgpt.com:333/dots',
    'https://chatgpt.com.evil.invalid/dots', 'https://user@chatgpt.com/dots', 'about:blank'])
    assert.equal(conversationReturnURL(value, home), undefined)
})
test('only Apple warns about passkeys, normal dot has no host strip', () => {
  for (const host of ['appleid.apple.com', 'account.apple.com']) {
    const {hint} = loginInfo(new URL('https://' + host + '/'))
    assert.match(hint, /此窗口.*通行密钥/)
    assert.doesNotMatch(hint, /密码|重试/)
  }
  assert.equal(loginInfo(new URL('https://auth.openai.com/')).hint, '')
  assert.equal(loginInfo(new URL('https://chatgpt.com/dots')), null)
  assert.equal(loginInfo(new URL('https://chatgpt.com/authors')), null)
})
test('login expands inward on either edge, clamped on a narrow second display', () => {
  const left = {x: -1440, y: 20, width: 420, height: 700}
  const right = { ...left, x: -420 }
  const area = {x: -1440, y: 10, width: 1440, height: 890}
  assert.deepEqual(loginBounds(left, area), { ...left, width: 800 })
  assert.deepEqual(loginBounds(right, area), { ...right, x: -800, width: 800 })
  assert.deepEqual(loginBounds(right, { ...area, x: -600, width: 600 }), { ...right, x: -600, width: 600 })
})

const { limitPasskeys } = require('./policy.cjs')
test('deny unsupported requests without removing any existing policy or changing other fields', () => {
  const policy = Object.freeze(['camera=()', 'microphone=(), publickey-credentials-get=(self)'])
  const original = Object.freeze({ 'pErMiSsIoNs-PoLiCy': policy, 'Content-Type': ['text/html'] })
  const limited = limitPasskeys(original)
  const deny = 'publickey-credentials-get=(), publickey-credentials-create=()'
  assert.deepEqual(limited, { ...original, 'pErMiSsIoNs-PoLiCy': [...policy, deny] })
  assert.deepEqual(limitPasskeys({}), { 'Permissions-Policy': [deny] })
})

const { fitFrame, canDownload } = require('./policy.cjs')
test('constrain restored and manually resized windows after disconnect or menu bar change', () => {
  const area = { x: -600, y: -900, width: 600, height: 700 }
  assert.deepEqual(fitFrame({ x: 1400, y: 100, width: 800, height: 900 }, area), area)
  const small = { x: -500, y: -850, width: 380, height: 420 }
  assert.deepEqual(fitFrame(small, area), small)
  assert.deepEqual(fitFrame({ ...small, x: 50, y: 80 }, area), { ...small, x: -380, y: -620 })
})
test('accept only deliberate downloads from the conversation and trusted file redirects', () => {
  const origin = 'https://chatgpt.com'
  const url = origin + '/dots'
  const file = 'https://files.oaiusercontent.com/sample'
  const allowed = (chain, from = origin, gesture = true, page = url) => canDownload(page, from, gesture, chain)
  assert.ok(allowed([origin + '/file', file]))
  assert.ok(allowed(['blob:' + origin + '/sample']))
  assert.ok(!allowed([file], origin, false))
  assert.ok(!allowed([file], origin, true, origin + '/auth/login'))
  for (const from of ['null', '', 'https://appleid.apple.com', 'https://auth.openai.com', 'https://other.invalid'])
    assert.ok(!allowed([file], from))
  for (const target of ['file:///tmp/demo', 'http://files.oaiusercontent.com/', 'data:text/plain,demo',
    'blob:https://other.invalid/1', 'https://files.oaiusercontent.com.invalid/', 'https://user@chatgpt.com/'])
    assert.ok(!allowed([target]))
  assert.ok(!allowed([origin, 'https://other.invalid/', file]))
  assert.ok(!allowed([]))
})

const { voiceAllowed } = require('./policy.cjs')
test('microphone is limited to a top-level official conversation, never a sign-in or camera', () => {
  const page = 'https://chatgpt.com/dots'
  const input = { isMainFrame: true, requestingUrl: page, securityOrigin: 'https://chatgpt.com', mediaTypes: ['audio'] }
  assert.ok(voiceAllowed(page, 'media', input))
  for (const type of ['video', 'unknown', undefined])
    assert.ok(!voiceAllowed(page, 'media', { ...input, mediaType: type }, input.securityOrigin))
  assert.ok(voiceAllowed(page, 'media', { ...input, mediaType: 'audio' }, input.securityOrigin))
  for (const patch of [{ isMainFrame: false }, { mediaTypes: [] }, { mediaTypes: ['audio','video'] },
    { mediaTypes: ['video'] }, { requestingUrl: '' }, { requestingUrl: 'https://chatgpt.com/auth/login' },
    { securityOrigin: 'https://other.invalid' }, { embeddingOrigin: 'https://other.invalid' }])
    assert.ok(!voiceAllowed(page, 'media', { ...input, ...patch }))
  for (const url of ['https://auth.openai.com', 'https://appleid.apple.com', 'http://chatgpt.com',
    'https://chatgpt.com/auth/login', 'https://chatgpt.com.evil.invalid'])
    assert.ok(!voiceAllowed(url, 'media', { ...input, requestingUrl: url, securityOrigin: url }))
  for (const permission of ['display-capture', 'clipboard-read', 'camera', 'fullscreen'])
    assert.ok(!voiceAllowed(page, permission, input))
})

test('compact rules only reflow official conversation pages at native scale', () => {
  const { boardStyle } = require('./policy.cjs')
  const home = new URL('https://chatgpt.com/dots')
  const style = boardStyle(new URL('/dots/thread', home), home)
  assert.match(style, /overflow: auto/)
  assert.ok(style.includes('main:has(> [role="log"]):has(> :is(form, footer)'))
  assert.match(style, /max-block-size: 100dvh/)
  assert.match(style, /flex-wrap: wrap/)
  const {styles} = require('./question-row.cjs')
  assert.ok(style.endsWith(styles))
  assert.doesNotMatch(style, /zoom|scale\(|visibility:\s*hidden/)
  assert.doesNotMatch(style.slice(0, -styles.length), /display:\s*none/)
  assert.ok(styles.trim().startsWith('body:has(main.thread-pane[data-np-dot] > .conversation-footer .composer-wrap)'))
  assert.ok(styles.includes('&:not([data-np-tools])'))
  for (const path of ['/auth', '/dots-other', 'https://example.org/dots']) {
    assert.equal(boardStyle(new URL(path, home), home), '')
  }
})

// Evaluate the exact isolated-world script with a minimal DOM/event fixture.
// It emits only the provider-layout boolean, never captures a conversation.
function onboardingFixture(previous, mode = 'banner') {
  const nodes = [], frames = []
  let scans = 0, observer
  const actions = 'button,a[role="button"]'
  const excluded = 'article,form,[role="log"],[contenteditable="true"]'
  const regions = '[role="dialog"],dialog,header,nav'
  function element(kind, parent, { marker = false, label = '', visible = true, excluded: skip = false } = {}) {
    const el = { nodeType: 1, kind, parentElement: parent, marker, label, visible, skip,
      contains(other) { for (let n = other; n; n = n.parentElement) if (n === this) return true; return false },
      matches(selector) {
        if (selector === actions) return kind === 'button'
        if (selector === excluded) return skip
        if (selector === regions) return kind === 'header'
        return this.marker
      },
      closest(selector) { for (let n = this; n; n = n.parentElement) if (n.matches(selector)) return n; return null },
      querySelectorAll(selector) { return nodes.filter(n => n !== this && this.contains(n) && n.matches(selector)) },
      querySelector(selector) { return this.querySelectorAll(selector)[0] || null },
      getClientRects() {
        for (let n = this; n; n = n.parentElement) if (!n.visible) return []
        return [1]
      },
      getBoundingClientRect() { return { y: kind === 'button' && parent?.kind === 'header' ? 12 : 180 } },
      getAttribute(name) { return name === 'aria-label' ? this.label : '' },
      get innerText() { if (this.closest(excluded)) throw Error('read message or prompt content'); return this.label }
    }
    nodes.push(el)
    return el
  }
  const doc = element('document')
  const header = element('header', doc)
  const banner = element('section', header, { marker: mode === 'banner', visible: previous })
  const button = element('button', header, { label: mode === 'button' && previous ? 'Log in' : 'Other', visible: true })
  const log = element('article', doc, { excluded: true })
  const text = { nodeType: 3, parentElement: log }
  const unrelated = element('button', log, { label: 'Log in' })
  const document = { documentElement: doc, querySelectorAll(selector) { scans++; return doc.querySelectorAll(selector) } }
  const context = require('node:vm').createContext({ document,
    getComputedStyle: () => ({ visibility: 'visible' }),
    MutationObserver: class {
      constructor(callback) { this.callback = callback; observer = this }
      observe(_, options) { this.options = options }
      disconnect() { this.disconnected = true }
    }, requestAnimationFrame: fn => frames.push(fn)
  })
  const { onboardingObservation } = require('./policy.cjs')
  const result = require('node:vm').runInContext(onboardingObservation(previous), context)
  function emit(record) {
    if (observer.disconnected) return
    const options = observer.options
    if (record.type === 'attributes' && !options.attributeFilter.includes(record.attributeName)) return
    if (record.type === 'characterData' && !options.characterData) return
    observer.callback([record])
  }
  return { banner, header, button, unrelated, log, text, result, emit,
    scanCount: () => scans, flush() { while (frames.length) frames.shift()() },
    disconnected: () => !!observer.disconnected }
}
test('a hidden provider ancestor restores the board and a newly visible banner can expand it', async () => {
  for (const previous of [true, false]) {
    const f = onboardingFixture(previous)
    f.banner.visible = true
    f.header.visible = !previous
    f.emit({ type: 'attributes', target: f.header, attributeName: 'class' })
    f.flush()
    assert.equal(f.disconnected(), true)
    assert.equal(await f.result, !previous)
  }
})
test('label and marker mutations update provider visibility without scanning incoming conversation text', async () => {
  const f = onboardingFixture(false, 'button')
  const baseline = f.scanCount()
  for (let i = 0; i < 50; i++) {
    f.emit({type: 'characterData', target: f.text})
    f.emit({type: 'attributes', target: f.unrelated, attributeName: 'class'})
  }
  f.flush()
  assert.equal(f.scanCount(), baseline)
  f.button.label = 'Sign in'
  f.emit({type:'characterData', target:{nodeType:3,parentElement:f.button}})
  f.flush()
  assert.equal(f.disconnected(), true)
  assert.equal(await f.result, true)
  const g = onboardingFixture(true)
  g.banner.marker = false // leave the DOM element in place
  g.emit({type:'attributes', target:g.banner, attributeName:'data-testid'})
  g.flush()
  assert.equal(g.disconnected(), true)
  assert.equal(await g.result, false)
})

// Exercise the host shell without creating a renderer.
function shellFixture(flushStore, voice = false, board = false, name = 'nearpane-dot', loadStatus = async () => {}, flags = []) {
  const paths = {}
  const worker = new (require('node:events').EventEmitter)()
  const vm = require('node:vm')
  const script = require('node:fs').readFileSync(require.resolve('./main.cjs'), 'utf8')
  const calls = [], timers = new Map()
  const dialog = { showMessageBox: () => Promise.resolve({response: 1}) }
  const Menu = { buildFromTemplate: items => items }
  const powerMonitor = new (require('node:events').EventEmitter)()
  const app = {
    enableSandbox() {}, setName(value) { this.name = value }, getName() { return this.name },
    getPath(key) { assert.equal(key, 'appData'); return '/test' },
    setPath(key, value) { paths[key] = value }, requestSingleInstanceLock: () => true,
    commandLine: { getSwitchValue: () => '', appendSwitch() {} },
    on() {}, whenReady: () => new Promise(() => {}), quit: () => calls.push('quit')
  }
  class LocalControls {
    constructor({webPreferences}) {
      const wc = new (require('node:events').EventEmitter)()
      this.webContents = Object.assign(wc, {
        throttled: webPreferences.backgroundThrottling !== false,
        setBackgroundThrottling(value) { this.throttled = value },
        loadURL: loadStatus, setWindowOpenHandler() {}, send() {},
        setAudioMuted() {}, get session() { return context.sessionStub },
        isDestroyed: () => false, close: () => calls.push('controls closed')
      })
    }
    setVisible(value) { this.visible = value }
    setBorderRadius() {}
    setBackgroundColor() {}
    setBounds() {}
  }
  const context = vm.createContext({
    __dirname, URL, nativeTheme: { shouldUseDarkColors: false }, process: { argv: board ? ['--nearpane-board', ...flags] : flags }, setImmediate,
    require: id => id === 'electron' ? { app, dialog, Menu, powerMonitor, nativeTheme: context.nativeTheme, WebContentsView: LocalControls,
        screen: { getDisplayMatching: () => ({ workArea: { x: 0, y: 0, width: 1280, height: 800 } }) } } :
      id === './package.json' ? { name } :
      id === 'node:worker_threads' ? { Worker: class { constructor() { return worker } } } :
      id === 'node:fs' ? { readFileSync: require(id).readFileSync, mkdirSync() {} } : require(id),
    setTimeout(fn, ms) { timers.set(fn, ms); return fn },
    clearTimeout(fn) { timers.delete(fn) },
    sessionStub: {
      isPersistent: () => true, flushStorageData: () => calls.push('storage'),
      cookies: { flushStore() { calls.push('cookies'); return flushStore() } }
    },
    panelStub: { isDestroyed: () => false, destroy: () => calls.push('destroy'),
      hide() {}, setHasShadow(value) { this.shadow = value }, contentView: { setBackgroundColor(value) { this.color = value }, removeChildView() {} } },
    pageStub: { clearDelay() {}, webContents: {
      isAudioMuted: () => false, setAudioMuted() {},
      isDestroyed: () => calls.includes('closed'), close: () => calls.push('closed')
    } }, voice
  })
  vm.runInContext(script + '\nstore=sessionStub; root=pageStub; panel=panelStub; micAllowed=voice;', context)
  return { app, paths, worker, calls, timers, context, powerMonitor, dialog, finish: () => vm.runInContext('finish(); finish(); void 0', context) }
}
test('active login panes get native editing without relaxing voice eligibility or stale menu delivery', async () => {
  const {context} = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  const field = { isConnected:true, matches: () => true, contains: node => node === field }
  const events = new EventTarget()
  events.location = new URL('https://auth.openai.com/login')
  const isolated = require('node:vm').createContext({
    window:events, AbortController, URL,
    document:{activeElement:field, hasFocus:()=>true, elementFromPoint:()=>field}
  })
  context.evaluate = async (world, [{code}]) => {
    assert.equal(world, 1001)
    return require('node:vm').runInContext(code, isolated)
  }
  run(`let pasted = 0, visible = true, rootURL = 'https://auth.openai.com/login'
    panel.isVisible = () => visible
    root.painted = true
    root.login = {}
    const frame = {}
    Object.assign(root.webContents, {mainFrame:frame, focusedFrame:frame, executeJavaScriptInIsolatedWorld:evaluate,
      getURL: () => rootURL, paste: () => pasted++})
    const params = {x:12, y:14, isEditable:true, editFlags:{canPaste:true}, frameURL:rootURL}
    let rootMenu = editMenu(root.webContents, params)
  `)
  assert.equal(run("!!rootMenu?.some(i => i.id === 'paste' && i.enabled)"), true)
  assert.equal(!!run("isActiveChat(root.webContents)"), false)
  await run("rootMenu.find(i=>i.id==='paste').click()")
  assert.equal(run('pasted'), 1)
  await run("concealed(true); rootMenu.find(i=>i.id==='paste').click()") // hide even if reopened immediately
  assert.equal(run('pasted'), 1)
  await run(`rootMenu = editMenu(root.webContents, params)
    const popupFrame = {}
    popup = {painted:true, login:{}, webContents:{
      isDestroyed:()=>false, mainFrame:popupFrame, focusedFrame:popupFrame, executeJavaScriptInIsolatedWorld:evaluate,
      getURL:()=> 'https://appleid.apple.com/sign-in', paste:()=>pasted++
    }}
    const popupParams = {...params, frameURL:popup.webContents.getURL()}
    const popupMenu = editMenu(popup.webContents,popupParams)
    rootMenu.find(i=>i.id==='paste').click()
  `)
  assert.equal(run('pasted'), 1)
  assert.equal(run("!!popupMenu?.some(i=>i.id==='paste' && i.enabled)"), true)
  await run("popupMenu.find(i=>i.id==='paste').click()")
  assert.equal(run('pasted'), 2)
  await run("editRevision++; popupMenu.find(i=>i.id==='paste').click()")
  assert.equal(run('pasted'), 2)
  assert.equal(run("editMenu(popup.webContents,{...popupParams,frameURL:'https://example.invalid/login'})"), undefined)
  run("popup.webContents.focusedFrame = {}")
  assert.equal(run("editMenu(popup.webContents,popupParams)"), undefined)
  run("popup = undefined; rootURL = 'https://chatgpt.com/dots'; root.login = null")
  assert.equal(!!run("isActiveChat(root.webContents)"), true)
  for (const change of ['switch', 'back', 'no-event']) {
    run("rootMenu = editMenu(root.webContents,{...params,frameURL:rootURL})")
    if (change === 'switch') isolated.document.activeElement = {}
    if (change === 'back') events.dispatchEvent(new Event('focusout'))
    await run("rootMenu.find(i=>i.id==='paste').click()")
    isolated.document.activeElement = field
    assert.equal(run('pasted'), change === 'no-event' ? 3 : 2, change)
    assert.equal(isolated.dotMenu, undefined, 'a finished menu must not consume a later paste')
  }
})

function signInFixture() {
  const { context, timers, dialog } = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`panel.isVisible = () => true
    panel.setTitle = () => {}
    panel.getBounds = () => ({x:0,y:0,width:420,height:700})
    panel.setBounds = () => {}
    panel.getContentSize = () => [800,700]
    panel.contentView.addChildView = () => {}
    createPage()`)
  const page = run('root'), wc = page.webContents, loads = []
  let url = ''
  wc.getURL = () => url
  wc.isLoading = wc.isLoadingMainFrame = () => false
  wc.loadURL = async value => loads.push(value)
  wc.focus = () => {}
  function commit(target) {
    url = target
    wc.emit('did-navigate', {}, url)
    wc.emit('dom-ready')
    wc.emit('did-finish-load')
  }
  function prevented(name, target, isMainFrame = true) {
    let blocked = false
    wc.emit(name, {url:target, isMainFrame, preventDefault() { blocked = true }})
    return blocked
  }
  commit('https://chatgpt.com/auth/login_with?state=private')
  return {run, wc, page, timers, loads, commit, prevented, dialog}
}

const authorize = 'https://auth.openai.com/oauth/authorize?state=private'
test('the automatic ChatGPT handoff remains one transition even if Continue fires again', () => {
  const {wc, page, timers, commit, prevented} = signInFixture()
  assert.equal(page.visible, false)
  const fallback = page.reveal
  assert.ok(timers.has(fallback))
  wc.emit('did-start-navigation', { isMainFrame:true })
  assert.equal(prevented('will-frame-navigate', authorize), false)
  assert.equal(timers.has(fallback), false)
  assert.equal(prevented('will-frame-navigate', authorize), true)
  wc.emit('did-stop-loading')
  const cancelled = page.reveal
  wc.emit('did-start-navigation', {isMainFrame:true})
  assert.equal(prevented('will-frame-navigate', authorize), false)
  assert.ok(!timers.has(cancelled) && !page.visible)
  assert.equal(prevented('will-redirect', 'https://appleid.apple.com/auth/authorize'), false)
  commit('https://appleid.apple.com/auth/authorize')
  assert.ok(page.visible && page.login && page.hint.includes('通行密钥'))
  assert.equal(prevented('will-frame-navigate', authorize), false)
  commit('https://chatgpt.com/dots')
  assert.ok(page.visible && !page.login && !page.paintingError)
})

test('leaving Apple sign-in deliberately returns to the clean Dot link without replaying the form', async () => {
  const target = 'https://chatgpt.com/dots?id=abcdef0123456789abcdef0123456789&message_id=Sentinel_abcdef0123456789abcdef0123456789'
  for (const verification of [false, true]) {
    const {run, page, commit, loads} = signInFixture()
    commit(target + '&state=temporary#private')
    commit('https://chatgpt.com/auth/login_with?state=private')
    if (verification) commit(authorize)
    commit('https://appleid.apple.com/auth/authorize?state=private')
    assert.ok(page.visible && page.login)
    assert.equal(run('JSON.parse(actionIdentity)[2]'), '返回 dot')
    assert.deepEqual(loads, [])
    await run('recoverPage()')
    assert.deepEqual(loads, [target])
  }
})

test('a sign-out, callback, unrelated page or new Dot ends the old sign-in return', async () => {
  const home = 'https://chatgpt.com/dots'
  const fresh = home + '?id=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
  for (const change of ['https://chatgpt.com/auth/logout', 'https://auth.openai.com/logout',
    'https://auth.openai.com/callback?code=private', 'https://account.apple.com/', 'https://chatgpt.com/', fresh]) {
    const {run, commit, loads} = signInFixture()
    commit(home + '?id=abcdef0123456789abcdef0123456789')
    commit('https://chatgpt.com/auth/login_with')
    commit(change)
    commit('https://appleid.apple.com/auth/authorize?state=private')
    await run('recoverPage()')
    assert.deepEqual(loads, [change === fresh ? fresh : home])
  }
})

test('a same-document login return respects cancellation, explicit approval and stale approvals', async () => {
  const {run, wc, page, dialog, commit, loads} = signInFixture()
  const target = 'https://chatgpt.com/dots/thread-123'
  commit(target)
  wc.emit('did-navigate-in-page', {}, 'https://chatgpt.com/auth/login_with', true)
  assert.ok(page.login && page.draftAtRisk)
  await run('recoverPage()')
  assert.deepEqual(loads, [])
  let answer
  dialog.showMessageBox = () => new Promise(resolve => { answer = resolve })
  const stale = run('recoverPage()')
  wc.emit('did-navigate-in-page', {}, 'https://chatgpt.com/auth/login_with?state=other', true)
  answer({response:0})
  await stale
  assert.deepEqual(loads, [])
  const approved = run('recoverPage()')
  answer({response:0})
  await approved
  assert.deepEqual(loads, [target])
})

test('manual sign-in stays reachable when no redirect starts, including after cancellation', () => {
  const {wc, page, prevented, commit} = signInFixture()
  page.reveal()
  assert.equal(page.visible, true)
  wc.emit('did-start-navigation', {isMainFrame:true})
  assert.equal(prevented('will-frame-navigate', authorize), false)
  assert.equal(page.visible, false)
  wc.emit('did-fail-load', {}, -3, '', '', true)
  wc.emit('did-stop-loading')
  assert.equal(page.visible, false)
  page.reveal()
  assert.ok(page.visible && !page.navigating)
  assert.equal(prevented('will-frame-navigate', authorize), false)
  commit('https://auth.openai.com/log-in')
  assert.ok(page.visible && page.login)
})

test('a rejected provider redirect retires the previous Dot even after a verification page', async () => {
  for (const verification of [false, true]) {
    const {wc, page, prevented, run, loads, commit} = signInFixture()
    const previous = verification ? 'https://chatgpt.com/dots?id=abcdef0123456789abcdef0123456789' :
      'https://chatgpt.com/dots/slow'
    commit(previous)
    commit('https://chatgpt.com/auth/login_with?state=private')
    if (verification) commit(authorize)
    assert.equal(page.resumeURL, previous)
    assert.equal(prevented('will-redirect', 'https://untrusted.example/secret?code=private'), true)
    wc.emit('did-fail-load', {}, -3, '', '', true)
    wc.emit('did-stop-loading')
    assert.ok(page.paintingError && !page.visible)
    assert.equal(page.resumeURL, undefined)
    assert.equal(run('JSON.parse(actionIdentity)[2]'), '重新打开')
    assert.deepEqual(loads, [])
    await run('recoverPage()')
    assert.deepEqual(loads, ['https://chatgpt.com/dots'])
  }
})

test('a denied login redirect offers a clean restart and never replays credentials', async () => {
  for (const name of ['will-frame-navigate','will-redirect']) {
    const {wc, page, prevented, run, loads} = signInFixture()
    assert.equal(prevented('will-frame-navigate', authorize), false)
    wc.emit('did-start-navigation', {isMainFrame:true})
    const target = 'https://untrusted.example/secret?code=private#fragment'
    assert.equal(prevented(name, target), true)
    wc.emit('did-fail-load', {}, -3, '', '', true)
    wc.emit('did-stop-loading')
    assert.equal(run('message'), '')
    assert.ok(page.paintingError && !page.visible)
    assert.match(page.hint, /untrusted\.example/)
    assert.doesNotMatch(page.hint, /private|secret|fragment/)
    assert.deepEqual(loads, [])
    await run('recoverPage()')
    assert.deepEqual(loads, ['https://chatgpt.com/dots'])
  }
})

test('a provider verification document cannot strand a blocked login on Continue', async () => {
  const {wc, page, prevented, run, loads, commit} = signInFixture()
  commit(authorize)
  assert.ok(page.visible && page.login)
  const bad = 'https://untrusted.example/sensitive?code=private'
  assert.equal(prevented('will-redirect', bad, false), false)
  assert.ok(page.visible && !page.paintingError)
  wc.emit('did-start-navigation', {isMainFrame:true})
  assert.equal(prevented('will-redirect', bad), true)
  wc.emit('did-stop-loading')
  assert.equal(run('message'), '')
  assert.ok(page.paintingError && !page.visible)
  assert.match(page.hint, /untrusted\.example/)
  assert.doesNotMatch(page.hint, /private|sensitive/)
  await run('recoverPage()')
  assert.deepEqual(loads, ['https://chatgpt.com/dots'])
})

test('stopped navigation retires only its slow notice without replacing the painted draft', () => {
  const { context, timers } = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`panel.isVisible = () => true
    panel.contentView.addChildView = () => {}
    render = () => {}
    createPage()
    root.painted = root.draftAtRisk = true`)
  const page = run('root')
  const wc = page.webContents
  let loading = false
  wc.isLoadingMainFrame = () => loading
  const start = () => wc.emit('did-start-navigation', { isMainFrame: true })
  const fail = code => wc.emit('did-fail-load', {}, code, '', '', true)
  for (const slow of [false, true]) {
    start()
    const timer = page.timer
    assert.equal(timers.get(timer), 4000)
    if (slow) timer()
    fail(-3)
    wc.emit('did-stop-loading')
    assert.equal(timers.has(timer), false)
    assert.equal(page.slow, '')
    assert.equal(page.navigating, false)
    assert.ok(page.painted && page.draftAtRisk)
  }
  start()
  fail(-3)
  loading = true
  start()
  wc.emit('did-stop-loading')
  assert.ok(timers.has(page.timer) && page.navigating)
  loading = false
  fail(-105)
  wc.emit('did-stop-loading')
  assert.ok(page.stalled && page.draftAtRisk && page.painted)
})

test('same-document entry and an unresolvable route protect the live document after a failed load', async () => {
  for (const route of ['/dots/thread-1?token=temporary', '/settings']) {
    const { context, dialog } = shellFixture(async () => {})
    const run = code => require('node:vm').runInContext(code, context)
    run(`panel.isVisible = () => true
      panel.contentView.addChildView = () => {}
      render = () => {}
      createPage()`)
    const page = run('root'), wc = page.webContents
    const visits = [], prompts = []
    let url = 'https://chatgpt.com/'
    wc.getURL = () => url
    wc.focus = () => {}
    wc.loadURL = async value => { visits.push(value) }
    wc.navigationHistory = {canGoBack: () => true, goBack: () => visits.push('back')}
    wc.emit('did-navigate', {}, url)
    wc.emit('dom-ready')
    const visit = path => wc.emit('did-navigate-in-page', {}, url = 'https://chatgpt.com' + path, true)
    visit(route)
    wc.emit('did-start-navigation', {isMainFrame:true})
    wc.emit('did-fail-load', {}, -105, '', '', true)
    dialog.showMessageBox = async (_, options) => { prompts.push(options); return {response:1} }
    for (const action of ['recoverPage()', 'recoverPage(true)', 'recoverPage(false, true)']) await run(action)
    assert.deepEqual(visits, [], route)
    assert.equal(prompts.length, 3)
    assert.ok(prompts.every(p => p.defaultId === 1 && p.cancelId === 1))
    assert.ok(page.painted && page.stalled && !page.paintingError)
    let confirm
    dialog.showMessageBox = () => new Promise(resolve => { confirm = resolve })
    const stale = run('recoverPage()')
    visit('/dots/other')
    visit(route)
    confirm({response:0})
    await stale
    assert.deepEqual(visits, [])
    wc.emit('unresponsive')
    const retry = run('recoverPage()')
    confirm({response:0})
    await retry
    assert.deepEqual(visits, [route === '/settings' ? 'https://chatgpt.com/dots' : 'https://chatgpt.com/dots/thread-1'])
  }
})

test('entering Dot in place shows a pending stop notice and rebases the revoke action on each chat', () => {
  const { context } = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`panel.isVisible = () => true
    panel.setTitle = () => {}
    panel.getContentSize = () => [240, 144]
    panel.contentView.addChildView = () => {}
    voiceRestartNotice = true
    createPage()`)
  const wc = run('root.webContents')
  let url = 'https://chatgpt.com/'
  wc.getURL = () => url
  wc.focus = () => {}
  wc.emit('did-navigate', {}, url)
  wc.emit('dom-ready')
  assert.equal(run('message'), '')
  const visit = id => wc.emit('did-navigate-in-page', {}, url = 'https://chatgpt.com/dots/' + id, true)
  visit('first')
  assert.match(run('message'), /已停止收音/)
  assert.equal(run('voiceRestartNotice'), false)
  const revision = run("message = ''; micAllowed = true; render(); actionRevision")
  assert.equal(run('render(); actionRevision'), revision)
  visit('second')
  assert.equal(run('message'), '')
  assert.ok(run('actionRevision') > revision)
})

test('a provisional failure keeps consent opaque and the live document can still dismiss it', async () => {
  const { context } = shellFixture(async () => {}, false, true)
  const run = code => require('node:vm').runInContext(code, context)
  run(`panel.isVisible = () => true
    panel.contentView.addChildView = () => {}
    render = () => syncBackdrop(root)
    createPage()`)
  const page = run('root'), wc = page.webContents
  let consent
  wc.getURL = () => 'https://chatgpt.com/dots'
  wc.focus = () => {}
  wc.insertCSS = async () => 'test'
  wc.removeInsertedCSS = async () => {}
  wc.executeJavaScriptInIsolatedWorld = (_, [script]) => script.code.startsWith('new Promise') ?
    new Promise(resolve => { consent = resolve }) : Promise.resolve(false)
  wc.emit('did-navigate', {}, wc.getURL())
  wc.emit('dom-ready')
  consent(true)
  await turn()
  assert.equal(run('panel.shadow'), true)
  wc.emit('did-start-navigation', {isMainFrame:true})
  wc.emit('did-fail-load', {}, -105, '', '', true)
  assert.equal(run('panel.shadow'), true)
  assert.ok(page.painted && page.onboarding)
  consent(false)
  await turn()
  assert.equal(run('panel.shadow'), false)
  assert.ok(page.painted && !page.onboarding)
})

test('same-page navigation retires downloads across Dot IDs but not message anchors', () => {
  const { context } = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`panel.isVisible = () => true
    panel.contentView.addChildView = () => {}
    render = () => {}
    createPage()
    root.painted = root.draftAtRisk = true`)
  const page = run('root')
  const wc = page.webContents
  const visit = id => wc.emit('did-navigate-in-page', {}, 'https://chatgpt.com/dots?id=' + id, true)
  const start = () => {
    const item = new (require('node:events').EventEmitter)()
    context.item = item
    run('watchDownload(item,root.webContents)')
    return item
  }
  const a = '12345678-1234-1234-1234-123456789abc'
  const b = '12345678-1234-1234-1234-123456789abd'
  visit(a)
  const old = start(), other = start()
  visit(b)
  old.emit('done', {}, 'interrupted')
  assert.equal(run('message'), '')
  visit(a)
  other.emit('done', {}, 'completed')
  assert.equal(run('message'), '')
  const fresh = start()
  visit(a + '&message_id=12345678-1234-1234-1234-123456789abe')
  fresh.emit('done', {}, 'completed')
  assert.equal(run('message'), '附件已保存')
})

function powerFixture(voice) {
  const fixture = shellFixture(async () => {}, voice, true)
  const run = js => require('node:vm').runInContext(js, fixture.context)
  run(`
    let visible = true, muted = false, reloads = 0, frames = [], destinations = []
    panel.isVisible = () => visible
    panel.hide = () => { visible = false }
    panel.setTitle = () => {}
    panel.getContentSize = () => [240,144]
    panel.contentView.addChildView = () => {}
    root.painted = true
    root.downloads = {}
    root.setBounds = () => {}
    root.setVisible = () => {}
    root.webContents.getZoomFactor = () => 1
    root.webContents.setZoomFactor = () => {}
    root.webContents.isAudioMuted = () => muted
    root.webContents.setAudioMuted = value => { muted = value }
    createPage = () => { reloads++; root = pageStub }
    loadHome = url => destinations.push(url)
    observePower()
  `)
  return { ...fixture, run, emit: event => fixture.powerMonitor.emit(event) }
}

test('sleep and lock must both clear before playback or conversation access resumes', () => {
  for (const order of [['lock-screen', 'suspend', 'unlock-screen', 'resume'],
                       ['suspend', 'lock-screen', 'resume', 'unlock-screen']]) {
    const { run, emit, calls } = powerFixture(false)
    emit(order[0]); emit(order[1])
    assert.equal(run('muted'), true)
    assert.equal(!!run('isActiveChat(pageStub.webContents)'), false)
    emit(order[2]); emit(order[2])
    run('panelShown()')
    assert.equal(run('muted'), true)
    emit(order[3])
    assert.equal(run('muted'), false)
    assert.equal(run('isActiveChat(pageStub.webContents)'), true)
    assert.equal(run('reloads'), 0)
    assert.ok(!calls.includes('closed'))
  }
})
test('a granted page is closed once, never recreated while locked or after hiding', () => {
  for (const hide of [true, false]) {
    const { run, emit, calls } = powerFixture(true)
    emit('lock-screen'); emit('suspend'); emit('resume')
    assert.equal(run('reloads'), 0)
    assert.equal(run('micAllowed'), false)
    run("command('board 10 10 180 320')")
    assert.equal(run('reloads'), 0)
    run('show = frame => frames.push(frame.width)')
    if (hide) run("command('hide')")
    emit('unlock-screen'); emit('unlock-screen')
    assert.equal(run('reloads'), hide ? 0 : 1)
    assert.equal(run('frames.join()'), hide ? '' : '180')
    assert.equal(calls.filter(x => x === 'closed').length, 1)
  }
})

test('one-key rail and larger host rectangles reach the board without accepting partial frames', () => {
  const { run } = powerFixture(false)
  run('show = frame => frames.push(frame.height)')
  for (const h of [0, 57, 58, 95, 114, 134, 153, 172, 230, 270, 8193])
    run("command('board 0 2 236 " + h + "')")
  assert.equal(run('frames.join()'), '58,95,114,134,153,172,230,270')
})

// Reproduce the hosted native Electron timeline: the actual host show has
// finished, a new grant is active, then the previous native hide arrives.
test('a late native hide on the visible reopened board cannot revoke the new grant or draft', () => {
  const {run,calls} = powerFixture(false)
  run(`panel.getBounds = () => ({x:0,y:0,width:240,height:144})
    panel.getContentSize = () => [240,144]
    panel.setBounds = () => {}
    panel.isMinimized = () => false
    panel.show = () => { visible = true }
    panel.focus = () => {}
    focusPage = () => {}; layout = () => {}; render = () => {}
    showDownloadResult = () => {}
    root.resumeURL = 'https://chatgpt.com/dots/thread-123'
    command('hide')
    command('board 0 0 240 144')
    micAllowed = true; asking = true
  `)
  assert.equal(run('visible && !controlsParked && !muted && micAllowed'), true)
  const epoch = run('voiceEpoch'), edit = run('editRevision')
  const initialCalls = calls.slice()
  run('nativeHidden()') // queued notification for the previous real hide
  assert.equal(run('root === pageStub && micAllowed && asking && !controlsParked && !muted'), true)
  assert.equal(run('voiceEpoch'), epoch)
  assert.equal(run('editRevision'), edit)
  assert.deepEqual(calls, initialCalls)
  assert.equal(calls.includes('closed'), false)
})

test('a visible hide notification rechecks native visibility once without touching a visible document', async () => {
  for (const settles of ['visible','hidden','second-hide']) {
    const {run,calls} = powerFixture(true)
    run("root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
    const epoch = run('voiceEpoch')
    run('nativeHidden(); nativeHidden()')
    assert.equal(run('visibilityCheckPending && root === pageStub && micAllowed && !muted'), true)
    assert.equal(run('voiceEpoch'), epoch)
    assert.deepEqual(calls, [])
    if (settles !== 'visible') run('visible = false')
    if (settles === 'second-hide') {
      run('nativeHidden()') // the genuine event arrives before the scheduled read
      assert.equal(run('root'), undefined)
      assert.equal(run('micAllowed'), false)
      assert.equal(calls.filter(x => x === 'storage').length, 1)
    }
    await turn()
    assert.equal(run('visibilityCheckPending'), false)
    if (settles === 'visible') {
      assert.equal(run('root === pageStub && micAllowed && !muted && !controlsParked'), true)
      assert.equal(run('voiceEpoch'), epoch)
      assert.deepEqual(calls, [])
    } else {
      assert.equal(run('root'), undefined)
      assert.equal(run('micAllowed'), false)
      assert.equal(run('muted && controlsParked'), true)
      assert.equal(run('returnConversation'), 'https://chatgpt.com/dots/thread-123')
      assert.equal(run('voiceEpoch'), epoch + 1)
      assert.equal(calls.filter(x => x === 'closed').length, 1)
      assert.equal(calls.filter(x => x === 'storage').length, 1)
      assert.equal(calls.filter(x => x === 'cookies').length, 1)
    }
  }
})

test('actual native invisibility closes granted content once and explicit hide always revokes before native observation', () => {
  for (const explicit of [false,true]) {
    const {run,calls} = powerFixture(true)
    run("root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
    const epoch = run('voiceEpoch')
    if (explicit) {
      // Model a native window whose visibility has not changed yet.
      run("panel.hide = () => {}; command('hide')")
      assert.equal(run('visible'), true)
    } else {
      run('visible = false; nativeHidden()')
    }
    assert.equal(run('root'), undefined)
    assert.equal(run('micAllowed'), false)
    assert.equal(run('muted'), true)
    assert.equal(run('controlsParked'), true)
    assert.ok(run('voiceEpoch') > epoch)
    assert.equal(run('returnConversation'), 'https://chatgpt.com/dots/thread-123')
    assert.equal(calls.filter(x => x === 'closed').length, 1)
    assert.equal(calls.filter(x => x === 'storage').length, 1)
    const after = run('voiceEpoch')
    run('visible = false; nativeHidden(); nativeHidden()')
    assert.equal(run('voiceEpoch'), after)
    assert.equal(calls.filter(x => x === 'closed').length, 1)
    assert.equal(calls.filter(x => x === 'storage').length, 1)
  }
})

test('an unconfirmed native show keeps playback muted and pending grant invalidation intact', () => {
  const {run} = powerFixture(false)
  run(`panel.getBounds = () => ({x:0,y:0,width:240,height:144})
    panel.getContentSize = () => [240,144]
    panel.setBounds = () => {}
    panel.isMinimized = () => false
    panel.show = () => {}
    panel.focus = () => {}
    focusPage = () => {}; layout = () => {}; render = () => {}
    showDownloadResult = () => {}
    command('hide')
    command('board 0 0 240 144')
  `)
  assert.equal(run('muted && controlsParked && !visible && !isActiveChat(pageStub.webContents)'), true)
  run('visible = true; panelShown()')
  assert.equal(run('!muted && !controlsParked && isActiveChat(pageStub.webContents)'), true)
})

test('closing an authorized document and unlocking returns to the conversation with no grant', () => {
  const { run, emit, calls } = powerFixture(true)
  const expected = 'https://chatgpt.com/dots?id=12345678-1234-1234-1234-123456789abc'
  run("root.resumeURL = conversationReturnURL('" + expected + "&state=temporary', home)")
  emit('lock-screen')
  assert.equal(run('root'), undefined)
  assert.equal(run('micAllowed'), false)
  emit('unlock-screen')
  assert.equal(run('destinations.join()'), expected)
  assert.equal(run('micAllowed'), false)
  assert.equal(calls.filter(x => x === 'closed').length, 1)
})

test('ordinary hidden conversation is retained; authorized collapse returns to its route once', () => {
  for (const granted of [true, false]) {
    const { run, calls } = powerFixture(granted)
    run("root.resumeURL = 'https://chatgpt.com/dots/thread-123'; command('hide')")
    run(`panel.getBounds = () => ({x:0,y:0,width:240,height:144})
      panel.getContentSize = () => [240,144]
      panel.isMinimized = () => false
      panel.show = () => { visible = true }
      panel.focus = () => {}
      focusPage = () => {}; panelShown = () => {}; layout = () => {}
      show(); show()`)
    assert.equal(run('micAllowed'), false)
    assert.equal(run('reloads'), granted ? 1 : 0)
    assert.equal(run('destinations.join()'), granted ? 'https://chatgpt.com/dots/thread-123' : '')
    assert.equal(calls.filter(x => x === 'closed').length, granted ? 1 : 0)
  }
})

test('explicit recovery returns to the same failed conversation, never retries an auth form', async () => {
  const { run } = powerFixture(false)
  run("root.paintingError = true; root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
  await run('recoverPage()')
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots/thread-123')
  run("root.resumeURL = undefined; destinations = []")
  await run('recoverPage()')
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots')
})

test('an explicit conversation destination survives a network failure before the first commit', async () => {
  const { context } = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`let attempts = []
    root.webContents.loadURL = url => { attempts.push(url); return Promise.reject(new Error('offline')) }
    panel.isVisible = () => true
    loadHome('https://chatgpt.com/dots/thread-456')`)
  assert.equal(run('root.resumeURL'), 'https://chatgpt.com/dots/thread-456')
  run('root.paintingError = true')
  await run('recoverPage()')
  assert.equal(run('attempts.join()'), 'https://chatgpt.com/dots/thread-456,https://chatgpt.com/dots/thread-456')
})

test('slow navigation cannot quietly replace a still-visible draft with the home page', async () => {
  const { run, dialog } = powerFixture(false)
  run("root.slow = '加载较慢，请稍候'; root.resumeURL = 'https://chatgpt.com/dots/thread-123'; render()")
  await run('recoverPage()') // close the warning
  assert.equal(run('destinations.length'), 0)
  assert.equal(run('JSON.parse(actionIdentity)[2]'), '重新载入')
  let resolve
  dialog.showMessageBox = () => new Promise(r => { resolve = r })
  const stale = run('recoverPage()')
  run("root.slow = ''; render()") // the page recovered while the sheet was open
  resolve({ response: 0 })
  await stale
  assert.equal(run('destinations.length'), 0)
  run("root.slow = '加载较慢，请稍候'; render()")
  const moved = run('recoverPage()')
  run("editRevision++; root.resumeURL = 'https://chatgpt.com/dots/thread-789'; render()")
  resolve({ response: 0 })
  await moved
  assert.equal(run('destinations.length'), 0)
  const retry = run('recoverPage()')
  resolve({ response: 0 })
  await retry
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots/thread-789')
})

test('a visible draft without a restorable URL still requires confirmation before going home', async () => {
  for (const reason of ['slow', 'stalled']) {
    const { run, dialog } = powerFixture(false)
    run("root.resumeURL = undefined; root." + reason + " = 'waiting'")
    let prompts = 0
    dialog.showMessageBox = async () => ({ response: ++prompts === 1 ? 1 : 0 })
    await run('recoverPage()')
    assert.equal(prompts, 1)
    assert.equal(run('destinations.length'), 0)
    await run('recoverPage()')
    assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots')
  }
})

test('the return menu preserves a live draft on cancellation and ignores a stale approval', async () => {
  const { run, dialog } = powerFixture(false)
  run("root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
  await run('recoverPage(true)')
  assert.equal(run('destinations.length'), 0)
  let answer
  dialog.showMessageBox = () => new Promise(r => { answer = r })
  const pending = run('recoverPage(true)')
  run('editRevision++')
  answer({response: 0})
  await pending
  assert.equal(run('destinations.length'), 0)
  dialog.showMessageBox = async () => ({ response: 0 })
  await run('recoverPage(true)')
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots')
})

test('a pending local strip finishes its first visible load without losing a login return', () => {
  const { run, timers } = powerFixture(false)
  const view = run("notify('附件已保存'); controls")
  assert.equal(view.webContents.throttled, false)
  run("message = ''; render()")
  const first = run('retire')
  assert.equal(timers.get(first), 1200)
  first()
  assert.equal(run('controls'), view)
  const grace = run('retire')
  assert.notEqual(grace, first)
  assert.equal(timers.get(grace), 1200)
  run("root.hint = '登录'; render()")
  assert.ok(!timers.has(grace))
  view.webContents.emit('did-finish-load')
  assert.equal(view.webContents.throttled, true)
  assert.equal(run('controls.ready'), true)
  assert.equal(run('controls'), view)
})

test('an idle strip that never loads has a bounded lifetime', () => {
  const { run } = powerFixture(false)
  run("notify('附件已保存'); message = ''; render(); retire(); retire()")
  assert.equal(run('controls'), undefined)
})

test('a slow local notice loads behind the visible editor without displacing it or timing out', () => {
  const { run, calls, timers } = powerFixture(false)
  const view = run(`let frame
    root.setBounds = b => { frame = b }
    notify('附件已保存')
    controls`)
  assert.equal(view.visible, true)
  assert.equal(run('frame.y'), 0)
  assert.equal(timers.size, 0, 'no timeout may kill a merely slow control or expire its notice')
  run('render(); layout()')
  assert.equal(run('controls'), view)
  view.webContents.emit('dom-ready')
  assert.equal(run('frame.y'), 0)
  assert.equal(run('notify.timer'), undefined)
  view.webContents.emit('did-finish-load')
  assert.equal(run('frame.y'), 36)
  assert.equal(run('controls.ready'), true)
  const expire = run('notify.timer')
  assert.ok(timers.has(expire))
  view.webContents.emit('unresponsive')
  assert.equal(run('controls'), view)
  assert.equal(run('notify.timer'), expire)
  assert.deepEqual(calls, [])
})

test('an unresponsive cold strip recovers once without affecting a draft, a retired view cannot retry', () => {
  const { run, calls } = powerFixture(false)
  const first = run("notify('附件已保存'); controls")
  first.webContents.emit('unresponsive')
  const next = run('controls')
  assert.ok(next && next !== first)
  first.webContents.emit('dom-ready')
  first.webContents.emit('did-finish-load')
  assert.equal(run('controls'), next)
  assert.equal(run('notify.timer'), undefined)
  next.webContents.emit('unresponsive')
  assert.equal(run('controls'), undefined)
  assert.equal(run('controlsParked && root === pageStub && reloads === 0'), true)
  assert.deepEqual(calls, ['controls closed', 'controls closed'])
  const retired = run("concealed(true); panelShown(); controls")
  run("message = ''; render()")
  assert.equal(retired.visible, false)
  retired.webContents.emit('unresponsive')
  assert.equal(run('controls'), retired)
  assert.equal(run('rebuiltControls'), false)
})

test('a cold status view cannot consume an attachment notice before first presentation', () => {
  const { run, timers, emit } = powerFixture(false)
  run("notify('附件已保存')")
  const first = run('controls')
  assert.ok(first)
  assert.equal(timers.size, 0, 'a loading renderer cannot display the notice')
  emit('lock-screen')
  first.webContents.emit('did-finish-load')
  assert.deepEqual([...timers.values()], [1200], 'only the retirement timer may run while locked')
  timers.keys().next().value()
  assert.equal(run('controls'), undefined)
  emit('unlock-screen')
  const current = run('controls')
  assert.notEqual(first, current)
  assert.equal(timers.size, 0)
  current.webContents.emit('did-finish-load')
  assert.equal(run('message'), '附件已保存')
  const expire = run('notify.timer')
  assert.equal(timers.get(expire), 6000)
  run('render(); layout()')
  assert.equal(run('notify.timer'), expire, 'redrawing must not extend visible time')
  expire()
  assert.equal(run('message'), '')
})

test('an earlier timeout cannot consume a second identical attachment result', () => {
  const { run } = powerFixture(false)
  run("notify('附件已保存'); controls.webContents.emit('did-finish-load')")
  const previous = run('notify.timer')
  run("notify('附件已保存')")
  previous()
  assert.equal(run('message'), '附件已保存')
  run('notify.timer()')
  assert.equal(run('message'), '')
})

test('clearing a pending notice before the first visible layout leaves no expiry timer', () => {
  const { run, timers } = powerFixture(false)
  run("notify('附件已保存'); message = ''; render(); controls.webContents.emit('did-finish-load')")
  assert.equal(run('message'), '')
  assert.deepEqual([...timers.values()], [1200])
})

test('menu approval survives a download banner timeout but not a microphone permission change', async () => {
  for (const permissionChange of [false, true]) {
    const { run, dialog } = powerFixture(false)
    run("notify('附件已保存'); controls.webContents.emit('did-finish-load')")
    let answer
    dialog.showMessageBox = () => new Promise(r => { answer = r })
    const pending = run('recoverPage(true)')
    run('notify.timer()')
    if (permissionChange) run('micAllowed = true; render()')
    answer({ response: 0 })
    await pending
    assert.equal(run('destinations.length'), permissionChange ? 0 : 1)
  }
})

test('slow first paint retries the original safe destination with no unnecessary prompt', async () => {
  const { run, dialog } = powerFixture(false)
  let prompts = 0
  dialog.showMessageBox = async () => { prompts++; return { response: 1 } }
  run("root.painted = false; root.slow = '加载较慢，请稍候'; root.resumeURL = 'https://chatgpt.com/dots/thread-456'")
  await run('recoverPage()')
  assert.equal(prompts, 0)
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots/thread-456')
})

test('a live unresponsive conversation is never reset by dismissal or stale confirmation', async () => {
  const fixture = powerFixture(false), { run, dialog } = fixture
  run("root.painted = true; root.stalled = 'slow'; root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
  await run('recoverPage()') // default dialog dismissal
  assert.equal(run('destinations.length'), 0)
  let resolve, dialogs = 0
  dialog.showMessageBox = () => { dialogs++; return new Promise(r => { resolve = r }) }
  const stale = run('recoverPage()')
  await run('recoverPage()')
  assert.equal(dialogs, 1)
  run("root.stalled = ''; actionRevision++")
  resolve({response: 0})
  await stale
  assert.equal(run('destinations.length'), 0)
  run("root.stalled = 'slow'")
  const retry = run('recoverPage()')
  resolve({response: 0})
  await retry
  assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots/thread-123')
})

const turn = () => new Promise(resolve => setImmediate(resolve))

test('quit waits for durable session flush and tears down once', async () => {
  let complete
  const fixture = shellFixture(() => new Promise(resolve => { complete = resolve }))
  fixture.finish()
  await turn()
  assert.deepEqual(fixture.calls, ['storage', 'cookies'])
  complete()
  await turn()
  assert.deepEqual(fixture.calls, ['storage', 'cookies', 'closed', 'destroy', 'quit'])
  assert.equal(fixture.timers.size, 0)
})
test('a stuck cookie flush cannot keep recording or hold the helper open', async () => {
  let complete
  const fixture = shellFixture(() => new Promise(resolve => { complete = resolve }), true)
  fixture.finish()
  await turn()
  assert.ok(fixture.calls.includes('closed'), 'capture document still open')
  assert.equal(fixture.timers.size, 1)
  for (const [expire, ms] of fixture.timers) {
    assert.ok(ms > 0 && ms <= 3000)
    expire()
  }
  await turn()
  assert.equal(fixture.calls.at(-1), 'quit')
  complete()
  await turn()
  assert.equal(fixture.calls.filter(x => x === 'quit').length, 1)
})
test('a closing partition that throws synchronously still allows normal quit', async () => {
  const fixture = shellFixture(() => { throw new Error('closing') })
  fixture.finish()
  await turn()
  assert.equal(fixture.calls.at(-1), 'quit')
  assert.equal(fixture.timers.size, 0)
})

// Only exercise a download already admitted by the existing gesture and origin
// policy. No file, conversation or persistent browser state is involved.
function downloadFixture() {
  const { context, timers } = shellFixture(() => Promise.resolve())
  const run = script => require('node:vm').runInContext(script, context)
  const seen = []
  context.visible = true
  context.panelStub.isVisible = () => context.visible
  context.pageStub.painted = true
  context.pageStub.downloads = {}
  context.record = value => seen.push(value)
  // This fixture models a ready, immediately visible strip. Cold loads use powerFixture.
  run(`render = () => { record(message); startNoticeTimer() }; focusPage = () => {}
    root.webContents.getBackgroundThrottling = () => true
    root.webContents.setBackgroundThrottling = () => {}`)
  function start() {
    const item = new (require('node:events').EventEmitter)()
    context.item = item
    run('watchDownload(item, root.webContents)')
    return item
  }
  return { start, seen, timers, hide() { context.visible = false },
    show() { context.visible = true; run('panelShown()') },
    navigate() { context.pageStub.downloads = {} },
    login() { context.pageStub.login = true },
    openPopup() { run("popup = {clearDelay() {}, webContents: {isDestroyed:()=>false, close(){}}}") },
    returnPopup() { run('dismissChild(popup)') } }
}

test('a hidden download reports on return once, with no timer or controls while hidden', () => {
  for (const [state, expected] of [['completed', '附件已保存'], ['interrupted', '附件下载中断，请重新下载。']]) {
    const f = downloadFixture()
    const file = f.start()
    f.hide()
    file.emit('done', null, state)
    assert.deepEqual(f.seen, [])
    assert.equal(f.timers.size, 0)
    f.show()
    f.show()
    assert.deepEqual(f.seen, [expected])
    assert.equal(f.timers.size, 1)
  }
})

test('old download results never cross a document change, sign-in, or user cancellation', () => {
  for (const end of ['navigate', 'login', 'cancel']) {
    const f = downloadFixture()
    const file = f.start()
    f.hide()
    if (end !== 'cancel') f[end]()
    file.emit('done', null, end === 'cancel' ? 'cancelled' : 'completed')
    f.show()
    assert.deepEqual(f.seen, [])
  }
})

test('a later success does not mask a hidden interruption', () => {
  const f = downloadFixture()
  const first = f.start(), second = f.start()
  f.hide()
  first.emit('done', null, 'interrupted')
  second.emit('done', null, 'completed')
  f.show()
  assert.deepEqual(f.seen, ['附件下载中断，请重新下载。'])
})

test('a visible concurrent success cannot bury a failure but a subsequent retry can succeed', () => {
  const f = downloadFixture()
  const first = f.start(), second = f.start()
  first.emit('done', null, 'interrupted')
  second.emit('done', null, 'completed')
  assert.deepEqual(f.seen, ['附件下载中断，请重新下载。'])
  f.start().emit('done', null, 'completed')
  assert.equal(f.seen.at(-1), '附件已保存')
})

test('a resumed transfer survives a stale interruption and a confirmed interruption is cancelled once', async () => {
  for (const resumes of [false, true]) {
    const f = downloadFixture(), item = f.start()
    let cancelled = 0
    item.getState = () => resumes ? 'progressing' : 'interrupted'
    item.cancel = () => { cancelled++; item.emit('done', null, 'cancelled') }
    f.hide()
    item.emit('updated', null, 'interrupted')
    item.emit('updated', null, 'interrupted')
    await turn()
    assert.equal(cancelled, resumes ? 0 : 1)
    if (resumes) item.emit('done', null, 'completed')
    assert.deepEqual(f.seen, [])
    f.show()
    assert.deepEqual(f.seen, [resumes ? '附件已保存' : '附件下载中断，请重新下载。'])
  }
})

test('visible results stay immediate and a queued result is dropped on navigation', () => {
  const f = downloadFixture()
  f.start().emit('done', null, 'completed')
  assert.deepEqual(f.seen, ['附件已保存'])
  const second = f.start()
  f.hide()
  second.emit('done', null, 'interrupted')
  f.navigate()
  f.show()
  assert.deepEqual(f.seen, ['附件已保存'])
})

test('collapse retires only the local status renderer and resumes the existing login or error page', () => {
  for (const state of [{ login: {}, hint: '登录' }, { paintingError: true, hint: '请重试' }, { slow: '正在加载' }]) {
    const { context, timers, calls } = shellFixture(() => Promise.resolve(), false, true)
    const run = code => require('node:vm').runInContext(code, context)
    let visible = true
    Object.assign(context.panelStub, {
      setTitle() {}, isVisible: () => visible, hide() { visible = false },
      getBounds: () => ({x: 0, y: 0, width: 240, height: 144}), setBounds() {},
      getContentSize: () => [240, 510]
    })
    context.panelStub.contentView.addChildView = () => {}
    Object.assign(context.pageStub, state, { painted: !state.paintingError, downloads: {}, setBounds() {}, setVisible() {} })
    Object.assign(context.pageStub.webContents, { getZoomFactor: () => 1, setZoomFactor() {} })
    const initial = run('render(); controls')
    assert.ok(initial)
    run("command('hide')")
    visible = true
    run('panelShown()')
    assert.equal(run('controls'), initial)
    assert.equal(timers.size, 0)
    run("command('hide'); render(); layout()")
    assert.equal(timers.size, 1)
    const [release, delay] = timers.entries().next().value
    assert.equal(delay, 1200)
    release()
    initial.webContents.emit('did-finish-load')
    assert.equal(run('render(); controls'), undefined)
    assert.deepEqual(calls, ['storage', 'cookies', 'storage', 'cookies', 'controls closed'])
    visible = true
    run('panelShown()')
    assert.equal(run('root'), context.pageStub)
    assert.ok(run('controls') && run('controls') !== initial)
    assert.equal(timers.size, 0)
    // An already visible panel may get a board command without a show event.
    run("command('hide')")
    visible = true
    context.panelStub.isMinimized = () => false
    run("refit = () => {}; show()")
    assert.equal(run('controlsParked'), false)
    assert.equal(run('root'), context.pageStub)
    assert.equal(timers.size, 0)
  }
})

test('status button keeps each press bound to its original action', () => {
  const events = {}, clicks = []
  const button = { dataset: {}, addEventListener: (name, fn) => { events[name] = fn } }
  const ipcRenderer = {
    on: (name, fn) => { events[name] = fn },
    send: (...args) => clicks.push(args)
  }
  require('node:vm').runInNewContext(require('node:fs').readFileSync(require.resolve('./controls.cjs'), 'utf8'), {
    require: () => ({ ipcRenderer }),
    window: { addEventListener: (_, fn) => fn() },
    document: {
      body: { classList: { toggle() {} } }, querySelector: () => ({}),
      getElementById: id => id === 'return' ? button : {}
    }
  })
  const show = (action, revision) => events['dot-status']({}, '状态', '操作', false, action, true, false, revision)
  for (const event of ['pointerdown', 'keydown']) {
    clicks.length = 0
    show('dismiss', 1)
    events[event]?.({button: 0, key: ' '})
    show('revoke', 2)
    events.click()
    assert.equal(clicks.length, 0)
    events[event]?.({button: 0, key: ' '})
    show('revoke', 2)
    events.click()
    assert.deepEqual(clicks, [['dot-return', 'revoke', 2]])
    events[event]?.({button: 0, key: ' '})
    show('revoke', 3)
    events.click()
    assert.equal(clicks.length, 1)
  }
  // Enter can synthesize a click per keydown while the button remains focused.
  show('dismiss', 4)
  events.keydown({ key: 'Enter', repeat: false })
  events.click()
  show('revoke', 5)
  let blocked = false
  events.keydown({ key: 'Enter', repeat: true, preventDefault() { blocked = true } })
  if (!blocked) events.click()
  assert.deepEqual(clicks.at(-1), ['dot-return', 'dismiss', 4])
  show('revoke', 3)
  // A fresh assistive action without a pointer gesture still works.
  events.click()
  assert.deepEqual(clicks.at(-1), ['dot-return', 'revoke', 3])
})

test('a crashed local status strip is replaced once without reopening the website', () => {
  const { context, calls } = shellFixture(() => Promise.resolve(), true, true)
  const run = code => require('node:vm').runInContext(code, context)
  Object.assign(context.panelStub, {
    setTitle() {}, isVisible: () => true, getContentSize: () => [240, 510]
  })
  context.panelStub.contentView.addChildView = () => {}
  Object.assign(context.pageStub, { painted: true, downloads: {}, setBounds() {}, setVisible() {} })
  Object.assign(context.pageStub.webContents, { getZoomFactor: () => 1, setZoomFactor() {} })
  const first = run('render(); controls')
  const revision = run('actionRevision')
  first.webContents.emit('render-process-gone', {}, { reason: 'crashed' })
  const second = run('controls')
  assert.ok(second && second !== first)
  assert.ok(run('actionRevision') > revision)
  first.webContents.emit('destroyed')
  assert.equal(run('controls'), second)
  assert.equal(run('root'), context.pageStub)
  assert.equal(run('micAllowed'), true)
  // No infinite respawn if the replacement cannot start.
  second.webContents.emit('render-process-gone', {}, { reason: 'launch-failed' })
  assert.equal(run('controls'), undefined)
  assert.deepEqual(calls, ['controls closed', 'controls closed'])
  run("micAllowed = false; root.hint = '登录'; concealed(true); panelShown()")
  assert.ok(run('controls'))
})

test('only the shipping build uses the 141 login profile and partition', () => {
  function launch(name, flags = []) {
    const { app, paths, context } = shellFixture(async () => {}, false, true, name, undefined, flags)
    return [app.name, paths, require('node:vm').runInContext('partition', context)]
  }
  assert.deepEqual(launch('nearpane-dot'), ['Nearpane Dot', {}, 'persist:dot'])
  for (const [suffix, title, partition] of [
    ['preview', 'Nearpane Dot Preview', 'persist:dot'],
    ['local', 'Nearpane Dot Development', 'development-memory']
  ]) {
    const dir = '/test/' + title
    assert.deepEqual(launch('nearpane-dot-' + suffix), [title, {userData: dir, sessionData: dir}, partition])
  }
  const rehearsal = '/test/Nearpane Dot Acceptance'
  assert.deepEqual(launch('nearpane-dot', ['--nearpane-isolated']),
    ['Nearpane Dot Acceptance', {userData: rehearsal, sessionData: rehearsal}, 'development-memory'])
  assert.throws(() => launch('unknown'), /Unknown dot package/)
})

test('board pipe EOF and quit converge on one storage checkpoint', async () => {
  const { worker, calls } = shellFixture(async () => {}, false, true)
  worker.emit('message', 'quit')
  worker.emit('exit', 0)
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(calls, ['storage', 'cookies', 'closed', 'destroy', 'quit'])
})

test('lock and sleep retire only the status view and defer its rebuild until both end', () => {
  const { context, calls, timers, powerMonitor } = shellFixture(async () => {}, false, true)
  const run = code => require('node:vm').runInContext(code, context)
  Object.assign(context.panelStub, {
    setTitle() {}, isVisible: () => true, getContentSize: () => [240, 510]
  })
  context.panelStub.contentView.addChildView = () => {}
  Object.assign(context.pageStub, { painted: true, hint: '登录', downloads: {}, setBounds() {}, setVisible() {} })
  Object.assign(context.pageStub.webContents, { getZoomFactor: () => 1, setZoomFactor() {} })
  run('observePower()')
  const first = run('render(); controls')
  assert.ok(first)
  powerMonitor.emit('lock-screen')
  powerMonitor.emit('suspend')
  assert.equal(run('controlsParked'), true)
  assert.equal(timers.size, 1)
  const [release, delay] = timers.entries().next().value
  assert.equal(delay, 1200)
  release()
  run('render(); layout()') // changed status while locked
  assert.equal(run('controls'), undefined)
  powerMonitor.emit('resume')
  run('render()')
  assert.equal(run('controls'), undefined)
  assert.equal(run('root'), context.pageStub)
  powerMonitor.emit('unlock-screen')
  assert.ok(run('controls') && run('controls') !== first)
  assert.equal(run('root'), context.pageStub)
  assert.equal(timers.size, 0)
  assert.deepEqual(calls, ['storage', 'cookies', 'controls closed'])
})

test('an attachment result waits behind a login popup and returns to its original conversation once', () => {
  for (const [state, expected] of [['completed', '附件已保存'], ['interrupted', '附件下载中断，请重新下载。']]) {
    const f = downloadFixture()
    const file = f.start()
    f.openPopup()
    file.emit('done', null, state)
    assert.deepEqual(f.seen, [])
    assert.equal(f.timers.size, 0)
    f.returnPopup()
    assert.deepEqual(f.seen, ['', expected])
    assert.equal(f.timers.size, 1)
    f.show()
    f.returnPopup()
    assert.deepEqual(f.seen, ['', expected])
  }
})

test('a download completed behind a popup does not outlive its original document', () => {
  for (const end of ['navigate','login']) {
    for (const timing of ['before','after']) {
      const f = downloadFixture(), file = f.start()
      f.openPopup()
      if (timing === 'before') f[end]()
      file.emit('done', null, 'completed')
      if (timing === 'after') f[end]()
      f.returnPopup()
      assert.deepEqual(f.seen, [''])
      assert.equal(f.timers.size, 0)
    }
  }
})

test('a provider return while collapsed defers attachment feedback until the board is shown', () => {
  const f = downloadFixture(), file = f.start()
  f.openPopup()
  f.hide()
  file.emit('done', null, 'completed')
  f.returnPopup()
  assert.deepEqual(f.seen, [''])
  assert.equal(f.timers.size, 0)
  f.show()
  f.show()
  assert.deepEqual(f.seen, ['', '附件已保存'])
})

test('a cold hosted board starts only one conversation after valid visible geometry', () => {
  for (const startup of [undefined, 'hide', 'board 0 0 1 1', 'board 10 10 240 144']) {
    const {run,calls,context} = powerFixture(false)
    run(`
      root = undefined; visible = false
      panel.getBounds = () => ({x:0,y:0,width:240,height:144})
      panel.getContentSize = () => [240,144]
      panel.setBounds = () => {}
      panel.isMinimized = () => false
      panel.show = () => { visible = true }
      panel.focus = () => {}
      focusPage = () => {}; layout = () => {}; render = () => {}
    `)
    context.startupFixture = startup
    run('startupCommand = startupFixture; initializeContent()')
    const opened = startup === 'board 10 10 240 144'
    assert.equal(run('reloads'), opened ? 1 : 0)
    assert.equal(run('destinations.length'), opened ? 1 : 0)
    assert.equal(run('startupCommand'), undefined)
    if (!opened) {
      assert.equal(run('root'), undefined)
      assert.equal(run('visible'), false)
      assert.equal(run('controls'), undefined)
      run("command('hide'); command('board 50 60 240 144')")
    }
    assert.equal(run('reloads'), 1)
    assert.equal(run('destinations.join()'), 'https://chatgpt.com/dots')
    assert.equal(run('root'), context.pageStub)
    assert.equal(run('visible'), true)
    run("command('hide'); command('board 50 60 240 144')")
    assert.equal(run('reloads'), 1)
    assert.equal(run('root'), context.pageStub)
    assert.ok(!calls.includes('closed'))
  }
})

test('a cold board requested while locked waits until unlock and hide cancels the pending show', () => {
  for (const cancel of [false,true]) {
    const {run,emit} = powerFixture(false)
    run(`
      root = undefined; visible = false
      panel.getBounds = () => ({x:0,y:0,width:240,height:144})
      panel.getContentSize = () => [240,144]
      panel.setBounds = () => {}
      panel.isMinimized = () => false
      panel.show = () => { visible = true }
      panel.focus = () => {}
      focusPage = () => {}; layout = () => {}; render = () => {}
    `)
    emit('lock-screen')
    run("startupCommand = 'board 10 10 240 144'; initializeContent()")
    assert.equal(run('root'), undefined)
    assert.equal(run('reloads'), 0)
    assert.equal(run('pendingShow.frame.width'), 240)
    if (cancel) run("command('hide')")
    emit('unlock-screen')
    assert.equal(run('reloads'), cancel ? 0 : 1)
    assert.equal(run('visible'), !cancel)
  }
})

test('a rejected local status load follows the one-replacement limit without tearing down the conversation', async () => {
  const loads = []
  const { context, calls } = shellFixture(() => Promise.resolve(), true, true, 'nearpane-dot',
    () => new Promise((resolve,reject) => loads.push({resolve,reject})))
  const run = code => require('node:vm').runInContext(code, context)
  Object.assign(context.panelStub, {
    setTitle() {}, isVisible: () => true, getContentSize: () => [240, 510]
  })
  context.panelStub.contentView.addChildView = () => {}
  Object.assign(context.pageStub, { painted: true, downloads: {}, setBounds() {}, setVisible() {} })
  Object.assign(context.pageStub.webContents, { getZoomFactor: () => 1, setZoomFactor() {} })
  const first = run('render(); controls')
  assert.equal(loads.length, 1)
  loads[0].reject(new Error('synthetic load failure'))
  await turn()
  const second = run('controls')
  assert.ok(second && second !== first)
  assert.equal(loads.length, 2)
  assert.equal(run('root'), context.pageStub)
  assert.equal(run('micAllowed'), true)
  loads[1].reject(new Error('synthetic replacement failure'))
  await turn()
  assert.equal(run('controls'), undefined)
  assert.equal(run('controlsParked'), true)
  assert.equal(loads.length, 2)
  assert.deepEqual(calls, ['controls closed','controls closed'])
  assert.equal(run('root'), context.pageStub)
  assert.equal(run('micAllowed'), true)
})

test('a retired status load rejection cannot remove its newer visible replacement', async () => {
  const loads = []
  const { context, calls } = shellFixture(() => Promise.resolve(), false, true, 'nearpane-dot',
    () => new Promise((resolve,reject) => loads.push({resolve,reject})))
  const run = code => require('node:vm').runInContext(code, context)
  Object.assign(context.panelStub, {
    setTitle() {}, isVisible: () => true, getContentSize: () => [240, 510]
  })
  context.panelStub.contentView.addChildView = () => {}
  Object.assign(context.pageStub, { painted: true, hint: '登录', downloads: {}, setBounds() {}, setVisible() {} })
  Object.assign(context.pageStub.webContents, { getZoomFactor: () => 1, setZoomFactor() {} })
  const first = run('render(); controls')
  const second = run('releaseControls(); render(); controls')
  assert.ok(second && second !== first)
  loads[0].reject(new Error('retired local renderer'))
  await turn()
  assert.equal(run('controls'), second)
  assert.equal(run('rebuiltControls'), false)
  assert.equal(loads.length, 2)
  loads[1].resolve()
  second.webContents.emit('did-finish-load')
  assert.equal(run('controls.ready'), true)
  assert.deepEqual(calls, ['controls closed'])
})

test('a cold or retired notice never leaves a blank band above the editor', () => {
  const { run } = powerFixture(false)
  run(`let frame
    panel.getContentSize = () => [236, 134]
    root.setBounds = value => { frame = value }
    notify('附件已保存')`)
  assert.equal(run('frame.height'), 134)
  run("controls.webContents.emit('did-finish-load')")
  assert.equal(run('frame.height'), 98)
  run("controls.webContents.emit('render-process-gone')")
  assert.equal(run('frame.height'), 134)
  run("controls.webContents.emit('did-finish-load')")
  assert.equal(run('frame.height'), 98)
  run("controls.webContents.emit('render-process-gone')")
  assert.equal(run('frame.height'), 134)
  assert.equal(run('controls'), undefined)
})

test('a late status teardown cannot rebuild a strip on a destroyed conversation', () => {
  const { run } = powerFixture(false)
  run(`notify('附件已保存')
    root.webContents.isDestroyed = () => true
    panel.setTitle = () => { throw Error('render after teardown') }
    controls.webContents.emit('destroyed')`)
  assert.equal(run('controls'), undefined)
})

test('a one-key rail keeps painted chat and its status action usable together', () => {
  for (const voice of [false, true]) {
    const { run } = powerFixture(voice)
    run(`let pageFrame, stripFrame
      panel.getContentSize = () => [236,58]
      root.setBounds = b => { pageFrame = b }
      if (!micAllowed) root.stalled = '页面暂时没有响应，可以等待或重新开始。'
      render()
      controls.setBounds = b => { stripFrame = b }
      controls.webContents.emit('did-finish-load')`)
    assert.ok(run('pageFrame.height >= 32'), 'one-key chat height: ' + run('pageFrame.height'))
    assert.ok(run('stripFrame.height >= 26 && stripFrame.height === pageFrame.y'))
    assert.equal(run('pageFrame.height + stripFrame.height'), 58)
    run('panel.getContentSize = () => [236,144]; render()')
    assert.equal(run('stripFrame.height'), voice ? 36 : 56)
    run(`root.painted = false; panel.getContentSize = () => [236,58]; render()`)
    assert.equal(run('stripFrame.height'), 58)
  }
})

test('compact CSS follows same-document navigation and consent, without duplicate insertion', async () => {
  const { boardStyleSync } = require('./policy.cjs')
  const history = [], trackers = []
  let next = 0, finish
  const wc = {
    isDestroyed: () => false,
    insertCSS: css => {
      history.push(['insert', css])
      return new Promise(resolve => { finish = () => resolve('key' + ++next) })
    },
    removeInsertedCSS: async key => { history.push(['remove', key]) },
    executeJavaScriptInIsolatedWorld: async (world, [{ code }]) => {
      const enabled = code.includes(')(true,function pasteGuard(')
      assert.ok(enabled || code.includes(')(false,function pasteGuard('))
      trackers.push([world, enabled])
    }
  }
  const sync = boardStyleSync(wc, url => url.pathname === '/dots' ? 'compact' : '')
  const dot = 'https://chatgpt.com/dots'
  const first = sync(dot, { newDocument: true })
  await turn()
  assert.equal(sync(dot), first, 'identical requests must share the in-flight update')
  const exit = sync('https://chatgpt.com/settings')
  finish()
  await exit
  assert.deepEqual(history, [['insert', 'compact'], ['remove', 'key1']])
  assert.deepEqual(trackers, [], 'stale insertion cannot install an observer')
  const back = sync(dot)
  await turn(); finish(); await back
  await sync(dot)
  await sync(dot, { suspended: true })
  assert.deepEqual(history.slice(2), [['insert', 'compact'], ['remove', 'key2']])
  assert.deepEqual(trackers, [[1001,true],[1001,false]], 'one observer, stopped for consent')
  const newPage = sync(dot, { newDocument: true })
  await turn(); finish(); await newPage
  const another = sync(dot, { newDocument: true })
  await turn(); finish(); await another
  assert.deepEqual(history.slice(4), [['insert', 'compact'], ['insert', 'compact']])
  await sync('https://chatgpt.com/settings')
  assert.deepEqual(trackers.slice(2), [[1001,true],[1001,true],[1001,false]])
})

test('replacing or suspending the question row retires any pending paste', async () => {
  const { boardStyleSync } = require('./policy.cjs')
  let installs = 0, pastes = 0
  const requests = []
  const wc = {
    isDestroyed: () => false,
    insertCSS: async () => 'install-' + ++installs,
    removeInsertedCSS: async () => {},
    executeJavaScriptInIsolatedWorld: async (_, [{code}]) => {
      if (code === 'globalThis.waitForDotPaste?.()') return new Promise(r => requests.push(r))
    }
  }
  const sync = boardStyleSync(wc, () => 'compact', async () => {
    if (++pastes === 1) throw Error('focus lost during paste')
  })
  const url = 'https://chatgpt.com/dots'
  await sync(url)
  await sync(url, { newDocument: true })
  requests.shift()(true)
  await turn()
  assert.equal(pastes, 0)
  requests.shift()(true)
  await turn()
  assert.equal(pastes, 1)
  assert.equal(requests.length, 1, 'wait for another gesture after a failed paste')
  requests.shift()(true)
  await turn()
  assert.equal(pastes, 2)
  await sync(url, { suspended: true })
  requests.shift()(true)
  await turn()
  assert.equal(pastes, 2)
  assert.equal(requests.length, 0)
})

test('back and a failed provisional navigation cannot bypass visible draft protection', async () => {
  const { run, dialog } = powerFixture(false)
  run("root.draftAtRisk = true; root.paintingError = true; root.painted = false; root.resumeURL = 'https://chatgpt.com/dots/thread-123'")
  await run('recoverPage()')
  assert.equal(run('destinations.length'), 0)
  run("root.webContents.navigationHistory = {canGoBack: () => true, goBack: () => destinations.push('back')}")
  await run('recoverPage(false, true)')
  assert.equal(run('destinations.length'), 0)
  let confirm
  dialog.showMessageBox = () => new Promise(resolve => { confirm = resolve })
  const stale = run('recoverPage(false, true)')
  run('editRevision++')
  confirm({response: 0})
  await stale
  assert.equal(run('destinations.length'), 0)
  const current = run('recoverPage(false, true)')
  confirm({response: 0})
  await current
  assert.equal(run('destinations.join()'), 'back')
})

test('voice requests are limited to the visible, interactive Dot route', () => {
  const {run} = powerFixture(false)
  assert.ok(run('isActiveChat(pageStub.webContents)'))
  for (const field of ['navigating', 'onboarding']) {
    run('root.' + field + ' = true')
    assert.ok(!run('isActiveChat(pageStub.webContents)'))
    run('root.' + field + ' = false')
  }
  const url = 'https://chatgpt.com/settings'
  assert.equal(voiceAllowed(url, 'media', {
    isMainFrame: true, mediaTypes: ['audio'], requestingUrl: url, securityOrigin: url
  }), false)
})

test('unchanged geometry does not trigger another Chromium view resize', () => {
  const {run} = powerFixture(false)
  run("let resizeCount = 0; let bounds = {x:0,y:0,width:240,height:144}; root.getBounds = () => bounds; root.setBounds = frame => {bounds = frame; resizeCount++}")
  run('layout(); layout()')
  assert.equal(run('resizeCount'), 0)
  run("panel.getContentSize = () => [236,153]; layout(); layout()")
  assert.equal(run('resizeCount'), 1)
})

test('an intervening notice leaves the current microphone revocation actionable', () => {
  const {context} = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run('panel.isVisible = () => true; panel.setTitle = () => {}; panel.getContentSize = () => [240,144]; panel.contentView.addChildView = () => {}; createPage(); root.painted = micAllowed = true; render()')
  const revision = run('actionRevision')
  for (const text of ['附件已保存', '下载中断']) {
    context.text = text
    run('notify(text)')
    assert.equal(run('actionRevision'), revision)
    assert.equal(run('JSON.parse(actionIdentity)[3]'), 'revoke')
  }
  assert.equal(run("micAllowed = false; render(); JSON.parse(actionIdentity)[3]"), 'dismiss')
})

test('a delayed native paste cannot follow focus, a remount, input or composition', () => {
  const handlers = {}
  const a = {contains: element => element === a}, b = {}
  let focused = a, current = a
  const guard = require('./question-row.cjs').pasteGuard((scope, type, fn, capture) => {
    assert.equal(capture, true)
    handlers[type] = fn
  }, {location:new URL('https://chatgpt.com/dots')}, field => focused === field && field === current)
  const paste = target => {
    let prevented = false, stopped = false
    handlers.paste({isTrusted:true, target, preventDefault(){ prevented = true }, stopImmediatePropagation(){ stopped = true }})
    assert.equal(prevented, stopped)
    return !prevented
  }
  for (const event of ['focusout','blur','compositionstart','beforeinput','input','remount','switch','ok']) {
    focused = current = a
    guard.request(a)
    assert.equal(guard.consume(), true)
    assert.equal(guard.consume(), false)
    if (event === 'switch') focused = b
    else if (event === 'remount') current = b
    else if (event !== 'ok') handlers[event]()
    assert.equal(paste(focused), event === 'ok', event)
    assert.equal(paste(b), true, 'ordinary native paste remains independent')
  }
  guard.request(a)
  handlers.focusout()
  assert.equal(guard.consume(), false)
})

test('menu paste follows the bound conversation even when the page reuses the focused field', () => {
  const { bindMenu, pasteGuard } = require('./question-row.cjs')
  const field = { isConnected:true, matches:()=>true, contains:node=>node === field }
  const events = {}
  const window = { addEventListener(type, callback) { events[type] = callback } }
  const renderer = require('node:vm').createContext({
    window, AbortController, URL,
    document:{ activeElement:field, hasFocus:()=>true, elementFromPoint:()=>field }
  })
  const paste = () => {
    let prevented = false, stopped = false
    events.paste({ isTrusted:true, target:field, preventDefault(){ prevented = true },
      stopImmediatePropagation(){ stopped = true } })
    assert.equal(stopped, prevented)
    return !prevented
  }
  for (const [route, allowed] of [['/dots?id=b', false], ['/dots/other', false],
     ['/dots?id=a&message_id=anchor#reply', true]]) {
    window.location = new URL('https://chatgpt.com/dots?id=a')
    assert.equal(require('node:vm').runInContext(`(${bindMenu})(1,0,0,${pasteGuard})`, renderer), true)
    assert.equal(renderer.dotMenu.consume('paste'), true)
    // Navigation after the host has issued the native command and before Chromium delivers it.
    window.location = new URL(route, window.location)
    assert.equal(paste(), allowed, route)
    assert.equal(paste(), true, 'a subsequent native gesture is independent')
    renderer.dotMenu.cancel()
  }
})

test('a native paste remains valid only across message anchors in the same conversation', async () => {
  const {context} = shellFixture(async () => {})
  const run = js => require('node:vm').runInContext(js, context)
  run(`panel.isVisible = () => true
    panel.contentView.addChildView = () => {}
    render = () => {}
    createPage()
    root.painted = true
    root.navigating = false
    let pasted = 0, url
    const target = root.webContents, frame = {}
    Object.assign(target, {mainFrame:frame, focusedFrame:frame, isFocused:()=>true,
      getURL:()=>url, paste:()=>pasted++, executeJavaScriptInIsolatedWorld:async ()=>true})
    function visit(path) {
      url = 'https://chatgpt.com/dots' + path
      target.emit('did-navigate-in-page', {}, url, true)
    }
    const a = '?id=12345678-1234-1234-1234-123456789abc'
    visit(a)`)
  await run(`{const pending = pasteIntoQuestion(target)
    visit(a + '&message_id=12345678-1234-1234-1234-123456789abe#reply')
    pending}`)
  assert.equal(run('pasted'), 1, 'same input and conversation')
  for (const path of ['?id=12345678-1234-1234-1234-123456789abd', '?id=other', '/other', '?id=a&id=b']) {
    context.other = path
    await run(`visit(a)
      {const pending = pasteIntoQuestion(target)
       visit(other)
       visit(a)
       pending}`)
    assert.equal(run('pasted'), 1, path)
  }
})

test('the explicit paste gesture stays in the active and focused Dot document', async () => {
  const {context} = shellFixture(async () => {})
  const run = code => require('node:vm').runInContext(code, context)
  run(`let pasted = 0, retired = 0, visible = true, focused = true, confirmed = true
    let url = 'https://chatgpt.com/dots'
    const frame = {}, target = root.webContents
    root.painted = true
    panel.isVisible = () => visible
    Object.assign(target, {mainFrame:frame, focusedFrame:frame,
      isFocused: () => focused, getURL: () => url, paste: () => pasted++,
      executeJavaScriptInIsolatedWorld: async (id, [script]) =>
        script.code === 'globalThis.cancelDotPaste?.()' ? ++retired :
          id === 1001 && script.code === 'globalThis.consumeDotPaste?.()' && confirmed
    })`)
  await run('pasteIntoQuestion(target)')
  assert.equal(run('pasted'), 1)
  assert.equal(run('retired'), 1, 'no native paste event must not consume a later paste')
  for (const change of ['editRevision++','visible=false','focused=false','target.focusedFrame={}',
    'root.login={}', 'root.onboarding=true', 'root.navigating=true', "url='https://chatgpt.com/settings'"]) {
    await run(`visible=focused=true; root.login=root.onboarding=root.navigating=false
      url='https://chatgpt.com/dots'; target.focusedFrame=frame
      {const pending=pasteIntoQuestion(target); ${change}; pending}`)
    assert.equal(run('pasted'), 1, change)
  }
  await run("url='https://chatgpt.com/dots'; confirmed=false; pasteIntoQuestion(target)")
  assert.equal(run('pasted'), 1)
})

test('only a conversation uses the transparent host surface', () => {
  const { context } = shellFixture(async () => {}, false, true)
  const run = code => require('node:vm').runInContext(code, context)
  for (const state of ['root.login = {}', 'root.login = null; root.onboarding = true',
                       'root.onboarding = false; popup = {}']) {
    run(state + '; syncBackdrop(active())')
    assert.equal(run('panel.contentView.color'), '#ffffff')
    assert.equal(run('panel.shadow'), true)
  }
  run('nativeTheme.shouldUseDarkColors = true; syncBackdrop(active())')
  assert.equal(run('panel.contentView.color'), '#242424')
  run('popup = undefined; syncBackdrop(root)')
  assert.equal(run('panel.contentView.color'), '#00000000')
  assert.equal(run('panel.shadow'), false)
})
