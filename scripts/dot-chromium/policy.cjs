'use strict'
const allowed = new Set([
  'chatgpt.com', 'www.chatgpt.com', 'auth.openai.com', 'auth0.openai.com',
  'auth.chatgpt.com', 'appleid.apple.com', 'account.apple.com'
])
exports.trusted = value => {
  try {
    const u = new URL(value)
    return u.protocol === 'https:' && allowed.has(u.hostname) && !u.port && !u.username && !u.password
  } catch { return false }
}
