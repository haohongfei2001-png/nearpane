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

const { loginInfo, loginBounds } = require('./policy.cjs')
test('only Apple warns about passkeys, normal dot has no host strip', () => {
  assert.match(loginInfo(new URL('https://appleid.apple.com/')).hint, /Apple 账户密码/)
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

test('board scales to compact controls without enlarging the login window', () => {
  const { boardZoom } = require('./policy.cjs')
  for (const w of [160, 192, 208, 240, 268, 320, 420, 720]) {
    const zoom = boardZoom(w, 600, false)
    assert.ok(zoom <= 1 && zoom >= 0.5 && w / zoom >= 320)
    if (w >= 180) assert.ok(w / boardZoom(w, 550, true) >= 360)
  }
  assert.equal(boardZoom(480, 224, false), 0.75)
  assert.equal(boardZoom(480, 480, false), 1)
})

// Exercise the actual quit entry point with a controlled Electron boundary.
// No window, device, network, keychain or user profile is opened.
function quitFixture(flushStore, voice = false) {
  const vm = require('node:vm')
  const script = require('node:fs').readFileSync(require.resolve('./main.cjs'), 'utf8')
  const calls = [], timers = new Map()
  const app = {
    enableSandbox() {}, setName() {}, requestSingleInstanceLock: () => true,
    on() {}, whenReady: () => new Promise(() => {}), quit: () => calls.push('quit')
  }
  const context = vm.createContext({
    __dirname, process: { argv: [] },
    require: id => id === 'electron' ? { app } : id === './package.json' ? {} : require(id),
    setTimeout(fn, ms) { timers.set(fn, ms); return fn },
    clearTimeout(fn) { timers.delete(fn) },
    sessionStub: {
      isPersistent: () => true, flushStorageData: () => calls.push('storage'),
      cookies: { flushStore() { calls.push('cookies'); return flushStore() } }
    },
    panelStub: { isDestroyed: () => false, destroy: () => calls.push('destroy'),
      hide() {}, contentView: { removeChildView() {} } },
    pageStub: { clearDelay() {}, webContents: {
      isAudioMuted: () => false, setAudioMuted() {},
      isDestroyed: () => calls.includes('closed'), close: () => calls.push('closed')
    } }, voice
  })
  vm.runInContext(script + '\nstore=sessionStub; root=pageStub; panel=panelStub; micAllowed=voice;', context)
  return { calls, timers, finish: () => vm.runInContext('finish(); finish(); void 0', context) }
}
const turn = () => new Promise(resolve => setImmediate(resolve))

test('quit waits for durable session flush and tears down once', async () => {
  let complete
  const fixture = quitFixture(() => new Promise(resolve => { complete = resolve }))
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
  const fixture = quitFixture(() => new Promise(resolve => { complete = resolve }), true)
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
  const fixture = quitFixture(() => { throw new Error('closing') })
  fixture.finish()
  await turn()
  assert.equal(fixture.calls.at(-1), 'quit')
  assert.equal(fixture.timers.size, 0)
})
