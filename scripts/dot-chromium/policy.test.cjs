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
