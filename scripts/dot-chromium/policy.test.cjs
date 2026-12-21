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

const { loginHint, loginBounds } = require('./policy.cjs')
test('only Apple warns about passkeys, normal dot has no host strip', () => {
  assert.match(loginHint(new URL('https://appleid.apple.com/')), /Apple 账户密码/)
  assert.doesNotMatch(loginHint(new URL('https://auth.openai.com/')), /Apple|继续|通行密钥/)
  assert.equal(loginHint(new URL('https://chatgpt.com/dots')), '')
  assert.equal(loginHint(new URL('https://chatgpt.com/authors')), '')
})
test('login expands inward on either edge, clamped on a narrow second display', () => {
  const left = {x: -1440, y: 20, width: 420, height: 700}
  const right = { ...left, x: -420 }
  const area = {x: -1440, y: 10, width: 1440, height: 890}
  assert.deepEqual(loginBounds(left, area), { ...left, width: 800 })
  assert.deepEqual(loginBounds(right, area), { ...right, x: -800, width: 800 })
  assert.deepEqual(loginBounds(right, { ...area, x: -600, width: 600 }), { ...right, x: -600, width: 600 })
})
